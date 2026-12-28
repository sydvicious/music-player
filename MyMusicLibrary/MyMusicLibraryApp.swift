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
    /// How many times the track that is playing has been asked for.
    @State private var nowPlayingRequests = 0
    @AppStorage("columns") private var columns: TableColumnCustomization<Library.Track>

    var body: some Scene {
        // One window, not a WindowGroup: there is one player.
        Window("My Music Library", id: "player") {
            ContentView(list: list, open: open, nowPlayingRequests: nowPlayingRequests, columns: $columns)
        }
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…", action: open)
                    .keyboardShortcut("o")
                    .disabled(isChoosing)
            }
            // In the View menu.
            CommandGroup(before: .toolbar) {
                Button("Now Playing") { nowPlayingRequests += 1 }
                    .keyboardShortcut("l")
                    .disabled(list.currentID == nil)
                Divider()
                Menu("Columns") {
                    // There is always a title.
                    ForEach(TrackColumn.allCases.filter { $0 != .title }, id: \.self) { column in
                        Toggle(column.name, isOn: Binding {
                            columns[visibility: column.rawValue] != .hidden
                        } set: {
                            columns[visibility: column.rawValue] = $0 ? .visible : .hidden
                        })
                    }
                }
                Button("Sort by Folder") { list.sorting = nil }
                    .disabled(list.sorting == nil)
                Divider()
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
