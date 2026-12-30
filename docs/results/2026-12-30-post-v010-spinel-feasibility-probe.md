# Experiment result: Post-v0.1.0 isolated Spinel feasibility probe (concurrency, I/O, sockets, TLS, regexp)

Status: **PASS on local macOS arm64**; Linux x86-64: **NOT RUN**.
These are isolated probe results for roadmap planning only — they are
not product tests, do not change the committed compiler pin, and do
not establish a product compatibility claim.

Issue: post-v0.1.0 roadmap preparation — provide direct evidence for the
Spinel feasibility assessment behind the post-v0.1.0 architecture and
milestone plan (no product issue; planning input).

## Reproduction

- Date, host: 2026-12-30, macOS 26 arm64 (Darwin 25.6.0, aarch64).
  Linux x86-64 was not available on this host and is **NOT RUN**.
- Compiler pin (unchanged, see
  [docs/pins/toolchain.json](../pins/toolchain.json)): Spinel
  `master-22e95820` / `22e9582018369e9156ac36a2ccf599dede7916c3`,
  `spinel --version` printed
  `spinel unreleased (22e95820) [apple clang 21.0.0 (cc)]`.
- CRuby baseline check on the PR checkout (after merging `main` at
  `ba31f45`): `make check` under CRuby 4.0.10 passed 225 checks /
  0 failures (21/21 product test entries, `check: all green`). The same
  supported CRuby 4.1.0 interpreter was run on each probe input
  (`mise exec ruby@4.1.0 -- ruby <input>`), producing identical stdout
  and exit 0 for all 8 inputs. CRuby 3.4.13 / 4.0.10 probe comparisons
  were **NOT RUN**. The probe binaries are standalone native executables
  and were run outside CRuby.
- Probe inputs are original authored plain-Ruby files under
  [2026-12-30-post-v010-spinel-feasibility-probe/inputs/](2026-12-30-post-v010-spinel-feasibility-probe/inputs/).
  No third-party code was copied. No repository source, pins, product
  tests, or release artifacts were modified by the probe.
- Exact commands (run from the repository root; native binaries stayed in
  `/tmp`, while the compile/run logs, CRuby comparison outputs and exit
  status summary are tracked under
  [2026-12-30-post-v010-spinel-feasibility-probe/logs/](2026-12-30-post-v010-spinel-feasibility-probe/logs/)):

```sh
SPINEL=$HOME/.local/spinel-master-22e95820/bin/spinel
INPUTS=docs/results/2026-12-30-post-v010-spinel-feasibility-probe/inputs
LOGS=docs/results/2026-12-30-post-v010-spinel-feasibility-probe/logs
OUT=/tmp/post-v010-spinel-probe
rm -rf "$OUT" && mkdir -p "$OUT" "$LOGS"
{
  "$SPINEL" --version
  uname -srm
  mise exec ruby@4.1.0 -- ruby -v
  for f in "$INPUTS"/*.rb; do
    name=$(basename "$f" .rb)
    perl -e 'alarm 120; exec @ARGV' -- "$SPINEL" "$f" -o "$OUT/$name.bin" \
      > "$LOGS/$name.compile.log" 2>&1
    cst=$?
    cat "$LOGS/$name.compile.log"; echo "compile_status=$cst"
    if [ -x "$OUT/$name.bin" ]; then
      perl -e 'alarm 15; exec @ARGV' -- "$OUT/$name.bin" \
        > "$LOGS/$name.run.log" 2>&1
      rst=$?
      cat "$LOGS/$name.run.log"; echo "run_status=$rst"
    else
      rst=missing
      echo "run_status=$rst"
    fi
    mise exec ruby@4.1.0 -- ruby "$f" > "$LOGS/$name.cruby.log" 2>&1
    crst=$?
    cat "$LOGS/$name.cruby.log"; echo "cruby_status=$crst"
    if [ "$rst" = 0 ] && cmp -s "$LOGS/$name.run.log" "$LOGS/$name.cruby.log"; then
      echo "stdout_match=yes"
    else
      echo "stdout_match=no"
    fi
  done
} | tee "$LOGS/summary.log"
```

## Observations

