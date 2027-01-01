# Experiment result: v0.2.0-A execution model and Spinel concurrency/IO probe

Status: **PASS on local macOS 26 arm64 (pinned Spinel 22e95820; a
non-target local host); the required native probe targets macOS 15 arm64
and Ubuntu 24.04 x86-64 are NOT RUN** (recorded per platform below; no
target-host or Linux probe result is claimed). This is an isolated
investigation probe battery, not product tests and not a change to the
compiler pin or product behavior.

Issue: #111 — v0.2.0-A: Execution model and Spinel concurrency/IO
feasibility decision. Decision record:
[ADR 0009](../decisions/0009-execution-model-and-concurrency.md).

## Reproduction

- Date: 2027-01-01 (UTC timestamps in logs; local probe host macOS
  26.7.1 arm64, `Darwin 25.6.0 arm64`). The supported native product
  targets are macOS 15 arm64 and Ubuntu 24.04 x86-64; the local macOS 26
  host is not one of them. Existing native CI at base `ca4cf72` passed
  product tests on both target platforms, but that workflow does not run
  these new probe inputs.
- Toolchain pins (unchanged, [docs/pins/toolchain.json](../pins/toolchain.json)):
  - Spinel `master-22e95820` /
    `22e9582018369e9156ac36a2ccf599dede7916c3`; installed compiler
    `spinel unreleased (22e95820) [apple clang 21.0.0 (cc)]`, SHA256
    `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`.
  - CRuby compatibility series and frozen-string-literal oracle
    comparison: `ruby 3.4.13 (2026-11-19 revision 48857d6f2e) +PRISM`,
    `ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM`,
    `ruby 4.1.0 (2026-12-25 revision 149c31e378) +PRISM` (all
    `arm64-darwin25`). The separate oracle is CRuby 4.1.0 with
    `RUBYOPT=--enable-frozen-string-literal`; the 4.0.10 oracle is also
    recorded.
  - Exact local versions/identity:
    [logs/versions.log](2027-01-01-v020-a-execution-model-probe/logs/versions.log).
- Input provenance: every probe input is an original authored plain-Ruby
  file under
  [2027-01-01-v020-a-execution-model-probe/inputs/](2027-01-01-v020-a-execution-model-probe/inputs/).
  No third-party code, fixtures or tests were copied; no repository
  source, pins, product tests or release artifacts were changed.
