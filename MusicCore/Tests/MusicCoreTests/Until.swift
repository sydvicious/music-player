//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

/// Waits until something is so. A test that waits for what never happens is
/// stopped by its suite's time limit.
@MainActor
func until(_ condition: () -> Bool) async {
    while !condition(), !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(5))
    }
}
