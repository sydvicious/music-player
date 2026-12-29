//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Testing

@testable import MusicCore

/// The list has tracks 1 to 30, in that order, unless a test says otherwise.
struct PlayQueueTests {
    private var queue = PlayQueue()
    private let list: [Library.Track.ID] = Array(1...30)

    private var queued: [Library.Track.ID] { queue.queued.map(\.track) }
    private var played: [Library.Track.ID] { queue.played.map(\.track) }
    private var automatic: [Library.Track.ID] { queue.automatic(in: list) }

    /// Plays whatever is next, as when a track ends.
    private mutating func goOn() {
        if let next = queue.upcoming(in: list).first { queue.take(next) }
    }

    /// Goes back to the track that played before this one.
    private mutating func goBack() {
        if let last = queue.played.last { queue.take(.played(last)) }
    }

    @Test func startsEmpty() {
        #expect(queue.current == nil)
        #expect(queue.queued.isEmpty)
        #expect(queue.played.isEmpty)
        #expect(automatic == Array(1...20))
    }

    // MARK: The automatic section

    @Test mutating func showsTheTwentyTracksAfterTheOneThatWasChosen() {
        queue.take(.chosen(3))
        #expect(queue.current?.track == 3)
        #expect(automatic == Array(4...23))
    }

    @Test mutating func showsFewerNearTheEndOfTheList() {
        queue.take(.chosen(28))
        #expect(automatic == [29, 30])
        queue.take(.chosen(30))
        #expect(automatic.isEmpty)
    }

    @Test mutating func goesOnDownTheList() {
        queue.take(.chosen(3))
        goOn()
        #expect(queue.current?.track == 4)
        #expect(automatic == Array(5...24))
        #expect(played == [3])
    }

    @Test mutating func hasNothingToGoOnToAfterTheLastTrack() {
        queue.take(.chosen(30))
        #expect(queue.upcoming(in: list).isEmpty)
        goOn()
        #expect(queue.current?.track == 30)
    }

    /// Some tracks are known not to be worth trying, and those are passed over.
    @Test mutating func knowsTheFirstThingToGoOnTo() {
        #expect(queue.next(in: list) == .automatic(1))
        queue.take(.chosen(29))
        #expect(queue.next(in: list) == .automatic(30))
        #expect(queue.next(in: list, passingOver: { $0 == 30 }) == nil)
        queue.addToQueue([5, 6])
        #expect(queue.next(in: list, passingOver: { $0 == 5 }) == .queued(queue.queued[1]))
        #expect(queue.next(in: list, passingOver: { $0 < 7 }) == .automatic(30))
    }

    /// The sort order of the library is the order of the automatic section.
    @Test mutating func followsTheListInItsNewOrder() {
        queue.take(.chosen(3))
        queue.listChangedOrder(to: list.reversed())
        #expect(queue.automatic(in: list.reversed()) == [2, 1])
    }

    /// A track that was queued by hand may be what is playing when the order changes.
    @Test mutating func goesOnFromWhatIsPlayingWhenTheOrderChanges() {
        queue.take(.chosen(3))
        queue.playNext([10])
        goOn()
        #expect(queue.current?.track == 10)
        #expect(automatic.first == 4)
        queue.listChangedOrder(to: list)
        #expect(automatic.first == 11)
    }

    @Test mutating func startsAtTheTopIfNothingIsPlayingWhenTheOrderChanges() {
        queue.listChangedOrder(to: list.reversed())
        #expect(queue.automatic(in: list.reversed()).first == 30)
    }

    // MARK: Queuing by hand

    @Test mutating func putsTracksToPlayNextAtTheTop() {
        queue.playNext([1, 2])
        queue.playNext([3])
        #expect(queued == [3, 1, 2])
    }

    @Test mutating func addsTracksAtTheBottom() {
        queue.playNext([1])
        queue.addToQueue([2, 3])
        queue.addToQueue([1])
        #expect(queued == [1, 2, 3, 1])
        #expect(Set(queue.queued.map(\.id)).count == 4, "each has an ID of its own")
    }

    @Test mutating func playsQueuedTracksBeforeTheAutomaticOnes() {
        queue.take(.chosen(3))
        queue.playNext([10, 11])
        #expect(queue.upcoming(in: list).prefix(3).map(\.track) == [10, 11, 4])
        goOn()
        #expect(queue.current?.track == 10)
        #expect(queued == [11])
        goOn()
        #expect(queue.current?.track == 11)
        #expect(queued.isEmpty)
        #expect(automatic.first == 4, "the automatic section kept its place")
        goOn()
        #expect(queue.current?.track == 4)
        #expect(played == [3, 10, 11])
    }

