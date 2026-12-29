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
#Preview("Connect a drive?") { PlayerPreview(state: .driveAway) }
#Preview("Connect a drive? With the queue") { PlayerPreview(state: .driveAway, queue: .automatic) }
#Preview("Panel, no file") { PlayerPreview(state: .noFile, showsOnlyPanel: true) }
#Preview("Panel, playing") { PlayerPreview(state: .playing, showsOnlyPanel: true) }
#Preview("Panel, paused") { PlayerPreview(state: .paused, showsOnlyPanel: true) }
#Preview("Panel, could not play") { PlayerPreview(state: .couldNotPlay, showsOnlyPanel: true) }
#Preview("Panel, buffering") { PlayerPreview(state: .buffering, showsOnlyPanel: true) }
#Preview("Panel, too long to fit") { PlayerPreview(state: .playing, showsOnlyPanel: true, panelWidth: 480, firstTrack: "01 Symphony.flac") }
#Preview("Bigger text") { PlayerPreview(state: .playing).environment(\.textSize, TextSize(rawValue: 150)!) }
#Preview("Biggest text") { PlayerPreview(state: .playing).environment(\.textSize, TextSize(rawValue: 200)!) }
#Preview("Queue, with tracks queued") { PlayerPreview(state: .playing, queue: .queued) }
#Preview("Queue, nothing queued") { PlayerPreview(state: .playing, queue: .automatic) }
#Preview("Queue, a missing track") { PlayerPreview(state: .missing, queue: .queued) }
#Preview("Queue, a marked track follows") { PlayerPreview(state: .playing, queue: .marked) }
#Preview("Queue, cleared") { PlayerPreview(state: .playing, queue: .cleared) }
#Preview("Queue, empty library") { PlayerPreview(state: .noFile, queue: .automatic) }
#Preview("Queue, bigger text") {
    PlayerPreview(state: .playing, queue: .queued).environment(\.textSize, TextSize(rawValue: 150)!)
}
#Preview("Queue panel, with tracks queued") { PlayerPreview(state: .playing, queue: .queued, showsOnlyQueue: true) }
#Preview("Queue panel, nothing queued") { PlayerPreview(state: .playing, queue: .automatic, showsOnlyQueue: true) }
#Preview("Queue panel, a marked track follows") {
    PlayerPreview(state: .playing, queue: .marked, showsOnlyQueue: true)
}
#Preview("Queue panel, cleared") { PlayerPreview(state: .playing, queue: .cleared, showsOnlyQueue: true) }
#Preview("Queue panel, last track") { PlayerPreview(state: .playing, queue: .ended, showsOnlyQueue: true) }
#Preview("Queue panel, empty library") { PlayerPreview(state: .noFile, queue: .automatic, showsOnlyQueue: true) }
#Preview("Queue panel, biggest text") {
    PlayerPreview(state: .playing, queue: .queued, showsOnlyQueue: true)
        .environment(\.textSize, TextSize(rawValue: 200)!)
}

/// The player's window, or only its panel, brought to a state in the way that the app gets there.
struct PlayerPreview: View {
    nonisolated enum State {
        case noFile, playing, paused, couldNotOpen, couldNotPlay, missing, buffering
        /// A track was chosen whose drive is on a network and is not connected, so
        /// the alert asks whether to connect it.
        case driveAway
    }

    /// What the queue has in it.
    nonisolated enum Queue {
        /// It is not shown.
        case hidden
        /// Only the tracks that follow in the library.
        case automatic
        /// Tracks that were queued by hand, too.
        case queued
        /// Only the tracks that follow in the library, one of which has something
        /// wrong with it. It keeps its place, with its mark, until it comes up.
        case marked
        /// The last track of the library is playing, and none are queued.
        case ended
        /// The queue was cleared, so nothing follows the track that is playing.
        case cleared
    }