- Required native target probe execution: **NOT RUN** for both macOS
  15 arm64 and Ubuntu 24.04 x86-64. The local probe host is macOS 26.7.1
  arm64 (non-target), and no macOS 15 arm64 or Linux x86-64 runner was
  used for this arbitrary probe battery; the existing pinned-Spinel
  native CI workflow at base `ca4cf72` passed existing product tests on
  both targets (see below), but does not execute these new probe inputs.
  The tracked probes must be run on both required targets before
  concurrency product code ships (#118).
- Exact probe compile/run/compare commands (run from repository root;
  native binaries stayed in `/tmp/v020-a-probe`, logs tracked here):

```sh
SPINEL=$HOME/.local/spinel-master-22e95820/bin/spinel
INPUTS=docs/results/2027-01-01-v020-a-execution-model-probe/inputs
LOGS=docs/results/2027-01-01-v020-a-execution-model-probe/logs
OUT=/tmp/v020-a-probe
rm -rf "$OUT" && mkdir -p "$OUT" "$LOGS"
{
  echo "date=$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  "$SPINEL" --version
  uname -srm
  echo "spinel_sha256=$(shasum -a 256 "$SPINEL" | awk '{print $1}')"
  for v in 3.4.13 4.0.10 4.1.0; do
    mise exec ruby@$v -- ruby -v
  done
  echo "frozen_oracle=4.1.0 --enable-frozen-string-literal"
} > "$LOGS/versions.log" 2>&1
for f in "$INPUTS"/*.rb; do
  name=$(basename "$f" .rb)
  perl -e 'alarm 1200; exec @ARGV' -- "$SPINEL" "$f" -o "$OUT/$name.bin" \
    > "$LOGS/$name.compile.log" 2>&1
  cst=$?
  if [ -x "$OUT/$name.bin" ]; then
    perl -e 'alarm 15; exec @ARGV' -- "$OUT/$name.bin" \
      > "$LOGS/$name.run.out.log" 2> "$LOGS/$name.run.err.log"
    rst=$?
  else
    rst=missing
    : > "$LOGS/$name.run.out.log"; : > "$LOGS/$name.run.err.log"
  fi
  for v in 3.4.13 4.0.10 4.1.0; do
    perl -e 'alarm 15; exec @ARGV' -- mise exec ruby@$v -- ruby "$f" \
      > "$LOGS/$name.cruby-$v.out.log" 2> "$LOGS/$name.cruby-$v.err.log"
  done
  RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.1.0 -- ruby "$f" \
    > "$LOGS/$name.oracle-4.1.0-fl.out.log" \
    2> "$LOGS/$name.oracle-4.1.0-fl.err.log"
done
{
  /usr/bin/time -l "$OUT/thread_queue_cleanup.bin"
  /usr/bin/time -l "$OUT/queue_memory_bound.bin"
} > "$LOGS/thread-memory-darwin-arm64.log" 2>&1
```

- Exact CRuby check commands (local macOS 26 arm64):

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
make native-probes SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel" \
  RUBY=/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby
make native-smoke SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel" \
  RUBY=/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby
```

## Observations

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN.

### Probe battery

Expected/actual native outputs and per-platform statuses; `summary.log`
records compile/run/CRuby statuses and stdout comparisons for every
input. Every positive probe matched CRuby 3.4.13, 4.0.10, 4.1.0 and the
4.1.0 frozen-string-literal oracle byte-for-byte on stdout.

| Check (input) | Expected | Spinel local macOS 26 arm64 actual | local macOS 26 arm64 | macOS 15 arm64 | Linux x86-64 | CRuby comparison | Evidence |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Thread + Mutex + Queue (`thread_mutex_queue.rb`) | compile; 4 threads join, mutex counter=400, queue items drained | `joined=true counter=400 items=4 unique=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4 CRuby oracles identical) | [input](2027-01-01-v020-a-execution-model-probe/inputs/thread_mutex_queue.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/thread_mutex_queue.run.out.log), [cruby 4.1.0](2027-01-01-v020-a-execution-model-probe/logs/thread_mutex_queue.cruby-4.1.0.out.log) |
| Thread/queue cleanup + repeated cycles (`thread_queue_cleanup.rb`) | compile; 4000 items drained; all threads dead | `items=4000 queue_empty=true threads_dead=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/thread_queue_cleanup.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/thread_queue_cleanup.run.out.log) |
| Queue memory/GC bound (`queue_memory_bound.rb`) | compile; 1000 items drained; heap growth bounded after GC.start | `drained=1000 queue_empty=true heap_growth_bounded=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/queue_memory_bound.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/queue_memory_bound.run.out.log) |
| Fiber resume/yield/cleanup (`fiber_yield.rb`) | compile; 2 yields then final values, fiber dead | `first=1 second=2 final=10,20,30 alive=false`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/fiber_yield.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/fiber_yield.run.out.log) |
| ConditionVariable signal/wait (`condition_variable_signal.rb`) | compile; waiter observes signal and exits | `observed=true waiter_dead=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/condition_variable_signal.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/condition_variable_signal.run.out.log) |
| ConditionVariable timed wait (`condition_variable_timeout.rb`) | compile; timeout returns nil and elapsed bounded | `timed_out=true elapsed_ge_20ms=true elapsed_lt_2s=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/condition_variable_timeout.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/condition_variable_timeout.run.out.log) |
| `IO.select` multiple pipes + timeout (`io_select_multi_pipe.rb`) | compile; timeout nil; selects second pipe; reads line | `timeout_nil=true selected_second=true line=second same_object=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/io_select_multi_pipe.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/io_select_multi_pipe.run.out.log) |
| Non-blocking read/timeout/EOF (`nonblocking_read_timeout.rb`) | compile; wait_readable, timeout nil, partial reads, EOF nil | `first_wait=true timeout_nil=true second=abc third=def eof_nil=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/nonblocking_read_timeout.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/nonblocking_read_timeout.run.out.log) |
| Monotonic deadline polling (`monotonic_deadline.rb`) | compile; monotonic timestamps; deadline reached | `non_monotonic=false reached_deadline=true elapsed_ge_zero=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/monotonic_deadline.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/monotonic_deadline.run.out.log) |
| `Timeout` behavior (`timeout_behavior.rb`) | compile; timeout raises `Timeout::Error` inside bounded wait; normal completion works | `raised=true completed=true bounded=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/timeout_behavior.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/timeout_behavior.run.out.log) |
| OS signal trap delivery (`signal_behavior.rb`) | compile; `USR1` handler runs | `received=true waited=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/signal_behavior.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/signal_behavior.run.out.log) |
| Cancellation polling while work runs (`cancel_poll_while_work.rb`) | compile; reader observes cancel; worker stops; threads clean up | `cancel_observed=true worker_stopped=true reader_stopped=true bounded_steps=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/cancel_poll_while_work.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/cancel_poll_while_work.run.out.log) |
| Bounded single-writer queue (`bounded_single_writer.rb`) | compile; `SizedQueue(4)` bounds backlog; 100 complete lines, unique, all present | `messages=100 unique=100 all_present=true bounded=true line_shape=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/bounded_single_writer.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/bounded_single_writer.run.out.log) |
| Integrated bounded reader/worker/single-writer loop (`bounded_loop_shape.rb`) | compile; ping answered while work runs; cancel observed; EOF observed; 2 ordered lines; threads dead | `ping_line=PONG 2 cancel_line=CANCELLED 1 lines=2 prompt_ping=true cancel_observed=true eof_seen=true threads_dead=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/bounded_loop_shape.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/bounded_loop_shape.run.out.log) |
| Thread exception cleanup (`thread_cleanup_after_error.rb`) | compile; ensure runs; join re-raises; thread dead | `cleaned=true reraised=true dead=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/thread_cleanup_after_error.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/thread_cleanup_after_error.run.out.log) |
| Thread kill cleanup (`thread_kill_cleanup.rb`) | compile; `ensure` runs on kill; thread dead | `ensured=true dead=true`, exit 0 | PASS | NOT RUN | NOT RUN | PASS (all 4) | [input](2027-01-01-v020-a-execution-model-probe/inputs/thread_kill_cleanup.rb), [run](2027-01-01-v020-a-execution-model-probe/logs/thread_kill_cleanup.run.out.log) |
| Ractor availability negative (`ractor_negative.rb`) | Spinel negative classification: Ractor unavailable; CRuby available | Spinel `ractor_available=false`; CRuby 3.4.13/4.0.10/4.1.0/oracle `ractor_available=true` | PASS (unsupported construct classified; expected divergence from CRuby) | NOT RUN | NOT RUN | divergence classified: CRuby available with experimental warning; not used by product | [input](2027-01-01-v020-a-execution-model-probe/inputs/ractor_negative.rb), [spinel run](2027-01-01-v020-a-execution-model-probe/logs/ractor_negative.run.out.log), [cruby 4.1.0](2027-01-01-v020-a-execution-model-probe/logs/ractor_negative.cruby-4.1.0.out.log), [summary](2027-01-01-v020-a-execution-model-probe/logs/summary.log) |

Memory observations for the small thread/queue probe binaries on the
local macOS 26 arm64 host (`/usr/bin/time -l`):

| Probe | Maximum resident set size | Peak memory footprint | Result | Evidence |
| --- | --- | --- | --- | --- |
| `thread_queue_cleanup.bin` (8 threads, 4000 queue items) | 17,924,096 bytes | 17,269,120 bytes | PASS | [log](2027-01-01-v020-a-execution-model-probe/logs/thread-memory-darwin-arm64.log) |
| `queue_memory_bound.bin` (4 threads, 1000 queue items) | 15,761,408 bytes | 15,040,920 bytes | PASS | same log |

These are feasibility measurements of the probe binaries only, not
product binary-size or sustained-load claims.

### Checks, oracles and existing native evidence

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Pinned Spinel probe battery, local macOS 26 arm64 | all positive probes compile and run; stdout matches CRuby oracles; negative Ractor classified | 16/16 positive probes PASS; Ractor unsupported classification as above; all 16 positive stdout comparisons `yes` | PASS (local macOS 26 arm64) / NOT RUN (macOS 15 arm64, Linux x86-64) | [summary](2027-01-01-v020-a-execution-model-probe/logs/summary.log), [versions](2027-01-01-v020-a-execution-model-probe/logs/versions.log) |
| CRuby 3.4.13 `tools/check.rb` (local macOS 26 arm64) | all legs green | `check: all green`, exit 0 | PASS | [log](2027-01-01-v020-a-execution-model-probe/logs/check-cruby-3.4.13.log) |
| CRuby 4.0.10 `tools/check.rb` (local macOS 26 arm64) | all legs green | `check: all green`, exit 0 | PASS | [log](2027-01-01-v020-a-execution-model-probe/logs/check-cruby-4.0.10.log) |
| CRuby 4.1.0 `tools/check.rb` (local macOS 26 arm64) | all legs green | `check: all green`, exit 0 | PASS | [log](2027-01-01-v020-a-execution-model-probe/logs/check-cruby-4.1.0.log) |
| CRuby 4.0.10 frozen-string-literal oracle product tests | 21/21 PASS | `product tests: 21 PASS / 0 FAIL`, exit 0 | PASS | [log](2027-01-01-v020-a-execution-model-probe/logs/frozen-oracle-4.0.10.log) |
| CRuby 4.1.0 frozen-string-literal oracle product tests | 21/21 PASS | `product tests: 21 PASS / 0 FAIL`, exit 0 | PASS | [log](2027-01-01-v020-a-execution-model-probe/logs/frozen-oracle-4.1.0.log) |
| Pinned Spinel native probes (local macOS 26 arm64) | 6/6 probe goldens PASS | `make native-probes`: all 6 probes PASS | PASS (local macOS 26 arm64) | [log](2027-01-01-v020-a-execution-model-probe/logs/native-probes-darwin-arm64.log) |
| Pinned Spinel native smoke (local macOS 26 arm64) | `smoke: PASS` | `native smoke: PASS` | PASS (local macOS 26 arm64) | [log](2027-01-01-v020-a-execution-model-probe/logs/native-smoke-darwin-arm64.log) |
| Existing pinned Spinel native smoke/product tests on both targets (CI run at base `ca4cf72`) | both matrix legs PASS (native product tests, wire driver, SDK client, readiness) | `Native (pinned Spinel)` run `53047439423` at `ca4cf723f3c4d08cb47ffd2c454d4e10ba4b3ce4`: `darwin-arm64` success, `linux-x86_64` success, `m3-readiness` success | PASS (both targets; existing product source unchanged by this docs-only change) | [CI run record](2027-01-01-v020-a-execution-model-probe/logs/ci-native-run-53047439423.json) |
| Required native target probe battery (macOS 15 arm64, Ubuntu 24.04 x86-64) | compile/run probes on both required target platforms | no macOS 15 arm64 or Linux x86-64 runner used for arbitrary probes; local host macOS 26 arm64 | NOT RUN (reason above; #118 carried verification gate for both targets) | [summary](2027-01-01-v020-a-execution-model-probe/logs/summary.log) |
| Local macOS 26 pinned Spinel `native-test` | 21/21 product tests | covered by the successful CI native run at the same base source `ca4cf72`; not rerun locally to avoid a second heavy compile while another compile/resource limit was active | NOT RUN locally (CI PASS cited) | [CI run record](2027-01-01-v020-a-execution-model-probe/logs/ci-native-run-53047439423.json) |

## Compatibility and maintenance cost

- No product source, toolchain pin, product test, release artifact or
  frozen API change; the result answer is a decision record plus tracked
  probe inputs/logs. The linked living-doc update to `docs/roadmap.md`
  refreshed its pinned notice-inventory SHA256 in
  `tools/notice_inventory.rb` (same documented living-notice refresh
  precedent as #103/#124; no license conclusion changed). All local
  CRuby series checks and both frozen-string-literal oracle comparisons
  pass; docs link checks pass.
- Probe results prove the required concurrency/IO primitives on the
  pinned Spinel compiler on local macOS 26 arm64 (a non-target host),
  including an integrated bounded reader/worker/single-writer loop shape
  with prompt ping, cooperative cancellation observation, EOF and thread
  cleanup. This lowers the Spinel concurrency risk for Option 2 but does
  not replace macOS 15 arm64 / Linux x86-64 target probe confirmation or
  later product tests.
- Ractor is unsupported on pinned Spinel and its CRuby API is
  experimental/changed across series; the execution model does not use
  Ractor. `Timeout`/`Thread#kill` primitives compile and run on local
  macOS 26 arm64 Spinel but are not used as product deadline/interruption machinery;
  the decision uses cooperative cancellation/deadline semantics.
