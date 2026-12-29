//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// What the list shows about each track.
public enum TrackColumn: String, CaseIterable, Sendable {
    case title, artist, album, trackNumber, time, albumArtist, year, genre, format
}

/// Sorts tracks by one column. A track with nothing in that column comes last,
/// whichever way the rest are sorted.
public struct TrackComparator: SortComparator, Sendable {
    public typealias Compared = Library.Track

    public var column: TrackColumn
    public var order: SortOrder

    public init(_ column: TrackColumn, order: SortOrder = .forward) {
        self.column = column
        self.order = order
    }

    public func compare(_ one: Library.Track, _ other: Library.Track) -> ComparisonResult {
        switch column {
        case .title: compare(one.title, other.title)
        case .artist: compare(one.tags?.artist, other.tags?.artist)
        case .album: compare(one.tags?.album, other.tags?.album)
        case .albumArtist: compare(one.tags?.albumArtist, other.tags?.albumArtist)
        case .genre: compare(one.tags?.genre, other.tags?.genre)
        case .format: compare(one.tags?.format, other.tags?.format)
        case .trackNumber: compare(one.tags?.trackNumber.map(Double.init), other.tags?.trackNumber.map(Double.init))
        case .year: compare(one.tags?.year.map(Double.init), other.tags?.year.map(Double.init))
        case .time: compare(one.tags?.duration, other.tags?.duration)
        }
    }

    private func compare(_ one: String?, _ other: String?) -> ComparisonResult {
        compare(one, other) { $0.localizedStandardCompare($1) }
    }

    private func compare(_ one: Double?, _ other: Double?) -> ComparisonResult {
        compare(one, other) { $0 < $1 ? .orderedAscending : $0 > $1 ? .orderedDescending : .orderedSame }
    }

    private func compare<Value>(
        _ one: Value?, _ other: Value?, by compare: (Value, Value) -> ComparisonResult
    ) -> ComparisonResult {
        guard let one else { return other == nil ? .orderedSame : .orderedDescending }
        guard let other else { return .orderedAscending }
        return order == .forward ? compare(one, other) : compare(other, one)
    }
}

/// As text, so that the order can be kept between launches.
extension TrackComparator: RawRepresentable {
    public init?(rawValue: String) {
        let parts = rawValue.split(separator: ",").map(String.init)
        guard parts.count == 2, let column = TrackColumn(rawValue: parts[0]), ["forward", "reverse"].contains(parts[1])
        else { return nil }
        self.init(column, order: parts[1] == "forward" ? .forward : .reverse)
    }

    public var rawValue: String { "\(column.rawValue),\(order == .forward ? "forward" : "reverse")" }
}

extension [Library.Track] {
    /// Sorted by a column. Those that are the same in it stay in this order.
    func sorted(by comparator: TrackComparator) -> [Library.Track] {
        sortedKeepingTies { comparator.compare($0, $1) }
    }

    /// By folder, and in each by disc, then track number, then file name. Folders
    /// are in the order that they were opened, and those opened together are in the
    /// order that Finder has them, with a folder before its subfolders.
    func inFolderOrder() -> [Library.Track] {
        let byFolder = Dictionary(grouping: self, by: \.folder)
        // Comparing names as Finder does is slow, so each name is put in its place
        // once, and after that only the places are compared.
        let names = Set(byFolder.keys.lazy.flatMap { $0.path.split(separator: "/") }.map(String.init)).sorted {
            let order = $0.localizedStandardCompare($1)
            return order == .orderedSame ? $0 < $1 : order == .orderedAscending
        }
        let places = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
        let folders = byFolder
            .map { folder, tracks in
                (folder: folder, parts: folder.path.split(separator: "/").map { places[String($0)]! }, tracks: tracks)
            }
            .sorted { one, other in
                if one.folder.opened != other.folder.opened { return one.folder.opened < other.folder.opened }
                for (part, otherPart) in zip(one.parts, other.parts) where part != otherPart {
                    return part < otherPart
                }
                if one.parts.count != other.parts.count { return one.parts.count < other.parts.count }
                return one.folder.source < other.folder.source
            }
            .map(\.tracks)
        return folders.flatMap { folder in
            folder.sortedKeepingTies { one, other in
                // Most albums have one disc, and many do not say so.
                let discs = (one.tags?.discNumber ?? 1, other.tags?.discNumber ?? 1)
                if discs.0 != discs.1 { return discs.0 < discs.1 ? .orderedAscending : .orderedDescending }
                let numbers = (one.tags?.trackNumber ?? .max, other.tags?.trackNumber ?? .max)
                if numbers.0 != numbers.1 { return numbers.0 < numbers.1 ? .orderedAscending : .orderedDescending }
                return one.name.localizedStandardCompare(other.name)
            }
        }
    }

    private func sortedKeepingTies(
        _ compare: (Library.Track, Library.Track) -> ComparisonResult
    ) -> [Library.Track] {
        enumerated().sorted { one, other in
            switch compare(one.element, other.element) {
            case .orderedAscending: true
            case .orderedDescending: false
            case .orderedSame: one.offset < other.offset
            }
        }.map(\.element)
    }
}
