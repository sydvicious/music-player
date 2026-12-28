//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation
import os

private let log = Logger(subsystem: "com.sydpolk.MyMusicLibrary", category: "library")

/// The library's tracks, as a window shows them, and the player that plays them
/// in order. Playback goes on past a track that cannot be played, and stops
/// after the last one.
///
/// A track that turns out not to be playable, or whose file is gone or cannot be
/// reached, is marked, and skipped for as long as it is.
@MainActor
@Observable
public final class PlaybackList {
    /// In the order that they are shown and played.
    public private(set) var tracks: [Library.Track] = []
    /// How the tracks are sorted, or nil if they are in folder order.
    public var sorting: TrackComparator? {
        didSet { if sorting != oldValue { arrange(isNewOrder: true) } }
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
    public var currentID: Library.Track.ID? { player.fileName == nil ? nil : openID }
    /// What the window says about the track that is playing or paused.
    public var nowPlaying: NowPlayingLines {
        guard let currentID, let track = tracks.first(where: { $0.id == currentID }) else {
            return NowPlayingLines(title: "(no track playing)", artist: "", album: "")
        }
        return NowPlayingLines(tags(of: track), name: track.name)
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
    private var openID: Library.Track.ID?
    private var ownProblem: PlaybackProblem?
    /// The track that is on its way to being opened, which a slow drive can take a
    /// while over.
    private var openingID: Library.Track.ID?
    @ObservationIgnored private var openings = 0
    /// The track being got ready to follow the open one, or ready already.
    @ObservationIgnored private var next: (id: Library.Track.ID, preparing: Task<Void, Never>)?

    public init(player: Player, library: Library) {
        self.player = player
        self.library = library
        player.whenFinished = { [weak self] in await self?.playNext() }
        player.whenWentOn = { [weak self] in
            guard let self else { return }
            openID = next?.id
            prepareNext()
        }
        player.whenFailed = { [weak self] url in
            guard let self, let openID else { return {} }
            self.openID = nil
            next = nil
            let following = tracks.drop { $0.id != openID }.dropFirst()
            Task { await self.markRefused([(openID, url)]) }
            return { await self.playFirst(of: self.playable(following), afterProblem: true) }
        }
    }

    /// Reads the library, and does not play it.
    public func load() async {
        await useLibrary {
            added = try await library.tracks()
            arrange()
            isLoaded = true
        }
        readTagsInBackground(of: Set(added.map(\.id)))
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
                if currentID == nil { await playFirst(of: tracks) }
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
            if let openID, ids.contains(openID) {
                self.openID = nil
                await player.close()
            }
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

    /// Plays a track, or the first one after it that can be opened. If there is
    /// none, what was playing carries on.
    public func play(_ id: Library.Track.ID) async {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        // This one is tried whatever is wrong with it, since it may work by now.
        await playFirst(of: [tracks[index]] + playable(tracks[(index + 1)...]))
    }

    /// Pauses or plays. With nothing open, it plays from the top.
    public func togglePlayPause() async {
        if player.canPlayOrPause {
            await player.togglePlayPause()
        } else {
            // If nothing is playable, trying says why.
            let playable = playable(tracks[...])
            await playFirst(of: playable.isEmpty ? tracks : playable)
        }
    }

    // MARK: Next and Previous

    public var canGoToNext: Bool { place.map { tracks[($0 + 1)...].contains { $0.problem == nil } } ?? false }
    public var canGoToPrevious: Bool { place != nil }

    /// Plays the next track, even if the one before it was paused.
    public func goToNext() async {
        guard let place else { return }
        await playFirst(of: playable(tracks[(place + 1)...]))
    }

    /// Plays the track from its start again, or the one before it if this has only
    /// just started. The first track always starts again.
    public func goToPrevious() async {
        guard let place else { return }
        let before = Array(playable(tracks[..<place]).reversed())
        let hasJustStarted = openingID != nil || player.position <= 3
        if hasJustStarted, !before.isEmpty {
            await playFirst(of: before)
        } else {
            await player.restart()
        }
    }

    /// Where Next and Previous go from. That is the track on its way, if there is
    /// one, so that pressing twice goes two tracks.
    private var place: Int? {
        guard let id = openingID ?? currentID else { return nil }
        return tracks.firstIndex { $0.id == id }
    }

    public func dismissProblem() {
        ownProblem = nil
        player.dismissProblem()
    }

    // MARK: Tags and order

    /// The tags of a track in the list, as soon as they have been read.
    public func tags(of track: Library.Track) -> Tags? { newTags[track.id] ?? track.tags }

    /// - Parameter isNewOrder: True if most tracks may change places.
    private func arrange(isNewOrder: Bool = false) {
        let wasEmpty = tracks.isEmpty
        let arranged = added.inFolderOrder()
        tracks = sorting.map { arranged.sorted(by: $0) } ?? arranged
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
        guard let index = tracks.firstIndex(where: { $0.id == openID }) else { return }
        await playFirst(of: playable(tracks[(index + 1)...]))
    }

    private func playable(_ tracks: ArraySlice<Library.Track>) -> [Library.Track] {
        tracks.filter { $0.problem == nil }
    }

    /// Plays the first of these tracks that can be opened. There is one alert,
    /// for the first that cannot be, and none if there has just been a problem.
    private func playFirst(of candidates: [Library.Track], afterProblem: Bool = false) async {
        guard !candidates.isEmpty else { return }
        openings += 1
        let thisOpening = openings
        openingID = candidates[0].id
        var refused: [(Library.Track.ID, URL?)] = []
        await player.open(
            candidates.map { [library] track in
                Player.Candidate(name: track.name) { try await library.url(of: track.id) }
            },
            afterProblem: afterProblem,
            refused: {
                refused.append((candidates[$0].id, $1))
                if $0 + 1 < candidates.count { openingID = candidates[$0 + 1].id }
            },
            opened: {
                openID = candidates[$0].id
                openingID = nil
            }
        )
        if thisOpening == openings { openingID = nil }
        prepareNext()
        // It may only just have been downloaded.
        if let openID { readTagsInBackground(of: [openID]) }
        if let openID, added.contains(where: { $0.id == openID && $0.problem != nil }) { await mark(openID, nil) }
        await markRefused(refused)
    }

    /// Downloads and loads the track after the open one, for the engine to go
    /// straight on to. If that does not work, nothing is said until it is time to
    /// play it.
    private func prepareNext() {
        let following = tracks.drop { $0.id != openID }.dropFirst().first { $0.problem == nil }
        guard following?.id != next?.id else { return }
        next?.preparing.cancel()
        guard let following else {
            next = nil
            Task { [player] in await player.prepare(nil) }
            return
        }
        next = (following.id, Task { [weak self, library, player] in
            await player.prepare(nil)
            guard let url = try? await library.url(of: following.id), !Task.isCancelled else { return }
            self?.readTagsInBackground(of: [following.id])
            await player.prepare(url, named: following.name)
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
            if let id = next?.id, added.first(where: { $0.id == id })?.name != tracks.first(where: { $0.id == id })?.name {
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
