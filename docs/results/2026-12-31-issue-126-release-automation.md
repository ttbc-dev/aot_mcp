# Result: byte-bound release candidate and separate promotion automation (issue #126)

Status: **PASS (local controls + hosted Linux/macOS scaffold CI)**;
hosted `release-candidate.yml` strict dry-run is **NOT RUN** on a branch
because GitHub only allows `workflow_dispatch` for workflows present on
the default branch (see observation table). No real tag creation,
publication, release, registry upload or security-setting change occurred.

Issue: #126 — align release automation with byte-bound candidate
promotion while preserving aot_mcp dual-channel distribution and native
verification.

## Reproduction

- Date: 2026-12-31 (UTC). Local host: macOS arm64; required hosted CI on
  standard GitHub-hosted `ubuntu-24.04` x86_64 and `macos-15` arm64.
- Pins: [docs/pins/toolchain.json](../pins/toolchain.json) — Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (CRuby `4.0.10` build
  host), CRuby development/verified `3.4.13` / `4.0.10` / `4.1.0`,
  frozen-string-literal oracle `4.1.0`, protocol `2025-11-25`.
- Branch/commit: `issue-126-agent` at code/verified commit
  `e282113ae788a6afd3a8ca59b975223b4ad4728a` (PR #127; this results
  record is committed as a docs-only evidence normalization over the
  same product/workflow code).
- Inputs/fixtures: fabricated two-target native staging + real fixture
  gem/packaging surface in
  [test/cruby_only/release_candidate_test.rb](../../test/cruby_only/release_candidate_test.rb);
  fake `gh`/`gem` executables only (no network or credentials).
- Operator contract/runbook:
  [docs/release-candidate.md](../release-candidate.md),
  [docs/m4-release-contract.md](../m4-release-contract.md) §9,
  [docs/m4-release-checklist.md](../m4-release-checklist.md) §F.

Representative local commands:

