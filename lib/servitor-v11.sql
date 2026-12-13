CREATE TABLE workflow_comparisons (
    project TEXT NOT NULL,
    operation_id TEXT NOT NULL,
    case_name TEXT NOT NULL,
    proposal_digest TEXT NOT NULL,
    capture TEXT NOT NULL CHECK(json_valid(capture)),
    created_at INTEGER NOT NULL,
    PRIMARY KEY(project,operation_id,case_name),
    FOREIGN KEY(project,operation_id) REFERENCES workflow_proposals(project,operation_id)
);
PRAGMA user_version=11;
