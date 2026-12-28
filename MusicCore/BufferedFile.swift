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
final class BufferedFile: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    let asset: AVURLAsset
    private let bytes: any ByteSource
    private let type: String
    /// Where the bytes are kept. It has no name, so it is gone once it is closed,
    /// even if the app crashes.
    private let store: Int32
    private let queue = DispatchQueue(label: "com.sydpolk.MyMusicLibrary.buffer")
    private let reader = DispatchQueue(label: "com.sydpolk.MyMusicLibrary.reader", qos: .userInitiated)

    private var plan: ReadPlan
    private var requests: [AVAssetResourceLoadingRequest] = []
    private var problem: (any Error)?
    private let progress = Mutex(Progress.reading)
    private let whenFailed: @Sendable () -> Void

    enum Progress { case reading, finished, failed }

    /// - Parameter whenFailed: Called on any thread if the rest cannot be read.
    init(_ bytes: any ByteSource, for url: URL, whenFailed: @escaping @Sendable () -> Void = {}) throws {
        self.bytes = bytes
        self.whenFailed = whenFailed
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
                let data = try bytes.read(block)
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
        return plan.next(wanted: requests.compactMap(\.dataRequest).map(wanted))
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
        requests.append(request)
        answer()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        requests.removeAll { $0 === request }
    }

    /// What a request has not been given yet.
    private func wanted(_ request: AVAssetResourceLoadingDataRequest) -> Range<Int> {
        let end = request.requestsAllDataToEndOfResource
            ? bytes.size : min(Int(request.requestedOffset) + request.requestedLength, bytes.size)
        return min(Int(request.currentOffset), end)..<end
    }

    /// Gives each request whatever there is for it.
    private func answer() {
        requests.removeAll { request in
            guard let data = request.dataRequest else {
                request.finishLoading()
                return true
            }
            do {
                // A little at a time, since there may be a lot.
                while let part = plan.finished(
                    from: wanted(data).lowerBound, upTo: min(wanted(data).lowerBound + 1_048_576, wanted(data).upperBound)
                ) {
                    data.respond(with: try read(part, of: store))
                }
            } catch {
                request.finishLoading(with: error)
                return true
            }
            if wanted(data).isEmpty {
                request.finishLoading()
                return true
            }
            guard let problem else { return false }
            request.finishLoading(with: problem)
            return true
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
