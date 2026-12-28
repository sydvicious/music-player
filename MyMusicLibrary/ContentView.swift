//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

/// The player's window: the controls, and under them the library's tracks.
struct ContentView: View {
    let list: PlaybackList
    /// Asks for files and folders to add to the library.
    let open: () -> Void
    @State private var selection: Set<Library.Track.ID> = []
    /// The tracks to remove, if the user says so.
    @State private var removing: Set<Library.Track.ID> = []

    var body: some View {
        VStack(spacing: 0) {
            PlayerControls(list: list)
                .padding()
            tracks
        }
        .frame(minWidth: 360, minHeight: 320)
        .task {
            await list.load()
            openIfEmpty()
        }
        .dropDestination(for: URL.self) { urls, _ in
            // A link dragged from a web page is a URL too.
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            Task { await list.add(files, includingSubfolders: true) }
            return true
        }
        .alert(
            list.problem?.title ?? "",
            isPresented: Binding { list.problem != nil } set: { isPresented in
                guard !isPresented else { return }
                list.dismissProblem()
                openIfEmpty()
            }
        ) {
            Button("OK") {}
        } message: {
            if let reason = list.problem?.reason, !reason.isEmpty { Text(reason) }
        }
    }

    /// Not if the library could not be read, since it may not be empty.
    private func openIfEmpty() {
        if list.isLoaded, list.tracks.isEmpty { open() }
    }

    private var tracks: some View {
        Table(list.tracks, selection: $selection) {
            // In words, so that nothing depends on a color or an icon alone.
            TableColumn("Status") { track in
                Text(track.id == list.currentID ? list.player.status.words : "")
            }
            .width(60)
            TableColumn("Name", value: \.name)
        }
        .contextMenu(forSelectionType: Library.Track.ID.self) { ids in
            if ids.count == 1, let id = ids.first {
                Button("Play") { Task { await list.play(id) } }
            }
            if !ids.isEmpty {
                Button("Remove from Library…") { removing = ids }
            }
        } primaryAction: { ids in
            // A double-click, or Return.
            guard let id = list.tracks.first(where: { ids.contains($0.id) })?.id else { return }
            Task { await list.play(id) }
        }
        .onDeleteCommand { removing = selection }
        .alert(
            removing.count == 1
                ? "Remove “\(list.tracks.first { removing.contains($0.id) }?.name ?? "")” from the library?"
                : "Remove \(removing.count) tracks from the library?",
            isPresented: Binding { !removing.isEmpty } set: { if !$0 { removing = [] } }
        ) {
            Button("Remove", role: .destructive) { [removing] in
                Task { await list.remove(removing) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removing.count == 1 ? "Its file stays where it is." : "Their files stay where they are.")
        }
    }
}

/// The file that is open, what it is doing, where it is in the file, and the
/// button that plays and pauses it.
private struct PlayerControls: View {
    let list: PlaybackList
    private var player: Player { list.player }

    var body: some View {
        VStack(spacing: 12) {
            if let fileName = player.fileName {
                Text(fileName)
                    .font(.title2)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
            Text(player.status.words)
            HStack {
                Text(clockTime(player.position))
                    .accessibilityLabel("Elapsed time")
                    .accessibilityValue(clockTime(player.position))
                Slider(
                    value: Binding { player.position } set: { player.seek(to: $0) },
                    // A slider needs somewhere to go, even with no file.
                    in: 0...max(player.duration, 1)
                ) {
                    Text("Position")
                } onEditingChanged: { isDragging in
                    if isDragging { player.beginDragging() } else { player.endDragging() }
                }
                .labelsHidden()
                .accessibilityValue(clockTime(player.position))
                Text(clockTime(player.duration))
                    .accessibilityLabel("Total time")
                    .accessibilityValue(clockTime(player.duration))
            }
            .monospacedDigit()
            .disabled(!player.canSeek)
            Button {
                Task { await list.togglePlayPause() }
            } label: {
                if player.status == .playing {
                    Label("Pause", systemImage: "pause.fill")
                } else {
                    Label("Play", systemImage: "play.fill")
                }
            }
            .controlSize(.large)
            .disabled(!list.canPlayOrPause)
        }
        .frame(maxWidth: .infinity)
    }
}
