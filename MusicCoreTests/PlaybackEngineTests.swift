//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation
import Synchronization
import Testing

@testable import MusicCore

/// What every engine has to do, with real files. They are silent, and made
/// here, so nothing is heard and no recording is kept in the repository.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PlaybackEngineTests {
    /// How an engine gets at a file. It buffers those on a network drive itself.
    enum Reading: CaseIterable {
        case directly, buffered

        @MainActor var engine: any PlaybackEngine {
            switch self {
            case .directly: AVPlayerEngine { _ in nil }
            case .buffered: AVPlayerEngine { try DiskBytes($0) }
            }
        }
    }

    /// Apple's encoders make every format the app plays but MP3.
    enum Format: String, CaseIterable {
        case wav, aac, appleLossless, flac

        var fileExtension: String {
            switch self {
            case .wav: "wav"
            case .aac, .appleLossless: "m4a"
            case .flac: "flac"
            }
        }

        var formatID: AudioFormatID {
            switch self {
            case .wav: kAudioFormatLinearPCM
            case .aac: kAudioFormatMPEG4AAC
            case .appleLossless: kAudioFormatAppleLossless
            case .flac: kAudioFormatFLAC
            }
        }
    }

    @Test(arguments: Format.allCases, Reading.allCases)
    func playsToTheEnd(format: Format, reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(format)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        #expect(await events.next() == .finished)
    }

    @Test(arguments: Format.allCases, Reading.allCases)
    func goesStraightOnToTheNextFile(format: Format, reading: Reading) async throws {
        let engine = reading.engine
        let (first, second) = (try silence(.aac), try silence(format))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        var events = try await engine.open(first).events.makeAsyncIterator()
        await engine.play()
        await engine.prepare(second)
        try expectWentOn(await events.next(), to: second)
        #expect(await events.next() == .finished)
    }

    @Test(arguments: Reading.allCases)
    func stopsIfTheNextFileIsTakenBack(reading: Reading) async throws {
        let engine = reading.engine
        let (first, second) = (try silence(.wav), try silence(.wav))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        var events = try await engine.open(first).events.makeAsyncIterator()
        await engine.prepare(second)
        await engine.prepare(nil)
        await engine.play()
        #expect(await events.next() == .finished)
    }

    @Test(arguments: Reading.allCases)
    func stopsWhenItIsSentToTheEnd(reading: Reading) async throws {
        let engine = reading.engine
        let (first, second) = (try silence(.wav), try silence(.wav))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        let file = try await engine.open(first)
        var events = file.events.makeAsyncIterator()
        await engine.prepare(second)
        await engine.play()
        await engine.seek(to: file.duration)
        #expect(await events.next() == .finished)
        // From its start again, it goes on as before.
        await engine.seek(to: 0)
        await engine.play()
        try expectWentOn(await events.next(), to: second)
    }

    @Test(arguments: Reading.allCases)
    func keepsTheNextFileReadyWhenAnotherIsOpened(reading: Reading) async throws {
        let engine = reading.engine
        let (first, second) = (try silence(.wav), try silence(.wav))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        _ = try await engine.open(first)
        await engine.prepare(second)
        var events = try await engine.open(first).events.makeAsyncIterator()
        await engine.play()
        try expectWentOn(await events.next(), to: second)
    }

    private func expectWentOn(_ event: PlaybackEvent?, to url: URL) throws {
        guard case .wentOn(let next, let duration) = event else {
            Issue.record("it did not go on: \(String(describing: event))")
            return
        }
        #expect(next == url)
        #expect(abs(duration - 1.0 / 3) < 0.06, "it says \(duration) seconds")
    }

    /// The file may have come or been put right since.
    @Test(arguments: Reading.allCases)
    func opensAFileThatCouldNotBeMadeReady(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        let elsewhere = file.appendingPathExtension("wav")
        try FileManager.default.moveItem(at: file, to: elsewhere)
        await engine.prepare(file)
        try FileManager.default.moveItem(at: elsewhere, to: file)
        #expect(try await engine.open(file).duration > 0)
    }

    @Test(arguments: Reading.allCases)
    func playsAgainFromTheStart(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        #expect(await events.next() == .finished)
        let start = ContinuousClock.now
        await engine.seek(to: 0)
        await engine.play()
        #expect(await events.next() == .finished)
        #expect(ContinuousClock.now - start > .milliseconds(200), "it did not play the file again")
    }

    @Test(arguments: Format.allCases, Reading.allCases)
    func knowsHowLongAFileIs(format: Format, reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(format)
        defer { try? FileManager.default.removeItem(at: file) }
        let duration = try await engine.open(file).duration
        #expect(abs(duration - 1.0 / 3) < 0.06, "it says \(duration) seconds")
    }

    @Test(arguments: Format.allCases, Reading.allCases)
    func goesWhereItIsTold(format: Format, reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(format)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await engine.open(file)
        #expect(await engine.position() == 0)
        await engine.seek(to: 0.2)
        #expect(abs(await engine.position() - 0.2) < 0.01)
        await engine.seek(to: 0.1)
        #expect(abs(await engine.position() - 0.1) < 0.01)
    }

    @Test(arguments: Reading.allCases)
    func movesAsItPlays(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        #expect(await events.next() == .finished)
        #expect(await engine.position() > 0.3)
    }

    /// As when the slider is dragged to the end and back.
    @Test(arguments: Reading.allCases)
    func playsOnAfterGoingToTheEndAndBack(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        let opened = try await engine.open(file)
        var events = opened.events.makeAsyncIterator()
        await engine.play()
        await engine.seek(to: opened.duration)
        #expect(await events.next() == .finished)
        await engine.seek(to: 0.1)
        await engine.play()
        #expect(await events.next() == .finished)
    }

    @Test(arguments: Reading.allCases)
    func refusesAFileThatIsNotAudio(reading: Reading) async throws {
        let engine = reading.engine
        let file = temporaryFile("mp3")
        try Data("This is not music.".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await #expect(throws: (any Error).self) { try await engine.open(file) }
    }

    @Test(arguments: Reading.allCases)
    func closesAFile(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.close()
        #expect(await events.next() == nil)
        #expect(await engine.position() == 0)
    }

    /// The system's own words for these two are "An unknown error occurred",
    /// and a number.
    @Test(arguments: Reading.allCases)
    func saysWhyInWordsThatCanBeRead(reading: Reading) async throws {
        let engine = reading.engine
        let player = Player(engine: engine)
        let notMusic = temporaryFile("mp3")
        try Data("This is not music.".utf8).write(to: notMusic)
        defer { try? FileManager.default.removeItem(at: notMusic) }
        await player.open(notMusic)
        #expect(player.problem?.reason == "It may be damaged, or not be a music file.")
        await player.open(temporaryFile("mp3"))
        #expect(player.problem?.reason == "The file doesn’t exist.")
    }

    @Test(arguments: Reading.allCases)
    func refusesAFileThatIsNotThere(reading: Reading) async {
        let engine = reading.engine
        await #expect(throws: (any Error).self) { try await engine.open(temporaryFile("wav")) }
    }

    @Test(arguments: Reading.allCases)
    func keepsTheFileItHadWhenAnotherCannotBeOpened(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        await #expect(throws: (any Error).self) { try await engine.open(temporaryFile("mp3")) }
        #expect(await events.next() == .finished)
    }

    /// Whoever is listening to a file's events is told that there are no more.
    @Test(arguments: Reading.allCases)
    func endsAFilesEventsWhenAnotherIsOpened(reading: Reading) async throws {
        let engine = reading.engine
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        _ = try await engine.open(file)
        #expect(await events.next() == nil)
    }

    // MARK: A drive that is slow, or gone

    @Test func saysWhenItWaitsForTheDrive() async throws {
        let file = try silence(.wav, seconds: 20)
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = SlowBytes(try DiskBytes(file))
        let engine = AVPlayerEngine { _ in bytes }
        var events = try await engine.open(file).events.makeAsyncIterator()
        bytes.become(.stopped)
        await engine.play()
        #expect(await events.next() == .buffering(true))
        let stopped = await engine.position()
        #expect(stopped < 10)
        bytes.become(.quick)
        #expect(await events.next() == .buffering(false))
        await engine.seek(to: 19.8)
        while let event = await events.next(), event != .finished {
            guard case .buffering = event else {
                Issue.record("it did not play on: \(event)")
                return
            }
        }
    }

    @Test func failsWhenTheDriveGoesAway() async throws {
        let file = try silence(.wav, seconds: 20)
        defer { try? FileManager.default.removeItem(at: file) }
        let bytes = SlowBytes(try DiskBytes(file))
        let engine = AVPlayerEngine { _ in bytes }
        var events = try await engine.open(file).events.makeAsyncIterator()
        bytes.become(.gone)
        await engine.play()
        var event = await events.next()
        while case .buffering = event { event = await events.next() }
        #expect(event == .failed(reason: "The rest of it could not be read from its drive."))
    }

    /// What is playing comes first.
    @Test func readsTheNextFileOnceItHasAllOfThisOne() async throws {
        let (first, second) = (try silence(.wav, seconds: 20), try silence(.wav))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        let bytes = SlowBytes(try DiskBytes(first))
        let opened = Mutex<[URL]>([])
        let engine = AVPlayerEngine { url in
            opened.withLock { $0.append(url) }
            return url == first ? bytes : try DiskBytes(url)
        }
        _ = try await engine.open(first)
        bytes.become(.stopped)
        let preparing = Task { await engine.prepare(second) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(opened.withLock { $0 } == [first])
        bytes.become(.quick)
        await preparing.value
        #expect(opened.withLock { $0 } == [first, second])
    }

    @Test func doesNotWaitToOpenTheNextFileWhenItIsWantedNow() async throws {
        let (first, second) = (try silence(.wav, seconds: 20), try silence(.wav))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        let bytes = SlowBytes(try DiskBytes(first))
        defer { bytes.become(.quick) }
        let engine = AVPlayerEngine { url in
            if url == first { return bytes }
            return try DiskBytes(url)
        }
        _ = try await engine.open(first)
        bytes.become(.stopped)
        let preparing = Task { await engine.prepare(second) }
        await Task.yield()
        #expect(try await engine.open(second).duration > 0)
        await preparing.value
    }

    private func temporaryFile(_ fileExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension(fileExtension)
    }

    /// Silence in stereo, for a third of a second unless told otherwise.
    private func silence(_ format: Format, seconds: Double = 1.0 / 3) throws -> URL {
        let url = temporaryFile(format.fileExtension)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: format.formatID,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
        ])
        let frames = AVAudioFrameCount(44_100 * seconds)
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        try file.write(from: buffer)
        file.close()
        return url
    }
}

/// A file on a drive that takes its time, stops answering, or goes away.
private final class SlowBytes: ByteSource {
    struct Gone: Error {}
    enum State { case slow, stopped, quick, gone }

    let size: Int
    private let bytes: any ByteSource
    private let state = Mutex(State.slow)

    init(_ bytes: any ByteSource) {
        self.bytes = bytes
        size = bytes.size
    }

    func become(_ state: State) { self.state.withLock { $0 = state } }

    func read(_ range: Range<Int>) throws -> Data {
        if state.withLock({ $0 == .slow }) { Thread.sleep(forTimeInterval: 0.1) }
        while state.withLock({ $0 == .stopped }) { Thread.sleep(forTimeInterval: 0.01) }
        if state.withLock({ $0 == .gone }) { throw Gone() }
        return try bytes.read(range)
    }
}
