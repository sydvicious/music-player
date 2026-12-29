//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PlaybackListTests {
    private let engine = FakeEngine()
    private let folder: TemporaryFolder
    private let library = Library(file: nil)
    private let player: Player
    private let list: PlaybackList

    init() throws {
        folder = try TemporaryFolder("A.mp3", "B.mp3", "C.mp3", "Notes.txt")
        player = Player(engine: engine)
        list = PlaybackList(player: player, library: library)
    }

    private func add(_ names: String...) async {
        await list.add(names.map { folder["\($0).mp3"] }, includingSubfolders: true)
    }

    private var names: [String] { list.tracks.map(\.name) }
    private var unplayable: [String] { list.tracks.filter { $0.problem == .unplayable }.map(\.name) }
    private var current: String? { list.tracks.first { $0.id == list.currentID }?.name }

    private func id(_ name: String) throws -> Library.Track.ID {
        try #require(list.tracks.first { $0.name == "\(name).mp3" }).id
    }

    private func delete(_ name: String) throws {
        try FileManager.default.removeItem(at: folder["\(name).mp3"])
    }

    /// The names of the tracks in the library itself.
    private func saved() async throws -> [String] { try await library.tracks().map(\.name) }

    /// The list scrolls to a new track unless something else is selected. The
    /// tracks are 1, which was playing, and 2, which is now.
    @Test(arguments: [
        ([], true), ([1], true), ([2], true), ([3], false), ([1, 2], false), ([1, 3], false),
    ] as [(Set<Library.Track.ID>, Bool)])
    func followsTheTrackUnlessSomethingElseIsSelected(selection: Set<Library.Track.ID>, follows: Bool) {
        #expect(PlaybackList.follows(from: 1, to: 2, selection: selection) == follows)
    }

    @Test func startsEmpty() async {
        #expect(!list.isLoaded)
        await list.load()
        #expect(list.isLoaded)
        #expect(list.tracks.isEmpty)
        #expect(list.currentID == nil)
        #expect(!list.canPlayOrPause)
    }

    @Test func showsTheLibraryWithoutPlayingIt() async throws {
        try await library.add(await findMusic(in: [folder["A.mp3"], folder["B.mp3"]], includingSubfolders: true))
        await list.load()
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(player.status == .noFile)
        #expect(list.canPlayOrPause)
    }

    @Test func startsAFreshTableOnlyWhenAnEmptyListFills() async {
        let empty = list.arrangement
        await add("A")
        let filled = list.arrangement
        #expect(filled != empty)
        await add("B")
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(list.arrangement == filled)
    }

    @Test func saysWhenTheLibraryCannotBeRead() async throws {
        let list = PlaybackList(player: player, library: Library(file: folder["A.mp3/Library.sqlite"]))
        await list.load()
        guard case .couldNotUseLibrary = list.problem else {
            Issue.record("The problem is \(String(describing: list.problem))")
            return
        }
        #expect(!list.isLoaded)
    }

    // MARK: Adding

    @Test func playsTheFirstTrackWhenItWasEmpty() async throws {
        await add("A", "B")
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(current == "A.mp3")
        #expect(player.status == .playing)
        #expect(engine.openFile == "A.mp3")
        #expect(try await saved() == ["A.mp3", "B.mp3"])
    }

    @Test func onlyAddsWhenItWasNotEmpty() async {
        await add("A")
        await list.togglePlayPause()
        await add("B")
        await add("A")
        #expect(names == ["A.mp3", "B.mp3", "A.mp3"])
        #expect(list.currentID == list.tracks[0].id)
        #expect(player.status == .paused)
    }

    @Test func saysWhenThereIsNoMusicInWhatWasOpened() async {
        await list.add([folder["Notes.txt"]], includingSubfolders: true)
        #expect(list.tracks.isEmpty)
        #expect(list.problem == .noMusicFound)
        #expect(list.problem?.title == "My Music Library cannot find any valid music files.")
        #expect(list.problem?.reason == "")
        list.dismissProblem()
        #expect(list.problem == nil)
    }

    // MARK: Playing

    @Test func playsAnyTrack() async throws {
        await add("A", "B", "C")
        await list.play(try id("C"))
        #expect(current == "C.mp3")
        #expect(engine.openFile == "C.mp3")
    }

    @Test func playsTheNextTrackWhenOneEnds() async {
        await add("A", "B")
        engine.reachEnd()
        await until { current == "B.mp3" && engine.isPlaying }
        #expect(names == ["A.mp3", "B.mp3"])
    }

    @Test func stopsAfterTheLastTrack() async throws {
        await add("A", "B")
        await list.play(try id("B"))
        engine.reachEnd()
        await until { player.status == .paused }
        try await Task.sleep(for: .milliseconds(50))
        #expect(current == "B.mp3")
        #expect(player.status == .paused)
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(list.problem == nil)
    }

    @Test func startsATrackFromItsBeginning() async throws {
        await add("A", "B")
        engine.time = 12
        await until { player.position == 12 }
        await list.play(try id("B"))
        await list.play(try id("A"))
        #expect(player.position == 0)
        #expect(engine.seeks.isEmpty)
    }

    @Test func playsFromTheTopWhenNothingIsOpen() async {
        await add("A", "B")
        await player.close()
        await list.togglePlayPause()
        #expect(current == "A.mp3")
        #expect(player.status == .playing)
    }

    // MARK: Next and Previous

    @Test func goesToTheNextTrack() async {
        await add("A", "B", "C")
        await list.goToNext()
        #expect(current == "B.mp3")
        #expect(player.status == .playing)
    }

    @Test func playsWhenItGoesToATrackWhilePaused() async throws {
        await add("A", "B", "C")
        await list.togglePlayPause()
        await list.goToNext()
        #expect(current == "B.mp3")
        #expect(player.status == .playing && engine.isPlaying)
        await list.togglePlayPause()
        await list.goToPrevious()
        #expect(current == "A.mp3")
        #expect(player.status == .playing && engine.isPlaying)
    }

    @Test func hasNoNextAfterTheLastTrack() async throws {
        #expect(!list.canGoToNext)
        #expect(!list.canGoToPrevious)
        await add("A", "B")
        #expect(list.canGoToNext)
        #expect(list.canGoToPrevious)
        await list.goToNext()
        #expect(!list.canGoToNext)
        #expect(list.canGoToPrevious)
        await list.goToNext()
        #expect(current == "B.mp3")
        #expect(player.status == .playing)
    }

    @Test func goesBackToTheStartOrToTheTrackBefore() async throws {
        await add("A", "B")
        await list.goToNext()
        engine.time = 3.5
        await until { player.position == 3.5 }
        await list.goToPrevious()
        #expect(current == "B.mp3")
        #expect(player.position == 0)
        await until { engine.seeks == [0] }
        await list.goToPrevious()
        #expect(current == "A.mp3")
    }

    @Test func goesToTheTrackBeforeInTheFirstThreeSeconds() async throws {
        await add("A", "B")
        await list.goToNext()
        engine.time = 3
        await until { player.position == 3 }
        await list.goToPrevious()
        #expect(current == "A.mp3")
    }

    @Test func alwaysRestartsTheFirstTrack() async {
        await add("A", "B")
        engine.time = 2
        await until { player.position == 2 }
        await list.togglePlayPause()
        await list.goToPrevious()
        #expect(current == "A.mp3")
        #expect(player.position == 0)
        #expect(player.status == .playing)
        await until { engine.seeks == [0] && engine.isPlaying }
    }

    @Test func skipsTracksThatCannotBePlayed() async throws {
        engine.refuses = ["B.mp3"]
        await add("A", "B", "C")
        await list.play(try id("B"))
        #expect(current == "C.mp3")
        list.dismissProblem()
        await list.goToPrevious()
        #expect(current == "A.mp3")
        await list.goToNext()
        #expect(current == "C.mp3")
        #expect(list.problem == nil)
        #expect(!list.canGoToNext)
    }

    /// Going back past one that turns out not to open goes to the one that played
    /// before that.
    @Test func goesFurtherBackPastATrackThatCannotBeOpened() async throws {
        await add("A", "B", "C")
        await list.goToNext()
        await list.goToNext()
        engine.refuses = ["B.mp3"]
        await list.goToPrevious()
        #expect(current == "A.mp3")
        #expect(list.problem == problemWithB)
    }

    /// Each press counts, even if a slow drive has not opened the last one yet.
    @Test func goesOnFromATrackThatIsStillOpening() async throws {
        await add("A", "B", "C")
        engine.holds = ["B.mp3"]
        let first = Task { await list.goToNext() }
        await until { engine.isHolding("B.mp3") }
        await list.goToNext()
        #expect(current == "C.mp3")
        engine.finishOpening("B.mp3")
        await first.value
        #expect(current == "C.mp3")
        #expect(!list.canGoToNext)
        engine.holds = []
        await list.goToPrevious()
        #expect(current == "B.mp3")
    }

    // MARK: What the panel says

    @Test func saysWhatIsPlaying() async throws {
        #expect(list.nowPlaying == NowPlayingLines(title: "(no track playing)", artist: "", album: ""))
        await add("A", "B")
        #expect(list.nowPlaying == NowPlayingLines(title: "A.mp3", artist: "", album: ""))
        await list.togglePlayPause()
        #expect(list.nowPlaying.title == "A.mp3")
        await list.remove([try id("A")])
        #expect(list.nowPlaying.title == "(no track playing)")
    }

    @Test(arguments: [
        (Tags(title: "T", artist: "A", album: "B"), "T", "A", "B"),
        (Tags(title: "T"), "T", "", ""),
        (Tags(artist: "A"), "Song.mp3", "A", ""),
        (Tags(title: "T", artist: "A", composer: "C", genre: "Rock"), "T", "A", ""),
        (Tags(title: "T", artist: "A", composer: "C", genre: "Classical"), "T", "A - C", ""),
        (Tags(title: "T", artist: "A", composer: "C", genre: "classical"), "T", "A - C", ""),
        (Tags(title: "T", artist: "A", genre: "Classical"), "T", "A", ""),
        (Tags(title: "T", composer: "C", genre: "Classical"), "T", "", ""),
    ])
    func saysWhatTheTagsSay(tags: Tags, title: String, artist: String, album: String) {
        #expect(NowPlayingLines(tags, name: "Song.mp3") == NowPlayingLines(title: title, artist: artist, album: album))
    }

    // MARK: Getting the next track ready

    @Test func getsTheNextTrackReadyWhenOneStarts() async {
        await add("A", "B", "C")
        await until { engine.prepared == ["B.mp3"] }
        #expect(engine.openFile == "A.mp3")
        #expect(engine.isPlaying)
        engine.reachEnd()
        await until { engine.prepared == ["B.mp3", "C.mp3"] }
        #expect(current == "B.mp3")
    }

    @Test func followsTheEngineToTheNextTrack() async {
        await add("A", "B", "C")
        await until { engine.next?.lastPathComponent == "B.mp3" }
        engine.reachEnd()
        await until { current == "B.mp3" }
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
        #expect(engine.opens == 1, "it opened a file that was already playing")
        await until { engine.next?.lastPathComponent == "C.mp3" }
    }

    @Test func hasNothingReadyAfterTheLastTrack() async throws {
        await add("A", "B")
        await until { engine.next != nil }
        await list.remove([try id("B")])
        await until { engine.next == nil }
        engine.reachEnd()
        await until { player.status == .paused }
        #expect(current == "A.mp3")
    }

    /// The list can change at the moment that the engine goes on.
    @Test func playsTheRightTrackIfTheEngineWentOnToAnother() async {
        await add("A", "B")
        await until { engine.next != nil }
        engine.send(.wentOn(to: URL(filePath: "/Removed.mp3"), duration: 100))
        await until { current == "B.mp3" && engine.openFile == "B.mp3" }
        #expect(player.status == .playing)
    }

    @Test func getsAnotherTrackReadyWhenTheNextOneChanges() async throws {
        await add("A", "B", "C")
        await until { engine.prepared == ["B.mp3"] }
        await list.remove([try id("B")])
        await until { engine.prepared == ["B.mp3", "C.mp3"] }
        await list.remove([try id("C")])
        await add("B")
        await until { engine.prepared == ["B.mp3", "C.mp3", "B.mp3"] }
        #expect(current == "A.mp3")
    }

    @Test func getsATrackReadyOnlyOnce() async throws {
        await add("A", "B")
        await until { engine.prepared == ["B.mp3"] }
        await add("C")
        try await Task.sleep(for: .milliseconds(50))
        #expect(engine.prepared == ["B.mp3"])
    }

    // MARK: Tracks that cannot be played

    /// What the alert says when B is refused.
    private let problemWithB = PlaybackProblem.couldNotOpen(fileName: "B.mp3", reason: "It is not music.")

    @Test func goesOnPastATrackThatCannotBeOpened() async throws {
        engine.refuses = ["B.mp3"]
        await add("A", "B", "C")
        engine.reachEnd()
        await until { current == "C.mp3" && unplayable == ["B.mp3"] }
        #expect(player.status == .playing)
        #expect(list.problem == problemWithB)
        #expect(names == ["A.mp3", "B.mp3", "C.mp3"])
        #expect(try await library.tracks().map(\.problem) == [nil, .unplayable, nil])
    }

    @Test func goesOnPastAChosenTrackThatCannotBeOpened() async throws {
        engine.refuses = ["B.mp3"]
        await add("A", "B", "C")
        await list.play(try id("B"))
        #expect(list.problem == problemWithB)
        #expect(current == "C.mp3")
        #expect(player.status == .playing)
        #expect(unplayable == ["B.mp3"])
    }

    @Test func keepsPlayingWhenNoneAreLeftAfterAChosenTrack() async throws {
        engine.refuses = ["B.mp3"]
        await add("A", "B")
        await list.play(try id("B"))
        #expect(list.problem == problemWithB)
        #expect(current == "A.mp3")
        #expect(player.status == .playing)
        #expect(unplayable == ["B.mp3"])
    }

    @Test func stopsWhenNoneThatAreLeftCanBeOpened() async throws {
        engine.refuses = ["B.mp3", "C.mp3"]
        await add("A", "B", "C")
        engine.reachEnd()
        await until { unplayable == ["B.mp3", "C.mp3"] }
        #expect(list.problem == problemWithB)
        #expect(current == "A.mp3")
        #expect(player.status == .paused)
    }

    @Test func marksATrackWhoseFileIsMissing() async throws {
        engine.refuses = ["B.mp3"]
        await add("A", "B", "C")
        try delete("B")
        await list.play(try id("B"))
        #expect(list.problem != nil)
        #expect(current == "C.mp3")
        #expect(list.tracks.map(\.problem) == [nil, .missing, nil])
        #expect(try await library.tracks().map(\.problem) == [nil, .missing, nil])
    }

    @Test func goesOnPastATrackThatFailsWhilePlaying() async throws {
        await add("A", "B")
        engine.send(.failed(reason: "It is damaged."))
        await until { current == "B.mp3" && unplayable == ["A.mp3"] }
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
        #expect(list.problem == .couldNotPlay(fileName: "A.mp3", reason: "It is damaged."))
        #expect(names == ["A.mp3", "B.mp3"])
    }

    @Test func stopsWhenTheLastTrackFailsWhilePlaying() async throws {
        await add("A", "B")
        await list.play(try id("B"))
        engine.send(.failed(reason: "It is damaged."))
        await until { unplayable == ["B.mp3"] }
        #expect(list.currentID == nil)
        #expect(player.status == .noFilePlaying)
        #expect(engine.openFile == nil)
    }

    /// One alert is enough when a drive is disconnected.
    @Test func reportsOnlyTheFirstOfSeveralFailures() async throws {
        await add("A", "B")
        try delete("A")
        try delete("B")
        engine.send(.failed(reason: "The disk is gone."))
        await until { list.problem != nil }
        try await Task.sleep(for: .milliseconds(100))
        #expect(list.problem == .couldNotPlay(fileName: "A.mp3", reason: "The disk is gone."))
        #expect(names == ["A.mp3", "B.mp3"])
        #expect(list.currentID == nil)
        #expect(player.status == .noFilePlaying)
    }

    @Test func playsWhatWasChosenWhenAnotherFails() async throws {
        await add("A", "B", "C")
        engine.holds = ["C.mp3"]
        let chosen = try id("C")
        let choosing = Task { await list.play(chosen) }
        await until { engine.isHolding("C.mp3") }
        engine.send(.failed(reason: "It is damaged."))
        await until { unplayable == ["A.mp3"] }
        engine.finishOpening("C.mp3")
        await choosing.value
        #expect(current == "C.mp3")
        #expect(engine.openFile == "C.mp3")
        #expect(player.status == .playing)
    }

    // MARK: Removing

    @Test func removesTracks() async throws {
        await add("A", "B", "C")
        await list.remove([try id("B"), try id("C")])
        #expect(names == ["A.mp3"])
        #expect(current == "A.mp3")
        #expect(player.status == .playing)
        #expect(try await saved() == ["A.mp3"])
    }

    @Test func stopsATrackThatIsRemoved() async throws {
        await add("A", "B")
        await list.remove([try id("A")])
        #expect(names == ["B.mp3"])
        #expect(list.currentID == nil)
        #expect(player.status == .noFile)
        #expect(engine.openFile == nil)
    }
}
