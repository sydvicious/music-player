<!-- Copyright @2026 Syd Polk. All Rights Reserved -->
<!-- SPDX-License-Identifier: BSD-3-Clause -->

# Summary

A music player for macOS, iOS and iPadOS, and for tvOS (Apple TV) from 2.0, that plays and organizes the music files on the device it runs on. It is built in small deliverables, each of which ends with an app that works.

# Rationale

Music.app mixes Apple Music with personal files, matches tracks and uploads the rest, but it has become unreliable with Syd's library. It became unreliable in 2015, when Apple Music and iCloud Music Library were introduced. This player is built around that library instead: his files, his tags, his playlists. Building it incrementally puts something usable in his hands from the first deliverable, and lets each one be shaped by using the one before.

# Phases

- *2. Library* — Add files and folders to a library that the app remembers, see their tracks, and play them.
  - First, a basic playback list, with no database: open files and folders, see them by file name, and play them in order. Until there is a library, a track comes off the list once it has played to its end, playback goes from the last track back to the top, and each track picks up where playback left off in it. A track that cannot be opened or played comes off the list too.
  - One command, File > Open, which can choose several files and folders at once, with an "Include subfolders" checkbox that is on by default. Dropping files and folders on the window does the same.
  - Opening adds the tracks to the library, with the files left where they are: on the device's own drive, an external drive or a cloud drive. If the library was empty, it also starts playback.
  - The library is a collection of sources, and every track belongs to one. What is opened becomes a file system source.
  - Library database, with migrations from its first version.
  - Remove the selected tracks from the library, after asking.
  - At launch, show the library, and ask for files only if it is empty. This replaces asking for a file every time.
  - Read existing tags: artist, album artist, title, album and so on.
  - For a file that stays in the cloud, download it, read its tags, and then remove the download, where the app can do that. It removes only what it downloaded itself. Where it cannot, as may be so for every service but iCloud Drive, wait until the file is downloaded to play. Until its tags are read, a track shows its file name, and the other columns are blank.
  - A task queue does as many things at once as there are cores, so that disk libraries are read quickly. Reading tags and downloading the current and next tracks go through it, and playback never waits for the rest.
  - A track list with columns for title, artist, album, track number, time, album artist, year, genre and format, and a menu to hide and show them. A file with no title tag shows its file name.
  - List tracks by folder, then by disc and track number, then by file name.
  - Clicking a column heading sorts by it, and clicking it again reverses the order, with an arrow to show the direction. A View menu command goes back to folder order. The automatic section of the queue follows the sorted order.
  - Play any track in the list, and then the ones after it, in the order shown. If one cannot be opened, or fails partway through, show an alert, and then play the next one that can be opened, unless there are none left.
  - When it is time to play a file on a cloud drive that is not on this device, ask its provider to download it, through `NSFileCoordinator`. This is for every provider, not only iCloud Drive.
  - As soon as a track starts, open the next one ahead of time, so that the change between tracks is as seamless as possible. The engine then goes on to it by itself: `AVPlayerEngine` does this with `AVQueuePlayer`.
  - Leave DRM-protected files out of the library, and say how many were left out. Log each file that cannot be added or played.
  - Play MP3, FLAC, AAC, WAV and Apple Lossless, in stereo.
  - Keep folders up to date as files in them are added, removed or changed, from `Library Updating Notes.md`. Each folder is checked on its own actor, and a task is queued for each file that differs. A file has changed if its modification date or size has.
  - Everything is checked at launch. After that, sources on local drives are checked every minute, and all others every 10 minutes.
  - When a file is not where it was, but is anywhere else in the same source, update its track to where it is now. Otherwise, the track is missing.
  - When a file is gone from a folder that is still connected, keep its track and show "Missing" in the Status column. It is tried when its turn comes in the queue, and passed over if it still cannot be played, and it goes back to normal if the file returns. At launch, say how many tracks are missing, and ask whether to remove them.
  - When a file cannot be reached for now, because its drive is not connected or its cloud service cannot download it, keep its track and show "Unavailable" in the Status column. It is tried when its turn comes in the queue, and passed over if it still cannot be played. It goes back to normal by itself once the file can be reached, and the app never asks about removing it.
  - When a file is there but cannot be played, such as a damaged one, keep its track and show "Unplayable" in the Status column. It is tried when its turn comes in the queue, and passed over if it still cannot be played, and it gets another chance if the file changes. It can be removed in the same ways as a missing one, at launch and from the context menu.
  - A track that was removed from the library stays removed when its folder is checked, even if its file is still there. Opening the folder again adds everything in it.
  - Search: a field with a magnifying glass at the top right of the window, which matches text in any of the columns that are showing.
  - Search from the keyboard as in MarkdownPreview, but simpler, since there is only one field: Command-F goes to the field, and Escape clears it and leaves it. Command-G goes to the next match and Shift-Command-G to the previous one, wrapping around at the bottom and the top.
  - Share the search text with other apps, through the system's find pasteboard.
