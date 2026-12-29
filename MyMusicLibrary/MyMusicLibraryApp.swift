//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AppKit
import MusicCore
import SwiftUI

@main
struct MyMusicLibraryApp: App {
    @State private var list = PlaybackList(
        player: Player(engine: AVPlayerEngine(), volume: savedVolume),
        library: Library(file: libraryFile),
        sorting: savedSorting
    )
    @NSApplicationDelegateAdaptor private var quitting: Quitting
    @State private var isChoosing = false
    /// How many times the track that is playing has been asked for.
    @State private var nowPlayingRequests = 0
    @AppStorage("columns") private var columns: TableColumnCustomization<Library.Track>
    @AppStorage("textSize") private var textSize = TextSize.actual
    @AppStorage("showsQueue") private var showsQueue = true

    var body: some Scene {
        // One window, not a WindowGroup: there is one player.
        Window("My Music Library", id: "player") {
            ContentView(
                list: list, showsQueue: showsQueue, open: open, nowPlayingRequests: nowPlayingRequests,
                columns: $columns
            )
                // The panel is in the title bar. Only here, since the window of a
                // preview has a title bar of its own.
                .ignoresSafeArea(edges: .top)
                .environment(\.textSize, textSize)
                .background { PlusWithoutShift(size: $textSize) }
                .onChange(of: list.player.volume) { savedVolume = list.player.volume }
                .onChange(of: list.sorting) { savedSorting = list.sorting }
                .onAppear(perform: keepKeysForTyping)
                .onAppear { quitting.save = list.save }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Open…", action: open)
                    .keyboardShortcut("o")
                    .disabled(isChoosing)
            }
            ControlsMenu(list: list)
            // In the View menu.
            CommandGroup(before: .toolbar) {
                Button("Now Playing") { nowPlayingRequests += 1 }
                    .keyboardShortcut("l")
                    .disabled(list.currentID == nil)
                Button(showsQueue ? "Hide Queue" : "Show Queue") { showsQueue.toggle() }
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
                TextSizeCommands(size: $textSize)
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

/// The same commands as the panel's buttons, with Music.app's keys.
private struct ControlsMenu: Commands {
    let list: PlaybackList

    var body: some Commands {
        CommandMenu("Controls") {
            Button(list.player.status == .playing ? "Pause" : "Play") { Task { await list.togglePlayPause() } }
                .keyboardShortcut(.space, modifiers: [])
                .disabled(!list.canPlayOrPause)
            Button("Next") { Task { await list.goToNext() } }
                .keyboardShortcut(.rightArrow)
                .disabled(!list.canGoToNext)
            Button("Previous") { Task { await list.goToPrevious() } }
                .keyboardShortcut(.leftArrow)
                .disabled(!list.canGoToPrevious)
            Divider()
            Button("Increase Volume", action: list.player.turnUp)
                .keyboardShortcut(.upArrow)
                .disabled(list.player.volume >= 1)
            Button("Decrease Volume", action: list.player.turnDown)
                .keyboardShortcut(.downArrow)
                .disabled(list.player.volume <= 0)
        }
    }
}

/// Lets Space and the arrow keys do their usual work in an alert and while the user
/// types. Otherwise the menu would take them first, and Space would pause the music.
///
/// At any other time, Space goes to the menu before anything else, so that it plays
/// and pauses whatever has the keyboard. A list would take it, and do nothing.
private func keepKeysForTyping() {
    guard keyMonitor == nil else { return }
    let keys: Set<UInt16> = [49, 123, 124, 125, 126]
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
        guard keys.contains(event.keyCode), let window = event.window else { return event }
        if window.sheetParent != nil, !(window is NSSavePanel) {
            // An alert passes on to the menu what it has no use for, so it only gets
            // these if one of its buttons has the keyboard.
            if window.firstResponder is NSControl { window.sendEvent(event) }
            return nil
        }
        guard window is NSPanel || window.firstResponder is NSText else {
            // A list that has the keyboard takes Space before the menu does, and does
            // nothing with it. So the menu gets it first.
            guard event.keyCode == 49, event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else {
                return event
            }
            return NSApp.mainMenu?.performKeyEquivalent(with: event) == true ? nil : event
        }
        window.sendEvent(event)
        return nil
    }
}

private var keyMonitor: Any?

/// Saves the queue, and where the track is, before the app quits.
private final class Quitting: NSObject, NSApplicationDelegate {
    var save: (() async -> Void)?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let save else { return .terminateNow }
        Task {
            await save()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// How the library was sorted when the app was last used.
private var savedSorting: TrackComparator? {
    get { UserDefaults.standard.string(forKey: "sorting").flatMap(TrackComparator.init) }
    set { UserDefaults.standard.set(newValue?.rawValue, forKey: "sorting") }
}

private var savedVolume: Double {
    get { UserDefaults.standard.object(forKey: "volume") as? Double ?? 1 }
    set { UserDefaults.standard.set(newValue, forKey: "volume") }
}

/// Where the library is kept, or nil while the app is hosting tests, which must
/// not touch the user's own.
private var libraryFile: URL? {
    guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return nil }
    return .applicationSupportDirectory.appending(path: "My Music Library/Library.sqlite")
}
