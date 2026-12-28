//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

import Foundation
import Observation
import Testing

@testable import MusicCore

/// When sources are checked, and what the list does about what is found.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct SourceCheckTests {
    private let engine = FakeEngine()
    private let disk = FakeDisk()
    private let clock = FakeClock()
    private let player: Player
    private let library: Library
    private let list: PlaybackList

    init() {
        player = Player(engine: engine)
        library = Library(file: nil, disk: disk) { Tags(title: $0.deletingPathExtension().lastPathComponent) }
        list = PlaybackList(player: player, library: library)
        disk.isRemote = ["Remote"]
    }

    private var current: String? { list.tracks.first { $0.id == list.currentID }?.name }
    private var shown: [String] { list.tracks.map { $0.name + ($0.problem.map { " (\($0.words))" } ?? "") } }

    private func add(_ drive: String, _ paths: String...) async {
        let url = URL(filePath: "/Volumes/\(drive)/Album", directoryHint: .isDirectory)
        disk.put(paths, on: drive)
        await list.add([MusicSource(url: url, kind: .folder, includesSubfolders: true, paths: paths)])
    }

    private func id(_ name: String) throws -> Library.Track.ID {
        try #require(list.tracks.first { $0.name == name }).id
    }

    // MARK: When

    private func checks(_ drive: String) -> Int { disk.checks[drive, default: 0] }

    @Test func checksLocalDrivesEveryMinuteAndOthersEveryTen() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        let updating = Task { await list.keepUpToDate(clock: clock) }
        await until { clock.sleepers == 2 }
        #expect(checks("Local") == 1)
        #expect(checks("Remote") == 1)
        clock.advance(by: .seconds(59))
        #expect(clock.sleepers == 2)
        clock.advance(by: .seconds(1))
        for minute in 2...21 {
            await until { checks("Local") == minute && clock.sleepers == 2 }
            #expect(checks("Remote") == 1 + (minute - 1) / 10)
            clock.advance(by: .seconds(60))
        }
        updating.cancel()
        await updating.value
        #expect(clock.sleepers == 0)
    }

    @Test func aSlowDriveDoesNotHoldUpTheOthers() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        disk.slowDown("Remote")
        let updating = Task { await list.keepUpToDate(clock: clock) }
        for minute in 1...15 {
            await until { checks("Local") == minute && clock.sleepers == 1 }
            clock.advance(by: .seconds(60))
        }
        // It is not checked again before the first time is over.
        #expect(checks("Remote") <= 1)
        updating.cancel()
        await until {
            disk.answer()
            return clock.sleepers == 0
        }
        await updating.value
    }

    // MARK: Unavailable tracks

    @Test func tracksOnADisconnectedDriveAreUnavailableUntilItIsBack() async throws {
        await add("Remote", "1.mp3", "2.mp3", "3.mp3", "4.mp3")
        try await library.mark(try id("4.mp3"), .unplayable)
        disk.put(["1.mp3", "2.mp3", "4.mp3"], on: "Remote")
        await list.checkSources()
        #expect(shown == ["1.mp3", "2.mp3", "3.mp3 (Missing)", "4.mp3 (Unplayable)"])
        disk.disconnected = ["Remote"]
        await list.checkSources()
        #expect(shown == ["1.mp3 (Unavailable)", "2.mp3 (Unavailable)", "3.mp3 (Missing)", "4.mp3 (Unplayable)"])
        disk.disconnected = []
        await list.checkSources()
        #expect(shown == ["1.mp3", "2.mp3", "3.mp3 (Missing)", "4.mp3 (Unplayable)"])
    }

    @Test func doesNotAskAboutUnavailableTracks() async throws {
        await add("Remote", "1.mp3")
        disk.disconnected = ["Remote"]
        let updating = Task { await list.keepUpToDate(clock: clock) }
        await until { clock.sleepers == 2 }
        #expect(shown == ["1.mp3 (Unavailable)"])
        #expect(list.launchQuestion == nil)
        updating.cancel()
        await updating.value
    }

    @Test func aFileThatWentWhileItsDriveWasDisconnectedIsMissing() async throws {
        await add("Remote", "1.mp3", "2.mp3")
        disk.disconnected = ["Remote"]
        await list.checkSources()
        disk.disconnected = []
        disk.put(["1.mp3"], on: "Remote")
        await list.checkSources()
        #expect(shown == ["1.mp3", "2.mp3 (Missing)"])
    }

    /// Its folder can be read, so checking that does not tell.
    @Test func aFileThatCannotBeDownloadedIsUnavailable() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3", "3.mp3")
        disk.cannotDownload = ["2.mp3"]
        await list.play(try id("2.mp3"))
        #expect(shown == ["1.mp3", "2.mp3 (Unavailable)", "3.mp3"])
        #expect(current == "3.mp3")
    }

    @Test func playbackSkipsUnavailableTracks() async throws {
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3")
        await add("Other", "3.mp3")
        disk.disconnected = ["Remote"]
        await list.checkSources()
        await until { engine.next?.lastPathComponent == "3.mp3" }
        engine.reachEnd()
        await until { current == "3.mp3" }
        #expect(list.problem == nil)
    }

    // MARK: The list

    @Test func showsWhatWasFound() async throws {
        await add("Local", "1.mp3", "2.mp3")
        disk.put(["2.mp3", "3.mp3"], on: "Local")
        await list.checkSources()
        #expect(shown == ["1.mp3 (Missing)", "2.mp3", "3.mp3"])
        await until { list.tracks.last?.tags?.title == "3" }
        // What was playing is not disturbed.
        #expect(current == "1.mp3")
        #expect(player.status == .playing)
        #expect(engine.opens == 1)
    }

    @Test func skipsMissingAndUnplayableTracks() async throws {
        await add("Local", "1.mp3", "2.mp3", "3.mp3", "4.mp3")
        try await library.mark(try id("3.mp3"), .unplayable)
        disk.put(["1.mp3", "3.mp3", "4.mp3"], on: "Local")
        await list.checkSources()
        #expect(shown == ["1.mp3", "2.mp3 (Missing)", "3.mp3 (Unplayable)", "4.mp3"])
        await until { engine.next?.lastPathComponent == "4.mp3" }
        engine.reachEnd()
        await until { current == "4.mp3" }
        #expect(list.problem == nil)
    }

    /// It may work by now, and if not, there is an alert.
    @Test func triesAMarkedTrackThatIsChosen() async throws {
        await add("Local", "1.mp3", "2.mp3")
        try await library.mark(try id("2.mp3"), .unplayable)
        await list.checkSources()
        await list.load()
        #expect(shown == ["1.mp3", "2.mp3 (Unplayable)"])
        await list.play(try id("2.mp3"))
        #expect(current == "2.mp3")
        await until { shown == ["1.mp3", "2.mp3"] }
        #expect(list.problem == nil)
    }

    @Test func marksATrackThatWillNotOpen() async throws {
        engine.refuses = ["2.mp3"]
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        await list.play(try id("2.mp3"))
        #expect(current == "3.mp3")
        #expect(shown == ["1.mp3", "2.mp3 (Unplayable)", "3.mp3"])
        #expect(try await library.tracks().map(\.problem) == [nil, .unplayable, nil])
    }

    @Test func followsAFileThatIsRenamedWhileItIsNext() async throws {
        await add("Local", "1.mp3", "2.mp3")
        await until { engine.next?.lastPathComponent == "2.mp3" }
        disk.rename("2.mp3", to: "Two.mp3", on: "Local")
        await list.checkSources()
        #expect(shown == ["1.mp3", "Two.mp3"])
        await until { engine.next?.lastPathComponent == "Two.mp3" }
    }

    /// Files that were opened one by one are a source each.
    @Test func showsManyChangesTogether() async throws {
        await list.add((1...100).map { MusicSource(file: URL(filePath: "/Volumes/Local/\($0).mp3")) })
        disk.disconnected = ["Local"]
        let changes = ChangeCounter(list)
        await list.checkSources()
        #expect(list.tracks.allSatisfy { $0.problem == .unavailable })
        #expect(changes.count <= 5)
    }

    // MARK: The question at launch

    @Test func asksAtLaunchAboutMissingAndUnplayableTracks() async throws {
        await add("Local", "1.mp3", "2.mp3", "3.mp3", "4.mp3")
        try await library.mark(try id("4.mp3"), .unplayable)
        disk.put(["1.mp3", "4.mp3"], on: "Local")
        let updating = Task { await list.keepUpToDate(clock: clock) }
        await until { list.launchQuestion != nil }
        #expect(list.launchQuestion == TroubledTracks(missing: 2, unplayable: 1))
        await list.removeTracks(with: [.missing])
        #expect(shown == ["1.mp3", "4.mp3 (Unplayable)"])
        #expect(list.launchQuestion == nil)
        updating.cancel()
        await updating.value
    }

    @Test func asksNothingWhenAllIsWell() async throws {
        await add("Local", "1.mp3")
        let updating = Task { await list.keepUpToDate(clock: clock) }
        await until { clock.sleepers == 2 }
        // Only at launch, and not when something goes missing later.
        disk.put([], on: "Local")
        clock.advance(by: .seconds(60))
        await until { shown == ["1.mp3 (Missing)"] }
        #expect(list.launchQuestion == nil)
        updating.cancel()
        await updating.value
    }

    @Test(arguments: [
        (TroubledTracks(missing: 1, unplayable: 0), "1 track is missing."),
        (TroubledTracks(missing: 2, unplayable: 0), "2 tracks are missing."),
        (TroubledTracks(missing: 0, unplayable: 1), "1 track is unplayable."),
        (TroubledTracks(missing: 3, unplayable: 2), "3 tracks are missing, and 2 are unplayable."),
        (TroubledTracks(missing: 1, unplayable: 1), "1 track is missing, and 1 is unplayable."),
    ])
    func saysHowMany(tracks: TroubledTracks, words: String) {
        #expect(tracks.words == words)
    }
}

/// Counts how many times the list of tracks changes.
@MainActor
private final class ChangeCounter {
    private let list: PlaybackList
    private(set) var count = 0

    init(_ list: PlaybackList) {
        self.list = list
        watch()
    }

    private func watch() {
        withObservationTracking { _ = list.tracks } onChange: {
            // It is always the main actor that changes them.
            MainActor.assumeIsolated { self.count += 1 }
            Task { @MainActor in self.watch() }
        }
    }
}
