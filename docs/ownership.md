# Servitor domain contract

The [approved Project specification design](project-specification.md) describes the next milestone. The table below describes the records in the current implementation.

The operator or delegated project policy supplies authority. Components record different facts about the same project.

| Subject | Decision or event | Authority | Durable record |
| --- | --- | --- | --- |
| Specification | Admit a revision | Operator or delegated specification publisher | Telos spec ID and revision |
| Work | Set the instructions and criteria | Delegated planner | Telos Work revision pinned to a spec revision |
| Visit | Apply a named edge | Caller authorized by project policy | Workflow instance, sequence and operation receipt |
| Dispatch | Claim or settle a queue entry | Claim holder or explicit override | Queue entry, token and settlement |
| Execution | Invoke a provider | Scheduler under project policy | Run, attempt and actual provider |
| Candidate | Approve or request changes | Reviewer selected by policy | Controller decision, subject revision, evidence and transition |
| Obligation | Assess satisfaction for a source commit | Operator or authorized actualization policy | Telos assessment with obligation fingerprint, commit and evidence reference |
| Work | Accept the Work revision | Operator or delegated acceptance policy | Telos acceptance with rationale and evidence IDs |
| External target | Apply an effect | Effect adapter under pinned project policy | Recorded intent, operation ID and destination receipt |

A session can resume an attempt's context. A workspace belongs to the task. Its immutable submitted candidate can outlive both. A controller action reconciles one workflow visit and may span several operational states. Queue tokens are claims; their lifetime extends to settlement, release or override.

[Accepting a verified delivery](cli-reference.md#accept-verified-work) cites the final verification actions for one exact Work request. Delivery alone leaves acceptance open. Delegation remains a Project policy decision and does not introduce another routine operator approval.

Tidepost reached its terminal visit when the local delivery branch contained the approved revision. Work was still open and the project had no publication receipt. Night Relay added a publication visit and its project controller explicitly accepted Work with the test, review and release evidence. Each fact can therefore be reconstructed independently. These histories predate controller decision bindings and retain their original provenance.

## Workflow status

The `terminal` bit on a Workflow instance comes from the state in its pinned definition revision. A delivery batch can end in `blocked` while a child in `blocked` remains active and can resume. That child releases its worker slot and exclusive resources while it waits. Delivery requires a terminal `done` and an integration receipt before using a predecessor's commit.

Graph summaries and node details expose `workflow_status` for workflow and interview instances. The top-level graph `state` retains its display meaning for existing clients.

| Field | Meaning |
| --- | --- |
| `state` | Actual workflow state, even when the canvas displays a dependency blocker |
| `lifecycle` | `active` or `terminal` from the pinned revision |
| `outcome` | Terminal result by convention. Unrecognized terminal names yield `unknown`. Completion alone gives no evidence of success. |
| `obstruction` | Current reason for waiting, such as `decision`, `queued`, `prerequisites`, `blocked_prerequisite`, or `recovery_blocked` |
| `recovery` | Current recovery phase, retry availability, or retry in progress. The separate `retry` descriptor carries the operation identity and availability. |

The canvas gives decisions their own category. Terminal failures and rejections use the Blocked filter, cancellations use Cancelled, and other terminal visits use Completed. A published spec remains a reference point even when Completed is hidden. Worker activity comes from linked executions and runs.

See [workflow composition](workflow-composition.md), the [runtime contracts](servitor.md), [actualization walkthrough](actualization.md), and [architecture plan](plans/servitor-architecture.md).
