-- Incremental migration. Version 7 already added the composer columns.
CREATE TABLE project_snapshots (
    project TEXT NOT NULL, digest TEXT NOT NULL, body TEXT NOT NULL,
    PRIMARY KEY(project,digest)
);
CREATE TABLE quiescence_events (
    project TEXT NOT NULL, sequence INTEGER NOT NULL, digest TEXT NOT NULL,
    PRIMARY KEY(project,sequence),
    FOREIGN KEY(project,digest) REFERENCES project_snapshots(project,digest)
);
CREATE TABLE quiescence_bindings (
    project TEXT NOT NULL, selection TEXT NOT NULL, name TEXT NOT NULL,
    policy_digest TEXT NOT NULL, digest TEXT NOT NULL,
    subscription INTEGER NOT NULL, sequence INTEGER NOT NULL,
    PRIMARY KEY(project,selection,name,policy_digest,digest),
    UNIQUE(subscription,sequence),
    FOREIGN KEY(project,digest) REFERENCES project_snapshots(project,digest),
    FOREIGN KEY(project,sequence) REFERENCES quiescence_events(project,sequence),
    FOREIGN KEY(subscription,sequence) REFERENCES workflow_subscription_receipts(subscription,sequence)
);
PRAGMA user_version=8;