- *3. Queue* — A queue with a real interface and a design of its own, and the standard controls.
  - A playback panel across the top of the Mac app, as iTunes used to have. On iOS, it will be at the bottom.
    - Its first version has Previous, Play/Pause and Next in the middle of the window, with the volume on the same row at the right. Under them is a grey box with rounded corners, with the track info, and then the times and slider. The panel is as wide as the window up to 1000 points, and in the middle of a wider one.
    - The track info is three lines: the title, which is bigger; the artist, or "artist - composer" when the genre is Classical; and the album. A line with nothing to say is blank. With no track, the title is "(no track playing)".
    - A line that does not fit scrolls slowly from right to left.
    - The size of all the text in the window can be changed, up to 200%, but not of menus, alerts and file choosers. On the Mac this is the app's own setting, remembered between launches, since macOS does not give its Text Size setting to apps that are not Apple's: View > Make Text Bigger, Make Text Smaller and Actual Size, with `Command-+`, `Command--` and `Command-0`. Later it moves to the app's preferences, and the commands go. On iOS, the text follows the system's setting.
    - The status is only in the list, not next to the slider. The app's name is only in the menu bar.
    - The number at the right of the timeline shows how much time is left, not the length of the track.
    - It is in the window's title bar, with its buttons on the same row as the close, minimize and zoom buttons.
    - Previous goes back to the start of the track, or, within the first 3 seconds, to the track that played before it.
    - Next and Previous start playing the track they go to, even if the music was paused.
    - Next is dimmed when nothing is left to play, in the queue or the list, and Previous always restarts the first track that was played. This will change when looping is supported.
    - The volume is this app's own, and is remembered between launches.
    - The standard keyboard commands, below, come with it, in a Controls menu.
  - Track begin, next track, previous track, speed up/down.
  - Volume control.
  - Standard keyboard commands, following Music.app: Space to play or pause, Command-Right and Command-Left for next and previous, Command-Up and Command-Down for volume.
  - The keyboard's built-in play/pause, next and previous keys, through Apple's Now Playing system.
  - The play queue, from `Play Queue.md`: the tracks queued up by hand, and then the automatic section.
    - Shuffle and looping come next, and then files that are not in the library.
    - On the Mac, it is a panel on the right of the window, beside the library, and it can be hidden.
    - "Play Next" puts tracks at the top of the queued-up section, and "Add to Queue" puts them at the bottom.
    - Items can be dragged from the library to the queue, which has the same effect as "Play Next".
    - When tracks are dragged to the queue and nothing is playing, playback starts.
    - Double-clicking a track in the library plays it now, skipping whatever is playing. If the queue is completely empty, the automatic section is filled with the 20 tracks that come next in the list that was double-clicked in, taking shuffle and looping into account once those exist. If the queue has anything in it, in either section, double-clicking does not affect the queue: once the double-clicked track finishes, the top track of the queue plays, which is the top of "Up Next" if that has anything in it. That holds in a library where nothing has been played yet, too: its automatic section already has the top of the list in it. A double-click is an immediate interrupt: after the track plays, things return to normal.
    - Whatever ends a track, the answer is most of the time "play the queue", unless the user stops playback or there is nothing left: "always be playing".
    - A context menu command, "Play Now", starts playback of the first track in the selection as if it were double-clicked, and puts the rest of the selection at the top of the queued-up section, as "Play Next" does. It takes the place of "Play", for one track or several. The menu of the queue's rows has it too: the first row plays now, and the rest go to the top of the queued-up section, where rows that are queued up already move and rows of the automatic section are added. A double-click, or Return, with several tracks selected does the same as "Play Now".
    - When "Play Now" fills a completely empty queue, the automatic section starts with the first track after the one that plays which is not in the selection, and nothing in the selection is added to it. With tracks A to F in the library and B and D selected: B plays, D goes to the queued-up section, and C, E and what follows E go to the automatic section. With looping, it loops back to the top if necessary, and could include A and B. With shuffle, shuffle everything, and exclude B and D.
    - A Play button next to the "Clear" button stops whatever is playing and starts at the top of the queue. The big Play button at the top plays the library. With nothing playing: if tracks are selected, it invokes "Play Now" on the selection; if nothing is selected and the queue is not empty, it starts the queue at the top; otherwise it starts the library at the top, or starts a shuffle.
    - A "Clear" button clears the queue. Playback stops when the current track finishes, and the automatic section does not fill in. This is the way to stop playback after the current track finishes.
    - When a track finishes and nothing follows it, nothing is playing: the playback panel says so, and no longer shows the track that finished. Play then does the same as when the app is started from scratch. With the queue cleared and nothing playing, Play starts at the first track that is selected, if any, and goes on from there: it is "Play Now" on the selection.
    - Double-clicking a track in the queued-up section plays it now, and the others stay. Double-clicking a track in the automatic section plays it now and does not affect the section: the tracks above it are still there, and the track itself comes round again when its turn comes.
    - The automatic section always shows the next 20 tracks. Playback goes on through the whole list.
    - The queue is still there after quitting: both sections, the tracks that have been played, and the current track at the point where it was left. Nothing plays until the user presses Play.
    - When the app opens, the track that was playing is selected. Pressing Play and nothing else carries that track on, and the queue fills itself from the list that is showing, once there are playlists. When the current track is finished, the app behaves as if nothing were playing or selected and the user pressed Play.
    - When a track in the queue comes up, check whether it is available now, whether it was marked "Unavailable", "Missing" or "Unplayable". If it is, play it. If not, remove it from the queue and go on to the next track. This covers both sections. In the automatic section there is nothing to remove, so a track that is still unavailable is passed over.
    - The automatic section shows marked tracks in their place, with their mark, as the queued-up section does. A row goes when its track comes up and still cannot be played.
    - A source that is not mounted is mounted only when one of its tracks actually has to be played, never ahead of time. A track that is playing is not interrupted, even if playback would go on, because what is on screen would not go with what is heard.
      - "Skip" means remove from the queue and go on to the next track.
      - If there is no network, skip everything that needs one.
      - If the source is on a drive that is unplugged, which the OS cannot mount, there is no alert. Skip its tracks until the background check finds the drive plugged in again.
      - Otherwise, ask the user whether to try the mount. This alert times out after 30 seconds, for someone whose hands are busy and who just wants music going. It stays the system's alert, and its Skip button counts down the seconds that are left in its words, as in "Skip (23)".
      - If the user says no, or the alert times out, that counts as a failed mount, and music goes on from the next track that can play.
      - If the user says yes, attempt the mount through the OS.
      - After a failed mount, skip tracks from that source, and only that source, until the background check already in place finds it mounted. Tracks from mounted sources play as usual. Ask again after 24 hours, or after the app is launched again.
      - Pressing Next is the same as the current track finishing: playback of the current track stops, the 24 hours are honored, and the alert is shown if it has not been, just as if the next track had come up in the queue.
      - A track that the user asks for, such as with a double-click, gets the same alert, even inside the 24 hours, which are for tracks that come up through the queue. A track that is playing stops while the alert is up, as with Next. After Skip, a timeout or a failed mount, the queue goes on from its top, whether the track was double-clicked in the queue or in the library.
    - A track selected in the library or the queue has a context menu command, "Reconnect", that tries its mount again. It appears only on a track that is marked "Unavailable", "Missing" or "Unplayable". It asks macOS to mount the drive if it is not connected, and then checks its tracks. macOS may show its own window, to connect or to ask for a password. If the drive cannot be connected, an alert says so, with the reason macOS gives.
    - If that check finds that the track's drive is connected again, read the metadata of the tracks on it that still need it.
  - Shuffle; loop a track.
  - AirPlay 2.
