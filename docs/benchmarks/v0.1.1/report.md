# aot_mcp v0.1.1 official performance benchmark report

Status: **PASS (observations recorded)** for the published `aot_mcp` v0.1.1
example server on macOS arm64 and Linux x86_64. Issue:
[#139](https://github.com/ttbc-dev/aot_mcp/issues/139).

These are reproducible performance observations for a fixed release and
toolchain, not performance guarantees, budgets, or release gates. Direct
CRuby-vs-Spinal comparisons are made only within each platform; macOS and Linux
absolute values are not compared to claim OS/CPU superiority.

## Comparison objects and fixed source

The official run uses the frozen **v0.1.1 release** source and published
artifacts, not a later `main` commit and not locally recompiled binaries.

| Item | Recorded value |
| --- | --- |
| Tag / version | `v0.1.1` / `0.1.1` |
| Source commit | `3298425be4127a0bd43b8f968291064de041306c` |
| Packaged source closure SHA256 | `46d1534f4dd7be37d1f978b1fd6ee4bdc064e9d2576794aa1bf2bc8e983638da` |
| Release manifest SHA256 | `4ddcb53383f6a8ea415c990655d56b3394de0a4df22a8902b14fc37ff89f9855` |
| Packaged example session SHA256 | `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` |
| Example server source SHA256 | `95e5f0735cdd61d548391a20e395345a2ad71f598ef3de905be8ba00eebe4ffe` |
| Protocol revision | `2025-11-25` |
| CRuby 4.1.0 (both platforms) | `ruby 4.1.0 (2026-12-25 revision 149c31e378) +PRISM` |
| Spinel pin | `master-22e95820` / `22e9582018369e9156ac36a2ccf599dede7916c3` |
| Toolchain pins file | [docs/pins/toolchain.json](../../pins/toolchain.json) |

Artefacts measured (all downloaded from the published GitHub Release and/or
RubyGems and SHA256-verified against the release manifest / `SHA256SUMS`):

| Artefact | macOS arm64 | Linux x86_64 |
| --- | --- | --- |
| Release archive | `mcp-example-server-0.1.1-darwin-arm64.tar.gz` 1,133,847 B, SHA256 `d7cd098e…7e9c` | `mcp-example-server-0.1.1-linux-x86_64.tar.gz` 1,555,800 B, SHA256 `22f242f9…f179` |
| Extracted native binary | 2,708,160 B, SHA256 `75ccbf16…54e` | 3,815,336 B, SHA256 `c3258c16…a4a` |
| Published ruby gem | `aot_mcp-0.1.1.gem` 95,744 B, SHA256 `b6c23331…937d` (same artifact for both platforms) | same |
| Release-build Spinel compiler version string | `spinel unreleased (22e95820) [apple clang 17.0.0 (cc)]` | `spinel unreleased (22e95820) [gcc 13.3.0 (cc)]` |
| Archive build command (from packaged manifest) | `spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server` | same |

Comparison objects on each platform:

- **CRuby**: CRuby 4.1.0 executing `examples/stdio_server.rb` from the v0.1.1
  packaged source closure in the matching release archive.
- **Spinel AOT**: the published `bin/mcp-example-server` native binary extracted
  from the same archive (no embedded Ruby interpreter).

Both runtimes used the same packaged source/examples/session files and the same
MCP wire inputs.

## Environments

Full machine-readable metadata (toolchain, CRuby build info, artifacts, dynamic
library dependencies, harness identity, system load, cleared environment, and
limits) is in each platform's `environment.json`; hostnames, IP addresses, SSH
details, and credentials are intentionally omitted.

| Field | macOS arm64 | Linux x86_64 |
| --- | --- | --- |
| Measurement date (UTC) | 2027-01-01 22:07 | 2027-01-01 21:46 |
| Host / CPU | Mac17,5, Apple A18 Pro, 6 logical CPUs | Ubuntu 24.04.5 LTS virtual private server, AMD EPYC Processor (with IBPB), 4 assigned vCPUs |
| Memory | 8,589,934,592 B total | 8,326,914,048 B total |
| Kernel / OS | macOS 26.7.1, Darwin 25.6.0 arm64 | Linux 6.8.0-155-generic, x86_64 |
| CRuby build | `ruby 4.1.0 (2026-12-25 revision 149c31e378) +PRISM [arm64-darwin25]` (clang) | `ruby 4.1.0 (2026-12-25 revision 149c31e378) +PRISM [x86_64-linux]` (cc) |
| Measurement harness | commit `bf258e4…`, Python 3.14.7, CPython | commit `bf258e4…`, Python 3.12.3, CPython |
| 1-minute load snapshots | 3.505 before → max 3.737 → 3.617 after | 0.105 before → max 0.96 → 0.96 after |
| CPU steal time | not exposed on Darwin | 0.0% (0 steal ticks / 48,851 total ticks) |
| Isolation / background notes | shared development Mac; load guard `--max-load1 6.0`; other agent/system processes present | isolated benchmark directory and isolated user-local CRuby 4.1.0 install; existing services untouched; load guard `--max-load1 1.0` |

The Linux host's load rose during the run because a single active CRuby
measurement process is roughly one runnable task on a 4-vCPU host; no other
benchmark or service workload ran and steal time was zero. On the shared macOS
host, the official run was deferred until the load-average guard passed; the
earlier stricter-guard attempt aborted before collecting any sample.

## Method

The full method is in [../methodology.md](../methodology.md). In summary:

- **1,260 trials per platform**: 6 workloads × 2 runtimes × (5 warmup + 100 valid
  measured samples). All observed attempts were valid; failure rate **0.0%**
  everywhere. All warmups and measured attempts (including extra failure rows
  if any) are in `raw-results.jsonl`; no outliers were removed.
- **Balanced order**: CRuby and Spinel AOT alternate first position every
  warmup and measured round. Every sample launches a fresh server process.
- **Timing**: `time.perf_counter` monotonic clock, milliseconds; 30 s per-sample
  hard deadline with process-group kill; validation of exact MCP response
  contents, IDs/channels, reply count/order, exit status 0, and empty stderr
  before any sample may enter a summary.
- **Functional parity first**: before timing, the v0.1.1 authored wire matrix
  (`tools/dist_wire_driver.rb`, 10 cases) and the packaged representative session
  were run on both runtimes by `tools/benchmark.py parity`. Every case PASSed on
  both runtimes with identical normalized JSON responses; `tools/benchmark.py
  run` refuses to measure unless the parity report is PASS and bound to the same
  source commit/tree and artifact hashes.
- **Metrics**: min, median, p95 (nearest-rank), max, mean, IQR (nearest-rank
  p75 − p25), and n; peak RSS per measured server process (`wait4` `ru_maxrss`;
  Linux via `tools/rss_helper.c` minimal launcher, raw KiB × 1024; Darwin raw
  bytes × 1; normalized KiB = bytes / 1024); distribution sizes in bytes.
- **Page cache**: not dropped; results are fresh-process observations with
  recorded warmups, not cold-cache measurements. Compilation time is excluded
  (published binaries used as shipped).
- **Raw-regenerable summaries**: deleting and regenerating each `summary.json`
  from `raw-results.jsonl` alone produced a byte-identical file on both
  platforms (`benchmark.py summarize`).
- **Harness reuse**: `tools/measure.py` and `tools/rss_helper.c` were reused
  unchanged; only the thin `tools/benchmark.py` orchestration layer was added
  (commit `bf258e47b92dacf0089317265c897bc6c0a26d53`, SHA256
  `a7befcfbef9304dccf762a865bfc60083ad621f4dca7756b38b9ae4f08011e81`).
  No product source or protocol changed; no performance gate was added.
  `python3 tools/benchmark.py --self-test` passes 9/9 checks.

## Functional parity

| Platform | Wire matrix cases (CRuby / AOT) | Normalized response diffs | Representative session equal | Exact stdout bytes equal | Parity evidence |
| --- | --- | --- | --- | --- | --- |
| macOS arm64 | 10/10 PASS / 10/10 PASS | 0 | yes (5 responses) | yes | [parity.json](macos-arm64/parity.json) |
| Linux x86_64 | 10/10 PASS / 10/10 PASS | 0 | yes (5 responses) | yes | [parity.json](linux-x86_64/parity.json) |

## Results — macOS arm64

Raw data: [macos-arm64/raw-results.jsonl](macos-arm64/raw-results.jsonl);
summary: [macos-arm64/summary.json](macos-arm64/summary.json);
environment: [macos-arm64/environment.json](macos-arm64/environment.json).

### Execution time (ms, n = 100 valid samples each; 5 warmups excluded)

| Workload | CRuby median (p95; min–max; IQR) | Spinel AOT median (p95; min–max; IQR) | Median delta (CRuby − AOT) | CRuby / AOT | Reduction `(CRuby − AOT)/CRuby` |
| --- | --- | --- | --- | --- | --- |
| `process-start-exit` (5.1) | 42.672 (47.409; 38.661–49.170; 2.761) | 5.855 (8.041; 4.385–9.875; 1.880) | 36.817 | 7.29× | 86.28% |
| `startup-initialize` (5.2) | 42.706 (47.520; 36.633–51.195; 3.371) | 5.934 (8.081; 3.871–9.217; 2.102) | 36.772 | 7.20× | 86.10% |
| `representative-session` (5.3) | 44.311 (48.181; 39.754–51.527; 3.120) | 6.236 (8.699; 4.736–9.286; 1.766) | 38.075 | 7.11× | 85.93% |
| `post-init-ping` (5.4) | 0.124 (0.206; 0.097–0.243; 0.018) | 0.070 (0.090; 0.045–0.138; 0.013) | 0.054 | 1.77× | 43.55% |
| `post-init-echo` (5.4) | 0.288 (0.515; 0.202–0.563; 0.062) | 0.138 (0.220; 0.078–0.338; 0.039) | 0.150 | 2.09× | 52.08% |
| `repeated-calls-200` (5.5, post-init 200 calls) | 40.888 (46.309; 30.457–58.716; 3.722) | 13.918 (16.836; 9.314–17.526; 1.756) | 26.970 | 2.94× | 65.96% |

Repeated-call timing split (macOS arm64, median):

| Metric | CRuby | Spinel AOT | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| Full process wall (spawn → exit, includes startup/shutdown) | 85.909 ms | 20.321 ms | 4.23× | 76.35% |
| Post-initialize 200 calls (`post_init_calls_ms`) | 40.888 ms | 13.918 ms | 2.94× | 65.96% |
| Per-call response (`per_call_ms`) | 0.204 ms | 0.070 ms | 2.91× | 65.69% |
| Startup to initialize inside repeated-call process | 43.389 ms | 5.697 ms | 7.62× | 86.87% |

### Peak RSS (KiB per measured process, n = 100; raw Darwin bytes, normalized bytes / 1024)

| Workload | CRuby median (p95; min–max) | Spinel AOT median (p95; min–max) | Median delta | CRuby / AOT | Reduction |
| --- | --- | --- | --- | --- | --- |
| `process-start-exit` | 20,208 (20,368; 19,824–20,528) | 4,064 (4,064; 4,064–4,080) | 16,144 KiB | 4.97× | 79.89% |
| `startup-initialize` | 20,336 (20,576; 19,952–20,688) | 4,176 (4,176; 4,160–4,192) | 16,160 KiB | 4.87× | 79.46% |
| `representative-session` | 20,720 (21,024; 20,336–21,152) | 4,384 (4,432; 4,384–4,432) | 16,336 KiB | 4.73× | 78.84% |
| `post-init-ping` | 20,320 (20,544; 19,936–20,704) | 4,176 (4,176; 4,160–4,192) | 16,144 KiB | 4.87× | 79.45% |
| `post-init-echo` | 20,360 (20,608; 20,000–20,784) | 4,304 (4,352; 4,288–4,352) | 16,056 KiB | 4.73× | 78.86% |
| `repeated-calls-200` | 24,480 (24,720; 24,096–24,832) | 4,416 (4,448; 4,400–4,448) | 20,064 KiB | 5.54× | 81.96% |

## Results — Linux x86_64

Raw data: [linux-x86_64/raw-results.jsonl](linux-x86_64/raw-results.jsonl);
summary: [linux-x86_64/summary.json](linux-x86_64/summary.json);
environment: [linux-x86_64/environment.json](linux-x86_64/environment.json).

### Execution time (ms, n = 100 valid samples each; 5 warmups excluded)

| Workload | CRuby median (p95; min–max; IQR) | Spinel AOT median (p95; min–max; IQR) | Median delta (CRuby − AOT) | CRuby / AOT | Reduction `(CRuby − AOT)/CRuby` |
| --- | --- | --- | --- | --- | --- |
| `process-start-exit` (5.1) | 117.277 (151.641; 94.493–200.540; 17.603) | 11.293 (27.073; 7.424–83.211; 6.368) | 105.984 | 10.38× | 90.37% |
| `startup-initialize` (5.2) | 108.624 (137.543; 84.695–189.365; 17.727) | 8.316 (14.836; 5.539–23.270; 2.509) | 100.308 | 13.06× | 92.34% |
| `representative-session` (5.3) | 113.152 (139.047; 96.143–168.963; 10.902) | 11.322 (18.203; 8.468–25.661; 3.381) | 101.830 | 9.99× | 89.99% |
| `post-init-ping` (5.4) | 0.514 (1.684; 0.334–2.327; 0.474) | 0.347 (1.218; 0.121–1.656; 0.390) | 0.167 | 1.48× | 32.49% |
| `post-init-echo` (5.4) | 1.223 (2.471; 0.783–3.943; 0.600) | 0.553 (1.683; 0.294–2.945; 0.492) | 0.670 | 2.21× | 54.78% |
| `repeated-calls-200` (5.5, post-init 200 calls) | 238.007 (354.457; 170.707–459.921; 48.954) | 131.632 (191.088; 83.026–293.681; 35.856) | 106.375 | 1.81× | 44.69% |

Repeated-call timing split (Linux x86_64, median):

| Metric | CRuby | Spinel AOT | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| Full process wall (spawn → exit, includes startup/shutdown) | 351.873 ms | 145.331 ms | 2.42× | 58.70% |
| Post-initialize 200 calls (`post_init_calls_ms`) | 238.007 ms | 131.632 ms | 1.81× | 44.69% |
| Per-call response (`per_call_ms`) | 1.190 ms | 0.658 ms | 1.81× | 44.71% |
| Startup to initialize inside repeated-call process | 104.829 ms | 8.276 ms | 12.67× | 92.11% |

### Peak RSS (KiB per measured process, n = 100; raw Linux KiB, normalized bytes / 1024)

| Workload | CRuby median (p95; min–max) | Spinel AOT median (p95; min–max) | Median delta | CRuby / AOT | Reduction |
| --- | --- | --- | --- | --- | --- |
| `process-start-exit` | 16,212 (16,468; 15,952–16,472) | 7,360 (7,488; 7,228–7,488) | 8,852 KiB | 2.20× | 54.60% |
| `startup-initialize` | 16,216 (16,468; 15,956–16,472) | 7,360 (7,488; 7,352–7,488) | 8,856 KiB | 2.20× | 54.61% |
| `representative-session` | 16,724 (16,980; 16,468–16,984) | 7,360 (7,488; 7,352–7,488) | 9,364 KiB | 2.27× | 55.99% |
| `post-init-ping` | 16,340 (16,596; 16,084–16,596) | 7,482 (7,488; 7,352–7,488) | 8,858 KiB | 2.18× | 54.21% |
| `post-init-echo` | 16,340 (16,596; 16,080–16,600) | 7,480 (7,488; 7,352–7,488) | 8,860 KiB | 2.18× | 54.22% |
| `repeated-calls-200` | 20,692 (20,944; 20,440–20,952) | 7,420 (7,488; 7,352–7,488) | 13,272 KiB | 2.79× | 64.14% |

## Distribution sizes and native binary dependencies

| Measure | Value |
| --- | --- |
| Ruby gem file (`aot_mcp-0.1.1.gem`) | 95,744 B (SHA256 `b6c23331d36cba97ad6a5a611a9dde2c622aa6ce902f1860b79b53b66ed0937d`) |
| macOS native binary | 2,708,160 B (Mach-O 64-bit arm64) |
| Linux native binary | 3,815,336 B (ELF 64-bit x86-64 PIE, stripped) |
| macOS compressed release archive | 1,133,847 B (`.tar.gz`, includes binary + packaged Ruby source/examples/notices/manifest) |
| Linux compressed release archive | 1,555,800 B (`.tar.gz`, same layout) |
| macOS extracted install-tree regular-file bytes | 2,998,923 B |
| Linux extracted install-tree regular-file bytes | 4,106,263 B |
| macOS dynamic links (`otool -L`) | `/usr/lib/libSystem.B.dylib` only |
| Linux dynamic links (`ldd`) | `libm.so.6`, `libc.so.6`, ELF loader `ld-linux-x86-64.so.2` (plus vDSO); **no Ruby runtime library** |

The gem is a pure-Ruby distribution requiring a supported CRuby runtime
(≥ 3.4); the native archive is an OS/architecture-specific executable that needs
no Ruby runtime. The archive also carries source and legal/notice files, so the
archive size, executable size, and gem size are different distribution forms and
are not a like-for-like format-efficiency comparison.

## Observations and discussion

- **Process startup dominates the startup workloads.** Spinel AOT reduced
  start-to-exit median by 86.28% on macOS (42.672 → 5.855 ms) and 90.37% on
  Linux (117.277 → 11.293 ms). Startup through a *validated* initialize response
  (not merely first stdout output) was reduced by 86.10% on macOS
  (42.706 → 5.934 ms, 7.20×) and 92.34% on Linux (108.624 → 8.316 ms, 13.06×).
  The representative session followed the same pattern (85.93% / 89.99%
  reduction). On both platforms the native binary removes most of CRuby's
  interpreter boot cost.
- **Peak RSS is substantially lower for the native binary.** On macOS, median
  peak RSS for the initialize workload was 20,336 KiB (CRuby) vs 4,176 KiB
  (Spinel AOT), a 79.46% reduction (4.87×); across workloads macOS reductions
  were 78.84%–81.96%. On Linux the same workload was 16,216 KiB vs 7,360 KiB,
  a 54.61% reduction (2.20×); across workloads Linux reductions were
  54.21%–64.14%. The Linux native binary's absolute RSS is higher than the macOS
  one and CRuby's lower; these platform differences are reported as observed, not
  compared across OSes. Peak RSS covers the full process lifetime, so the 200-call
  workload shows the largest per-process RSS on both runtimes.
- **Post-initialize request processing is also faster in AOT, by a smaller
  factor.** Median ping was 0.124 vs 0.070 ms on macOS (43.55% reduction) and
  0.514 vs 0.347 ms on Linux (32.49%); median echo `tools/call` was 0.288 vs
  0.138 ms on macOS (52.08%) and 1.223 vs 0.553 ms on Linux (54.78%). These
  sub-millisecond figures are close to scheduling/clock noise, and Linux p95
  values are several times the medians (e.g. echo p95 2.471 vs 1.683 ms) because
  the VPS is virtualized and shared; raw distributions are reported in full.
- **200 consecutive tool calls preserve the advantage with both startup-inclusive
  and post-initialize views separated.** On macOS, post-initialize 200 calls
  took 40.888 ms (CRuby) vs 13.918 ms (AOT), 65.96% reduction (2.94×), with
  per-call median 0.204 vs 0.070 ms; full process wall was 85.909 vs 20.321 ms
  (76.35% reduction). On Linux, post-initialize 200 calls took 238.007 vs
  131.632 ms (44.69% reduction, 1.81×), per-call 1.190 vs 0.658 ms, and full
  process wall 351.873 vs 145.331 ms (58.70% reduction). The remaining per-call
  cost is visible for both runtimes, so AOT does not eliminate protocol/JSON/tool
  work — it removes interpreter startup and reduces runtime overhead.
- **Applicability to MCP servers and short-lived stdio CLIs.** Stdio MCP servers
  are often spawned per client/session; the startup and RSS reductions are the
  dominant benefit for that pattern (e.g. macOS initialize response in ~5.9 ms
  and ~4.1 MiB peak RSS for AOT). For long-lived sessions, per-request latency
  and throughput matter more; the observed per-call improvements are real but
  smaller (roughly 1.5×–2.9× depending on workload/platform), and absolute
  sub-millisecond timings are noise-sensitive.
- **Native binary distribution characteristics.** The native executable is
  compact relative to a full runtime (2.7 MB macOS / 3.8 MB Linux; 1.13 MB /
  1.56 MB compressed release archive) and links only system C/runtime libraries
  (`libSystem`; `libc`/`libm`), with no Ruby runtime requirement. It is
  OS/architecture-specific and dynamically linked (not statically linked). The
  pure-Ruby gem is smaller (95.7 KB) but needs CRuby and the Ruby runtime's memory
  footprint. Neither form replaces the other universally; the choice depends on
  deployment constraints and per-request vs startup priorities.
- **Comparison with the earlier informal local reference values.** The earlier
  local reference numbers (not a reproducibility target) were: startup to
  initialize 75.2 ms CRuby / 9.5 ms Spinel AOT, peak RSS 20,368 KiB / 4,288 KiB.
  The official macOS results in this report are 42.706 ms / 5.934 ms and 20,336
  KiB / 4,176 KiB. Peak RSS is close to the reference (CRuby ~0.2% lower, AOT
  ~2.6% lower); startup timings are much lower on this run (CRuby ~43% lower,
  AOT ~38% lower). The reference record does not pin its host load, measurement
  points, release artifact binding, or harness version, so the timing difference
  cannot be attributed to one cause; the official baseline above is the
  release-bound result, and no attempt was made to tune toward the old numbers.

## Limitations

- Host timing noise is real: the macOS host was shared with other development
  agents/system processes during the run (load 3.5–3.7 on 6 logical CPUs), and
  the Linux VPS is virtualized (recorded p95/max tails, especially on AOT
  process-start-exit max 83 ms vs median 11 ms). Min/p95/max/IQR and all raw rows
  are retained; no outliers were removed.
- OS page cache was not dropped; these are not cold-cache measurements. Five
  warmup attempts per runtime/workload were run separately and excluded.
- Peak RSS is `ru_maxrss` of the measured server process; Linux uses the minimal
  C launcher to avoid Python-parent RSS inheritance. macOS does not expose CPU
  steal time; Linux steal was 0.0%.
- One 100-sample-per-runtime/workload session per platform was recorded; medians
  are the primary comparison, with tails for stability. No CPU pinning or cgroup
  isolation was imposed beyond using an isolated benchmark directory and
  user-local CRuby install on the VPS.
- Not measured: long-running memory leaks, concurrency/load tests, HTTP
  transports, official Ruby MCP SDK, Fluxpinel variants, or cross-OS absolute
  performance claims. No performance gate, budget, or release blocker is defined.

## Reproduction and evidence

- Method, metric definitions, and generic reproduction commands:
  [../methodology.md](../methodology.md) and [../README.md](../README.md).
- Per-platform machine-readable evidence:
  [macos-arm64/environment.json](macos-arm64/environment.json),
  [macos-arm64/summary.json](macos-arm64/summary.json),
  [macos-arm64/raw-results.jsonl](macos-arm64/raw-results.jsonl),
  [macos-arm64/parity.json](macos-arm64/parity.json),
  [linux-x86_64/environment.json](linux-x86_64/environment.json),
  [linux-x86_64/summary.json](linux-x86_64/summary.json),
  [linux-x86_64/raw-results.jsonl](linux-x86_64/raw-results.jsonl),
  [linux-x86_64/parity.json](linux-x86_64/parity.json).
- Article-facing numbers:
  [article-summary.md](article-summary.md).

## Bounded conclusion

For the frozen published v0.1.1 example server, functional wire parity passed on
both platforms (10/10 cases, identical normalized responses, identical
representative-session responses). On both macOS arm64 and Linux x86_64, Spinel
AOT substantially reduced process startup/initialize time (86.10% / 92.34%
median reduction, 7.20× / 13.06×) and peak RSS (79.46% / 54.61% median reduction
on the initialize workload), and also reduced post-initialize request latency and
200-call time (though by smaller factors). The results establish a release-bound,
raw-regenerable baseline for future releases; they are observations, not
guarantees or gates.
