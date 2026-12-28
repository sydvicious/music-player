//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

/// The player's window: the controls, and under them the tracks to be played.
struct ContentView: View {
    let list: PlaybackList
    /// Asks for files and folders to add to the list.
    let open: () -> Void
    @State private var selection: Set<PlaybackList.Track.ID> = []

    var body: some View {
        VStack(spacing: 0) {
            PlayerControls(list: list)
                .padding()
            tracks
        }
        .frame(minWidth: 360, minHeight: 320)
        .onAppear {
            if list.tracks.isEmpty { open() }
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
                if list.tracks.isEmpty { open() }
            }
        ) {
            Button("OK") {}
        } message: {
            Text(list.problem?.reason ?? "")
        }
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
        .contextMenu(forSelectionType: PlaybackList.Track.ID.self) { ids in
            if ids.count == 1, let id = ids.first {
                Button("Play") { Task { await list.play(id) } }
            }
        } primaryAction: { ids in
            // A double-click, or Return.
            guard let id = list.tracks.first(where: { ids.contains($0.id) })?.id else { return }
            Task { await list.play(id) }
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