    private let state: State
    private let queue: Queue
    private let showsOnlyQueue: Bool
    private let showsOnlyPanel: Bool
    private let panelWidth: CGFloat
    private let firstTrack: String
    @SwiftUI.State private var list: PlaybackList
    @SwiftUI.State private var columns = TableColumnCustomization<Library.Track>()

    init(
        state: State, queue: Queue = .hidden, showsOnlyQueue: Bool = false, showsOnlyPanel: Bool = false,
        panelWidth: CGFloat = 1000, firstTrack: String = "03 The Nutcracker - Trepak.mp3"
    ) {
        self.state = state
        self.queue = queue
        self.showsOnlyQueue = showsOnlyQueue
        self.showsOnlyPanel = showsOnlyPanel
        self.panelWidth = panelWidth
        self.firstTrack = firstTrack
        let gone = state == .missing ? missingFile : queue == .marked ? markedFile : nil
        _list = SwiftUI.State(
            initialValue: PlaybackList(
                player: Player(engine: PreviewEngine(state: state, gone: gone)),
                library: Library(
                    file: nil, disk: PreviewDisk(missing: gone), readTags: { previewTags[$0.lastPathComponent] ?? Tags() })))
    }

    var body: some View {
        Group {
            if showsOnlyPanel {
                PlaybackPanel(list: list).frame(width: panelWidth)
            } else if showsOnlyQueue {
                QueuePanel(list: list).frame(width: 280, height: 420)
            } else {
                ContentView(
                    list: list, showsQueue: queue != .hidden, open: {}, nowPlayingRequests: 0, columns: $columns)
            }
        }
            .task {
                guard state != .noFile else { return }
                await list.add([
                    MusicSource(file: URL(filePath: "/Music/\(firstTrack)")),
                    MusicSource(file: URL(filePath: "/Music/02 Salvation is Created.mp3")),
                    MusicSource(file: URL(filePath: "/Music/05 Sea Songs.mp3")),
                ] + (queue == .hidden ? [] : moreTracks.map { MusicSource(file: URL(filePath: "/Music/\($0)")) })
                    + (state == .driveAway ? [MusicSource(file: URL(filePath: awayDrive + awayFile))] : []))
                if state == .paused { await list.togglePlayPause() }
                if state == .driveAway, let away = list.tracks.first(where: { $0.name == awayFile }) {
                    // This waits for the alert's answer.
                    await list.play(away.id)
                }
                if queue == .queued {
                    // The first is the one that is missing, in that preview. In the
                    // others, it is the one that is playing.
                    let names = (state == .missing ? [missingFile] : []) + ["08 Take Five.mp3", "05 Sea Songs.mp3"]
                    for name in names + ["08 Take Five.mp3"] {
                        await list.addToQueue(Set(list.tracks.filter { $0.name == name }.map(\.id)))
                    }
                }
                // Choosing the last track would leave the queue as it was.
                if queue == .ended { while list.canGoToNext { await list.goToNext() } }
                if queue == .cleared { list.clearQueue() }
                if queue == .marked, let marked = list.tracks.first(where: { $0.name == markedFile }),
                    let first = list.tracks.first(where: { $0.name == firstTrack })
                {
                    // Trying it is what marks it. Then the first track plays again,
                    // so that the marked one follows.
                    await list.play(marked.id)
                    list.dismissProblem()
                    await list.play(first.id)
                }
            }
    }
}

private nonisolated let missingFile = "02 Salvation is Created.mp3"
/// A drive on a network that is not connected, and a track on it.
private nonisolated let awayDrive = "/Volumes/Plex/"
private nonisolated let awayFile = "11 Bone And Flash.flac"
/// The track that is marked, in the previews of one that follows in the queue.
private nonisolated let markedFile = "09 So What.mp3"

/// So that there is something to follow in the queue.
private nonisolated let moreTracks = [
    "06 Lincolnshire Posy.flac", "07 The Planets - Jupiter.m4a", "08 Take Five.mp3", "09 So What.mp3",
    "10 Appalachian Spring.flac",
]

