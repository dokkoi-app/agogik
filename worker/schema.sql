-- Agogik D1 schema (the Worker also creates it on first request)
CREATE TABLE IF NOT EXISTS pieces (
     key TEXT PRIMARY KEY,
     title TEXT NOT NULL,
     composer TEXT NOT NULL DEFAULT '',
     grid_beats INTEGER NOT NULL,
     catalog_id TEXT,
     created_day TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS curves (
     id TEXT PRIMARY KEY,
     piece_key TEXT NOT NULL,
     kind TEXT NOT NULL,
     performer TEXT,
     year INTEGER,
     engine TEXT NOT NULL,
     repeat_mode TEXT NOT NULL,
     first_beat INTEGER NOT NULL,
     beat_count INTEGER NOT NULL,
     median_bpm REAL NOT NULL,
     confidence REAL NOT NULL,
     tempo TEXT NOT NULL,
     level TEXT NOT NULL,
     flagged INTEGER NOT NULL DEFAULT 0,
     flag_reason TEXT,
     delete_token_hash TEXT,
     created_day TEXT NOT NULL,
     in_dataset INTEGER NOT NULL DEFAULT 0);
CREATE INDEX IF NOT EXISTS curves_piece ON curves(piece_key, flagged);
CREATE INDEX IF NOT EXISTS curves_day ON curves(created_day);
