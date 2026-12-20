-- Migration receipts describe existing revisions. They never enter the
-- publication event stream or replace the original approval receipts.
CREATE TABLE IF NOT EXISTS specification_migrations (
    project TEXT NOT NULL,
    operation_id TEXT NOT NULL,
    state TEXT NOT NULL CHECK(state IN ('prepared','completed','rolled_back')),
    record TEXT NOT NULL CHECK(json_valid(record)),
    PRIMARY KEY(project,operation_id)
);
CREATE UNIQUE INDEX IF NOT EXISTS pending_specification_migration
    ON specification_migrations(project) WHERE state='prepared';
PRAGMA user_version=14;
