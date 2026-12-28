//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation

/// Holds the sandbox's permission to read a file or folder the user chose, for
/// as long as this object exists.
final class FileAccess {
    private let url: URL
    private let isScoped: Bool

    init(_ url: URL) {
        self.url = url
        isScoped = url.startAccessingSecurityScopedResource()
    }

    deinit {
        if isScoped { url.stopAccessingSecurityScopedResource() }
    }
}
