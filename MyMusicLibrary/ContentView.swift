//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AppKit
import MusicCore
import SwiftUI

/// The player's window: the playback panel, and under it the library's tracks,
/// with the play queue at their right.
struct ContentView: View {
    let list: PlaybackList
    let showsQueue: Bool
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
    @Environment(\.textSize) private var textSize
    @State private var scroller = ListScroller()
    /// The last track that played. It stays when that is over.
    @State private var lastPlayed: Library.Track.ID?
    /// How wide the queue is, in points.
    @AppStorage("queueWidth") private var queueWidth = 280.0
    /// How wide it was when the user began to drag its edge.
    @State private var widthBeforeDrag: Double?

    var body: some View {
        VStack(spacing: 0) {
            PlaybackPanel(list: list)
            HStack(spacing: 0) {
                tracks
                    .background { ListFinder(scroller: scroller) }
                    .focused($isListFocused)
                    .onChange(of: nowPlayingRequests) { showNowPlaying() }
                    .onChange(of: list.currentID) { followTrack() }
                    // With nothing playing, Play plays these.
                    .onChange(of: selection, initial: true) { list.selection = selection }
                    .onChange(of: textSize) { scroller.fitHeadings(to: textSize) }
                    // There is a new table each time.
                    .task(id: list.arrangement) { scroller.fitHeadings(to: textSize) }
                    .frame(minWidth: 480)
                if showsQueue {
                    queueEdge
                    QueuePanel(list: list).frame(width: queueWidth)
                }
            }
        }
        .frame(minHeight: 320)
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
        .background { ConnectDriveAlert(list: list) }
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

    /// The line between the library and the queue. Dragging it makes the queue wider
    /// or narrower.
    private var queueEdge: some View {
        Divider()
            .overlay {
                Color.clear
                    .frame(width: 9)
                    .contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(
                        DragGesture(coordinateSpace: .global)
                            .onChanged { drag in
                                let before = widthBeforeDrag ?? queueWidth
                                widthBeforeDrag = before
                                queueWidth = min(max(200, before - drag.translation.width), 600)
                            }
                            .onEnded { _ in widthBeforeDrag = nil }
                    )
            }
            // Over the lists on either side of it.
            .zIndex(1)
    }

    private var tracks: some View {
        Table(
            of: Library.Track.self, selection: $selection,
            sortOrder: Binding { list.sorting.map { [$0] } ?? [] } set: { list.sorting = $0.first },
            columnCustomization: $columns
        ) {
            // In words, so that nothing depends on a color or an icon alone.
            TableColumn("Status") { track in
                Text(track.id == list.currentID ? list.player.statusWords : track.problem?.words ?? "")
            }
            .width(textSize.points(75))
            .customizationID("status")
            .disabledCustomizationBehavior(.visibility)
            TableColumn("Title", sortUsing: TrackComparator(.title)) { track in
                TagText(list: list, track: track) { $0?.title ?? track.name }
            }
                .width(min: minWidth(80, ideal: 200), ideal: textSize.points(200))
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
        } rows: {
            // Dragged to the queue, a track plays next.
            ForEach(list.tracks) { track in
                TableRow(track).draggable(TrackDrag(id: track.id))
            }
        }
        .font(.scaled(.body, textSize))
        .id(list.arrangement)
        .contextMenu(forSelectionType: Library.Track.ID.self) { ids in
            if !ids.isEmpty {
                Button("Play Now") { Task { await list.playNow(ids) } }
                Button("Play Next") { Task { await list.playNext(ids) } }
                Button("Add to Queue") { Task { await list.addToQueue(ids) } }
                // For tracks that are marked, since their drive may only need connecting.
                if list.canReconnect(ids) {
                    Button("Reconnect") { Task { await list.reconnect(ids) } }
                }
                Divider()
                Button("Remove from Library…") { removing = ids }
            }
        } primaryAction: { ids in
            // A double-click, or Return, which is the same as Play Now.
            Task { await list.playNow(ids) }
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

    /// How narrow a column can be. SwiftUI makes columns as narrow as this to fit
    /// them all in the window, so when the text is bigger, it has to leave room for
    /// it. The list then scrolls sideways.
    private func minWidth(_ usual: CGFloat, ideal: CGFloat, share: CGFloat = 0.6) -> CGFloat {
        textSize.rawValue > TextSize.actual.rawValue ? max(usual, textSize.points(ideal * share)) : usual
    }

    private func column(
        _ column: TrackColumn, ideal: CGFloat, alignment: TableColumnAlignment = .automatic,
        text: @escaping (Tags) -> String?
    ) -> some TableColumnContent<Library.Track, TrackComparator> {
        TableColumn(column.name, sortUsing: TrackComparator(column)) { (track: Library.Track) in
            TagText(list: list, track: track) { $0.flatMap(text) ?? "" }
                .monospacedDigit()
        }
        // A number that is cut off is no use.
        .width(
            min: minWidth(30, ideal: ideal, share: alignment == .trailing ? 1 : 0.6), ideal: textSize.points(ideal))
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

    func fitHeadings(to size: TextSize) {
        if let table { TableHeadings.fit(table, to: size) }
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

/// Asks whether to have the system connect a drive on a network, so that a track
/// on it can be played. The list takes the alert away if there is no answer for a
/// while. It is a view of its own because one view shows one alert at a time.
private struct ConnectDriveAlert: View {
    let list: PlaybackList

    var body: some View {
        // If something has gone wrong, this waits for that alert.
        let alert = list.problem == nil ? list.mountAlert : nil
        // Only its buttons answer it. Being closed says nothing, since the button
        // that closed it says what the answer is.
        Color.clear.alert(alert?.title ?? "", isPresented: Binding { alert != nil } set: { _ in }, presenting: alert) { alert in
            Button("Connect") { list.answerMountAlert(connect: true) }.keyboardShortcut(.defaultAction)
            // It counts down. A system alert shows a button's words as they change,
            // and not those of its message.
            Button(alert.skipWords, role: .cancel) { list.answerMountAlert(connect: false) }
        } message: { alert in
            Text(alert.message)
        }
    }
}

/// Asks at launch whether to remove the tracks that are missing or unplayable. It
/// is a view of its own because one view shows one alert at a time.
private struct LaunchQuestion: View {
    let list: PlaybackList

    var body: some View {
        // If there is another alert, this waits for it.
        let tracks = list.problem == nil && list.mountAlert == nil ? list.launchQuestion : nil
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
