//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import MusicCore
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

    @Test func pausesAndPlays() async {
        await player.open(song)
        await player.togglePlayPause()
        #expect(player.status == .paused)
        #expect(!engine.isPlaying)
        await player.togglePlayPause()
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
    }

    @Test func saysWhichFileCouldNotBeOpened() async {
        engine.refuses = ["Other.mp3"]
        await player.open(song)
        await player.open(other)
        #expect(player.status == .couldNotOpen)
        #expect(player.fileName == "Other.mp3")
        #expect(!player.canPlayOrPause)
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

    @Test func saysWhenAFileStopsPlaying() async {
        await player.open(song)
        engine.send(.failed)
        await until { player.status == .couldNotPlay }
        #expect(!player.canPlayOrPause)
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

    // MARK: Time and position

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

    @Test func aFileThatCouldNotBeOpenedHasNoTimes() async {
        engine.refuses = ["Other.mp3"]
        await player.open(song)
        engine.time = 12
        await until { player.position == 12 }
        await player.open(other)
        #expect(player.position == 0)
        #expect(player.duration == 0)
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
}
