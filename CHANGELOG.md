<!-- Copyright @2026 Syd Polk. All Rights Reserved -->
<!-- SPDX-License-Identifier: BSD-3-Clause -->

# Changelog

## 0.2

- (macOS) Open several music files and folders at once, with or without subfolders. They are added to the end of a list, and an empty list starts playing. Files and folders can also be dragged onto the window.
- (macOS) Double-click a track in the list to play it. The tracks after it follow, and then those from the top. A track comes off the list when it has played to its end, and one that is left before then picks up where it was left. A track that cannot be opened or played comes off the list too.

## 0.1

- (macOS) Open a music file by dragging it onto the window. If several are dropped, the first one that can be opened plays.
- (macOS) See the elapsed and total time, and drag a slider to move through the file. The music follows the slider as you drag.
- (macOS) Open a music file with File > Open (`Command-O`), which starts playing it, and pause and play it. The app also asks for a file when it launches. The window shows the file's name and says in words whether it is playing or paused. If a file cannot be opened, an alert says why, and the file that was open before stays. If a file cannot go on playing, an alert says why, and the window then says that no file is playing. After the alert, the app asks for another file, unless one is playing.
- `MusicCore`, the code shared by every platform, built and tested for macOS and iOS.
- Versioning and releases: `Version.xcconfig`, `Scripts/bump-version.sh`, `Scripts/run-tests-release.sh`, and `Scripts/release-build.sh` with its `Release DMG` target.
