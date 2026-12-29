//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
@testable import MusicCore
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PlayerTests {
    private let engine = FakeEngine()
    private let player: Player
    private let song = URL(filePath: "/Music/Song.flac")
    private let other = URL(filePath: "/Music/Other.mp3")

    init() { player = Player(engine: engine) }

    @Test func startsWithNoFile() async {
        #expect(player.status == .noFile)
        #expect(player.fileName == nil)
        #expect(!player.canPlayOrPause)
        await player.togglePlayPause()
        #expect(player.status == .noFile)
        #expect(!engine.isPlaying)
    }

    @Test func playsAFileAsSoonAsItOpens() async {
        await player.open(song)
        #expect(player.status == .playing)
        #expect(player.fileName == "Song.flac")
        #expect(player.canPlayOrPause)
        #expect(engine.isPlaying)
    }

    @Test func saysWhenItIsBuffering() async {
        await player.open(song)
        #expect(player.statusWords == "Playing")
        engine.send(.buffering(true))
        await until { player.statusWords == "Buffering" }
        #expect(player.status == .playing)
        engine.send(.buffering(false))
        await until { player.statusWords == "Playing" }
        engine.send(.buffering(true))
        await until { player.isBuffering }
        await player.togglePlayPause()
        #expect(player.statusWords == "Paused")
    }

    @Test func startsAtTheVolumeItIsGiven() async {
        let player = Player(engine: engine, volume: 0.4)
        #expect(player.volume == 0.4)
        await until { engine.volume == 0.4 }
    }

    @Test func changesTheVolume() async {
        #expect(player.volume == 1)
        player.volume = 0.3
        await until { engine.volume == 0.3 }
        player.volume = 7
        #expect(player.volume == 1)
        player.volume = -1
        #expect(player.volume == 0)
        await until { engine.volume == 0 }
    }

    @Test func changesTheVolumeInTenSteps() {
        for _ in 0..<10 { player.turnDown() }
        #expect(player.volume == 0)
        player.turnDown()
        #expect(player.volume == 0)
        for _ in 0..<3 { player.turnUp() }
        #expect(player.volume == 0.3)
        for _ in 0..<8 { player.turnUp() }
        #expect(player.volume == 1)
    }

    @Test func pausesAndPlays() async {
        await player.open(song)
        await player.togglePlayPause()
        #expect(player.status == .paused)
        #expect(!engine.isPlaying)
        await player.togglePlayPause()
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
    }

    @Test func reportsAFileThatCouldNotBeOpened() async {
        engine.refuses = ["Other.mp3"]
        await player.open(other)
        #expect(player.problem == .couldNotOpen(fileName: "Other.mp3", reason: "It is not music."))
        #expect(player.status == .noFile)
        #expect(player.fileName == nil)
        #expect(!player.canPlayOrPause)
        player.dismissProblem()
        #expect(player.problem == nil)
        #expect(player.status == .noFile)
    }

    @Test func keepsTheFileItHadWhenAnotherCouldNotBeOpened() async {
        engine.refuses = ["Other.mp3"]
        await player.open(song)
        engine.time = 12
        await until { player.position == 12 }
        await player.open(other)
        #expect(player.problem == .couldNotOpen(fileName: "Other.mp3", reason: "It is not music."))
        #expect(player.status == .playing)
        #expect(player.fileName == "Song.flac")
        #expect(player.position == 12)
        #expect(player.duration == 100)
        #expect(engine.isPlaying)
        // It is still followed, to its end.
        engine.time = 13
        await until { player.position == 13 }
        engine.reachEnd()
        await until { player.status == .paused }
    }

    @Test func staysPausedWhenAnotherCouldNotBeOpened() async {
        engine.refuses = ["Other.mp3"]
        await player.open(song)
        await player.togglePlayPause()
        await player.open(other)
        #expect(player.status == .paused)
        #expect(player.fileName == "Song.flac")
        #expect(!engine.isPlaying)
    }

    @Test func closesAFileThatFailsAfterAnotherCouldNotBeOpened() async {
        engine.refuses = ["Other.mp3"]
        await player.open(song)
        await player.open(other)
        engine.send(.failed(reason: "The disk is gone."))
        await until { engine.openFile == nil }
        #expect(player.status == .noFilePlaying)
    }

    @Test func closesAFileThatFailsWhileAnotherIsFoundToBeUnopenable() async {
        await player.open(song)
        engine.holds = ["Other.mp3"]
        engine.refuses = ["Other.mp3"]
        let opening = Task { await player.open(other) }
        await until { engine.isHolding("Other.mp3") }
        engine.send(.failed(reason: "The disk is gone."))
        await until { player.problem != nil }
        engine.finishOpening("Other.mp3")
        await opening.value
        #expect(player.status == .noFilePlaying)
        #expect(engine.openFile == nil)
    }

    @Test func opensAnotherFileAfterOneThatCouldNotBeOpened() async {
        engine.refuses = ["Other.mp3"]
        await player.open(other)
        await player.open(song)
        #expect(player.status == .playing)
        #expect(player.fileName == "Song.flac")
    }

    @Test func isPausedWhenTheFileEnds() async {
        await player.open(song)
        engine.send(.finished)
        await until { player.status == .paused }
        #expect(player.canPlayOrPause)
    }

    @Test func reportsAFileThatStopsPlaying() async {
        await player.open(song)
        engine.time = 12
        await until { player.position == 12 }
        engine.send(.failed(reason: "The disk is gone."))
        await until { player.problem != nil }
        #expect(player.problem == .couldNotPlay(fileName: "Song.flac", reason: "The disk is gone."))
        #expect(player.status == .noFilePlaying)
        #expect(!player.canPlayOrPause)
        #expect(player.fileName == nil)
        #expect(player.position == 0)
        #expect(player.duration == 0)
        await until { engine.openFile == nil }
        #expect(!engine.isPlaying)
    }

    /// The file on its way takes the place of the one that failed.
    @Test func opensAFileThatWasOnItsWayWhenAnotherFailed() async {
        await player.open(song)
        engine.holds = ["Other.mp3"]
        let opening = Task { await player.open(other) }
        await until { engine.isHolding("Other.mp3") }
        engine.send(.failed(reason: "The disk is gone."))
        await until { player.problem != nil }
        engine.finishOpening("Other.mp3")
        await opening.value
        #expect(player.status == .playing)
        #expect(player.fileName == "Other.mp3")
        #expect(engine.openFile == "Other.mp3")
    }

    @Test func saysWhatWentWrong() {
        let opening = PlaybackProblem.couldNotOpen(fileName: "Song.flac", reason: "It is not music.")
        #expect(opening.title == "“Song.flac” could not be opened.")
        #expect(opening.reason == "It is not music.")
        let playing = PlaybackProblem.couldNotPlay(fileName: "Song.flac", reason: "The disk is gone.")
        #expect(playing.title == "“Song.flac” could not be played.")
        #expect(playing.reason == "The disk is gone.")
        let connecting = PlaybackProblem.couldNotConnect(drive: "Plex", reason: "The server did not answer.")
        #expect(connecting.title == "“Plex” could not be connected.")
        #expect(connecting.reason == "The server did not answer.")
    }

    /// A slow file, on a network disk for example, must not take over from one
    /// that was opened after it.
    @Test func theLastFileOpenedWins() async {
        engine.holds = ["Song.flac"]
        engine.refuses = ["Song.flac"]
        let slow = Task { await player.open(song) }
        await until { engine.isHolding("Song.flac") }
        await player.open(other)
        engine.finishOpening("Song.flac")
        await slow.value
        #expect(player.fileName == "Other.mp3")
        #expect(player.status == .playing)
    }

    // MARK: Closing

    @Test func closesItsFile() async {
        await player.open(song)
        await player.close()
        #expect(player.status == .noFile)
        #expect(player.fileName == nil)
        #expect(engine.openFile == nil)
    }

    // MARK: Several files at once

    @Test func playsTheFirstOfSeveralFiles() async {
        await player.open([.init(song), .init(other)])
        #expect(player.fileName == "Song.flac")
        #expect(player.status == .playing)
        #expect(player.problem == nil)
    }

    @Test func reportsAFileThatCannotBeOpenedAndPlaysTheNext() async {
        engine.refuses = ["Song.flac"]
        await player.open([.init(song), .init(other)])
        #expect(player.fileName == "Other.mp3")
        #expect(player.status == .playing)
        #expect(player.problem == .couldNotOpen(fileName: "Song.flac", reason: "It is not music."))
    }

    @Test func reportsTheFirstFileWhenNoneCanBeOpened() async {
        await player.open(URL(filePath: "/Music/Before.mp3"))
        engine.refuses = ["Song.flac", "Other.mp3"]
        await player.open([.init(song), .init(other)])
        #expect(player.problem == .couldNotOpen(fileName: "Song.flac", reason: "It is not music."))
        #expect(player.fileName == "Before.mp3")
        #expect(player.status == .playing)
    }

    @Test func doesNothingWithNoFiles() async {
        await player.open(song)
        await player.open([])
        #expect(player.fileName == "Song.flac")
        #expect(player.status == .playing)
        #expect(player.problem == nil)
    }

    /// The rest of the files are not tried once something else is opened.
    @Test func stopsTryingFilesWhenAnotherIsOpened() async {
        let last = URL(filePath: "/Music/Last.mp3")
        engine.refuses = ["Song.flac"]
        engine.holds = ["Song.flac"]
        let several = Task { await player.open([.init(song), .init(other)]) }
        await until { engine.isHolding("Song.flac") }
        await player.open(last)
        engine.finishOpening("Song.flac")
        await several.value
        #expect(player.fileName == "Last.mp3")
        #expect(engine.openFile == "Last.mp3")
        #expect(player.problem == nil)
    }

    // MARK: Time and position

    // MARK: Opening a file where it was left

    @Test func opensAFilePausedWhereItWasLeft() async {
        await player.open([Player.Candidate(song)], at: 40, paused: true)
        #expect(player.status == .paused)
        #expect(player.fileName == "Song.flac")
        #expect(player.duration == 100)
        #expect(player.position == 40)
        #expect(engine.seeks == [40])
        #expect(!engine.isPlaying)
        await player.togglePlayPause()
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
        #expect(engine.seeks == [40], "it plays on from there")
    }

    @Test func playsAFileFromWhereItWasLeft() async {
        await player.open([Player.Candidate(song)], at: 40)
        #expect(player.status == .playing)
        #expect(player.position == 40)
        #expect(engine.seeks == [40])
        #expect(engine.isPlaying)
    }

    @Test func opensAFileAtItsStartIfItWasLeftAtItsEnd() async {
        await player.open([Player.Candidate(song)], at: 100, paused: true)
        #expect(player.status == .paused)
        #expect(player.position == 0)
        #expect(engine.seeks.isEmpty)
    }

    /// The place was in the first file.
    @Test func startsAnotherFileAtItsStart() async {
        engine.refuses = ["Song.flac"]
        await player.open([Player.Candidate(song), Player.Candidate(other)], at: 40)
        #expect(player.fileName == "Other.mp3")
        #expect(player.position == 0)
        #expect(engine.seeks.isEmpty)
    }

    /// The rest are not tried, and nothing is said.
    @Test func triesNoMoreFilesOnceOneGivesUp() async {
        engine.refuses = ["Song.flac"]
        var tried: [Int] = []
        await player.open(
            [
                Player.Candidate(song),
                Player.Candidate(name: "Gone.mp3") { throw Player.GaveUp() },
                Player.Candidate(other),
            ],
            afterProblem: true,
            refused: { index, _, _ in
                tried.append(index)
                return true
            })
        #expect(tried == [0])
        #expect(player.fileName == nil)
        #expect(player.problem == nil)
        #expect(engine.opens == 1)
    }

    @Test func aFileThatIsOpenedPausedCanStillFail() async {
        await player.open([Player.Candidate(song)], at: 40, paused: true)
        engine.send(.failed(reason: "It is damaged."))
        await until { player.status == .noFilePlaying }
        #expect(player.problem == .couldNotPlay(fileName: "Song.flac", reason: "It is damaged."))
    }

    @Test func knowsTheTimes() async {
        #expect(player.position == 0)
        #expect(player.duration == 0)
        await player.open(song)
        #expect(player.duration == 100)
        engine.time = 12
        await until { player.position == 12 }
    }

    @Test func staysWhereItWasPaused() async {
        await player.open(song)
        engine.time = 12
        await player.togglePlayPause()
        #expect(player.position == 12)
    }

    @Test func aNewFileStartsAtItsStart() async {
        await player.open(song)
        engine.time = 12
        await until { player.position == 12 }
        engine.duration = 50
        await player.open(other)
        #expect(player.position == 0)
        #expect(player.duration == 50)
    }

    @Test func seeksWhilePlaying() async {
        await player.open(song)
        player.seek(to: 40)
        #expect(player.position == 40)
        await until { engine.time == 40 }
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
    }

    @Test func seeksWhilePausedWithoutPlaying() async {
        await player.open(song)
        await player.togglePlayPause()
        player.seek(to: 40)
        await until { engine.time == 40 }
        #expect(player.position == 40)
        #expect(player.status == .paused)
        #expect(!engine.isPlaying)
    }

    @Test func staysInsideTheFile() async {
        await player.open(song)
        await player.togglePlayPause()
        player.seek(to: -5)
        #expect(player.position == 0)
        player.seek(to: 500)
        #expect(player.position == 100)
    }

    @Test func doesNotSeekWithNoFile() async {
        player.seek(to: 40)
        #expect(player.position == 0)
        #expect(engine.seeks.isEmpty)
    }

    /// A drag asks for many places, faster than an engine can go to them. It
    /// goes to the latest, not to each in turn.
    @Test func skipsPlacesTheSliderHasLeft() async {
        await player.open(song)
        engine.holdsSeeks = true
        player.seek(to: 10)
        await until { engine.isHoldingSeek }
        player.seek(to: 20)
        player.seek(to: 30)
        engine.holdsSeeks = false
        engine.finishSeeking()
        await until { engine.time == 30 }
        #expect(engine.seeks == [10, 30])
    }

    /// Or the slider would jump back to where the music still is.
    @Test func showsWhereItIsGoingUntilItGetsThere() async throws {
        await player.open(song)
        engine.time = 5
        engine.holdsSeeks = true
        player.seek(to: 40)
        await until { engine.isHoldingSeek }
        try await Task.sleep(for: .milliseconds(300))
        #expect(player.position == 40)
        engine.finishSeeking()
    }

    @Test func playsFromTheStartAfterTheEnd() async {
        await player.open(song)
        engine.reachEnd()
        await until { player.status == .paused }
        #expect(player.position == 100)
        await player.togglePlayPause()
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
        #expect(engine.seeks == [0])
    }

    @Test func playsFromWhereItWasMovedToAfterTheEnd() async {
        await player.open(song)
        engine.reachEnd()
        await until { player.status == .paused }
        player.seek(to: 40)
        await until { engine.time == 40 }
        await player.togglePlayPause()
        #expect(engine.seeks == [40])
        #expect(engine.isPlaying)
    }

    @Test func playsOnWhenDraggedToTheEndAndBack() async {
        await player.open(song)
        player.beginDragging()
        player.seek(to: 100)
        await until { engine.time == 100 }
        engine.reachEnd()
        player.seek(to: 40)
        await until { engine.time == 40 && engine.isPlaying }
        player.endDragging()
        #expect(player.status == .playing)
    }

    @Test func isPausedWhenLetGoAtTheEnd() async {
        await player.open(song)
        player.beginDragging()
        player.seek(to: 100)
        await until { engine.time == 100 }
        engine.reachEnd()
        player.endDragging()
        await until { player.status == .paused }
        #expect(player.position == 100)
        #expect(!engine.isPlaying)
    }

    /// An engine takes a moment to make a sound after it has moved. If it is
    /// moved again at once, for as long as a drag lasts, nothing is heard.
    @Test func isHeardAtEachPlaceItIsDraggedTo() async throws {
        await player.open(song)
        player.beginDragging()
        player.seek(to: 10)
        await until { engine.time == 10 }
        player.seek(to: 20)
        try await Task.sleep(for: .milliseconds(100))
        #expect(engine.seeks == [10], "it moved on before it was heard")
        engine.time = 10.5
        await until { engine.seeks == [10, 20] }
    }

    @Test func goesStraightThereWhenLetGo() async {
        await player.open(song)
        player.beginDragging()
        player.seek(to: 10)
        await until { engine.time == 10 }
        player.seek(to: 20)
        player.endDragging()
        let start = ContinuousClock.now
        await until { engine.time == 20 }
        #expect(ContinuousClock.now - start < .milliseconds(500))
    }

    /// There is nothing to hear, so nothing to wait for.
    @Test func doesNotWaitToBeHeardWhilePaused() async {
        await player.open(song)
        await player.togglePlayPause()
        player.beginDragging()
        player.seek(to: 10)
        await until { engine.time == 10 }
        player.seek(to: 20)
        let start = ContinuousClock.now
        await until { engine.time == 20 }
        #expect(ContinuousClock.now - start < .milliseconds(500))
    }

    @Test func endsWhileTheSliderIsHeldNearTheEnd() async throws {
        await player.open(song)
        player.beginDragging()
        player.seek(to: 99)
        await until { engine.time == 99 && engine.isPlaying }
        try await Task.sleep(for: .milliseconds(50))
        engine.reachEnd()
        await until { player.position == 100 }
        player.endDragging()
        await until { player.status == .paused }
        #expect(!engine.isPlaying)
    }

    // MARK: Going straight on to the next file

    private static let first = URL(filePath: "/First.mp3")
    private static let second = URL(filePath: "/Second.mp3")

    @Test func showsTheFileThatTheEngineWentOnTo() async {
        await player.open(Self.first)
        await player.prepare(Self.second, named: "Second")
        engine.time = 99
        await until { player.position == 99 }
        engine.duration = 50
        engine.reachEnd()
        await until { player.fileName == "Second" }
        #expect(player.duration == 50)
        #expect(player.position < 99)
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
        engine.reachEnd()
        await until { player.status == .paused }
    }

    @Test func staysPausedIfTheEngineHadJustGoneOn() async {
        await player.open(Self.first)
        await player.prepare(Self.second, named: "Second")
        engine.reachEnd()
        await player.togglePlayPause()
        await until { player.fileName == "Second" }
        #expect(player.status == .paused)
        #expect(!engine.isPlaying)
    }

    /// The slider can still be dragged back from the end.
    @Test func doesNotGoOnDuringADrag() async {
        await player.open(Self.first)
        await player.prepare(Self.second, named: "Second")
        player.beginDragging()
        await until { engine.next == nil }
        player.endDragging()
        await until { engine.next == Self.second }
    }
}
