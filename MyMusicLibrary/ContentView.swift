//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import SwiftUI

/// The player's window. It has nothing to play yet, and says so.
struct ContentView: View {
    var body: some View {
        Text(PlaybackStatus.noFile.words)
            .font(.title2)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .frame(minWidth: 360, minHeight: 160)
    }
}
