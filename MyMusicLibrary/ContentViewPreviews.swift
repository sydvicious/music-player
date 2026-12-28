//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

#if DEBUG
import MusicCore
import SwiftUI

#Preview("No file") { PlayerPreview(state: .noFile) }
#Preview("Playing") { PlayerPreview(state: .playing) }
#Preview("Paused") { PlayerPreview(state: .paused) }
#Preview("Could not open") { PlayerPreview(state: .couldNotOpen) }
#Preview("Could not play") { PlayerPreview(state: .couldNotPlay) }

/// The player's window, brought to a state in the way that the app gets there.
struct PlayerPreview: View {
    nonisolated enum State {
        case noFile, playing, paused, couldNotOpen, couldNotPlay
    }

    private let state: State
    @SwiftUI.State private var list: PlaybackList

    init(state: State) {
        self.state = state
        _list = SwiftUI.State(
            initialValue: PlaybackList(
                player: Player(engine: PreviewEngine(state: state)), library: Library(file: nil)))
    }

    var body: some View {
        ContentView(list: list) {}
            .task {
                guard state != .noFile else { return }
                await list.add([
                    MusicSource(file: URL(filePath: "/Music/03 The Nutcracker - Trepak.mp3")),
                    MusicSource(file: URL(filePath: "/Music/02 Salvation is Created.mp3")),
                    MusicSource(file: URL(filePath: "/Music/05 Sea Songs.mp3")),
                ])
                if state == .paused { await list.togglePlayPause() }
            }
    }
}

/// Makes no sound, and needs no file. It stays 31 seconds into a file that is
/// 83 seconds long.
private nonisolated struct PreviewEngine: PlaybackEngine {
    struct CannotOpen: LocalizedError {
        var errorDescription: String? { "There is nothing in it that this app can play." }
    }

    let state: PlayerPreview.State

    func open(_ url: URL) async throws -> PlayableFile {
        guard state != .couldNotOpen else { throw CannotOpen() }
        let (events, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
        if state == .couldNotPlay {
            continuation.yield(.failed(reason: "The disk that it is on was disconnected."))
        }
        return PlayableFile(duration: 83, events: events)
    }

    func prepare(_ url: URL?) async {}
    func play() async {}
    func pause() async {}
    func close() async {}
    func position() async -> TimeInterval { 31 }
    func seek(to position: TimeInterval) async {}
}
#endif
