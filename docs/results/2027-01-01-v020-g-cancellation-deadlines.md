# Experiment result: v0.2.0-G cooperative cancellation, deadlines and interleaved input

Status: **PASS** on both required native targets (macOS 15 arm64 and
Ubuntu 24.04 x86-64) for the required #111 probe battery, native product
tests, repeated bounded execution runs and pinned ruby-sdk cancellation
smoke; PASS on local CRuby 3.4.13 / 4.0.10 / 4.1.0 checks and the 4.1.0
and 4.0.10 frozen-string-literal product oracles.

Issue: #118 — v0.2.0-G: Implement cooperative cancellation, deadlines,
and interleaved input handling per ADR 0012 / #111.

## Reproduction

- Date/host: 2027-01-01 (UTC timestamps in logs). Local host:
  `Darwin 25.6.0 arm64` (macOS 26 arm64, a **non-target** development
  host); required native execution ran in GitHub Actions runners
  `macos-15` (Darwin arm64) and `ubuntu-24.04` (Linux x86-64), whose
  architectures are asserted by the workflow. Local exact versions:
  [logs/local-versions.txt](2027-01-01-v020-g-cancellation-deadlines/logs/local-versions.txt)
  (`ruby 3.4.13`, `ruby 4.0.10`, `ruby 4.1.0`,
  `spinel unreleased (22e95820) [apple clang 21.0.0 (cc)]`, SHA256
  `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`).
- Source revisions:
  - Required #111 pre-ship probe gate run `53133940133`:
    `5db61f809ef2e35e0d9382f7d89262c9df92a515` (tracked probe runner
    added without concurrency product code).
  - Earlier implementation native run `53143374550`:
    `e72e7aa2576558d61637f83cfcae675677b070cd` (superseded; logs retained
    under `native-run-53143374550/`).
  - Post-shadow-fix native run `53196755298`:
    `867cf8b093ac888bf6d34ef0dc79102009adbdb7` (includes merged `#117`
    `77d27b0` and shadow fixes; superseded by the closing-admission guard
    fix; logs retained under `native-run-53196755298/`).
  - **Final required native workflow run `53200474666`**:
    `6becc7de4bd4662448e03b60ef744562bf2b3a80` (includes merged `#115`
    `0d1623f`, merged `#117` `77d27b0`, shadow fixes `8794327`/`1eac625`,
    and bounded closing/fatal admission guard `6becc7d`).
  - Local full `tools/check.rb` logs were captured during development
    (`67defa8` / `8794327`); at final head `6becc7d` local targeted
    tests/doc links passed (log below) and CI Scaffold run `53200480787`
    passed full `tools/check.rb` on CRuby 3.4.13/4.0.10/4.1.0,
    scaffold-macos and scaffold-required
    ([metadata](2027-01-01-v020-g-cancellation-deadlines/scaffold-run-53200480787.json)).
