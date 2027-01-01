# Post-v0.1.0 Spinel feasibility assessment

Status: assessment record, 2026-12-30. This evaluates the Spinel
native-compilation risk of the post-v0.1.0 roadmap features against the
pinned compiler and existing evidence. It changes no pin, product code
or support claim. Roadmap: [post-v010-roadmap.md](post-v010-roadmap.md).
Comparison matrix: [post-v010-feature-gap-analysis.md](post-v010-feature-gap-analysis.md).

## Pinned environment and evidence sources

- Compiler pin (unchanged): Spinel `master-22e95820` /
  `22e9582018369e9156ac36a2ccf599dede7916c3`, build host CRuby 4.0.10
  per [pins/toolchain.json](pins/toolchain.json).
- Supported native product targets: macOS 15 arm64 and Ubuntu 24.04
  x86-64 (v0.1.0 contract; [m3-distribution-contract.md](m3-distribution-contract.md)).
- Product CRuby series: 3.4.13 / 4.0.10 / 4.1.0, with the separate
  CRuby 4.1.0 `--enable-frozen-string-literal` oracle.
- Existing evidence: current product passes 21/21 native product tests
  and 74/74 distribution inventory cases on both native targets
  ([results/2026-12-30-ruby-41-support.md](results/2026-12-30-ruby-41-support.md));
  measured example binary sizes 2,707,824 bytes (macOS 15 arm64) and
  3,729,320 bytes (Linux x86-64), peak RSS medians 4,160–4,576 KiB
  (macOS) and 5,888–6,144 KiB (Linux)
  ([results/2026-12-23-m3-readiness.md](results/2026-12-23-m3-readiness.md)).
- New isolated probe (this roadmap prep): 8 authored plain-Ruby probes
  compiled and run with the pinned Spinel on local macOS arm64
  ([results/2026-12-30-post-v010-spinel-feasibility-probe.md](results/2026-12-30-post-v010-spinel-feasibility-probe.md)).
  **Linux x86-64 is NOT RUN.** These probes are feasibility evidence,
  not product tests; no full HTTP/TLS exchange, Fiber, or sustained
  concurrent load was exercised.
- Upstream evidence: Spinel AOT still cannot compile the official SDK
  (`regexp_parser` compile rejection; `xpin compile` fallback binary
  fails at runtime), while the Fluxpinel interpreter runs the SDK with a
  Psych stub
  ([results/2026-12-25-fluxpinel-reverification.md](results/2026-12-25-fluxpinel-reverification.md),
  [results/2026-12-27-mcp-gem-spinel-compat.md](results/2026-12-27-mcp-gem-spinel-compat.md)).
  aot_mcp retains the no-interpreter AOT posture
  ([ADR 0001](decisions/0001-independent-implementation.md)).

## Rating scale

The rating is **native-compatibility risk** for implementing the
dimension on the pinned Spinel compiler:

- **Low** — proven by current product tests or direct pinned-native
  evidence for the needed shape; normal regression tests suffice.
- **Medium** — primitives are partially proven, or the needed shape has
  known source-level restrictions that a bounded design can respect; a
  scoped investigation and both-target native tests are required.
- **High** — known blocker or deliberately excluded construct; adopting
  it would change the independent/static product constraints or require
  a maintainer decision.
- **Unknown** — not yet probed, or only probed on one platform for a
  small shape. Treat as a prerequisite investigation, never as PASS.

## Dimension matrix

