//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AppKit
import MusicCore
import SwiftUI

/// The player's window: the controls, and under them the library's tracks.
struct ContentView: View {
    let list: PlaybackList
    /// Asks for files and folders to add to the library.
    let open: () -> Void
    /// Goes up each time the user asks to see the track that is playing.
    let nowPlayingRequests: Int
    /// Which columns are shown, and how wide they are and in what order.
    @Binding var columns: TableColumnCustomization<Library.Track>
    @State private var selection: Set<Library.Track.ID> = []
    /// The tracks to remove, if the user says so.
    @State private var removing: Set<Library.Track.ID> = []
    @FocusState private var isListFocused: Bool
    @State private var scroller = ListScroller()
    /// The last track that played. It stays when that is over.
    @State private var lastPlayed: Library.Track.ID?

    var body: some View {
        VStack(spacing: 0) {
            PlayerControls(list: list)
                .padding()
            tracks
                .background { ListFinder(scroller: scroller) }
                .focused($isListFocused)
                .onChange(of: nowPlayingRequests) { showNowPlaying() }
                .onChange(of: list.currentID) { followTrack() }
        }
        .frame(minWidth: 360, minHeight: 320)
        .task {
            await list.load()
            openIfEmpty()
            await list.keepUpToDate()
        }
        .dropDestination(for: URL.self) { urls, _ in
            // A link dragged from a web page is a URL too.
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty else { return false }
            Task { await list.add(files, includingSubfolders: true) }
            return true
        }
        .alert(
            list.problem?.title ?? "",
            isPresented: Binding { list.problem != nil } set: { isPresented in
                guard !isPresented else { return }
                list.dismissProblem()
                openIfEmpty()
            }
        ) {
            Button("OK") {}
        } message: {
            if let reason = list.problem?.reason, !reason.isEmpty { Text(reason) }
        }
        .background { LaunchQuestion(list: list) }
    }

    /// Not if the library could not be read, since it may not be empty.
    private func openIfEmpty() {
        if list.isLoaded, list.tracks.isEmpty { open() }
    }

    /// Selects the track that is playing or paused, and scrolls to it if it is not in
    /// sight.
    private func showNowPlaying() {
        guard let id = list.currentID else { return }
        selection = [id]
        isListFocused = true
        scrollToCurrent()
    }

    /// Does the same for a track that has just started, unless the user is busy
    /// elsewhere in the list.
    private func followTrack() {
        guard let id = list.currentID else { return }
        defer { lastPlayed = id }
        guard PlaybackList.follows(from: lastPlayed, to: id, selection: selection) else { return }
        selection = [id]
        if !scroller.isUserScrolling { scrollToCurrent() }
    }

    private func scrollToCurrent() {
        // Once the table has caught up with whatever led to this.
        Task {
            guard let row = list.tracks.firstIndex(where: { $0.id == list.currentID }) else { return }
            scroller.show(row: row)
        }
    }

