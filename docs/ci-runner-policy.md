# CI runner policy and workflow inventory

Status: current policy and inventory (issues #109, #126). The mandatory gates
and release-authorization rules in [m4-release-contract.md](m4-release-contract.md)
and [m4-release-checklist.md](m4-release-checklist.md) remain
authoritative; this page records how the workflows are structured and
how runner capacity/acquisition failures are classified.

## Workflow inventory

All workflows use standard GitHub-hosted runners for the required
architectures (`ubuntu-24.04` Linux x86-64, `macos-15` macOS 15 arm64),
assert the actual `uname -s`/`uname -m` architecture, pin actions to full
commit SHAs, use least-privilege permissions with workflow-level
`contents: read` (the only write scopes are `release.yml`'s
`publish-draft` job, which requires `contents: write` inside the
protected `release` environment, and `rubygems.yml`'s `publish-gem` job,
which requires `id-token: write` inside the protected `release`
environment for short-lived RubyGems trusted-publishing credentials),
require no repository secrets on public test gates, and
disable dependency caches.

| Workflow | Triggers | Jobs (timeout) | Ruby coverage / role |
| --- | --- | --- | --- |
| `scaffold.yml` | `push` to `main`, `pull_request`; head-SHA concurrency with cancel-in-progress (#21) | `scaffold-linux` matrix (15m), `scaffold-macos` (30m), `scaffold-required` aggregate (10m) | CRuby 3.4.13 / 4.0.10 / 4.1.0; `ruby tools/check.rb`; mandatory cheap gate |
| `native.yml` | `push` to `main` (`docs/**` ignored), `workflow_dispatch`; head-SHA concurrency with cancel-in-progress (#21) | `native` matrix `linux-x86_64`/`darwin-arm64` (45m), `m3-readiness` (10m) | Exact pinned Spinel `22e95820`, CRuby build host 4.0.10, wire parity across 3.4.13/4.0.10/4.1.0; mandatory native/distribution gate |
| `release-candidate.yml` | `workflow_dispatch` only on trusted `main` (default strict read-only `dry-run`; optional dry-run-only `candidate_override` for branch infrastructure rehearsal, never publication eligible); per-version/source concurrency without cancellation | `preflight` (15m), `verify-cruby` matrix 3.4.13/4.0.10/4.1.0 (25m), `verify-oracle` 4.1.0 frozen-string-literal (25m), `candidate-gem` (75m), `build-native` matrix (60m), `verify-native` matrix (45m), `native-readiness` (10m), `native-stage` (15m), `stage-package` (20m) | Read-only candidate generation: exact version/tag/source/toolchain, required CRuby matrix + frozen oracle + pinned Spinel/native/clean-runtime/wire/interop/packaging/license checks, both native targets, real RubyGem build/install tests, and one canonical byte-bound approval package/digest binding both channels; no tag/release/asset/registry mutation; mandatory before any release promotion |
| `release.yml` | `workflow_dispatch` only; per-version/source/approval-digest concurrency without cancellation | `preflight` (15m), `staging-check` (15m), `publish-draft` (write + protected `release` environment, 15m) | Separate GitHub draft promotion: consumes the exact previous `release-candidate.yml` run/attempt/artifact by identity + approval digest, creates an annotated tag at the approved commit and a DRAFT release only (never final publication), safe-retry/mismatch fail-closed; mandatory for GitHub release draft creation |
| `rubygems.yml` | `workflow_dispatch` only; per-version/source/approval-digest concurrency without cancellation (#104/#126) | `preflight` (15m), `staging-check` (15m), `publish-gem` (`id-token: write` + protected `release` environment, 15m) | Separate RubyGems promotion: consumes the exact previous candidate artifact + channel authorization, requires the matching GitHub release to be already published, retains `ttbc-dev/aot_mcp` / `rubygems.yml` / `release` OIDC Trusted Publishing and pushes only exact staged gem bytes (never overwrite/yank/auto-republish); mandatory for RubyGems publication |
| `spinel-compatibility.yml` | Staggered schedules (`17 4 * * *` daily master, `43 6 * * 1` weekly stable) + `workflow_dispatch`; serialized concurrency without cancellation | `discover` (10m), `probe` matrix `linux-x86_64`/`darwin-arm64` (60m), `summary` (10m) | Advisory upstream Spinel probe; three-CRuby product/oracle checks (`3.4.13`/`4.0.10`/`4.1.0`, Spinel build host 4.0.10, oracle 4.1.0); never substitutes for mandatory gates |

Existing deduplication/cost controls (#21) remain in place: `scaffold.yml`
and `native.yml` cancel duplicate same-head-SHA runs and keep `push`
bounded to `main` so a push and pull request do not both run for PR
heads; heavy native legs stay off pull requests and ignore docs-only
pushes to main; all workflows avoid dependency caches.

### Consolidated macOS scaffold execution

The Linux CRuby matrix remains parallel (one Ubuntu leg per supported
CRuby patch). The macOS arm64 CRuby compatibility legs are consolidated
into one `scaffold-macos` job: `ruby/setup-ruby` provisions the exact
patches 3.4.13, 4.0.10 and 4.1.0 once, records each resolved executable,
and `tools/cruby_matrix_runner.rb` runs each exact version sequentially.

The consolidated run preserves every command and check
(`ruby tools/check.rb`) and:

- verifies each executable exists and reports the exact expected
  `RUBY_VERSION` (a mismatch fails that required leg);
- gives every version isolated `GEM_HOME`/`GEM_PATH`, Bundler paths
  (`BUNDLE_PATH`, `BUNDLE_USER_HOME`, `BUNDLE_APP_CONFIG`), `TMPDIR`/`TMP`/
  `TEMP`, `RUBY`, isolated `PATH` prefix and unset ambient `RUBYOPT`/`RUBYLIB`
  so versions cannot contaminate each other;
- writes per-version logs and a machine-readable
  `.tmp/scaffold-macos/results.json`, uploaded as the
  `scaffold-macos-results` artifact, and prints each version's log with a
  distinct marker;
- continues running later versions when an earlier version fails or
  times out, and exits nonzero unless every expected supported version is
  present exactly once and records PASS.

The expected patch list is read from
[pins/toolchain.json](pins/toolchain.json) (`cruby.supported_series` plus
the development pin), so a pins change without the matching workflow and
tests fails closed. `scaffold-required` runs with `if: always()`, depends
on both `scaffold-linux` and `scaffold-macos`, downloads the macOS result
artifact and runs `tools/ci_aggregate.rb`. Any job result other than
`success` (failed, cancelled, skipped or missing), missing/incomplete/
malformed macOS results, a non-PASS or skipped/mismatched/timed-out leg,
duplicate legs or unexpected legs fail the aggregate. No
`continue-on-error`, shell pipeline or partial summary can mask a
required check.

### Timeouts and acquisition classification

The consolidated macOS job timeout is 30 minutes: a bounded executing-job
limit for three sequential ~3-4 minute scaffold legs plus Ruby
provisioning, with a 480-second per-leg bound inside
`tools/cruby_matrix_runner.rb`. Linux legs keep the 15-minute bound.
This is not a fix for GitHub-hosted runner acquisition/capacity limits
and must not be raised as though it were.

A job queued for a runner, or cancelled before any step executes, is an
infrastructure/acquisition outcome, not a compatibility result. Record
it as queued/cancelled/infrastructure/unverified — **not a compatibility PASS**.
Similarly a skipped or not-run required leg is missing evidence
and fails the aggregate. Distinguish this from an executing-job timeout
(steps ran and the bounded job/leg timeout fired), which is reported as
`TIMEOUT` and also fails the required gate.

## Required status-check contexts and authorization

The intended required scaffold status-check contexts are:

- `scaffold-linux (ubuntu-24.04, Linux, x86_64, 3.4.13)`
- `scaffold-linux (ubuntu-24.04, Linux, x86_64, 4.0.10)`
- `scaffold-linux (ubuntu-24.04, Linux, x86_64, 4.1.0)`
- `scaffold-macos`
- `scaffold-required` (aggregate context that rejects missing/failed/skipped/cancelled evidence)

The existing native contexts (`native (...)` and `m3-readiness`) are
unchanged; release workflow job contexts are `preflight`, `staging-check`
and `publish-draft` (GitHub) / `publish-gem` (RubyGems) plus the
`release-candidate.yml` candidate contexts, replacing the historical
same-run `build`/`verify`/`promote`/`publish-draft` path (issue #126). The previous per-leg contexts `scaffold (ubuntu-24.04, ...)` (Linux)
and `scaffold (macos-15, ...)` (macOS) are intentionally replaced by the
new `scaffold-linux (ubuntu-24.04, ...)` contexts plus the single
`scaffold-macos` context and `scaffold-required`; replace them
deliberately wherever branch protection is configured. At the 2026-12-30
read-only repository audit, `main` had no branch protection or rulesets
configured, so no server-side required-status-check setting was changed
in this issue. Release authorization remains fail-closed in repository
tooling and tests: `tools/release_promote.rb`, `tools/release_publish.rb`,
`tools/m3_readiness_gate.rb` and their negative controls reject missing,
failed, TIMEOUT, NOT RUN or SKIPPED required evidence and
unauthenticated/unauthorized publication.

## Schedule coordination (#103/#105) and manual retry

- Ruby 4.1 support (#103) added the third scaffold matrix dimension and
  no new scheduled workflow.
- The advisory upstream probe (#105) is the only scheduled workflow:
  daily master discovery at 04:17 UTC and weekly stable discovery on
  Monday at 06:43 UTC. The two schedules are off-peak, distinct and
  serialized by its own concurrency group (`cancel-in-progress: false`);
  it does not overlap its own evidence runs.
- GitHub Actions concurrency groups are repository/workflow scoped; do
  not assume they enforce an organization-wide runner queue or capacity.
  Native heavy legs stay on main pushes/manual dispatch with `docs/**`
  ignored, and no redundant schedule or PR trigger is added.
- Manual retry guidance: if a run is queued/cancelled before steps
  execute (runner acquisition/capacity), re-run the failed job or dispatch
  the workflow again manually after capacity recovers. Do not classify
  the cancelled attempt as PASS. For scheduled upstream probes use
  `workflow_dispatch` (with `force_verify=true` when a fresh build is
  required). Release candidate runs use the same exact approved inputs;
  release authorization is never bypassed because a runner was
  unavailable, and a retry that would change approved source/bytes
  requires a new candidate run + approval package/digest. Promotion
  safe retry reuses the exact approved artifact/authorization and
  verifies an existing matching annotated tag/draft (or stops on
  conflict). Retries are manual and bounded — no unbounded automatic
  retry loop or larger/self-hosted runner migration exists in this
  policy.

## Mandatory gates versus advisory upstream probe

Mandatory checks are the PR/main scaffold gate (`scaffold-linux`,
`scaffold-macos`, `scaffold-required`), the pinned-Spinel native legs and
`m3-readiness` on main/manual dispatch, the read-only
`release-candidate.yml` staged approval package/digest gates, and the
separate GitHub draft (`release.yml`) / RubyGems (`rubygems.yml`)
promotion gates for release authorization. These
must pass on their exact supported matrix and required targets; a
queued/cancelled/not-run result is unverified and blocks the claim.

The upstream Spinel compatibility workflow (#105) is **advisory** only.
Its schedules and manual dispatch gather evidence about upstream
movement for a reviewed pin-promotion change; it is not a required
status check, never edits pins/assets, and its PASS/SKIPPED/FAIL/
CANCELLED/UNKNOWN statuses are reported in
[spinel-compatibility.md](spinel-compatibility.md). A successful advisory
probe never replaces mandatory native/release verification.

## Maintenance approach

When supported CRuby series or exact patches change:

1. Update [pins/toolchain.json](pins/toolchain.json) and the support
   policy/result documentation.
2. Update the exact `ruby/setup-ruby` provisioning steps in
   `scaffold.yml`, `native.yml`, `release-candidate.yml` and
   `spinel-compatibility.yml` (keeping the separate Spinel build host
   recorded in the pins).
3. Update `tools/cruby_matrix_runner.rb` expected list only through the
   pins file; update the Linux matrix, the macOS consolidated `--leg`
   arguments, and `tools/ci_aggregate.rb --expected-versions` together.
4. Update the workflow/contract regression tests in
   `test/cruby_only/scaffold_matrix_test.rb` and
   `test/cruby_only/release_automation_test.rb`, then run all supported
   CRuby checks and both mandatory native targets before release claims.

Keep macOS coverage and every supported Ruby series in the required
matrix; reduce runner acquisitions by consolidating work, not by dropping
coverage, weakening gates or assuming runner availability.
