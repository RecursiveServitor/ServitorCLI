CREATE TABLE workflow_proposals (
    project TEXT NOT NULL,
    operation_id TEXT NOT NULL,
    work_ref TEXT NOT NULL,
    request_digest TEXT NOT NULL,
    digest TEXT NOT NULL,
    snapshot TEXT NOT NULL CHECK(json_valid(snapshot)),
    created_at INTEGER NOT NULL,
    PRIMARY KEY(project,operation_id)
);
PRAGMA user_version=10;