- Toolchain pins (unchanged,
  [docs/pins/toolchain.json](../pins/toolchain.json)): Spinel
  `master-22e95820` / `22e9582018369e9156ac36a2ccf599dede7916c3`;
  CRuby supported series 3.4.13 / 4.0.10 / 4.1.0 with 4.1.0
  `--enable-frozen-string-literal` oracle (4.0.10 oracle comparison also
  recorded); pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11`.
  Target compiler identities are recorded in each target's
  [darwin-arm64 leg identity](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/leg-identity.json)
  / [linux-x86_64 leg identity](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/leg-identity.json)
  (`spinel unreleased (22e95820) [apple clang 17.0.0 (cc)]` and
  `[gcc 13.3.0 (cc)]`).
- Input/fixture provenance: every product test, fixture, runner and
  measurement harness is original repository-authored code under
  `test/**`, `tools/v020_probe_battery.rb`, `Makefile` and
  `.github/workflows/native.yml`; the #111 probe inputs are the tracked
  repository-authored files under
  `docs/results/2027-01-01-v020-a-execution-model-probe/inputs/`. No
  third-party code, tests or fixtures were copied; pinned ruby-sdk and
  MCP Inspector remain harness-only.
- Exact commands (local CRuby host):

```sh
RUBY=/Users/shin/.local/share/mise/installs/ruby/3.4.13/bin/ruby \
  /Users/shin/.local/share/mise/installs/ruby/3.4.13/bin/ruby tools/check.rb
RUBY=/Users/shin/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  /Users/shin/.local/share/mise/installs/ruby/4.0.10/bin/ruby tools/check.rb
RUBY=/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby \
  /Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  /Users/shin/.local/share/mise/installs/ruby/4.0.10/bin/ruby tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal \
  /Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby tools/product_test.rb
make sdk-cancel-smoke \
  RUBY=/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby \
  SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel"
/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby \
  test/cruby_only/bounded_resource_measurement.rb
/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby \
  -I "$HOME/.local/src/ruby-sdk/lib" test/cruby_only/progress_client_smoke.rb \
  --runtime cruby --server test/server/fixtures/progress_fixture.rb
# local non-target Spinel bounded execution compile + repeated process runs
"$HOME/.local/spinel-master-22e95820/bin/spinel" \
  test/server/bounded_execution_test.rb -I lib -o .tmp/local-native/final_bounded_test
for i in 1 2 3 4 5 6 7 8 9 10; do .tmp/local-native/final_bounded_test; done
```

- Exact commands (required native targets via dispatch):

```sh
gh workflow run native.yml --repo ttbc-dev/aot_mcp --ref issue-118-agent
gh run view 53133940133 --repo ttbc-dev/aot_mcp
gh run view 53143374550 --repo ttbc-dev/aot_mcp
gh run view 53196755298 --repo ttbc-dev/aot_mcp
gh run view 53200474666 --repo ttbc-dev/aot_mcp
gh run download 53133940133 -n cross-platform-darwin-arm64  -D .tmp/run-53133940133/darwin-arm64
gh run download 53133940133 -n cross-platform-linux-x86_64 -D .tmp/run-53133940133/linux-x86_64
gh run download 53143374550 -n cross-platform-darwin-arm64  -D .tmp/run-53143374550/darwin-arm64
gh run download 53143374550 -n cross-platform-linux-x86_64 -D .tmp/run-53143374550/linux-x86_64
gh run download 53196755298 -n cross-platform-darwin-arm64  -D .tmp/run-53196755298/darwin-arm64
gh run download 53196755298 -n cross-platform-linux-x86_64 -D .tmp/run-53196755298/linux-x86_64
gh run download 53200474666 -n cross-platform-darwin-arm64  -D .tmp/run-53200474666/darwin-arm64
gh run download 53200474666 -n cross-platform-linux-x86_64 -D .tmp/run-53200474666/linux-x86_64
```

  The workflow step executes `ruby tools/v020_probe_battery.rb --require
  --spinel "$(./tools/spinel_pin.sh --bin)" --out .tmp/evidence/v020-probes`
  on each target, then `tools/native_test.rb --require ...` over all 25
  product tests, repeats the compiled `server/bounded_execution_test`
  binary five times, runs the product wire driver, SDK client smoke,
  `make sdk-cancel-smoke`, and distributes evidence with the leg
  artifact. Run metadata:
  [probe gate run 53133940133](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53133940133.json),
  [earlier run 53143374550](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53143374550.json),
  [superseded run 53196755298](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53196755298.json),
  [final run 53200474666](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53200474666.json).

Native workflow run history (all succeeded on both required targets):

| Run | Tested head | Scope | Result | Evidence |
| --- | --- | --- | --- | --- |
| `53143374550` | `e72e7aa` | earlier implementation (before later shadow fixes/merge `#117` final) | PASS both targets, superseded | [metadata](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53143374550.json), logs under `native-run-53143374550/` |
| `53196755298` | `867cf8b` | post-shadow-fix + merged `#117` (before closing-admission guard) | PASS both targets, superseded by final run | [metadata](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53196755298.json), logs under `native-run-53196755298/` |
| `53200474666` | `6becc7d` | final head including closing/fatal admission guard | PASS both targets (macOS 15 arm64 + Ubuntu 24.04 x86-64) and m3-readiness | [metadata](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53200474666.json), logs under `native-run-53200474666/` |

  Intermediate run `53196755298` at `867cf8b` succeeded but is
  superseded by final run `53200474666` at `6becc7d`, which fixes the
  shadow concurrency finding that buffered requests could be admitted
  after connection closing/write failure.

## Observations

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN.

### Required #111 probe battery (per shape, per target)

Pre-product-ship gate run `53133940133` at `5db61f8` and every
subsequent product native run (including final run `53200474666` at
`6becc7d`) executed all 17 tracked probe inputs on both required targets
with authored #111 expected outputs; 17/17 PASS on each target in every
run (no FAIL/COMPILE-FAIL/TIMEOUT/NOT RUN).
Evidence for the pre-ship run:
[darwin-arm64 summary](2027-01-01-v020-g-cancellation-deadlines/probe-battery/darwin-arm64/summary.log)
/[result](2027-01-01-v020-g-cancellation-deadlines/probe-battery/darwin-arm64/result.json),
[linux-x86_64 summary](2027-01-01-v020-g-cancellation-deadlines/probe-battery/linux-x86_64/summary.log)
/[result](2027-01-01-v020-g-cancellation-deadlines/probe-battery/linux-x86_64/result.json).
Final run evidence (run `53200474666` at `6becc7d`):
[darwin-arm64 summary](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/v020-probes/summary.log)
/[result](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/v020-probes/result.json),
[linux-x86_64 summary](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/v020-probes/summary.log)
/[result](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/v020-probes/result.json).

| Probe shape (#111 input) | Expected #111 output | macOS 15 arm64 (all target runs) | Ubuntu 24.04 x86-64 (all target runs) | Evidence |
| --- | --- | --- | --- | --- |
| `bounded_loop_shape` | prompt ping, cancel observed, EOF seen, threads dead | PASS | PASS | target summaries/result JSON + per-shape logs under probe-battery/*/logs |
| `bounded_single_writer` | 100 unique ordered messages, bounded queue | PASS | PASS | same |
| `cancel_poll_while_work` | reader observes cancel, worker stops, bounded steps | PASS | PASS | same |
| `condition_variable_signal` | waiter observes signal, dead | PASS | PASS | same |
| `condition_variable_timeout` | timed wait returns nil, bounded elapsed | PASS | PASS | same |
| `fiber_yield` | yield/resume values, not alive | PASS | PASS | same |
| `io_select_multi_pipe` | timeout nil, selects second pipe, reads line | PASS | PASS | same |
| `monotonic_deadline` | monotonic clock, reaches deadline | PASS | PASS | same |
| `nonblocking_read_timeout` | wait_readable, timeout nil, partial reads, EOF nil | PASS | PASS | same |
| `queue_memory_bound` | 1000 drained, heap growth bounded | PASS | PASS | same |
| `ractor_negative` | classified negative `ractor_available=false` | PASS | PASS | same |
| `signal_behavior` | `USR1` handler runs | PASS | PASS | same |
| `thread_cleanup_after_error` | ensure runs, join re-raises, dead | PASS | PASS | same |
| `thread_kill_cleanup` | ensure runs on kill, dead | PASS | PASS | same |
| `thread_mutex_queue` | 4 threads join, counter 400, 4 unique items | PASS | PASS | same |
| `thread_queue_cleanup` | 4000 drained, queue empty, threads dead | PASS | PASS | same |
| `timeout_behavior` | Timeout raises inside bounded wait, normal completion works | PASS | PASS | same |

