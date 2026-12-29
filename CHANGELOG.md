<!-- Copyright @2026 Syd Polk. All Rights Reserved -->
<!-- SPDX-License-Identifier: BSD-3-Clause -->

# Changelog

## 0.3

- (macOS) The app has an icon: the first bassoon note of *The Rite of Spring*. It follows the system's light, dark, tinted and clear icon styles.
- (macOS) A play queue, in a panel at the right of the window. Under "Up Next" are the tracks that were queued by hand, which play first, from the top, and leave the queue as they play. Under "Then, from the Library" are the next 20 tracks that follow in the library, in the order that it is sorted in, which play once the others have. View > Hide Queue hides the panel, and dragging its edge makes it wider or narrower.
- (macOS) Play Next puts tracks at the top of the queue, and Add to Queue at the bottom. Both are in the menu that a right-click on tracks opens. Dragging tracks from the library to the queue is the same as Play Next. If nothing is playing, queuing tracks starts playback. Queued tracks can be dragged to another place, moved to the top or the bottom, and removed.
- (macOS) Double-clicking a track plays it now, in place of whatever is playing, and does not change the queue: when the track ends, the queue goes on from its top. Only when the queue is completely empty does a double-click fill it, with the tracks that follow that one in the library. Double-clicking a track under "Up Next" plays it now, and the others stay.
- (macOS) Clear, at the top of the queue, empties both of its sections. The track that is playing carries on, and playback stops when it ends. The queue stays empty until tracks are queued, or a double-click or Play Now fills it again.
- (macOS) Play, next to Clear, plays the queue from its top in place of whatever is playing.
- (macOS) When a track ends and nothing follows it, nothing is playing any more: the playback panel says so, and no longer shows the track that ended. Play then plays the tracks that are selected in the library, as Play Now does. With none selected, it plays the queue from its top, or the library from its top if the queue is empty.
- (macOS) Play Now, in the menu that a right-click on tracks opens, in the library and in the queue, takes the place of Play. It plays the first of the selected tracks as a double-click would, and puts the rest at the top of "Up Next". A double-click or Return with several tracks selected does the same. When that fills an empty queue, the tracks that follow in the library come after, without the ones that were selected.
- (macOS) Previous goes back through the tracks that have played, to the first of them, and no longer to the track above in the list. A track that is left that way is next in the queue again.
- (macOS) The number at the right of the timeline is the time that is left, counting down, and no longer the length of the track.
- (macOS) Fixed: a track on a network drive could go silent, stop, or give way to the next track partway through. The app handed the system's player a whole file at once, and now hands it over a piece at a time.
- (macOS) A track that is marked "Unavailable", "Missing" or "Unplayable" keeps its place in the queue, with its mark, in both sections. It is tried when its turn comes, and plays if it works by then. If it does not, nothing is said: it leaves "Up Next" if it was queued by hand, and is passed over otherwise. When a drive turns out not to be connected, the rest of its tracks are passed over without being tried, until the next check finds the drive.
- (macOS) A drive on a network that is not connected is connected only when one of its tracks has to be played, and only if you say so. An alert asks, and what was playing stops while it is up. With no answer in 30 seconds it goes away, as if the answer were Skip, and the queue goes on with the next track that can be played. The Skip button counts the seconds down. After Skip, or if the drive cannot be connected, the drive's tracks are passed over as their turns come, until the drive is found connected. The alert asks again after 24 hours, after the app is launched again, or when you choose one of the drive's tracks yourself. Without a network there is no alert, and nor is there for a drive that has to be plugged in.
- (macOS) Reconnect, in the menu that a right-click on a marked track opens, in the library and in the queue. It asks macOS to connect the track's drive, which may show a window of its own, and then checks the drive's tracks. If the drive cannot be connected, an alert says why.
- (macOS) When a drive is connected again, the tags of its tracks that could not be read while it was away are read.
- (macOS) Fixed: Space did nothing while the track list had the keyboard, as it does after rows are selected in it. It plays and pauses there too now.
- (macOS) The queue is remembered. At launch it is as it was left, with the track that was playing paused at the same place. How the library is sorted is remembered too.
- A library that this version has opened cannot be opened by 0.2 or older.

