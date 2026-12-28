# Library updating notes

## Library references

### Files are referenced explicitly.
### Folder references are stored and have to be updated with file system changes.
### Cloud references are similar to folder references.

## Processing

### There has to be a TaskQueue
#### Accessing the database, reading or writing, is done on its own
actor, all asyncrhonously.
#### When a reference is updated, the directories are processed on their own actors. This verifies
the structure of the library.
#### Tasks are added to the queue for each file added, removed, or changed to update the tags and metadata
##### We track if files have changed based on mod date and file size
#### For each file processed, the task has to read the files. Each bit of data needs be put in the queue
to update the database.

## User updates via the GUI

### Tasks added to update the database.
### For files in local library, tasks added to update the local files.
### Files in the cloud have to be opened via NSFileConnection so that they will be downloaded.
#### If possible, when updating the library metadata, we should detect if the file has been downloaded, and if not, download it,
and then tell the system to remove the download.
