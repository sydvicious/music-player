//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation
import Synchronization
import UniformTypeIdentifiers
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "playback")

/// The bytes of a file. Reading them can take a while.
protocol ByteSource: Sendable {
    var size: Int { get }
    /// Every byte in the range, or it throws.
    func read(_ range: Range<Int>) throws -> Data
}

/// A file on a disk, or a drive on a network.
final class DiskBytes: ByteSource {
    let size: Int
    private let file: Int32

    init(_ url: URL) throws {
        file = Darwin.open(url.path(percentEncoded: false), O_RDONLY)
        guard file >= 0 else { throw POSIXError.last }
        var info = stat()
        guard fstat(file, &info) == 0 else {
            Darwin.close(file)
            throw POSIXError.last
        }
        size = Int(info.st_size)
    }

    deinit { Darwin.close(file) }

    func read(_ range: Range<Int>) throws -> Data { try MusicCore.read(range, of: file) }
}

/// A file on a slow drive, read ahead of the player into a file on this device.
///
/// `AVPlayer` takes a network drive for a local one. It makes many small reads of
/// a FLAC, each of which waits for the network, and when it falls behind, it goes
/// on in silence. Given the bytes by this instead, it treats the file as it does
/// one on the web: it waits until it has enough, and says so if it runs out.
///
/// **Everything that changes belongs to `queue`**, which is also where
/// AVFoundation asks for bytes. The drive is read on `reader`, so that a slow
/// one holds up nothing else.
/// Something that wants bytes of a buffered file: the player, or a test.
protocol ByteRequest: AnyObject, Sendable {
    /// The bytes that it still wants, of a file of this size.
    func wanted(of size: Int) -> Range<Int>
    func give(_ data: Data)
    /// It has all that it wanted, or cannot have it.
    func finish(with error: (any Error)?)
}

/// A request of the player's.
///
/// AVFoundation calls the buffer on its own queue, and this is used only there.
private final class PlayerRequest: ByteRequest, @unchecked Sendable {
    let request: AVAssetResourceLoadingRequest
    private let data: AVAssetResourceLoadingDataRequest

    init(_ request: AVAssetResourceLoadingRequest, _ data: AVAssetResourceLoadingDataRequest) {
        self.request = request
        self.data = data
    }

    func wanted(of size: Int) -> Range<Int> {
        let end = data.requestsAllDataToEndOfResource
            ? size : min(Int(data.requestedOffset) + data.requestedLength, size)
        return min(Int(data.currentOffset), end)..<end
    }

    func give(_ bytes: Data) { data.respond(with: bytes) }

    func finish(with error: (any Error)?) {
        if let error { request.finishLoading(with: error) } else { request.finishLoading() }
    }
}

