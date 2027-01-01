# Experiment result: v0.2.0-G cooperative cancellation, deadlines and interleaved input

Status: **in progress — evidence to be finalized with required native target
run/checks** (local/required-target probe battery evidence recorded below).

Issue: #118 — v0.2.0-G: Implement cooperative cancellation, deadlines, and
interleaved input handling.

## Reproduction

- Date/source revision: recorded in the final evidence log entries below.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json)
  (Spinel `22e95820`, CRuby series 3.4.13 / 4.0.10 / 4.1.0 and 4.1.0
  frozen-string-literal oracle).
- Input/fixture provenance: all product tests, fixtures, runner and
  measurement harness are original repository-authored files; no
  third-party code or fixtures were copied.

## Required #111 probe battery evidence (carried gate)

Before #118 concurrency product code shipped, the tracked #111 probe
battery (`tools/v020_probe_battery.rb` over
`docs/results/2027-01-01-v020-a-execution-model-probe/inputs/*.rb`) was
executed on both required native targets by `native.yml` dispatch run
`53133940133` at source revision
`5db61f809ef2e35e0d9382f7d89262c9df92a515`:

| Target | Platform | Compiler | Result | Evidence |
| --- | --- | --- | --- | --- |
| macOS 15 arm64 | `Darwin arm64` (`arm64-darwin24` runner) | `spinel unreleased (22e95820) [apple clang 17.0.0 (cc)]` | 17/17 PASS | [summary](2027-01-01-v020-g-cancellation-deadlines/probe-battery/darwin-arm64/summary.log), [result JSON](2027-01-01-v020-g-cancellation-deadlines/probe-battery/darwin-arm64/result.json) |
| Ubuntu 24.04 x86-64 | `Linux x86_64` (`x86_64-linux` runner) | `spinel unreleased (22e95820) [gcc 13.3.0 (cc)]` | 17/17 PASS | [summary](2027-01-01-v020-g-cancellation-deadlines/probe-battery/linux-x86_64/summary.log), [result JSON](2027-01-01-v020-g-cancellation-deadlines/probe-battery/linux-x86_64/result.json) |

All 17 tracked shapes (thread/mutex/queue, queue cleanup/memory, fiber,
condition variable signal/timed wait, multi-pipe `IO.select`,
non-blocking read, monotonic deadline, `Timeout`, signal, cancellation
polling, bounded single writer, integrated bounded loop, thread error
and kill cleanup, and Ractor negative classification) compiled/ran on
both required targets with authored #111 expected outputs. Run metadata:
[run record](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53133940133.json).

## Observations

Final per-platform product tests/CRuby checks/oracle/client/resource
evidence is completed in the final revision of this record.
