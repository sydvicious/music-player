<!-- Copyright @2026 Syd Polk. All Rights Reserved -->
<!-- SPDX-License-Identifier: BSD-3-Clause -->

# Summary

A music player for macOS, iOS and iPadOS, and for tvOS (Apple TV) from 2.0, that plays and organizes the music files on the device it runs on. It is built in small deliverables, each of which ends with an app that works.

# Rationale

Music.app mixes Apple Music with personal files, matches tracks and uploads the rest, but it has become unreliable with Syd's library. This player is built around that library instead: his files, his tags, his playlists. Building it incrementally puts something usable in his hands from the first deliverable, and lets each one be shaped by using the one before.

# Phases

- *1. Skeleton* — A Mac app that opens one music file and plays it, in a repo that can already version and release.
  - Release machinery: version config, changelog, bump, release test and release scripts, `Release DMG` target.
  - License file, and a copyright and license header on each source file.
  - Open a file; play and pause it with `AVPlayer`, behind an interface that a second engine can also fit.
  - A small player window: file name, play/pause button, elapsed and total time, and a position slider. The music follows the slider as it is dragged.
  - Open files from the File menu, or by dragging them onto the window. If several are dropped, the first one that can be opened plays, and the rest are ignored. A file starts playing as soon as it opens. For now, the file chooser also opens when the app launches.
  - Say in words whether the file is playing or paused. An error in opening or playing a file is shown in a modal alert. After an error in opening, the file that was in the player stays; after an error in playing, the window says "No file playing". For now, the file chooser opens after the alert if the file in the player is paused or there is none; if one is playing, it just keeps playing.
  - Shared code built and tested for iOS as well as the Mac.
- *2. Folder* — Choose a folder, see its tracks, and play any of them.
  - The folder is the first file system source, one of the kinds of source that the library is made of.
  - Read existing tags: artist, album artist, title, album and so on.
  - Play MP3, FLAC, AAC, WAV and Apple Lossless, in stereo.
- *3. Queue* — Play a list of tracks, with the standard controls.
  - Track begin, next track, previous track, speed up/down.
  - Volume control.
  - Standard keyboard commands, following Music.app: Space to play or pause, Command-Right and Command-Left for next and previous, Command-Up and Command-Down for volume.
  - The keyboard's built-in play/pause, next and previous keys, through Apple's Now Playing system.
  - Add tracks to the queue; shuffle; loop a track.
  - AirPlay 2.
- *4. Library* — The app remembers its tracks between launches.
  - The library is a collection of sources, and every track belongs to one.
  - Add music files from wherever they are, as file system sources: on the device's own drive, an external drive or a cloud drive.
  - Library database, with files left where they are.
  - Database migrations, from the first version of the database.
  - Find missing files, and notify about them.
- *5. Browsing* — Find music by album and artist, and see album art.
  - A column that shows which source each track is from.
- *6. Playlists and ratings* — Make playlists, and rate tracks from one to five stars.
  - Add playlists to the queue; loop an entire playlist.
- *7. Smart playlists* — Playlists that fill themselves from rules.
- *8. The app's own library* — Import music into `~/Music/My Music Library`, which the app keeps organized.
  - `Import to My Music Library`: choose files or folders, which are cloned if they are on the same volume, and copied if not.
  - Import from an Apple Music library.
  - Sort by the first of these that is not blank: sort key, album artist, artist.
- *9. Tag editing* — Edit tags, credits and album art in the app.
  - In the app's own library, an edit changes the file if possible, and the database. In any other source, it changes only the database.
  - New tags for credits (musicians, producers, etc.).
  - User can set album art.
- *10. Release 1.0* — Everything above, finished and shipped on every 1.0 platform.

# Design Decisions

