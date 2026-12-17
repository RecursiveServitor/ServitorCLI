# Implementation plan for the Project specification

17 December 2026 · [Approved design](../project-specification.md) · [Roadmap](../../ROADMAP.md) · Baseline `156d84f`

This is a proposed implementation order. The current CLI still supports independent Specs.

## Starting point

[Project scope](../../lib/ProjectScope.pm) currently resolves a Git common directory or a directory path. The [Telos schema](../../lib/telos.sql) allows multiple Spec IDs in a scope and pins each Work item to a single Spec revision. The [Spec writer](../../workflows/spec-writer-v1.md) produces a complete Markdown draft for an undertaking. The [publication adapter](../../effect-providers/telos-publish-spec) creates a new Spec unless given an explicit base.

Keep the proven [amendment history](../reviews/live-spec-amendment-2026-12-15.md), [obligation assessments](../../lib/TelosObligations.pm) and [delivery evidence](../../lib/ProjectDeliveries.pm). Workflow and queue prerequisites already describe execution order. They cannot establish which product promises depend on a System.

## First acceptance case

- [ ] Establish a stable Project identity and one specification with an initial draft. Separate Project identity from the location of source repositories. Demonstrate that opening the same Project from a linked worktree resolves the same specification and an unrelated project stays isolated.
- [ ] Submit a first brief, publish an approved requirement and restart. Submit a second brief with no attached Spec. Recover the same specification and the precise base revision. Preserve both brief histories. Replay both submissions and check that neither creates another root.
- [ ] Exercise two concurrent initial briefs and two amendments based on the same revision. Keep both requests, detect stale publication and preserve the operator's reviewed text. Never overwrite an intervening change.
- [ ] Cover existing projects with zero, one and several independent Specs. Preserve old IDs, revisions, approvals, Work, evidence and running visits. Demonstrate how ambiguous history is surfaced before adopting a common root. Choosing the most recent Spec or concatenating approved bodies would lose meaning.

Before choosing persistence, compare the [original Git-backed direction](https://github.com/RecursiveServitor/Servitor/blob/bd87f9a6c4cea0cfccaad7dbdbc066cc25ba07b1/telos/README.md) with the current SQLite records. Identify the authoritative record, how to recover its history and which state can be rebuilt. Keep migration design separate from the domain rules.

## Subsequent acceptance cases

- [ ] **Authority.** In two otherwise identical projects, let Telos choose SQLite or PostgreSQL when storage is delegated. Require PostgreSQL in one project and reject an autonomous switch there. Distinguish a preference, a requirement and a report about an existing installation. Preserve technical discretion over indexes in both.
- [ ] **Decomposition.** Create independently versioned Project, System and Feature contracts. Exercise a Feature spanning two Systems and two Features sharing a System. Trace each technical decision to its basis. Keep an undecomposed Project draft usable for exploratory Work.
- [ ] **Brief interpretation.** Compare a request for a new capability with a defect already covered by an approved requirement. The latter should open corrective Work without republishing unchanged intent. Show how prototype feedback can lead to either outcome.
- [ ] **Work and evidence.** Pin the relevant contract revisions when planning and dispatching. Exercise one Work item affecting several entities, including the constraints inherited from the Project. Show the applicable contracts to implementation and independent review.
- [ ] **Reconciliation.** Change a shared ledger rule during delivery. Identify the affected Features, reassess evidence against the new rule and retain unrelated results. Verify that a stale success cannot silently satisfy the changed contract.