- *4. Browsing* — Find music by album and artist, and see album art.
  - A column that shows which source each track is from.
- *5. Playlists and ratings* — Make playlists, and rate tracks from one to five stars.
  - Add playlists to the queue; loop an entire playlist.
- *6. Smart playlists* — Playlists that fill themselves from rules.
- *7. The app's own library* — Import music into `~/Music/My Music Library`, which the app keeps organized.
  - `Import to My Music Library`: choose files or folders, which are cloned if they are on the same volume, and copied if not.
  - Importing a file from a cloud drive downloads it automatically, and copies it.
  - Cloning and copying go through the same task queue as reading tags and downloading.
  - Import from an Apple Music library.
  - Sort by the first of these that is not blank: sort key, album artist, artist.
- *8. Tag editing* — Edit tags, credits and album art in the app.
  - In the app's own library, an edit changes the file if possible, and the database. In any other source, it changes only the database.
  - Third-party code may do the reading and writing of tags. If it is in C or C++, it is built into the app, for the Mac and iOS. TagLib is one to look at.
  - New tags for credits (musicians, producers, etc.).
  - User can set album art.
- *9. Release 1.0* — Everything above, finished and shipped on every 1.0 platform.

# Design Decisions

- **The app is called My Music Library, with the bundle identifier `com.sydpolk.MyMusicLibrary`.** The name says these are the user's own files. The identifier is permanent, because changing it would cut the app off from its own library and settings.
- **Mac app first, with iOS-ready code.** The Mac gets to daily use soonest, and building the shared code for iOS from the start shows up anything that does not compile there. Its tests run only on the Mac until there is an iOS app target, and then on simulators too. The shared code is `MusicCore`, a framework in the project. It uses no SwiftUI, UIKit or AppKit, so its tests need no app.
- **Apple TV waits for 2.0, with no tvOS work before then.** Apple TV needs streaming to reach the music, and that is in 2.0.
- **macOS 27.0 and iOS 27.0 or later, with no support for any 26 system.** A new app has no users on older systems, so there is no 26 to test and no fallbacks to write.
- **Apple silicon only, with no support for Intel Macs.** There is one Mac version to build, test and release.
- **BSD 3-Clause license.** It matches MarkdownPreviewApp, Adventurers and Photos-Go-Round.
- **Swift 6 language mode and complete strict concurrency everywhere, with Main Actor by default in the app but not in the shared code.** The interface stays simple, and shared playback and tag code is not tied to the main thread.
- **Two playback engines, `AVPlayer` and `AVAudioEngine`, starting with `AVPlayer`.** Both stay in the app for a long time, until Syd is forced to choose. Some file formats, playback scenarios or platforms may work better in one than the other, and the player should account for that.
- **The app buffers files on network drives itself.** `AVPlayer` takes a network drive for a local one, and plays silence when it falls behind. The app reads the file straight through into a temporary file, and starts on the next track once it has all of this one. The bytes come through `ByteSource`, which the `AVAudioEngine` engine can use too.
- **Every deliverable ends with a working app.** Each one evolves toward the shipping project, and none is only groundwork.
- **Local files only in 1.0.** Streaming from a personal server is 2.0.
- **No DRM-protected music.** That includes every `.m4p` file. The app does not try to play it, and the notes for the user say so.
- **No file format conversions.** Files are played as they are.
- **The library is a collection of sources.** There are three kinds: the app's own library, file system sources, and, from 2.0, streams from another My Music Library. Music can then be used wherever it is.
- **The app changes only the files in its own library.** Files in any other source are left alone, and edits to their tags are kept in the database.
- **Leaving files in place comes before the app's own library.** Both are in 1.0; leaving them alone is simpler, and changes nothing on disk.
- **The app's own library comes before tag editing.** It holds the only files that tag editing may change.
- **Credits live in the database as well as the files.** The database can hold them even where a file cannot, or may not be changed.
- **No Core Data, and so no SwiftData, which is built on it.** The 2.0 streaming server will not run on an Apple system, so the library database has to be one that other systems can use.
- **SQLite, used directly.** It comes with Apple's systems, so it adds no dependency, and its file and its SQL work on the systems a streaming server might run on.
- **Opening a file again adds it again.** A file that is already in the library, or is in a folder that overlaps one already opened, becomes another track, with its own rating and play count.
- **Removing a track.** If the track is in the app's own library, its file is moved to the Trash. If it is in another source, its file is not touched. The app asks first.
- **The database supports migrations.** Its structure will change as features arrive, and ratings, playlists and credits have to survive each change.
- **No third-party dependencies.** Syd's rule for all his projects.
- **Release machinery comes first.** Syd's rule for every new app, so the first commit already versions.