### Required native product tests, repeated runs, wire and real-client checks

Final native run `53200474666` at `6becc7d`: all matrix legs and
m3-readiness succeeded. Both native targets:

| Check | Expected | macOS 15 arm64 actual | Ubuntu 24.04 x86-64 actual | Evidence |
| --- | --- | --- | --- | --- |
| Product contract tests under pinned Spinel (`tools/native_test.rb`, 25 entries incl. `test/server/bounded_execution_test.rb`) | 25 PASS / 0 FAIL, sentinel + exit 0 each | 25 PASS / 0 FAIL, `bounded_execution_test.rb: PASS` | 25 PASS / 0 FAIL, `bounded_execution_test.rb: PASS` | [darwin log](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/native-test.log), [darwin report](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/native-test-report.json), [linux log](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/native-test.log), [linux report](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/native-test-report.json) |
| Repeated bounded execution binary runs (`bounded_execution_test`, 5 fresh processes per target) | 5/5 PASS each, no hang/timeout, sentinel printed | 5/5 PASS | 5/5 PASS | [darwin repeat](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/bounded-execution-repeat.log), [linux repeat](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/bounded-execution-repeat.log) |
| Product server wire driver (`make wire-test`, required) | all cases PASS on CRuby + native binary, no negative-control failure | PASS (job step success) | PASS (job step success) | [darwin wire log](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/wire-test.log), [linux wire log](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/wire-test.log) |
| Real pinned ruby-sdk cancellation smoke (`make sdk-cancel-smoke`, CRuby + native binary) | connect 2025-11-25 legacy, handler started marker, `MCP::CancelledError`, server observed cancel, close | PASS (both CRuby and native binary) | PASS (both CRuby and native binary) | [darwin SDK cancel](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/sdk-cancel-smoke.log), [linux SDK cancel](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/sdk-cancel-smoke.log) |
| Product contract tests exact wire/ordering/bounds/cleanup (within `bounded_execution_test`) | exact JSON envelopes, silence, ID echo, no duplicate reply, stdout purity, oversize replacement, cancellation suppression, deadline fixed outcome, queue backpressure, EOF/read/write failure | PASS | PASS | native-test logs above + [product test](../../test/server/bounded_execution_test.rb) |
| Existing pinned ruby-sdk product smoke & M3-D/M3-E/M3-F artifact gates | PASS | PASS (job steps success) | PASS (job steps success) | [run metadata](2027-01-01-v020-g-cancellation-deadlines/native-workflow-run-53200474666.json) |

