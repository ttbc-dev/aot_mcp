# Official benchmark methodology

This document defines the measurement contract used for the `aot_mcp` v0.1.1
official benchmark (issue #139). It is intended to stay stable across future
release baselines so that results remain comparable within the same platform
and workload definition.

## 1. Purpose and scope

The benchmark measures the published `aot_mcp` example server on CRuby and on
the Spinel AOT native binary built from the same source.

In scope:

- release-bound CRuby 4.1.0 vs Spinel AOT comparison on macOS arm64 and Linux
  x86_64;
- process start/exit, startup to valid MCP initialize response, a representative
  MCP session, post-initialize single requests (`ping`, `echo`), and 200
  consecutive tool calls;
- peak RSS, distribution sizes, dynamic link dependencies, environment and load
  metadata, functional wire parity, and raw-data retention.

Out of scope:

- comparison with the official Ruby MCP SDK, Fluxpinel variants, or other
  language runtimes;
- large-scale load/throughput tests, long-running leak tests, or multi-client
  concurrency;
- changing `aot_mcp` product performance or the Spinel compiler;
- performance budgets, CI failure thresholds, or release gates.

## 2. Fixed comparison target (v0.1.1)

Official results are bound to the **frozen v0.1.1 release**, not to a later
`main` commit:

- tag: `v0.1.1`
- source commit: `3298425be4127a0bd43b8f968291064de041306c`
- packaged source closure SHA256: `46d1534f4dd7be37d1f978b1fd6ee4bdc064e9d2576794aa1bf2bc8e983638da`
- release manifest (`release-manifest.json`): SHA256
  `4ddcb53383f6a8ea415c990655d56b3394de0a4df22a8902b14fc37ff89f9855`
- packaged example session (`examples/session.jsonl`): SHA256
  `8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f`
- packaged example server source (`examples/stdio_server.rb`): SHA256
  `95e5f0735cdd61d548391a20e395345a2ad71f598ef3de905be8ba00eebe4ffe`

Comparison objects:

- **A — CRuby**: CRuby `4.1.0` executable running
  `examples/stdio_server.rb` from the packaged v0.1.1 release source closure.
- **B — Spinel AOT**: the published v0.1.1 native binary
  `bin/mcp-example-server` extracted from the matching platform release
  archive, built from the same source closure with the pinned Spinel compiler
  (`22e9582018369e9156ac36a2ccf599dede7916c3`). The binary does not embed a
  Ruby interpreter.

The official run used the published release tarballs unchanged (verified
against the release manifest and `SHA256SUMS`), not locally recompiled binaries.
Both runtimes consume the same packaged source/examples/session files and the
same protocol inputs.

Pinned toolchain record: [docs/pins/toolchain.json](../pins/toolchain.json).
The published artifacts' own `manifest.json` records the compiler invocation
and compiler version string used by the release build host (macOS arm64:
Apple clang 17.0.0; Linux x86_64: GCC 13.3.0), alongside the pinned Spinel
commit, CRuby 4.1.0 pin, and protocol revision `2025-11-25`. The Spinel build
host CRuby pin remains 4.0.10; it is a compiler build detail, not the measured
CRuby runtime.

## 3. Functional parity precondition

Before any timing run, `tools/benchmark.py parity` verifies functional
equivalence for the exact platform archive using:

1. the v0.1.1 authored wire matrix (`tools/dist_wire_driver.rb` from the v0.1.1
   source tree) over real stdin/stdout pipes on both CRuby 4.1.0 and the
   extracted native binary — 10 cases covering initialize, version negotiation,
   tools/list, tool calls, lifecycle errors, ordering, and exit/no-extra-output
   rules. Every case must PASS on both legs and their normalized JSON responses
   (object member order and whitespace ignored; values, ids, types, error codes,
   and reply order preserved) must be identical.
2. the packaged 6-line representative session on both runtimes: exit 0, no
   stderr, no non-protocol stdout, exact five-response semantic transcript, and
   equal normalized responses.

`tools/benchmark.py run` refuses to start unless a PASS parity report is supplied
and its artifact hashes, source commit/tree, version, and CRuby version match
the objects about to be measured. Parity JSON files are stored beside the
benchmark data. A performance difference is not concluded without this
precondition.

## 4. Environments

Results are recorded independently per platform; absolute values are not
compared across macOS and Linux to claim OS or CPU superiority.

- **macOS arm64**: local Mac host, measured with the user-facing application
  environment otherwise idle as far as practical. Host model, OS, CPU, memory,
  CRuby build, Python harness version, and system-load snapshots are recorded in
  [v0.1.1/macos-arm64/environment.json](v0.1.1/macos-arm64/environment.json).
- **Linux x86_64**: existing Contabo VPS host, using an isolated benchmark
  directory and isolated user-local CRuby 4.1.0 install (mise), without changing
  or restarting existing services or system Ruby/compilers. The published VPS
  metadata in
  [v0.1.1/linux-x86_64/environment.json](v0.1.1/linux-x86_64/environment.json)
  deliberately omits hostname, IP address, SSH details, and credentials. CPU
  model, logical/assigned vCPUs, memory, kernel, OS, CRuby build, Python harness
  version, load snapshots, and `/proc/stat` steal time are recorded.

Environment metadata captured per platform includes:

- host/OS: system, kernel release/version, architecture, OS release name
  (macOS version or Linux `PRETTY_NAME`), CPU model, machine model (if exposed),
  logical and affinity CPU counts, total memory;
- CRuby: exact `RUBY_VERSION`, `RUBY_DESCRIPTION`, platform, revision, arch,
  host/build OS, `CC`, `CFLAGS`, `configure_args`;
- toolchain: Spinel pin ref/commit, release artifact build manifest toolchain
  block (pin, compiler version string, compile command), pinned build recipe
  flags, CRuby pin/supported series, protocol revision;
- source/artifacts: source commit and tree closure digest, server/session
  hashes, tarball/binary/gem sizes and SHA256, extracted install bytes, binary
  file type and dynamic link dependencies (`otool -L` on macOS, `ldd` on Linux);
- measurement harness: script SHA256s, harness git commit/tools-clean state,
  Python version, monotonic clock and RSS method;
- runtime conditions: cleared Ruby/Bundler env vars, recorded locale/time env,
  warmup/measured counts, repeated-call count, deadline, ordering rule, and
  confirmation that OS page cache was not dropped;
- system load: load-average/memory/disk-free snapshots before the run, before
  and after each workload, and after the run; Linux `/proc/stat` CPU steal ticks
  delta and computed steal percent. Unix load average includes the single
  measured server process during its execution.

`--max-load1` guards were used on the official runs to abort/defer when the host
1-minute load average exceeded the recorded threshold:

- Linux x86_64 run: threshold `--max-load1 1.0`; recorded 1-minute load snapshots
  ranged from 0.105 before the run to a maximum of 0.96, with `/proc/stat` CPU
  steal time delta 0.0% (the rising load reflects the single active CRuby
  measurement process itself, roughly one runnable task on 4 assigned vCPUs).
- macOS arm64 run: threshold `--max-load1 6.0`; recorded 1-minute load snapshots
  ranged from 3.505 before the run to a maximum of 3.737 (after: 3.617) on a
  shared 6-logical-CPU host also running other development-agent/system
  processes. An earlier attempt with a stricter `--max-load1 5.5` guard aborted
  before any sample was collected when the host briefly exceeded the guard;
  the official completed run stayed below its threshold. macOS does not expose
  CPU steal time (recorded as unavailable).

## 5. Workloads

Each attempt launches a fresh server process (CRuby or native). Inputs use the
MCP `2025-11-25` protocol and are validated semantically against the authored
product contract.

| Workload key | Specification section | Definition | Primary metric |
| --- | --- | --- | --- |
| `process-start-exit` | 5.1 process start/exit | spawn a fresh server, close stdin (EOF), wait for clean exit 0, validate empty stdout/stderr | `process_start_exit_ms` (spawn → exit) |
| `startup-initialize` | 5.2 startup to initialize response | spawn a fresh server, send a valid `initialize` request, wait for and validate the complete initialize response line (not merely the first stdout output), then exit cleanly | `startup_initialize_ms` (spawn → valid initialize response) |
| `representative-session` | 5.3 representative MCP session | feed the packaged `examples/session.jsonl` (`initialize`, `notifications/initialized`, `tools/list`, echo `tools/call`, `word_count` `tools/call`, `status` `tools/call`) on stdin, wait for exit, validate the exact five-response transcript | `representative_session_ms` (spawn → exit) |
| `post-init-ping` | 5.4 post-initialize single request | fresh process, complete initialize handshake, then measure from immediately before writing `ping` until its validated response line is received; process startup is excluded from the primary metric | `ping_ms` |
| `post-init-echo` | 5.4 post-initialize single request | fresh process, complete initialize handshake, then measure from immediately before writing `tools/call echo` until its validated response line is received; process startup is excluded from the primary metric | `echo_ms` |
| `repeated-calls-200` | 5.5 200 consecutive tool calls | fresh process, complete initialize handshake, then send 200 sequential `tools/call echo` requests (one request/response at a time) and validate the exact 201-response transcript (initialize + 200 echoes). Report three distinct timings: full process `wall_ms` (spawn → exit, includes startup/shutdown), post-initialize 200-call time `post_init_calls_ms`, and per-call time `per_call_ms = post_init_calls_ms / 200`; `startup_to_initialize_ms` is also recorded | `post_init_calls_ms`; extra `per_call_ms`; full `wall_ms` |

Every attempt validates expected response content, response count/order, request
IDs and types, exit status 0, and empty stderr (and empty stdout where expected).
Wrong, missing, malformed, timed-out, or non-zero-exit attempts are recorded as
failures and never enter timing/RSS summaries.

## 6. Sampling protocol

- 5 warmup attempts per runtime per workload are run first and excluded from
  summaries (retained in raw data under `phase: "warmup"`).
- After warmups, attempts continue until **100 valid measured samples** exist per
  runtime per workload (or the recorded maximum of 20 failed rounds is reached,
  which marks the run incomplete). All attempts, including failures, are kept in
  raw data; failure rate, failed attempt count, and examples are reported.
- CRuby and Spinel AOT order is balanced by alternating runtime order every
  round (round 1 CRuby-first, round 2 Spinel-AOT-first, and so on) for both
  warmup and measured rounds. Raw rows record round, order position, and pair
  order.
- A fresh process is launched for every sample, including startup workloads.
- Timing uses the monotonic clock (`time.perf_counter`, milliseconds).
- Per-sample hard deadline is 30 seconds; on expiry the whole process group is
  killed and the attempt is recorded as failed/timed-out.
- OS page cache is **not** dropped; these are not claimed as cold-cache
  measurements. Warmup attempts are separate from the measured samples.
- No outlier is removed or winsorized; all valid samples feed summaries and
  min/max/p95 are reported alongside median/IQR.
- Compilation time is not part of execution measurements (published native
  binaries are used as shipped).
- `post-init-ping`, `post-init-echo`, and `repeated-calls-200` measure response
  latency inside an already-initialized process; their per-sample unit is one
  process session, and the raw data also keeps the full process wall time so
  startup-inclusive and post-initialize behavior stay distinguishable.

## 7. Metrics and units

- **Time**: milliseconds; `n`, min, median (p50), p95, max, mean, IQR, q1, q3.
  Percentiles are nearest-rank: p95 = `ceil(0.95 * n)`-th sorted value; IQR =
  nearest-rank p75 − nearest-rank p25. These definitions are recorded in each
  summary metric object.
- **Peak RSS**: maximum resident set size of the measured server process,
  captured from `wait4` `rusage.ru_maxrss`. On Linux the harness wraps the
  target with the existing minimal C launcher `tools/rss_helper.c` so the
  Python parent's pre-exec RSS is not inherited; Linux raw unit is KiB (scale
  1024 bytes). On macOS direct `os.wait4` reports raw bytes (scale 1). The raw
  value, normalized bytes, and normalized KiB (`bytes / 1024`) are stored per
  trial and summarized (min/median/p95/max/mean/IQR). Peak RSS covers the whole
  process lifetime for interactive workloads.
