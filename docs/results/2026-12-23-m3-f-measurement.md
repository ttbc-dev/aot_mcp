# Experiment result: M3-F product package size, startup and runtime resource observations

Status: **PASS (observations recorded)** on the extracted product
candidate for macOS arm64 (local host and macOS 15 CI) and Linux x86-64
(CI) — these are **observations, not performance guarantees or latency
budgets**. Historical M0-F slice measurements remain separately labeled
below and are not mixed with the product candidate figures.

> **M3-G correction note (2026-12-23, #66):** later review found that
> this historical M3-F Linux peak RSS readings (~24.6 MiB, constant
> across workloads) included the forked CPython measurement parent's RSS
> via Linux `wait4` inheritance. M3-G regenerated measurements with the
> minimal Linux C launcher `tools/rss_helper.c`; see
> [2026-12-23-m3-readiness.md](2026-12-23-m3-readiness.md). The original
> M3-F observations/files above are preserved unchanged as historical
> evidence and are superseded for distribution readiness by M3-G.

Issue: #65 — M3-F: Measure product package size, startup and runtime
resource usage. Candidate source revision
`16f75d9e77ea396e8f802b5d739a87c66d7e3790` (clean tree at every candidate build; includes #79 request-ID
history cap removal, #64 clean-runtime gate, and the #65 measurement
harness with its shadow-review fixes). Frozen contract:
[m3-distribution-contract.md](../m3-distribution-contract.md).

## Reproduction

- Date: 2026-12-23
- Hosts / runner OS (platform observations kept separate):
  - local macOS arm64 — macOS 26.7.1, Darwin 25.6.0, `arm64-darwin25`,
    6 CPUs, CPython 3.14.7
  - CI `blacksmith-6vcpu-macos-15` — macOS 15.7.4, Darwin 24.6.0,
    arm64, 6 CPUs, CPython 3.14.6
  - CI `blacksmith-2vcpu-ubuntu-2404` — Ubuntu 24.04.4 LTS, Linux
    6.6.141 x86-64, 2 CPUs, CPython 3.12.3
  - CI run [51430533131](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51430533131)
    (`workflow_dispatch` on `issue-65-agent` at `16f75d9`, #21 spend
    policy; both matrix legs green)
- Source revision: `16f75d9e77ea396e8f802b5d739a87c66d7e3790` (clean tree at candidate build;
  `package.sh` refuses a dirty tree). All three legs are bound to this
  revision and the same packaged source tree SHA256
  `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`.
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`master-22e95820`), CRuby development pin 4.0.10, compatibility
  series 3.4.13, protocol `2025-11-25`. Measurement harness is ambient
  CPython (dev tool only; the product binary has no Python dependency).
  No CRuby consumer comparison was measured; no runtime-overhead claim
  is made.
- Exact commands (local macOS arm64; identical CI steps run the same
  `dist_verify.sh --check` hook on the CI-built candidate):

  ```sh
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)"
  RUBY="$RUBY" make dist
  RUBY="$RUBY" ./tools/dist_verify.sh "$(./tools/dist_name.sh)" --require \
    --check 'measurement=$RUBY "$DIST_REPO_ROOT/tools/measure_gate.rb" --from-env --require' \
    --out .tmp/m3f2-verify
  # re-verify the same archive against its recorded candidate manifest
  RUBY="$RUBY" ./tools/dist_verify.sh "$(./tools/dist_name.sh)" \
    --manifest docs/results/2026-12-23-m3-f-measurement/verification-manifest.json \
    --require \
    --check 'measurement=$RUBY "$DIST_REPO_ROOT/tools/measure_gate.rb" --from-env --require' \
    --out .tmp/m3f2-reverify
  ruby tools/dist_evidence.rb \
    --manifest docs/results/2026-12-23-m3-f-measurement/verification-manifest.json \
    --inventory docs/results/2026-12-23-m3-f-measurement/evidence-inventory.json \
    --report docs/results/2026-12-23-m3-f-measurement/verification-manifest.json \
    --report docs/results/2026-12-23-m3-f-measurement/gate-measurement.json \
    --out docs/results/2026-12-23-m3-f-measurement/evidence-aggregate.json \
    --require
  mise exec ruby@4.0.10 -- ruby tools/check.rb
  mise exec ruby@3.4.13 -- ruby tools/check.rb
  RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.0.10 -- ruby tools/product_test.rb
  RUBY="$RUBY" make native-test REQUIRE=1
  RUBY="$RUBY" make native-smoke
  RUBY="$RUBY" make dist-measure REQUIRE=1
  ```

  CI leg commands are in
  [.github/workflows/native.yml](../../.github/workflows/native.yml):
  `make dist`, then `dist_verify.sh --require` with the
  `clean-runtime`, `wire-parity` and `measurement` composable hooks
  against the same extracted tarball; evidence artifacts uploaded and
  downloaded from run 51430533131.

