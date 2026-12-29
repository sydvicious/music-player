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
/// reached, is marked, and skipped for as long as it is.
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
        queue.automatic(in: order, unplayable: unplayable).compactMap(track)
    }

    public var problem: PlaybackProblem? { ownProblem ?? player.problem }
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

    /// - Parameter sorting: The order to start in.
    public init(player: Player, library: Library, sorting: TrackComparator? = nil) {
        self.player = player
        self.library = library
        self.sorting = sorting
        player.whenFinished = { [weak self] in await self?.playNext() }
        player.whenWentOn = { [weak self] url in
            guard let self else { return }
            // Not `next`, which may have changed in the moment before this.
            guard let handed, handed.url == url else {
                trace.notice("The player went on to \(player.fileName ?? "nothing", privacy: .public), which it was not given to follow")
                return
            }
            self.handed = nil
            queue.take(handed.step)
            prepareNext()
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
                    Task { await playFirst(of: [.current(current)], at: saved.position, paused: true, afterProblem: true) }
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
                if currentID == nil { await playFirst(of: order.map(PlayQueue.Step.chosen)) }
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

    /// Plays a track from the list now, or the first one after it that can be
    /// opened. If there is none, what was playing carries on. The automatic section
    /// of the queue goes on from it, and what was queued by hand stays.
    public func play(_ id: Library.Track.ID) async {
        guard let place = places[id] else { return }
        // This one is tried whatever is wrong with it, since it may work by now.
        let after = order[(place + 1)...].filter { !unplayable.contains($0) }
        await playFirst(of: ([id] + after).map(PlayQueue.Step.chosen))
    }

    /// Plays a track that was queued by hand now. The others stay where they are.
    public func play(queued entry: PlayQueue.Entry.ID) async {
        guard let entry = queue.queued.first(where: { $0.id == entry }) else { return }
        await playFirst(of: [.queued(entry)])
    }

    /// Pauses or plays. With nothing open, it plays the track that was left, or what
    /// is next, or from the top.
    public func togglePlayPause() async {
        if player.canPlayOrPause {
            await player.togglePlayPause()
            // Where it is now.
            saveSoon()
            return
        }
        var steps = upcoming
        var place: TimeInterval = 0
        if let current = queue.current, !unplayable.contains(current.track) {
            steps.insert(.current(current), at: 0)
            place = resumeAt ?? 0
        }
        // If nothing is playable, trying says why.
        if steps.isEmpty { steps = (playable.isEmpty ? order : playable).map(PlayQueue.Step.chosen) }
        await playFirst(of: steps, at: place)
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
    /// paused or on its way. The first is tried whatever is wrong with it, since it
    /// may work by now.
    private func startIfNothingIsPlaying() async {
        guard currentID == nil, pending.isEmpty, let first = queue.queued.first else {
            prepareNext()
            return
        }
        await playFirst(of: [.queued(first)] + upcoming.filter { $0 != .queued(first) })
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

    private func inOrder(_ ids: Set<Library.Track.ID>) -> [Library.Track.ID] {
        ids.filter { places[$0] != nil }.sorted { places[$0]! < places[$1]! }
    }

    // MARK: Next and Previous

    public var canGoToNext: Bool {
        let planned = planned
        return planned.current != nil && planned.next(in: order, unplayable: unplayable) != nil
    }

    public var canGoToPrevious: Bool { planned.current != nil }

    /// Plays the next track, even if the one before it was paused.
    public func goToNext() async {
        let planned = planned
        guard planned.current != nil else { return }
        await playFirst(of: planned.upcoming(in: order, unplayable: unplayable))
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
    private var upcoming: [PlayQueue.Step] { queue.upcoming(in: order, unplayable: unplayable) }

    private var playable: [Library.Track.ID] { order.filter { !unplayable.contains($0) } }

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

    private func playNext() async {
        await playFirst(of: upcoming)
    }

    /// Plays the first of these steps whose track can be opened, and takes it in
    /// the queue. There is one alert, for the first that cannot be, and none if
    /// there has just been a problem.
    /// - Parameters:
    ///   - place: Where to start in the first of them, in seconds.
    ///   - paused: True to open the track and not play it.
    private func playFirst(
        of steps: [PlayQueue.Step], at place: TimeInterval = 0, paused: Bool = false, afterProblem: Bool = false
    ) async {
        guard !steps.isEmpty else { return }
        openings += 1
        let thisOpening = openings
        // Those that were on their way are passed by, as if they had played.
        let before = pending
        pending = before + [steps[0]]
        var refused: [(Library.Track.ID, URL?)] = []
        await player.open(
            steps.map { [library] step in
                let id = step.track
                return Player.Candidate(name: track(id)?.name ?? "") { try await library.url(of: id) }
            },
            at: place, paused: paused, afterProblem: afterProblem,
            refused: {
                refused.append((steps[$0].track, $1))
                if $0 + 1 < steps.count { pending = before + [steps[$0 + 1]] }
            },
            opened: {
                for step in before + [steps[$0]] { queue.take(step) }
                pending = []
                resumeAt = nil
            }
        )
        if thisOpening == openings { pending = [] }
        prepareNext()
        // It may only just have been downloaded.
        if let currentID { readTagsInBackground(of: [currentID]) }
        if let currentID, unplayable.contains(currentID) { await mark(currentID, nil) }
        await markRefused(refused)
    }

    /// Downloads and loads the track that follows the open one, for the engine to
    /// go straight on to. If that does not work, nothing is said until it is time to
    /// play it.
    private func prepareNext() {
        let following = currentID == nil ? nil : queue.next(in: order, unplayable: unplayable)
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
    public func keepUpToDate(clock: any Clock<Duration> = ContinuousClock()) async {
        launchChecksLeft = 2
        async let local: Void = keepChecking(local: true, every: .seconds(60), clock)
        async let others: Void = keepChecking(local: false, every: .seconds(600), clock)
        _ = await (local, others)
    }

    private func keepChecking(local: Bool, every interval: Duration, _ clock: any Clock<Duration>) async {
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
        await withTaskGroup(of: Library.Check?.self) { group in
            var left = sources[...]
            func checkNext() {
                guard let source = left.popFirst() else { return }
                group.addTask { [library] in
                    do {
                        return try await library.check(source)
                    } catch {
                        log.error("Could not check source \(source): \(error, privacy: .public)")
                        return nil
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
            for await check in group {
                checkNext()
                guard let check else { continue }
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