- **Distribution sizes** (bytes): Ruby gem file size (published
  `aot_mcp-0.1.1.gem`), native executable file size, compressed native release
  archive size, and extracted install-tree regular-file byte sum. Dynamic link
  dependencies are recorded from `otool -L`/`ldd`; the native binary links only
  system runtime libraries (e.g. `libSystem` on macOS; `libc`/`libm` and the ELF
  loader on Linux) and has no Ruby runtime dependency. The Ruby gem and the
  native archive are different distribution models and are not presented as a
  like-for-like compression comparison.
- **Comparison**: within each platform and workload, absolute values, deltas,
  ratios (`CRuby / Spinel AOT`), and reduction
  `(CRuby − Spinel AOT) / CRuby × 100%` are reported for median and p95
  (plus min/max in summary JSON) where both runtimes succeeded. Negative
  reductions would be reported as-is; no cherry-picking is applied.

## 8. Harness reuse and changes

The official run reuses the M3 measurement infrastructure:

- `tools/measure.py` (v0.1.1 / M3-F) is imported unchanged; its
  `run_batch_sample`, `InteractiveSession`, monotonic timing, hard-deadline
  process-group kill, RSS helper handling, semantic validators, and summary
  primitives are used directly.
- `tools/rss_helper.c` is reused unchanged for Linux peak RSS.
- `tools/dist_wire_driver.rb` from the v0.1.1 source tree is reused for wire
  parity (the later v0.2.0 driver's tools/list-cursor expectation does not apply
  to v0.1.1 and was not used).
