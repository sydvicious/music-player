<!-- Copyright @2026 Syd Polk. All Rights Reserved -->
<!-- SPDX-License-Identifier: BSD-3-Clause -->

# TODO

This document tracks work planned for after version 1.0, and work for 1.0 that is not yet in a deliverable. The rest of version 1.0 is planned in `music-player-1.0-plan.md`.

## Version 1.0

- Metadata lookup
  - **Risk: wrong matches.** The same recording can appear on many releases, so a lookup can return the wrong album, year or art. Results should be shown for approval before they replace any tags.
  - **Risk: depending on an online service.** Its terms, limits and coverage are outside our control, and a large library may take a long time to look up.
  - **Risk: privacy.** A lookup tells the service what is in the library.

- Export the library's entries as JSON, or as XML that matches Apple's
  - **Risk: matching Apple's XML.** Apple may not document it in full, so it would have to be checked against a file that Music.app exported.

- A better way to tell the user which files could not be added or played, and why. For now they are only logged.
  - Perhaps a `Show Log` menu item that shows the last 24 hours of the log
    - **Risk: reading the system's log.** A sandboxed app may be able to read back only what it has logged since it was launched. Showing 24 hours may need a log file of the app's own.

- A context menu for missing files and unplayable ones. One of its items removes the file from the library.

- Cloud providers: download files just to read their metadata only where we know we can remove the downloads afterwards
  - Right now, that is iCloud.
  - For the others, for now, just download the file for playback, and then fill in the metadata.
  - Offer a download option, though.
  - If there is an SDK we can use, for Dropbox for instance, maybe add that later.

## Version 2.0 - streaming from personal server

- Streaming server
  - It will not run on an Apple OS, and will not be written in Swift, to avoid the risk of using Swift on Linux.
  - **Risk: code written twice.** The apps' Swift code for reading tags and applying smart playlist rules cannot be reused on the server, so the two could disagree. A shared set of test files and expected results would show where they do.
- `Add My Music Library stream`: use another My Music Library's stream as a source in the library
- Web Player
- Apple TV app
  - Support playing from iCloud Drive
    - **Risk: tvOS may not allow it.** Apple's Technical Q&A QA1935 says iCloud Drive is not available on tvOS, and suggests CloudKit instead. It is an old document, so this needs a test on a real Apple TV. With CloudKit, the Mac or iPhone app would have to upload the music, and it would count against the user's iCloud storage.
  - **Risk: Apple TV has little room for local files.** tvOS has no Files app to pick music from, and the system can delete what an app stores there when space runs short. A player for files local to the device does not fit it well without a way to stream them, which is why it waits for 2.0.

## Other features that could be added

- Play files or folders without adding them to the library, by adding them to the queue
  - This enables playing CDs directly. macOS shows an audio CD as a disk of `.aiff` files, so CDs need AIFF playback, below.
  - **Risk: no library record.** Ratings, playlists and missing-file checks depend on one, so there has to be a clear rule for what can be done with these tracks.
  - **Risk: remembering the queue.** To bring these files back after quitting, the app has to save permission to reach each file or folder.
  - **Risk: CD track names.** Audio CDs usually do not carry names in a form the app can read. Naming them would rely on metadata lookup, above.
  - **Risk: CD drives.** They are slow to start and to jump around, and a disc can be ejected while it plays. This needs testing with a real drive and disc, on the Mac only.
- Export the library, copying files from all of the sources
  - **Justifications:** backups, setting up new machines, migrating to them, and so on.
- Full support, as best we can, for Music.app's version of the music library
  - It should be treated more like a cloud service.
- Use Music.app to download tracks, both to read their tags and to play them
  - When we are done with a file, remove the download, if it was downloaded for this.
  - **Downside:** Music.app has to be running.
- Move the text size setting to the app's preferences, and take out its menu commands and command keys
- The player can be on any edge of the window
  - It needs a layout that makes sense vertically, which is also nice for iPhone Duo.
  - On the Mac, it can also be a detachable window.
- A bigger square panel (400 pixels?) on the leading side, for the now playing track
  - It shows the artwork, or a list of the track's metadata if there is no artwork.
- Watch extensions
- Investigate a LaunchAgent whose job it is to refresh the library
- Play .AIFF files
- Show the album artwork in the background somewhere during playback, and cycle through all artwork files for the track
  - **Risk: finding all the artwork.** A track can have several pictures inside the file, and more as image files in its folder. A folder that holds more than one album makes it unclear which images belong to the track.
  - **Risk: readable text.** Words and controls over changing pictures need enough contrast on every one of them.
  - **Risk: motion.** The cycling should respect the system's Reduce Motion setting.
- Video playback
- Dolby Atmos
- If there are multiple versions of the same track in different formats, play the best version available, no matter which one is selected
  - This probably should be an app preference.
- Flag possible duplicate tracks and skip them when shuffling
  - Some kind of interface for noticing/management
- Use the device's Foundation models to transcribe lyrics, since we don't have access to Apple's set
- An interface for managing sources
- Handle unmounted volumes better
  - Tracks stay marked "Unavailable" for up to 10 minutes after their drive is connected again, and playback and the queue skip them until then.
- "Up Next" or "Add to queue" should not change the automatic queue unless it is empty.
- Show that something is happening while "Reconnect" connects a drive.
- A general progress indicator, probably.
- When "Play Next" or "Add to Queue" is invoked with nothing currently playing, it should start playing.
- Replace the system alert that asks whether to connect a drive with the app's own sheet, which looks much the same, with a ring in the Skip button that empties over the 30 seconds.
- A command to stop playback after the current track finishes, which leaves the queue alone.
