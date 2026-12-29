//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Testing

@testable import MusicCore

/// Tracks on a network, external or cloud drive, which can be slow or not there
/// at all: `Remote` in these tests. `Local` is always there.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct DriveTests {
    private let engine = FakeEngine()
    private let disk = FakeDisk()
    private let player: Player
    private let list: PlaybackList

    init() {
        player = Player(engine: engine)
        list = PlaybackList(player: player, library: Library(file: nil, disk: disk, readTags: nil))
    }

    private var current: String? { list.tracks.first { $0.id == list.currentID }?.name }

    private func add(_ drive: String, _ paths: String...) async {
        let url = URL(filePath: "/Volumes/\(drive)/Album", directoryHint: .isDirectory)
        await list.add([MusicSource(url: url, kind: .folder, includesSubfolders: true, paths: paths)])
    }

    private func play(_ name: String) async throws {
        await list.play(try #require(list.tracks.first { $0.name == name }).id)
    }

    @Test func alertsOnceAndGoesOnToATrackThatPlays() async {
        await add("Remote", "1.mp3", "2.mp3", "3.mp3")
        await add("Local", "4.mp3")
        disk.disconnected = ["Remote"]
        engine.send(.failed(reason: "The drive was disconnected."))
        await until { current == "4.mp3" }
        #expect(player.status == .playing)
        #expect(list.problem == .couldNotPlay(fileName: "1.mp3", reason: "The drive was disconnected."))
        #expect(list.tracks.count == 4)
    }

    @Test func triesEveryTrackAndStopsAtTheEndOfTheList() async {
        engine.cannotPrepare = true
        await add("Remote", "1.mp3", "2.mp3", "3.mp3")
        await until { engine.prepared == ["2.mp3"] }
        disk.disconnected = ["Remote"]
        engine.reachEnd()
        await until { list.tracks.allSatisfy { $0.problem == .unavailable } && list.problem != nil }
        #expect(
            list.problem
                == .couldNotOpen(fileName: "2.mp3", reason: reason(for: LibraryError.sourceNotFound)))
        #expect(player.status == .paused)
        #expect(current == "1.mp3")
        #expect(list.tracks.count == 3)
    }

    /// The alert can be dismissed before the rest have been tried.
    @Test func doesNotAlertAgainAfterTheFirstAlertIsDismissed() async {
        await add("Remote", "1.mp3", "2.mp3", "3.mp3")
        await add("Local", "4.mp3")
        disk.disconnected = ["Remote"]
        disk.slowDown("Remote")
        engine.send(.failed(reason: "The drive was disconnected."))
        await until { list.problem != nil && disk.isWaiting }
        list.dismissProblem()
        await until {
            disk.answer()
            return current == "4.mp3"
        }
        #expect(list.problem == nil)
        #expect(list.tracks.count == 4)
    }

    @Test func playsAgainWhenTheDriveIsBack() async throws {
        await add("Remote", "1.mp3", "2.mp3")
        disk.disconnected = ["Remote"]
        try await play("2.mp3")
        #expect(list.problem != nil)
        list.dismissProblem()
        disk.disconnected = []
        try await play("2.mp3")
        #expect(current == "2.mp3")
        #expect(list.problem == nil)
    }

    @Test func keepsPlayingWhileASlowDriveAnswers() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        disk.slowDown("Remote")
        let choosing = Task { try await play("2.mp3") }
        await until { disk.isWaiting }
        #expect(current == "1.mp3")
        #expect(player.status == .playing)
        disk.answer()
        try await choosing.value
        #expect(current == "2.mp3")
        #expect(player.status == .playing)
        #expect(list.problem == nil)
    }

    @Test func aSlowDriveDoesNotHoldUpAnotherTrack() async throws {
        await add("Local", "1.mp3", "3.mp3")
        await add("Remote", "2.mp3")
        disk.slowDown("Remote")
        let choosing = Task { try await play("2.mp3") }
        await until { disk.isWaiting }
        try await play("3.mp3")
        #expect(current == "3.mp3")
        disk.answer()
        try await choosing.value
        #expect(current == "3.mp3")
        #expect(engine.openFile == "3.mp3")
    }

    // MARK: Files in the cloud

    @Test func downloadsAFileBeforeItOpensIt() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        disk.inCloud = ["2.mp3"]
        let choosing = Task { try await play("2.mp3") }
        await until { disk.isWaiting }
        #expect(engine.openFile == "1.mp3")
        #expect(player.status == .playing)
        disk.answer()
        try await choosing.value
        #expect(engine.openFile == "2.mp3")
        #expect(current == "2.mp3")
        #expect(list.problem == nil)
    }

    /// The stand-in for a disk has a file as soon as it answers. A track is often
    /// asked for twice, to play and to follow the one that is playing, and the
    /// second ask must not wait for an answer that has already been given.
    @Test func theDiskHasAFileAsSoonAsItAnswers() async throws {
        disk.inCloud = ["2.mp3", "3.mp3"]
        let url = URL(filePath: "/Volumes/Remote/Album/2.mp3")
        let first = Task { try await disk.download(url) }
        await until { disk.isWaiting }
        disk.answer()
        #expect(disk.inCloud == ["3.mp3"], "only the one that was waited for")
        _ = try await disk.download(url)
        _ = try await first.value
    }

    /// There may only be no connection just now, so it is not unplayable.
    @Test func goesOnPastAFileThatCannotBeDownloaded() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3", "3.mp3")
        disk.cannotDownload = ["2.mp3"]
        engine.reachEnd()
        await until { current == "3.mp3" }
        #expect(list.problem == .couldNotOpen(fileName: "2.mp3", reason: "There is no connection."))
        await until { list.tracks[1].problem != nil }
        #expect(list.tracks.map(\.problem) == [nil, .unavailable, nil])
    }

    @Test func downloadsTheNextFileWhileOneIsPlaying() async {
        disk.inCloud = ["2.mp3"]
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        await until { disk.isWaiting }
        #expect(current == "1.mp3")
        #expect(player.status == .playing)
        disk.answer()
        await until { engine.prepared == ["2.mp3"] }
        #expect(engine.openFile == "1.mp3")
    }

    /// It may work by the time that the file is to be played.
    @Test func saysNothingYetIfTheNextFileCannotBeDownloaded() async throws {
        disk.cannotDownload = ["2.mp3"]
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        try await Task.sleep(for: .milliseconds(50))
        #expect(list.problem == nil)
        disk.cannotDownload = []
        engine.reachEnd()
        await until { current == "2.mp3" }
        #expect(list.problem == nil)
    }
}
