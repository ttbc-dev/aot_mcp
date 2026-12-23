# Experiment result: M3-F product package size, startup and runtime resource observations

Status: **PASS (observations recorded)** on the extracted product
candidate for macOS arm64 (local host and macOS 15 CI) and Linux x86-64
(CI) — these are **observations, not performance guarantees or latency
budgets**. Historical M0-F slice measurements remain separately labeled
below and are not mixed with the product candidate figures.

Issue: #65 — M3-F: Measure product package size, startup and runtime
resource usage. Candidate source revision
`77be0171b9406a36a5013dbe6f282eca4f97f24d` (clean tree at every
candidate build; includes #79 request-ID history cap removal, #64
clean-runtime gate, and the #65 measurement harness). Frozen contract:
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
  - CI run [51301880775](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51301880775)
    (`workflow_dispatch` on `issue-65-agent` at `77be017`, #21 spend
    policy; both matrix legs green)
- Source revision: `77be0171b9406a36a5013dbe6f282eca4f97f24d` (clean
  tree at candidate build; `package.sh` refuses a dirty tree). All
  three legs are bound to this revision and the same packaged source
  tree SHA256 `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`.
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
    --out .tmp/m3f-verify
  # re-verify the same archive against its recorded candidate manifest
  RUBY="$RUBY" ./tools/dist_verify.sh "$(./tools/dist_name.sh)" \
    --manifest docs/results/2026-12-23-m3-f-measurement/verification-manifest.json \
    --require \
    --check 'measurement=$RUBY "$DIST_REPO_ROOT/tools/measure_gate.rb" --from-env --require' \
    --out .tmp/m3f-reverify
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
  downloaded from run 51301880775.

- Authored inputs and harness provenance (all original plain
  Python/Ruby/shell; no third-party code copied):
  - [tools/measure.py](../../tools/measure.py) — adapted from the M0-F
    slice harness (provenance in [THIRD_PARTY.md](../../THIRD_PARTY.md)):
    default product profile consumes only the exact extracted candidate
    tarball/binary/session, runs six fresh-process workloads with
    semantic validation and hard per-sample deadlines, records raw
    samples and p95/median summaries, explicit RSS units, and preserves
    the historical `--profile slice` path separately.
  - [tools/measure_gate.rb](../../tools/measure_gate.rb) — composable
    `dist_verify.sh --check` hook: validates candidate identity, runs
    measurement + negative controls, checks every required reading and
    writes a `ruby-mcp-gate-report/1` report.
  - [test/cruby_only/measurement_test.rb](../../test/cruby_only/measurement_test.rb)
    — fabricated-server/package negative controls (no Spinel toolchain
    required).
  - Authored measurement inputs: the packaged
    `examples/session.jsonl` (`8b52d225…`, 559 bytes) and deterministic
    generated `bulk-session.jsonl` (200 pipelined echo calls; generator
    recorded in the report; tracked copies beside each platform's
    report).

## Measurement method and units

- **Exact extracted candidate only**: `tools/measure_gate.rb` receives
  the SHA256-bound `DIST_TARBALL`/`DIST_BINARY`/source-tree identity
  from `dist_verify.sh`, verifies the extracted binary/tarball/source
  tree hashes and the packaged session, and `tools/measure.py` extracts
  the tarball itself into an isolated temp tree and measures that
  extracted binary/session. A slice binary, rebuilt binary, mismatched
  hash or non-canonical package is rejected before measurement.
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
  | `repeated-calls` | `wall_ms` | initialize + 200 pipelined fixed `echo` calls → exit; exact 201-response transcript |

- **Sampling / dispersion**: 30 measured samples per workload (`n=30`,
  one recorded warmup discarded from summaries), per-sample hard
  deadline 30 s with process-group kill. Clocks: `time.perf_counter`
  monotonic; units: milliseconds. Summaries report min, median, p95
  (nearest-rank: `ceil(0.95*n)`-th sorted value), max and mean; all raw
  samples and warmups are in each platform's `measurement-details.json`.
- **Peak RSS and exits**: `os.wait4` `ru_maxrss` per sample; Darwin raw
  unit is bytes (scale 1), Linux raw unit is KiB (scale 1024); both
  `max_rss_raw` and converted `rss_bytes` are recorded and the
  conversion is checked per sample. Every accepted sample has exit
  status 0, empty stderr and a passing semantic validation; rejected,
  wrong, missing or timed-out runs never enter a summary.
- **Observation boundary**: these are host/runner observations with
  visible noise (especially the local macOS host), not latency budgets
  or runtime-overhead comparisons. No hard budget is set here.

## Candidate artifacts (not committed; identity recorded in manifests)

| Platform / leg | Tarball SHA256 / bytes | Extracted binary SHA256 / bytes | Extracted install bytes | Packaged session SHA256 / bytes |
| --- | --- | --- | --- | --- |
| macOS arm64 (local, macOS 26.7.1) | `204d99bebbec6679832ea80b74779eaffdf91cf1b0f5d7d266921e9814c2c6a5` / 1,154,077 | `391dcdd206060ba9135b0265316d7ebedbab465bcbb95294ad3e6fd182af7a64` / 2,757,696 | 3,011,109 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` / 559 |
| macOS 15 arm64 (CI) | `4de504e3e41ac9172c289bfe080c878035f83ef312620b086c3c670609ce975a` / 1,137,645 | `a3f1ebee7b246dddc0160feb1058b0a11b47df9bf5d9992013fbf0c257a3475d` / 2,707,824 | 2,961,239 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` / 559 |
| Linux x86-64 (CI) | `f4705bf2f7460903f6af26650d553ee3686a76fd43882ef3060a7df4ba473a87` / 1,483,760 | `c3d750b5ac2d1270a65678f20983e80444695308f4f4385f38c8767a7040ba5f` / 3,729,320 | 3,982,899 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` / 559 |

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

## Observations (macOS arm64, local host, source `77be017`)

Host: macOS 26.7.1 / Darwin 25.6.0 arm64, 6 CPUs, CPython 3.14.7.
`n=30` measured samples per workload (+1 recorded warmup), all exit 0,
all semantic validations PASS. Peak RSS raw unit is bytes (scale 1).

| Workload | Median ms | p95 ms | Min ms | Max ms | Peak RSS median (bytes) | Peak RSS max (bytes) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `cold-start-eof` | 9.779 | 12.333 | 6.724 | 15.770 | 4,276,224 | 4,308,992 | PASS (observation) |
| `cold-start-initialize` | 9.274 | 17.485 | 5.127 | 27.600 | 4,423,680 | 4,440,064 | PASS (observation) |
| `idle-ping` | 0.119 | 0.816 | 0.060 | 1.223 | 4,423,680 | 4,456,448 | PASS (observation) |
| `reference-call-echo` | 0.244 | 0.907 | 0.153 | 1.320 | 4,505,600 | 4,538,368 | PASS (observation) |
| `representative-session` | 8.261 | 12.594 | 6.386 | 14.833 | 4,603,904 | 4,653,056 | PASS (observation) |
| `repeated-calls` (200 calls) | 26.213 | 60.395 | 19.456 | 146.067 | 4,833,280 | 4,866,048 | PASS (observation) |

Noise: the local host shows noticeable variance (e.g. the
`repeated-calls` max 146.067 ms outlier and p95 60.395 ms vs median
26.213 ms); raw per-sample readings are retained in
[measurement-details.json](2026-12-23-m3-f-measurement/measurement-details.json)
and the generated input in
[bulk-session.jsonl](2026-12-23-m3-f-measurement/bulk-session.jsonl).
Logs: [dist-verify.log](2026-12-23-m3-f-measurement/dist-verify.log),
[check-measurement.log](2026-12-23-m3-f-measurement/check-measurement.log),
[measurement-negative-controls.log](2026-12-23-m3-f-measurement/measurement-negative-controls.log),
[reverify-against-recorded-manifest.log](2026-12-23-m3-f-measurement/reverify-against-recorded-manifest.log).

## Observations (macOS 15 arm64, CI runner, source `77be017`)

Host: `blacksmith-6vcpu-macos-15` (macOS 15.7.4 / Darwin 24.6.0 arm64,
6 CPUs, CPython 3.14.6). `n=30` measured samples per workload (+1
recorded warmup), all exit 0, all semantic validations PASS. Peak RSS
raw unit is bytes (scale 1).

| Workload | Median ms | p95 ms | Min ms | Max ms | Peak RSS median (bytes) | Peak RSS max (bytes) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `cold-start-eof` | 2.130 | 2.546 | 1.933 | 2.795 | 4,243,456 | 4,243,456 | PASS (observation) |
| `cold-start-initialize` | 2.250 | 2.809 | 1.959 | 2.934 | 4,308,992 | 4,308,992 | PASS (observation) |
| `idle-ping` | 0.059 | 0.072 | 0.034 | 0.073 | 4,341,760 | 4,374,528 | PASS (observation) |
| `reference-call-echo` | 0.129 | 0.161 | 0.093 | 0.176 | 4,521,984 | 4,571,136 | PASS (observation) |
| `representative-session` | 2.785 | 3.118 | 2.551 | 3.129 | 4,554,752 | 4,554,752 | PASS (observation) |
| `repeated-calls` (200 calls) | 7.928 | 9.043 | 7.672 | 9.082 | 4,669,440 | 4,669,440 | PASS (observation) |

Evidence:
[macos15-measurement-details.json](2026-12-23-m3-f-measurement/macos15-measurement-details.json),
[macos15-bulk-session.jsonl](2026-12-23-m3-f-measurement/macos15-bulk-session.jsonl),
[macos15-dist-verify.log](2026-12-23-m3-f-measurement/macos15-dist-verify.log),
[macos15-check-measurement.log](2026-12-23-m3-f-measurement/macos15-check-measurement.log),
[macos15-measurement-negative-controls.log](2026-12-23-m3-f-measurement/macos15-measurement-negative-controls.log).
CI verification manifest: 7/7 checks PASS (including `measurement`);
62-case evidence join PASS:
[macos15-evidence-aggregate.json](2026-12-23-m3-f-measurement/macos15-evidence-aggregate.json).

## Observations (Linux x86-64, CI runner, source `77be017`)

Host: `blacksmith-2vcpu-ubuntu-2404` (Ubuntu 24.04.4 LTS, Linux 6.6.141
x86-64, 2 CPUs, CPython 3.12.3). `n=30` measured samples per workload
(+1 recorded warmup), all exit 0, all semantic validations PASS. Peak
RSS raw unit is **KiB** (scale 1024); both raw and converted bytes are
shown to make the Darwin-bytes vs Linux-KiB conversion explicit.

| Workload | Median ms | p95 ms | Min ms | Max ms | Peak RSS raw median (KiB) | Peak RSS median (bytes) | Peak RSS max (bytes) | Result |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `cold-start-eof` | 1.056 | 1.735 | 0.916 | 1.889 | 23,948 | 24,522,752 | 24,522,752 | PASS (observation) |
| `cold-start-initialize` | 0.865 | 0.992 | 0.826 | 1.018 | 23,948 | 24,522,752 | 24,522,752 | PASS (observation) |
| `idle-ping` | 0.019 | 0.061 | 0.016 | 0.152 | 23,948 | 24,522,752 | 24,522,752 | PASS (observation) |
| `reference-call-echo` | 0.072 | 0.097 | 0.067 | 0.136 | 23,948 | 24,522,752 | 24,522,752 | PASS (observation) |
| `representative-session` | 1.232 | 1.443 | 1.170 | 1.552 | 23,948 | 24,522,752 | 24,522,752 | PASS (observation) |
| `repeated-calls` (200 calls) | 7.378 | 8.619 | 6.413 | 8.877 | 23,948 | 24,522,752 | 24,522,752 | PASS (observation) |

Sanity check: `23,948 KiB × 1024 = 24,522,752 bytes`; the report's
`rss_scale_to_bytes: 1024` and per-sample conversion checks passed.
Evidence:
[linux-measurement-details.json](2026-12-23-m3-f-measurement/linux-measurement-details.json),
[linux-bulk-session.jsonl](2026-12-23-m3-f-measurement/linux-bulk-session.jsonl),
[linux-dist-verify.log](2026-12-23-m3-f-measurement/linux-dist-verify.log),
[linux-check-measurement.log](2026-12-23-m3-f-measurement/linux-check-measurement.log),
[linux-measurement-negative-controls.log](2026-12-23-m3-f-measurement/linux-measurement-negative-controls.log).
CI verification manifest: 7/7 checks PASS (including `measurement`);
62-case evidence join PASS:
[linux-evidence-aggregate.json](2026-12-23-m3-f-measurement/linux-evidence-aggregate.json).

## Validation and negative controls

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product measurement gate bound to candidate (local) | `measurement-run` + `measurement-negative-controls` PASS bound to tarball/binary/source tree/commit; all six workloads present with n=30, warmup=1, semantic validation, raw samples, sizes, RSS units, p95/median | both PASS; 7-case evidence join PASS to tarball `204d99be…`, binary `391dcdd2…`, source `77be0171…` | PASS | [dist-verify.log](2026-12-23-m3-f-measurement/dist-verify.log), [verification-manifest.json](2026-12-23-m3-f-measurement/verification-manifest.json), [gate-measurement.json](2026-12-23-m3-f-measurement/gate-measurement.json), [evidence-aggregate.json](2026-12-23-m3-f-measurement/evidence-aggregate.json) |
| Re-verify same archive against recorded manifest | `--manifest` + `--require` binds recorded candidate identity and reruns measurement | PASS, candidate manifest recorded, before/after integrity unchanged | PASS | [reverify-against-recorded-manifest.log](2026-12-23-m3-f-measurement/reverify-against-recorded-manifest.log), [reverification-manifest.json](2026-12-23-m3-f-measurement/reverification-manifest.json), [reverification-gate-measurement.json](2026-12-23-m3-f-measurement/reverification-gate-measurement.json) |
| Measurement harness negative controls | malformed/failed/timeout run rejected, wrong binary rejected, missing readings rejected, stale report removed, unit conversion sanity | 13/13 controls PASS (see log); `measure.py --self-test` 45/45; `measure_gate.rb --self-test` 19/19 | PASS | [measurement-negative-controls.log](2026-12-23-m3-f-measurement/measurement-negative-controls.log) |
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
  (`77be017`, packaged source tree `021212ef…`) on macOS arm64 (local
  and macOS 15 CI) and Linux x86-64 (CI): archive/binary/extracted
  install bytes, cold start/EOF, time to valid initialize, idle ping,
  reference echo call, representative list/call session and 200
  repeated calls, with peak RSS and exit status; 30 measured samples
  (+1 recorded warmup) per workload, median/p95/min/max and raw data.
- Actual response success and workload validation are checked
  semantically; malformed, wrong, failed, missing or timed-out runs and
  wrong binaries/missing readings are rejected by the negative controls
  and gate validators. Evidence is SHA256-bound to one candidate per
  platform and joined with the existing M3 gates.
- Remaining limits: observations are not guarantees or budgets; no
  CRuby consumer comparison/runtime-overhead inference was made; local
  host variance is visible; page cache was not dropped; platform
  observations are reported separately. M3 readiness/hand-off remains
  #66; no tag, release, license adoption or API freeze is implied.
