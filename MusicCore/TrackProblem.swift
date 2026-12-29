//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

/// What is wrong with a track. It is marked with this, and tried again when its
/// turn comes in the queue.
public enum TrackProblem: String, Sendable {
    /// Its file is gone, from a drive that is connected.
    case missing
    /// Its file cannot be reached just now, since its drive is not connected, or
    /// its cloud service cannot download it. It may be fine once it can be.
    case unavailable
    /// Its file is there, and this app cannot play it.
    case unplayable

    public var words: String {
        switch self {
        case .missing: "Missing"
        case .unavailable: "Unavailable"
        case .unplayable: "Unplayable"
        }
    }
}

/// How many tracks may be better removed. Those that are only unavailable are not
/// among them.
public struct TroubledTracks: Equatable, Sendable {
    public var missing: Int
    public var unplayable: Int

    public var words: String {
        func tracks(_ count: Int) -> String { count == 1 ? "1 track is" : "\(count) tracks are" }
        if unplayable == 0 { return "\(tracks(missing)) missing." }
        if missing == 0 { return "\(tracks(unplayable)) unplayable." }
        return "\(tracks(missing)) missing, and \(unplayable) \(unplayable == 1 ? "is" : "are") unplayable."
    }
}
