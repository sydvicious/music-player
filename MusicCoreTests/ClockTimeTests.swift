//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import MusicCore
import Testing

struct ClockTimeTests {
    @Test(arguments: [
        (0, "0:00"),
        (9.99, "0:09"),
        (60, "1:00"),
        (83.278, "1:23"),
        (600, "10:00"),
        (3599.9, "59:59"),
        (3723, "1:02:03"),
        (-1, "0:00"),
        (.nan, "0:00"),
        (.infinity, "0:00"),
    ] as [(TimeInterval, String)])
    func readsLikeAClock(seconds: TimeInterval, words: String) {
        #expect(clockTime(seconds) == words)
    }

    /// With the time so far, it adds up to the length of the track as the list shows it.
    @Test(arguments: [
        (0, 83.278, "-1:23"),
        (31.4, 83.278, "-0:52"),
        (83.278, 83.278, "-0:00"),
        (90, 83.278, "-0:00"),
        (10, 3700, "-1:01:30"),
        (0, 0, "0:00"),
    ])
    func saysHowMuchTimeIsLeft(position: TimeInterval, duration: TimeInterval, words: String) {
        #expect(clockTimeLeft(at: position, of: duration) == words)
    }
}