No required native target item was FAIL, COMPILE-FAIL, TIMEOUT or NOT
RUN for the final source revision `6becc7d` (all required checks above
PASS on both targets).

### CRuby checks, frozen oracle and local non-target Spinel runs

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| CRuby 3.4.13 `tools/check.rb` (development revision, local non-target macOS 26 arm64) | all legs green | `check: all green`, exit 0 (25 product tests PASS; all self-tests) | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/check-cruby-3.4.13.log) |
| CRuby 4.0.10 `tools/check.rb` (development revision) | all legs green | `check: all green`, exit 0 | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/check-cruby-4.0.10.log) |
| CRuby 4.1.0 `tools/check.rb` (development revision) | all legs green | `check: all green`, exit 0 | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/check-cruby-4.1.0.log) |
| CRuby 4.0.10 frozen-string-literal product tests | 25 PASS / 0 FAIL | `product tests: 25 PASS / 0 FAIL`, exit 0 | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/frozen-oracle-4.0.10.log) |
| CRuby 4.1.0 frozen-string-literal product tests | 25 PASS / 0 FAIL | `product tests: 25 PASS / 0 FAIL`, exit 0 | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/frozen-oracle-4.1.0.log) |
| Local non-target Spinel bounded execution repeats (10 fresh processes) | all PASS / no hang | 10/10 `bounded_execution: PASS`, exit 0 | PASS (local non-target only; required targets above) | [log](2027-01-01-v020-g-cancellation-deadlines/logs/local-spinel-bounded-execution-repeats.txt) |
| Final head `6becc7d` local targeted CRuby verification (3.4.13/4.0.10/4.1.0 bounded_execution_test; 4.1 progress/server/public_api_consumption/notice_inventory/doc links) | all PASS | all commands exit 0 with PASS sentinels | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/final-head-targeted-cruby-6becc7d.log) |
| CI Scaffold run `53200480787` at final head `6becc7d` (full `tools/check.rb` on CRuby 3.4.13/4.0.10/4.1.0, scaffold-macos, scaffold-required) | all PASS | all jobs success | PASS | [metadata](2027-01-01-v020-g-cancellation-deadlines/scaffold-run-53200480787.json) |
| Final head `6becc7d` local pinned Spinel `bounded_execution_test` | compile + run PASS (non-target local macOS 26) | compile/run exit 0, `bounded_execution: PASS` | PASS (local non-target; required targets in final run above) | [compile](2027-01-01-v020-g-cancellation-deadlines/logs/local-spinel-bounded-execution-final-6becc7d.compile.log), [run](2027-01-01-v020-g-cancellation-deadlines/logs/local-spinel-bounded-execution-final-6becc7d.run.log) |
| Required-target native product tests / probe battery | both targets PASS | both targets PASS in runs `53133940133`, `53143374550`, `53196755298` and final `53200474666` | PASS | target evidence above |

### Cancellation, deadline, interleaving and wire observations

All product contract cases in
[test/server/bounded_execution_test.rb](../../test/server/bounded_execution_test.rb)
passed on CRuby 3.4.13/4.0.10/4.1.0, both frozen oracles and both
pinned-Spinel required native targets:

| Contract area | Observation | Result | Evidence |
| --- | --- | --- | --- |
| Configuration/default | invalid `execution`/`handler_deadline` raise `ArgumentError` eagerly; `:sync` default preserves v0.1.x delayed ping/EOF/stale cancel timing; cooperative deadline context works inline | PASS | product test + native-test logs |
| Cancellation matching/suppression | exact String/Integer IDs; type mismatch, unknown/completed, malformed payload, duplicate, initialize ID cancellation silent/state-preserving; cancellation before terminal commit suppresses reply, after commit reply stands; cancellation+progress keeps committed progress; cancellation+handler raise suppresses terminal error; no duplicate/post-completion output; `cancelled?` retained | PASS | product test + native-test logs |
| Deadline contract | `deadline_at` fixed monotonic Float at active start (`nil` unconfigured); cooperative query/retained deadline; pre-invoke expiry skips handler; post-invoke result and handler raise replaced by fixed in-band `isError` result text `Tool execution deadline exceeded` exact ID without `structuredContent`/`_meta`/`data`; pre-handler `-32602`/`-32603`/in-band argument channels preserved; cancellation takes precedence over deadline | PASS | product test + native-test logs |
| Interleaved control | bounded `ping`, `tools/list` and pre-init `initialize` answered while handler blocks (completed handler still uncancelled); second concurrent `tools/call` and duplicate active ID reject `-32600` exact ID without handler invocation/active mutation; active progress-token collision rejects `-32602` without replacing token | PASS | product test + native-test logs |
| EOF/fatal I/O | clean EOF during work cancels active context/inert, suppresses terminal reply, returns 0; fatal read failure returns 1/suppresses; broken pipe ping/progress/terminal write/flush/short-write failures return 1, wake blocked emitters, no retry/terminal reply; clean EOF after completion leaves committed reply and `cancelled? false` | PASS | product test + native-test logs |
| Wire/queue/cleanup | exact single-LF complete JSON envelopes for bounded replies/progress/notices; silence for notifications/requests with no reply; stdout purity (no diagnostics); oversized bounded terminal reply replaced by sanitized `-32603` original ID and recovery; 64-entry queue full returns backpressure, producer waits, FIFO drain order preserved; repeated cancellation/connection cycles release active/pending/context/token state and join writer/worker threads | PASS | product test + native-test logs |

Deterministic synchronization uses Queue barriers, ConditionVariable
signals/timed waits, IO pipes and explicit cancellation/deadline
conditions (no fixed sleep-based race assumptions); the product test
includes 8 cancellation race cycles and 5 sequential connection cycles
per target, and the native workflow additionally repeats the compiled
test binary 5 times per target (above).

### Real client interoperability and limitation

Pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (`MCP`
1.13.1) in legacy `2025-11-25` mode:

| Runtime | Check | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| CRuby 4.1.0 (local non-target) | `cancel_client_smoke` against bounded fixture | connect/protocol 2025-11-25, `MCP::CancelledError` raised on cancellation, server fixture marker observed cancellation, close PASS | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/logs/sdk-cancel-smoke-local.txt) |
| Pinned Spinel local binary (local non-target) | `cancel_client_smoke --runtime native` | same checks PASS on compiled fixture binary | PASS | same log |
| macOS 15 arm64 required target | `make sdk-cancel-smoke` (CRuby + compiled native binary) | both PASS | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/darwin-arm64/sdk-cancel-smoke.log) |
| Ubuntu 24.04 x86-64 required target | `make sdk-cancel-smoke` (CRuby + compiled native binary) | both PASS | PASS | [log](2027-01-01-v020-g-cancellation-deadlines/native-run-53200474666/linux-x86_64/sdk-cancel-smoke.log) |
| CRuby 4.1.0 local | pinned ruby-sdk progress smoke (#117 fixture path) | three token/no-token calls PASS through real client | PASS | [progress smoke log](2027-01-01-v020-g-cancellation-deadlines/logs/sdk-progress-smoke-local.txt) |

Recorded client limitation: the pinned SDK stdio client supports
`MCP::Cancellation` on request methods and sends
`notifications/cancelled`, raising `MCP::CancelledError` immediately;
its underlying request worker remains blocked awaiting a reply because
cooperative cancellation suppresses the terminal response, so the smoke
closes the transport after verifying server-side observation through the
fixture marker. Its stdio response loop skips notification frames while
awaiting a response and exposes no progress callback (existing #117
limitation); exact notification wire ordering/silence and suppression
are covered by authored product/wire tests. Inspector 2.13.0 harness in
the existing artifact gate covers standard tools-server interop; no
automated Inspector cancellation assertion is added (harness
limitation), with cancellation covered by pinned SDK + authored wire
tests.

### Bounded-resource measurements

CRuby 4.1.0 local measurement harness
([test/cruby_only/bounded_resource_measurement.rb](../../test/cruby_only/bounded_resource_measurement.rb),
[result JSON](2027-01-01-v020-g-cancellation-deadlines/logs/resource-measurement-cruby-4.1.0.json)):

| Measurement | Actual | Meaning/Result |
| --- | --- | --- |
| Per-connection active thread delta while handler blocked | baseline 1 -> active 4 (delta 3: caller reader + writer + handler worker); after return 1, leak delta 0 | PASS (at most one reader/writer/handler-worker per connection; all joined before return) |
| Bounded outbound queue | limit 64, filled 64 x 4096-byte entries (262,144 payload bytes); 65th `try_commit` returns `:full`; drained 65 entries in FIFO order after release | PASS (hard queue bound, backpressure, no drop/reorder) |
| Repeated sequential bounded connections | 30 connections; heap live slots 22,260 -> 22,289 (+29 slots) after GC; RSS 20,592 -> 24,848 KiB (+4,256 KiB); threads after repeats 1 (baseline) | PASS (bounded growth/no thread leak) |

These are small-workload bounded-resource observations on CRuby, not
claims about product binary size or sustained high-load memory; the
required native product tests/repeated processes cover thread/queue
behavior on both targets.

## Compatibility and maintenance cost

- Default `execution: :sync` preserves the frozen v0.1.x public API and
  observable timing/error channels; `:bounded` and `handler_deadline:`
  are opt-in additive options per ADR 0012. `#115` pagination and `#117`
  progress/context surfaces merged in this branch remain intact; no
  logging (#119), resources/prompts/client/HTTP/modern protocol,
  preemption or new runtime dependency is introduced.
- New internal implementation files (`lib/aot_mcp/server/bounded.rb`
  with `BoundedWriter`/`BoundedState`/`InterruptibleInput`/`StopFlag`,
  `lib/aot_mcp/session/bounded_request_tracker.rb`) are internal surface
  and added to `packaging/gem_files.txt`; `HandlerContext` adds the
  documented `cancelled?`, `deadline_at`, `deadline_exceeded?` methods
  and internal coordination; `Protocol::Boundary` adds
  `DEADLINE_ERROR_TEXT` and internal execution/deadline seam while
  `#115` pagination seam is preserved. Tooling adds the tracked #111
  probe battery runner self-tested in `tools/check.rb`, native workflow
  probe/repeat/SDK-cancel steps, CRuby-only SDK cancellation smoke and
  resource measurement harness, plus docs/contract updates.
- Compatibility notes carried to #120/CHANGELOG: bounded mode is opt-in
  timing change (prompt control/ping, cancellation suppression,
  EOF-during-work cooperative cleanup, second concurrent `tools/call`
  `-32600`); deadline outcome is opt-in fixed in-band result; default
  sync behavior unchanged; no tag/release/publication authorized.
- Residual limits documented: non-cooperative blocked handler delays
  cooperative close; arbitrary non-IO `readpartial` inputs cannot be
  interrupted by a writer-failure poll; completed-ID reuse remains a
  sender obligation with no lifetime history; final #120 freeze/docs
  reconciliation and #119 logging remain separate.

## Bounded conclusion

On both required pinned-Spinel native targets (macOS 15 arm64 and
Ubuntu 24.04 x86-64), the required #111 concurrency/IO probe battery
passed 17/17 shapes before product code shipped (run `53133940133`) and
again at the final source revision (final run `53200474666` at
`6becc7d`, superseding run `53196755298` at `867cf8b`); all 25 product
tests including `bounded_execution_test` compiled and passed, the
bounded test passed 5 repeated fresh-process runs per target, the
closing/fatal admission guard regression tests passed on both targets,
wire driver and pinned ruby-sdk cancellation smoke passed, and
m3-readiness joined success. CRuby 3.4.13 / 4.0.10 / 4.1.0 checks, both frozen oracles,
resource measurements and local non-target Spinel repeats passed.
No required-target probe shape failed, so no Maintainer Decision blocker
is raised, and no CRuby-only fallback is used. Issue #118's cooperative
cancellation, deadline, interleaved control/ping, EOF/fatal cleanup,
bounded execution limits and evidence/doc requirements are complete for
the scoped v0.2.0-G surface; final API freeze reconciliation stays with
#120.
