<!-- Copyright @2026 Syd Polk. All Rights Reserved -->
<!-- SPDX-License-Identifier: BSD-3-Clause -->

# Changelog

## 0.1

- (macOS) See the elapsed and total time, and drag a slider to move through the file. The music follows the slider as you drag.
- (macOS) Open a music file with File > Open (`Command-O`), which starts playing it, and pause and play it. The app also asks for a file when it launches. The window shows the file's name and says in words whether it is playing, paused, or could not be opened or played.
- `MusicCore`, the code shared by every platform, built and tested for macOS and iOS.
- Versioning and releases: `Version.xcconfig`, `Scripts/bump-version.sh`, `Scripts/run-tests-release.sh`, and `Scripts/release-build.sh` with its `Release DMG` target.