# Background

- The features come from `Initial Sketch.md`, and the design of the library from `Music Library Notes.md`.
- Version 0.1 is released. It is a Mac app that plays one file at a time, with `AVPlayer`.
- The release machinery is adapted from `MarkdownPreviewApp`.
- `music-library-tools` holds Syd's work in 2026 to recover the files that Music lost and to catch it losing more: a nightly check of the disk against Music's database, and an audio-only hash of every file, which retagging does not change.

# Detailed discussions

Each deliverable's open questions are asked, one at a time, before that deliverable starts. Risks are listed with the feature that carries them.

## Across all deliverables

Open questions:

- Which deliverable brings the first iPhone and iPad app.
- Whether an iPhone and iPad app that plays files is worth building at all. The music has to get onto the phone somehow: copied to it, in iCloud Drive, or through something like Dropbox. Apple Music already streams one's own tracks through iTunes Match. Two things to weigh: whether iTunes Match covers FLAC files and lossless playback, which has to be checked, and whether an iOS app would earn its keep as a client for the streaming server. For that, the iPhone would have to be on a VPN, since the server is not going on the general internet. The benefits would be FLAC playback, and avoiding the demonstrated instability of the Apple Music library, which is the entire point of this project.
- Which deliverable brings `AVAudioEngine`.
- How the player picks an engine: by rules for format, scenario and platform, by a setting, or both.

