//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI
import UniformTypeIdentifiers

/// The play queue, at the side of the window. The tracks that were queued by hand
/// are first, and can be put in another order. Under them are the tracks that
/// follow in the library, which play once the others have.
struct QueuePanel: View {
    let list: PlaybackList
    @State private var selection: Set<Row> = []
    @Environment(\.textSize) private var textSize

    /// A row of either section. An entry of the queue and a track of the library
    /// can have the same number, and the list must not take one for the other.
    enum Row: Hashable {
        case queued(PlayQueue.Entry.ID)
        case automatic(Library.Track.ID)
    }

    var body: some View {
        let queued = list.queued
        let automatic = list.automatic
        List(selection: $selection) {
            Section {
                ForEach(queued, id: \.row) { item in
                    QueueRow(list: list, track: item.track, canMove: true)
                }
                .onMove { rows, index in
                    list.moveQueued(Set(rows.map { queued[$0].id }), to: index)
                }
                if queued.isEmpty {
                    note("To queue tracks, drag them here, or choose Play Next or Add to Queue.")
                }
            } header: {
                HStack {
                    heading("Up Next")
                    Spacer()
                    // These are for both sections, so they are at the top of the panel.
                    Button("Play") { Task { await list.playQueue() } }
                        .buttonStyle(.borderless)
                        .font(.scaled(.subheadline, textSize))
                        .disabled(!list.canPlayQueue)
                        .help("Plays the queue from its top, in place of whatever is playing.")
                    Button("Clear") { list.clearQueue() }
                        .buttonStyle(.borderless)
                        .font(.scaled(.subheadline, textSize))
                        .disabled(!list.canClearQueue)
                        .help("Empties the queue. Playback stops after the track that is playing.")
                }
            }
            Section {
                ForEach(automatic, id: \.row) { track in
                    QueueRow(list: list, track: track, canMove: false)
                }
                if automatic.isEmpty {
                    note(
                        list.tracks.isEmpty ? "The library is empty."
                            : list.isQueueCleared ? "The queue was cleared. Double-click a track to fill it again."
                            : "Nothing follows in the library.")
                }
            } header: {
                heading("Then, from the Library")
            }
        }
        .contextMenu(forSelectionType: Row.self) { rows in
            menu(for: rows)
        } primaryAction: { rows in
            // A double-click, or Return, which is the same as Play Now.
            Task { await list.playNow(queued: entries(in: rows), automatic: tracks(in: rows)) }
        }
        .onDeleteCommand { list.removeQueued(entries(in: selection)) }
        // The same as Play Next.
        .dropDestination(for: TrackDrag.self) { tracks, _ in
            Task { await list.playNext(Set(tracks.map(\.id))) }
            return !tracks.isEmpty
        }
    }

    private func heading(_ words: String) -> some View {
        Text(words).font(.scaled(.subheadline, textSize))
    }

    /// What a section says when it has no tracks.
    private func note(_ words: String) -> some View {
        Text(words)
            .font(.scaled(.subheadline, textSize))
            .foregroundStyle(.secondary)
            .selectionDisabled()
    }

    private func entries(in rows: Set<Row>) -> Set<PlayQueue.Entry.ID> {
        Set(rows.compactMap { if case .queued(let entry) = $0 { entry } else { nil } })
    }

    private func tracks(in rows: Set<Row>) -> Set<Library.Track.ID> {
        Set(rows.compactMap { if case .automatic(let track) = $0 { track } else { nil } })
    }

    /// Rows of both sections together have only reconnecting in common.
    @ViewBuilder
    private func menu(for rows: Set<Row>) -> some View {
        let entries = entries(in: rows)
        let tracks = tracks(in: rows)
        // The tracks of every row, for those that are marked, since their drive
        // may only need connecting.
        let all = tracks.union(list.queued.filter { entries.contains($0.id) }.map(\.track.id))
        if !rows.isEmpty {
            Button("Play Now") { Task { await list.playNow(queued: entries, automatic: tracks) } }
        }
        if !entries.isEmpty, tracks.isEmpty {
            Button("Move to Top") { list.moveQueuedToTop(entries) }
            Button("Move to Bottom") { list.moveQueuedToBottom(entries) }
        } else if !tracks.isEmpty, entries.isEmpty {
            Button("Play Next") { Task { await list.playNext(tracks) } }
            Button("Add to Queue") { Task { await list.addToQueue(tracks) } }
        }
        if list.canReconnect(all) {
            Button("Reconnect") { Task { await list.reconnect(all) } }
        }
        if !entries.isEmpty, tracks.isEmpty {
            Divider()
            Button("Remove from Queue") { list.removeQueued(entries) }
        }
    }
}

extension PlaybackList.QueuedTrack {
    fileprivate var row: QueuePanel.Row { .queued(id) }
}

extension Library.Track {
    fileprivate var row: QueuePanel.Row { .automatic(id) }
}

/// A track in the queue: its title, and under it the artist. If something is wrong
/// with it, that is said in words before the artist.
private struct QueueRow: View {
    let list: PlaybackList
    let track: Library.Track
    /// True for a row that can be dragged to another place.
    let canMove: Bool
    @Environment(\.textSize) private var textSize

    var body: some View {
        let lines = list.lines(for: track)
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(lines.title)
                    .font(.scaled(.body, textSize))
                Text([track.problem?.words ?? "", lines.artist].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.scaled(.subheadline, textSize))
                    .foregroundStyle(.secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            if canMove {
                Image(systemName: "line.3.horizontal")
                    .font(.scaled(.body, textSize))
                    .foregroundStyle(.tertiary)
                    .help("Drag to move this track up or down")
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 1)
    }
}

/// A track of the library, as it is dragged to the queue. It means nothing to
/// another app, so it is not offered to any.
nonisolated struct TrackDrag: Codable, Transferable {
    let id: Library.Track.ID

    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(contentType: .libraryTrack).visibility(.ownProcess)
    }
}

extension UTType {
    /// Declared in the app's `Info.plist`.
    nonisolated static let libraryTrack = UTType(exportedAs: "com.sydpolk.MyMusicLibrary.track")
}
