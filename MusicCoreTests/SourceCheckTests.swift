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
        list = PlaybackList(player: player, library: library, clock: clock)
        disk.isRemote = ["Remote"]
    }

    private var current: String? { list.tracks.first { $0.id == list.currentID }?.name }
    private var shown: [String] { list.tracks.map { $0.name + ($0.problem.map { " (\($0.words))" } ?? "") } }

    private var automatic: [String] { list.automatic.map(\.name) }
    private var queued: [String] { list.queued.map(\.track.name) }

    private func add(_ drive: String, _ paths: String...) async { await add(drive, paths) }

    private func add(_ drive: String, _ paths: [String]) async {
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
        let updating = Task { await list.keepUpToDate() }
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
        let updating = Task { await list.keepUpToDate() }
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
        let updating = Task { await list.keepUpToDate() }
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
        #expect(current == "1.mp3", "what was playing carries on")
    }

    @Test func playbackSkipsUnavailableTracks() async throws {
        // So that no track is ready to follow before its drive goes.
        engine.cannotPrepare = true
        await add("Local", "1.mp3")
        await add("Plugged", "2.mp3")
        await add("Other", "3.mp3")
        disk.disconnected = ["Plugged"]
        await list.checkSources()
        engine.reachEnd()
        await until { current == "3.mp3" }
        #expect(list.problem == nil)
    }

    /// The rest are passed over without being looked for.
    @Test func triesOnlyOneTrackOfADriveThatIsNotConnected() async throws {
        // So that no track is ready to follow before its drive goes.
        engine.cannotPrepare = true
        await add("Local", "1.mp3")
        await add("Plugged", (2...21).map { "\($0).mp3" })
        await add("Other", "22.mp3")
        disk.disconnected = ["Plugged"]
        await list.checkSources()
        let before = disk.searches
        engine.reachEnd()
        await until { current == "22.mp3" }
        #expect(disk.searches - before < 10)
        #expect(list.problem == nil)
    }

    @Test func passesOverADriveUntilACheckFindsItConnected() async throws {
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        await add("Plugged", "4.mp3", "5.mp3")
        disk.disconnected = ["Plugged"]
        await list.checkSources()
        await list.playNext([try id("4.mp3")])
        // This waits for all that comes of it, which the end of a track would not.
        await list.goToNext()
        #expect(current == "2.mp3")
        #expect(queued.isEmpty, "it came up, and could not be played")

        // The drive is back, and that has not been found out.
        disk.disconnected = []
        await list.playNext([try id("5.mp3")])
        await until { engine.next?.lastPathComponent == "3.mp3" }
        engine.reachEnd()
        await until { current == "3.mp3" }
        #expect(queued.isEmpty)
        #expect(list.problem == nil)

        await list.checkSources()
        #expect(shown == ["1.mp3", "2.mp3", "3.mp3", "4.mp3", "5.mp3"])
        await list.playNext([try id("5.mp3")])
        await until { engine.next?.lastPathComponent == "5.mp3" }
        engine.reachEnd()
        await until { current == "5.mp3" }
    }

    // MARK: Marked tracks, when they come up

    /// Marks 2.mp3 as unplayable, as it would be if it had been tried.
    private func markSecondTrack() async throws {
        try await library.mark(try id("2.mp3"), .unplayable)
        await list.checkSources()
        await list.load()
    }

    @Test func showsMarkedTracksInTheAutomaticSection() async throws {
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        try await markSecondTrack()
        #expect(shown == ["1.mp3", "2.mp3 (Unplayable)", "3.mp3"])
        #expect(automatic == ["2.mp3", "3.mp3"])
        #expect(list.canGoToNext)
    }

    @Test func playsAMarkedTrackThatWorksWhenItComesUp() async throws {
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        try await markSecondTrack()
        engine.reachEnd()
        await until { current == "2.mp3" && shown == ["1.mp3", "2.mp3", "3.mp3"] }
        #expect(list.problem == nil)
    }

    /// Nothing is said: it was known.
    @Test func passesOverAMarkedTrackThatStillCannotBePlayed() async throws {
        engine.refuses = ["2.mp3"]
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        try await markSecondTrack()
        engine.reachEnd()
        await until { current == "3.mp3" }
        #expect(list.problem == nil)
        #expect(shown == ["1.mp3", "2.mp3 (Unplayable)", "3.mp3"])
    }

    @Test func aRowOfTheAutomaticSectionGoesWhenItsTrackCannotBePlayed() async throws {
        engine.refuses = ["2.mp3"]
        await add("Local", "1.mp3", "2.mp3")
        try await markSecondTrack()
        #expect(automatic == ["2.mp3"])
        engine.reachEnd()
        // Nothing follows the track that ended, so nothing is playing.
        await until { automatic.isEmpty && list.currentID == nil }
        #expect(list.problem == nil)
    }

    @Test func removesAQueuedTrackThatStillCannotBePlayed() async throws {
        engine.refuses = ["2.mp3"]
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        try await markSecondTrack()
        await list.addToQueue([try id("2.mp3"), try id("3.mp3")])
        #expect(queued == ["2.mp3", "3.mp3"])
        engine.reachEnd()
        await until { current == "3.mp3" }
        #expect(queued.isEmpty)
        #expect(list.problem == nil)
    }

    @Test func playsAQueuedTrackThatWorksAgain() async throws {
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        try await markSecondTrack()
        // It is got ready again, as a track that was queued by hand.
        let prepared = engine.prepared.count
        await list.playNext([try id("2.mp3")])
        await until { engine.prepared.count > prepared && engine.next != nil }
        engine.reachEnd()
        await until { current == "2.mp3" && shown == ["1.mp3", "2.mp3", "3.mp3"] }
        #expect(queued.isEmpty)
        #expect(list.problem == nil)
    }

    /// Queuing a track only puts it in the queue. If that starts the queue, the
    /// track has come up like any other.
    @Test func aMarkedTrackThatStartsTheQueueIsPassedOverWithoutAWord() async throws {
        engine.refuses = ["1.mp3", "2.mp3"]
        await add("Local", "1.mp3", "2.mp3")
        await until { shown == ["1.mp3 (Unplayable)", "2.mp3 (Unplayable)"] }
        list.dismissProblem()
        #expect(list.currentID == nil)
        await list.playNext([try id("2.mp3")])
        #expect(queued.isEmpty)
        #expect(list.problem == nil)
    }

    /// The user asked for that track, so there is an alert.
    @Test func saysWhyAMarkedTrackThatWasChosenCannotBePlayed() async throws {
        engine.refuses = ["2.mp3"]
        await add("Local", "1.mp3", "2.mp3", "3.mp3")
        try await markSecondTrack()
        await list.play(try id("2.mp3"))
        #expect(current == "1.mp3", "what was playing carries on")
        #expect(list.problem == .couldNotOpen(fileName: "2.mp3", reason: "It is not music."))
    }

    // MARK: The alert before a drive is connected

    /// A track on a local drive is playing. The two after it are on a network
    /// drive that has gone, and the last is on another drive.
    private func loseTheNetworkDrive() async {
        // So that no track is ready to follow before its drive goes.
        engine.cannotPrepare = true
        await add("Local", "1.mp3")
        await add("Remote", "2.mp3", "3.mp3")
        await add("Other", "4.mp3")
        disk.disconnected = ["Remote"]
    }

    /// The current track ends, and the alert is shown.
    private func comeToTheAlert() async {
        engine.reachEnd()
        await until { list.mountAlert != nil }
    }

    /// Queues a track by hand and goes on to it, without waiting for what comes of it.
    private func goOn(to name: String) async throws -> Task<Void, Never> {
        await list.playNext([try id(name)])
        return Task { await list.goToNext() }
    }

    @Test func saysWhatTheAlertAsks() {
        let alert = MountAlert(drive: "Plex", track: "So What")
        #expect(alert.title == "“Plex” is not connected.")
        #expect(
            alert.message
                == "Connect it to play “So What”? With no answer in 30 seconds, playback goes on without it.")
        #expect(alert.secondsLeft == 30)
        #expect(alert.skipWords == "Skip (30)")
        #expect(MountAlert(drive: "Plex", track: "So What", secondsLeft: 23).skipWords == "Skip (23)")
    }

    @Test func asksBeforeConnectingADriveWhoseTrackComesUp() async throws {
        await loseTheNetworkDrive()
        disk.canMount = ["Remote"]
        await comeToTheAlert()
        #expect(list.mountAlert?.drive == "Remote")
        #expect(disk.mounts.isEmpty, "nothing is connected before the answer")
        list.answerMountAlert(connect: true)
        await until { current == "2.mp3" }
        #expect(disk.mounts == ["Remote": 1])
        #expect(list.mountAlert == nil)
        #expect(list.problem == nil)
    }

    @Test func goesOnWithoutADriveThatIsNotToBeConnected() async throws {
        await loseTheNetworkDrive()
        await comeToTheAlert()
        list.answerMountAlert(connect: false)
        await until { current == "4.mp3" }
        #expect(list.mountAlert == nil)
        #expect(list.problem == nil)
        await until { shown == ["1.mp3", "2.mp3 (Unavailable)", "3.mp3 (Unavailable)", "4.mp3"] }
        // The rest of its tracks go without another alert.
        try await goOn(to: "3.mp3").value
        #expect(list.mountAlert == nil)
        #expect(queued.isEmpty)
        #expect(disk.mounts.isEmpty)
        #expect(list.problem == nil)
    }

    @Test func theAlertGoesAwayAfter30Seconds() async throws {
        await loseTheNetworkDrive()
        await comeToTheAlert()
        await until { clock.sleepers == 1 }
        #expect(list.mountAlert?.secondsLeft == 30)
        clock.advance(by: .seconds(1))
        await until { list.mountAlert?.secondsLeft == 29 && clock.sleepers == 1 }
        clock.advance(by: .seconds(28))
        await until { list.mountAlert?.secondsLeft == 1 && clock.sleepers == 1 }
        clock.advance(by: .seconds(1))
        await until { current == "4.mp3" }
        #expect(list.mountAlert == nil)
        #expect(disk.mounts.isEmpty)
        // That counts as no.
        try await goOn(to: "3.mp3").value
        #expect(list.mountAlert == nil)
        #expect(queued.isEmpty)
    }

    /// As it was when this went wrong: both tracks queued by hand, and the drive's
    /// track already marked.
    @Test func goesOnToTheNextQueuedTrackWhenTheAlertGoesAway() async throws {
        await add("Local", "1.mp3", "2.mp3")
        await add("Remote", "3.mp3")
        disk.disconnected = ["Remote"]
        await list.checkSources()
        await list.playNext([try id("2.mp3")])
        await list.playNext([try id("3.mp3")])
        #expect(queued == ["3.mp3", "2.mp3"])
        let going = Task { await list.goToNext() }
        await until { list.mountAlert != nil && clock.sleepers == 1 }
        clock.advance(by: .seconds(30))
        await going.value
        #expect(current == "2.mp3")
        #expect(player.status == .playing)
        #expect(queued.isEmpty)
    }

    /// A track that was chosen in the queue, and is not to be connected.
    @Test func goesOnWithTheQueueAfterSkippingAQueuedTrackThatWasChosen() async throws {
        await add("Local", "1.mp3", "2.mp3")
        await add("Remote", "3.mp3")
        disk.disconnected = ["Remote"]
        await list.checkSources()
        await list.playNext([try id("2.mp3")])
        await list.playNext([try id("3.mp3")])
        let entry = try #require(list.queued.first).id
        let playing = Task { await list.playNow(queued: [entry], automatic: []) }
        await until { list.mountAlert != nil && clock.sleepers == 1 }
        clock.advance(by: .seconds(30))
        await playing.value
        #expect(current == "2.mp3")
        #expect(player.status == .playing)
        #expect(queued.isEmpty)
    }

    /// Not with the track that follows it in the list, which is 4.mp3.
    @Test func goesOnWithTheQueueAfterSkippingALibraryTrackThatWasChosen() async throws {
        await add("Local", "1.mp3", "2.mp3")
        await add("Remote", "3.mp3")
        await add("Other", "4.mp3", "5.mp3")
        disk.disconnected = ["Remote"]
        await list.checkSources()
        await list.playNext([try id("5.mp3")])
        let chosen = try id("3.mp3")
        let playing = Task { await list.play(chosen) }
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: false)
        await playing.value
        #expect(current == "5.mp3")
        #expect(player.status == .playing)
        #expect(queued.isEmpty)
        #expect(list.problem == nil)
    }

    @Test func asksAgainAfter24Hours() async throws {
        await loseTheNetworkDrive()
        await comeToTheAlert()
        list.answerMountAlert(connect: false)
        await until { current == "4.mp3" && clock.sleepers == 1 }
        clock.advance(by: .seconds(24 * 3600 - 1))
        try await Task.sleep(for: .milliseconds(50))
        try await goOn(to: "2.mp3").value
        #expect(list.mountAlert == nil)
        clock.advance(by: .seconds(1))
        try await Task.sleep(for: .milliseconds(50))
        let going = try await goOn(to: "3.mp3")
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: false)
        await going.value
    }

    @Test func asksAgainAfterACheckFindsTheDriveAndItGoesAgain() async throws {
        await loseTheNetworkDrive()
        await comeToTheAlert()
        list.answerMountAlert(connect: false)
        await until { current == "4.mp3" }
        // Something else connected it.
        disk.disconnected = []
        await list.checkSources()
        try await goOn(to: "2.mp3").value
        #expect(current == "2.mp3")
        #expect(list.mountAlert == nil)
        disk.disconnected = ["Remote"]
        let going = try await goOn(to: "3.mp3")
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: false)
        await going.value
    }

    /// Everything that needs a network is skipped, and that is not a failed mount.
    @Test func asksNothingWithoutANetwork() async throws {
        await loseTheNetworkDrive()
        disk.hasNoNetwork = true
        engine.reachEnd()
        await until { current == "4.mp3" }
        #expect(list.mountAlert == nil)
        #expect(list.problem == nil)
        try await goOn(to: "2.mp3").value
        #expect(list.mountAlert == nil)
        #expect(queued.isEmpty)
        #expect(disk.mounts.isEmpty)

        disk.hasNoNetwork = false
        let going = try await goOn(to: "3.mp3")
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: false)
        await going.value
    }

    /// The system cannot connect it, so there is no alert of any kind.
    @Test func asksNothingAboutADriveThatIsUnplugged() async throws {
        engine.cannotPrepare = true
        await add("Local", "1.mp3")
        await add("Plugged", "2.mp3", "3.mp3")
        await add("Other", "4.mp3")
        disk.disconnected = ["Plugged"]
        engine.reachEnd()
        await until { current == "4.mp3" }
        #expect(list.mountAlert == nil)
        #expect(list.problem == nil)
        #expect(disk.mounts.isEmpty)
    }

    /// The 24 hours are for tracks that come up in the queue.
    @Test func asksAboutATrackThatIsChosenEvenAfterNo() async throws {
        await loseTheNetworkDrive()
        disk.canMount = ["Remote"]
        await comeToTheAlert()
        list.answerMountAlert(connect: false)
        await until { current == "4.mp3" }
        let chosen = try id("3.mp3")
        let playing = Task { await list.play(chosen) }
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: true)
        await playing.value
        #expect(current == "3.mp3")
        #expect(list.problem == nil)
    }

    @Test func stopsWhatIsPlayingWhileItAsks() async throws {
        await loseTheNetworkDrive()
        #expect(player.status == .playing)
        let going = Task { await list.goToNext() }
        await until { list.mountAlert != nil }
        #expect(player.status == .paused)
        #expect(!engine.isPlaying)
        #expect(current == "1.mp3")
        list.answerMountAlert(connect: false)
        await going.value
        #expect(current == "4.mp3")
        #expect(player.status == .playing)
    }

    @Test func aDriveThatCannotBeConnectedIsPassedOverLikeOneThatWasNotToBe() async throws {
        await loseTheNetworkDrive()
        await comeToTheAlert()
        list.answerMountAlert(connect: true)
        await until { current == "4.mp3" }
        #expect(disk.mounts == ["Remote": 1])
        #expect(list.problem == nil)
        try await goOn(to: "3.mp3").value
        #expect(list.mountAlert == nil)
        #expect(disk.mounts == ["Remote": 1])
    }

    /// The user said no, so there is nothing to tell them. If they said yes, and
    /// the drive could not be connected, there is.
    @Test func saysWhyAChosenTrackCannotBePlayedOnlyAfterYes() async throws {
        await loseTheNetworkDrive()
        let chosen = try id("3.mp3")
        var playing = Task { await list.play(chosen) }
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: false)
        await playing.value
        #expect(list.problem == nil)

        playing = Task { await list.play(chosen) }
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: true)
        await playing.value
        #expect(list.problem == .couldNotOpen(fileName: "3.mp3", reason: reason(for: LibraryError.sourceNotFound)))
    }

    /// Choosing something else answers nothing.
    @Test func theAlertGoesWhenAnotherTrackIsChosen() async throws {
        await loseTheNetworkDrive()
        let going = Task { await list.goToNext() }
        await until { list.mountAlert != nil }
        await list.play(try id("4.mp3"))
        await going.value
        #expect(list.mountAlert == nil)
        #expect(current == "4.mp3")
        #expect(player.status == .playing)
        let again = try await goOn(to: "3.mp3")
        await until { list.mountAlert != nil }
        list.answerMountAlert(connect: false)
        await again.value
    }

    /// The track that was left open is not played until the user says so.
    @Test func asksNothingAtLaunch() async throws {
        // Only a library that has been read is saved.
        await list.load()
        await add("Remote", "1.mp3")
        await list.save()
        disk.disconnected = ["Remote"]
        let searches = disk.searches
        let again = PlaybackList(player: Player(engine: FakeEngine()), library: library, clock: clock)
        await again.load()
        await until { disk.searches > searches }
        try await Task.sleep(for: .milliseconds(50))
        #expect(again.mountAlert == nil)
        #expect(again.problem == nil)
        let playing = Task { await again.togglePlayPause() }
        await until { again.mountAlert != nil }
        again.answerMountAlert(connect: false)
        await playing.value
    }

    /// A library from before this was remembered finds out when it next sees the drive.
    @Test func learnsThatADriveIsOnANetworkWhenItSeesIt() async throws {
        let folder = try TemporaryFolder()
        let url = URL(filePath: "/Volumes/Share/Album", directoryHint: .isDirectory)
        disk.put(["1.mp3", "2.mp3"], on: "Share")
        let before = Library(file: folder["Library.sqlite"], disk: disk, readTags: nil)
        try await before.add([MusicSource(url: url, kind: .folder, includesSubfolders: true, paths: ["1.mp3", "2.mp3"])])

        disk.isRemote = ["Share"]
        engine.cannotPrepare = true
        let list = PlaybackList(
            player: player, library: Library(file: folder["Library.sqlite"], disk: disk, readTags: nil), clock: clock)
        await list.load()
        await list.play(try #require(list.tracks.first).id)
        disk.disconnected = ["Share"]
        engine.reachEnd()
        await until { list.mountAlert != nil }
        #expect(list.mountAlert?.drive == "Share")
        list.answerMountAlert(connect: false)
    }

    // MARK: Reconnecting

    @Test func reconnectingMountsADriveSoThatItsTracksAreAvailable() async throws {
        await add("Remote", "1.mp3", "2.mp3")
        disk.disconnected = ["Remote"]
        disk.canMount = ["Remote"]
        await list.checkSources()
        #expect(shown == ["1.mp3 (Unavailable)", "2.mp3 (Unavailable)"])
        #expect(disk.mounts.isEmpty, "checking mounts nothing")
        #expect(list.canReconnect([try id("2.mp3")]))
        await list.reconnect([try id("2.mp3")])
        #expect(disk.mounts == ["Remote": 1])
        #expect(shown == ["1.mp3", "2.mp3"])
        #expect(list.problem == nil)
        #expect(!list.canReconnect([try id("2.mp3")]))
    }

    @Test func mountsADriveOnceForAllOfItsTracks() async throws {
        await add("Remote", "1.mp3", "2.mp3")
        await add("Other", "3.mp3")
        disk.disconnected = ["Remote", "Other"]
        disk.canMount = ["Remote", "Other"]
        await list.checkSources()
        await list.reconnect([try id("1.mp3"), try id("2.mp3"), try id("3.mp3")])
        #expect(disk.mounts == ["Remote": 1, "Other": 1])
        #expect(shown == ["1.mp3", "2.mp3", "3.mp3"])
    }

    @Test func tracksStayUnavailableIfTheirDriveCannotBeMounted() async throws {
        await add("Remote", "1.mp3")
        disk.disconnected = ["Remote"]
        await list.checkSources()
        await list.reconnect([try id("1.mp3")])
        #expect(disk.mounts == ["Remote": 1])
        #expect(shown == ["1.mp3 (Unavailable)"])
        #expect(list.problem == .couldNotConnect(drive: "Remote", reason: "It is not connected."))
    }

    /// Its folder has gone from a drive that is connected, which is another matter.
    @Test func saysNothingOfConnectingWhenTheDriveIsConnected() async throws {
        await add("Local", "1.mp3", "2.mp3")
        try await library.mark(try id("2.mp3"), .unplayable)
        await list.checkSources()
        await list.reconnect([try id("2.mp3")])
        #expect(list.problem == nil)
    }

    /// Only the drive of a track that was chosen.
    @Test func reconnectingLeavesOtherDrivesAlone() async throws {
        await add("Remote", "1.mp3")
        await add("Other", "2.mp3")
        disk.disconnected = ["Remote", "Other"]
        disk.canMount = ["Remote", "Other"]
        await list.checkSources()
        await list.reconnect([try id("1.mp3")])
        #expect(disk.mounts == ["Remote": 1])
        #expect(shown == ["1.mp3", "2.mp3 (Unavailable)"])
    }

    /// They could not be read while it was away.
    @Test func readsTheTagsOfTracksWhoseDriveIsBack() async throws {
        await add("Local", "0.mp3")
        disk.disconnected = ["Remote"]
        await add("Remote", "1.mp3", "2.mp3")
        await list.checkSources()
        #expect(shown == ["0.mp3", "1.mp3 (Unavailable)", "2.mp3 (Unavailable)"])
        #expect(list.tracks.map { list.tags(of: $0)?.title } == ["0", nil, nil])
        disk.disconnected = []
        await list.checkSources()
        await until { list.tracks.map { list.tags(of: $0)?.title } == ["0", "1", "2"] }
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
        #expect(current == "1.mp3", "what was playing carries on")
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
        let updating = Task { await list.keepUpToDate() }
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
        let updating = Task { await list.keepUpToDate() }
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