- Only `tools/benchmark.py` was added as a thin orchestration layer for parity
  gating, interleaved sampling, 200-sequential-call timing split, raw JSONL,
  environment/load capture, and raw-only summary regeneration.

No product source (`lib/`, `examples/`), `tools/measure.py`, or protocol was
changed for benchmarking. `tools/benchmark.py --self-test` covers canonical JSON
parity normalization, summary IQR/median/p95, warmup exclusion, failure-rate
recording, comparison reduction, raw-without-meta rejection, source-tree digest
sensitivity, and atomic output. No performance gate is added to CI or release.

## 9. Reproduction

Commands below use placeholders and do not depend on an individual's home
directory. The harness is in the repository at commit
`bf258e47b92dacf0089317265c897bc6c0a26d53` (script hashes recorded in each
`environment.json`).

```sh
# 1. Obtain the frozen v0.1.1 source and pinned toolchain record.
git clone --depth 1 --branch v0.1.1 https://github.com/ttbc-dev/aot_mcp.git /tmp/aot-v0.1.1
# Install CRuby 4.1.0 in an isolated user-local location, for example:
mise install ruby@4.1.0
RUBY41="$(mise exec ruby@4.1.0 -- which ruby)"
"$RUBY41" -v   # expect ruby 4.1.0 ... [<platform>]

# 2. Download the published v0.1.1 release manifest, sums, matching archive,
#    and published gem (verify SHA256 against the release manifest/SHA256SUMS).
mkdir -p /tmp/aot-bench/assets /tmp/aot-bench/gem
gh release download v0.1.1 --repo ttbc-dev/aot_mcp --dir /tmp/aot-bench/assets \
  --pattern 'release-manifest.json' --pattern 'SHA256SUMS' \
  --pattern 'mcp-example-server-0.1.1-<platform>.tar.gz' --pattern 'RELEASE_NOTES.md'
(cd /tmp/aot-bench/assets && sha256sum -c SHA256SUMS)  # or shasum -a 256 -c
(cd /tmp/aot-bench/gem && gem fetch aot_mcp -v 0.1.1)
# Expected gem SHA256:
# b6c23331d36cba97ad6a5a611a9dde2c622aa6ce902f1860b79b53b66ed0937d

# 3. Run the benchmark harness from a checkout containing tools/benchmark.py and
#    tools/measure.py (for v0.1.1 results this is the commit recorded above).
#    On Linux a C compiler is needed only for tools/rss_helper.c.
cd /path/to/aot_mcp-harness
python3 tools/benchmark.py --self-test

# 4. Functional parity first (must PASS; uses v0.1.1's own wire driver).
python3 tools/benchmark.py parity \
  --platform-label <macos-arm64|linux-x86_64> \
  --tarball /tmp/aot-bench/assets/mcp-example-server-0.1.1-<platform>.tar.gz \
  --release-manifest /tmp/aot-bench/assets/release-manifest.json \
  --pins docs/pins/toolchain.json \
  --cruby "$RUBY41" --cruby-version 4.1.0 \
  --v011-repo /tmp/aot-v0.1.1 \
  --out docs/benchmarks/v0.1.1/<platform>/parity.json

# 5. Run 5 warmups + 100 valid measured samples per runtime per workload,
#    interleaved order, 200 sequential calls. (Choose --max-load1 appropriate
#    to the idle host; abort/defer on higher load.)
python3 tools/benchmark.py run \
  --platform-label <macos-arm64|linux-x86_64> \
  --tarball /tmp/aot-bench/assets/mcp-example-server-0.1.1-<platform>.tar.gz \
  --release-manifest /tmp/aot-bench/assets/release-manifest.json \
  --pins docs/pins/toolchain.json --gem /tmp/aot-bench/gem/aot_mcp-0.1.1.gem \
  --cruby "$RUBY41" --cruby-version 4.1.0 \
  --parity-report docs/benchmarks/v0.1.1/<platform>/parity.json \
  --samples 100 --warmup 5 --calls 200 --deadline 30 --max-load1 <threshold> \
  --out-dir docs/benchmarks/v0.1.1/<platform>

# 6. Regenerate summary from raw data alone (must match summary.json).
python3 tools/benchmark.py summarize \
  --raw docs/benchmarks/v0.1.1/<platform>/raw-results.jsonl \
  --out /tmp/regenerated-summary.json
```

