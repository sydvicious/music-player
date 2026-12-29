//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "library")
/// What goes wrong with the queue, for finding out why playback did something.
private let trace = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "queue")

/// The library's tracks, as a window shows them, the queue of what is to play, and
/// the player that plays it. The queue has the tracks that the user queued by hand,
/// and then those that follow in the list. Playback goes on past a track that
/// cannot be played, and stops after the last one.
///
/// A track that turns out not to be playable, or whose file is gone or cannot be
/// reached, is marked. It keeps its place in the queue, and is tried when it comes
/// up, since it may work by then. If it does not, it is passed over without a word,
/// and leaves the queue if it was queued by hand.
///
/// A drive on a network that is not connected is connected only when one of its
/// tracks has to be played, and only if the user says so in an alert. See
/// `mountAlert`.
@MainActor
@Observable
public final class PlaybackList {
    /// In the order that they are shown and played.
    public private(set) var tracks: [Library.Track] = []
    /// How the tracks are sorted, or nil if they are in folder order. The automatic
    /// section of the queue goes on from what is playing in a new order.
    public var sorting: TrackComparator? {
        didSet { if sorting != oldValue { arrange(isNewOrder: true, isNewSorting: true) } }
    }
    /// Changes when a table should start afresh.
    ///
    /// One reason is that a large list has been put in a new order: SwiftUI's table
    /// takes over 5 seconds to move 43,000 rows, and a seventh of a second to show
    /// them anew. The other is that an empty list has been filled: with 1,000 rows or
    /// more, SwiftUI's table then makes AppKit warn of a reentrant operation, which it
    /// says will become an assert.
    public private(set) var arrangement = 0
    /// Tags that have been read since the tracks were last arranged. They are
    /// apart from the tracks so that showing them does not touch the whole list.
    private var newTags: [Library.Track.ID: Tags] = [:]
    /// False until the library has been read.
    public private(set) var isLoaded = false
    /// The tracks that are selected in the list, which the window keeps up to date.
    /// With nothing playing, Play plays them now.
    @ObservationIgnored public var selection: Set<Library.Track.ID> = []
    public let player: Player

    /// The track that the player has open.
    public var currentID: Library.Track.ID? { player.fileName == nil ? nil : queue.current?.track }
    /// What the window says about the track that is playing or paused.
    public var nowPlaying: NowPlayingLines {
        guard let currentID, let track = track(currentID) else {
            return NowPlayingLines(title: "(no track playing)", artist: "", album: "")
        }
        return lines(for: track)
    }

    /// What to say about any track, in the same way.
    public func lines(for track: Library.Track) -> NowPlayingLines {
        NowPlayingLines(tags(of: track), name: track.name)
    }

    /// A track that was queued by hand, at one of its places in the queue.
    public struct QueuedTrack: Identifiable, Equatable, Sendable {
        public let id: PlayQueue.Entry.ID
        public let track: Library.Track
    }

    /// The tracks that were queued by hand, with the next to play first.
    public var queued: [QueuedTrack] {
        queue.queued.compactMap { entry in track(entry.track).map { QueuedTrack(id: entry.id, track: $0) } }
    }

    /// The tracks that follow in the list, which play once none are queued by hand.
    /// These are only the next few of them.
    public var automatic: [Library.Track] {
        queue.automatic(in: order).compactMap(track)
    }

    public var problem: PlaybackProblem? { ownProblem ?? player.problem }

    /// What to ask before a drive on a network is connected, so that a track on it
    /// can be played. Nothing plays while this is up. With no answer in 30 seconds
    /// it goes, as if the answer were no, for someone whose hands are busy.
    ///
    /// After a no, or if the drive cannot be connected, the tracks of that drive are
    /// passed over as their turns come, until a check finds the drive connected.
    /// After 24 hours, the next of them to come up asks again. A track that the user
    /// chooses asks whenever its drive is not connected.
    public private(set) var mountAlert: MountAlert?
    public var canPlayOrPause: Bool { player.canPlayOrPause || !tracks.isEmpty }

    /// What to ask about once everything has been checked at launch.
    public private(set) var launchQuestion: TroubledTracks?
    @ObservationIgnored private var hasAsked = false
    @ObservationIgnored private var launchChecksLeft = 0

