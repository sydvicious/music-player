//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// What went wrong, for an alert to say.
public enum PlaybackProblem: Equatable, Sendable {
    case couldNotOpen(fileName: String, reason: String)
    /// It opened, and then something went wrong.
    case couldNotPlay(fileName: String, reason: String)
    case noMusicFound
    case couldNotUseLibrary(reason: String)
    /// The system was asked to connect a drive, and did not.
    case couldNotConnect(drive: String, reason: String)

    public var title: String {
        switch self {
        case .couldNotOpen(let fileName, _): "“\(fileName)” could not be opened."
        case .couldNotPlay(let fileName, _): "“\(fileName)” could not be played."
        case .noMusicFound: "My Music Library cannot find any valid music files."
        case .couldNotUseLibrary: "The library could not be read or changed."
        case .couldNotConnect(let drive, _): "“\(drive)” could not be connected."
        }
    }

    /// Empty if the title says it all.
    public var reason: String {
        switch self {
        case .couldNotOpen(_, let reason), .couldNotPlay(_, let reason), .couldNotUseLibrary(let reason),
            .couldNotConnect(_, let reason):
            reason
        case .noMusicFound: ""
        }
    }
}

/// The part of an error that says why. Many of the system's errors keep that
/// apart from their description, which may be no more than "Cannot Open".
func reason(for error: (any Error)?) -> String {
    guard let error else { return "The reason is not known." }
    return (error as NSError).localizedFailureReason ?? error.localizedDescription
}