    private var tracks: some View {
        Table(
            list.tracks, selection: $selection,
            sortOrder: Binding { list.sorting.map { [$0] } ?? [] } set: { list.sorting = $0.first },
            columnCustomization: $columns
        ) {
            // In words, so that nothing depends on a color or an icon alone.
            TableColumn("Status") { track in
                Text(track.id == list.currentID ? list.player.statusWords : track.problem?.words ?? "")
            }
            .width(75)
            .customizationID("status")
            .disabledCustomizationBehavior(.visibility)
            TableColumn("Title", sortUsing: TrackComparator(.title)) { track in
                TagText(list: list, track: track) { $0?.title ?? track.name }
            }
                .width(min: 80, ideal: 200)
                .customizationID(TrackColumn.title.rawValue)
                .disabledCustomizationBehavior(.visibility)
            column(.artist, ideal: 140) { $0.artist }
            column(.album, ideal: 160) { $0.album }
            column(.trackNumber, ideal: 40, alignment: .trailing) { $0.trackNumber.map(String.init) }
            column(.time, ideal: 50, alignment: .trailing) { $0.duration.map(clockTime) }
            column(.albumArtist, ideal: 140) { $0.albumArtist }
            column(.year, ideal: 45, alignment: .trailing) { $0.year.map(String.init) }
            column(.genre, ideal: 100) { $0.genre }
            column(.format, ideal: 90) { $0.format }
        }
        .id(list.arrangement)
        .contextMenu(forSelectionType: Library.Track.ID.self) { ids in
            if ids.count == 1, let id = ids.first {
                Button("Play") { Task { await list.play(id) } }
            }
            if !ids.isEmpty {
                Button("Remove from Library…") { removing = ids }
            }
        } primaryAction: { ids in
            // A double-click, or Return.
            guard let id = list.tracks.first(where: { ids.contains($0.id) })?.id else { return }
            Task { await list.play(id) }
        }
        .onDeleteCommand { removing = selection }
        .alert(
            removing.count == 1
                ? "Remove “\(title(of: removing.first))” from the library?"
                : "Remove \(removing.count) tracks from the library?",
            isPresented: Binding { !removing.isEmpty } set: { if !$0 { removing = [] } }
        ) {
            Button("Remove", role: .destructive) { [removing] in
                Task { await list.remove(removing) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removing.count == 1 ? "Its file stays where it is." : "Their files stay where they are.")
        }
    }

    private func title(of id: Library.Track.ID?) -> String {
        guard let track = list.tracks.first(where: { $0.id == id }) else { return "" }
        return list.tags(of: track)?.title ?? track.name
    }

    private func column(
        _ column: TrackColumn, ideal: CGFloat, alignment: TableColumnAlignment = .automatic,
        text: @escaping (Tags) -> String?
    ) -> some TableColumnContent<Library.Track, TrackComparator> {
        TableColumn(column.name, sortUsing: TrackComparator(column)) { (track: Library.Track) in
            TagText(list: list, track: track) { $0.flatMap(text) ?? "" }
                .monospacedDigit()
        }
        .width(min: 30, ideal: ideal)
        .alignment(alignment)
        .customizationID(column.rawValue)
    }
}

/// Scrolls the list of tracks, and knows when the user is doing so.
///
/// `ScrollViewReader` does nothing for a row that the table has not shown yet, so
/// this goes to the AppKit table that SwiftUI's is made of.
private final class ListScroller {
    /// A view in the same window as the table.
    weak var neighbor: NSView?
    private var lastScroll: ContinuousClock.Instant?

    /// True for a moment after the scrolling stops, too, since the user may be about
    /// to go on, and is looking at what they scrolled to.
    var isUserScrolling: Bool { lastScroll.map { ContinuousClock.now - $0 < .seconds(2) } ?? false }

    /// Scrolls a row to the middle, unless all of it is in sight.
    func show(row: Int) {
        guard let table, row < table.numberOfRows, let clip = table.enclosingScrollView?.contentView else { return }
        // The headings cover the top of the table.
        var area = clip.bounds
        area.origin.y += clip.contentInsets.top
        area.size.height -= clip.contentInsets.top + clip.contentInsets.bottom
        area = table.convert(area, from: clip)
        let place = table.rect(ofRow: row)
        guard place.minY < area.minY || place.maxY > area.maxY else { return }
        // This goes as far as it can for a row near either end.
        table.scrollRowToVisible(row)
        var middle = table.visibleRect
        middle.origin.y = place.midY - middle.height / 2
        table.scrollToVisible(middle)
    }

    func noteScroll(_ notification: Notification) {
        guard let scrollView = notification.object as? NSScrollView, scrollView === table?.enclosingScrollView
        else { return }
        lastScroll = .now
    }

    /// Looked for each time, since sorting makes a new one.
    private var table: NSTableView? { neighbor?.window?.contentView.flatMap(Self.table(in:)) }

    private static func table(in view: NSView) -> NSTableView? {
        (view as? NSTableView) ?? view.subviews.lazy.compactMap { table(in: $0) }.first
    }
}

/// Tells a `ListScroller` where its table is, and when the user scrolls.
private struct ListFinder: View {
    let scroller: ListScroller

