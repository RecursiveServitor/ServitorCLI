CREATE TABLE workflow_assessments (
    project TEXT NOT NULL,
    operation_id TEXT NOT NULL,
    assessment_id TEXT NOT NULL,
    digest TEXT NOT NULL,
    receipt TEXT NOT NULL CHECK(json_valid(receipt)),
    created_at INTEGER NOT NULL,
    PRIMARY KEY(project,operation_id,assessment_id),
    FOREIGN KEY(project,operation_id) REFERENCES workflow_proposals(project,operation_id)
);
PRAGMA user_version=12;