    @ObservationIgnored private let library: Library
    /// The same tracks, in the order that they were added.
    @ObservationIgnored private var added: [Library.Track] = [] {
        didSet { version += 1 }
    }
    /// Tells a copy of the library from one that is out of date.
    @ObservationIgnored private var version = 0
    /// The tracks whose tags are being read.
    @ObservationIgnored private var reading: Set<Library.Track.ID> = []
    private var queue = PlayQueue() {
        didSet { if queue != oldValue { saveSoon() } }
    }
    /// The IDs of the tracks, in the order that they are shown.
    private var order: [Library.Track.ID] = []
    /// Where each track is in that order.
    private var places: [Library.Track.ID: Int] = [:]
    /// The tracks that have something wrong with them.
    private var unplayable: Set<Library.Track.ID> = []
    /// The sources that could not be reached when one of their tracks came up.
    /// Their tracks are passed over without being looked for, until a check finds
    /// the source again.
    @ObservationIgnored private var away: Set<Int64> = []
    /// Those of them that are to be tried again after 24 hours, and what waits
    /// until then.
    @ObservationIgnored private var waits: [Int64: Task<Void, Never>] = [:]
    /// The sources on network drives that were passed over because this device was
    /// on no network. Their tracks are tried as soon as it is on one.
    @ObservationIgnored private var offline: Set<Int64> = []
    /// Whether this device was on a network, when a track was last being opened.
    @ObservationIgnored private var network: (opening: Int, isUp: Bool)?
    /// What the answer to the alert is given to, and what ends the wait for it.
    @ObservationIgnored private var asking: (answer: CheckedContinuation<MountAnswer, Never>, timeout: Task<Void, Never>)?
    @ObservationIgnored private let clock: any Clock<Duration>
    private var ownProblem: PlaybackProblem?
    /// The steps that are on their way to being taken, since a slow drive can take a
    /// while to open a track. There are several if the user went on before it had.
    private var pending: [PlayQueue.Step] = []
    @ObservationIgnored private var openings = 0
    /// What is being got ready to follow the open track, or is ready already.
    @ObservationIgnored private var next: (step: PlayQueue.Step, preparing: Task<Void, Never>)?
    /// The step whose file the player was last given to go on to by itself, and
    /// that file. The player may go on to it in the moment before it can be told
    /// that something else follows, or nothing.
    @ObservationIgnored private var handed: (step: PlayQueue.Step, url: URL)?
    /// Where the track that was playing at the last launch was left, in seconds,
    /// until a track has been opened.
    @ObservationIgnored private var resumeAt: TimeInterval?
    @ObservationIgnored private var isUnsaved = false
    @ObservationIgnored private var saving: Task<Void, Never>?

    /// - Parameters:
    ///   - sorting: The order to start in.
    ///   - clock: What tells how long it has been.
    public init(
        player: Player, library: Library, sorting: TrackComparator? = nil, clock: any Clock<Duration> = ContinuousClock()
    ) {
        self.player = player
        self.library = library
        self.sorting = sorting
        self.clock = clock
        player.whenFinished = { [weak self] in await self?.playNext() }
        player.whenWentOn = { [weak self] url in
            guard let self else { return }
            // Not `next`, which may have changed in the moment before this.
            guard let handed, handed.url == url else {
                trace.notice("The player went on to \(player.fileName ?? "nothing", privacy: .public), which it was not given to follow")
                return
            }
            self.handed = nil
            passAway(before: handed.step)
            queue.take(handed.step)
            prepareNext()
            let id = handed.step.track
            if unplayable.contains(id) { Task { await self.mark(id, nil) } }
        }
        player.whenFailed = { [weak self] url in
            guard let self, let failed = queue.current?.track else { return {} }
            next = nil
            Task { await self.markRefused([(failed, url)]) }
            return { await self.playFirst(of: self.upcoming, afterProblem: true) }
        }
    }

    private func track(_ id: Library.Track.ID) -> Library.Track? { places[id].map { tracks[$0] } }

    /// Reads the library, and does not play it. The queue is as it was left, and so
    /// is the track that was playing, which is paused.
    public func load() async {
        await useLibrary {
            added = try await library.tracks()
            arrange()
            let saved = try await library.savedQueue()
            // Unless something has been played in the meantime.
            if queue == PlayQueue() {
                queue = saved.queue
                queue.keep(of: order) { places[$0] != nil }
                if let current = queue.current {
                    resumeAt = saved.position
                    // Without a word if it cannot be opened: the user did not ask for it.
                    Task {
                        await playFirst(
                            of: [.current(current)], at: saved.position, paused: true, afterProblem: true, first: .leftOpen)
                    }
                }
            }
            isLoaded = true
        }
        readTagsInBackground(of: Set(added.map(\.id)))
    }

    // MARK: Keeping the queue

    /// Saves the queue, and where the track is, before the app quits. Changes to
    /// the queue are saved as they are made.
    public func save() async {
        saveSoon()
        await saving?.value
    }

    /// One at a time, so that the last one is the one that stays.
    private func saveSoon() {
        guard isLoaded else { return }
        isUnsaved = true
        guard saving == nil else { return }
        saving = Task {
            while isUnsaved {
                isUnsaved = false
                let position = player.fileName == nil ? resumeAt ?? 0 : player.position
                do {
                    try await library.save(queue, position: position)
                } catch {
                    log.error("Could not save the queue: \(error, privacy: .public)")
                }
            }
            saving = nil
        }
    }

    /// Adds the music in these files and folders to the end of the library, and
    /// starts playing if it was empty.
    public func add(_ urls: [URL], includingSubfolders: Bool) async {
        let access = urls.map(FileAccess.init)
        await add(await findMusic(in: urls, includingSubfolders: includingSubfolders))
        // The library has its own by now.
        withExtendedLifetime(access) {}
    }

