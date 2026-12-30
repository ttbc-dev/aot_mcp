# Result: consolidate macOS CRuby scaffold acquisitions (#109)

Status: **PASS on local checks and GitHub-hosted Linux + macOS CI**
(PR run `52658253923` at verified commit `2e659e2`; macOS consolidated
job PASS with all three CRuby legs and `scaffold-required` PASS). Baseline
observations are from existing read-only `gh run view` records; no runner
availability or unmeasured cost savings are claimed.

Issue: #109 — Reduce macOS hosted-runner acquisitions by consolidating
CRuby compatibility CI. Non-goals observed: no supported Ruby series or
macOS coverage removed; v0.1.0 frozen assets, Spinel pin, product
semantics, release authorization and native/packaging/clean-runtime/wire
parity gates unchanged; no plan/larger/self-hosted runner change.

## Reproduction

- Date: 2026-12-30 (UTC in GitHub Actions timestamps); local host
  macOS arm64 (`arm64-darwin25`).
- Base/head: base `origin/main` `bd20a03`; verified code/evidence commit
  `2e659e2` on PR #122 branch `issue-109-agent`.
- Verified code/evidence commit: `2e659e2` (PR run `52658253923`, all
  scaffold jobs PASS; any later shadow-fix follow-up is covered by PR CI
  checks on the new head).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): CRuby
  supported exact patches `3.4.13`/`4.0.10`/`4.1.0`, development pin
  `4.1.0`; Spinel `22e9582018369e9156ac36a2ccf599dede7916c3` with CRuby
  `4.0.10` build host; protocol `2025-11-25`.
- Exact local commands:

```sh
mise exec ruby@3.4.13 -- ruby tools/check.rb
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@4.1.0 -- ruby tools/check.rb
mise exec ruby@4.1.0 -- ruby test/cruby_only/scaffold_matrix_test.rb
mise exec ruby@4.1.0 -- ruby test/cruby_only/release_automation_test.rb
```

- CI/reproduction inputs: GitHub-hosted `ubuntu-24.04` x86-64 (Linux
  matrix) and `macos-15` arm64 (consolidated `scaffold-macos` job),
  workflow `.github/workflows/scaffold.yml` at verified commit `2e659e2`. Baseline
  and after-job observations were read via read-only `gh run view` /
  `gh api` and the `scaffold-macos-results` artifact via read-only
  `gh run download 52658253923 --name scaffold-macos-results`
  (`results.json`: aggregate PASS, per-version log paths
  `logs/3.4.13.log`, `logs/4.0.10.log`, `logs/4.1.0.log` present).
- Fixture provenance: `test/cruby_only/scaffold_matrix_test.rb` uses
  local fake exact-version Ruby executables and fabricated aggregate
  JSON; no network or external credentials.

## Baseline

Inventory of the active workflows before this change (2026-12-30,
`origin/main` `bd20a03`): `scaffold.yml` ran 6 matrix legs
(CRuby 3.4.13/4.0.10/4.1.0 x ubuntu-24.04/macos-15, 15m timeout,
push-main/pull_request head-SHA dedup), `native.yml` ran pinned-Spinet
linux-x86_64/darwin-arm64 legs + `m3-readiness` on main/manual (45m/10m),
`release.yml` ran dispatch-only preflight/build/verify/readiness/promote/
publish-draft gates, and `spinel-compatibility.yml` ran advisory
scheduled upstream probes (daily 04:17 UTC, weekly Monday 06:43 UTC).
Read-only GitHub API audit showed `main` with no branch protection or
rulesets; required-release evidence is enforced by the repository
release/M3 tooling and negative-control tests.

Representative read-only run observations:

| Observation | Run | Observed behavior |
| --- | --- | --- |
| Baseline scaffold, 6 legs | [run 52617486836 attempt 1](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52617486836/attempts/1) | Linux 3 legs PASS in ~2.5-3.3 min; macOS 4.0.10 leg started ~5 min after run creation and PASS; macOS 4.1.0 and 3.4.13 legs had zero executed steps and were cancelled after ~13-18 min (runner acquisition/capacity, not compatibility failures). That run needed a second attempt for the cancelled macOS legs; attempt 2 completed all 3 macOS legs in ~3 min each. |
| Baseline scaffold, earlier 4-leg PR run | [run 52478484376](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52478484376) | 2 macOS acquisitions + 2 Linux legs; all completed ~3 min each, run total ~3.5 min. |
| Baseline scaffold, queued/cancelled leg | [run 52609539275](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52609539275) | macOS 4.0.10 cancelled after 15 min with zero steps; rerun attempt 2 was queued and cancelled after ~22 min with zero steps. Linux legs PASSed. Recorded as infrastructure/unverified, never compatibility PASS. |
| Baseline native + readiness | [run 52617493637](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52617493637) | linux-x86_64 leg ~28.5 min, darwin-arm64 leg ~10.4 min (after queue wait); m3-readiness ~8 s PASS. |
| Baseline release candidate | [run 52510912383](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52510912383) | dispatch dry-run/release gates: preflight, build both targets, verify both targets, readiness, promote and draft publication all PASS; macOS build queued ~10 min, verify ~9.5 min. |

Baseline macOS scaffold acquisitions per workflow run: **3** (one per
supported CRuby patch), with observed queue delays from near-zero to
tens of minutes and capacity cancellations before any step executed.

## Change implemented

- `scaffold.yml`: Linux CRuby matrix remains parallel (`scaffold-linux`,
  3 legs); the three macOS legs are consolidated into one `scaffold-macos`
  job on `macos-15` that provisions 3.4.13/4.0.10/4.1.0 and runs each
  sequentially through `tools/cruby_matrix_runner.rb`; `scaffold-required`
  is a fail-closed aggregate (`if: always()`) over both jobs and the
  per-version artifact. One macOS acquisition per run.
