//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation

/// What a music file says about itself. Anything that it does not say is nil.
public struct Tags: Equatable, Sendable {
    public var title: String?
    public var artist: String?
    public var album: String?
    public var albumArtist: String?
    public var composer: String?
    public var genre: String?
    public var year: Int?
    public var trackNumber: Int?
    public var discNumber: Int?
    /// In seconds.
    public var duration: TimeInterval?
    /// How the sound is stored, such as "MP3" or "Apple Lossless".
    public var format: String?

    public init(
        title: String? = nil, artist: String? = nil, album: String? = nil, albumArtist: String? = nil,
        composer: String? = nil, genre: String? = nil, year: Int? = nil, trackNumber: Int? = nil,
        discNumber: Int? = nil, duration: TimeInterval? = nil, format: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.albumArtist = albumArtist
        self.composer = composer
        self.genre = genre
        self.year = year
        self.trackNumber = trackNumber
        self.discNumber = discNumber
        self.duration = duration
        self.format = format
    }
}

extension Tags {
    /// Reads the tags of a music file, and throws if it is not one.
    @concurrent
    public init(readingFrom url: URL) async throws {
        self.init()
        // As the engine opens it, so that they agree on how long it is.
        let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let (metadata, duration, tracks) = try await asset.load(.metadata, .duration, .tracks)
        if duration.isNumeric { self.duration = duration.seconds }
        if let audio = tracks.first(where: { $0.mediaType == .audio }) {
            format = try await audio.load(.formatDescriptions).first.map { Self.name(of: $0.mediaSubType, in: url) }
        }
        for item in metadata {
            if item.identifier == .iTunesMetadataPredefinedGenre {
                // Its number in two bytes, counting from 1.
                guard let data = try? await item.load(.dataValue), data.count == 2 else { continue }
                set(.genre, to: String((Int(data[data.startIndex]) << 8 | Int(data[data.startIndex + 1])) - 1))
                continue
            }
            guard let field = Self.field(of: item) else { continue }
            if let text = try? await item.load(.stringValue) {
                set(field, to: text)
            } else if let data = try? await item.load(.dataValue), data.count >= 4 {
                // A number, and how many there are of them, each in two bytes.
                let bytes = [UInt8](data)
                set(field, to: String(Int(bytes[2]) << 8 | Int(bytes[3])))
            }
        }
        switch format {
        case "FLAC": try addFLACComments(from: url)
        case "WAV": try addWAVInfo(from: url)
        default: break
        }
    }

    private static func field(of item: AVMetadataItem) -> Field? {
        guard let identifier = item.identifier else { return nil }
        // ID3v2.2 has shorter names, which AVFoundation has no constants for.
        return fields[identifier] ?? (item.key as? String).flatMap { oldNames[$0] }
    }

    enum Field {
        case title, artist, album, albumArtist, composer, genre, year, trackNumber, discNumber
    }

    /// Sets a field from the text of a tag, unless it is set or the text is of no
    /// use.
    mutating func set(_ field: Field, to text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard !text.isEmpty else { return }
        // As in "3/12".
        let number = Int(text.prefix { $0.isNumber }).flatMap { $0 > 0 ? $0 : nil }
        switch field {
        case .title: title = title ?? text
        case .artist: artist = artist ?? text
        case .album: album = album ?? text
        case .albumArtist: albumArtist = albumArtist ?? text
        case .composer: composer = composer ?? text
        case .genre: genre = genre ?? Self.genre(from: text)
        case .year: year = year ?? Int(text.prefix(4)).flatMap { $0 > 0 ? $0 : nil }
        case .trackNumber: trackNumber = trackNumber ?? number
        case .discNumber: discNumber = discNumber ?? number
        }
    }

    /// ID3 can give a genre by its number, as "17", "(17)" or "(17)Rock".
    private static func genre(from text: String) -> String {
        guard let match = text.wholeMatch(of: /\((\d+)\)(.*)|(\d+)/) else { return text }
        if let name = match.2, !name.isEmpty { return String(name) }
        guard let number = (match.1 ?? match.3).flatMap({ Int($0) }), numberedGenres.indices.contains(number) else {
            return text
        }
        return numberedGenres[number]
    }

    private static let oldNames: [String: Field] = [
        "TT2": .title, "TP1": .artist, "TAL": .album, "TP2": .albumArtist, "TCM": .composer,
        "TCO": .genre, "TYE": .year, "TRK": .trackNumber, "TPA": .discNumber,
    ]

    private static let fields: [AVMetadataIdentifier: Field] = [
        .iTunesMetadataSongName: .title, .id3MetadataTitleDescription: .title,
        .iTunesMetadataArtist: .artist, .id3MetadataLeadPerformer: .artist,
        .iTunesMetadataAlbum: .album, .id3MetadataAlbumTitle: .album,
        .iTunesMetadataAlbumArtist: .albumArtist, .id3MetadataBand: .albumArtist,
        .iTunesMetadataComposer: .composer, .id3MetadataComposer: .composer,
        .iTunesMetadataUserGenre: .genre, .id3MetadataContentType: .genre,
        .iTunesMetadataReleaseDate: .year, .id3MetadataRecordingTime: .year, .id3MetadataYear: .year,
        .iTunesMetadataTrackNumber: .trackNumber, .id3MetadataTrackNumber: .trackNumber,
        .iTunesMetadataDiscNumber: .discNumber, .id3MetadataPartOfASet: .discNumber,
    ]

    private static func name(of type: CMFormatDescription.MediaSubType, in url: URL) -> String {
        switch type.rawValue {
        case kAudioFormatMPEGLayer3: "MP3"
        case kAudioFormatMPEG4AAC, kAudioFormatMPEG4AAC_HE, kAudioFormatMPEG4AAC_HE_V2: "AAC"
        case kAudioFormatAppleLossless: "Apple Lossless"
        case kAudioFormatFLAC: "FLAC"
        default: url.pathExtension.uppercased()
        }
    }
}
