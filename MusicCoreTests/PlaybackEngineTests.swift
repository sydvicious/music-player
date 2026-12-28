//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation
import MusicCore
import Testing

/// What every engine has to do, with real files. They are silent, and made
/// here, so nothing is heard and no recording is kept in the repository.
@MainActor
@Suite(.serialized, .timeLimit(.minutes(1)))
struct PlaybackEngineTests {
    private let engine: any PlaybackEngine = AVPlayerEngine()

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

    @Test(arguments: Format.allCases)
    func playsToTheEnd(format: Format) async throws {
        let file = try silence(format)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        #expect(await events.next() == .finished)
    }

    @Test(arguments: Format.allCases)
    func goesStraightOnToTheNextFile(format: Format) async throws {
        let (first, second) = (try silence(.aac), try silence(format))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        var events = try await engine.open(first).events.makeAsyncIterator()
        await engine.play()
        await engine.prepare(second)
        try expectWentOn(await events.next(), to: second)
        #expect(await events.next() == .finished)
    }

    @Test func stopsIfTheNextFileIsTakenBack() async throws {
        let (first, second) = (try silence(.wav), try silence(.wav))
        defer { for file in [first, second] { try? FileManager.default.removeItem(at: file) } }
        var events = try await engine.open(first).events.makeAsyncIterator()
        await engine.prepare(second)
        await engine.prepare(nil)
        await engine.play()
        #expect(await events.next() == .finished)
    }

    @Test func stopsWhenItIsSentToTheEnd() async throws {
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

    @Test func keepsTheNextFileReadyWhenAnotherIsOpened() async throws {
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
    @Test func opensAFileThatCouldNotBeMadeReady() async throws {
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        let elsewhere = file.appendingPathExtension("wav")
        try FileManager.default.moveItem(at: file, to: elsewhere)
        await engine.prepare(file)
        try FileManager.default.moveItem(at: elsewhere, to: file)
        #expect(try await engine.open(file).duration > 0)
    }

    @Test func playsAgainFromTheStart() async throws {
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

    @Test(arguments: Format.allCases)
    func knowsHowLongAFileIs(format: Format) async throws {
        let file = try silence(format)
        defer { try? FileManager.default.removeItem(at: file) }
        let duration = try await engine.open(file).duration
        #expect(abs(duration - 1.0 / 3) < 0.06, "it says \(duration) seconds")
    }

    @Test(arguments: Format.allCases)
    func goesWhereItIsTold(format: Format) async throws {
        let file = try silence(format)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await engine.open(file)
        #expect(await engine.position() == 0)
        await engine.seek(to: 0.2)
        #expect(abs(await engine.position() - 0.2) < 0.01)
        await engine.seek(to: 0.1)
        #expect(abs(await engine.position() - 0.1) < 0.01)
    }

    @Test func movesAsItPlays() async throws {
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        #expect(await events.next() == .finished)
        #expect(await engine.position() > 0.3)
    }

    /// As when the slider is dragged to the end and back.
    @Test func playsOnAfterGoingToTheEndAndBack() async throws {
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

    @Test func refusesAFileThatIsNotAudio() async throws {
        let file = temporaryFile("mp3")
        try Data("This is not music.".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        await #expect(throws: (any Error).self) { try await engine.open(file) }
    }

    @Test func closesAFile() async throws {
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.close()
        #expect(await events.next() == nil)
        #expect(await engine.position() == 0)
    }

    /// The system's own words for these two are "An unknown error occurred",
    /// and a number.
    @Test func saysWhyInWordsThatCanBeRead() async throws {
        let player = Player(engine: engine)
        let notMusic = temporaryFile("mp3")
        try Data("This is not music.".utf8).write(to: notMusic)
        defer { try? FileManager.default.removeItem(at: notMusic) }
        await player.open(notMusic)
        #expect(player.problem?.reason == "It may be damaged, or not be a music file.")
        await player.open(temporaryFile("mp3"))
        #expect(player.problem?.reason == "The file doesn’t exist.")
    }

    @Test func refusesAFileThatIsNotThere() async {
        await #expect(throws: (any Error).self) { try await engine.open(temporaryFile("wav")) }
    }

    @Test func keepsTheFileItHadWhenAnotherCannotBeOpened() async throws {
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        await engine.play()
        await #expect(throws: (any Error).self) { try await engine.open(temporaryFile("mp3")) }
        #expect(await events.next() == .finished)
    }

    /// Whoever is listening to a file's events is told that there are no more.
    @Test func endsAFilesEventsWhenAnotherIsOpened() async throws {
        let file = try silence(.wav)
        defer { try? FileManager.default.removeItem(at: file) }
        var events = try await engine.open(file).events.makeAsyncIterator()
        _ = try await engine.open(file)
        #expect(await events.next() == nil)
    }

    private func temporaryFile(_ fileExtension: String) -> URL {
        FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString)
            .appendingPathExtension(fileExtension)
    }

    /// A third of a second of silence, in stereo.
    private func silence(_ format: Format) throws -> URL {
        let url = temporaryFile(format.fileExtension)
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: format.formatID,
            AVSampleRateKey: 44_100,
            AVNumberOfChannelsKey: 2,
        ])
        let frames: AVAudioFrameCount = 14_700
        let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: frames))
        buffer.frameLength = frames
        try file.write(from: buffer)
        file.close()
        return url
    }
}
