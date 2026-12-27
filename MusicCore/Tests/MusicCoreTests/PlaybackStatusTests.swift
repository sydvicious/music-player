//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import MusicCore
import Testing

/// The window says what the player is doing in words, so each status needs
/// words of its own.
struct PlaybackStatusTests {
    @Test(arguments: [
        (PlaybackStatus.noFile, "No file open"),
        (.playing, "Playing"),
        (.paused, "Paused"),
        (.couldNotOpen, "Could not open the file"),
        (.couldNotPlay, "Could not play the file"),
    ])
    func saysItselfInWords(status: PlaybackStatus, words: String) {
        #expect(status.words == words)
    }
}
