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
    /// Throws if the file cannot be played, and then the file that was open
    /// before stays open, and goes on playing if it was. If another file is
    /// opened before this one is ready, the later one wins, and this throws a
    /// `CancellationError`.
    ///
    func open(_ url: URL) async throws -> PlayableFile

    /// Plays the open file from where it is. Does nothing if it is playing.
    func play() async

    func pause() async

    /// Closes the open file, if there is one.
    func close() async

    /// Where it is in the open file, in seconds from its start.
    func position() async -> TimeInterval

    /// Goes to a place in the open file, in seconds from its start, and returns
    /// once it is there. A file that is playing goes on playing, unless it has
    /// reached its end.
    func seek(to position: TimeInterval) async
}

/// A file that an engine has opened.
public struct PlayableFile: Sendable {
    /// In seconds, or 0 if it is not known.
    public let duration: TimeInterval
    /// What happens to the file from here on. It ends when another file takes
    /// this one's place.
    public let events: AsyncStream<PlaybackEvent>

    public init(duration: TimeInterval, events: AsyncStream<PlaybackEvent>) {
        self.duration = duration
        self.events = events
    }
}

/// Something that happens to a file by itself, rather than because the engine
/// was asked for it.
public enum PlaybackEvent: Equatable, Sendable {
    /// It played to its end.
    case finished
    /// It could not go on playing. The reason is for the user to read.
    case failed(reason: String)
}
