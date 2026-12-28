//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import MusicCore
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PlaybackListTests {
    private let engine = FakeEngine()
    private let player: Player
    private let list: PlaybackList

    init() {
        player = Player(engine: engine)
        list = PlaybackList(player: player)
    }

    private func files(_ names: String...) -> [URL] {
        names.map { URL(filePath: "/Music/\($0).mp3") }
    }

    private var names: [String] { list.tracks.map(\.name) }
    private var current: String? { list.tracks.first { $0.id == list.currentID }?.name }

    private func play(_ name: String) async throws {
        await list.play(try #require(list.tracks.first { $0.name == "\(name).mp3" }).id)
    }

    @Test func startsEmpty() {
        #expect(list.tracks.isEmpty)
        #expect(list.currentID == nil)
        #expect(!list.canPlayOrPause)
    }

    // MARK: Adding

    @Test func playsTheFirstTrackWhenItWasEmpty() async {
        await list.append(files("A", "B"))
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(current == "A.mp3")
        #expect(player.status == .playing)
        #expect(engine.openFile == "A.mp3")
    }

    @Test func onlyAddsWhenItWasNotEmpty() async {
        await list.append(files("A"))
        await list.append(files("B"))
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(current == "A.mp3")
    }

    @Test func doesNotStartPlayingWhenAddingWhilePaused() async {
        await list.append(files("A"))
        await list.togglePlayPause()
        await list.append(files("B"))
        #expect(player.status == .paused)
        #expect(current == "A.mp3")
    }

    @Test func saysWhenThereIsNoMusicInWhatWasOpened() async {
        await list.add([URL(filePath: "/nowhere/\(UUID().uuidString)")], includingSubfolders: true)
        #expect(list.tracks.isEmpty)
        #expect(list.problem == .noMusicFound)
        list.dismissProblem()
        #expect(list.problem == nil)
    }

    @Test func addsTheMusicInAFolder() async throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: folder.appending(path: "A.mp3"))
        await list.add([folder], includingSubfolders: true)
        #expect(names == ["A.mp3"])
        #expect(player.status == .playing)
    }

    // MARK: Playing

    @Test func playsAnyTrack() async throws {
        await list.append(files("A", "B", "C"))
        try await play("C")
        #expect(current == "C.mp3")
        #expect(engine.openFile == "C.mp3")
        #expect(names == ["A.mp3", "B.mp3", "C.mp3"])
    }

    @Test func takesATrackOffWhenItEndsAndPlaysTheOneAfterIt() async throws {
        await list.append(files("A", "B", "C"))
        try await play("B")
        engine.reachEnd()
        await until { engine.openFile == "C.mp3" && current == "C.mp3" }
        #expect(names == ["A.mp3", "C.mp3"])
        #expect(player.status == .playing)
    }

    @Test func goesBackToTheTopAfterTheLastTrack() async throws {
        await list.append(files("A", "B"))
        try await play("B")
        engine.reachEnd()
        await until { current == "A.mp3" }
        #expect(names == ["A.mp3"])
        #expect(player.status == .playing)
    }

    @Test func isEmptyWhenEveryTrackHasPlayed() async {
        await list.append(files("A"))
        engine.reachEnd()
        await until { list.tracks.isEmpty && player.status == .noFile }
        #expect(player.fileName == nil)
        #expect(engine.openFile == nil)
        #expect(!list.canPlayOrPause)
        await list.append(files("B"))
        #expect(current == "B.mp3")
        #expect(player.status == .playing)
    }

    @Test func picksUpWhereItLeftOff() async throws {
        await list.append(files("A", "B"))
        engine.time = 12
        await until { player.position == 12 }
        try await play("B")
        #expect(player.position == 0)
        engine.reachEnd()
        await until { current == "A.mp3" && engine.isPlaying }
        #expect(engine.time == 12)
        #expect(player.position == 12)
    }

    // MARK: Files that cannot be opened

    @Test func passesOverATrackThatCannotBeOpened() async {
        engine.refuses = ["B.mp3"]
        await list.append(files("A", "B", "C"))
        engine.reachEnd()
        await until { current == "C.mp3" }
        #expect(list.problem == nil)
        #expect(names == ["C.mp3"])
    }

    @Test func leavesOutTracksThatCannotBeOpenedBeforeTheFirstThatCan() async {
        engine.refuses = ["A.mp3"]
        await list.append(files("A", "B", "C"))
        #expect(names == ["B.mp3", "C.mp3"])
        #expect(current == "B.mp3")
        #expect(list.problem == nil)
    }

    /// It was asked for by name, so it does not play something else instead.
    @Test func reportsAChosenTrackThatCannotBeOpened() async throws {
        engine.refuses = ["B.mp3"]
        await list.append(files("A", "B", "C"))
        try await play("B")
        #expect(list.problem == .couldNotOpen(fileName: "B.mp3", reason: "It is not music."))
        #expect(current == "A.mp3")
        #expect(player.status == .playing)
        #expect(names == ["A.mp3", "C.mp3"])
    }

    @Test func stopsWhenNoTrackThatIsLeftCanBeOpened() async {
        engine.refuses = ["B.mp3", "C.mp3"]
        await list.append(files("A", "B", "C"))
        engine.reachEnd()
        await until { list.problem != nil && player.status == .noFile }
        #expect(list.problem == .couldNotOpen(fileName: "B.mp3", reason: "It is not music."))
        #expect(names.isEmpty)
        #expect(list.currentID == nil)
    }

    @Test func hasNoCurrentTrackAfterAPlaybackError() async {
        await list.append(files("A", "B"))
        engine.send(.failed(reason: "The disk is gone."))
        await until { list.problem != nil }
        #expect(list.currentID == nil)
        #expect(player.status == .noFilePlaying)
        #expect(names == ["B.mp3"])
    }

    @Test func playsFromTheTopWhenNothingIsOpen() async {
        await list.append(files("A", "B"))
        engine.send(.failed(reason: "The disk is gone."))
        await until { player.status == .noFilePlaying }
        #expect(list.canPlayOrPause)
        await list.togglePlayPause()
        #expect(current == "B.mp3")
        #expect(player.status == .playing)
    }
}
