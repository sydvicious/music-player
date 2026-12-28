//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation
import Testing

@testable import MusicCore

struct TagsTests {
    private let folder: TemporaryFolder

    init() throws { folder = try TemporaryFolder() }

    /// What the files below say, apart from how long they are.
    private func expected(_ format: String) -> Tags {
        Tags(
            title: "Café Fantôme", artist: "The Tests", album: "Silence", albumArtist: "Various Tests",
            composer: "Clara Silent", genre: "Folk", year: 1973, trackNumber: 3, discNumber: 2, format: format)
    }

    private func expect(_ url: URL, _ expected: Tags, _ location: SourceLocation = #_sourceLocation) async throws {
        var tags = try await Tags(readingFrom: url)
        let duration = try #require(tags.duration, sourceLocation: location)
        #expect(abs(duration - 1.0 / 3) < 0.06, "it says \(duration) seconds", sourceLocation: location)
        tags.duration = nil
        #expect(tags == expected, sourceLocation: location)
    }

    @Test(arguments: [TaggedFile.ID3Version.v23, .v24])
    func readsMP3(version: TaggedFile.ID3Version) async throws {
        let url = folder["Song.mp3"]
        try TaggedFile.mp3(at: url, version, [
            "TIT2": "Café Fantôme", "TPE1": "The Tests", "TALB": "Silence", "TPE2": "Various Tests", "TCOM": "Clara Silent",
            "TCON": "Folk", version == .v24 ? "TDRC" : "TYER": "1973", "TRCK": "3/12", "TPOS": "2/2",
        ])
        try await expect(url, expected("MP3"))
    }

    @Test func readsMP3WithTheOldestTags() async throws {
        let url = folder["Song.mp3"]
        try TaggedFile.mp3(at: url, .v22, [
            "TT2": "Café Fantôme", "TP1": "The Tests", "TAL": "Silence", "TP2": "Various Tests", "TCM": "Clara Silent",
            "TCO": "Folk", "TYE": "1973", "TRK": "3", "TPA": "2",
        ])
        try await expect(url, expected("MP3"))
    }

    /// Older files give a genre as its number in a list.
    @Test(arguments: ["(17)", "17", "(17)Rock"])
    func readsANumberedGenre(genre: String) async throws {
        let url = folder["Song.mp3"]
        try TaggedFile.mp3(at: url, .v23, ["TCON": genre])
        #expect(try await Tags(readingFrom: url).genre == "Rock")
    }

    @Test(arguments: [(kAudioFormatMPEG4AAC, "AAC"), (kAudioFormatAppleLossless, "Apple Lossless")])
    func readsM4A(format: AudioFormatID, name: String) async throws {
        let url = folder["Song.m4a"]
        try await TaggedFile.m4a(at: url, format, [
            TaggedFile.item(.iTunesMetadataSongName, "Café Fantôme" as NSString),
            TaggedFile.item(.iTunesMetadataArtist, "The Tests" as NSString),
            TaggedFile.item(.iTunesMetadataAlbum, "Silence" as NSString),
            TaggedFile.item(.iTunesMetadataAlbumArtist, "Various Tests" as NSString),
            TaggedFile.item(.iTunesMetadataComposer, "Clara Silent" as NSString),
            TaggedFile.item(.iTunesMetadataUserGenre, "Folk" as NSString),
            TaggedFile.item(.iTunesMetadataReleaseDate, "1973-03-01T08:00:00Z" as NSString),
            TaggedFile.item(.iTunesMetadataTrackNumber, Data([0, 0, 0, 3, 0, 12, 0, 0]) as NSData),
            TaggedFile.item(.iTunesMetadataDiscNumber, Data([0, 0, 0, 2, 0, 2]) as NSData),
        ])
        try await expect(url, expected(name))
    }

    /// iTunes counts the same list from 1.
    @Test func readsANumberedGenreFromITunes() async throws {
        let url = folder["Song.m4a"]
        try await TaggedFile.m4a(at: url, kAudioFormatMPEG4AAC, [
            TaggedFile.item(.iTunesMetadataPredefinedGenre, Data([0, 18]) as NSData),
        ])
        #expect(try await Tags(readingFrom: url).genre == "Rock")
    }

    @Test func readsFLAC() async throws {
        let url = folder["Song.flac"]
        try TaggedFile.flac(at: url, [
            "TITLE=Café Fantôme", "artist=The Tests", "Album=Silence", "ALBUMARTIST=Various Tests", "COMPOSER=Clara Silent",
            "GENRE=Folk", "DATE=1973-03-01", "TRACKNUMBER=3", "TRACKTOTAL=12", "DISCNUMBER=2",
        ])
        try await expect(url, expected("FLAC"))
    }

    @Test func readsWAVWithID3() async throws {
        let url = folder["Song.wav"]
        try TaggedFile.wav(at: url, chunk: "id3 ", TaggedFile.id3(.v23, [
            "TIT2": "Café Fantôme", "TPE1": "The Tests", "TALB": "Silence", "TPE2": "Various Tests", "TCOM": "Clara Silent",
            "TCON": "Folk", "TYER": "1973", "TRCK": "3/12", "TPOS": "2/2",
        ]))
        try await expect(url, expected("WAV"))
    }

    /// This kind has no album artist, composer or disc number.
    @Test func readsWAVWithInfo() async throws {
        let url = folder["Song.wav"]
        try TaggedFile.wav(at: url, chunk: "LIST", TaggedFile.info([
            "INAM": "Café Fantôme", "IART": "The Tests", "IPRD": "Silence", "IGNR": "Folk",
            "ICRD": "1973", "ITRK": "3",
        ]))
        var tags = expected("WAV")
        tags.albumArtist = nil
        tags.composer = nil
        tags.discNumber = nil
        try await expect(url, tags)
    }

    @Test func leavesOutWhatAFileDoesNotSay() async throws {
        let mp3 = folder["Song.mp3"], flac = folder["Song.flac"], wav = folder["Song.wav"]
        try TaggedFile.mp3(at: mp3, .v24, ["TIT2": "  ", "TRCK": "0", "TDRC": "someday"])
        try TaggedFile.flac(at: flac, ["TITLE=", "nonsense", "TRACKNUMBER=x"])
        try TaggedFile.silence(at: wav, kAudioFormatLinearPCM)
        try await expect(mp3, Tags(format: "MP3"))
        try await expect(flac, Tags(format: "FLAC"))
        try await expect(wav, Tags(format: "WAV"))
    }

    @Test func failsOnAFileThatIsNotMusic() async throws {
        try folder.make("Song.mp3")
        await #expect(throws: (any Error).self) { try await Tags(readingFrom: folder["Song.mp3"]) }
    }
}