```sh
# Local CRuby 4.1.0 full scaffold check (includes new/updated controls)
mise exec ruby@4.1.0 -- ruby tools/check.rb
mise exec ruby@4.1.0 -- ruby test/cruby_only/release_candidate_test.rb
mise exec ruby@4.1.0 -- ruby test/cruby_only/public_surface_audit_test.rb

# Hosted required CI on PR #127 (Linux/macOS scaffold matrix, attempt 2)
gh run view 52971654738 --repo ttbc-dev/aot_mcp --json status,conclusion,attempt,jobs

# Hosted non-publishing promotion refusal rehearsal on the branch (no writes)
gh workflow run release.yml --repo ttbc-dev/aot_mcp --ref issue-126-agent \
  -f version=0.1.1 -f tag=v0.1.1 -f source_commit=e282113ae788a6afd3a8ca59b975223b4ad4728a \
  -f mode=release-draft -f candidate_run_id=1 \
  -f candidate_artifact_name=release-candidate-1-1 \
  -f approval_digest=$(printf '0%.0s' {1..64}) -f authorization=''
gh workflow run rubygems.yml --repo ttbc-dev/aot_mcp --ref issue-126-agent \
  -f version=0.1.1 -f tag=v0.1.1 -f source_commit=e282113ae788a6afd3a8ca59b975223b4ad4728a \
  -f mode=rubygems-publish -f candidate_run_id=1 \
  -f candidate_artifact_name=release-candidate-1-1 \
  -f approval_digest=$(printf '0%.0s' {1..64}) -f authorization=''
```

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Local full scaffold check (CRuby 4.1.0) | all syntax/smoke/probes/product/pins/gemspec/tool self-tests/public API/doc links PASS | `check: all green` (including new `release_candidate_test.rb`, updated `release_automation_test.rb`/`gem_release_test.rb`) | PASS | [test/cruby_only/release_candidate_test.rb](../../test/cruby_only/release_candidate_test.rb), [tools/check.rb](../../tools/check.rb) |
| Local candidate/promotion mock rehearsal | canonical digest, stage/verify positives and refusal controls PASS with fake `gh`/`gem`; no network/write | `release_candidate_test: PASS` — read-only validation, deterministic digest, expiry/ineligible/altered/missing-evidence/tamper refusal, wrong source/tag/run/artifact/authorization/channel refusal, annotated tag+draft only, safe retry, conflicts, downloaded bytes, RubyGems published-GitHub prerequisite/exact push/already-published/conflict/redaction, legacy path refusal | PASS | [test/cruby_only/release_candidate_test.rb](../../test/cruby_only/release_candidate_test.rb) |
| Local public-surface audit | tracked tree/reachable history audit passes with accepted metadata | `security_findings: NONE`; `public_surface_audit_test: PASS` | PASS | [tools/public_surface_audit.rb](../../tools/public_surface_audit.rb), [test/cruby_only/public_surface_audit_test.rb](../../test/cruby_only/public_surface_audit_test.rb) |
| Hosted `release-candidate.yml` strict dry-run | manual dispatch on `main` produces read-only staged approval package/digest with concrete run ID | `gh workflow run release-candidate.yml --ref issue-126-agent ...` returned `HTTP 404: workflow release-candidate.yml not found on the default branch`; branch-only dispatch is unavailable before merge, so no candidate run ID/artifact exists. Not claimed as tested. | NOT RUN | Workflow [release-candidate.yml](../../.github/workflows/release-candidate.yml); operator contract [release-candidate.md](../release-candidate.md) |
| Hosted non-publishing GitHub promotion refusal | untrusted branch/ref rejected in read-only preflight; write job skipped, no write | [run 52976144299](https://github.com/ttbc-dev/aot_mcp/actions/runs/52976144299) at `e282113`: `preflight` failed `promotion must be dispatched from refs/heads/main`; `staging-check`/`publish-draft` skipped | PASS (expected refusal; workflow conclusion failure) | [release.yml](../../.github/workflows/release.yml) |
| Hosted non-publishing RubyGems promotion refusal | untrusted branch/ref rejected in read-only preflight; OIDC publish job skipped, no upload | [run 52976147827](https://github.com/ttbc-dev/aot_mcp/actions/runs/52976147827) at `e282113`: `preflight` failed `promotion must be dispatched from refs/heads/main`; `staging-check`/`publish-gem` skipped | PASS (expected refusal; workflow conclusion failure) | [rubygems.yml](../../.github/workflows/rubygems.yml) |
| Hosted required CI (PR #127) | scaffold Linux 3.4.13/4.0.10/4.1.0 + consolidated macOS + required aggregate PASS | [run 52971654738 attempt 2](https://github.com/ttbc-dev/aot_mcp/actions/runs/52971654738) at `e282113`: Linux 3.4.13/4.0.10/4.1.0 PASS, scaffold-macos PASS (3 supported CRuby legs via `check.rb`), `scaffold-required` PASS. Attempt 1 macOS was cancelled by runner acquisition before any step (infrastructure/unverified, not PASS); manual bounded rerun attempt 2 passed. | PASS | PR #127 checks / run 52971654738 |
| Actual publication / tag / draft / RubyGems upload | not authorized for this issue; no mutation | No tag/draft/release/registry mutation performed; historical `v0.1.0`/`v0.1.1` evidence untouched | NOT RUN (non-goal) | [docs/m4-release-checklist.md](../m4-release-checklist.md) |

Statuses used: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. The
promotion refusal runs intentionally end with workflow conclusion
`failure` while the refusal behavior itself is the expected PASS; all
write jobs were skipped and no GitHub/RubyGems state was modified. The
hosted candidate dry-run is not replaced by the local mock rehearsal and
must be executed on `main` (or after merge) with the exact integrated
release source before the next publication.

## Compatibility and maintenance cost

- The new candidate/promotion path is mandatory for `v0.2.0` and any
  intervening patch release; the old same-run publication workflows and
  `release_publish.rb --execute` / `gem_release.rb publish` paths fail
  closed. Historical v0.1.0/v0.1.1 tags/assets/evidence remain immutable.
- Candidate generation is heavier (full CRuby matrix + frozen oracle +
  both native targets + gem install/wire) but runs only on manual
  dispatch, with 14-day candidate/evidence retention, 7-day package
  validity, and a single canonical approval digest binding both channels.
- `test/cruby_only/release_candidate_test.rb` adds ~40s to each CRuby
  scaffold check; no new scheduled workflow or PR trigger is added.
- RubyGems Trusted Publisher identity (`ttbc-dev/aot_mcp`,
  `rubygems.yml`, `release`) is unchanged; any required migration remains
  a maintainer-approved stop condition.

## Bounded conclusion

Local verification and mock promotion rehearsals pass for the full
byte-bound package/digest contract, negative controls, annotated tag +
draft-only GitHub promotion, safe retry/conflict handling, exact-bytes
RubyGems promotion gates and documentation. Hosted required CI
(`scaffold-linux` 3.4.13/4.0.10/4.1.0, consolidated `scaffold-macos` and
`scaffold-required`) passed at `e282113` (run 52971654738 attempt 2).
Hosted `release-candidate.yml` strict dry-run and
non-publishing full mock promotion with a real staged package remain
NOT RUN because the new workflow cannot be dispatched from a branch
before it exists on the default branch; actual publication/tag/draft
creation remains a separate maintainer-approved execution after the
actual integrated release source is ready (coordinate with #120).
