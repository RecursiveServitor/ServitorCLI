-- Explicit scopes for manually authored revisions. The original request,
-- when present, remains the source of scope for workflow-created revision 1.
CREATE TABLE IF NOT EXISTS work_contract_scopes (
    work_id TEXT NOT NULL,
    revision INTEGER NOT NULL,
    record TEXT NOT NULL CHECK(json_valid(record)),
    PRIMARY KEY (work_id,revision),
    FOREIGN KEY (work_id,revision) REFERENCES work_revisions(work_id,revision)
);
PRAGMA user_version=12;
