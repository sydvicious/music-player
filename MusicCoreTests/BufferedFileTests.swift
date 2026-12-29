//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Synchronization
import Testing

@testable import MusicCore

/// How a buffered file hands its bytes to whatever asks for them. The system's
/// player chokes, for seconds, on a whole file handed to it in one go.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct BufferedFileTests {
    /// 4 MB, in which every byte says where it is.
    private let bytes = MemoryBytes(size: 4 * 1_048_576)
    private let buffer: BufferedFile

    init() async throws {
        buffer = try BufferedFile(bytes, for: URL(filePath: "/Music/Song.wav"))
        await until { buffer.state == .finished }
    }

    @Test func givesEveryByteThatIsAskedFor() async {
        let request = Request(1_000..<3_000_000)
        buffer.ask(request)
        await until { request.isFinished }
        #expect(request.given == bytes.data[1_000..<3_000_000])
        #expect(request.problem == nil)
    }

    @Test func givesBytesAPieceAtATime() async {
        let request = Request(0..<bytes.size)
        let start = ContinuousClock.now
        buffer.ask(request)
        await until { request.isFinished }
        let pieces = bytes.size / BufferedFile.pieceSize
        #expect(request.pieces.max() == BufferedFile.pieceSize)
        #expect(request.pieces.count == pieces)
        #expect(ContinuousClock.now - start >= BufferedFile.pause * (pieces - 1), "there is a pause before each piece but the first")
    }

    /// A file that the system has in memory is read in no time, and its requests
    /// must not be given it all at once either.
    @Test func givesBytesAPieceAtATimeWhileTheFileIsBeingRead() async throws {
        let buffer = try BufferedFile(bytes, for: URL(filePath: "/Music/Song.wav"))
        let request = Request(0..<bytes.size)
        let start = ContinuousClock.now
        buffer.ask(request)
        await until { request.isFinished }
        let pieces = request.pieces.count
        #expect(request.given == bytes.data)
        #expect(request.pieces.max() ?? 0 <= BufferedFile.pieceSize)
        #expect(ContinuousClock.now - start >= BufferedFile.pause * (pieces - 1))
    }

    /// The player asks for a file to its end, and takes the request back once it
    /// has enough for now.
    @Test func givesNoMoreToARequestThatWasTakenBack() async throws {
        let request = Request(0..<bytes.size)
        request.whenGiven = { [buffer] in buffer.cancel(request) }
        buffer.ask(request)
        try await Task.sleep(for: .milliseconds(200))
        #expect(request.given.count <= 2 * BufferedFile.pieceSize)
        #expect(!request.isFinished)
    }

    @Test func givesSeveralRequestsTheirBytesTogether() async {
        let requests = [Request(0..<1_048_576), Request(2_000_000..<bytes.size)]
        requests.forEach(buffer.ask)
        await until { requests.allSatisfy(\.isFinished) }
        #expect(requests[0].given == bytes.data[0..<1_048_576])
        #expect(requests[1].given == bytes.data[2_000_000..<bytes.size])
    }
}

private final class MemoryBytes: ByteSource {
    let data: Data
    var size: Int { data.count }

    init(size: Int) {
        data = Data((0..<size).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ $0 / 251) })
    }

    func read(_ range: Range<Int>) throws -> Data { data.subdata(in: range) }
}

/// Wants a range of bytes, and keeps what it is given.
private final class Request: ByteRequest, Sendable {
    private struct State {
        var given = Data()
        var pieces: [Int] = []
        var isFinished = false
        var problem: (any Error)?
        var whenGiven: (@Sendable () -> Void)?
    }

    private let range: Range<Int>
    private let state = Mutex(State())

    init(_ range: Range<Int>) { self.range = range }

    var given: Data { state.withLock { $0.given } }
    /// How many bytes it was given each time.
    var pieces: [Int] { state.withLock { $0.pieces } }
    var isFinished: Bool { state.withLock { $0.isFinished } }
    var problem: (any Error)? { state.withLock { $0.problem } }
    /// Called each time it is given bytes.
    var whenGiven: (@Sendable () -> Void)? {
        get { state.withLock { $0.whenGiven } }
        set { state.withLock { $0.whenGiven = newValue } }
    }

    func wanted(of size: Int) -> Range<Int> {
        let end = min(range.upperBound, size)
        return min(range.lowerBound + given.count, end)..<end
    }

    func give(_ data: Data) {
        let whenGiven = state.withLock {
            $0.given.append(data)
            $0.pieces.append(data.count)
            return $0.whenGiven
        }
        whenGiven?()
    }

    func finish(with error: (any Error)?) {
        state.withLock {
            $0.isFinished = true
            $0.problem = error
        }
    }
}