    public func add(_ sources: [MusicSource]) async {
        guard !sources.isEmpty else {
            ownProblem = .noMusicFound
            return
        }
        await useLibrary {
            let new = try await library.add(sources)
            let wasEmpty = added.isEmpty
            added += new
            arrange()
            if wasEmpty {
                await findFirstTrack()
                readTagsInBackground(of: Set(new.map(\.id)))
                // Another may have been chosen in the meantime.
                if currentID == nil { await playFirst(of: order.map(PlayQueue.Step.chosen), first: .chosen) }
            } else {
                readTagsInBackground(of: Set(new.map(\.id)))
            }
        }
    }

    /// Takes tracks out of the library, and leaves their files alone.
    public func remove(_ ids: Set<Library.Track.ID>) async {
        await useLibrary {
            try await library.remove(ids)
            added.removeAll { ids.contains($0.id) }
            if let currentID, ids.contains(currentID) { await player.close() }
            arrange()
        }
    }

    /// Whether the list should go to a track that has just started. It should not if
    /// the user has selected anything but that track, or the one before it.
    public static func follows(
        from last: Library.Track.ID?, to new: Library.Track.ID, selection: Set<Library.Track.ID>
    ) -> Bool {
        selection.isEmpty || selection == [new] || selection == last.map { [$0] }
    }

    /// Plays a track from the list now, in place of whatever is playing. The queue
    /// is as it was, and goes on from its top once the track has played. If the
    /// track cannot be opened, what was playing carries on.
    ///
    /// Only if there is nothing left in either section of the queue does the
    /// automatic section start again, with the tracks that follow this one in the
    /// list. Then, if this one cannot be opened, the first of them that can be
    /// plays.
    public func play(_ id: Library.Track.ID) async {
        await playNow([id])
    }

    /// Plays the first of these tracks now, as `play` does, and puts the rest at the
    /// top of those queued by hand, in the order of the list.
    ///
    /// If there is nothing left in either section of the queue, the automatic
    /// section starts again with the tracks that follow the first one in the list,
    /// but for the rest of these, which are queued already. Then, if the first
    /// cannot be opened, the queue goes on.
    public func playNow(_ ids: Set<Library.Track.ID>) async {
        let tracks = inOrder(ids)
        guard let first = tracks.first else { return }
        let rest = Array(tracks.dropFirst())
        let wasEmpty = planned.isEmpty(in: order)
        queue.playNext(rest)
        guard wasEmpty else { return await playFirst(of: [.interrupting(first)], first: .chosen) }
        queue.startAutomatic(after: first, leavingOut: rest)
        await playFirst(of: [.interrupting(first)] + upcoming, first: .chosen)
    }

    /// Plays the first of these rows of the queue now. The rest of them go to the
    /// top of those queued by hand: the ones that were queued by hand already move
    /// there, and those of the automatic section are added after them. Every other
    /// row stays where it is.
    public func playNow(queued entries: Set<PlayQueue.Entry.ID>, automatic ids: Set<Library.Track.ID>) async {
        var moving = queue.queued.filter { entries.contains($0.id) }
        var adding = inOrder(ids)
        let first: PlayQueue.Step
        if !moving.isEmpty {
            first = .queued(moving.removeFirst())
        } else if !adding.isEmpty {
            first = .interrupting(adding.removeFirst())
        } else {
            return
        }
        queue.playNext(adding)
        queue.move(Set(moving.map(\.id)), to: 0)
        await playFirst(of: [first], first: .chosen)
    }

    /// Pauses or plays. With nothing open, it carries on with the track that was
    /// left, if there is one. Otherwise it plays the library: the tracks that are
    /// selected, as `playNow` does, or with none selected, the queue from its top,
    /// or with nothing in the queue, the list from its top.
    public func togglePlayPause() async {
        if player.canPlayOrPause {
            await player.togglePlayPause()
            // Where it is now.
            saveSoon()
            return
        }
        // The track that was left has not been opened yet, or could not be.
        if let current = queue.current {
            return await playFirst(of: [.current(current)] + upcoming, at: resumeAt ?? 0)
        }
        let selected = selection.filter { places[$0] != nil }
        guard selected.isEmpty else { return await playNow(selected) }
        let steps = upcoming
        guard steps.isEmpty else { return await playFirst(of: steps) }
        // From the top, and if the first cannot be played, trying says why.
        await playFirst(of: order.map(PlayQueue.Step.chosen), first: .chosen)
    }

    // MARK: Queuing by hand

    /// Puts tracks at the top of those queued by hand, in the order of the list.
    /// With nothing playing, the queue starts.
    public func playNext(_ ids: Set<Library.Track.ID>) async {
        queue.playNext(inOrder(ids))
        await startIfNothingIsPlaying()
    }

