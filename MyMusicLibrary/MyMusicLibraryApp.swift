//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

@main
struct MyMusicLibraryApp: App {
    @State private var list = PlaybackList(
        player: Player(engine: AVPlayerEngine()),
        library: Library(file: libraryFile)
    )
    @State private var isChoosing = false

    var body: some Scene {
        // One window, not a WindowGroup: there is one player.
        Window("My Music Library", id: "player") {
            ContentView(list: list, open: open)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…", action: open)
                    .keyboardShortcut("o")
                    .disabled(isChoosing)
            }
        }
    }

    private func open() {
        guard !isChoosing else { return }
        isChoosing = true
        Task {
            let chosen = await chooseMusic()
            isChoosing = false
            if let chosen {
                await list.add(chosen.urls, includingSubfolders: chosen.includesSubfolders)
            }
        }
    }
}

/// Where the library is kept, or nil while the app is hosting tests, which must
/// not touch the user's own.
private var libraryFile: URL? {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
    return .applicationSupportDirectory.appending(path: "My Music Library/Library.sqlite")
}