| Dimension | Rating | Evidence | Proven / not proven | Required action before implementation |
| --- | --- | --- | --- | --- |
| Dynamic method generation / reflection | High | [ADR 0001](decisions/0001-independent-implementation.md), [results/2026-12-25-fluxpinel-reverification.md](results/2026-12-25-fluxpinel-reverification.md), [results/2026-12-27-mcp-gem-spinel-compat.md](results/2026-12-27-mcp-gem-spinel-compat.md); `lib/` static-structure contract in [api-reference.md](api-reference.md) | Official SDK AOT compile fails at `regexp_parser` reflection bootstrap; `autoload`, `define_singleton_method`, `const_get`-driven loading, `method_missing` dispatch, `eval` and runtime class generation are excluded by project rules. Current product never uses them and passes native tests. Fluxpinel interpreter runs the SDK but is not the AOT product posture. | Do not add reflection, `eval`, autoload, dynamic require or runtime codegen. A feature that genuinely needs them is a maintainer/architecture decision, not a routine implementation task. Dynamic class/file discovery stays out of milestones. |
| Runtime type inference | Medium | Current 21/21 native product tests; [AGENTS.md](../AGENTS.md) Spinel constraints; source uses bound `Kernel#class`, literal-class `rescue`, exact-class checks | Current static style and bounded outcome classes compile and behave identically. New polymorphic/duck-typed public APIs or variable-class `rescue`/`is_a?` have known unreliability; singleton overrides and `Hash#inspect` display need care. | Keep new APIs to plain classes/Hashes and literal-class checks; run the complete native product suite per issue; author CRuby/native parity cases for any new type-dispatch branch. |
| Thread / Fiber / concurrency | Medium | New probe `thread_mutex_queue.rb` PASS (Thread + Mutex + Queue) and `concurrent_cancel_poll.rb` PASS (reader poll timeout + Mutex cancellation flag via pipe wake) on macOS arm64; M3/M2 product tests are single-threaded; Linux NOT RUN | Basic thread creation, mutex synchronize, queue push/pop and an isolated reader-thread cancellation flag work on macOS arm64. Fiber, `ConditionVariable`, thread scheduling under load, cleanup/join edge cases, thread memory cost, and cross-platform native behaviour are unverified. | `v0.2.0-A` must probe Fiber, ConditionVariable, sustained load and both targets before a concurrency/serving-loop change is approved. Prefer a bounded single-writer design with at most one reader/worker concept; no unbounded thread pools. |
| IO multiplexing | Medium | New probe `io_select_pipe.rb` PASS (IO.pipe + IO.select + gets) and `concurrent_cancel_poll.rb` PASS (IO.select timeout + wake); current stdio transport uses blocking `readpartial` only | Single-pipe `IO.select` read readiness and timeout path work on macOS arm64. Multiple descriptors, write readiness/backpressure, `read_nonblock`, stdin/pipe EOF races, signal wakeups and Linux native are unverified. | `v0.2.0-A` must test the actual desired loop shape (stdin read + optional in-process notification queue, bounded buffers, EOF/cancel ordering) on both targets before changing the server loop. |
| Cancellation / timeout | Medium | New probe `process_clock.rb` PASS and `concurrent_cancel_poll.rb` PASS (in-process Mutex cancellation flag observed after pipe wake); current cancellation is observation-only ([server-contract.md](server-contract.md), [results/2026-12-23-m3-readiness.md](results/2026-12-23-m3-readiness.md)) | Monotonic time and a polling reader thread that exercises an `IO.select` timeout and observes a cooperative Mutex-guarded cancellation flag work in isolation. Interrupting a blocked Ruby handler, deadlines, cancellation racing with reply write, deterministic cleanup, and OS signal handlers are unverified. `Timeout`/OS signals not probed. | Design cooperative cancellation/deadline semantics (handler checks context; never fake preemption) in `v0.2.0-A`/`v0.2.0-C`; test real blocking handlers and race orders natively on both targets. If the pinned compiler cannot support the required bounded loop, stop and escalate as a Maintainer Decision instead of adding CRuby-only product behaviour. |
| HTTP / TLS / Socket | Unknown | New probes: `tcp_socket.rb` PASS (loopback TCP server/client), `openssl_context.rb` PASS (`OpenSSL::SSL::SSLContext.new` + SHA256 digest), `net_http_load.rb` PASS (`require "net/http"`); [results/2026-12-30-post-v010-spinel-feasibility-probe.md](results/2026-12-30-post-v010-spinel-feasibility-probe.md) | Basic socket, SSL context/digest construction and `net/http` loading compile/run on macOS arm64. No real `Net::HTTP` request, TLS handshake/certificate verification, HTTP server/SSE streaming, proxy/header behavior, or Linux execution was run. The probe's TLS evidence is **not** a full HTTP/TLS product proof. | `v0.6.0` must start with a dedicated Spinel HTTP/TLS/socket feasibility investigation (both targets; real loopback HTTP and HTTPS handshake, certificate verification, streaming, signal/timeouts). Until PASS + maintainer decision, remote transport stays unimplemented; a CRuby-only transport would require explicit maintainer approval and a separate artifact/scope decision. |
| JSON Schema validation | Medium | Current M1-E/F bounded subset passes native product tests; [results/2027-01-01-schema-subset-expansion-feasibility.md](results/2027-01-01-schema-subset-expansion-feasibility.md) and [ADR 0011](decisions/0011-schema-subset-expansion-feasibility.md): local pinned Spinel arm64 ref/composition/determinism probes PASS, `Regexp.timeout` FAIL; required native targets NOT RUN; official SDK uses `json_schemer` + `regexp_parser` and cannot compile on Spinel; [protocol-core.md](protocol-core.md) §8 | `#113` recommends GO for bounded non-regexp expansion (local `$ref`/`$defs`, composition, object/array/conditional/numeric keywords, annotation-only `format`) and NO-GO for `pattern`/`patternProperties`/format assertion under the pinned Spinel scope (Ruby regexp is not ECMA-262 and Spinel does not enforce `Regexp.timeout`). Required native target evidence remains NOT RUN; maintainer disposition of ADR 0011 required. | Any expansion implementation issue must follow ADR 0011's bounded matrix and verify both required native targets; pattern/patternProperties and format assertion stay explicit Unsupported unless a Maintainer Decision approves a separate design/component. |
| Dynamic tool registration | Medium | Static registration/seal proven natively ([tool-dispatch.md](tool-dispatch.md), M0-D/M2-D); runtime `Class.new`/`define_singleton_method`/dynamic require excluded; `tools/list` change notifications not implemented | Adding/removing plain handler objects in an explicit registry API is ordinary Ruby and likely compatible. Runtime discovery/loading of new code via files/constants is high-risk reflection and conflicts with the static design. `listChanged` adds notification-delivery state, not codegen. | `v0.3.0` may design explicit register/update/remove APIs with sealed-state semantics and notification delivery; no runtime file/constant discovery. Native tests must cover sealed-state transitions and in-flight consistency. |
| External gem dependencies | High | Zero runtime dependencies (stdlib `json` only); official SDK dependency graph (`json_schemer` → `regexp_parser`/`hana`/`simpleidn`/`bigdecimal`); AOT compile rejection at `regexp_parser`; [README.md](../README.md), [THIRD_PARTY.md](../THIRD_PARTY.md) | Current product compiles with zero gems. Adding arbitrary gems to the AOT product is a known blocker/risk and requires license, native-extension and compiler review. | Preserve zero runtime dependencies for `lib/**` unless a reviewed decision approves a specific dependency with license + native-compilation evidence. Client/transport work uses Ruby stdlib only (e.g., `json`, `openssl`, `socket`, `net/http` only where stdlib is available on the pinned runtime) and must be verified natively. |
| Memory allocation | Medium | M3-G measured peak RSS 4.2–4.6 MiB (macOS 15 arm64) and 5.9–6.1 MiB (Linux x86-64) for the current example; bounded codec/schema/transport ([results/2026-12-23-m3-readiness.md](results/2026-12-23-m3-readiness.md)) | Current per-process footprint is small and bounded. Concurrency, reader/writer buffers, subscription state, HTTP/TLS and larger content blocks add unmeasured memory; heap/GC behavior under sustained load is not measured. | Every execution/transport/content feature must define hard bounds (queue size, frame/result bytes, subscription count, timeout) and include measurement/negative bounds evidence where it changes allocation. |
| Binary size | Low | M3-G: binary 2,707,824 B (macOS 15 arm64) / 3,729,320 B (Linux x86-64); tarballs 1,137,647 B / 1,481,072 B; current code 6,546 lines of `lib/` | Current binary is small and static/auditable. Adding `net/http`/OpenSSL/Fiber/thread support to a compiled binary may increase size; not measured for future features. | Keep features opt-in/modular where possible; record binary-size deltas in each milestone's distribution evidence; reject unnecessary dependencies. |
| Native portability | Medium | Pinned native product targets verified: macOS 15 arm64 (minos 15.0) and Ubuntu 24.04 x86-64 (glibc 2.38); new probe only macOS arm64; [pins/toolchain.json](pins/toolchain.json), [m3-distribution-contract.md](m3-distribution-contract.md) | Two target platforms are verified for the current product. The new probe is one platform only; other OS/architecture/ABI targets and cross-platform thread/socket/TLS behavior are unverified. Homebrew OpenSSL auto-detection on macOS is recorded in the pin build log; Linux OpenSSL availability/build linkage for new TLS features is unverified. | Any new native primitive must be verified on both required targets in the mandatory `native.yml` legs; do not claim portability outside the two targets. Keep the pin unchanged unless a separate reviewed pin-promotion process passes full validation. |

