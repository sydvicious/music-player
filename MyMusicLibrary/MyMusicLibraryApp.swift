//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import SwiftUI

@main
struct MyMusicLibraryApp: App {
    var body: some Scene {
        // One window, not a WindowGroup: there is one player.
        Window("My Music Library", id: "player") {
            ContentView()
        }
    }
}