| Check (input) | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Thread + Mutex + Queue (`thread_mutex_queue.rb`) | compile; worker updates counter and pushes to Queue | `thread=worker counter=1`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/thread_mutex_queue.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/thread_mutex_queue.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/thread_mutex_queue.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/thread_mutex_queue.cruby.log) |
| IO.pipe + IO.select + read (`io_select_pipe.rb`) | compile; ready is true; line read | `ready=true line="hello\n"`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/io_select_pipe.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/io_select_pipe.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/io_select_pipe.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/io_select_pipe.cruby.log) |
| Monotonic clock (`process_clock.rb`) | compile; elapsed positive | `elapsed_positive=true`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/process_clock.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/process_clock.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/process_clock.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/process_clock.cruby.log) |
| TCP server/client (`tcp_socket.rb`) | compile; loopback connect and read | `socket="hi\n"`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/tcp_socket.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/tcp_socket.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/tcp_socket.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/tcp_socket.cruby.log) |
| OpenSSL context + SHA256 (`openssl_context.rb`) | compile; SSLContext constructs; digest matches known value | `ctx=true digest_ok=true`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/openssl_context.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/openssl_context.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/openssl_context.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/openssl_context.cruby.log) |
| `require "net/http"` loads (`net_http_load.rb`) | compile; require succeeds | `nethttp=ok`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/net_http_load.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/net_http_load.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/net_http_load.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/net_http_load.cruby.log) |
| Regexp construction + match (`regexp_match.rb`) | compile; ASCII pattern match/reject | `match=true reject=false`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/regexp_match.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/regexp_match.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/regexp_match.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/regexp_match.cruby.log) |
| Reader thread + IO.select timeout + cancellation flag with wake pipe (`concurrent_cancel_poll.rb`) | compile; timeout path exercised; reader observes Mutex-guarded cancellation flag after pipe wake | `timeout_seen=true cancel_seen=true`, exit 0 | PASS | [input](2026-12-30-post-v010-spinel-feasibility-probe/inputs/concurrent_cancel_poll.rb), [compile](2026-12-30-post-v010-spinel-feasibility-probe/logs/concurrent_cancel_poll.compile.log), [run](2026-12-30-post-v010-spinel-feasibility-probe/logs/concurrent_cancel_poll.run.log), [CRuby](2026-12-30-post-v010-spinel-feasibility-probe/logs/concurrent_cancel_poll.cruby.log) |
| CRuby 4.1.0 comparison (all 8 inputs) | same stdout and exit 0 as the native probe | identical stdout for all 8 inputs, exit 0 | PASS | [summary.log](2026-12-30-post-v010-spinel-feasibility-probe/logs/summary.log); per-input logs above |

Not exercised by this probe (unverified, must not be reported as PASS):

- Fiber / non-blocking socket APIs / `IO#read_nonblock` / `IO.select`
  across multiple sockets and OS signal handlers (the cancellation flag
  in `concurrent_cancel_poll.rb` is in-process, not a signal handler).
- A real `Net::HTTP` request (loopback plain HTTP or HTTPS handshake)
  and certificate verification; only library load and SSL context/digest
  construction were exercised.
- Thread scheduling and memory behaviour under sustained concurrent
  load, thread cleanup/join edge cases, and output serialization races.
- Linux x86-64 native execution, and CRuby 3.4.13/4.0.10 probe
  comparisons (only CRuby 4.1.0 comparison was run; the probe binaries
  do not embed CRuby).
- Binary size / RSS impact of adding threads, sockets or OpenSSL to a
  product binary — the M3-F/G measurements cover the current product
  binary only, not these features.

## Compatibility and maintenance cost

- These primitives compile and run on the pinned Spinel for the small
  exercised shapes. That is feasibility evidence, not a compatibility
  guarantee for a full HTTP/TLS stack or a concurrent product server.
- Any product use still has to pass the normal gates: authored tests on
  CRuby 3.4.13/4.0.10/4.1.0 and the 4.1.0 frozen-string-literal oracle,
  pinned Spinel native tests on macOS 15 arm64 and Ubuntu 24.04 x86-64,
  wire parity and real-client interop, plus clean-runtime/native
  distribution checks when the artifact shape changes.
- A feature whose Spinel support remains unproven is not silently made
  CRuby-only; it goes through a Maintainer Decision after the relevant
  feasibility investigation.

## Bounded conclusion

On local macOS arm64, the pinned Spinel compiles and runs isolated
probes for threads/mutex/queue, IO.select over pipes with a timeout
and cooperative cancellation flag, monotonic time,
loopback TCP sockets, basic OpenSSL context/digest, loading `net/http`,
and a simple regular expression. This lowers the "basic primitive
absent" risk for progress/cancellation and remote-transport planning,
but full concurrency semantics, a real HTTP/TLS client/server exchange,
multi-target native verification and performance/size impact remain
**unverified** and are prerequisites for the dependent milestones.
The committed pin and product code are unchanged. Next action:
`v0.2.0-A` execution-model decision and `v0.6.0` HTTP/TLS feasibility
investigation should re-run the full probes on both required targets.
