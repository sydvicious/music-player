//
// Copyright ©2026 Syd Polk. All Rights Reserved.
// SPDX-License-Identifier: BSD-3-Clause
//

/// The structure of the library's database, as the steps that make it. See
/// `Database.migrate`: a step is never edited once it has been released, and a
/// change to the structure is a new step at the end.
let libraryMigrations = [
    """
    -- What the user opened: a folder or a file. A new kind of source needs no
    -- change here.
    CREATE TABLE source (
      id                  INTEGER PRIMARY KEY AUTOINCREMENT,
      kind                TEXT    NOT NULL,
      -- For a folder or a file, its path. Only this has to change if it moves.
      locator             TEXT    NOT NULL,
      -- What finds it again if it has moved, and lets a sandboxed app read it.
      bookmark            BLOB,
      includes_subfolders INTEGER NOT NULL,
      -- In seconds since 1970.
      added_at            INTEGER NOT NULL
    );

    -- Tracks are shown in the order of their IDs. An ID is never used again.
    CREATE TABLE track (
      id        INTEGER PRIMARY KEY AUTOINCREMENT,
      source_id INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
      -- From the source down. Empty if the source is the file itself.
      path      TEXT    NOT NULL,
      name      TEXT    NOT NULL,
      UNIQUE (source_id, path)
    );
    """,
    """
    -- The first source that was opened at the same time as this one, or its own
    -- ID. Files that were opened together are listed together.
    ALTER TABLE source ADD COLUMN opened_with INTEGER;
    UPDATE source SET opened_with =
      (SELECT min(other.id) FROM source AS other WHERE other.added_at = source.added_at);

    -- What the file says about itself, as `Tags` has it.
    ALTER TABLE track ADD COLUMN title        TEXT;
    ALTER TABLE track ADD COLUMN artist       TEXT;
    ALTER TABLE track ADD COLUMN album        TEXT;
    ALTER TABLE track ADD COLUMN album_artist TEXT;
    ALTER TABLE track ADD COLUMN genre        TEXT;
    ALTER TABLE track ADD COLUMN year         INTEGER;
    ALTER TABLE track ADD COLUMN track_number INTEGER;
    ALTER TABLE track ADD COLUMN disc_number  INTEGER;
    -- In seconds.
    ALTER TABLE track ADD COLUMN duration     REAL;
    ALTER TABLE track ADD COLUMN format       TEXT;
    -- In seconds since 1970. Null until the tags have been read.
    ALTER TABLE track ADD COLUMN tags_read_at INTEGER;
    """,
    """
    -- The same table, but for two things. A missing track can have the same path
    -- as another, whose file has taken its place. And it knows what its file was
    -- like when its tags were read, and what is wrong with it.
    CREATE TABLE new_track (
      id           INTEGER PRIMARY KEY AUTOINCREMENT,
      source_id    INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
      -- From the source down. Empty if the source is the file itself.
      path         TEXT    NOT NULL,
      name         TEXT    NOT NULL,
      title        TEXT,
      artist       TEXT,
      album        TEXT,
      album_artist TEXT,
      genre        TEXT,
      year         INTEGER,
      track_number INTEGER,
      disc_number  INTEGER,
      -- In seconds.
      duration     REAL,
      format       TEXT,
      -- In seconds since 1970. Null until the tags have been read.
      tags_read_at INTEGER,
      -- In bytes, and in seconds since 2001. Null until they are known.
      size         INTEGER,
      modified_at  REAL,
      -- As `TrackProblem` has it, or null if nothing is wrong.
      problem      TEXT
    );
    INSERT INTO new_track (id, source_id, path, name, title, artist, album, album_artist, genre, year,
        track_number, disc_number, duration, format, tags_read_at)
      SELECT id, source_id, path, name, title, artist, album, album_artist, genre, year,
        track_number, disc_number, duration, format, tags_read_at FROM track;
    -- The last ID that was used, so that it is not used again.
    DELETE FROM sqlite_sequence WHERE name = 'new_track';
    INSERT INTO sqlite_sequence (name, seq) SELECT 'new_track', seq FROM sqlite_sequence WHERE name = 'track';
    DROP TABLE track;
    ALTER TABLE new_track RENAME TO track;
    CREATE INDEX track_source ON track (source_id);

    -- Files in a folder that the user removed from the library, so that they are
    -- not taken for new ones.
    CREATE TABLE removed_track (
      source_id   INTEGER NOT NULL REFERENCES source(id) ON DELETE CASCADE,
      path        TEXT    NOT NULL,
      size        INTEGER,
      modified_at REAL
    );
    CREATE INDEX removed_track_source ON removed_track (source_id);
    """,
    """
    -- Protected files, from before they were left out.
    DELETE FROM track WHERE name LIKE '%.m4p';
    DELETE FROM source WHERE id NOT IN (SELECT source_id FROM track);
    """,
    """
    ALTER TABLE track ADD COLUMN composer TEXT;
    -- Zero is for tags that were read before there were composers. They are read
    -- once more.
    UPDATE track SET tags_read_at = 0 WHERE tags_read_at IS NOT NULL;
    """,
    """
    -- The play queue, as `PlayQueue` has it. An entry is a track's place in it,
    -- and a track can have several.
    CREATE TABLE queue_entry (
      id       INTEGER PRIMARY KEY,
      track_id INTEGER NOT NULL REFERENCES track(id) ON DELETE CASCADE,
      -- 'played', 'current' or 'queued'.
      section  TEXT    NOT NULL,
      -- Its place in its section, from 0.
      position INTEGER NOT NULL
    );
    CREATE INDEX queue_entry_track ON queue_entry (track_id);

    -- The rest of the queue, in one row.
    CREATE TABLE queue_state (
      id             INTEGER PRIMARY KEY CHECK (id = 1),
      -- The automatic section goes on from the track after this one, or from the
      -- top of the list if this is null.
      after_track_id INTEGER REFERENCES track(id) ON DELETE SET NULL,
      -- The last ID that an entry was given, so that it is not used again.
      last_entry     INTEGER NOT NULL,
      -- Where the current track was left, in seconds from its start.
      position       REAL    NOT NULL
    );
    CREATE INDEX queue_state_after ON queue_state (after_track_id);
    """,
    """
    -- Whether it is on a drive of this device's own or one plugged into it, as
    -- `Disk.isLocal` has it, for when the drive is not connected and cannot be
    -- asked. Null until the source is next reached.
    ALTER TABLE source ADD COLUMN is_local INTEGER;
    """,
    """
    -- The tracks that the queue's automatic section leaves out, as `PlayQueue`
    -- has them.
    CREATE TABLE queue_left_out (
      track_id INTEGER PRIMARY KEY REFERENCES track(id) ON DELETE CASCADE
    );
    """,
    """
    -- 1 once the queue has been cleared, until its automatic section starts again.
    ALTER TABLE queue_state ADD COLUMN is_cleared INTEGER NOT NULL DEFAULT 0;
    """,
]
