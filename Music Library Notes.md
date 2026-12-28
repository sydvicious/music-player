# Music Library Notes

The music library is a collection of sources. There are three types of source:

* The app's own music library, in a directory in ~/Music/My Music Library. The user can find files and/or
directories, and the app will clone (if possible; on the same volume) or copy the files into 
this directory. It is kept organized, kind of like Music.app, but it is sorted by the first non-blank string:
** Sort key
** Album Artist
** Artist
** For compilations, this is still true, but "Artist" is ignored. If neither other field is set,
then this is put into "Unknown Compilation Tracks".
* A file system source. This can be a file on the devices drive, a file on an external drive,
or a file on a cloud drive. This will be handled similar to how photos-go-round handled it. (There
will be another document about shuffling later).
* A streaming source, but only from a valid "My Personal Library" stream.

## Behaviors
* Editing metadata in the app's own library changes the file if possible, and the metadata is
also written to the database.
* Editing metadata in another source records it in the database, but leaves the files themselves alone.
* One of the columns displayed in the library browser will let the user what the source is.

## Adding to the Library

* There will be two menu items:
** `Import to My Music Library`
*** clones or copies the file to the music library
*** user can select an Apple Music Library source
**** There will be another document about importing or adding an apple music library.
** `Add music file(s)`
** `Add My Music Library stream`
*** this is a 2.0 feature, so no further detail at this time.

## Exporting json or xml

The user can export a json file will library entries, or an xml file that matches Apple's xml


