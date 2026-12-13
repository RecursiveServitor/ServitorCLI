CREATE TABLE reflection_followups (
    project TEXT NOT NULL, action TEXT NOT NULL REFERENCES actions(id),
    proposal TEXT NOT NULL, operation TEXT NOT NULL, subject TEXT NOT NULL,
    identity TEXT NOT NULL, instance TEXT NOT NULL, request TEXT NOT NULL CHECK(json_valid(request)),
    state TEXT NOT NULL CHECK(state IN ('pending','started','obsolete','reused','blocked')),
    reason TEXT, retry_at INTEGER,
    PRIMARY KEY(project,action,proposal)
);
CREATE INDEX followup_queue ON reflection_followups(project,state,retry_at);
CREATE UNIQUE INDEX followup_started ON reflection_followups(project,identity) WHERE state='started';
PRAGMA user_version=9;