- macOS 15 arm64 and Linux x86-64 target probe batteries remain NOT
  RUN (only the non-target local macOS 26 arm64 host produced probe
  evidence). Existing native product tests/wire/client/readiness pass
  on both target platforms at base `ca4cf72`, so the product source
  remains compatible; however any concurrency implementation issue
  (#118) must execute the tracked probes on both required targets (or
  obtain an explicit Maintainer Decision) before native behavior is
  claimed. There is no discovered Spinel blocker on the local macOS 26
  arm64 host and no CRuby-only fallback is introduced.
- Follow-up: [ADR 0009](../decisions/0009-execution-model-and-concurrency.md)
  records Option 2 as the target model, retains synchronous v0.x default
  behavior, and updates sequencing/links in the roadmap and
  architecture/feasibility docs.

## Bounded conclusion

On local macOS 26 arm64 (non-target host), pinned Spinel `22e95820` compiles and runs all
required execution-model probe shapes (Thread/Mutex/Queue, Fiber,
ConditionVariable including timed wait, multi-pipe `IO.select`,
non-blocking reads/timeouts, monotonic clock, `Timeout`, OS signals,
cooperative cancellation polling while work runs, bounded single-writer
output with `SizedQueue`, cleanup, and an integrated bounded loop with
prompt ping/cancellation/EOF) with stdout matching CRuby 3.4.13/4.0.10/
4.1.0 and the 4.1.0 frozen-string-literal oracle on all positive cases;
the Ractor negative case is classified as unsupported/out of scope.
macOS 15 arm64 and Linux x86-64 target probe execution is NOT RUN and
is carried as a required verification gate for #118. The decision is ADR 0009: Option 2 bounded
reader/worker + single writer + cooperative context as the target model,
with synchronous default behavior preserved pending #114 and no CRuby-only
fallback. No product source or pin changed.
