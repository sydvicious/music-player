//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

@main
struct MyMusicLibraryApp: App {
    @State private var player = Player(engine: AVPlayerEngine())
    /// True to begin with, so that the app asks for a file as it launches. That
    /// is for now, while opening a file is all there is to do.
    @State private var isChoosingFile = true

    var body: some Scene {
        // One window, not a WindowGroup: there is one player.
        Window("My Music Library", id: "player") {
            ContentView(player: player, isChoosingFile: $isChoosingFile)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…") { isChoosingFile = true }
                    .keyboardShortcut("o")
            }
        }
    }
}
