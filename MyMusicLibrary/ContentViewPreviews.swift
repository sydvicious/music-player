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
#Preview("Missing track") { PlayerPreview(state: .missing) }
#Preview("Panel, no file") { PlayerPreview(state: .noFile, showsOnlyPanel: true) }
#Preview("Panel, playing") { PlayerPreview(state: .playing, showsOnlyPanel: true) }
#Preview("Panel, paused") { PlayerPreview(state: .paused, showsOnlyPanel: true) }
#Preview("Panel, could not play") { PlayerPreview(state: .couldNotPlay, showsOnlyPanel: true) }
#Preview("Panel, buffering") { PlayerPreview(state: .buffering, showsOnlyPanel: true) }
#Preview("Panel, too long to fit") { PlayerPreview(state: .playing, showsOnlyPanel: true, panelWidth: 480, firstTrack: "01 Symphony.flac") }
#Preview("Bigger text") { PlayerPreview(state: .playing).environment(\.textSize, TextSize(rawValue: 150)!) }
#Preview("Biggest text") { PlayerPreview(state: .playing).environment(\.textSize, TextSize(rawValue: 200)!) }

/// The player's window, or only its panel, brought to a state in the way that the app gets there.
struct PlayerPreview: View {
    nonisolated enum State {
        case noFile, playing, paused, couldNotOpen, couldNotPlay, missing, buffering
    }

    private let state: State
    private let showsOnlyPanel: Bool
    private let panelWidth: CGFloat
    private let firstTrack: String
    @SwiftUI.State private var list: PlaybackList
    @SwiftUI.State private var columns = TableColumnCustomization<Library.Track>()

    init(
        state: State, showsOnlyPanel: Bool = false, panelWidth: CGFloat = 1000,
        firstTrack: String = "03 The Nutcracker - Trepak.mp3"
    ) {
        self.state = state
        self.showsOnlyPanel = showsOnlyPanel
        self.panelWidth = panelWidth
        self.firstTrack = firstTrack
        _list = SwiftUI.State(
            initialValue: PlaybackList(
                player: Player(engine: PreviewEngine(state: state)),
                library: Library(file: nil, disk: PreviewDisk(missing: state == .missing ? missingFile : nil), readTags: { previewTags[$0.lastPathComponent] ?? Tags() })))
    }

    var body: some View {
        Group {
            if showsOnlyPanel {
                PlaybackPanel(list: list).frame(width: panelWidth)
            } else {
                ContentView(list: list, open: {}, nowPlayingRequests: 0, columns: $columns)
            }
        }
            .task {
                guard state != .noFile else { return }
                await list.add([
                    MusicSource(file: URL(filePath: "/Music/\(firstTrack)")),
                    MusicSource(file: URL(filePath: "/Music/02 Salvation is Created.mp3")),
                    MusicSource(file: URL(filePath: "/Music/05 Sea Songs.mp3")),
                ])
                if state == .paused { await list.togglePlayPause() }
            }
    }
}

private nonisolated let missingFile = "02 Salvation is Created.mp3"

private nonisolated let previewTags = [
    "03 The Nutcracker - Trepak.mp3": Tags(
        title: "Trepak", artist: "Philadelphia Orchestra", album: "The Nutcracker", albumArtist: "Eugene Ormandy",
        composer: "Pyotr Ilyich Tchaikovsky", genre: "Classical", year: 1963, trackNumber: 3, duration: 68, format: "MP3"),
    "01 Symphony.flac": Tags(
        title: "Symphony No. 5 in D minor, Op. 47: IV. Allegro non troppo (Recorded in Concert)",
        artist: "The Philadelphia Orchestra and Eugene Ormandy", album: "The Complete Recordings, Volume 12",
        composer: "Dmitri Dmitriyevich Shostakovich", genre: "Classical", trackNumber: 1, duration: 83, format: "FLAC"),
    "02 Salvation is Created.mp3": Tags(
        title: "Salvation Is Created", artist: "Wind Ensemble", genre: "Classical", trackNumber: 2, duration: 312,
        format: "Apple Lossless"),
]

/// Has every file but the missing one, and none of them is real.
private nonisolated struct PreviewDisk: Disk {
    let missing: String?

    func canRead(_ url: URL) async -> Bool { url.lastPathComponent != missing }
    func contents(of folder: URL, includingSubfolders: Bool) async -> FolderContents? { nil }
    func stamp(of url: URL) async -> FileStamp? { await canRead(url) ? FileStamp(size: 1, modified: 0) : nil }
    func isConnected(_ url: URL) async -> Bool { true }
    func isLocal(_ url: URL) async -> Bool { true }
    func isDownloaded(_ url: URL) async -> Bool { true }
    func download(_ url: URL) async throws -> URL { url }
    func bookmark(for url: URL) async throws -> Data { Data() }
    func resolve(_ bookmark: Data) async throws -> (url: URL, isStale: Bool) { throw CancellationError() }
}

/// Makes no sound, and needs no file. It stays 31 seconds into a file that is
/// 83 seconds long.
private nonisolated struct PreviewEngine: PlaybackEngine {
    struct CannotOpen: LocalizedError {
        var errorDescription: String? { "There is nothing in it that this app can play." }
    }

    let state: PlayerPreview.State

    func open(_ url: URL) async throws -> PlayableFile {
        guard state != .couldNotOpen, state != .missing || url.lastPathComponent != missingFile else {
            throw CannotOpen()
        }
        let (events, continuation) = AsyncStream.makeStream(of: PlaybackEvent.self)
        if state == .couldNotPlay {
            continuation.yield(.failed(reason: "The disk that it is on was disconnected."))
        }
        if state == .buffering { continuation.yield(.buffering(true)) }
        return PlayableFile(duration: 83, events: events)
    }

    func prepare(_ url: URL?) async {}
    func play() async {}
    func pause() async {}
    func setVolume(_ volume: Double) async {}
    func close() async {}
    func position() async -> TimeInterval { 31 }
    func seek(to position: TimeInterval) async {}
}
#endif
