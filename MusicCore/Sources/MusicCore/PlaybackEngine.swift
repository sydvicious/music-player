//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// What plays the sound. The app is to have two of these, one on `AVPlayer`
/// and one on `AVAudioEngine`, so this says what an engine does and nothing
/// about how.
public protocol PlaybackEngine: Sendable {
    /// Opens a file, ready to play from its start, in place of any other. It
    /// does not start playing.
    ///
    /// Throws if the file cannot be played, and then no file is open. If
    /// another file is opened before this one is ready, the later one wins,
    /// and this throws a `CancellationError`.
    ///
    /// - Returns: What happens to the file from here on. It ends when another
    ///   file takes this one's place.
    func open(_ url: URL) async throws -> AsyncStream<PlaybackEvent>

    /// Plays the open file from where it is, or from its start if it has
    /// played to the end.
    func play() async

    func pause() async
}

/// Something that happens to a file by itself, rather than because the engine
/// was asked for it.
public enum PlaybackEvent: Equatable, Sendable {
    /// It played to its end.
    case finished
    /// It could not go on playing.
    case failed
}
