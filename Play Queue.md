# Play Queue

The heart of the app is not the library list (which will not be readily visible on iOS anyway),
it's the Play Queue.

## Structure

There are two pieces:

* Tracks you have explicitly queued up
** Selecting anything and saying "Play Next"
** Selecting files to play and not add to the library
** The list is an explicit list of tracks, and there will be drag handles to move the tracks
up and down. There will be options to move tracks to the top of bottom of this list.
** When whatever playing is done, and another track needs to be played, the top of this list
will be played and it will be removed from this list.
** When the last track in this list is played, the next track will be from the automatic section.

* The automatic playing
** Selecting a playlist or search result or entire library and just hitting "Play" or "Shuffle"
** Can loop the entire list or a track.
** When looping, this will take tracks in the sort order of how they are displayed in the library. Changing
the sort order will reset the queue to the 20 tracks in the list after what is playing or the first
20 in the list if something else is currently playing.
** THIS WILL ONLY DISPLAY THE FIRST 20 TRACKS.
*** When shuffled, shuffling the entire list makes no sense. This is based on learnings from the
shuffle in photos-go-round.
*** When you add or delete files from the playlist/source that this is from, the list can adapt
** Changing which list you are playing will NOT stop what is currently playing, but it will 
replace the 20 tracks in the play queue.

* You can go to previous tracks all the way back to the first track you played. All of those tracks will
be place in the explictly queued up section so that the automatic playing does not get confused.

