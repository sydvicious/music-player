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
    func open(_ url: URL) async throws -> PlayableFile

    /// Gets a file ready to follow the open one, in place of any other. When the
    /// open file has played to its end, the engine goes straight on to this one by
    /// itself, and says so with `wentOn`. It does not if it was sent to the end
    /// by `seek`.
    ///
    /// The open file is not disturbed. If the next one cannot be got ready, the
    /// open file finishes as if there were none, and `open` says why. The next
    /// file stays ready when another is opened. `nil` is for no file.
    func prepare(_ url: URL?) async

    /// Plays the open file from where it is. Does nothing if it is playing.
    func play() async

    func pause() async

    /// From 0, which is silent, to 1. It is the same for every file.
    func setVolume(_ volume: Double) async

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
    /// What happens to the file from here on, and to those that the engine goes on
    /// to by itself. It ends when another file is opened in its place.
    public let events: AsyncStream<PlaybackEvent>

    public init(duration: TimeInterval, events: AsyncStream<PlaybackEvent>) {
        self.duration = duration
        self.events = events
    }
}

/// Something that happens to a file by itself, rather than because the engine
/// was asked for it.
public enum PlaybackEvent: Equatable, Sendable {
    /// It played to its end, and the engine stopped there.
    case finished
    /// It played to its end, and the engine is now playing the file that it was
    /// asked to prepare. The duration is as in `PlayableFile`.
    case wentOn(to: URL, duration: TimeInterval)
    /// It has to wait for more of the file, from a slow drive, or need not any more.
    /// It plays on by itself.
    case buffering(Bool)
    /// It could not go on playing. The reason is for the user to read.
    case failed(reason: String)
}
