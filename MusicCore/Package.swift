// swift-tools-version: 6.4
//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//
//  The code every platform's app shares: playback now, and tags and the
//  library as they arrive. It is built and tested for iOS as well as the Mac,
//  although only the Mac has an app so far.
//
//  Keep this target free of SwiftUI, UIKit, and AppKit, so that its tests need
//  no app to host them.
//
//  Swift 6 language mode, and so complete concurrency checking, comes with the
//  tools version. Unlike the app, nothing here is on the Main Actor by default.
//

import PackageDescription

let package = Package(
    name: "MusicCore",
    platforms: [.macOS(.v27), .iOS(.v27)],
    products: [
        .library(name: "MusicCore", targets: ["MusicCore"])
    ],
    targets: [
        .target(name: "MusicCore"),
        .testTarget(name: "MusicCoreTests", dependencies: ["MusicCore"]),
    ]
)
