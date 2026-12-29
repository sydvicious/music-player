//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

/// Playing through the queue. The library has tracks A to F.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PlaybackQueueTests {
    private let engine = FakeEngine()
    private let folder: TemporaryFolder
    private let library: Library
    private let player: Player
    private let list: PlaybackList

    init() async throws {
        folder = try TemporaryFolder("A.mp3", "B.mp3", "C.mp3", "D.mp3", "E.mp3", "F.mp3")
        library = Library(file: folder["Library/Library.sqlite"])
        player = Player(engine: engine)
        list = PlaybackList(player: player, library: library)
        await list.load()
        // A plays.
        await list.add(["A", "B", "C", "D", "E", "F"].map { folder["\($0).mp3"] }, includingSubfolders: true)
    }

    private var current: String? { name(of: list.currentID) }
    private var queued: [String] { list.queued.map { name(of: $0.track.id) ?? "" } }
    private var automatic: [String] { list.automatic.map { name(of: $0.id) ?? "" } }

    private func name(of id: Library.Track.ID?) -> String? {
        list.tracks.first { $0.id == id }.map { String($0.name.dropLast(4)) }
    }

    private func id(_ name: String) throws -> Library.Track.ID {
        try #require(list.tracks.first { $0.name == "\(name).mp3" }).id
    }

    private func ids(_ names: String...) throws -> Set<Library.Track.ID> { Set(try names.map(id)) }

    /// Another launch of the app, with the same library.
    private func launchAgain(refusing refused: Set<String> = []) async -> (PlaybackList, FakeEngine) {
        await list.save()
        let engine = FakeEngine()
        engine.refuses = refused
        let list = PlaybackList(player: Player(engine: engine), library: Library(file: folder["Library/Library.sqlite"]))
        await list.load()
        return (list, engine)
    }

    // MARK: The two sections

    @Test func showsWhatFollowsInTheList() async throws {
        #expect(current == "A")
        #expect(queued.isEmpty)
        #expect(automatic == ["B", "C", "D", "E", "F"])
        await list.play(try id("D"))
        #expect(automatic == ["E", "F"])
    }

    @Test func playsQueuedTracksBeforeTheRestOfTheList() async throws {
        await list.playNext(try ids("E"))
        await list.playNext(try ids("D", "C"))
        #expect(queued == ["C", "D", "E"], "those put in together are in the order of the list")
        #expect(automatic.first == "B")
        engine.reachEnd()
        await until { current == "C" }
        #expect(queued == ["D", "E"])
        await list.goToNext()
        await list.goToNext()
        #expect(current == "E")
        #expect(queued.isEmpty)
        await list.goToNext()
        #expect(current == "B")
        #expect(automatic == ["C", "D", "E", "F"])
    }

    @Test func addsToTheBottomOfTheQueue() async throws {
        await list.playNext(try ids("E"))
        await list.addToQueue(try ids("C", "B"))
        await list.addToQueue(try ids("E"))
        #expect(queued == ["E", "B", "C", "E"])
    }

    // MARK: Starting from the queue

    @Test(arguments: [true, false])
    func startsPlayingWhenTracksAreQueuedAndNothingIsPlaying(atTheTop: Bool) async throws {
        await player.close()
        #expect(list.currentID == nil)
        if atTheTop { await list.playNext(try ids("D", "E")) } else { await list.addToQueue(try ids("D", "E")) }
        #expect(current == "D")
        #expect(player.status == .playing)
        #expect(queued == ["E"])
        #expect(automatic.first == "B", "the automatic section kept its place")
    }

    @Test func startsFromTheTopOfTheQueue() async throws {
        await list.addToQueue(try ids("D"))
        await player.close()
        await list.addToQueue(try ids("E"))
        #expect(current == "D")
        #expect(queued == ["E"])
    }

    @Test func doesNotStartWhileATrackIsPaused() async throws {
        await list.togglePlayPause()
        await list.playNext(try ids("D"))
        #expect(current == "A")
        #expect(player.status == .paused)
        #expect(queued == ["D"])
    }

    /// Its drive may be back, for one, before the library has found that out.
    @Test func startsWithAQueuedTrackEvenIfItIsMarkedAsHavingAProblem() async throws {
        engine.refuses = ["D.mp3"]
        await list.play(try id("D"))
        list.dismissProblem()
        engine.refuses = []
        await player.close()
        await list.playNext(try ids("D"))
        #expect(current == "D")
        #expect(queued.isEmpty)
        #expect(list.problem == nil)
    }

    @Test func getsAQueuedTrackReadyToFollow() async throws {
        await until { engine.prepared == ["B.mp3"] }
        await list.playNext(try ids("E"))
        await until { engine.prepared == ["B.mp3", "E.mp3"] }
        list.removeQueued([list.queued[0].id])
        await until { engine.prepared == ["B.mp3", "E.mp3", "B.mp3"] }
    }

    @Test func hasANextTrackWhileAnyIsQueued() async throws {
        await list.play(try id("F"))
        #expect(!list.canGoToNext)
        await list.addToQueue(try ids("B"))
        #expect(list.canGoToNext)
        engine.reachEnd()
        await until { current == "B" }
        #expect(!list.canGoToNext)
        #expect(automatic.isEmpty, "the automatic section is still at the end of the list")
    }

    /// The player may have gone on to the track that was lined up before, in the
    /// moment before the list hears of it. That track is the one that plays.
    @Test func playsTheTrackThatWasLinedUpWhenAnotherIsMovedAheadJustAsThePlayerGoesOn() async throws {
        await list.playNext(try ids("D", "E"))
        await until { engine.next?.lastPathComponent == "D.mp3" }
        engine.reachEnd()
        list.moveQueuedToTop([list.queued[1].id])
        await until { player.fileName == "D.mp3" }
        #expect(current == "D")
        #expect(queued == ["E"])
        await until { engine.next?.lastPathComponent == "E.mp3" }
        engine.reachEnd()
        await until { current == "E" }
        #expect(automatic.first == "B")
    }

    @Test func playsAQueuedTrackThatIsRemovedJustAsThePlayerGoesOnToIt() async throws {
        await list.playNext(try ids("E"))
        await until { engine.next?.lastPathComponent == "E.mp3" }
        engine.reachEnd()
        list.removeQueued([list.queued[0].id])
        await until { player.fileName == "E.mp3" }
        #expect(current == "E")
        #expect(queued.isEmpty)
        #expect(automatic.first == "B", "the automatic section keeps its place")
        await until { engine.next?.lastPathComponent == "B.mp3" }
        engine.reachEnd()
        await until { current == "B" }
    }

    /// The player may go on to a track in the moment before it can be told that
    /// the track is not to follow any more. Then that track is playing.
    @Test(arguments: [false, true])
    func playsAQueuedTrackThatThePlayerGoesOnToJustAfterItIsRemoved(isLast: Bool) async throws {
        if isLast { await list.play(try id("F")) }
        await list.playNext(try ids("E"))
        await until { engine.next?.lastPathComponent == "E.mp3" }
        list.removeQueued([list.queued[0].id])
        engine.reachEnd()
        await until { player.fileName == "E.mp3" || !engine.isPlaying }
        #expect(player.fileName == "E.mp3")
        #expect(current == "E")
        #expect(player.status == .playing)
        #expect(engine.isPlaying)
        #expect(queued.isEmpty)
        #expect(automatic.first == (isLast ? nil : "B"), "the automatic section keeps its place")
    }

    @Test func playsAChosenTrackNowAndKeepsTheQueuedOnes() async throws {
        await list.playNext(try ids("E"))
        await list.play(try id("C"))
        #expect(current == "C")
        #expect(queued == ["E"])
        #expect(automatic == ["D", "E", "F"])
    }

    @Test func playsAQueuedTrackNowAndKeepsTheOthers() async throws {
        await list.addToQueue(try ids("D", "E", "F"))
        await list.play(queued: list.queued[1].id)
        #expect(current == "E")
        #expect(queued == ["D", "F"])
        #expect(automatic.first == "B")
    }

    @Test func movesAndRemovesQueuedTracks() async throws {
        await list.addToQueue(try ids("B", "C", "D", "E"))
        let entries = list.queued.map(\.id)
        list.moveQueued([entries[0]], to: 3)
        #expect(queued == ["C", "D", "B", "E"])
        list.moveQueuedToTop([entries[3]])
        #expect(queued == ["E", "C", "D", "B"])
        list.moveQueuedToBottom([entries[1]])
        #expect(queued == ["E", "D", "B", "C"])
        list.removeQueued([entries[2], entries[3]])
        #expect(queued == ["B", "C"])
    }

    /// It stays in the queue, with its status, in case it can be played later.
    @Test func passesOverAQueuedTrackThatCannotBePlayed() async throws {
        engine.refuses = ["D.mp3"]
        await list.addToQueue(try ids("D", "E"))
        await list.goToNext()
        #expect(current == "E")
        #expect(list.problem != nil)
        #expect(queued == ["D"])
        #expect(list.queued[0].track.problem == .unplayable)
        list.dismissProblem()
        await list.goToNext()
        #expect(current == "B")
        #expect(list.problem == nil)
        #expect(queued == ["D"])
    }

    /// Its drive may be back, for one, before the library has found that out.
    @Test func playsAQueuedTrackThatIsMarkedAsHavingAProblemWhenItIsChosen() async throws {
        engine.refuses = ["D.mp3"]
        await list.play(try id("D"))
        list.dismissProblem()
        #expect(list.tracks.first { $0.name == "D.mp3" }?.problem == .unplayable)
        engine.refuses = []
        await list.addToQueue(try ids("D", "F"))
        let following = automatic
        await list.play(queued: list.queued[0].id)
        #expect(current == "D")
        #expect(queued == ["F"], "it has left the queue")
        #expect(list.tracks.first { $0.name == "D.mp3" }?.problem == nil)
        #expect(automatic == following, "the automatic section kept its place")
        #expect(list.problem == nil)
    }

    @Test func forgetsQueuedTracksThatLeaveTheLibrary() async throws {
        await list.addToQueue(try ids("D", "E"))
        await list.remove(try ids("D", "B"))
        #expect(queued == ["E"])
        #expect(automatic == ["C", "E", "F"])
    }

    // MARK: Going back

    @Test func goesBackThroughWhatWasPlayed() async throws {
        await list.play(try id("D"))
        await list.play(try id("B"))
        await list.goToPrevious()
        #expect(current == "D")
        #expect(queued == ["B"], "what was playing is next again")
        #expect(automatic == ["C", "D", "E", "F"], "the automatic section kept its place")
        await list.goToPrevious()
        #expect(current == "A")
        #expect(queued == ["D", "B"])
        await list.goToPrevious()
        #expect(current == "A", "it is the first track that was played")
        await list.goToNext()
        await list.goToNext()
        await list.goToNext()
        #expect(current == "C")
    }

    // MARK: The order of the list

    @Test func followsTheOrderThatTheListIsSortedIn() async throws {
        await list.play(try id("C"))
        list.sorting = TrackComparator(.title, order: .reverse)
        #expect(automatic == ["B", "A"])
        await list.goToNext()
        #expect(current == "B")
    }

    @Test func goesOnFromWhatIsPlayingWhenTheOrderChanges() async throws {
        await list.playNext(try ids("E"))
        await list.goToNext()
        #expect(automatic.first == "B")
        list.sorting = TrackComparator(.title)
        #expect(automatic == ["F"])
    }

    @Test(arguments: [TrackComparator(.album), TrackComparator(.trackNumber, order: .reverse)])
    func canBeSavedAsText(sorting: TrackComparator) {
        #expect(TrackComparator(rawValue: sorting.rawValue) == sorting)
    }

    @Test func startsInTheOrderItIsGiven() async throws {
        let list = PlaybackList(
            player: Player(engine: FakeEngine()), library: library, sorting: TrackComparator(.title, order: .reverse))
        await list.load()
        #expect(list.tracks.map(\.name).first == "F.mp3")
        #expect(list.sorting == TrackComparator(.title, order: .reverse))
    }

    // MARK: After quitting

    @Test func isStillThereAtTheNextLaunch() async throws {
        await list.addToQueue(try ids("E", "F"))
        await list.play(try id("C"))
        engine.time = 42
        await until { player.position == 42 }
        await list.togglePlayPause()
        let (again, engine) = await launchAgain()
        await until { again.player.status == .paused }
        #expect(again.currentID == (try id("C")))
        #expect(again.nowPlaying.title == "C.mp3")
        #expect(again.player.position == 42)
        #expect(!engine.isPlaying, "nothing plays until the user says so")
        #expect(again.queued.map(\.track.name) == ["E.mp3", "F.mp3"])
        #expect(again.automatic.map(\.name) == ["D.mp3", "E.mp3", "F.mp3"])
        #expect(again.problem == nil)

        await again.togglePlayPause()
        #expect(again.player.status == .playing)
        #expect(engine.isPlaying)
        #expect(engine.seeks == [42])
        await again.goToPrevious()
        await again.goToPrevious()
        #expect(again.currentID == (try id("A")), "it remembers what was played")
        #expect(again.queued.map(\.track.name) == ["C.mp3", "E.mp3", "F.mp3"])
    }

    @Test func remembersWhereATrackThatWasPlayingWasLeft() async throws {
        engine.time = 17
        await until { player.position == 17 }
        let (again, _) = await launchAgain()
        await until { again.player.status == .paused }
        #expect(again.player.position == 17)
    }

    @Test func saysNothingAtLaunchAboutATrackThatCannotBeOpened() async throws {
        let (again, engine) = await launchAgain(refusing: ["A.mp3"])
        await until { engine.opens == 1 }
        try await Task.sleep(for: .milliseconds(50))
        #expect(again.problem == nil)
        #expect(again.currentID == nil)
        #expect(again.automatic.first?.name == "B.mp3")
        await again.togglePlayPause()
        #expect(again.currentID == (try id("B")))
        #expect(again.player.status == .playing)
    }

    @Test func playsFromWhereItWasLeftEvenBeforeTheTrackHasOpened() async throws {
        engine.time = 17
        await until { player.position == 17 }
        await list.save()
        let engine = FakeEngine()
        engine.holds = ["A.mp3"]
        let again = PlaybackList(player: Player(engine: engine), library: Library(file: folder["Library/Library.sqlite"]))
        await again.load()
        await until { engine.isHolding("A.mp3") }
        engine.holds = []
        await again.togglePlayPause()
        engine.finishOpening("A.mp3")
        #expect(again.player.status == .playing)
        #expect(again.player.position == 17)
        #expect(again.currentID == (try id("A")))
    }

    @Test func startsWithAnEmptyQueueInANewLibrary() async {
        let list = PlaybackList(player: Player(engine: FakeEngine()), library: Library(file: nil))
        await list.load()
        #expect(list.queued.isEmpty)
        #expect(list.automatic.isEmpty)
        #expect(list.currentID == nil)
    }
}