private nonisolated let previewTags = [
    "03 The Nutcracker - Trepak.mp3": Tags(
        title: "Trepak", artist: "Philadelphia Orchestra", album: "The Nutcracker", albumArtist: "Eugene Ormandy",
        composer: "Pyotr Ilyich Tchaikovsky", genre: "Classical", year: 1963, trackNumber: 3, duration: 68, format: "MP3"),
    "01 Symphony.flac": Tags(
        title: "Symphony No. 5 in D minor, Op. 47: IV. Allegro non troppo (Recorded in Concert)",
        artist: "The Philadelphia Orchestra and Eugene Ormandy", album: "The Complete Recordings, Volume 12",
        composer: "Dmitri Dmitriyevich Shostakovich", genre: "Classical", trackNumber: 1, duration: 83, format: "FLAC"),
    "06 Lincolnshire Posy.flac": Tags(
        title: "Lincolnshire Posy: VI. The Lost Lady Found", artist: "Eastman Wind Ensemble",
        album: "British Band Classics", composer: "Percy Grainger", genre: "Classical", trackNumber: 6,
        duration: 142, format: "FLAC"),
    "07 The Planets - Jupiter.m4a": Tags(
        title: "Jupiter, the Bringer of Jollity", artist: "London Symphony Orchestra", album: "The Planets",
        composer: "Gustav Holst", genre: "Classical", trackNumber: 7, duration: 471, format: "AAC"),
    "08 Take Five.mp3": Tags(
        title: "Take Five", artist: "The Dave Brubeck Quartet", album: "Time Out", composer: "Paul Desmond",
        genre: "Jazz", year: 1959, trackNumber: 8, duration: 324, format: "MP3"),
    "09 So What.mp3": Tags(
        title: "So What", artist: "Miles Davis", album: "Kind of Blue", genre: "Jazz", year: 1959, trackNumber: 9,
        duration: 562, format: "MP3"),
    "02 Salvation is Created.mp3": Tags(
        title: "Salvation Is Created", artist: "Wind Ensemble", genre: "Classical", trackNumber: 2, duration: 312,
        format: "Apple Lossless"),
]

/// Has every file but the missing one and those on the drive that is not
/// connected, and none of them is real.
private nonisolated struct PreviewDisk: Disk {
    let missing: String?

    private func isAway(_ url: URL) -> Bool { url.path(percentEncoded: false).hasPrefix(awayDrive) }

    func canRead(_ url: URL) async -> Bool { url.lastPathComponent != missing && !isAway(url) }
    func contents(of folder: URL, includingSubfolders: Bool) async -> FolderContents? { nil }
    func stamp(of url: URL) async -> FileStamp? { await canRead(url) ? FileStamp(size: 1, modified: 0) : nil }
    func isConnected(_ url: URL) async -> Bool { !isAway(url) }
    func isLocal(_ url: URL) async -> Bool { !isAway(url) }
    func hasNetwork() async -> Bool { true }
    func isDownloaded(_ url: URL) async -> Bool { true }
    func download(_ url: URL) async throws -> URL { url }
    func bookmark(for url: URL) async throws -> Data { Data() }
    func resolve(_ bookmark: Data, mounting: Bool) async throws -> (url: URL, isStale: Bool) { throw CancellationError() }
}

/// Makes no sound, and needs no file. It stays 31 seconds into a file that is
/// 83 seconds long.
private nonisolated struct PreviewEngine: PlaybackEngine {
    struct CannotOpen: LocalizedError {
        var errorDescription: String? { "There is nothing in it that this app can play." }
    }

    let state: PlayerPreview.State
    /// The name of the file that is not there, if any.
    let gone: String?

    func open(_ url: URL) async throws -> PlayableFile {
        guard state != .couldNotOpen, url.lastPathComponent != gone else { throw CannotOpen() }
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