- **The app is called My Music Library, with the bundle identifier `com.sydpolk.MyMusicLibrary`.** The name says these are the user's own files. The identifier is permanent, because changing it would cut the app off from its own library and settings.
- **Mac app first, with iOS-ready code.** The Mac gets to daily use soonest, and building and testing the shared code for iOS from the start shows up anything that does not work there.
- **Apple TV waits for 2.0, with no tvOS work before then.** Apple TV needs streaming to reach the music, and that is in 2.0.
- **macOS 27.0 and iOS 27.0 or later, with no support for any 26 system.** A new app has no users on older systems, so there is no 26 to test and no fallbacks to write.
- **Apple silicon only, with no support for Intel Macs.** There is one Mac version to build, test and release.
- **BSD 3-Clause license.** It matches MarkdownPreviewApp, Adventurers and Photos-Go-Round.
- **Swift 6 language mode and complete strict concurrency everywhere, with Main Actor by default in the app but not in the shared code.** The interface stays simple, and shared playback and tag code is not tied to the main thread.
- **Two playback engines, `AVPlayer` and `AVAudioEngine`, starting with `AVPlayer`.** Both stay in the app for a long time, until Syd is forced to choose. Some file formats, playback scenarios or platforms may work better in one than the other, and the player should account for that.
- **Every deliverable ends with a working app.** Each one evolves toward the shipping project, and none is only groundwork.
- **Local files only in 1.0.** Streaming from a personal server is 2.0.
- **No file format conversions.** Files are played as they are.
- **The library is a collection of sources.** There are three kinds: the app's own library, file system sources, and, from 2.0, streams from another My Music Library. Music can then be used wherever it is.
- **The app changes only the files in its own library.** Files in any other source are left alone, and edits to their tags are kept in the database.
- **Leaving files in place comes before the app's own library.** Both are in 1.0; leaving them alone is simpler, and changes nothing on disk.
- **The app's own library comes before tag editing.** It holds the only files that tag editing may change.
- **Credits live in the database as well as the files.** The database can hold them even where a file cannot, or may not be changed.
- **No Core Data, and so no SwiftData, which is built on it.** The 2.0 streaming server will not run on an Apple system, so the library database has to be one that other systems can use.
- **The database supports migrations.** Its structure will change as features arrive, and ratings, playlists and credits have to survive each change.
- **No third-party dependencies.** Syd's rule for all his projects.
- **Release machinery comes first.** Syd's rule for every new app, so the first commit already versions.

# Background

- The features come from `Initial Sketch.md`, and the design of the library from `Music Library Notes.md`.
- The repo holds only a README and the sketch.
- The release machinery is adapted from `MarkdownPreviewApp`.

# Detailed discussions

Each deliverable's open questions are asked, one at a time, before that deliverable starts. Risks are listed with the feature that carries them.

## Across all deliverables

Open questions:

- Which deliverable brings the first iPhone and iPad app.
- Which deliverable brings `AVAudioEngine`.
- How the player picks an engine: by rules for format, scenario and platform, by a setting, or both.

Risks:

- **Two engines to keep equal.** Every playback feature has to be built and tested on both, for each format and platform. One set of tests, run against either engine, keeps their behavior the same.
- **Changing engines in the middle of a queue.** If neighboring tracks use different engines, there may be a gap or a change in volume between them, and AirPlay may have to reconnect. This has to be measured.
- **iOS problems that only an app shows.** Building and testing the shared code for iOS does not exercise file access or background audio. Those wait for a real iOS app, and the longer that takes, the later a design that does not suit iOS is found.

## 1. Skeleton

The smallest thing worth calling a music player. Opening a file exercises the sandbox, playback and the release pipeline with very little code.

The window stays small because the track list in deliverable 2 will change it.

Risks:

- **An interface shaped by one engine.** `AVPlayer` handles files, queues and AirPlay with little code. `AVAudioEngine` gives precise control over joins between tracks, but needs more code, and its AirPlay 2 behavior has to be checked. An interface designed only around `AVPlayer` may not fit `AVAudioEngine`, so it has to describe what the player does, not how `AVPlayer` does it.
- **Audio callbacks on other threads.** Apple's audio frameworks can call back off the main thread, and handling that wrongly under Swift 6 can crash the app. Callbacks need tests that exercise them.
- **Release scripts are adapted, not shared.** The reference tests more platforms and architectures than this app may need at first, so its list of runs has to be cut to the Mac app, and the shared code on iOS.

## 2. Folder

Reads a folder directly, with no database, so that tag reading and format support are proven against real files first.

Open questions:

- Which tags are shown at first.
- Whether subfolders are included.
- What sample files the tests use. They must be files that can be committed to the repo.

Risks:

- **Uneven tag support.** MP3 uses ID3, FLAC uses Vorbis comments, and AAC and Apple Lossless in MP4 files use iTunes-style metadata. WAV has no single convention. AVFoundation may not expose every field for every format, so each needs a test, and some may need a parser of our own.
- **Folder access.** A sandboxed Mac app keeps access to a chosen folder between launches only through a security-scoped bookmark. iOS restricts the app to its own container and to what the user picks.
- **Size.** Reading tags from a large library takes time and must not block the interface.

## 3. Queue

Open questions:

