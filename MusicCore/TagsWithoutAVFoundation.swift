//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// The tags that AVFoundation does not give: the comments in a FLAC file, and
/// the `INFO` list in a WAV file.
extension Tags {
    mutating func addFLACComments(from url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard try file.read(upToCount: 4) == Data("fLaC".utf8) else { return }
        while let header = try file.read(upToCount: 4), header.count == 4 {
            // Whether it is the last block, its type, and its length.
            let length = header.dropFirst().reduce(0) { $0 << 8 | Int($1) }
            if header[0] & 0x7F == 4 {
                addComments(try file.read(upToCount: length) ?? Data())
                return
            }
            guard header[0] & 0x80 == 0 else { return }
            try file.seek(toOffset: file.offset() + UInt64(length))
        }
    }

    /// Each is a name and a value, as in `ARTIST=Somebody`.
    private mutating func addComments(_ data: Data) {
        var data = data
        // The name of the program that wrote it.
        guard data.takeBlock() != nil, let count = data.takeLength() else { return }
        for _ in 0..<count {
            guard let comment = data.takeBlock() else { return }
            let parts = String(decoding: comment, as: UTF8.self).split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let field = Self.comments[parts[0].uppercased()] else { continue }
            set(field, to: String(parts[1]))
        }
    }

    mutating func addWAVInfo(from url: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let header = try file.read(upToCount: 12), header.count == 12,
              header.prefix(4) == Data("RIFF".utf8) else { return }
        while var chunk = try file.read(upToCount: 8), chunk.count == 8 {
            let name = chunk.take(4)
            guard let length = chunk.takeLength() else { return }
            let next = try file.offset() + UInt64(length + length % 2)
            if name == Data("LIST".utf8), var list = try file.read(upToCount: length), list.take(4) == Data("INFO".utf8) {
                addInfo(list)
                return
            }
            try file.seek(toOffset: next)
        }
    }

    private mutating func addInfo(_ list: Data) {
        var list = list
        while let name = list.take(4), let text = list.takeBlock() {
            if text.count % 2 == 1 { _ = list.take(1) }
            guard let field = Self.info[String(decoding: name, as: UTF8.self)] else { continue }
            // It does not say which encoding it is in.
            set(field, to: String(data: text, encoding: .utf8) ?? String(data: text, encoding: .windowsCP1252) ?? "")
        }
    }

    private static let comments: [String: Field] = [
        "TITLE": .title, "ARTIST": .artist, "ALBUM": .album,
        "ALBUMARTIST": .albumArtist, "ALBUM ARTIST": .albumArtist,
        "COMPOSER": .composer, "GENRE": .genre, "DATE": .year, "YEAR": .year,
        "TRACKNUMBER": .trackNumber, "DISCNUMBER": .discNumber,
    ]

    private static let info: [String: Field] = [
        "INAM": .title, "IART": .artist, "IPRD": .album, "IGNR": .genre, "ICRD": .year,
        "ITRK": .trackNumber, "IPRT": .trackNumber,
    ]
}

private extension Data {
    /// Takes this many bytes from the front, or none if there are too few.
    mutating func take(_ count: Int) -> Data? {
        guard count <= self.count else { return nil }
        defer { self = Data(dropFirst(count)) }
        return Data(prefix(count))
    }

    /// Takes a number of four bytes, the lowest first.
    mutating func takeLength() -> Int? {
        take(4).map { $0.reversed().reduce(0) { $0 << 8 | Int($1) } }
    }

    /// Takes a length, and then that many bytes.
    mutating func takeBlock() -> Data? { takeLength().flatMap { take($0) } }
}