- `tools/cruby_matrix_runner.rb`: exact version/executable verification
  per leg, isolated `GEM_HOME`/`GEM_PATH`/Bundler/`TMPDIR`/`RUBY`/`PATH`
  state, per-version logs and `results.json`, all legs attempt even after
  an earlier failure/timeout/spawn error, nonzero aggregate unless all
  expected patches from `docs/pins/toolchain.json` PASS exactly once,
  and `--out` constrained to a non-symlinked dedicated directory under
  `<repo>/.tmp/` before any cleanup.
- `tools/ci_aggregate.rb`: rejects failed/cancelled/skipped/missing job
  results and missing/incomplete/malformed/non-PASS macOS leg records,
  including missing/empty/unsafe per-version log file references.
- `test/cruby_only/scaffold_matrix_test.rb` and updated
  `test/cruby_only/release_automation_test.rb`: pins-driven matrix,
  workflow contract, per-version isolation/failure/timeout and
  fail-closed aggregation regression tests; existing release
  authorization negative controls remain in the suite.
- #103/#105 coordination: the advisory `spinel-compatibility.yml` was
  aligned with the current supported CRuby matrix (3.4.13/4.0.10/4.1.0),
  keeping the recorded CRuby 4.0.10 Spinel build host (now explicitly
  asserted with `RUBY_VERSION == 4.0.10` and cleared GEM env on build
  steps) and using the 4.1.0 frozen-string-literal oracle; its schedules
  remain staggered and serialized. `tools/spinel_compat.rb` derives
  pinned supported versions generically from pins and verifies the
  `ruby -v` reported patch matches each pinned version.
- Docs: `docs/ci-runner-policy.md` documents the inventory, mandatory vs
  advisory split, required contexts, timeout vs acquisition
  classification, #103/#105 schedule coordination and manual retry
  guidance; `CONTRIBUTING.md`, `docs/pins/toolchain.json` CI wording and
  `docs/spinel-compatibility.md` link/align with it (including the
  living-notice `CONTRIBUTING.md` digest refresh in the M4-C result).

## Before/after comparison

| Metric | Before (#103 matrix on main) | After (#109 consolidated) |
| --- | --- | --- |
| macOS scaffold acquisitions per workflow run | 3 | 1 (observed on PR CI run `52658253923`; one `scaffold-macos` job, 8m19s execution after ~10m10s queue) |
| Supported CRuby patch coverage | 3.4.13, 4.0.10, 4.1.0 | unchanged |
| Linux scaffold parallel legs | 3 | 3 unchanged |
| Consolidated macOS job timeout | per-leg 15m | 30m job / 480s per-leg executing-job bound (not an acquisition fix) |
| Queue behavior | observed queued/cancelled before steps | observed ~10m10s queue before the single macOS job started; no availability guarantee |

## Verification observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Pins-driven matrix and workflow contract | exact 3 supported patches, one macOS job, aggregate | regression suite PASS | PASS | `ruby tools/check.rb` on CRuby 3.4.13/4.0.10/4.1.0 (local) |
| Runner all-pass / early fail / missing / mismatch / timeout | isolated state, later legs execute, aggregate fail closed | fixture tests PASS | PASS | `test/cruby_only/scaffold_matrix_test.rb` |
| Aggregate tool negative controls | failed/skipped/cancelled/missing/incomplete rejected | all rejected | PASS | `test/cruby_only/scaffold_matrix_test.rb` |
| Release/native/packaging gates and authorization | unchanged and fail closed on missing/failed evidence | existing release automation negative controls PASS | PASS | `test/cruby_only/release_automation_test.rb` |
| GitHub-hosted Linux CI on PR run `52658253923` (verified commit `2e659e2`) | CRuby 3.4.13/4.0.10/4.1.0 parallel matrix PASS | 3.4.13 PASS (3m05s), 4.0.10 PASS (3m16s), 4.1.0 PASS (3m01s) | PASS | [run](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52658253923) |
| GitHub-hosted macOS CI on PR run `52658253923` (verified commit `2e659e2`) | one macOS arm64 acquisition runs 3.4.13/4.0.10/4.1.0 sequentially PASS with artifact logs/results | `scaffold-macos` PASS (8m19s execution after ~10m10s queue); artifact `results.json` aggregate PASS, per-version 3.4.13/4.0.10/4.1.0 PASS logs present | PASS | [macOS job](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52658253923/job/162959859621) |
| GitHub-hosted scaffold aggregate on PR run `52658253923` | required aggregate fails closed unless both jobs + all per-version records PASS | `scaffold-required` PASS (7s); run total 18m39s | PASS | [aggregate job](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52658253923/job/162968367254) |

## Compatibility and maintenance cost

Consolidating macOS legs trades three parallel macOS queue waits for one
serial ~10-12 minute executing job; it does not guarantee faster total
runtime or runner availability. Adding or changing a supported Ruby
patch requires coordinated updates to pins, workflow provisioning/legs,
aggregate expected versions and the regression tests. Linux coverage
stays parallel, and no native/release gate is weakened or run on extra
macOS jobs.

## Bounded conclusion

Local contract and fixture verification proves exact per-version
execution, state isolation, non-masking failure aggregation and preserved
gates. Baseline records show 3 macOS scaffold acquisitions/run plus
observed queue/capacity cancellations; PR run `52658253923` observed one
macOS acquisition/run (target met) with a ~10m10s queue before the
executing job and 8m19s consolidated job duration. Queue behavior remains
environment-dependent and is not guaranteed. Queue availability and
unmeasured cost savings are not guaranteed.