- Authored inputs and harness provenance (all original plain
  Python/Ruby/shell; no third-party code copied):
  - [tools/measure.py](../../tools/measure.py) — adapted from the M0-F
    slice harness (provenance in [THIRD_PARTY.md](../../THIRD_PARTY.md)):
    default product profile consumes only the exact extracted candidate
    tarball/binary/session, runs seven fresh-process workloads with
    semantic validation and hard per-sample deadlines, records raw
    samples and p95/median summaries, explicit RSS raw units plus
    `max_rss_kib` (bytes / 1024), explicit sizes, and preserves the
    historical `--profile slice` path separately.
  - [tools/measure_gate.rb](../../tools/measure_gate.rb) — composable
    `dist_verify.sh --check` hook: validates candidate identity, runs
    measurement + negative controls, checks every required reading and
    writes a `ruby-mcp-gate-report/1` report.
  - [test/cruby_only/measurement_test.rb](../../test/cruby_only/measurement_test.rb)
    — fabricated-server/package negative controls (no Spinel toolchain
    required).
  - Authored measurement inputs: the packaged
    `examples/session.jsonl` (`8b52d225…`, 559 bytes), deterministic
    generated `bulk-session.jsonl` (200 pipelined echo calls) and
    `one-call-session.jsonl` (initialize + initialized + tools/list +
    one echo `tools/call`, the dedicated contract workload 3 input);
    generators are recorded in the report and tracked copies sit beside
    each platform's report.

## Measurement method and units

- **Exact extracted candidate only**: `tools/measure_gate.rb` receives
  the SHA256-bound `DIST_TARBALL`/`DIST_BINARY`/source-tree identity
  from `dist_verify.sh`, verifies the extracted binary/tarball/source
  tree hashes and packaged session, and `tools/measure.py` extracts the
  tarball itself into an isolated temp tree and measures that extracted
  binary/session. A slice binary, rebuilt binary, mismatched hash or
  non-canonical package is rejected before measurement (unsafe tar
  member types/paths are gated before extraction).
- **Sizes** (bytes): compressed `.tar.gz` bytes, extracted native
  binary bytes, and extracted install tree bytes (sum of regular file
  bytes in the extracted candidate).
- **Workloads** (each sample is a fresh process; one warmup sample per
  workload is run and validated but excluded from the summary, with its
  raw reading retained under `warmup_samples`; OS page cache is not
  dropped):

  | Workload key | Primary metric | Definition / semantic validation |
  | --- | --- | --- |
  | `cold-start-eof` | `wall_ms` | spawn → exit with stdin EOF; exit 0, empty stdout/stderr |
  | `cold-start-initialize` | `initialize_ms` | spawn → complete initialize response line received; exact initialize result, exit 0, no extra output |
  | `idle-ping` | `ping_ms` | initialize handshake, then write `ping` → response received; exact `{}` result, exact ID/channel |
  | `reference-call-echo` | `call_ms` | initialize handshake, then write `tools/call echo` → response received; exact `echo:measure-echo` result |
  | `representative-session` | `wall_ms` | packaged `examples/session.jsonl` (initialize, initialized, tools/list, echo, word_count, status) → exit; exact 5-response transcript |
  | `initialize-list-one-call` | `wall_ms` | contract workload 3: exactly initialize + initialized + tools/list + one `tools/call` echo → exit; exact 3-response transcript; peak RSS reported in KiB |
  | `repeated-calls` | `wall_ms` | initialize + 200 pipelined fixed `echo` calls → exit; exact 201-response transcript |

- **Sampling / dispersion**: 30 measured samples per workload (`n=30`,
  one recorded warmup discarded from summaries), per-sample hard
  deadline 30 s with process-group kill. Clocks: `time.perf_counter`
  monotonic; units: milliseconds. Summaries report min, median, p95
  (nearest-rank: `ceil(0.95*n)`-th sorted value), max and mean; all raw
  samples and warmups are in each platform's `measurement-details.json`.