    /// Puts tracks at the bottom of those queued by hand, in the order of the list.
    /// With nothing playing, the queue starts.
    public func addToQueue(_ ids: Set<Library.Track.ID>) async {
        queue.addToQueue(inOrder(ids))
        await startIfNothingIsPlaying()
    }

    /// Plays from the top of what was queued by hand, unless a track is playing,
    /// paused or on its way.
    private func startIfNothingIsPlaying() async {
        guard currentID == nil, pending.isEmpty, !queue.queued.isEmpty else {
            prepareNext()
            return
        }
        await playFirst(of: upcoming)
    }

    /// Moves queued tracks to before the one that is at an index now, or to the
    /// bottom if the index is the count.
    public func moveQueued(_ entries: Set<PlayQueue.Entry.ID>, to index: Int) {
        queue.move(entries, to: index)
        prepareNext()
    }

    public func moveQueuedToTop(_ entries: Set<PlayQueue.Entry.ID>) { moveQueued(entries, to: 0) }
    public func moveQueuedToBottom(_ entries: Set<PlayQueue.Entry.ID>) { moveQueued(entries, to: queue.queued.count) }

    /// Takes tracks out of the queue. They stay in the library.
    public func removeQueued(_ entries: Set<PlayQueue.Entry.ID>) {
        queue.remove(entries)
        prepareNext()
    }

    /// Whether there is anything in the queue to play.
    public var canPlayQueue: Bool { !queue.isEmpty(in: order) }

    /// Plays the queue from its top, in place of whatever is playing.
    public func playQueue() async {
        await playFirst(of: upcoming)
    }

    /// Whether there is anything in the queue to clear.
    public var canClearQueue: Bool { !queue.isEmpty(in: order) }
    /// True once the queue has been cleared, until its automatic section starts
    /// again.
    public var isQueueCleared: Bool { queue.isCleared }

    /// Empties both sections of the queue. What is playing carries on, and playback
    /// stops when it ends. The automatic section does not fill in until a track is
    /// chosen.
    public func clearQueue() {
        queue.clear()
        prepareNext()
    }

    private func inOrder(_ ids: Set<Library.Track.ID>) -> [Library.Track.ID] {
        ids.filter { places[$0] != nil }.sorted { places[$0]! < places[$1]! }
    }

    // MARK: Next and Previous

    public var canGoToNext: Bool {
        let planned = planned
        return planned.current != nil && planned.next(in: order, passingOver: isAway) != nil
    }

    public var canGoToPrevious: Bool { planned.current != nil }

    /// Plays the next track, even if the one before it was paused.
    public func goToNext() async {
        let planned = planned
        guard planned.current != nil else { return }
        await playFirst(of: planned.upcoming(in: order))
    }

    /// Plays the track from its start again, or the one that played before it if
    /// this has only just started. The first track that was played always starts
    /// again.
    public func goToPrevious() async {
        let planned = planned
        guard planned.current != nil else { return }
        let before = planned.played.reversed().filter { !unplayable.contains($0.track) }.map(PlayQueue.Step.played)
        let hasJustStarted = !pending.isEmpty || player.position <= 3
        if hasJustStarted, !before.isEmpty {
            await playFirst(of: before)
        } else {
            await player.restart()
        }
    }

    /// The queue as it will be once the track that is on its way has opened. Next
    /// and Previous go from there, so that pressing twice goes two tracks.
    private var planned: PlayQueue {
        pending.reduce(into: queue) { $0.take($1) }
    }

    /// Everything that could play next, in order.
    private var upcoming: [PlayQueue.Step] { queue.upcoming(in: order) }

    public func dismissProblem() {
        ownProblem = nil
        player.dismissProblem()
    }

    // MARK: Tags and order

    /// The tags of a track in the list, as soon as they have been read.
    public func tags(of track: Library.Track) -> Tags? { newTags[track.id] ?? track.tags }

    /// - Parameters:
    ///   - isNewOrder: True if most tracks may change places.
    ///   - isNewSorting: True if the user changed how the tracks are sorted.
    private func arrange(isNewOrder: Bool = false, isNewSorting: Bool = false) {
        let wasEmpty = tracks.isEmpty
        let arranged = added.inFolderOrder()
        let lastOrder = order
        tracks = sorting.map { arranged.sorted(by: $0) } ?? arranged
        order = tracks.map(\.id)
        places = Dictionary(uniqueKeysWithValues: zip(order, order.indices))
        unplayable = Set(tracks.lazy.filter { $0.problem != nil }.map(\.id))
        queue.keep(of: lastOrder) { places[$0] != nil }
        if isNewSorting { queue.listChangedOrder(to: order) }
        newTags = [:]
        let isFilled = wasEmpty && !tracks.isEmpty
        if isFilled || (isNewOrder && tracks.count > 2_000) { arrangement += 1 }
        prepareNext()
    }