## 0.2

- (macOS) Open several music files and folders at once, with or without subfolders. They are added to a library, which the app remembers and shows when it launches. If the library was empty, they start playing. Files and folders can also be dragged onto the window, and the music files stay where they are. Files protected by DRM (`.m4p`) are left out.
- (macOS) Double-click a track to play it, and the ones after it follow. While a track plays, the next one is made ready, so that playback goes straight on to it. If a track cannot be opened, or fails partway through, an alert says why, and the next one that can be opened plays. A file on a cloud drive that is not on the Mac yet is downloaded before it plays, while the track before it is playing if there is one.
- (macOS) A playback panel in the window's title bar has buttons for the previous track, play and pause, and the next track, a volume slider, and the title, artist and album of what is playing, with the composer if its genre is Classical. A line that is too long to fit scrolls slowly. Previous goes back to the start of the track, or to the track before it in the first 3 seconds. The volume is the app's own, and is remembered.
- (macOS) A Controls menu, with keys that follow Music.app: Space to play and pause, `Command-Right` and `Command-Left` for the next and previous tracks, and `Command-Up` and `Command-Down` for the volume.
- (macOS) Change the size of the text in the window with View > Make Text Bigger, Make Text Smaller and Actual Size, or `Command-+`, `Command--` and `Command-0`. The size is remembered.
- (macOS) A track on a network drive is read ahead while it plays, so that a slow connection leaves no silent gaps. If the music has to wait for the drive, the app says "Buffering", and then goes on from the same place.
- (macOS) See each track's title, artist, album, track number, time, album artist, year, genre and format, read from the tags in its file. Tracks are listed by folder, then by disc and track number. Click a column heading to sort by it, and playback follows that order. View > Sort by Folder goes back, and View > Columns hides and shows columns. A file that is only in the cloud shows its file name until it is downloaded to play.
- (macOS) View > Now Playing (`Command-L`) selects the track that is playing or paused, and scrolls the list to it if it is not in sight. The list does the same for each track as it starts, unless you are scrolling it yourself, or have selected something else.
- (macOS) The library keeps up with its folders. New files are added, changed files have their tags read again, and a track follows its file if that is renamed or moved within its folder. Everything is checked at launch, and then local drives every minute and the others every 10 minutes.
- (macOS) The Status column says when a track is "Missing", because its file is gone, "Unplayable", or "Unavailable", because its drive is not connected or its file cannot be downloaded. Playback skips these tracks. At launch, the app says how many are missing or unplayable, and asks whether to remove them.
- (macOS) Remove the selected tracks from the library with Delete or the shortcut menu. Their files are not touched, and the tracks stay removed until their folder is opened again.
- `Scripts/measure-library.sh`, which measures how fast the app reads and sorts a folder of music, and counts the tracks that have each tag.

## 0.1

- (macOS) Open a music file by dragging it onto the window. If several are dropped, the first one that can be opened plays.
- (macOS) See the elapsed and total time, and drag a slider to move through the file. The music follows the slider as you drag.
- (macOS) Open a music file with File > Open (`Command-O`), which starts playing it, and pause and play it. The app also asks for a file when it launches. The window shows the file's name and says in words whether it is playing or paused. If a file cannot be opened, an alert says why, and the file that was open before stays. If a file cannot go on playing, an alert says why, and the window then says that no file is playing. After the alert, the app asks for another file, unless one is playing.
- `MusicCore`, the code shared by every platform, built and tested for macOS and iOS.
- Versioning and releases: `Version.xcconfig`, `Scripts/bump-version.sh`, `Scripts/run-tests-release.sh`, and `Scripts/release-build.sh` with its `Release DMG` target.
