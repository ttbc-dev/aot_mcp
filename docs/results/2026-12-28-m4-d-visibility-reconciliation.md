# Result: M4-D public-visibility audit reconciliation

> **Post-remediation update (2026-12-29, issue #98):** the maintainer
> decisions recorded in #98 were applied and re-audited in
> [2026-12-29-m4-d-public-visibility-remediation.md](2026-12-29-m4-d-public-visibility-remediation.md).
> This file preserves the 2026-12-28 baseline observations and FAIL
> status as historical evidence; the current reconciliation status is
> recorded in the 2026-12-29 record.

Status: **reconciliation complete; public-visibility gate remains
FAIL/BLOCKED** pending maintainer decisions and restricted remediation,
2026-12-28. Product implementation readiness, public visibility,
release pipeline readiness and #73 candidate-freeze readiness are
reported separately below and are not equivalent.

Issue: #70 M4-D audit record and follow-up #98. The historical audit at
[2026-12-26-m4-d-public-visibility-audit.md](2026-12-26-m4-d-public-visibility-audit.md)
is preserved as the baseline at `3a50ffd`; this record re-evaluates
B1–B8 against `origin/main`
`0c379f719b2a13c67d306eff425d36eb38723516` (2026-12-28) after #71
(PR #94) and #72 (PR #95). Repository visibility remains **PRIVATE**;
tags and releases remain empty; no history rewrite, deletion, tag,
release, visibility change or repository/security-settings change was
performed. No sensitive finding values or excerpts are recorded here.

## Scope and reproduction

- Date: 2026-12-28; host: macOS arm64 local.
- Baseline: isolated checkout of `0c379f7` (`origin/main`); 1,473
  tracked files, 383 reachable commits, 2,940 reachable blobs, 0
  unreachable blobs in the isolated baseline object set.
- Redacted scanner:
  [tools/public_surface_audit.rb](../../tools/public_surface_audit.rb).
- Commands (local paths normalized to `<tmp>`):

```sh
ruby tools/public_surface_audit.rb --self-test
audit_root="$(mktemp -d)"
git init -q "$audit_root"
git -C "$audit_root" fetch -q --no-tags "$PWD" \
  0c379f719b2a13c67d306eff425d36eb38723516:refs/remotes/origin/main
git -C "$audit_root" checkout -q -b main FETCH_HEAD
ruby tools/public_surface_audit.rb --root "$audit_root" \
  --out <tmp>/baseline-audit.json
ruby tools/public_surface_audit.rb --github ttbc-dev/ruby-mcp \
  --out <tmp>/github-audit.json
gh repo view ttbc-dev/ruby-mcp --json isPrivate,visibility
gh api 'repos/ttbc-dev/ruby-mcp/actions/runs?per_page=100' --paginate --slurp
gh api 'repos/ttbc-dev/ruby-mcp/actions/artifacts?per_page=100' --paginate --slurp
gh api 'repos/ttbc-dev/ruby-mcp/actions/caches?per_page=100' --paginate --slurp
gh api repos/ttbc-dev/ruby-mcp/actions/permissions
gh api repos/ttbc-dev/ruby-mcp/actions/permissions/workflow
gh api repos/ttbc-dev/ruby-mcp/actions/permissions/artifact-and-log-retention
gh api repos/ttbc-dev/ruby-mcp/environments
gh api repos/ttbc-dev/ruby-mcp/hooks
gh api repos/ttbc-dev/ruby-mcp/actions/secrets
gh api repos/ttbc-dev/ruby-mcp/keys
gh api repos/ttbc-dev/ruby-mcp/collaborators
gh api repos/ttbc-dev/ruby-mcp/tags --paginate
gh api repos/ttbc-dev/ruby-mcp/releases --paginate
```

- Evidence artifacts in this directory:
  - [baseline-audit.json](2026-12-28-m4-d-visibility-reconciliation/baseline-audit.json)
    (redacted working-tree/history scan of isolated baseline);
  - [github-audit.json](2026-12-28-m4-d-visibility-reconciliation/github-audit.json)
    (redacted read-only Issues/PRs/comments/reviews/Actions/settings scan);
  - [baseline-summary.txt](2026-12-28-m4-d-visibility-reconciliation/baseline-summary.txt)
    and [github-summary.txt](2026-12-28-m4-d-visibility-reconciliation/github-summary.txt)
    (redacted scanner summaries);
  - [check-cruby-4.0.10.txt](2026-12-28-m4-d-visibility-reconciliation/check-cruby-4.0.10.txt)
    and [check-cruby-3.4.13.txt](2026-12-28-m4-d-visibility-reconciliation/check-cruby-3.4.13.txt)
    (HOME-normalized `ruby tools/check.rb` evidence).
- Detailed sensitive values are not copied into this repository, issue
  or PR. The maintainer-approved private store for detailed audit
  findings is still a required checkpoint (B8/#98).

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Repository content secret-material scan (working tree, reachable history, object DB, commit messages) | Zero token prefixes, auth-header values, private-key blocks, credential assignments or credential/dotenv path names | Zero in every scope on isolated baseline (`security_findings: NONE`); no rotation indicated by repository content | PASS | [baseline-audit.json](2026-12-28-m4-d-visibility-reconciliation/baseline-audit.json), [baseline-summary.txt](2026-12-28-m4-d-visibility-reconciliation/baseline-summary.txt) |
| GitHub text secret-material scan | Zero credential material in Issues/PRs/comments/reviews | Zero token/private-key/credential-assignment hits. One `secret_auth_header` pattern matched prose in a review comment on PR #93 about the scanner regex itself (Markdown-formatted word followed by punctuation); manual inspection confirmed no credential value. `actions/secrets` count 0; keys 0; collaborator 1. | PASS after false-positive review (scanner fail-closed summary still lists the match) | [github-audit.json](2026-12-28-m4-d-visibility-reconciliation/github-audit.json), [github-summary.txt](2026-12-28-m4-d-visibility-reconciliation/github-summary.txt) |
| Tracked working-tree residual metadata (B1) | Private/local references removed or explicitly decided; provenance preserved | Secret scan clean; residual local home-directory paths in 341 files (1,052 hits; historical evidence logs/JSON plus synthetic runner-path fixtures), historical private spike repository references in 14 files (31 hits; provenance/decisions/tests/provenance headers), private TTBC repository-name references in 8 files (24 hits; provenance/decisions/test fixtures/working agreement), historical private CI vendor references in 39 files (82 hits; historical evidence/contract policy text, active workflows clean), `non_public_url` 2 files (4 hits; false positive from trailing-dot rendering of an allowed public registry host in build logs, no internal URL). No actual credential/internal-file-content disclosure. | FAIL (non-secret hygiene/licensing-decision items; not a credential exposure) | [baseline-audit.json](2026-12-28-m4-d-visibility-reconciliation/baseline-audit.json), [baseline-summary.txt](2026-12-28-m4-d-visibility-reconciliation/baseline-summary.txt) |
| Reachable history and commit metadata (B2) | No personal/infrastructure identifiers, or explicit maintainer acceptance/approved rewrite | History blobs retain local home-directory paths (661 paths/2,018 hits), spike references (98/259), private TTBC repo references (71/163), historical private CI vendor references (282/653); commit metadata has personal webmail-domain address in 364 of 383 commits (53 noreply); commit messages mention historical CI vendor in 2 commits. No secret material. Repository identity remains unchanged. | FAIL (maintainer decision: accept or approve restricted rewrite/public mirror; no rewrite performed) | [baseline-audit.json](2026-12-28-m4-d-visibility-reconciliation/baseline-audit.json), [baseline-summary.txt](2026-12-28-m4-d-visibility-reconciliation/baseline-summary.txt) |
| GitHub Issues/PRs/comments/reviews (B3) | No private/local references, or maintainer-approved restricted edit/acceptance | 97 issues+PRs, 48 PRs, 111 issue comments, 927 review comments, 625 reviews (1,760 text items): local home paths 5 items/15 hits, spike refs 2/2, private TTBC repo refs 34/47, historical CI vendor refs 37/80, non-public vendor URLs 32 items/61 hits; 0 secret material (one auth-header prose false positive); releases 0, tags 0, wiki/pages/discussions disabled. | FAIL (maintainer-approved restricted edit or explicit acceptance; preserve decision records) | [github-audit.json](2026-12-28-m4-d-visibility-reconciliation/github-audit.json), [github-summary.txt](2026-12-28-m4-d-visibility-reconciliation/github-summary.txt) |
| Actions runs, logs, artifacts, caches (B4) | No retained private-visible logs/artifacts, or explicit maintainer acceptance | 462 runs (430 success, 22 cancelled, 9 failure, 1 in progress), 256 artifacts, 0 expired, 2,626,047,850 bytes (120 Linux + 121 macOS cross-platform + 15 readiness), 0 caches, 90-day retention. Baseline M4-D sampled latest artifact/log content and found local paths/historical runner metadata; no verified secrets; not every byte sampled. | FAIL (maintainer decision: approve deletion/expiry or sanitized mirror, or accept residual; no deletion performed) | [github-audit.json](2026-12-28-m4-d-visibility-reconciliation/github-audit.json), [2026-12-26-m4-d-public-visibility-audit.md](2026-12-26-m4-d-public-visibility-audit.md) |
| Outbound dependencies and links / CI runners (B5) | Baseline build/CI usable without private access/secrets; no active private runner | Active workflows use only `ubuntu-24.04` (Linux x86-64) and `macos-15` (macOS 15 arm64) with `uname` assertions, pinned actions, read-only permissions, no repository secrets and no `pull_request_target`; baseline CRuby check uses public stdlib only. #71/#72 active dependency is resolved. Residual historical private-repo links/names remain in decision/provenance docs pending neutralization or maintainer decision; two private markdown links were converted to non-linking private references by the linked remediation PR. | PASS (active dependency/runner) / FAIL (residual docs pending decision) | `.github/workflows/`, [2026-12-26-m4-f-public-ci-release.md](2026-12-26-m4-f-public-ci-release.md), [baseline-audit.json](2026-12-28-m4-d-visibility-reconciliation/baseline-audit.json) |
| Repository settings and security posture (B6) | Public-ready least privilege/protection; no internal webhook; settings reviewed | Private repo, `main` default, `allow_forking` false, wiki/pages/discussions disabled, issues/projects enabled, 1 active repository webhook on `pull_request` with a configured secret (URL/secret not recorded), Actions `allowed_actions: all`, `sha_pinning_required: false`, default workflow permissions `read`, 1 admin collaborator, deployment keys 0, secrets 0, environments 0 (no protected `release` environment), branch protection unavailable on private-plan API, vulnerability/secret/code scanning alerts disabled/unavailable, 90-day retention. | FAIL (settings changes are proposals only; maintainer approval required before disabling/rotating webhook and configuring `release` environment protection/post-visibility settings) | [github-audit.json](2026-12-28-m4-d-visibility-reconciliation/github-audit.json), [github-summary.txt](2026-12-28-m4-d-visibility-reconciliation/github-summary.txt) |
| Generated artifacts and final candidate (B7) | No tracked archives; final binary build-host metadata normalized or explicitly accepted | No tracked archives/binaries; historical M4-C candidate inventory shows build-host path metadata in compiled binary strings (repo-root 13, Spinel-prefix 58, home 71 occurrences); it is static metadata, not runtime private-infrastructure access. The final v0.1.0 candidate does not exist yet and must be built/re-audited in #73 after version update and remediation. | FAIL (hygiene/maintainer accept) / NOT RUN (final candidate) | [embedded-inventory.json](2026-12-24-m4-c-licensing/embedded-inventory.json) |
| Restricted evidence store (B8) | Sensitive audit details held outside surfaces becoming public | Not yet designated; no sensitive detail was copied into tracked surfaces, issues or PRs by this reconciliation. Required maintainer checkpoint in #98. | FAIL (maintainer decision) | [2026-12-26-m4-d-public-visibility-audit.md](2026-12-26-m4-d-public-visibility-audit.md), #98 |
| License/attribution obligations and provenance | Recorded decisions, complete notices/provenance; unresolved rights block release | M4-C/M4-E/M4-F checks pass for distributed product license/notices; private-spike-derived tracked files remain "internal reuse only / excluded from MIT OR Apache-2.0 grant" and require private-source permission/licensing or sanitization/re-derivation/removal before public visibility; provenance must be preserved. Not changed by this reconciliation. | BLOCKED for private-spike rights/decision; PASS for product license/notices | [licensing.md](../licensing.md), [provenance-audit.md](../provenance-audit.md), #98 |
| M3/M4 hand-off conditions | Required limitations explicitly accepted/disclosed; stale candidate not reused | Synchronous execution limitation and completed-ID sender obligation remain accepted/disclosed; M3 candidate hashes are historical and stale after M4 changes; final candidate rebuild required in #73. | PASS (hand-off disclosure) / NOT RUN (final candidate) | [2026-12-23-m3-readiness.md](2026-12-23-m3-readiness.md), [m4-release-contract.md](../m4-release-contract.md) |

## Release readiness re-check (separated statuses)

| Area | Verified state | Status |
| --- | --- | --- |
| Standard GitHub-hosted Scaffold CI | Actual push-to-`main` Scaffold run
[52282196091](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52282196091)
at `0c379f7` completed success on the standard `ubuntu-24.04`/`macos-15`
matrix; workflow configuration asserts architecture, CRuby 3.4.13/4.0.10,
least privilege, pinned actions, no secrets. | **PASS (actual standard-hosted run at baseline)** |
| Native CI (macOS arm64 / Linux x86-64) | Workflow configuration uses
standard GitHub-hosted runners with explicit `uname` assertions and
preserves pinned toolchain/product/package gates (offline workflow
controls pass). Actual push-to-main Native run
[52282196239](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52282196239)
at `0c379f7` completed success on both required targets after the
reconciliation scan snapshot. Final frozen-candidate native rebuild and
reverification remain NOT RUN and belong to #73. | **PASS (actual standard-hosted run at baseline) / NOT RUN (final candidate)** |
| Release candidate workflow and real-artifact dry-run | Dispatch-only
release pipeline and fail-closed build/verify/promote/publish tools are
implemented and covered by local synthetic fixture/negative-control
controls (PASS); actual workflow dispatch dry-run on GitHub is NOT RUN,
0 release runs, 0 tags, 0 releases, 0 environments (`release` environment
protection/reviewers not yet configured). | **PASS (offline controls) / NOT RUN (actual workflow E2E dry-run)** |
| #71 remaining Linux documentation/quickstart verification | CRuby-only
`docs_commands_test` controls (fresh-copy CRuby reference/quickstart
commands and documentation checks) are covered on Linux x86-64 by actual
standard-hosted Scaffold CI run
[52282196091](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52282196091)
at `0c379f7` on `ubuntu-24.04` for both CRuby 3.4.13 and 4.0.10 (PASS).
Fresh-checkout pinned-Spinel quickstart compile/run command flows remain
unverified on Linux x86-64 (macOS arm64 PASS); checklist #71 box remains
open. | **PASS (Linux CRuby docs commands via Scaffold) / NOT RUN (Linux fresh-checkout native quickstart flow)** |
| License / attribution | Maintainer decisions recorded; source/package
notice inventories pass; private-spike-derived tracked files and
private-source permissions remain an unresolved rights/decision item. | **PASS (product license/notices) / BLOCKED (private-source rights decision)** |
| M3/M4 hand-off conditions | Accepted limitations disclosed; stale M3
candidate hashes not reused; final candidate rebuild/forced re-audit
required in #73. | **PASS (conditions carried) / NOT RUN (final candidate)** |
| Repository private / no external publication | GitHub read-only
snapshot: `isPrivate: true`, `visibility: PRIVATE`, tags `[]`, releases
`[]`; no visibility/tag/release/package publication occurred. | **PASS (no unauthorized publication)** |

## B1–B8 reclassification (summary; details in #98)

No sensitive values are listed. Classification follows the
reconciliation categories: **BLOCKER** = actual secret/credential/
sensitive personal data/internal-infrastructure/private-dependency
exposure preventing public visibility; **MAINTAINER DECISION** =
publication reasonable only with explicit maintainer acceptance;
**HYGIENE** = non-sensitive metadata/documentation cleanup; **RESOLVED**
= fixed by later changes.

| Finding | Current reclassification | Rationale |
| --- | --- | --- |
| B1 tracked tree | **HYGIENE + MAINTAINER DECISION** (private-spike licensing/private-source permission is a **BLOCKER** rights gate) | No secret/credential material found; residual local paths and private names are non-secret metadata but include broken private links and provenance/licensing references that must be preserved or explicitly decided. Safe reversible doc/link cleanup applied in this PR; provenance retention and private-source rights remain decisions. |
| B2 history + commit metadata | **MAINTAINER DECISION** (remains gate-blocking until decided) | Exposes personal webmail author/committer address and historical path/private-name metadata across history; not a credential leak, but requires acceptance or explicit approved rewrite/public-mirror operation; irreversible/global operation not authorized. |
| B3 GitHub Issues/PRs/comments/reviews | **MAINTAINER DECISION** (gate-blocking until decided) | Contains local paths/private repo/CI/historical vendor references and vendor dashboard URLs; no secrets/credentials (one prose regex false positive); restricted edit/delete or sanitized mirror requires explicit approval, and decision records should be preserved. |
| B4 Actions logs/artifacts | **MAINTAINER DECISION** (gate-blocking until decided) | Retained 256 artifacts/462 run logs contain sampled local paths and historical runner metadata; no verified credentials; all bytes not sampled. Cleanup/deletion is irreversible and requires explicit approval; a sanitized mirror could avoid retaining them. |
| B5 outbound links/CI dependency | **RESOLVED (active CI dependency)** + **HYGIENE/MAINTAINER DECISION** for residual historical doc links/names | Active workflows now standard GitHub-hosted and baseline build uses public dependencies/no secrets (#72); private markdown links in decision docs converted to non-linking references in this PR; remaining historical names/provenance refs need neutralization or decision. |
| B6 repository settings/security | **MAINTAINER DECISION** (proposal-only settings change) | Active internal webhook with configured secret, Actions `allowed_actions`/SHA-pinning policy, disabled/unavailable alerts and absent protected `release` environment are settings-side security hygiene/risk items; no repository secret value in content; changes require maintainer approval, not agent action. |
| B7 embedded build-host metadata in binary strings | **HYGIENE / MAINTAINER DECISION** | Static compile-path strings, no runtime private-infrastructure access and no license blocker; normalize/strip in #73 rebuild or explicitly accept; final candidate recheck required. |
| B8 restricted evidence store | **MAINTAINER DECISION** (process checkpoint) | Detailed sensitive audit findings need a maintainer-approved off-repository store before visibility; not yet designated; no sensitive details were copied into this reconciliation or #98. |

## Safe remediation applied

- Converted two private-repository markdown links in ADR 0004 and ADR
  0005 to non-linking private references, preserving decision content
  and provenance without requiring private repository access.
- Updated living roadmap and M4 release-checklist status to reflect
  #71/#72 implementation/closure, the re-evaluated audit status and
  follow-up #98, without checking unresolved release-gate boxes or
  marking the public-visibility gate PASS.
- Added this redacted reconciliation result and redacted audit evidence;
  historical M4-D audit and licensing provenance remain preserved.
- No product source (`lib/**`, `examples/**`), version, packaging,
  license/notice text, provenance audit, toolchain pin, workflow,
  history, settings, tag, release or visibility input changed.

## Bounded conclusion

Re-evaluated after #71/#72: repository content and history contain no
secret/credential material (one GitHub prose false positive reviewed);
the active CI runner dependency is resolved; product license/notices and
hand-off limits remain recorded. The public-visibility gate remains
**FAIL/BLOCKED** because maintainer decisions for the non-secret
metadata/history/settings/private-source items (B1–B8), the restricted
evidence store and the private-spike licensing/private-source permission
are not yet recorded and irreversible operations are not authorized.
Product implementation readiness is unchanged from M3/M4 evidence with
the final candidate rebuild pending; public-visibility readiness is
**NOT READY**; release pipeline readiness is **offline PASS / actual
standard-hosted Scaffold and Native PASS at baseline / actual release
workflow dry-run NOT RUN / final candidate NOT RUN**; #73 candidate
freeze must **NOT** start until #98 decisions/remediation and remaining
verification complete.
