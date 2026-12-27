//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

/// What the player is doing, and the words that say so. The words are always
/// shown, so that nothing depends on a color or an icon alone.
public enum PlaybackStatus: Equatable, Sendable {
    case noFile
    case playing
    case paused
    case couldNotOpen
    /// It opened, and then something went wrong.
    case couldNotPlay

    public var words: String {
        switch self {
        case .noFile: "No file open"
        case .playing: "Playing"
        case .paused: "Paused"
        case .couldNotOpen: "Could not open the file"
        case .couldNotPlay: "Could not play the file"
        }
    }
}
