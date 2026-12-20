-- Only an explicit local choice can authorize a Git destination.
CREATE TABLE IF NOT EXISTS specification_targets (
    project TEXT PRIMARY KEY,
    repository TEXT NOT NULL,
    branch TEXT NOT NULL,
    prefix TEXT NOT NULL,
    head TEXT NOT NULL
);
-- A prepared operation is invisible to subscribers. The publication,
-- optional delivery admission and completed receipt commit together.
CREATE TABLE IF NOT EXISTS specification_writes (
    project TEXT NOT NULL,
    operation_id TEXT NOT NULL,
    request TEXT NOT NULL,
    payload TEXT CHECK(payload IS NULL OR json_valid(payload)),
    prepared_at INTEGER NOT NULL,
    spec_id TEXT NOT NULL,
    revision INTEGER NOT NULL,
    branch TEXT NOT NULL,
    base TEXT NOT NULL,
    candidate TEXT NOT NULL,
    digest TEXT NOT NULL,
    completed INTEGER NOT NULL DEFAULT 0 CHECK(completed IN (0,1)),
    PRIMARY KEY(project,operation_id),
    UNIQUE(project,spec_id,revision)
);
CREATE UNIQUE INDEX IF NOT EXISTS pending_specification_write
    ON specification_writes(project) WHERE completed=0;
PRAGMA user_version=13;