final class BufferedFile: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let asset: AVURLAsset
    private let bytes: any ByteSource
    private let type: String
    /// Where the bytes are kept. It has no name, so it is gone once it is closed,
    /// even if the app crashes.
    private let store: Int32
    private let queue = DispatchQueue(label: "com.sydpolk.MyMusicLibrary.buffer")
    private let reader = DispatchQueue(label: "com.sydpolk.MyMusicLibrary.reader", qos: .userInitiated)

    /// The name of the file, for the log.
    private let name: String
    /// When each request last had bytes, or came if it has had none.
    private var lastGiven: [ObjectIdentifier: ContinuousClock.Instant] = [:]

    private var plan: ReadPlan
    private var requests: [any ByteRequest] = []
    private var problem: (any Error)?
    /// When requests may next be given a piece.
    private var nextPieces = ContinuousClock.now
    /// True while a later look at the requests is on its way.
    private var isComingBack = false
    private let progress = Mutex(Progress.reading)
    private let whenFailed: @Sendable () -> Void

    enum Progress { case reading, finished, failed }

    /// How many bytes a request is given at a time.
    static let pieceSize = 256 * 1024
    /// How long each request waits for its next piece. This is 25 MB a second,
    /// many times what any music needs.
    static let pause = Duration.milliseconds(10)

    /// - Parameter whenFailed: Called on any thread if the rest cannot be read.
    init(_ bytes: any ByteSource, for url: URL, whenFailed: @escaping @Sendable () -> Void = {}) throws {
        self.bytes = bytes
        self.whenFailed = whenFailed
        name = url.lastPathComponent
        type = (UTType(filenameExtension: url.pathExtension) ?? .audio).identifier
        plan = ReadPlan(size: bytes.size, blockSize: 256 * 1024)
        store = try Self.makeStore()
        var address = URLComponents()
        // Any scheme that AVFoundation does not know makes it ask here.
        address.scheme = "my-music-library-buffer"
        address.path = "/\(UUID().uuidString).\(url.pathExtension)"
        // As for a file that it reads by itself.
        asset = AVURLAsset(url: address.url!, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        super.init()
        asset.resourceLoader.setDelegate(self, queue: queue)
        readOn()
    }

    deinit { Darwin.close(store) }

    /// How the reading is going. It never waits, unlike anything on `queue`.
    var state: Progress { progress.withLock { $0 } }

    /// Reads no more.
    func stop() { queue.async { self.fail(CancellationError()) } }

    // MARK: Reading

    /// Reads a block, and then the next. It ends by itself once nothing else has
    /// this file.
    private func readOn() {
        reader.async { [weak self] in
            guard let self, let block = queue.sync(execute: { self.nextBlock() }) else { return }
            do {
                let start = ContinuousClock.now
                let data = try bytes.read(block)
                let took = ContinuousClock.now - start
                if took > .milliseconds(500) {
                    log.notice("Buffer of \(self.name, privacy: .public): SLOW READ, \(block.count) bytes at \(block.lowerBound) took \(took, privacy: .public)")
                }
                try write(data, at: block.lowerBound, to: store)
                queue.sync {
                    self.plan.finish(block)
                    if self.plan.isFinished { self.progress.withLock { $0 = .finished } }
                    self.answer()
                }
                readOn()
            } catch {
                log.error("Could not read ahead: \(error, privacy: .public)")
                queue.sync { self.fail(error) }
            }
        }
    }

    private func nextBlock() -> Range<Int>? {
        guard problem == nil else { return nil }
        return plan.next(wanted: requests.map { $0.wanted(of: bytes.size) })
    }

    private func fail(_ error: any Error) {
        guard problem == nil, !plan.isFinished else { return }
        problem = error
        progress.withLock { $0 = .failed }
        answer()
        whenFailed()
    }

    // MARK: Answering AVFoundation

    func resourceLoader(
        _ resourceLoader: AVAssetResourceLoader,
        shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest
    ) -> Bool {
        if let information = request.contentInformationRequest {
            information.contentType = type
            information.contentLength = Int64(bytes.size)
            information.isByteRangeAccessSupported = true
        }
        guard let data = request.dataRequest else {
            request.finishLoading()
            return true
        }
        take(PlayerRequest(request, data))
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        guard let ours = requests.first(where: { ($0 as? PlayerRequest)?.request === request }) else { return }
        drop(ours)
    }

    /// Asks for bytes, as the player does. For tests.
    func ask(_ request: any ByteRequest) { queue.async { self.take(request) } }

    /// Takes a request back, as the player does. For tests.
    func cancel(_ request: any ByteRequest) { queue.async { self.drop(request) } }

    private func take(_ request: any ByteRequest) {
        lastGiven[ObjectIdentifier(request)] = .now
        requests.append(request)
        answer()
    }

    private func drop(_ request: any ByteRequest) {
        guard requests.contains(where: { $0 === request }) else { return }
        lastGiven[ObjectIdentifier(request)] = nil
        requests.removeAll { $0 === request }
    }

    /// Says in the log that a request that is about to have bytes went a while
    /// without any, which the music may not have survived.
    private func logIfLate(_ request: any ByteRequest) {
        let id = ObjectIdentifier(request)
        if let last = lastGiven[id], ContinuousClock.now - last > .seconds(2) {
            log.notice("Buffer of \(self.name, privacy: .public): LATE, a request had no bytes for \(ContinuousClock.now - last, privacy: .public), waiting for those at \(request.wanted(of: self.bytes.size).lowerBound)")
        }
        lastGiven[id] = .now
    }

    /// Gives each request a piece of what there is for it, and comes back a moment
    /// later for the rest.
    ///
    /// The player asks for a file to its end, and takes the request back once it
    /// has enough for now, as it would stop reading from a server. Given the whole
    /// of a file that has been read already, it has no chance to, and hundreds of
    /// megabytes at once keep it from asking for anything else for seconds, in
    /// which the music stops.
    private func answer() {
        guard ContinuousClock.now >= nextPieces else {
            comeBack()
            return
        }
        var isMore = false
        defer { if isMore { comeBack() } }
        requests.removeAll { request in
            func wanted() -> Range<Int> { request.wanted(of: bytes.size) }
            /// What can be given now: bytes that have been read, from where it has got to.
            func nextPiece() -> Range<Int>? {
                plan.finished(
                    from: wanted().lowerBound, upTo: min(wanted().lowerBound + Self.pieceSize, wanted().upperBound))
            }
            do {
                if let piece = nextPiece() {
                    logIfLate(request)
                    request.give(try read(piece, of: store))
                    nextPieces = .now + Self.pause
                    if nextPiece() != nil { isMore = true }
                }
            } catch {
                log.error("Buffer of \(self.name, privacy: .public): could not give a request its bytes: \(error, privacy: .public)")
                lastGiven[ObjectIdentifier(request)] = nil
                request.finish(with: error)
                return true
            }
            if wanted().isEmpty {
                lastGiven[ObjectIdentifier(request)] = nil
                request.finish(with: nil)
                return true
            }
            guard let problem else { return false }
            log.notice("Buffer of \(self.name, privacy: .public): gave up on a request: \(String(describing: problem), privacy: .public)")
            lastGiven[ObjectIdentifier(request)] = nil
            request.finish(with: problem)
            return true
        }
    }

    /// Looks at the requests again once they may have their next pieces.
    private func comeBack() {
        guard !isComingBack else { return }
        isComingBack = true
        let wait = max(nextPieces - .now, .zero)
        queue.asyncAfter(deadline: .now() + .nanoseconds(Int(wait / .nanoseconds(1)))) { [weak self] in
            self?.isComingBack = false
            self?.answer()
        }
    }

    private static func makeStore() throws -> Int32 {
        let path = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            .path(percentEncoded: false)
        let file = Darwin.open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
        guard file >= 0 else { throw POSIXError.last }
        unlink(path)
        return file
    }
}

extension POSIXError {
    /// What went wrong with the last call to the system.
    fileprivate static var last: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}

private func read(_ range: Range<Int>, of file: Int32) throws -> Data {
    var data = Data(count: range.count)
    try data.withUnsafeMutableBytes { buffer in
        var done = 0
        while done < range.count {
            let count = pread(file, buffer.baseAddress! + done, range.count - done, off_t(range.lowerBound + done))
            if count < 0, errno == EINTR { continue }
            guard count >= 0 else { throw POSIXError.last }
            // The file is shorter than it was.
            guard count > 0 else { throw POSIXError(.EIO) }
            done += count
        }
    }
    return data
}

private func write(_ data: Data, at place: Int, to file: Int32) throws {
    try data.withUnsafeBytes { buffer in
        var done = 0
        while done < data.count {
            let count = pwrite(file, buffer.baseAddress! + done, data.count - done, off_t(place + done))
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw POSIXError.last }
            done += count
        }
    }
}
