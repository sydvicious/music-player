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
]