- **Peak RSS, KiB and exits**: `os.wait4` `ru_maxrss` per sample; Darwin
  raw unit is bytes (scale 1), Linux raw unit is KiB (scale 1024); both
  `max_rss_raw`, converted `rss_bytes` and `max_rss_kib`
  (`max_rss_bytes / 1024`) are recorded with a `rss_kib_definition`
  field, and conversions are checked per sample and summary. Every
  accepted sample has exit status 0, empty stderr and a passing semantic
  validation; rejected, wrong, missing or timed-out runs never enter a
  summary. A boundary timeout is classified only when the child was
  actually signaled.
- **Observation boundary**: these are host/runner observations with
  visible noise (especially the local macOS host), not latency budgets
  or runtime-overhead comparisons. No hard budget is set here.

## Candidate artifacts (not committed; identity recorded in manifests)

| Platform / leg | Tarball SHA256 / bytes | Extracted binary SHA256 / bytes | Extracted install bytes | Packaged session SHA256 / bytes |
| --- | --- | --- | --- | --- |
| macOS arm64 (local, macOS 26.7.1) | `a7eefc7fbbb730288dc5c55da6865434fa6b5d603f6880d93cd30fcbdfc1995e` / 1,146,946 | `3dcdc29abf5ae01df3aff53ed24eed72692f3f96f2ea34d39b684281aa1bbd4b` / 2,741,184 | 2,994,597 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` / 559 |
| macOS 15 arm64 (CI) | `332ecb6a141696cb9d4eac21eae59e42edbf8f11cb7d233a9bb4feaa1f1eb787` / 1,137,644 | `a3f1ebee7b246dddc0160feb1058b0a11b47df9bf5d9992013fbf0c257a3475d` / 2,707,824 | 2,961,239 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` / 559 |
| Linux x86-64 (CI) | `0ab0f49e4e040514e97d8bc2be76da921798dc0036eaf5e510135449cba68271` / 1,481,150 | `c3d750b5ac2d1270a65678f20983e80444695308f4f4385f38c8767a7040ba5f` / 3,729,320 | 3,982,899 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` / 559 |

Manifests and reports:
[verification-manifest.json](2026-12-23-m3-f-measurement/verification-manifest.json),
[gate-measurement.json](2026-12-23-m3-f-measurement/gate-measurement.json),
[package-manifest.json](2026-12-23-m3-f-measurement/package-manifest.json),
[macos15-verification-manifest.json](2026-12-23-m3-f-measurement/macos15-verification-manifest.json),
[macos15-gate-measurement.json](2026-12-23-m3-f-measurement/macos15-gate-measurement.json),
[linux-verification-manifest.json](2026-12-23-m3-f-measurement/linux-verification-manifest.json),
[linux-gate-measurement.json](2026-12-23-m3-f-measurement/linux-gate-measurement.json).
Each verification manifest records tarball/binary/source-tree before
and after hashes (`integrity.unchanged: true`) and the measurement check
bound to the same candidate; each gate report records both
`measurement-run` and `measurement-negative-controls` PASS bound to the
same candidate.

## Observations (macOS arm64, local host, source `16f75d9`)

Host: macOS 26.7.1 / Darwin 25.6.0 arm64, 6 CPUs, CPython 3.14.7.
`n=30` measured samples per workload (+1 recorded warmup), all exit 0,
all semantic validations PASS. Peak RSS raw unit is bytes (scale 1);
`max_rss_kib` = bytes / 1024.

| Workload | Median ms | p95 ms | Min ms | Max ms | Peak RSS raw median (bytes) | Peak RSS max (bytes) | Peak RSS median (KiB) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `cold-start-eof` | 11.434 | 50.891 | 7.093 | 59.295 | 4,259,840 | 4,276,224 | 4160.000 | PASS (observation) |
| `cold-start-initialize` | 12.919 | 29.990 | 6.753 | 30.130 | 4,358,144 | 4,390,912 | 4256.000 | PASS (observation) |
| `idle-ping` | 0.128 | 3.661 | 0.056 | 3.883 | 4,358,144 | 4,374,528 | 4256.000 | PASS (observation) |
| `reference-call-echo` | 0.371 | 7.018 | 0.174 | 8.435 | 4,489,216 | 4,521,984 | 4384.000 | PASS (observation) |
| `representative-session` | 13.726 | 40.215 | 7.914 | 51.882 | 4,603,904 | 4,636,672 | 4496.000 | PASS (observation) |
| `initialize-list-one-call` | 14.033 | 33.576 | 7.856 | 34.582 | 4,538,368 | 4,587,520 | 4432.000 | PASS (observation) |
| `repeated-calls` | 41.674 | 67.630 | 23.887 | 77.175 | 4,833,280 | 4,849,664 | 4720.000 | PASS (observation) |

Noise: host variance is visible in the raw data (e.g. the
`repeated-calls` maximum 36.609 ms vs median 15.237 ms). Raw per-sample
readings are retained in
[measurement-details.json](2026-12-23-m3-f-measurement/measurement-details.json)
and generated inputs in
[bulk-session.jsonl](2026-12-23-m3-f-measurement/bulk-session.jsonl) /
[one-call-session.jsonl](2026-12-23-m3-f-measurement/one-call-session.jsonl).
Logs: [dist-verify.log](2026-12-23-m3-f-measurement/dist-verify.log),
[check-measurement.log](2026-12-23-m3-f-measurement/check-measurement.log),
[measurement-negative-controls.log](2026-12-23-m3-f-measurement/measurement-negative-controls.log),
[reverify-against-recorded-manifest.log](2026-12-23-m3-f-measurement/reverify-against-recorded-manifest.log).

## Observations (macOS 15 arm64, CI runner, source `16f75d9`)

Host: `blacksmith-6vcpu-macos-15` (macOS 15.7.4 / Darwin 24.6.0 arm64,
6 CPUs, CPython 3.14.6). `n=30` measured samples per workload (+1
recorded warmup), all exit 0, all semantic validations PASS. Peak RSS
raw unit is bytes (scale 1); `max_rss_kib` = bytes / 1024.

| Workload | Median ms | p95 ms | Min ms | Max ms | Peak RSS raw median (bytes) | Peak RSS max (bytes) | Peak RSS median (KiB) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `cold-start-eof` | 1.865 | 2.048 | 1.763 | 2.087 | 4,259,840 | 4,259,840 | 4160.000 | PASS (observation) |
| `cold-start-initialize` | 1.818 | 2.109 | 1.710 | 2.149 | 4,325,376 | 4,325,376 | 4224.000 | PASS (observation) |
| `idle-ping` | 0.057 | 0.072 | 0.036 | 0.073 | 4,358,144 | 4,390,912 | 4256.000 | PASS (observation) |
| `reference-call-echo` | 0.103 | 0.119 | 0.077 | 0.133 | 4,538,368 | 4,571,136 | 4432.000 | PASS (observation) |
| `representative-session` | 2.127 | 2.215 | 2.031 | 2.232 | 4,571,136 | 4,571,136 | 4464.000 | PASS (observation) |
| `initialize-list-one-call` | 2.083 | 2.614 | 1.939 | 2.642 | 4,489,216 | 4,489,216 | 4384.000 | PASS (observation) |
| `repeated-calls` | 7.443 | 7.806 | 7.052 | 7.931 | 4,685,824 | 4,685,824 | 4576.000 | PASS (observation) |

Evidence:
[macos15-measurement-details.json](2026-12-23-m3-f-measurement/macos15-measurement-details.json),
[macos15-bulk-session.jsonl](2026-12-23-m3-f-measurement/macos15-bulk-session.jsonl),
[macos15-one-call-session.jsonl](2026-12-23-m3-f-measurement/macos15-one-call-session.jsonl),
[macos15-dist-verify.log](2026-12-23-m3-f-measurement/macos15-dist-verify.log),
[macos15-check-measurement.log](2026-12-23-m3-f-measurement/macos15-check-measurement.log),
[macos15-measurement-negative-controls.log](2026-12-23-m3-f-measurement/macos15-measurement-negative-controls.log).
CI verification manifest: 7/7 checks PASS (including `measurement`);
62-case evidence join PASS:
[macos15-evidence-aggregate.json](2026-12-23-m3-f-measurement/macos15-evidence-aggregate.json).

## Observations (Linux x86-64, CI runner, source `16f75d9`)

Host: `blacksmith-2vcpu-ubuntu-2404` (Ubuntu 24.04.4 LTS, Linux 6.6.141
x86-64, 2 CPUs, CPython 3.12.3). `n=30` measured samples per workload
(+1 recorded warmup), all exit 0, all semantic validations PASS. Peak
RSS raw unit is **KiB** (scale 1024); `max_rss_kib` equals raw KiB on
Linux and is bytes / 1024 on Darwin.

| Workload | Median ms | p95 ms | Min ms | Max ms | Peak RSS raw median (KiB) | Peak RSS max (KiB) | Peak RSS median (bytes) | Peak RSS median (KiB) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `cold-start-eof` | 0.925 | 0.974 | 0.898 | 1.066 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |
| `cold-start-initialize` | 0.913 | 0.973 | 0.879 | 1.005 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |
| `idle-ping` | 0.018 | 0.021 | 0.018 | 0.023 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |
| `reference-call-echo` | 0.072 | 0.139 | 0.068 | 0.146 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |
| `representative-session` | 1.264 | 1.328 | 1.232 | 1.342 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |
| `initialize-list-one-call` | 1.145 | 1.340 | 1.124 | 1.458 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |
| `repeated-calls` | 7.168 | 7.305 | 7.106 | 8.005 | 24,684 | 24,684 | 25,276,416 | 24684.000 | PASS (observation) |

Sanity check: `24,684 KiB × 1024 = 25,276,416 bytes`; the report's
`rss_scale_to_bytes: 1024`, `max_rss_bytes`, `max_rss_kib` and per-sample
conversion checks passed. Evidence:
[linux-measurement-details.json](2026-12-23-m3-f-measurement/linux-measurement-details.json),
[linux-bulk-session.jsonl](2026-12-23-m3-f-measurement/linux-bulk-session.jsonl),
[linux-one-call-session.jsonl](2026-12-23-m3-f-measurement/linux-one-call-session.jsonl),
[linux-dist-verify.log](2026-12-23-m3-f-measurement/linux-dist-verify.log),
[linux-check-measurement.log](2026-12-23-m3-f-measurement/linux-check-measurement.log),
[linux-measurement-negative-controls.log](2026-12-23-m3-f-measurement/linux-measurement-negative-controls.log).
CI verification manifest: 7/7 checks PASS (including `measurement`);
62-case evidence join PASS:
[linux-evidence-aggregate.json](2026-12-23-m3-f-measurement/linux-evidence-aggregate.json).

## Validation and negative controls

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product measurement gate bound to candidate (local) | `measurement-run` + `measurement-negative-controls` PASS bound to tarball/binary/source tree/commit; all seven workloads present with n=30, warmup=1, semantic validation, raw samples, sizes, RSS raw/bytes/KiB, sizes, committed contract workload 3 | both PASS; 7-case evidence join PASS to tarball `a7eefc7fbbb7…`, binary `3dcdc29abf5a…`, source `16f75d9` | PASS | [dist-verify.log](2026-12-23-m3-f-measurement/dist-verify.log), [verification-manifest.json](2026-12-23-m3-f-measurement/verification-manifest.json), [gate-measurement.json](2026-12-23-m3-f-measurement/gate-measurement.json), [evidence-aggregate.json](2026-12-23-m3-f-measurement/evidence-aggregate.json) |
| Re-verify same archive against recorded manifest | `--manifest` + `--require` binds recorded candidate identity and reruns measurement | PASS, candidate manifest recorded, before/after integrity unchanged | PASS | [reverify-against-recorded-manifest.log](2026-12-23-m3-f-measurement/reverify-against-recorded-manifest.log), [reverification-manifest.json](2026-12-23-m3-f-measurement/reverification-manifest.json), [reverification-gate-measurement.json](2026-12-23-m3-f-measurement/reverification-gate-measurement.json) |
| Measurement harness negative controls | malformed/failed/timeout run rejected, wrong binary rejected, unsafe archive members gated before extraction, malformed expected SHA cleanly rejected, dangling options rejected without stale outputs/nil crash, invalid args and stale report removed, missing readings rejected, unit conversion sanity | 19/19 controls PASS; `measure.py --self-test` 49/49; `measure_gate.rb --self-test` 21/21 | PASS | [measurement-negative-controls.log](2026-12-23-m3-f-measurement/measurement-negative-controls.log) |
| CI macOS 15 + Linux measurement gates | same candidate binding + required mode on both platforms | both PASS; 62-case evidence joins PASS per platform | PASS | [macos15-gate-measurement.json](2026-12-23-m3-f-measurement/macos15-gate-measurement.json), [linux-gate-measurement.json](2026-12-23-m3-f-measurement/linux-gate-measurement.json), [macos15-evidence-aggregate.json](2026-12-23-m3-f-measurement/macos15-evidence-aggregate.json), [linux-evidence-aggregate.json](2026-12-23-m3-f-measurement/linux-evidence-aggregate.json) |
| `make check` @ CRuby 4.0.10 | all green including measurement harness controls | all green | PASS | [check-cruby-4.0.10.txt](2026-12-23-m3-f-measurement/check-cruby-4.0.10.txt) |
| `make check` @ CRuby 3.4.13 | all green including measurement harness controls | all green | PASS | [check-cruby-3.4.13.txt](2026-12-23-m3-f-measurement/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 19/19 product entries PASS (separate language oracle) | 19/19 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-23-m3-f-measurement/check-cruby-4.0.10-frozen-string-literal.txt) |
| Pinned Spinel native product tests / smoke (macOS arm64) | 19/19 PASS / `smoke: PASS` | 19/19 PASS / PASS | PASS | [native-test.log](2026-12-23-m3-f-measurement/native-test.log), [native-smoke.log](2026-12-23-m3-f-measurement/native-smoke.log) |
| `make dist-measure REQUIRE=1` and standalone `measure_gate.rb` | composable hook and standalone mode both consume the same candidate | both PASS (same artifact identity) | PASS | [dist-verify.log](2026-12-23-m3-f-measurement/dist-verify.log) |

## Historical M0-F slice measurements (separately labeled)

The M0-F vertical-slice experiment (issue #7, artifact
`mcp-slice-server-0.0.0-*`, binary `bin/mcp-slice-server`, single-tool
slice server) is historical evidence and was **not** re-measured or
mixed with the product candidate above. Its recorded observations remain
in [2026-12-15-cross-platform.md](2026-12-15-cross-platform.md) and
[darwin-arm64/measure.json](2026-12-15-cross-platform/darwin-arm64/measure.json)
/ [linux-x86_64/measure.json](2026-12-15-cross-platform/linux-x86_64/measure.json)
(historical slice figures: macOS arm64 binary 537,280 B / tarball
253,019 B, n=30; Linux x86-64 binary 634,056 B / tarball 305,088 B,
n=20). The legacy `tools/measure.py --profile slice` path is preserved
for that experiment, while the product measurement gate always
consumes the exact product candidate (`mcp-example-server` + three-tool
reference session) and never measures the slice or a rebuilt binary.

## Compatibility and maintenance cost

- The product measurement path is a composable `dist_verify.sh --check`
  hook (`tools/measure_gate.rb`) and a `make dist-measure` target; it
  adds no product runtime dependency. CPython is ambient harness tooling
  only; missing Python is recorded NOT RUN and fails in required mode.
- `tools/measure.py` keeps the historical slice profile separately
  (`--profile slice`) and defaults to the product profile; the
  measurement report records the exact candidate identity, warmup/cold
  definition, clocks/units, host/runner metadata, raw samples and
  summaries so later runs can be compared without reinterpreting units.
- No performance budget, SLA, latency gate or runtime-overhead
  comparison is introduced; host noise remains visible in raw data.

## Bounded conclusion

- Recorded reproducible observations for the exact post-#79 candidate
  (`16f75d9`, packaged source tree `021212ef…`) on macOS arm64 (local
  and macOS 15 CI) and Linux x86-64 (CI): archive/binary/extracted
  install bytes, cold start/EOF, time to valid initialize, idle ping,
  reference echo call, representative list/call session, dedicated
  contract workload 3 (initialize + tools/list + one tools/call, peak
  RSS in KiB) and 200 repeated calls, with peak RSS and exit status; 30
  measured samples (+1 recorded warmup) per workload, median/p95/min/max
  and raw data.
- Actual response success and workload validation are checked
  semantically; malformed, wrong, failed, missing or timed-out runs,
  unsafe archive members, wrong binaries and missing readings are
  rejected by the negative controls and gate validators. Evidence is
  SHA256-bound to one candidate per platform and joined with the
  existing M3 gates.
- Remaining limits: observations are not guarantees or budgets; no
  CRuby consumer comparison/runtime-overhead inference was made; local
  host variance is visible; page cache was not dropped; platform
  observations are reported separately. M3 readiness/hand-off remains
  #66; no tag, release, license adoption or API freeze is implied.