- Whether "speed up-down" means playback rate, or fast-forward and rewind.
- Whether the queue survives quitting.
- What shuffle does to tracks added after it is turned on.

Risks:

- **The built-in keys go to one app at a time.** macOS decides which app is "now playing", so Music.app or a browser tab could get the key press instead. This has to be tested with those running.
- **Space also types a space.** It must not pause the music while the user is typing in a search field or editing a tag.
- **AirPlay 2.** It has to be tested on real speakers, which automated tests cannot do.
- **Gaps between tracks.** Live and continuous albums show them up. The sketch does not ask for gapless playback, and it is much easier to plan for here than to add later.
- **iOS background playback.** This needs an audio session, a background mode, and correct handling of interruptions such as phone calls.

## 4. Library

The library is made of sources. File system sources are to be handled in a similar way to how `photos-go-round` handles them, so its code is worth reading before this deliverable starts. The app's own library and streams are sources too, so the database has to have room for them from the start.

Open questions:

- Which database to use, now that Core Data and SwiftData are ruled out. SQLite used directly is the leading candidate: it comes with Apple's systems, so it adds no dependency, and it works on other systems and from other languages.
- How the user is notified of missing files.
- Whether the app watches folders for changes, or scans when asked.

Risks:

- **Recognizing a track again.** If a file is moved, renamed or retagged, its path is not enough to match it to its database record. Ratings and playlists hang off that record, so a wrong match loses them. This decision is hard to change later.
- **The same file in two sources.** A file can be added where it is and also imported, or be inside two added folders. The library needs a rule for whether that is one track or two.
- **Missing versus unavailable.** A disconnected drive must not make its whole contents look deleted.
- **Migrations are ours to write.** Core Data and SwiftData would have handled simple ones. Written as plain SQL, they could also be used by the server.
- **Schema changes.** From here on there is real data to preserve, so each change needs a tested migration.
- **Scale.** Behavior should be measured at the size of Syd's own library.

## 5. Browsing

Open questions:

- The main views, and how they are arranged on Mac, iPad and iPhone.
- How compilations, and tracks without an album artist, are grouped.

Risks:

- **Albums are inferred.** Files carry track tags, not album records. Inconsistent tags split one album into several, or merge two.
- **Artwork memory use.** Full-size embedded art for a long scrolling list is expensive, so thumbnails need a cache.

## 6. Playlists and ratings

Open questions:

- Whether ratings are also written to the files.
- Whether half stars are wanted.
- Whether playlists can be imported and exported.

Risks:

- **Ratings are not standard across formats.** ID3 has a rating frame that players scale differently, and the other formats rely on convention. The database should be the authority.
- **Ratings stay on one device.** The sketch has no sync in 1.0, so a rating made on the iPhone would not reach the Mac.

## 7. Smart playlists

Open questions:

- Which fields and conditions the rules support, and whether rules can nest.
- Whether results update while the playlist is playing.

Risks:

- **Rules shape the database.** Fields such as play count and last played exist only if they have been recorded, and recording cannot be backdated. Deciding on them during the library deliverable avoids missing history.

## 8. The app's own library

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

## 9. Tag editing

An edit always goes in the database. It also goes in the file if the track is in the app's own library and the file can be changed. Files in other sources are never changed.

Open questions:

- Which credits are supported, and whether each musician's instrument is recorded.
- Whether album art goes in each file, in the folder, or only in the database.

Risks:

- **This is the deliverable that can damage music files.** Only the app's own library is at risk, but the user may have deleted the originals after importing them. Apple's frameworks read tags, but are not known to rewrite them in place for MP3 or FLAC; that is to be confirmed. Without a third-party library, writers for each format are ours to build. Each write should go to a new file, be verified, and only then replace the original, with the audio data shown to be unchanged.
- **The database and the file can disagree.** In every source but the app's own, an edited track's file still holds the old tags. Scanning the file again must not undo the edit.
- **Credits have no common form.** ID3 and Vorbis comments have conventions for performers and producers; MP4 has less. Other apps may not show what this one writes.

## 10. Release 1.0

Open questions:

- How the iPhone and iPad app is distributed. The release machinery produces a Mac DMG, which does not cover iOS.
- How music reaches an iPhone or iPad. This must be settled before the first iOS deliverable, wherever that falls.

# References

- `Initial Sketch.md`
- `Music Library Notes.md`: the design of the library
- `photos-go-round`: the reference for handling file system sources
- `TODO.md`: what comes after 1.0
- `MarkdownPreviewApp`: the reference for the release machinery
