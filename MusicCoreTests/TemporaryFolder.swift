//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// A folder of files with nothing in them, which is deleted with this object.
final class TemporaryFolder: Sendable {
    let url: URL

    init(_ files: String...) throws {
        // The whole path, so that it reads the same however it is reached.
        url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for file in files { try make(file) }
    }

    deinit { try? FileManager.default.removeItem(at: url) }

    subscript(path: String) -> URL { url.appending(path: path) }

    func make(_ file: String) throws {
        let folder = self[file].deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data().write(to: self[file])
    }
}