Risks:

- **Two engines to keep equal.** Every playback feature has to be built and tested on both, for each format and platform. One set of tests, run against either engine, keeps their behavior the same.
- **Changing engines in the middle of a queue.** If neighboring tracks use different engines, there may be a gap or a change in volume between them, and AirPlay may have to reconnect. This has to be measured.
- **An interface shaped by one engine.** `AVPlayer` handles files, queues and AirPlay with little code. `AVAudioEngine` gives precise control over joins between tracks, but needs more code, and its AirPlay 2 behavior has to be checked. An interface designed only around `AVPlayer` may not fit `AVAudioEngine`, so it has to describe what the player does, not how `AVPlayer` does it.
- **Audio callbacks on other threads.** Apple's audio frameworks can call back off the main thread, and handling that wrongly under Swift 6 can crash the app. Callbacks need tests that exercise them.
- **iOS problems that only an app shows.** Building the shared code for iOS does not show how it behaves there, file access and background audio above all. Those wait for a real iOS app, and the longer that takes, the later a design that does not suit iOS is found.

## 2. Library

The library is made of sources. File system sources are to be handled in a similar way to how `photos-go-round` handles them, so its code is worth reading before this deliverable starts. The app's own library and streams are sources too, so the database has to have room for them from the start.

The tests make their own sample files, silent and with made-up tags, including MP3s built byte by byte, because macOS cannot encode them. The app is also checked against Syd's own library, reading only.

Open questions:

- Which cloud services let the app remove a download. This has to be confirmed.
- Whether search hides the tracks that do not match, and if so, whether playback skips them too.
- Whether MarkdownPreview's other two search keys apply: Return for the next match, and Command-E to search for the selection.

Risks:

- **Uneven tag support.** MP3 uses ID3, FLAC uses Vorbis comments, and AAC and Apple Lossless in MP4 files use iTunes-style metadata. WAV has no single convention. AVFoundation may not expose every field for every format, so each needs a test, and some may need a parser of our own.
- **Folder access.** A sandboxed Mac app keeps access to a chosen folder between launches only through a security-scoped bookmark. iOS restricts the app to its own container and to what the user picks.
- **Size.** Reading tags from a large library takes time and must not block the interface.
- **Recognizing a track again.** If a file is moved, renamed or retagged, its path is not enough to match it to its database record. Ratings and playlists hang off that record, so a wrong match loses them. This decision is hard to change later.
- **Missing versus unavailable.** A disconnected drive must not make its whole contents look deleted.
- **Migrations are ours to write.** Core Data and SwiftData would have handled simple ones. Written as plain SQL, they could also be used by the server.
- **Schema changes.** From here on there is real data to preserve, so each change needs a tested migration.
- **Scale.** Behavior should be measured at the size of Syd's own library.

## 3. Queue

The queue is to be an interface element in its own right, so its design comes first. These ideas came up while planning a simple list, and are there to choose from:

- A track leaves the queue once it has played to its end.
- After the last track, playback goes back to the top.
- Each track picks up where playback left off in it.

Open questions:

- Whether "speed up-down" means playback rate, or fast-forward and rewind.
- What shuffle does to tracks added after it is turned on.

Risks:

