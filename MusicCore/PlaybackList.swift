//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation

/// The library's tracks, as a window shows them, and the player that plays them
/// in order. Playback goes on past a track that cannot be played, and stops
/// after the last one.
///
/// A track that turns out not to be playable is removed from the library. One
/// whose file cannot be found is not, since its drive may only be disconnected.
@MainActor
@Observable
public final class PlaybackList {
    /// In the order that they are shown and played.
    public private(set) var tracks: [Library.Track] = []
    /// How the tracks are sorted, or nil if they are in folder order.
    public var sorting: TrackComparator? {
        didSet { if sorting != oldValue { arrange(isNewOrder: true) } }
    }
    /// Changes when a large list has been put in a new order. A table should then
    /// start afresh: SwiftUI's takes over 5 seconds to move 43,000 rows, and a
    /// seventh of a second to show them anew.
    public private(set) var arrangement = 0
    /// Tags that have been read since the tracks were last arranged. They are
    /// apart from the tracks so that showing them does not touch the whole list.
    private var newTags: [Library.Track.ID: Tags] = [:]
    /// False until the library has been read.
    public private(set) var isLoaded = false
    public let player: Player

    /// The track that the player has open.
    public var currentID: Library.Track.ID? { player.fileName == nil ? nil : openID }
    public var problem: PlaybackProblem? { ownProblem ?? player.problem }
    public var canPlayOrPause: Bool { player.canPlayOrPause || !tracks.isEmpty }

    @ObservationIgnored private let library: Library
    /// The same tracks, in the order that they were added.
    @ObservationIgnored private var added: [Library.Track] = []
    /// The tracks whose tags are being read.
    @ObservationIgnored private var reading: Set<Library.Track.ID> = []
    private var openID: Library.Track.ID?
    private var ownProblem: PlaybackProblem?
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
            Task { await self.removeUnlessMissing([(openID, url)]) }
            return { await self.playFirst(of: Array(following), afterProblem: true) }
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

    /// Plays a track, or the first one after it that can be opened. If there is
    /// none, what was playing carries on.
    public func play(_ id: Library.Track.ID) async {
        guard let index = tracks.firstIndex(where: { $0.id == id }) else { return }
        await playFirst(of: Array(tracks[index...]))
    }

    /// Pauses or plays. With nothing open, it plays from the top.
    public func togglePlayPause() async {
        if player.canPlayOrPause {
            await player.togglePlayPause()
        } else {
            await playFirst(of: tracks)
        }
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
        let arranged = added.inFolderOrder()
        tracks = sorting.map { arranged.sorted(by: $0) } ?? arranged
        newTags = [:]
        if isNewOrder, tracks.count > 2_000 { arrangement += 1 }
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

    /// Reads the tags of these tracks, if they have not been read.
    private func readTagsInBackground(of ids: Set<Library.Track.ID>) {
        let ids = added.filter { ids.contains($0.id) && $0.tags == nil && !reading.contains($0.id) }.map(\.id)
        guard !ids.isEmpty else { return }
        reading.formUnion(ids)
        Task {
            // Showing a large list in a new order holds up the window for a
            // moment, so that is done less and less often.
            var wait = Duration.seconds(3)
            var lastArranged = ContinuousClock.now
            for await batch in library.readTags(of: ids) {
                for index in added.indices {
                    if let tags = batch[added[index].id] { added[index].tags = tags }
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
        await playFirst(of: Array(tracks[(index + 1)...]))
    }

    /// Plays the first of these tracks that can be opened. There is one alert,
    /// for the first that cannot be, and none if there has just been a problem.
    private func playFirst(of candidates: [Library.Track], afterProblem: Bool = false) async {
        var refused: [(Library.Track.ID, URL)] = []
        await player.open(
            candidates.map { [library] track in
                Player.Candidate(name: track.name) { try await library.url(of: track.id) }
            },
            afterProblem: afterProblem,
            refused: { refused.append((candidates[$0].id, $1)) },
            opened: { openID = candidates[$0].id }
        )
        prepareNext()
        // It may only just have been downloaded.
        if let openID { readTagsInBackground(of: [openID]) }
        await removeUnlessMissing(refused)
    }

    /// Downloads and loads the track after the open one, for the engine to go
    /// straight on to. If that does not work, nothing is said until it is time to
    /// play it.
    private func prepareNext() {
        let following = tracks.drop { $0.id != openID }.dropFirst().first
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

    /// Removes tracks that could not be played, if their files are there.
    private func removeUnlessMissing(_ unplayable: [(id: Library.Track.ID, url: URL)]) async {
        var ids: Set<Library.Track.ID> = []
        for track in unplayable where await library.canRead(track.url) { ids.insert(track.id) }
        if !ids.isEmpty { await remove(ids) }
    }

    private func useLibrary(_ body: () async throws -> Void) async {
        do {
            try await body()
        } catch {
            ownProblem = .couldNotUseLibrary(reason: reason(for: error))
        }
    }
}