    /// It came up, and could not be played.
    @Test mutating func aQueuedTrackThatIsPassedOverLeavesTheQueue() {
        queue.take(.chosen(3))
        queue.playNext([10, 11])
        queue.pass(.queued(queue.queued[0]))
        #expect(queued == [11])
        #expect(queue.current?.track == 3)
        #expect(played.isEmpty)
        #expect(automatic.first == 4)
    }

    @Test mutating func theAutomaticSectionGoesOnFromATrackThatIsPassedOver() {
        queue.take(.chosen(3))
        queue.pass(.automatic(4))
        #expect(automatic.first == 5)
        #expect(queue.current?.track == 3)
        #expect(played.isEmpty)
    }

    /// The user asked for it, and the queue is as it was if it cannot be played.
    @Test mutating func aChosenTrackThatIsPassedOverChangesNothing() throws {
        queue.take(.chosen(3))
        queue.playNext([10])
        let before = queue
        queue.pass(.chosen(9))
        queue.pass(.current(try #require(queue.current)))
        #expect(queue == before)
    }

    @Test mutating func playsAQueuedTrackNowAndKeepsTheOthers() {
        queue.take(.chosen(3))
        queue.playNext([10, 11, 12])
        queue.take(.queued(queue.queued[1]))
        #expect(queue.current?.track == 11)
        #expect(queued == [10, 12])
        #expect(automatic.first == 4)
        #expect(played == [3])
    }

    @Test mutating func playsAChosenTrackNowAndKeepsTheQueuedOnes() {
        queue.take(.chosen(3))
        queue.playNext([10])
        queue.take(.chosen(20))
        #expect(queue.current?.track == 20)
        #expect(queued == [10])
        #expect(automatic.first == 21)
        #expect(played == [3])
    }

    /// It plays in between, and then the queue goes on from its top.
    @Test mutating func aTrackThatInterruptsLeavesBothSectionsAsTheyWere() {
        queue.take(.chosen(3))
        queue.playNext([10])
        queue.take(.interrupting(20))
        #expect(queue.current?.track == 20)
        #expect(queued == [10])
        #expect(automatic == Array(4...23))
        #expect(played == [3])
        goOn()
        #expect(queue.current?.track == 10)
        goOn()
        #expect(queue.current?.track == 4)
        #expect(played == [3, 20, 10])
    }

    /// One of the automatic section's own comes round again.
    @Test mutating func aTrackOfTheAutomaticSectionThatInterruptsKeepsItsPlace() {
        queue.take(.chosen(3))
        queue.take(.interrupting(6))
        #expect(automatic == Array(4...23))
    }

    @Test mutating func aTrackThatInterruptsAndIsPassedOverChangesNothing() {
        queue.take(.chosen(3))
        queue.playNext([10])
        let before = queue
        queue.pass(.interrupting(9))
        #expect(queue == before)
    }

    /// Both sections have to be, and the automatic one starts at the top of the list.
    @Test mutating func isEmptyOnlyWhenNothingIsLeftToPlay() {
        #expect(!queue.isEmpty(in: list), "nothing has played, and the top of the list is next")
        #expect(queue.isEmpty(in: []))
        queue.take(.chosen(29))
        #expect(!queue.isEmpty(in: list))
        goOn()
        #expect(queue.isEmpty(in: list))
        queue.playNext([10])
        #expect(!queue.isEmpty(in: list))
    }

    // MARK: Tracks that the automatic section leaves out

    /// They were queued by hand as it started, and would play twice.
    @Test mutating func startsTheAutomaticSectionWithoutTracksThatAreLeftOut() {
        queue.startAutomatic(after: 2, leavingOut: [4, 6])
        #expect(automatic == [3, 5] + Array(7...24))
        #expect(queue.next(in: list) == .automatic(3))
        #expect(queue.upcoming(in: list).map(\.track) == [3, 5] + Array(7...30))
        queue.take(.automatic(3))
        goOn()
        #expect(queue.current?.track == 5)
        goOn()
        #expect(queue.current?.track == 7)
    }

    @Test mutating func hasNothingLeftIfAllThatFollowsIsLeftOut() {
        queue.startAutomatic(after: 28, leavingOut: [29, 30])
        #expect(queue.isEmpty(in: list))
        #expect(queue.next(in: list) == nil)
    }

    /// Only for that time down the list.
    @Test mutating func leavesNothingOutOnceTheAutomaticSectionStartsAgain() {
        queue.startAutomatic(after: 2, leavingOut: [4])
        queue.take(.chosen(1))
        #expect(automatic == Array(2...21))
        queue.startAutomatic(after: 2, leavingOut: [4])
        // It goes on from what is playing, which is the first track.
        queue.listChangedOrder(to: list)
        #expect(automatic == Array(2...21))
    }

    @Test mutating func forgetsTracksThatAreLeftOutWhenTheyLeaveTheLibrary() {
        queue.startAutomatic(after: 2, leavingOut: [4])
        queue.keep(of: list) { $0 != 4 }
        var other = PlayQueue()
        other.startAutomatic(after: 2, leavingOut: [])
        #expect(queue == other)
    }

    @Test mutating func nothingIsPlayingOnceTheLastTrackHasFinished() {
        queue.take(.chosen(29))
        goOn()
        queue.finish()
        #expect(queue.current == nil)
        #expect(played == [29, 30])
        #expect(queue.isEmpty(in: list))
    }

    // MARK: Clearing

    /// What is playing stays, and nothing follows it.
    @Test mutating func clearingEmptiesBothSections() {
        queue.take(.chosen(3))
        queue.playNext([10])
        queue.clear()
        #expect(queued.isEmpty)
        #expect(automatic.isEmpty)
        #expect(queue.isEmpty(in: list))
        #expect(queue.next(in: list) == nil)
        #expect(queue.upcoming(in: list).isEmpty)
        #expect(queue.current?.track == 3)
    }

    /// The automatic section does not fill in by itself.
    @Test mutating func staysClearedWhenTracksAreQueuedOrTheListChangesOrder() {
        queue.take(.chosen(3))
        queue.clear()
        queue.listChangedOrder(to: list)
        #expect(automatic.isEmpty)
        queue.playNext([10])
        #expect(queued == [10])
        #expect(automatic.isEmpty)
        goOn()
        #expect(queue.current?.track == 10)
        #expect(queue.isEmpty(in: list))
    }

    @Test mutating func fillsAgainFromATrackThatIsChosen() {
        queue.take(.chosen(3))
        queue.clear()
        queue.take(.chosen(7))
        #expect(automatic == Array(8...27))
        queue.clear()
        queue.startAutomatic(after: 7, leavingOut: [8])
        #expect(automatic == Array(9...28))
    }

    // MARK: Moving and removing queued tracks

    @Test mutating func movesQueuedTracks() {
        queue.addToQueue([1, 2, 3, 4])
        let ids = queue.queued.map(\.id)
        queue.move([ids[0], ids[1]], to: 3)
        #expect(queued == [3, 1, 2, 4])
        queue.move([ids[3]], to: 0)
        #expect(queued == [4, 3, 1, 2])
        queue.move([ids[3]], to: 4)
        #expect(queued == [3, 1, 2, 4])
    }

    @Test mutating func keepsTheOrderOfTracksThatMoveTogether() {
        queue.addToQueue([1, 2, 3, 4])
        let ids = queue.queued.map(\.id)
        queue.move([ids[3], ids[1]], to: 0)
        #expect(queued == [2, 4, 1, 3])
    }

    @Test mutating func removesQueuedTracks() {
        queue.addToQueue([1, 2, 3])
        queue.remove([queue.queued[0].id, queue.queued[2].id])
        #expect(queued == [2])
    }

    // MARK: Going back

    @Test mutating func goesBackThroughWhatWasPlayed() {
        queue.take(.chosen(3))
        goOn()
        goOn()
        #expect(played == [3, 4])
        goBack()
        #expect(queue.current?.track == 4)
        #expect(played == [3])
        #expect(queued == [5], "what was playing is next again")
        #expect(automatic.first == 6, "the automatic section kept its place")
        goBack()
        #expect(queue.current?.track == 3)
        #expect(queued == [4, 5])
        #expect(played.isEmpty)
        goOn()
        goOn()
        goOn()
        #expect(queue.current?.track == 6)
        #expect(played == [3, 4, 5])
    }

    /// Going back past a track that could not be opened leaves it out.
    @Test mutating func goesFurtherBackPastATrack() {
        queue.take(.chosen(3))
        goOn()
        goOn()
        queue.take(.played(queue.played[0]))
        #expect(queue.current?.track == 3)
        #expect(queued == [5])
        #expect(played.isEmpty)
    }

    @Test mutating func playsTheSameTrackAgain() {
        queue.take(.chosen(3))
        queue.take(.current(queue.current!))
        #expect(queue.current?.track == 3)
        #expect(played.isEmpty)
    }

    // MARK: Tracks that leave the library

    @Test mutating func forgetsTracksThatAreRemoved() {
        queue.take(.chosen(3))
        goOn()
        queue.addToQueue([10, 11])
        queue.keep(of: list) { $0 != 3 && $0 != 10 }
        #expect(played.isEmpty)
        #expect(queued == [11])
        #expect(queue.current?.track == 4)
    }

    @Test mutating func goesOnFromWhereARemovedTrackWas() {
        queue.take(.chosen(5))
        queue.keep(of: list) { $0 != 4 && $0 != 5 }
        #expect(queue.current == nil)
        #expect(queue.automatic(in: list.filter { $0 != 4 && $0 != 5 }).first == 6)
        queue.keep(of: list) { $0 == 6 || $0 == 7 }
        #expect(queue.automatic(in: [6, 7]) == [6, 7])
    }
}
