# ADR 0009: Execution model and Spinel concurrency/IO decision

- Status: **proposed** (issue
  [#111](https://github.com/ttbc-dev/aot_mcp/issues/111), 2027-01-01);
  v0.2.0 execution-model contract (`:sync` default, opt-in `:bounded`)
  covered by the 2027-01-02 v0.2.0 maintainer approval record below
- Scope: post-v0.1.0 execution model, concurrency/IO feasibility and the
  supported Spinel shapes; no product source, toolchain pin, release
  artifact, public API freeze or wire contract change
- Related: [post-v010-architecture-impact.md](../post-v010-architecture-impact.md) §A,
  [post-v010-spinel-feasibility.md](../post-v010-spinel-feasibility.md),
  [post-v010-roadmap.md](../post-v010-roadmap.md),
  [server-contract.md](../server-contract.md),
  [session-request-accounting.md](../session-request-accounting.md),
  [api-reference.md](../api-reference.md),
  [result record](../results/2027-01-01-v020-a-execution-model-probe.md)

## Context

The v0.1.0 server is a synchronous single-reader/single-writer stdio
serving loop with one active request and one active handler. The
maintainer accepted the resulting limits for v0.1.0: `ping` during
long/blocked handler work, cancellation during work and EOF observation
while a handler runs are not prompt/concurrent; there is no
library-enforced handler deadline; outbound progress/log notifications,
concurrent requests and legacy server-to-client requests do not exist.

The post-v0.1.0 roadmap separates features that can be added to the
current loop from features that require an execution-model change:

- **Additive now:** outbound progress/log notifications via an additive
  handler context and the same single-writer output path; pagination;
  content types; schema expansion; output serialization/ordering.
- **Architecture-changing:** cooperative cancellation
  observation/interruption, bounded concurrent requests, library-enforced
  deadline outcomes, prompt `ping` during long work, and legacy
  server-to-client requests. These need a reader that keeps consuming
  input while work runs, a handler execution context and a bounded
  pending/active request map, all while one writer owns stdout.

[post-v010-architecture-impact.md](../post-v010-architecture-impact.md)
§A compared Option 1 (stay synchronous, additive only), Option 2
(bounded reader/worker + single writer + cooperative handler context)
and Option 3 (async/worker pool/Fiber). This ADR records the
evidence-based decision against the pinned Spinel compiler
(`docs/pins/toolchain.json`: `master-22e95820` /
`22e9582018369e9156ac36a2ccf599dede7916c3`) and the tracked probe
battery in
[results/2027-01-01-v020-a-execution-model-probe/inputs/](../results/2027-01-01-v020-a-execution-model-probe/inputs/).

## Current invariants and owned seams

The existing contract must survive any execution-model change. The
seams that own it are:

| Seam | Current owner and reference | Invariant to preserve |
| --- | --- | --- |
| Single complete output writer | `lib/aot_mcp/server.rb` `#write_envelope` / `#bounded_reply_json` (`server.rb:327`, `:333`); `lib/aot_mcp/transport/stdio.rb` `#write_message` / `#validated_copy` (`stdio.rb:115`, `:182`) | Every reply/notification is one complete M1-serialized envelope plus exactly one LF; one writer owns output; no direct writes from other threads/handlers; no partial-write retry; output bound `MAX_OUTPUT_BYTES = 8_388_608` (`stdio.rb:14`). |
| Bounded input framing | `lib/aot_mcp/transport/stdio.rb` `#read_outcome` / `#read_chunk` (`stdio.rb:79`, `:140`); `MAX_FRAME_BYTES = 1_048_576`, `READ_CHUNK_BYTES = 4_096` (`stdio.rb:12-13`) | One frame at a time, LF strictness, UTF-8/CR checks, oversize discard/resync, no unbounded input queue; pending frame bytes stay bounded. |
| Lifecycle commit ordering | `lib/aot_mcp/server.rb` `#serve_initialize` (`server.rb:230`); `lib/aot_mcp/session/lifecycle.rb` `#commit_initialize` (`lifecycle.rb:220`) | `initialize` enters `initialize_accepted` only after its result is written and flushed; write failure closes without committing; duplicate initialize keeps `-32600` semantics. |
| Request identity and bounded outstanding state | `lib/aot_mcp/session/request_tracker.rb` `ActiveRequest` (`:63`), `#record` (`:236`), `#start` (`:294`), `#discard` (`:373`), `#finish` (`:390`), `#close` (`:440`); `MAX_ID_BYTES` (`:57`) | Exact ID echo/type-sensitive equality, owned immutable keys, at most bounded outstanding requests, no lifetime completed-ID history, duplicate pending/active rejected `-32600` without mutating state, one finish releases once. |
| Lifecycle/admission and dispatch ordering | `lib/aot_mcp/server.rb` `#handle_request` (`server.rb:176`), `#serve_admitted` (`server.rb:254`); `lib/aot_mcp/session/lifecycle.rb` `#admit_request` (`lifecycle.rb:188`); `lib/aot_mcp/protocol/boundary.rb` `handle_classified` (`boundary.rb:285`) | No handler invocation before params validation, tool lookup and schema validation; lifecycle errors and boundary error channels map as frozen; sanitized failures never serialize exception text. |
| Notification/response silence | `lib/aot_mcp/server.rb` `#route_notification` (`server.rb:152`), `#route_response` (`server.rb:164`); `lib/aot_mcp/session/request_tracker.rb` `#route_notification` (`:409`), `#route_response` (`:429`) | Notifications never produce replies; inbound response-shaped frames stay silent unless explicitly correlated to an in-scope server-initiated request; cancellation validation issues remain observation-only in the default sync mode. |
| EOF/fatal close cleanup | `lib/aot_mcp/server.rb` `#run_loop` / `#close_session` (`server.rb:96`, `:360`); `lib/aot_mcp/session/lifecycle.rb` `#close` (`:286`); `request_tracker.rb` `#close` (`:440`) | EOF/fatal I/O/close releases session-owned state and terminates; a new connection gets fresh lifecycle/tracker/transport instances (`server.rb:73`). |

Progress tokens are already stored from the validated active request
(`RequestTracker#start`, `server.rb` token extraction); they are not
acted on in the sync model. The current loop handles one frame through
validation, handler execution, serialization, write and flush before
reading the next frame (`server.rb:96–123`).

## Probe evidence

Authored plain-Ruby probes are tracked under
[results/2027-01-01-v020-a-execution-model-probe/inputs/](../results/2027-01-01-v020-a-execution-model-probe/inputs/)
and were compiled/run with the exact pinned Spinel compiler on local
macOS 26 arm64 (`Darwin 25.6.0 arm64`), which is **not** one of the two
required native product targets (macOS 15 arm64 and Ubuntu 24.04
x86-64): `spinel unreleased (22e95820) [apple clang 21.0.0 (cc)]`,
SHA256 `0be86c3a…`. Same probe inputs were
also run on CRuby 3.4.13 / 4.0.10 / 4.1.0 and the CRuby 4.1.0
`--enable-frozen-string-literal` oracle. Exact commands, versions and
per-case logs are in the
[result record](../results/2027-01-01-v020-a-execution-model-probe.md)
and `.../logs/summary.log`.

Summary of observed statuses:

| Probe shape | Spinel local macOS 26 arm64 | Spinel macOS 15 arm64 | Spinel Linux x86-64 | CRuby comparison |
| --- | --- | --- | --- | --- |
| Thread + Mutex + Queue contention/join | PASS | NOT RUN | NOT RUN | PASS (identical stdout on all four CRuby oracles) |
| Thread queue cleanup and repeated thread cycles | PASS | NOT RUN | NOT RUN | PASS |
| Queue memory/GC bound after drain | PASS | NOT RUN | NOT RUN | PASS |
| Fiber resume/yield/alive | PASS | NOT RUN | NOT RUN | PASS |
| ConditionVariable signal/wait | PASS | NOT RUN | NOT RUN | PASS |
| ConditionVariable timed wait | PASS | NOT RUN | NOT RUN | PASS |
| `IO.select` over multiple pipes + timeout | PASS | NOT RUN | NOT RUN | PASS |
| Non-blocking read (`exception: false`) + timeout/EOF | PASS | NOT RUN | NOT RUN | PASS |
| Monotonic clock/deadline polling | PASS | NOT RUN | NOT RUN | PASS |
| `Timeout.timeout` interrupt + bounded completion | PASS | NOT RUN | NOT RUN | PASS |
| OS signal trap delivery | PASS | NOT RUN | NOT RUN | PASS |
| Cancellation polling while work runs with wake pipe | PASS | NOT RUN | NOT RUN | PASS |
| Bounded writer queue + single complete-line writer | PASS | NOT RUN | NOT RUN | PASS |
| Integrated bounded reader + worker + single writer shape (prompt ping, cancellation, EOF, cleanup) | PASS | NOT RUN | NOT RUN | PASS |
| Thread exception cleanup/re-raise | PASS | NOT RUN | NOT RUN | PASS |
| Thread kill cleanup `ensure` behavior | PASS | NOT RUN | NOT RUN | PASS |
| Ractor availability (negative/out-of-scope construct) | PASS as unsupported classification (`ractor_available=false`) | NOT RUN | NOT RUN | CRuby prints `ractor_available=true` (expected divergence) |

The required native target probe batteries are **NOT RUN** for both
macOS 15 arm64 and Ubuntu 24.04 x86-64: the local host is macOS 26
arm64 (non-target) and no target runner was used for this arbitrary
probe battery. The existing native CI workflow at `ca4cf72` passed the
existing product tests on both target platforms, but does not execute
these new probe inputs. No target-host or Linux probe result is
presented as PASS. The tracked probes must be run on both required
native targets before any concurrency product code ships (carried
condition for #118), or a Maintainer Decision must explicitly
disposition the target.

A failed native probe is not treated as a product bug here; the Ractor
probe is a documented negative/unsupported-construct case. Timeout/kill
support exists on local macOS 26 arm64 Spinel, but their cleanup/interruption hazards
are why the execution model uses cooperative cancellation, not
preemptive thread injection.

## Decision

**Choose Option 2 — a bounded reader/worker + single-writer execution
model with a cooperative handler context — for the post-v0.1.0 target
architecture; keep the existing synchronous serial behavior as the
v0.x default until a reviewed v0.2.0 API change says otherwise.**

1. **Target architecture (Option 2, for #117/#118/#119 and later).**
   - One dedicated reader consumes input frames while work runs; one
     dedicated writer owns all stdout serialization/flush; a bounded
     worker capacity (initial product shape: fixed bounded slots, at
     most one handler-executing slot) runs handlers/control work. No
     per-request unbounded thread creation, no worker pool, no generic
     async framework.
   - A bounded pending/active request map replaces the single
     pending/single active slots while preserving exact ID rules,
     duplicate rejection, owned keys, no lifetime history, bounded
     outstanding state and deterministic finish/close cleanup.
   - A handler execution context is additive: existing
     `call(arguments)` handlers keep working; the context exposes
     cooperative cancellation polling, a monotonic deadline, progress
     and log/notification emission through the server-owned output path
     (subject to the reviewed v0.2.0 API).
   - All replies/notifications go through the single writer, which owns
     the bounded outbound queue and flush; ordering and backpressure are
     explicit (see "Execution invariants" below).
   - `ping`/control requests that do not invoke a tool handler can be
     answered through the reader/control path while a handler runs,
     subject to writer ordering and Ruby scheduling. Handler execution
     concurrency stays bounded (initial target: one active handler).
   - Legacy server-to-client requests remain out of v0.2.0 scope; the
     reader + pending-map seam makes them possible later (v0.4.0/v0.5.0
     require a separate decision in the context of 2026-07-28 MRTR).

2. **Default versus opt-in behavior.**
   - Preserve the v0.1.x synchronous serial default for `Server#serve_stdio`
     in the v0.2.0 API unless #114 explicitly records a breaking change
     with migration notes. The additive progress/log callback path can
     exist on the sync path; bounded reader/worker concurrency and
     concurrent request admission are opt-in via a reviewed configuration
     in #114/#118.
   - When bounded mode is selected, its bounds, ordering and shutdown
     rules are part of the contract; it must not silently downgrade to
     CRuby-only if Spinel blocks a required shape.

3. **Cancellation and deadline semantics (cooperative, not preemptive).**
   - Cancellation is a flag/wakeup observed by the handler context at
     cooperative check points. The reader can observe
     `notifications/cancelled` while a handler runs and mark the exact
     active request. If cancellation is observed before the reply is
     committed to the single writer, the server suppresses the reply
     (or emits the contract-defined cancelled outcome from #118) and
     releases the active record; if the reply was already committed to
     the writer, the reply stands (race resolved by writer commit order,
     never by concurrent writes).
   - Deadlines are monotonic timestamps exposed on the context; handlers
     poll/check them cooperatively. Expiry before reply commit abandons
     the successful result and produces the defined deadline outcome
     (#118/#114) with sanitized error semantics; a blocked handler is
     not interrupted. The server never promises arbitrary-handler
     preemption and does not use `Timeout`/`Thread#raise`/`Thread#kill`
     as product deadline machinery (the probes show they exist on
     local macOS 26 arm64 Spinel, but their cleanup hazards make
     preemption inappropriate).
   - `initialize` lifecycle transition ordering is unchanged: its reply
     commit/flush precedes `initialize_accepted`, under the same
     serialization/ownership rules.

4. **Legacy server-to-client requests.**
   - Not implemented by this decision. If later approved, they require
     a bounded outbound pending-request map, reader routing of correlated
     responses, timeout/cancellation and writer ordering; unrelated
     inbound frames must still be routed independently. The 2026-07-28
     revision's MRTR direction is forward context only.

## Capability classification

| Capability | Additive to current loop? | Required invariants / bounds / ordering |
| --- | --- | --- |
| Outbound progress notifications | Yes for emission, via additive handler context callback and the existing single writer; no reader split required for outbound-only emission | Complete M1 JSON envelope + LF per notification; request-scoped progress only while request active; progress token accepted only from active request; progress values monotonic per contract; no notification after completion; output bound applies; single writer owns writes; callback backpressure/bounded queue rule defined for bounded mode. |
| Outbound logging notifications (2025-11-25 logging utility) | Yes, same output path as progress | Notification silence/no reply; bounded output; no log after session close; writer ownership; capability advertisement added only when implemented. |
| Output serialization/ordering | Additive (already proven single writer) but becomes a hard multi-thread invariant | One writer owns stdout; complete envelope + LF; no interleaving/partial writes; request-scoped notifications precede that request's reply; no notification after completion; write failure closes session with status 1; no retry after possible partial write. |
| Cooperative cancellation observation/interruption | No — architecture change (reader must consume frames while handler runs; handler context must expose check) | Reader routes validated `notifications/cancelled` to exact active ID; cancellation flag owned under mutex/atomic-like coordination; only active non-initialize request matches; stale/duplicate/unknown/malformed remain silent; cancellation before reply commit suppresses per contract; reply-commit race resolved by writer ordering; active state released exactly once. |
| Library-enforced deadline | Partly additive as context timestamp; architecture change for server-enforced expiry/outcome while work runs | Monotonic clock; deadline stored per active request with owned bounds; handler cooperatively checks; expiry produces defined sanitized outcome before reply commit; no preemption claim for blocked handler; timer/wakeup count bounded; cleanup on finish/close. |
| Concurrent requests / prompt ping | No — architecture change (one-active-request model in `RequestTracker` and serving loop changes) | Bounded pending/active map keyed by exact ID; duplicate active/pending rejected `-32600`; per-request ordering and notifications-before-reply; bounded concurrency slots and outbound queue; `ping` answered by control path while one handler runs; lifecycle/admission transitions serialized; cleanup on cancel/error/EOF; no lifetime completed-ID history. |
| Legacy server-to-client requests (2025-11-25) | No — architecture change, deferred | Bounded outbound pending request map; reader routes matching responses while handler waits; timeout/cancel/cleanup; inbound response silence unchanged when uncorrelated; separate reviewed decision due 2026-07-28 deprecation/MRTR. |

## Execution invariants (target model)

- **INV-EXEC-01 (single writer):** every outbound reply or notification
  is exactly one M1-serialized envelope plus one LF, produced by one
  writer owner; no other thread writes/flushes; no partial-write retry;
  maximum 8,388,608 output bytes; a write failure closes the connection
  and releases state.
- **INV-EXEC-02 (bounded input/output/queues):** input framing remains
  bounded by `MAX_FRAME_BYTES`/`READ_CHUNK_BYTES`; pending frame bytes
  stay bounded; outbound queue depth, pending request count, active
  handler slots and worker threads have explicit documented bounds; no
  unbounded queue/timer/thread pool or per-request thread explosion.
- **INV-EXEC-03 (request accounting):** exact ID type-sensitive echo and
  owned keys; duplicate pending/active rejected `-32600` without
  mutating state; outstanding states bounded and released exactly once
  on reply/suppression/error/close; no session-lifetime completed-ID
  history; completed-ID reuse remains a sender violation with no server
  detection.
- **INV-EXEC-04 (dispatch/validation ordering):** no handler invocation
  before params validation, tool lookup and schema validation; error
  channels and sanitized texts unchanged; unexpected internal failures
  map to sanitized `-32603`; no exception detail on the wire.
- **INV-EXEC-05 (lifecycle commit):** `initialize` enters
  `initialize_accepted` only after its reply is committed/flushed;
  failed write closes and never commits; duplicate initialize remains
  `-32600` with the frozen message; `initialized` transition remains
  serialized.
- **INV-EXEC-06 (notification ordering and silence):**
  request-scoped progress/log notifications are enqueued before that
  request's reply; no notification after completion or close; inbound
  notifications and uncorrelated response-shaped frames remain silent;
  `notifications/cancelled` validation and matching rules unchanged.
- **INV-EXEC-07 (cooperative cancellation):** cancellation is a
  non-preemptive flag observed at handler safe points; reader observes
  it while work runs; suppression/race outcome is defined at writer
  commit; release happens exactly once; no `Timeout`/`Thread#kill`
  product preemption.
- **INV-EXEC-08 (deadline):** deadlines use `Process::CLOCK_MONOTONIC`;
  expiry outcome is defined and sanitized; blocked handlers cannot be
  forced to return; no hard preemption is promised.
- **INV-EXEC-09 (EOF/close):** reader observes EOF/close; no new work is
  admitted; pending/queued state is cleared; active work is cooperatively
  cancelled and joined/bounded before `serve_stdio` returns; no orphan
  threads/queues remain; a new connection starts with fresh state.
- **INV-EXEC-10 (runtime parity):** the same Ruby source path must
  compile/run under the pinned Spinel on both required native targets
  (macOS 15 arm64 and Ubuntu 24.04 x86-64) and pass CRuby
  3.4.13/4.0.10/4.1.0 plus the 4.1.0 frozen-string-literal oracle; if a
  required shape fails on pinned Spinel, implementation stops for a
  Maintainer Decision (defer/narrow/separately approved component), never
  a silent CRuby-only fallback.

## Options rejected

- **Option 1 (stay synchronous, additive only):** rejected as the
  target model because it cannot keep reading input while a handler
  runs, so cancellation observation, prompt `ping`, concurrent
  requests and legacy server-to-client correlation remain impossible;
  it is retained only as the v0.x default/fallback if a maintainer
  chooses not to upgrade or the native gate fails.
- **Option 3 (async event loop / general worker pool / Fiber
  scheduler):** rejected for this iteration: no measured requirement
  beyond Option 2, Fiber/Ractor scheduler complexity increases Spinel
  risk (Ractor is unavailable on pinned Spinel; Fiber works in the
  probe but a scheduler is an unnecessary new mechanism), and it
  conflicts with the minimal static/dependency posture. Revisit only
  for a measured requirement Option 2 cannot serve.
- **Preemptive `Timeout`/`Thread#raise`/`Thread#kill` deadlines:**
  rejected as product semantics due cleanup/interruption hazards on
  handler state and Spinel parity risk, even though the isolated
  `Timeout`/kill probes pass on local macOS 26 arm64 (non-target host).
  Cooperative check points
  are the contract.

## Spinel blocker and Maintainer Decision status

No pinned-Spinel blocker was found on the non-target local macOS 26
arm64 host for the required probe shapes (threads/mutex/queue, Fiber,
ConditionVariable, multi-pipe `IO.select`, non-blocking reads/timeouts,
monotonic clock, signal/Timeout, cooperative cancellation polling,
bounded single-writer output and the integrated bounded loop shape).
Ractor is unsupported on pinned Spinel and is explicitly out of
scope/not used. Both required native target probe batteries (macOS 15
arm64 and Linux x86-64) are **NOT RUN**; this is a recorded verification
condition, not a PASS.

If either required target probe battery or the later product
implementation under #118 shows a required shape cannot compile/run on
pinned Spinel `22e95820`, raise a Maintainer Decision request with the
exact failing probe/log and options (defer the capability, narrow its
contract, or approve a separately componentized artifact with its own
support matrix). Do not add a CRuby-only product path and do not change the
compiler pin in this issue.

## Compatibility and migration

- No `lib/**`, `examples/**`, `test/**` product test, `docs/pins/toolchain.json`,
  release artifact, frozen API reference or wire behavior changes in
  #111; this ADR is a decision record plus probe evidence only.
- Preserving the synchronous default avoids a silent v0.1.x behavioral
  break; any new public configuration/context surface is additive and
  requires the API review/ADR 0006 process in #114 with release-note
  migration notes if observable behavior changes.
- A bounded concurrency mode changes observable timing (prompt ping,
  interleaving, cancellation) and must ship with authored happy/error/
  boundary tests on CRuby 3.4.13/4.0.10/4.1.0, the 4.1.0 frozen oracle,
  and pinned Spinel native macOS 15 arm64 + Linux x86-64 before it is
  claimed.
- Follow-up sequencing: #112 transport boundary and #113 schema
  feasibility can proceed in parallel; #114 API/contract records the
  opt-in surface/default; #117/#119 notification work builds on the
  single writer; #118 implements cooperative cancellation/deadline and
  must execute the tracked probe battery on both required native targets
  (macOS 15 arm64 and Linux x86-64) first. Role separation:
  no feature that needs concurrency is silently made CRuby-only.

## Consequences

- The roadmap's execution-model decision gate is recorded: Option 2 is
  the target architecture, default v0.x sync behavior is preserved, and
  all capability classifications/invariants are explicit for #114/#117/
  #118/#119.
- The probe battery and result record are reusable evidence for #118's
  native gate; macOS 15 arm64 and Linux x86-64 target confirmation remains
  open and honest.
- Probe RSS observations (about 15.8–17.9 MB decimal, or 15.0–17.1 MiB,
  for the small thread/queue probe binaries) are feasibility
  measurements, not product binary-size or sustained-load claims;
  product measurement/distribution evidence must be collected when
  concurrency is actually added.

## v0.2.0 maintainer approval record (2027-01-02)

The maintainer decision recorded in issue #120 (2027-01-02 comment) and
release tracking issue #154 approves the v0.2.0 implemented and verified
Public API and compatibility contract (#114–#120 and related ADRs
0006/0009/0010/0011/0012), including this Option 2 execution model as
shipped in v0.2.0: `execution: :sync` remains the default, cooperative
cancellation/deadline context and `execution: :bounded` are opt-in, and
no forced handler preemption/kill is claimed. The #111 local macOS 26
arm64 probe evidence and the later required-target native evidence in
the #120 integration record are preserved as recorded; this approval is
of the product specification only and does not approve a release
candidate, tag, release or publication.