    var body: some View {
        Neighbor(scroller: scroller)
            // This comes again and again while the user scrolls, and not when the app does.
            .onReceive(
                NotificationCenter.default.publisher(for: NSScrollView.didLiveScrollNotification),
                perform: scroller.noteScroll
            )
    }

    private struct Neighbor: NSViewRepresentable {
        let scroller: ListScroller

        func makeNSView(context: Context) -> NSView {
            let view = NSView()
            scroller.neighbor = view
            return view
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }
}

/// Asks at launch whether to remove the tracks that are missing or unplayable. It
/// is a view of its own because one view shows one alert at a time.
private struct LaunchQuestion: View {
    let list: PlaybackList

    var body: some View {
        // If there is another alert, this waits for it.
        let tracks = list.problem == nil ? list.launchQuestion : nil
        Color.clear.alert(
            tracks?.words ?? "",
            isPresented: Binding { tracks != nil } set: { isPresented in
                if !isPresented, list.problem == nil { list.dismissLaunchQuestion() }
            },
            presenting: tracks
        ) { tracks in
            if tracks.missing > 0, tracks.unplayable > 0 {
                Button("Remove Both", role: .destructive) { remove([.missing, .unplayable]) }
                Button("Remove Missing", role: .destructive) { remove([.missing]) }
                Button("Remove Unplayable", role: .destructive) { remove([.unplayable]) }
            } else {
                Button("Remove from Library", role: .destructive) { remove([.missing, .unplayable]) }
            }
            Button("Keep", role: .cancel) {}
        } message: { _ in
            Text("Removing tracks from the library leaves any files where they are.")
        }
    }

    private func remove(_ problems: Set<TrackProblem>) {
        Task { await list.removeTracks(with: problems) }
    }
}

/// Something from a track's tags. It is a view of its own so that when tags have
/// been read, only the rows in sight change, and not the whole table.
private struct TagText: View {
    let list: PlaybackList
    let track: Library.Track
    let text: (Tags?) -> String

    var body: some View { Text(text(list.tags(of: track))) }
}

extension TrackColumn {
    var name: String {
        switch self {
        case .title: "Title"
        case .artist: "Artist"
        case .album: "Album"
        case .trackNumber: "Track"
        case .time: "Time"
        case .albumArtist: "Album Artist"
        case .year: "Year"
        case .genre: "Genre"
        case .format: "Format"
        }
    }
}

/// The file that is open, what it is doing, where it is in the file, and the
/// button that plays and pauses it.
private struct PlayerControls: View {
    let list: PlaybackList
    private var player: Player { list.player }

    var body: some View {
        VStack(spacing: 12) {
            if let fileName = player.fileName {
                Text(fileName)
                    .font(.title2)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
            }
            Text(player.statusWords)
            HStack {
                Text(clockTime(player.position))
                    .accessibilityLabel("Elapsed time")
                    .accessibilityValue(clockTime(player.position))
                Slider(
                    value: Binding { player.position } set: { player.seek(to: $0) },
                    // A slider needs somewhere to go, even with no file.
                    in: 0...max(player.duration, 1)
                ) {
                    Text("Position")
                } onEditingChanged: { isDragging in
                    if isDragging { player.beginDragging() } else { player.endDragging() }
                }
                .labelsHidden()
                .accessibilityValue(clockTime(player.position))
                Text(clockTime(player.duration))
                    .accessibilityLabel("Total time")
                    .accessibilityValue(clockTime(player.duration))
            }
            .monospacedDigit()
            .disabled(!player.canSeek)
            Button {
                Task { await list.togglePlayPause() }
            } label: {
                if player.status == .playing {
                    Label("Pause", systemImage: "pause.fill")
                } else {
                    Label("Play", systemImage: "play.fill")
                }
            }
            .controlSize(.large)
            .disabled(!list.canPlayOrPause)
        }
        .frame(maxWidth: .infinity)
    }
}
