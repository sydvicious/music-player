//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation

/// The tracks that are to be played, in order, and the player that plays them.
///
/// Until there is a library, a track comes off the list once it has played to
/// its end, and after the last track playback goes back to the top. A track that
/// cannot be opened or played comes off the list when that is found out.
@MainActor
@Observable
public final class PlaybackList {
    public struct Track: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let url: URL
        public var name: String { url.lastPathComponent }
    }

    public private(set) var tracks: [Track] = []
    public let player: Player

    /// The track that the player has open.
    public var currentID: Track.ID? { player.fileName == nil ? nil : openID }
    public var problem: PlaybackProblem? { ownProblem ?? player.problem }
    public var canPlayOrPause: Bool { player.canPlayOrPause || !tracks.isEmpty }

    private var openID: Track.ID?
    private var ownProblem: PlaybackProblem?
    /// Permission to read what the user chose, kept while there are tracks.
    @ObservationIgnored private var access: [FileAccess] = []
    @ObservationIgnored private var starts = 0

    public init(player: Player) {
        self.player = player
        player.whenFinished = { [weak self] in await self?.trackFinished() }
        player.whenFailed = { [weak self] in
            guard let self, let openID else { return }
            remove(openID)
        }
    }

    /// Adds the music in these files and folders to the end of the list.
    public func add(_ urls: [URL], includingSubfolders: Bool) async {
        let access = urls.map(FileAccess.init)
        let files = await musicFiles(in: urls, includingSubfolders: includingSubfolders)
        guard !files.isEmpty else {
            ownProblem = .noMusicFound
            return
        }
        self.access += access
        await append(files)
    }

    /// Adds files to the end of the list, and starts playing if it was empty.
    public func append(_ files: [URL]) async {
        let wasEmpty = tracks.isEmpty
        tracks += files.map(Track.init)
        if wasEmpty { await playFirst(of: tracks) }
    }

    /// Plays one track, and no other in its place if it cannot be opened.
    public func play(_ id: Track.ID) async {
        guard let track = tracks.first(where: { $0.id == id }) else { return }
        await playFirst(of: [track])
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

    /// Plays the first of these tracks that can be opened.
    private func playFirst(of candidates: [Track]) async {
        starts += 1
        await player.open(
            candidates.map(\.url),
            refused: { remove(candidates[$0].id) },
            opened: { openID = candidates[$0].id }
        )
    }

    private func remove(_ id: Track.ID) {
        tracks.removeAll { $0.id == id }
        if id == openID { openID = nil }
        if tracks.isEmpty { access = [] }
    }

    private func trackFinished() async {
        guard let openID, let index = tracks.firstIndex(where: { $0.id == openID }) else { return }
        remove(openID)
        if tracks.isEmpty {
            await player.close()
            return
        }
        let thisStart = starts + 1
        await playFirst(of: Array(tracks[index...] + tracks[..<index]))
        // None of them could be opened, and nothing else has been chosen since,
        // so the player still has the track that finished.
        if self.openID == nil, thisStart == starts { await player.close() }
    }
}