## Feature-level feasibility gates

| Roadmap feature | Spinel gate | Blocking condition |
| --- | --- | --- |
| Progress notifications (synchronous callback output) | Low | `v0.2.0-A` decides whether output notifications can be emitted by the handler context safely (single writer, ordering, bounds). |
| Cooperative cancellation, deadlines, interleaved input | Medium | `v0.2.0-A` spikes must PASS on both required native targets before implementation issue `v0.2.0-G` proceeds; otherwise Maintainer Decision. |
| JSON Schema subset expansion | Medium | `#113` / [ADR 0011](decisions/0011-schema-subset-expansion-feasibility.md) recommends GO for bounded non-regexp expansion (local `$ref`/`$defs`, composition, object/array/conditional/numeric keywords, annotation-only `format`) and NO-GO for `pattern`/`patternProperties`/format assertion; required native target evidence remains NOT RUN under Maintainer Decision trigger 2 before any implementation issue is created. |
| Resources / prompts / completion / pagination / content blocks | Low | No new runtime primitive expected; keep bounded content/URI/JSON handling and run full native suite. |
| MCP Client (stdio) | Medium | Shared protocol core stays pure Ruby; process spawn/stdio/pipe behaviour must be tested natively; legacy server-request demux needs `v0.2.0-A` reader design. |
| Modern protocol 2026-07-28 | Medium | JSON/state/streaming shapes; `subscriptions/listen` needs streaming/concurrency design proven on Spinel. |
| Streamable HTTP + OAuth 2.1 | Unknown | `v0.6.0` feasibility investigation (real HTTP/TLS, both targets, cert verification, streaming, timeouts) before any implementation issue is created. |
| Tasks extension | Unknown | Async/durable execution and storage architecture not investigated; stays backlog. |

## Rules and maintainer decisions

1. **No silent CRuby-only product feature.** If a planned feature cannot
   run on the pinned Spinel, implementation stops and raises a Maintainer
   Decision: defer, narrow the scope/contract, or approve an explicitly
   separated optional component/artifact with its own support matrix.
   Passing on CRuby never implies a native pass.
2. **No speculative pin changes.** The exact compiler pin remains
   `22e95820`; pin promotion uses the documented review path
   ([spinel-compatibility.md](spinel-compatibility.md)).
3. **Evidence per oracle stays separate.** CRuby 3.4.13/4.0.10/4.1.0,
   the 4.1.0 frozen-string-literal oracle, and pinned Spinel native
   macOS arm64 / Linux x86-64 are recorded independently.
4. **Unverified is not PASS.** Fiber, real HTTP/TLS, sustained thread
   load, Linux probe results and memory/size deltas remain NOT RUN until
   recorded evidence exists.
