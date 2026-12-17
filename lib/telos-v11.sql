-- Work has exactly one source. A draft can have several simultaneous
-- proposals, so use the content digest instead of a publication number.
CREATE TABLE IF NOT EXISTS draft_snapshots (
    spec_id TEXT NOT NULL REFERENCES project_specifications(spec_id),
    digest TEXT NOT NULL,
    record TEXT NOT NULL CHECK(json_valid(record)),
    PRIMARY KEY (spec_id,digest)
);

-- Defer the references back from revisions and requests during the copy.
-- Check the entire database before retiring the deferred constraint counter.
PRAGMA defer_foreign_keys=ON;
CREATE TABLE next_work_items (
    id TEXT PRIMARY KEY NOT NULL,
    spec_id TEXT NOT NULL,
    spec_revision INTEGER,
    created_at INTEGER NOT NULL,
    current_revision INTEGER NOT NULL,
    state TEXT NOT NULL DEFAULT 'open' CHECK (state IN ('open', 'accepted', 'superseded')),
    draft_digest TEXT,
    CHECK ((spec_revision IS NULL) <> (draft_digest IS NULL)),
    FOREIGN KEY (spec_id, spec_revision) REFERENCES spec_revisions(spec_id, revision),
    FOREIGN KEY (spec_id, draft_digest) REFERENCES draft_snapshots(spec_id,digest),
    FOREIGN KEY (id, current_revision) REFERENCES work_revisions(work_id, revision)
        DEFERRABLE INITIALLY DEFERRED
);
INSERT INTO next_work_items(id,spec_id,spec_revision,created_at,current_revision,state)
    SELECT id,spec_id,spec_revision,created_at,current_revision,state FROM work_items;
DROP VIEW telos_work;
DROP TABLE work_items;
ALTER TABLE next_work_items RENAME TO work_items;
CREATE INDEX telos_work_source ON work_items(spec_id,spec_revision,state);
CREATE VIEW telos_work AS
    SELECT coalesce(b.scope,s.project) AS project,w.id,w.spec_id,w.spec_revision,w.created_at,w.state,
           w.current_revision,r.revision,r.instructions,r.criteria,r.created_at AS revision_created_at,
           'telos:work:' || w.id || ':' || r.revision AS ref,
           w.draft_digest,'telos:draft:' || w.spec_id || ':' || w.draft_digest AS draft_ref
    FROM work_items w JOIN work_revisions r ON r.work_id=w.id
    LEFT JOIN specs s ON s.id=w.spec_id AND w.spec_revision IS NOT NULL
    LEFT JOIN project_specifications b ON b.spec_id=w.spec_id AND w.draft_digest IS NOT NULL;
CREATE TEMP TABLE migration_check (valid INTEGER CHECK(valid=1));
INSERT INTO migration_check SELECT NOT EXISTS (SELECT 1 FROM pragma_foreign_key_check);
PRAGMA defer_foreign_keys=OFF;
PRAGMA user_version=11;
