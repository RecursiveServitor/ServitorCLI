# Evidence across attempts

Proposed increment, 22 December 2026. See [the audit](../reviews/evidence-2026-12-22.md).
A retry may add evidence. It cannot implicitly close a finding. Keep the
first increment observational so an operator can compare decisions before
changing old policies.

## First increment

Build and test three pieces independently. Capture durable observations,
derive unresolved findings from their history and reproduce both known
false positives with independent fixtures. Keep existing execution,
authorization, reporting, and publication behavior unchanged for now.

The first internal interface is for trusted controller and adapter code.
Never use a model-supplied path, subject, producer identity or resolution
authority. All input records are plain JSON-compatible Perl hashes. Use
strict nonempty strings without NUL for identifiers. Treat them as opaque.
Only version and sequence are integers. No secrets, prompts or reasoning.

- A binding contains exactly project, delivery, spec, work, policy, candidate,
  action, attempt, producer. Each is a string except work may be JSON null
  when absent. Scope is the first five fields. Candidate is the exact
  subject, not a branch name. Delivery identifies a single repair lineage.
- An observation has exactly version (1), binding, sequence (positive
  integer within attempt), obligation, case_id, kind, outcome, artifact.
  kind is check, probe or claim. outcome is pass, fail or inconclusive.
  artifact is a sha256: ref with 64 lowercase hex digits. The case ID pins
  the test identity and expectations independently of the result. Metadata
  and payload identity are separate. Check means a controller-run required
  check. Probe means an experimental test requiring triage. Claim means
  a provider's assertion. A failure from any source needs disposition.
- EvidenceJournal::record($dir,$event,$bytes) stores a payload of at most
  1 MiB and its observation in a private controller-owned directory, using
  the existing ExecutorArtifact content store beneath it. The caller supplies
  the expected artifact digest. Return the event. EvidenceJournal::read_attempt($dir,$binding)
  returns an arrayref of matching events in sequence order and verifies
  referenced bytes. Same attempt and sequence with identical input is
  idempotent. Reject conflicting duplicates, changed bindings within an
  attempt, invalid inputs and corruption. Scope attempt identity by project
  and attempt. An unseen attempt returns []. Reject gaps on read. Arrival
  may be out of order. Die on errors. No auto-execution.
- EvidenceFindings::project($binding,$events,$resolutions) is a pure
  projection. Inputs are trusted, schema-validated events and resolutions.
  Ignore other scopes. Failures within scope remain open across candidates
  and retries. Return {open=>[events],resolved=>[events]} in input order,
  including only failures. A pass by itself closes nothing. A resolution
  has failure=>[attempt,sequence], authority and reason (nonempty strings)
  and either kind=>'dismiss' or kind=>'rerun' with
  passing=>[attempt,sequence]. Dismissal is an explicit authorized judgment
  that the finding is invalid. A rerun requires a later event in input
  order on the requested candidate, same obligation, case_id and kind,
  passing outcome and a distinct attempt. Never use a claim as an executable
  rerun. Ignore unsupported resolutions without granting credit. Reject
  conflicting event IDs. Deduplicate identical events. This is a blocker
  list only. Empty does not establish verification.

## Integration and rollout

1. Reconcile all three patches in a separate checkout. Verify concurrent
   duplicate writes, interrupted capture, scratch removal and independent
   fixture assertions. Add a controller-owned stream completion record.
   Do not infer completion from a contiguous prefix.
2. Connect real retained jobs and sandboxed probes before final response
   validation. Unify required versus optional evidence fields across
   providers. Validate authority and event attribution at ingestion.
   Link producer attempts to existing action history. Preserve rejected
   evidence separately from valid transition data. Keep raw traces private.
3. Expose open findings, incomplete streams, conflicting observations and
   resolution links through a read-only comparison with existing decisions.
   Define dependency applicability, resolution authority, late evidence,
   dispute handling and legacy data behavior before enabling enforcement.
4. Under a pinned policy, require complete applicable positive coverage and
   no unresolved blockers at verification, publication and verified Work
   acceptance. Keep operator risk acceptance explicit. Recheck the
   evidence revision before effects.

Acceptance requires replaying the Verda failure after malformed output,
restart and scratch removal. An unrelated pass must leave delivery blocked.
Run the authorized regression against the repaired candidate, independently
review and recover the full decision basis. Also demonstrate that an invalid
generated probe can be dismissed with supporting evidence and no code change.
