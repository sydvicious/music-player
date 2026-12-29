//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

/// What plays, and in what order. There are two sections. The first is the tracks
/// that the user queued by hand, which play from the top, and leave as they do.
/// When there are none left, the automatic section goes on down the list that the
/// library shows, from wherever it had got to.
///
/// A track that the user asks for plays in between, and the queue is as it was:
/// it goes on from its top once that track has played. Only when there is nothing
/// left in either section does the automatic one start again, from the track that
/// was asked for.
///
/// It also remembers what has played, so that playback can go back through it.
/// It knows tracks only by their IDs: the list that they are in is given each time.
public struct PlayQueue: Equatable, Sendable {
    /// A place in the queue. A track can be in it several times.
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: Int64
        public let track: Library.Track.ID
    }

    /// Something that could play next.
    enum Step: Equatable, Sendable {
        /// The track that is playing, once more.
        case current(Entry)
        /// From the section that was queued by hand.
        case queued(Entry)
        /// The next from the automatic section.
        case automatic(Library.Track.ID)
        /// A track that the user chose from the list, for the automatic section to
        /// go on from.
        case chosen(Library.Track.ID)
        /// A track that the user chose to play now, in between. The queue is as it
        /// was.
        case interrupting(Library.Track.ID)
        /// One that has played, to go back to.
        case played(Entry)

        var track: Library.Track.ID {
            switch self {
            case .current(let entry), .queued(let entry), .played(let entry): entry.track
            case .automatic(let track), .chosen(let track), .interrupting(let track): track
            }
        }
    }

    /// How many tracks the automatic section shows.
    public static let automaticCount = 20

    /// What has played, oldest first.
    var played: [Entry] = []
    public internal(set) var current: Entry?
    /// Queued by hand, with the next to play first.
    public internal(set) var queued: [Entry] = []
    /// The automatic section goes on from the track after this one in the list, or
    /// from the top of the list if this is nil.
    var after: Library.Track.ID?
    /// Tracks that the automatic section leaves out this time down the list. They
    /// were queued by hand when it started, and would play twice.
    var leftOut: Set<Library.Track.ID> = []
    /// True once the queue has been cleared, until the automatic section starts
    /// again. It has nothing in it meanwhile, and does not fill in by itself.
    var isCleared = false
    /// The last ID that an entry was given.
    var lastEntry: Int64 = 0

    public init() {}

    // MARK: What is next

    /// The tracks of the automatic section that are shown. One that has something
    /// wrong with it is in its place until it comes up, since it may work by then.
    func automatic(in list: [Library.Track.ID]) -> [Library.Track.ID] {
        Array(following(in: list).prefix(Self.automaticCount))
    }

    /// Everything that could play next, in order: what was queued by hand, and then
    /// the rest of the list.
    func upcoming(in list: [Library.Track.ID]) -> [Step] {
        queued.map(Step.queued) + following(in: list).map(Step.automatic)
    }

    /// Whether there is nothing left to play in either section.
    func isEmpty(in list: [Library.Track.ID]) -> Bool {
        queued.isEmpty && following(in: list).isEmpty
    }

    /// The first of them, but for tracks that are known not to be worth trying.
    func next(
        in list: [Library.Track.ID], passingOver isPassedOver: (Library.Track.ID) -> Bool = { _ in false }
    ) -> Step? {
        if let entry = queued.first(where: { !isPassedOver($0.track) }) { return .queued(entry) }
        return following(in: list).first { !isPassedOver($0) }.map(Step.automatic)
    }

    private func following(in list: [Library.Track.ID]) -> LazyFilterSequence<ArraySlice<Library.Track.ID>> {
        let start = isCleared ? list.endIndex : after.flatMap(list.firstIndex).map { $0 + 1 } ?? 0
        // Not a new list each time, which could be a whole library.
        return list[start...].lazy.filter { [leftOut] in leftOut.isEmpty || !leftOut.contains($0) }
    }

    /// Starts the automatic section again with the tracks that follow one in the
    /// list, but for these, which were queued by hand at the same time.
    mutating func startAutomatic(after track: Library.Track.ID, leavingOut tracks: [Library.Track.ID]) {
        after = track
        leftOut = Set(tracks)
        isCleared = false
    }

    /// Empties both sections. What is playing stays, and nothing follows it until
    /// tracks are queued by hand, or the automatic section starts again.
    mutating func clear() {
        queued = []
        leftOut = []
        isCleared = true
    }

    /// Goes past a step that came up and could not be played. A track that was queued
    /// by hand leaves the queue, and the automatic section goes on from one of its
    /// own. Nothing changes for a track that the user chose, or one that had its turn.
    mutating func pass(_ step: Step) {
        switch step {
        case .queued(let entry): queued.removeAll { $0.id == entry.id }
        case .automatic(let track): after = track
        case .current, .chosen, .interrupting, .played: break
        }
    }

    /// Makes a step the track that is playing.
    mutating func take(_ step: Step) {
        switch step {
        case .current:
            break
        case .queued(let entry):
            queued.removeAll { $0.id == entry.id }
            play(entry)
        case .automatic(let track):
            after = track
            play(newEntry(track))
        case .chosen(let track):
            // The automatic section starts again.
            after = track
            leftOut = []
            isCleared = false
            play(newEntry(track))
        case .interrupting(let track):
            play(newEntry(track))
        case .played(let entry):
            guard let index = played.firstIndex(where: { $0.id == entry.id }) else { return }
            // What was playing is next again, so the automatic section keeps its place.
            if let current { queued.insert(current, at: 0) }
            current = entry
            // Any after it were passed over on the way back.
            played.removeSubrange(index...)
        }
    }

    /// The track that was playing has ended, and nothing follows it. Nothing is
    /// playing now, and it is the last of what has played.
    mutating func finish() {
        if let current { played.append(current) }
        current = nil
    }

    private mutating func play(_ entry: Entry) {
        if let current { played.append(current) }
        current = entry
    }

    private mutating func newEntry(_ track: Library.Track.ID) -> Entry {
        lastEntry += 1
        return Entry(id: lastEntry, track: track)
    }

    // MARK: Queuing by hand

    /// Puts tracks at the top of the queued section, in this order.
    mutating func playNext(_ tracks: [Library.Track.ID]) {
        queued.insert(contentsOf: tracks.map { newEntry($0) }, at: 0)
    }

    /// Puts tracks at the bottom of the queued section.
    mutating func addToQueue(_ tracks: [Library.Track.ID]) {
        queued += tracks.map { newEntry($0) }
    }

    /// Moves queued entries to before the one that is at an index now, or to the
    /// bottom if the index is the count. They keep their order.
    mutating func move(_ entries: Set<Entry.ID>, to index: Int) {
        let moving = queued.filter { entries.contains($0.id) }
        let before = queued.prefix(index).filter { !entries.contains($0.id) }
        let after = queued.dropFirst(index).filter { !entries.contains($0.id) }
        queued = before + moving + after
    }

    mutating func remove(_ entries: Set<Entry.ID>) {
        queued.removeAll { entries.contains($0.id) }
    }

    // MARK: Changes to the list

    /// The list is in a new order, so the automatic section goes on from what is
    /// playing, or from the top if that is not in the list.
    mutating func listChangedOrder(to list: [Library.Track.ID]) {
        after = current.flatMap { list.contains($0.track) ? $0.track : nil }
        leftOut = []
    }

    /// Forgets every track but those that are kept. The automatic section goes on
    /// from where it was in the list as it was before.
    mutating func keep(of list: [Library.Track.ID], where isKept: (Library.Track.ID) -> Bool) {
        // Most of the time, nothing has left.
        if played.contains(where: { !isKept($0.track) }) { played.removeAll { !isKept($0.track) } }
        if queued.contains(where: { !isKept($0.track) }) { queued.removeAll { !isKept($0.track) } }
        if let current, !isKept(current.track) { self.current = nil }
        if leftOut.contains(where: { !isKept($0) }) { leftOut = leftOut.filter(isKept) }
        if let after, !isKept(after) {
            let place = list.firstIndex(of: after) ?? 0
            self.after = list[..<place].last(where: isKept)
        }
    }
}
