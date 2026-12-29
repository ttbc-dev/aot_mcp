# Independent review — v0.1.0 Gate 1 evidence package (#73)

Status: **PASS for Gate 1 presentment after closure of round-1 evidence
findings; release execution remains BLOCKED pending explicit maintainer
Gate 1 and Gate 2 approvals.**

Independent reviewer: separate read-only `pi -p` process
(`--no-session --no-extensions --no-skills --no-context-files --tools
read`) with no shared conversation context and no write/edit/bash tools.
It was asked to review the approved contract/checklist and the Gate 1
evidence package against issue #73, look for contradictions/stale
hashes/unexecuted items marked PASS/dry-run reuse/prohibited operations,
and classify each gate.

## Round 1 findings and resolution

The initial review found no candidate defect, stale hash, licensing gap,
artifact mismatch or prohibited operation, but reported two
evidence-packaging blockers and supporting low-severity items:

| ID | Severity | Finding | Resolution |
| --- | --- | --- | --- |
| F-1 | High (blocking) | Cited tracked-tree/history audit `tracked-audit.json` was absent from the evidence directory at first review time | Generated and tracked [tracked-audit.json](tracked-audit.json) on the full working tree including the new evidence files (`security_findings: NONE`, `unresolved=0`); re-verified after final evidence |
| F-2 | High (blocking) | Independent-review result was described before this review record existed | This record is now present; round-2 re-review verified closure before final presentment |
| F-3 | Medium | Retained delta scan JSON lacked the reviewed-vs-unknown host-class breakdown | Added `review.reviewed_non_sensitive_host_classes` (four public GitHub infrastructure classes: `github.blog`, `productionresultssa11/13/31.blob.core.windows.net`) and `unknown_non_public_host_classes: 0` to [ci-retained-delta-scan.json](ci-retained-delta-scan.json) |
| F-4 | Low | New check logs contain local-home-path metadata | Accepted `local_home_path` metadata under the recorded #98 policy; included in the tracked-tree audit accepted dispositions (`unresolved=0`), no secrets |
| F-5 | Low | Per-target verification details existed only in the dry-run Actions artifact | Copied the per-target verification manifests, native reports, aggregates, readiness report and inventory into [release-dry-run-evidence/](release-dry-run-evidence/) as tracked evidence |
| F-6 | Low | Checklist checkboxes remain unchecked | Checklist is intentionally left unchanged at the frozen candidate revision (`1c701a8`); editing it after freeze would change a public doc and invalidate frozen inputs under contract §7. Gate status mapping is recorded in [../2026-12-29-m4-g-release-candidate.md](../2026-12-29-m4-g-release-candidate.md) |
| F-7 | Info / advisory | Track A webhook authorization PASS is maintainer-handoff evidence; post-visibility GitHub security settings are not Gate 1 preconditions | Maintainer attestation is the contract's approval record; post-visibility protections remain correctly deferred and recorded in the results doc |

Explicitly verified clean in round 1: cross-file candidate identity
consistency (commit/tree/source closure/version/tag/pins/assets), dry-run
staging clearly labeled validation-only and not publication approval,
dry-run staging publish refusal control, Gate 2/post-visibility items
not blocking Gate 1, workflow execution order and least-privilege
separation, negative controls, no prohibited operations, and adequate
disclosure/licensing.

## Round 2 verification

A second independent read-only `pi -p` process re-reviewed the updated
contract, checklist, results record and tracked evidence after the
round-1 fixes. Its returned verdict was **GO for Gate 1 presentment**
with F-1 through F-7 closed and only low/informational observations
R-1 through R-6 (none a mandatory Gate 1 blocker under contract §6):

| ID | Sev | Disposition |
| --- | --- | --- |
| R-1 | Low | Round-2 completion is now recorded with the actual completed reviewer run; results-doc PASS reflects the completed review record, not a pre-declaration |
| R-2 | Info | `tracked-audit.json` records accepted dispositions for all non-zero classes and no unresolved secret findings; unreachable local-path blobs are outside reachable public scope and were already dispositioned as accepted metadata |
| R-3 | Info | Tracked per-target evidence copies retain identical content and digest references; naming differs only because they are copied out of the staged `evidence/` bundle |
| R-4 | Info | Post-visibility GitHub hardening (restrict allowed actions / require SHA pinning / branch protection where plan permits) is recorded as a post-Gate-1 operational recommendation and is not a Gate 1 precondition |
| R-5 | Info | Track A wording aligned to **PASS (maintainer-recorded handoff)** |
| R-6 | Info | New check log local-home-path metadata is accepted under the #98 `local_home_path` disposition with `unresolved=0`; no secrets |

### Round 2 gate classification

| Gate / condition | Status |
| --- | --- |
| Contract/checklist amendment approved and landed before freeze | **PASS** |
| M4-A through M4-F reconciliation and carried M3 conditions | **PASS** |
| Track A webhook authorization | **PASS (maintainer-recorded handoff)** |
| Candidate freeze (exact commit/tree/version/tag/pins/scope) | **PASS** |
| CRuby 3.4.13 and 4.0.10 checks + 4.0.10 frozen-string oracle | **PASS** |
| Scaffold CI 4 legs on frozen commit | **PASS** |
| Native CI both required targets + M3 readiness on frozen commit | **PASS** |
| Release workflow dry-run staging on frozen commit | **PASS** |
| Per-target verification (7 checks, 21/21 native, 62/62 joined cases) | **PASS** |
| Staged bytes vs candidate manifest/SHA256SUMS | **PASS** |
| Release automation / environment / dry-run refusal negative controls | **PASS** |
| License/notice/attribution inventory and staged notices | **PASS** |
| Public-surface audit: tracked tree + reachable history | **PASS** |
| Public-surface audit: GitHub surfaces | **PASS** |
| Retained Actions delta scan | **PASS** |
| Build-host path metadata recheck (#98 B7) | **ACCEPTED LIMITATION** |
| Known accepted limitations disclosure | **ACCEPTED LIMITATION** |
| Independent review | **PASS** |
| Gate 1 maintainer approval / visibility change | **BLOCKED / NOT RUN** (awaiting explicit maintainer approval; repository private) |
| Protected `release` environment configuration/verification | **NOT RUN (post-Gate 1)** |
| GitHub private vulnerability reporting verification | **NOT RUN (post-Gate 1)** |
| `release-draft` dispatch/staging | **NOT RUN / BLOCKED** (prohibited while private) |
| Gate 2 publication approval | **NOT RUN / BLOCKED** |
| Tag creation / release publication | **NOT RUN / BLOCKED** |

### Round 2 verdict

**GO recommendation for Gate 1 approval of the exact frozen candidate**
(`1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`, tree
`f627738d29428907427f6072b87bd4fe05adf5c8`, version `0.1.0`, tag
`v0.1.0`); **BLOCKED** for visibility change, `release-draft`, tag
creation and publication until the applicable maintainer approvals and
post-visibility environment/vulnerability-reporting verification
complete. No fixed candidate evidence was edited to close the review
findings; only the additional evidence records listed above were added.
