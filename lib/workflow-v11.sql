ALTER TABLE workflow_successors RENAME TO single_successors;
CREATE TABLE workflow_successors (
    project TEXT NOT NULL, source TEXT NOT NULL, visit INTEGER NOT NULL,
    successor TEXT NOT NULL, selection TEXT NOT NULL, policy_digest TEXT NOT NULL, bindings TEXT NOT NULL,
    PRIMARY KEY (project,source,visit,selection),
    UNIQUE (project,successor),
    FOREIGN KEY (project,source,visit) REFERENCES transitions(project,instance,sequence),
    FOREIGN KEY (project,successor) REFERENCES instances(project,id)
);
INSERT INTO workflow_successors SELECT * FROM single_successors;
DROP TABLE single_successors;
PRAGMA user_version=11;
