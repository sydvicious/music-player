//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

/// The player's window: the file that is open, what it is doing, where it is
/// in the file, and the button that plays and pauses it.
struct ContentView: View {
    let player: Player
    @Binding var isChoosingFile: Bool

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
                Task { await player.togglePlayPause() }
            } label: {
                if player.status == .playing {
                    Label("Pause", systemImage: "pause.fill")
                } else {
                    Label("Play", systemImage: "play.fill")
                }
            }
            .controlSize(.large)
            .disabled(!player.canPlayOrPause)
        }
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .frame(minWidth: 360, minHeight: 160)
        .dropDestination(for: URL.self) { urls, _ in
            // A link dragged from a web page is a URL too.
            let files = urls.filter(\.isFileURL)
            Task { await player.open(files) }
            return !files.isEmpty
        }
        .fileImporter(isPresented: $isChoosingFile, allowedContentTypes: [.audio]) { result in
            // Failing here means that no file was chosen.
            guard let url = try? result.get() else { return }
            Task { await player.open(url) }
        }
        .alert(
            player.problem?.title ?? "",
            isPresented: Binding { player.problem != nil } set: { isPresented in
                guard !isPresented else { return }
                player.dismissProblem()
                // For now, while opening a file is all there is to do. A file
                // that is playing is left to play.
                if player.status != .playing { isChoosingFile = true }
            }
        ) {
            Button("OK") {}
        } message: {
            Text(player.problem?.reason ?? "")
        }
    }
}
