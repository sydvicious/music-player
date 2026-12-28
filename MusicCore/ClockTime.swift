//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// A time as a player shows it, such as 1:23 or 1:02:03. Part of a second is
/// dropped, as on a clock, and a time that is not known is 0:00.
public func clockTime(_ seconds: TimeInterval) -> String {
    let whole = seconds.isFinite ? max(0, Int(seconds)) : 0
    let (hours, minutes) = (whole / 3600, whole / 60 % 60)
    let twoDigits = { (number: Int) in number < 10 ? "0\(number)" : "\(number)" }
    return hours > 0
        ? "\(hours):\(twoDigits(minutes)):\(twoDigits(whole % 60))"
        : "\(minutes):\(twoDigits(whole % 60))"
}
