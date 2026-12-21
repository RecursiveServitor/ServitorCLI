-- A decision concerns one blocked selection. Work and verification
-- records remain bound to the requests under which they were made.
CREATE TABLE IF NOT EXISTS delivery_resolutions (
    project TEXT NOT NULL,
    instance TEXT NOT NULL,
    scope TEXT NOT NULL CHECK(json_valid(scope)),
    authority TEXT NOT NULL CHECK(length(trim(authority))>0),
    rationale TEXT NOT NULL CHECK(length(trim(rationale))>0),
    decided_at INTEGER NOT NULL,
    PRIMARY KEY(project, instance)
);
PRAGMA user_version=15;
