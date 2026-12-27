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
}