    /// Reads the tags of the first folder, which say which track is first. If
    /// that takes too long, the first file will have to do.
    private func findFirstTrack() async {
        let folder = added.first?.folder
        let ids = Set(added.prefix { $0.folder == folder }.map(\.id))
        readTagsInBackground(of: ids)
        let latest = ContinuousClock.now + .seconds(2)
        while !reading.isDisjoint(with: ids), ContinuousClock.now < latest {
            try? await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Reads the tags of these tracks, if they have not been read, or again if
    /// their files have changed.
    private func readTagsInBackground(of ids: Set<Library.Track.ID>, again: Bool = false) {
        guard !ids.isEmpty else { return }
        let ids = added.filter { ids.contains($0.id) && (again || $0.tags == nil || $0.areTagsOld) && !reading.contains($0.id) }
            .map(\.id)
        guard !ids.isEmpty else { return }
        reading.formUnion(ids)
        Task {
            // Showing a large list in a new order holds up the window for a
            // moment, so that is done less and less often.
            var wait = Duration.seconds(3)
            var lastArranged = ContinuousClock.now
            for await batch in library.readTags(of: ids) {
                for index in added.indices {
                    guard let tags = batch[added[index].id] else { continue }
                    added[index].tags = tags
                    added[index].areTagsOld = false
                }
                newTags.merge(batch) { $1 }
                // In folder order, tracks move only within their own folder. Sorted
                // by a column, they could move anywhere, so that waits for the rest.
                guard sorting == nil, ContinuousClock.now - lastArranged > wait else { continue }
                if !added.inFolderOrder().elementsEqual(tracks, by: { $0.id == $1.id }) { arrange() }
                lastArranged = .now
                wait *= 2
            }
            if !newTags.isEmpty { arrange(isNewOrder: sorting != nil) }
            reading.subtract(ids)
        }
    }

    // MARK: Playing in order

    /// Goes on when a track has ended. If nothing follows it, nothing is playing,
    /// as when the app is first opened.
    private func playNext() async {
        let ended = queue.current
        await playFirst(of: upcoming)
        // Unless it was played again in the meantime, or something else was.
        guard let ended, queue.current == ended, pending.isEmpty, player.isAtEnd else { return }
        await player.close()
        queue.finish()
    }

    /// Why a track is to be opened.
    private enum Occasion {
        /// Its turn came.
        case cameUp
        /// The user asked for it, so it is tried whatever is known of its source, and
        /// if it cannot be opened, there is an alert that says why.
        case chosen
        /// It was open when the app last quit. Nothing comes of not finding it.
        case leftOpen
    }

    /// Plays the first of these steps whose track can be opened, and takes it in
    /// the queue. Those before it have come up and could not be played, so the queue
    /// goes past them. There is one alert, for the first that was not known to have
    /// anything wrong with it, and none if there has just been a problem.
    /// - Parameters:
    ///   - place: Where to start in the first of them, in seconds.
    ///   - paused: True to open the track and not play it.
    ///   - first: Why the first of them is to be opened. The turn of the rest came.
    private func playFirst(
        of steps: [PlayQueue.Step], at place: TimeInterval = 0, paused: Bool = false, afterProblem: Bool = false,
        first: Occasion = .cameUp
    ) async {
        guard !steps.isEmpty else { return }
        // This is asked for now, and not what the alert is about.
        endMountAlert(.withdrawn)
        openings += 1
        let thisOpening = openings
        // Those that were on their way are passed by, as if they had played.
        let before = pending
        pending = before + [steps[0]]
        // Those that were tried.
        var refused: [(Library.Track.ID, URL?)] = []
        // True once the user chose a track, was asked whether to connect its drive,
        // and it was left unconnected.
        var wasLeft = false
        var didOpen = false
        await player.open(
            steps.enumerated().map { index, step in
                let id = step.track
                let occasion = index == 0 ? first : .cameUp
                return Player.Candidate(name: track(id)?.name ?? "") { [weak self] in
                    guard let self else { throw CancellationError() }
                    return try await locate(id, occasion, opening: thisOpening)
                }
            },
            at: place, paused: paused, afterProblem: afterProblem,
            refused: { index, url, error in
                let step = steps[index]
                let wasTried = !(error is Player.PassedOver)
                let wasChosen = index == 0 && first == .chosen
                // It was known to have something wrong with it, so that is no news.
                let wasMarked = unplayable.contains(step.track)
                if wasTried { refused.append((step.track, url)) }
                queue.pass(step)
                if index + 1 < steps.count { pending = before + [steps[index + 1]] }
                // The user has just said no, or did not ask for this track.
                if let away = error as? Away {
                    if wasChosen, away == .declined || away == .couldNotMount { wasLeft = true }
                    return away != .declined && wasChosen
                }
                return wasTried && (wasChosen || !wasMarked)
            },
            opened: {
                didOpen = true
                for step in before + [steps[$0]] { queue.take(step) }
                pending = []
                resumeAt = nil
            }
        )
        if thisOpening == openings { pending = [] }
        // What was playing stopped for the alert, so the queue goes on.
        if wasLeft, !didOpen, steps.count == 1, thisOpening == openings {
            await playFirst(of: upcoming, afterProblem: problem != nil)
        }
        prepareNext()
        // It may only just have been downloaded.
        if let currentID { readTagsInBackground(of: [currentID]) }
        if let currentID, unplayable.contains(currentID) { await mark(currentID, nil) }
        await markRefused(refused)
    }

    /// Why a track whose drive is not connected was not opened. Nothing is said of
    /// it, unless the user chose the track and has not just said no.
    private enum Away: LocalizedError {
        /// The drive has to be plugged in.
        case unplugged
        /// This device is on no network.
        case offline
        /// The user would not have the drive connected, or gave no answer.
        case declined
        /// The system could not connect the drive.
        case couldNotMount

        var errorDescription: String? { LibraryError.sourceNotFound.errorDescription }
    }

    private enum MountAnswer {
        case connect, leave
        /// Something else was asked for in the meantime.
        case withdrawn
    }

    /// Finds a track's file, for it to be opened. If its source cannot be reached,
    /// the rest of that source's tracks are not looked for as their turns come,
    /// until the source has been found again.
    ///
    /// A drive on a network is connected here, at the moment that one of its tracks
    /// has to be played and never before, and only if the user says so.
    /// - Parameter opening: Which call of `playFirst` this is for.
    private func locate(_ id: Library.Track.ID, _ occasion: Occasion, opening: Int) async throws -> URL {
        let source = track(id)?.source
        if occasion == .cameUp, let source {
            if away.contains(source) { throw Player.PassedOver() }
            if offline.contains(source), await !hasNetwork(during: opening) { throw Player.PassedOver() }
        }
        do {
            let url = try await library.url(of: id)
            if let source { found(source) }
            return url
        } catch LibraryError.sourceNotFound {
            guard occasion != .leftOpen, let source else { throw LibraryError.sourceNotFound }
            guard let drive = try? await library.absentDrive(of: source) else {
                // Its folder is gone from a drive that is connected.
                away.insert(source)
                throw LibraryError.sourceNotFound
            }
            guard drive.isOnNetwork else {
                away.insert(source)
                throw Away.unplugged
            }
            guard await hasNetwork(during: opening) else {
                trace.notice("Passed over \(drive.name, privacy: .public), with no network")
                offline.insert(source)
                throw Away.offline
            }
            offline.remove(source)
            switch await askToMount(drive.name, for: id, opening: opening) {
            case .withdrawn:
                throw CancellationError()
            case .leave:
                trace.notice("Left \(drive.name, privacy: .public) unconnected")
                leaveUnmounted(source)
                throw Away.declined
            case .connect:
                break
            }
            do {
                try await library.mount(source)
            } catch {
                log.error("Could not connect \(drive.name, privacy: .public): \(error, privacy: .public)")
                leaveUnmounted(source)
                throw Away.couldNotMount
            }
            do {
                let url = try await library.url(of: id)
                found(source)
                // The rest of its tracks are marked no longer, and their tags are read.
                Task { await self.check([source]) }
                return url
            } catch LibraryError.sourceNotFound {
                leaveUnmounted(source)
                throw Away.couldNotMount
            }
        }
    }

    /// A source was reached, so its tracks are tried as their turns come.
    /// - Returns: Whether they were being passed over.
    @discardableResult
    private func found(_ source: Int64) -> Bool {
        offline.remove(source)
        waits.removeValue(forKey: source)?.cancel()
        return away.remove(source) != nil
    }

    /// Passes over the tracks of a source whose drive was not connected when it was
    /// time to. After 24 hours, the next of them to come up is tried again.
    private func leaveUnmounted(_ source: Int64) {
        away.insert(source)
        waits[source]?.cancel()
        waits[source] = Task { [weak self, clock] in
            guard (try? await clock.sleep(for: .seconds(24 * 60 * 60))) != nil, let self else { return }
            waits[source] = nil
            away.remove(source)
        }
    }

    /// Whether this device is on a network. That is found out once for all the
    /// tracks that one call of `playFirst` goes through.
    private func hasNetwork(during opening: Int) async -> Bool {
        if let network, network.opening == opening { return network.isUp }
        let isUp = await library.disk.hasNetwork()
        network = (opening, isUp)
        return isUp
    }

    /// Stops what is playing, shows the alert, and waits for its answer. With none
    /// in 30 seconds, the answer is no.
    private func askToMount(_ drive: String, for id: Library.Track.ID, opening: Int) async -> MountAnswer {
        await player.pause()
        // Something else may have been asked for in the meantime.
        guard opening == openings else { return .withdrawn }
        endMountAlert(.withdrawn)
        return await withCheckedContinuation { answer in
            mountAlert = MountAlert(drive: drive, track: track(id).map { lines(for: $0).title } ?? "")
            asking = (answer, Task { [weak self, clock] in
                guard let self else { return }
                await countDown(on: clock)
            })
        }
    }

    /// Counts down the seconds that are left to answer the alert, and then takes it
    /// away, as if the answer were no. This ends early if its task is canceled.
    private func countDown<C: Clock<Duration>>(on clock: C) async {
        let whole = mountAlert?.secondsLeft ?? 0
        // Each second from when the alert went up, however long the rest takes.
        let start = clock.now
        for passed in 1...max(whole, 1) {
            guard (try? await clock.sleep(until: start.advanced(by: .seconds(passed)), tolerance: nil)) != nil else {
                return
            }
            mountAlert?.secondsLeft = whole - passed
        }
        endMountAlert(.leave)
    }

    /// Answers the alert: to have the system connect the drive, or to go on without
    /// it.
    public func answerMountAlert(connect: Bool) {
        endMountAlert(connect ? .connect : .leave)
    }

    private func endMountAlert(_ answer: MountAnswer) {
        guard let asking else { return }
        self.asking = nil
        mountAlert = nil
        asking.timeout.cancel()
        asking.answer.resume(returning: answer)
    }

    private func isAway(_ id: Library.Track.ID) -> Bool {
        track(id).map { away.contains($0.source) } ?? false
    }

    /// Takes out of the queue the tracks ahead of a step whose sources cannot be
    /// reached. The player went on to that step by itself, so they have come up.
    private func passAway(before step: PlayQueue.Step) {
        let ahead: ArraySlice<PlayQueue.Entry>
        switch step {
        case .queued(let entry):
            guard let index = queue.queued.firstIndex(where: { $0.id == entry.id }) else { return }
            ahead = queue.queued[..<index]
        case .automatic:
            ahead = queue.queued[...]
        case .current, .chosen, .interrupting, .played:
            return
        }
        let passed = Set(ahead.filter { isAway($0.track) }.map(\.id))
        if !passed.isEmpty { queue.remove(passed) }
    }

    /// Downloads and loads the track that follows the open one, for the engine to
    /// go straight on to. If that does not work, nothing is said until it is time to
    /// play it. Tracks whose sources cannot be reached are not waited for.
    private func prepareNext() {
        let following = currentID == nil ? nil : queue.next(in: order, passingOver: isAway)
        guard following != next?.step else { return }
        next?.preparing.cancel()
        guard let following, let track = track(following.track) else {
            next = nil
            Task { [player] in await player.prepare(nil) }
            return
        }
        next = (following, Task { [weak self, library, player] in
            await player.prepare(nil)
            guard let url = try? await library.url(of: track.id), !Task.isCancelled else { return }
            self?.readTagsInBackground(of: [track.id])
            self?.handed = (following, url)
            await player.prepare(url, named: track.name)
        })
    }

    // MARK: Missing and unplayable tracks

    /// Marks tracks that could not be opened or played. If a file is not there, its
    /// source is checked, to tell a missing file from a disconnected drive.
    private func markRefused(_ refused: [(id: Library.Track.ID, url: URL?)]) async {
        var sources: Set<Int64> = []
        for track in refused {
            if let problem = await library.problem(with: track.id, at: track.url) {
                await mark(track.id, problem)
            } else if let source = try? await library.source(of: track.id) {
                sources.insert(source)
            }
        }
        await check(Array(sources))
    }

    private func mark(_ id: Library.Track.ID, _ problem: TrackProblem?) async {
        await useLibrary {
            try await library.mark(id, problem)
            guard let index = added.firstIndex(where: { $0.id == id }) else { return }
            added[index].problem = problem
            arrange()
        }
    }

    /// Whether any of these tracks has something wrong with it, so that
    /// reconnecting may help.
    public func canReconnect(_ ids: Set<Library.Track.ID>) -> Bool {
        ids.contains(where: unplayable.contains)
    }

    /// Has the system connect the drives that these tracks are on, if they are not
    /// connected, and then checks their sources, so that the tracks which can be
    /// reached now are marked no longer. The system may show a window of its own.
    public func reconnect(_ ids: Set<Library.Track.ID>) async {
        var sources: Set<Int64> = []
        for id in ids {
            if let source = try? await library.source(of: id) { sources.insert(source) }
        }
        // One alert is enough.
        var failure: PlaybackProblem?
        for source in sources.sorted() {
            do {
                try await library.mount(source)
            } catch {
                log.error("Could not reconnect source \(source): \(error, privacy: .public)")
                guard failure == nil, let drive = try? await library.absentDrive(of: source) else { continue }
                let why = (error as? Library.CouldNotMount)?.reason ?? reason(for: error)
                failure = .couldNotConnect(drive: drive.name, reason: why)
            }
        }
        await check(sources.sorted())
        if let failure { ownProblem = failure }
    }

    /// Removes every track with one of these problems.
    public func removeTracks(with problems: Set<TrackProblem>) async {
        launchQuestion = nil
        await remove(Set(added.filter { $0.problem.map(problems.contains) ?? false }.map(\.id)))
    }

    public func dismissLaunchQuestion() { launchQuestion = nil }

    // MARK: Keeping up to date

    /// Checks every source, and then goes on checking those on local drives every
    /// minute and the others every 10 minutes, until its task is canceled. Once
    /// everything has been checked, it asks about what is wrong.
    public func keepUpToDate() async {
        launchChecksLeft = 2
        async let local: Void = keepChecking(local: true, every: .seconds(60))
        async let others: Void = keepChecking(local: false, every: .seconds(600))
        _ = await (local, others)
    }

    private func keepChecking(local: Bool, every interval: Duration) async {
        await checkSources(local: local)
        launchChecksLeft -= 1
        if launchChecksLeft == 0 { askAboutTroubledTracks() }
        while (try? await clock.sleep(for: interval)) != nil { await checkSources(local: local) }
    }

    private func askAboutTroubledTracks() {
        guard !hasAsked, !Task.isCancelled else { return }
        hasAsked = true
        let count = { (problem: TrackProblem) in self.added.count { $0.problem == problem } }
        let tracks = TroubledTracks(missing: count(.missing), unplayable: count(.unplayable))
        if tracks.missing + tracks.unplayable > 0 { launchQuestion = tracks }
    }

    /// Checks every source, or only those on local drives, or only the others.
    func checkSources(local: Bool? = nil) async {
        await useLibrary { await check(try await library.sources(local: local)) }
    }

    private func check(_ sources: [Int64]) async {
        guard !sources.isEmpty else { return }
        await withTaskGroup(of: (source: Int64, check: Library.Check?).self) { group in
            var left = sources[...]
            func checkNext() {
                guard let source = left.popFirst() else { return }
                group.addTask { [library] in
                    do {
                        return (source, try await library.check(source))
                    } catch {
                        log.error("Could not check source \(source): \(error, privacy: .public)")
                        return (source, nil)
                    }
                }
            }
            // One on a slow drive must not hold up the rest for long.
            for _ in 0..<8 { checkNext() }
            // Many small changes are shown together, since each time takes a while
            // in a large library.
            var isChanged = false
            var toRead: Set<Library.Track.ID> = []
            var shown: ContinuousClock.Instant?
            for await (source, check) in group {
                checkNext()
                guard let check else { continue }
                // Its tracks are tried again as their turns come.
                if check.isReachable, found(source) { prepareNext() }
                isChanged = isChanged || check.isChanged
                toRead.formUnion(check.toRead)
                guard isChanged || !toRead.isEmpty else { continue }
                if shown.map({ .now - $0 > .seconds(1) }) ?? true {
                    await show(isChanged, toRead)
                    (isChanged, toRead, shown) = (false, [], .now)
                }
            }
            await show(isChanged, toRead)
        }
    }

    private func show(_ isChanged: Bool, _ toRead: Set<Library.Track.ID>) async {
        if isChanged { await reload() }
        readTagsInBackground(of: toRead, again: true)
    }

    /// Takes over what the library has now.
    private func reload() async {
        await useLibrary {
            var (tracks, before): ([Library.Track], Int)
            repeat {
                before = version
                tracks = try await library.tracks()
            } while before != version
            // What was got ready may be somewhere else now.
            if let id = next?.step.track, added.first(where: { $0.id == id })?.name != tracks.first(where: { $0.id == id })?.name {
                next?.preparing.cancel()
                next = nil
            }
            added = tracks
            arrange()
        }
    }

    private func useLibrary(_ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            ownProblem = .couldNotUseLibrary(reason: reason(for: error))
        }
    }
}

/// What to ask before the system connects a drive.
public struct MountAlert: Equatable, Sendable {
    /// The name of the drive.
    public let drive: String
    /// What the track that is to be played is called.
    public let track: String
    /// How long is left to answer it, before it goes as if the answer were no.
    public var secondsLeft: Int

    public init(drive: String, track: String, secondsLeft: Int = 30) {
        self.drive = drive
        self.track = track
        self.secondsLeft = secondsLeft
    }

    public var title: String { "“\(drive)” is not connected." }
    /// What the button that says no is called. It counts down.
    public var skipWords: String { "Skip (\(secondsLeft))" }
    public var message: String {
        "Connect it to play “\(track)”? With no answer in 30 seconds, playback goes on without it."
    }
}

/// What the window says about a track, in three lines. A line is empty if there is
/// nothing to say in it.
public struct NowPlayingLines: Equatable, Sendable {
    public let title: String
    /// With the composer, if it is classical music.
    public let artist: String
    public let album: String

    init(title: String, artist: String, album: String) {
        self.title = title
        self.artist = artist
        self.album = album
    }

    /// - Parameter name: The name of the file, for a track that has no title.
    init(_ tags: Tags?, name: String) {
        title = tags?.title ?? name
        album = tags?.album ?? ""
        let isClassical = tags?.genre?.caseInsensitiveCompare("Classical") == .orderedSame
        if let artist = tags?.artist, isClassical, let composer = tags?.composer {
            self.artist = "\(artist) - \(composer)"
        } else {
            artist = tags?.artist ?? ""
        }
    }
}
