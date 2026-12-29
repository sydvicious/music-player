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

    /// Goes down the list until its last track is playing, so that the queue is empty.
    private func playTheLastTrack() async {
        while list.canGoToNext { await list.goToNext() }
    }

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
        await list.goToNext()
        await list.goToNext()
        #expect(current == "C")
        #expect(automatic == ["D", "E", "F"])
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
        await playTheLastTrack()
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
        if isLast { await playTheLastTrack() }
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

    /// A double-click interrupts, and then the queue goes on from its top.
    @Test func playsAChosenTrackNowAndLeavesTheQueueAsItWas() async throws {
        await list.playNext(try ids("E"))
        await list.play(try id("C"))
        #expect(current == "C")
        #expect(queued == ["E"])
        #expect(automatic == ["B", "C", "D", "E", "F"])
        await list.goToNext()
        #expect(current == "E")
        await list.goToNext()
        #expect(current == "B")
        #expect(automatic == ["C", "D", "E", "F"])
    }

    @Test func goesStraightOnToTheQueueAfterAChosenTrack() async throws {
        await list.play(try id("D"))
        await until { engine.next?.lastPathComponent == "B.mp3" }
        engine.reachEnd()
        await until { current == "B" }
        #expect(automatic == ["C", "D", "E", "F"])
    }

    /// It is one of the automatic section's own, and comes round again.
    @Test func aChosenTrackOfTheAutomaticSectionKeepsItsPlace() async throws {
        await list.play(try id("D"))
        #expect(current == "D")
        #expect(automatic == ["B", "C", "D", "E", "F"])
    }

    @Test func fillsAnEmptyQueueFromTheTrackThatIsChosen() async throws {
        await playTheLastTrack()
        #expect(current == "F")
        #expect(automatic.isEmpty)
        await list.play(try id("C"))
        #expect(current == "C")
        #expect(automatic == ["D", "E", "F"])
    }

    /// With nothing queued to go on with, it is the first after it that can be played.
    @Test func goesOnDownTheListFromAChosenTrackThatCannotBePlayedWhenTheQueueIsEmpty() async throws {
        await playTheLastTrack()
        engine.refuses = ["C.mp3"]
        await list.play(try id("C"))
        #expect(current == "D")
        #expect(automatic == ["E", "F"])
        #expect(list.problem == .couldNotOpen(fileName: "C.mp3", reason: "It is not music."))
    }

    /// The queue has what is to follow, and what was playing carries on.
    @Test func playsNothingElseInPlaceOfAChosenTrackThatCannotBePlayed() async throws {
        engine.refuses = ["C.mp3"]
        await list.play(try id("C"))
        #expect(current == "A")
        #expect(player.status == .playing)
        #expect(automatic.first == "B")
        #expect(list.problem == .couldNotOpen(fileName: "C.mp3", reason: "It is not music."))
    }

    @Test func playsAQueuedTrackNowAndKeepsTheOthers() async throws {
        await list.addToQueue(try ids("D", "E", "F"))
        await list.playNow(queued: [list.queued[1].id], automatic: [])
        #expect(current == "E")
        #expect(queued == ["D", "F"])
        #expect(automatic.first == "B")
    }

    // MARK: Play Now

    /// The first plays as if it were chosen, and the rest are next.
    @Test func playsTheFirstOfSeveralNowAndQueuesTheRest() async throws {
        await list.playNext(try ids("F"))
        await list.playNow(try ids("D", "B", "E"))
        #expect(current == "B")
        #expect(queued == ["D", "E", "F"])
        #expect(automatic == ["B", "C", "D", "E", "F"], "the queue had something in it")
    }

    @Test func playingOneTrackNowIsLikeChoosingIt() async throws {
        await list.playNow(try ids("C"))
        #expect(current == "C")
        #expect(queued.isEmpty)
        #expect(automatic == ["B", "C", "D", "E", "F"])
    }

    /// The automatic section starts with the first track after the one that plays
    /// which is not one of them, and none of them is in it.
    @Test func fillsAnEmptyQueueWithoutTheTracksThatArePlayedNow() async throws {
        await playTheLastTrack()
        await list.playNow(try ids("B", "D"))
        #expect(current == "B")
        #expect(queued == ["D"])
        #expect(automatic == ["C", "E", "F"])
        await list.goToNext()
        #expect(current == "D")
        await list.goToNext()
        #expect(current == "C")
        await list.goToNext()
        #expect(current == "E")
    }

    /// The queue has just been filled, so it goes on.
    @Test func goesOnWithTheQueueIfTheFirstCannotBePlayedAndTheQueueWasEmpty() async throws {
        await playTheLastTrack()
        engine.refuses = ["B.mp3"]
        await list.playNow(try ids("B", "D"))
        #expect(current == "D")
        #expect(queued.isEmpty)
        #expect(automatic == ["C", "E", "F"])
        #expect(list.problem == .couldNotOpen(fileName: "B.mp3", reason: "It is not music."))
    }

    @Test func playsTheFirstRowOfTheQueueNowAndPutsTheRestOnTop() async throws {
        await list.addToQueue(try ids("D", "E", "F"))
        let rows = Set(list.queued[1...].map(\.id))
        await list.playNow(queued: rows, automatic: try ids("C"))
        #expect(current == "E")
        #expect(queued == ["F", "C", "D"], "rows that were queued already move, and the others are added")
        #expect(automatic == ["B", "C", "D", "E", "F"])
    }

    @Test func playsARowOfTheAutomaticSectionNowAndQueuesTheRest() async throws {
        await list.addToQueue(try ids("F"))
        await list.playNow(queued: [], automatic: try ids("E", "C"))
        #expect(current == "C")
        #expect(queued == ["E", "F"])
        #expect(automatic == ["B", "C", "D", "E", "F"])
    }

    // MARK: Clearing

    /// That is how to stop after the track that is playing.
    @Test func clearingTheQueueStopsPlaybackAfterTheCurrentTrack() async throws {
        await list.playNext(try ids("E"))
        await until { engine.next?.lastPathComponent == "E.mp3" }
        #expect(list.canClearQueue)
        list.clearQueue()
        #expect(queued.isEmpty)
        #expect(automatic.isEmpty)
        #expect(current == "A")
        #expect(player.status == .playing)
        #expect(!list.canGoToNext)
        #expect(!list.canClearQueue)
        await until { engine.next == nil }
        engine.reachEnd()
        await until { list.currentID == nil }
        #expect(player.status == .noFile)
        #expect(automatic.isEmpty, "it does not fill in")
    }

    // MARK: The end of the queue

    /// As when the app is opened for the first time.
    @Test func nothingIsPlayingOnceTheLastTrackHasEnded() async throws {
        await playTheLastTrack()
        engine.reachEnd()
        await until { list.currentID == nil }
        #expect(player.status == .noFile)
        #expect(list.nowPlaying.title == "(no track playing)")
        #expect(engine.openFile == nil)
        #expect(!engine.isPlaying)
        #expect(!list.canGoToNext)
        #expect(!list.canGoToPrevious)
        #expect(list.problem == nil)

        await list.togglePlayPause()
        #expect(current == "A", "from the top of the list")
        #expect(player.status == .playing)
        #expect(automatic == ["B", "C", "D", "E", "F"])
    }

    @Test func playStartsWithTheFirstSelectedTrackWhenNothingIsPlayingOrQueued() async throws {
        await playTheLastTrack()
        engine.reachEnd()
        await until { list.currentID == nil }
        list.selection = try ids("E", "C")
        await list.togglePlayPause()
        #expect(current == "C")
        #expect(player.status == .playing)
        #expect(queued == ["E"], "it is Play Now on the selection")
        #expect(automatic == ["D", "F"])
    }

    /// A library in which nothing has played: nothing is open, and the queue has
    /// the top of the list in it.
    private func newLibrary() async throws -> (PlaybackList, [Library.Track.ID]) {
        let library = Library(file: folder["Other/Library.sqlite"])
        let files = ["A", "B", "C", "D", "E", "F"].map { folder["\($0).mp3"] }
        let tracks = try await library.add(await findMusic(in: files, includingSubfolders: false)).map(\.id)
        let list = PlaybackList(player: Player(engine: FakeEngine()), library: library)
        await list.load()
        return (list, tracks)
    }

    @Test func playStartsTheQueueAtItsTopWhenNothingIsSelected() async throws {
        let (list, tracks) = try await newLibrary()
        #expect(list.currentID == nil)
        #expect(list.automatic.map(\.id) == tracks)
        await list.togglePlayPause()
        #expect(list.currentID == tracks[0])
        #expect(list.automatic.map(\.id) == Array(tracks[1...]))
    }

    /// As a double-click would, so the queue is as it was.
    @Test func playPlaysTheSelectionNowEvenIfTheQueueHasTracks() async throws {
        let (list, tracks) = try await newLibrary()
        list.selection = [tracks[3], tracks[4]]
        await list.togglePlayPause()
        #expect(list.currentID == tracks[3])
        #expect(list.queued.map(\.track.id) == [tracks[4]])
        #expect(list.automatic.map(\.id) == tracks)
    }

    // MARK: The queue's own Play button

    /// It stops what is playing, and starts at the top of the queue.
    @Test func playsTheQueueFromItsTop() async throws {
        await list.playNext(try ids("E"))
        #expect(list.canPlayQueue)
        await list.playQueue()
        #expect(current == "E")
        #expect(queued.isEmpty)
        await list.playQueue()
        #expect(current == "B")
        list.clearQueue()
        #expect(!list.canPlayQueue)
        await list.playQueue()
        #expect(current == "B", "there is nothing to start")
    }

    @Test func queuingATrackStartsItOnceTheLastTrackHasEnded() async throws {
        await playTheLastTrack()
        engine.reachEnd()
        await until { list.currentID == nil }
        await list.addToQueue(try ids("C"))
        #expect(current == "C")
        #expect(player.status == .playing)
        #expect(queued.isEmpty)
    }

    @Test func opensNothingAtTheNextLaunchIfTheLastTrackHadEnded() async throws {
        await playTheLastTrack()
        engine.reachEnd()
        await until { list.currentID == nil }
        let (again, engine) = await launchAgain()
        #expect(again.currentID == nil)
        #expect(again.player.status == .noFile)
        #expect(engine.opens == 0)
    }

    @Test func queuingTracksAfterClearingLeavesTheAutomaticSectionEmpty() async throws {
        list.clearQueue()
        await list.playNext(try ids("E"))
        #expect(queued == ["E"])
        #expect(automatic.isEmpty)
        await list.goToNext()
        #expect(current == "E")
        #expect(!list.canGoToNext)
    }

    @Test func aChosenTrackFillsAQueueThatWasCleared() async throws {
        list.clearQueue()
        await list.play(try id("C"))
        #expect(current == "C")
        #expect(automatic == ["D", "E", "F"])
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

    /// It came up, and that is that. It can be queued again.
    @Test func removesAQueuedTrackThatCannotBePlayed() async throws {
        engine.refuses = ["D.mp3"]
        await list.addToQueue(try ids("D", "E"))
        await list.goToNext()
        #expect(current == "E")
        #expect(list.problem != nil)
        #expect(queued.isEmpty)
        #expect(list.tracks.first { $0.name == "D.mp3" }?.problem == .unplayable)
        list.dismissProblem()
        await list.goToNext()
        #expect(current == "B")
        #expect(list.problem == nil)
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
        await list.playNow(queued: [list.queued[0].id], automatic: [])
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
        #expect(automatic == ["B", "C", "D", "E", "F"], "the automatic section kept its place")
        await list.goToPrevious()
        #expect(current == "A")
        #expect(queued == ["D", "B"])
        await list.goToPrevious()
        #expect(current == "A", "it is the first track that was played")
        await list.goToNext()
        await list.goToNext()
        #expect(current == "B")
        #expect(queued.isEmpty)
        // Neither of them moved the automatic section, so it goes on from its top.
        await list.goToNext()
        #expect(current == "B")
        #expect(automatic == ["C", "D", "E", "F"])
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
        #expect(again.automatic.map(\.name) == ["B.mp3", "C.mp3", "D.mp3", "E.mp3", "F.mp3"])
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