- **The built-in keys go to one app at a time.** macOS decides which app is "now playing", so Music.app or a browser tab could get the key press instead. This has to be tested with those running.
- **Space also types a space.** It must not pause the music while the user is typing in a search field or editing a tag.
- **AirPlay 2.** It has to be tested on real speakers, which automated tests cannot do.
- **Gaps between tracks.** Live and continuous albums show them up. The sketch does not ask for gapless playback, and it is much easier to plan for here than to add later.
- **iOS background playback.** This needs an audio session, a background mode, and correct handling of interruptions such as phone calls.

## 4. Browsing

Open questions:

- The main views, and how they are arranged on Mac, iPad and iPhone.
- How compilations, and tracks without an album artist, are grouped.

Risks:

- **Albums are inferred.** Files carry track tags, not album records. Inconsistent tags split one album into several, or merge two.
- **Artwork memory use.** Full-size embedded art for a long scrolling list is expensive, so thumbnails need a cache.

## 5. Playlists and ratings

Open questions:

- Whether ratings are also written to the files.
- Whether half stars are wanted.
- Whether playlists can be imported and exported.

Risks:

- **Ratings are not standard across formats.** ID3 has a rating frame that players scale differently, and the other formats rely on convention. The database should be the authority.
- **Ratings stay on one device.** The sketch has no sync in 1.0, so a rating made on the iPhone would not reach the Mac.

## 6. Smart playlists

Open questions:

- Which fields and conditions the rules support, and whether rules can nest.
- Whether results update while the playlist is playing.

Risks:

- **Rules shape the database.** Fields such as play count and last played exist only if they have been recorded, and recording cannot be backdated. Deciding on them during the library deliverable avoids missing history.

## 7. The app's own library

The app's own library is a folder, `~/Music/My Music Library`. The user picks files or folders, and the app clones them if they are on the same volume, or copies them if they are not. It is kept organized in something like the way Music.app does it, but sorted by the first of these that is not blank:

1. Sort key
2. Album artist
3. Artist

For compilations, the artist is ignored. A compilation with neither a sort key nor an album artist goes in "Unknown Compilation Tracks".

Importing from an Apple Music library is to have a document of its own.

Open questions:

- How folders and files are named below that first level.
- Where a track goes that is not on a compilation and has none of the three.
- Whether files are moved when their tags change.
- What removing a track from the library does to its file.
- What comes across from an Apple Music library: ratings, playlists and play counts, or only the files.

Risks:

- **Reaching the Music folder.** The app runs in a sandbox, which does not let it write to `~/Music` by default. It needs either an entitlement for the Music folder or the user's permission, and which one works has to be tested.
- **iPhone and iPad have no `~/Music`.** The app's own library has to be somewhere else there.
- **Protected files.** An Apple Music library can hold downloads from the subscription, which only Apple's apps can play. An import has to recognize them and say that they were skipped.
- **Disk space.** A full copy doubles the space the music uses, although APFS clones avoid that on the same volume.
- **Interrupted copies.** The library must never point to a half-copied file.
- **Name collisions.** Two tracks can produce the same name, and some characters in titles are not safe in file names.

## 8. Tag editing

An edit always goes in the database. It also goes in the file if the track is in the app's own library and the file can be changed. Files in other sources are never changed.

Open questions:

- Which credits are supported, and whether each musician's instrument is recorded.
- Whether album art goes in each file, in the folder, or only in the database.

Risks:

- **This is the deliverable that can damage music files.** Only the app's own library is at risk, but the user may have deleted the originals after importing them. Apple's frameworks read tags, but are not known to rewrite them in place for MP3 or FLAC; that is to be confirmed. Without a third-party library, writers for each format are ours to build. Each write should go to a new file, be verified, and only then replace the original, with the audio data shown to be unchanged.
- **The database and the file can disagree.** In every source but the app's own, an edited track's file still holds the old tags. Scanning the file again must not undo the edit.
- **Credits have no common form.** ID3 and Vorbis comments have conventions for performers and producers; MP4 has less. Other apps may not show what this one writes.

## 9. Release 1.0

Open questions:

- How the iPhone and iPad app is distributed. The release machinery produces a Mac DMG, which does not cover iOS.
- How music reaches an iPhone or iPad. This must be settled before the first iOS deliverable, wherever that falls.

# References

- `Initial Sketch.md`
- `Music Library Notes.md`: the design of the library
- `photos-go-round`: the reference for handling file system sources
- `TODO.md`: what comes after 1.0
- `MarkdownPreviewApp`: the reference for the release machinery
- `music-library-tools` (`~/dev/github/sydvicious/music-library-tools`): the tools that check and recover the Apple Music library
