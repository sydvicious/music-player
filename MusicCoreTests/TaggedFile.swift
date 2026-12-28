//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import AVFoundation

/// Makes silent music files with tags, a third of a second long. macOS cannot
/// encode MP3s, so those are put together here byte by byte.
enum TaggedFile {
    enum ID3Version: UInt8, CaseIterable { case v22 = 2, v23, v24 }

    // MARK: MP3

    /// - Parameter frames: The text frames, by their four-letter names, or
    ///   three-letter ones for ID3v2.2.
    static func mp3(at url: URL, _ version: ID3Version, _ frames: KeyValuePairs<String, String>) throws {
        // MPEG 1 Layer III at 128 kbps and 44.1 kHz. All zeros are silence.
        let frame = Data([0xFF, 0xFB, 0x90, 0x00]) + Data(count: 413)
        try (id3(version, frames) + (0..<13).reduce(into: Data()) { data, _ in data += frame }).write(to: url)
    }

    static func id3(_ version: ID3Version, _ frames: KeyValuePairs<String, String>) -> Data {
        var body = Data()
        for (name, text) in frames {
            // UTF-8 came with version 2.4.
            let content = version == .v24
                ? Data([3]) + Data(text.utf8)
                : Data([1, 0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!
            body += Data(name.utf8)
            switch version {
            case .v22: body += big(content.count).suffix(3)
            case .v23: body += big(content.count) + Data(count: 2)
            case .v24: body += syncsafe(content.count) + Data(count: 2)
            }
            body += content
        }
        return Data("ID3".utf8) + Data([version.rawValue, 0, 0]) + syncsafe(body.count) + body
    }

    // MARK: MP4

    static func m4a(at url: URL, _ format: AudioFormatID, _ items: [AVMetadataItem]) async throws {
        let plain = url.deletingPathExtension().appendingPathExtension("plain.m4a")
        try silence(at: plain, format)
        defer { try? FileManager.default.removeItem(at: plain) }
        let export = AVAssetExportSession(asset: AVURLAsset(url: plain), presetName: AVAssetExportPresetPassthrough)!
        export.metadata = items
        try await export.export(to: url, as: .m4a)
    }

    static func item(_ identifier: AVMetadataIdentifier, _ value: any NSCopying & NSObjectProtocol) -> AVMetadataItem {
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value
        if value is NSData { item.dataType = kCMMetadataBaseDataType_RawData as String }
        return item
    }

    // MARK: FLAC

    static func flac(at url: URL, _ comments: [String]) throws {
        try silence(at: url, kAudioFormatFLAC)
        let data = try Data(contentsOf: url)
        var tag = little(4) + Data("Test".utf8) + little(comments.count)
        for comment in comments { tag += little(comment.utf8.count) + Data(comment.utf8) }
        // After `fLaC` and the first block, which always has 34 bytes. Any other
        // block may be the last one, so this one never is.
        let start = 4 + 4 + 34
        var result = data.prefix(start)
        let wasLast = result[4] & 0x80 != 0
        result[4] &= 0x7F
        result += Data([wasLast ? 0x84 : 0x04]) + big(tag.count).suffix(3) + tag
        try (result + data.dropFirst(start)).write(to: url)
    }

    // MARK: WAV

    static func wav(at url: URL, chunk name: String, _ content: Data) throws {
        try silence(at: url, kAudioFormatLinearPCM)
        var data = try Data(contentsOf: url)
        data += Data(name.utf8) + little(content.count) + content + Data(count: content.count % 2)
        data.replaceSubrange(4..<8, with: little(data.count - 8))
        try data.write(to: url)
    }

    static func info(_ entries: KeyValuePairs<String, String>) -> Data {
        entries.reduce(into: Data("INFO".utf8)) { data, entry in
            let text = Data(entry.value.utf8) + Data([0])
            data += Data(entry.key.utf8) + little(text.count) + text + Data(count: text.count % 2)
        }
    }

    // MARK: Pieces

    static func silence(at url: URL, _ format: AudioFormatID) throws {
        let file = try AVAudioFile(forWriting: url, settings: [
            AVFormatIDKey: format, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2,
        ])
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 14_700)!
        buffer.frameLength = 14_700
        try file.write(from: buffer)
        file.close()
    }

    private static func big(_ number: Int) -> Data { withUnsafeBytes(of: UInt32(number).bigEndian) { Data($0) } }
    private static func little(_ number: Int) -> Data { withUnsafeBytes(of: UInt32(number).littleEndian) { Data($0) } }
    private static func syncsafe(_ number: Int) -> Data {
        Data([21, 14, 7, 0].map { UInt8(number >> $0 & 0x7F) })
    }
}
