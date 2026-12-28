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
        (PlaybackStatus.noFilePlaying, "No file playing"),
        (.playing, "Playing"),
        (.paused, "Paused"),
    ])
    func saysItselfInWords(status: PlaybackStatus, words: String) {
        #expect(status.words == words)
    }
}
