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
    public private(set) var tracks: [Library.Track] = []
    /// False until the library has been read.
    public private(set) var isLoaded = false
    public let player: Player

    /// The track that the player has open.
    public var currentID: Library.Track.ID? { player.fileName == nil ? nil : openID }
    public var problem: PlaybackProblem? { ownProblem ?? player.problem }
    public var canPlayOrPause: Bool { player.canPlayOrPause || !tracks.isEmpty }

    @ObservationIgnored private let library: Library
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
            tracks = try await library.tracks()
            isLoaded = true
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
            let added = try await library.add(sources)
            let wasEmpty = tracks.isEmpty
            tracks += added
            if wasEmpty { await playFirst(of: tracks) } else { prepareNext() }
        }
    }

    /// Takes tracks out of the library, and leaves their files alone.
    public func remove(_ ids: Set<Library.Track.ID>) async {
        await useLibrary {
            try await library.remove(ids)
            tracks.removeAll { ids.contains($0.id) }
            if let openID, ids.contains(openID) {
                self.openID = nil
                await player.close()
            }
            prepareNext()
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
        await removeUnlessMissing(refused)
    }

    /// Downloads and loads the track after the open one, for the engine to go
    /// straight on to. If that does not work,
    /// nothing is said until it is time to play it.
    private func prepareNext() {
        let following = tracks.drop { $0.id != openID }.dropFirst().first
        guard following?.id != next?.id else { return }
        next?.preparing.cancel()
        guard let following else {
            next = nil
            Task { [player] in await player.prepare(nil) }
            return
        }
        next = (following.id, Task { [library, player] in
            await player.prepare(nil)
            guard let url = try? await library.url(of: following.id), !Task.isCancelled else { return }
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