Optional local recompile check (not used for official measurements): the release
manifest records `spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server`
using Spinel `22e95820`. A locally compiled binary is a different artifact from
the published one and must not be mixed into official release results.

## 10. Limitations and reporting rules

- Host timing noise is real, especially in short sub-millisecond request
  timings and on a shared/virtualized host. Raw min/p95/max/IQR are reported
  alongside medians; no samples are discarded.
- Page cache is not cleared; results are warm-cache with fresh processes and
  5 recorded warmups, not a cold-cache benchmark.
- CPU pinning/cgroup isolation was not imposed in this baseline. On the VPS,
  load snapshots and steal time show the isolated host was otherwise idle
  (the recorded load largely reflects the single measurement process itself).
- Each platform is measured in one 100-sample-per-runtime/workload session;
  medians are the primary comparison values, with distributions and tails
  reported for stability checks.
- macOS/Linux absolute values are not compared to infer OS/CPU superiority;
  only within-platform CRuby vs Spinel AOT comparisons are made.
- No long-running memory leak, concurrency, HTTP transport, official SDK
  comparison, or Fluxpinel variant measurement is included.
- Future releases should reuse the same workload keys/metrics and add new
  immutable `docs/benchmarks/<version>/...` directories; do not rewrite the
  v0.1.1 results.
