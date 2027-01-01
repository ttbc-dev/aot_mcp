# Post-v0.1.0 architecture impact assessment

Status: assessment record, 2026-12-30. Scope: the architectural changes
needed for the post-v0.1.0 roadmap, with the current v0.1.0 architecture
as the baseline. It does not implement or approve a change; the
decisions are framed for the roadmap issues and maintainer review.
Supporting records:
[post-v010-feature-gap-analysis.md](post-v010-feature-gap-analysis.md),
[post-v010-spinel-feasibility.md](post-v010-spinel-feasibility.md),
[post-v010-roadmap.md](post-v010-roadmap.md).
Execution-model decision update (2027-01-01, issue #111):
[ADR 0009](decisions/0009-execution-model-and-concurrency.md) and its
[probe result](results/2027-01-01-v020-a-execution-model-probe.md) choose
Option 2 (bounded reader/worker + single writer + cooperative context)
as the target model, preserve the synchronous v0.x default pending #114,
and carry a macOS 15 arm64 + Linux x86-64 required-target probe-execution
condition to #118 (probe evidence is from a non-target local macOS 26
arm64 host).

v0.2.0 public API/protocol/compatibility contract update (2027-01-01,
issue #114): [ADR 0012](decisions/0012-v020-public-api-protocol-contract.md)
records the reviewed additive v0.2.0 contract (handler execution context,
opt-in `:bounded` execution with `:sync` default preserved, pagination,
five content block types, progress, cooperative cancellation/deadline,
opt-in logging, capabilities, errors, bounds, limits and per-feature
required tests/evidence), consuming ADR 0009/0010/0011 conditions and
leaving final `api-reference.md` reconciliation to #120. No product
source change.

v0.2.0 implementation and integration update (2027-01-01, issues
#115/#116/#117/#118/#119/#120): the v0.2.0 server-core issues are
implemented on main with additive opt-in surface and preserved `:sync`
default — bounded `tools/list` pagination (#115), five content block
types and bounds (#116), context-aware handler/progress (#117),
cooperative cancellation/deadline and opt-in bounded execution (#118,
with the required macOS 15 arm64 + Ubuntu 24.04 x86-64 #111 probe gate
satisfied), and opt-in 2025-11-25 logging (#119). Issue #120 reconciles
`api-reference.md`, README/limits, CHANGELOG/release-note draft, ADR
0006/0011/0012 review records and the full CRuby/native evidence
package; ADR 0011 bounded non-regexp schema expansion remains
**not implemented in v0.2.0** and explicitly deferred for maintainer
acceptance (`pattern`/`patternProperties` remain NO-GO/Unsupported), and
no tag/release/publication/visibility change is authorized.

## Baseline: what exists today

`lib/aot_mcp.rb` statically requires five areas with clear ownership:

| Layer | Modules | Current responsibility |
| --- | --- | --- |
| Protocol core | `Protocol::JSONCodec`, `Envelope`, `Payload`, `Boundary` | Transport-independent JSON decode/encode, message classification, payload/result validation, error channel mapping, sanitization |
| Schema | `Schema::Definition`, `Validator` | Bounded 2020-12 declaration and instance evaluation |
| Session | `Session::Lifecycle`, `RequestTracker` | Per-connection server lifecycle (`initialize` once, ready) and bounded outstanding request accounting |
| Transport | `Transport::Stdio` | Bounded LF framing and complete-message writes with flush |
| Server composition | `ToolRegistry`, `ToolDispatch`, `Server` | Static sealed registry, MCP dispatch adapter, one synchronous serving loop |

The serving loop in `Server#serve_stdio` is a synchronous
single-reader/single-writer loop:

1. `Transport::Stdio#read_outcome` blocks for one complete frame.
2. `Envelope.process` classifies it once.
3. Transport/envelope/session errors are answered or silenced.
4. A classified request is recorded (`RequestTracker#record`), admitted
   (`Lifecycle#admit_request`), started, dispatched through
   `Boundary.handle_classified`, serialized via `Envelope.reply_json`
   and written through the transport, then finished.
5. Only then is the next frame read.

Consequences already documented as v0.1.0 support limits
([api-reference.md](api-reference.md), [server-contract.md](server-contract.md),
[server-composition.md](server-composition.md)):

- one handler runs at a time; no background execution or worker queue;
- `ping` during long/blocked handler work is delayed;
- `notifications/cancelled` arriving during handler work is unread until
  the reply is flushed and is then stale (observation-only);
- EOF is not observed until the current handler returns;
- no library-enforced handler deadline;
- no outbound server notifications (progress, log, list-change);
- exactly one active request; no server-initiated requests;
- `tools/list` is single-page; no resource/prompt registries.

The public consumer API is frozen for v0.x by
[api-reference.md](api-reference.md) and
[ADR 0006](decisions/0006-v0x-public-consumer-api-freeze.md): any change
to a documented entry point needs a reviewed decision and a release-note
migration entry. Adding new public API is allowed under the same review.

---

## A. Execution model

### What each requested capability actually needs

The key distinction is between features that can be added to the
current loop and features that require the loop to change.

| Capability | Required behavior | Additive to the current loop? | Architectural consequence |
| --- | --- | --- | --- |
| Progress notification (`notifications/progress`) | While a request is active, the handler reports monotonic progress for the request's `progressToken`; notifications precede the final reply and stop after completion | **Yes for outbound emission**, if the handler receives a context/callback and the callback writes a complete notification through the same single writer before returning. The current reader stays blocked during handler work (acceptable for outbound-only progress). | New handler execution-context API and an output-notification path; output ordering and bounds are now part of the contract. No reader/writer split required for this feature alone. |
| Cooperative cancellation (`notifications/cancelled`) | A cancellation arriving while the handler is running is observed by the handler and can stop work, free resources and suppress the reply (spec SHOULD) | **No.** The current loop cannot read stdin while the handler runs. A synchronous handler has no safe point to observe a flag unless it polls a context or another thread reads input. | Needs a reader that can keep consuming input while work runs (background reader thread or event loop + worker) and a handler context with a cancellation check. This is an execution-model change. |
| Library-enforced deadline | Stop long-running work after a bounded time rather than relying only on process supervisors | **No** for preemption; **partly** for cooperative deadlines: the handler context can expose a monotonic deadline that the handler checks at safe points, and the server can reject/abandon the reply at expiry. Ruby cannot safely preempt arbitrary handler code without a separate execution context (and killing threads/handlers has cleanup hazards on Spinel). | Define deadline semantics explicitly (cooperative check plus optional timeout outcome). Do not promise hard preemption. A timer alone cannot interrupt a blocked handler. |
| Concurrent requests | More than one request in flight, e.g. a long `tools/call` while `ping` or `tools/list` is answered | **No.** The one-active-request model is explicit in `RequestTracker` and the serving loop. | Requires a pending/completed map keyed by exact ID, per-request ordering, a single output writer, bounded concurrency and state cleanup; also touches lifecycle/request-tracking tests and read/write invariants. |
| Server-to-client requests (legacy 2025-11-25) | A handler (e.g. for sampling/roots/elicitation) sends a request and waits for the matching client response; unrelated inbound frames may arrive meanwhile | **No.** Requires a reader loop that routes responses while the handler waits, pending outbound-request state, and timeout/cancellation. | Significant architecture change; only needed if legacy client features are implemented. The 2026-07-28 revision forbids server-initiated requests in favor of MRTR (server returns `InputRequiredResult`), which avoids in-flight server requests but changes handler/result contracts. |
| Output serialization | All replies/notifications are complete JSON-RPC envelopes, one per LF, with the 8 MiB bound, no interleaving or partial-write retry | The single writer already guarantees this; new notification paths must reuse it rather than writing directly. | If threads are introduced, all writes must go through **one** writer owner (mutex/queue). Ordering rules become explicit: request-scoped notifications before that request's reply; no notification after completion; no interleaving of envelope bytes. |
| Prompt `ping` during long work | 2025-11-25 requires the receiver to respond promptly; current documented limit accepts delay during handler work | **Only with execution-model change** (reader/worker or non-blocking serving architecture). A synchronous handler that blocks the loop cannot answer ping. | If the maintainer keeps the current limit, it remains an explicit support limit. If concurrent requests are implemented, ping can be answered while another request runs, subject to output serialization and Ruby scheduling. |
| Multi-request / non-blocking serving | 2026-07-28 statelessness says a connection is not a conversation/session; a server SHOULD be prepared to handle multiple threads/conversations | **No** if requests arrive on one stdio stream while one is running; still compatible if only one active request is accepted at a time and other requests are rejected/queued per policy. | Decide whether `serve_stdio` remains serial-by-default and offers bounded concurrent mode, or changes default behavior. Changing the default is an observable compatibility change for v0.x and needs migration notes. |

### Candidate execution designs

**Option 1 — keep the synchronous loop; additive features only.**

- Implement progress via a handler context callback written inline
  (single-threaded, no reader change), pagination, content types,
  resources/prompts later, logging via the same outbound callback.
- Keep cancellation observation-only, no deadline, no concurrent requests,
  no server-initiated requests; document these as v0.x support limits.
- Advantages: lowest risk, no Spinel concurrency dependency, preserves
  the current verified invariants and release posture.
- Disadvantages: does not satisfy the spec's cancellation/ping SHOULD
  behaviors during long work; blocks a client that expects to cancel a
  long tool; cannot run a handler that needs server-to-client requests
  (legacy sampling/roots/elicitation); limits future MCP client work.

**Option 2 — bounded reader/worker split with a single writer (recommended if feasibility passes).**

- One dedicated **writer** owns stdout serialization/flush (no other
  thread writes), with a bounded outbound queue/backpressure policy.
- A **reader** consumes frames while at most a bounded number of handlers
  run (initial choice: one active handler plus an input reader, or a
  configurable small limit). Notifications are routed to the active
  request context (progress token, cancellation flag, deadline).
- The handler receives an additive execution-context object (or optional
  keyword) with cooperative cancellation/deadline/progress/log methods;
  handlers remain plain objects with `call(arguments)` for the existing
  path when no context is needed. Existing public methods keep working.
- Request accounting becomes a bounded pending/active map rather than one
  pending + one active record, keeping exact ID rules and no lifetime
  history (#79). Cancellation suppresses a reply only per a defined
  outcome contract; races with a reply write are resolved by the writer
  ordering rule.
- The `Server#serve_stdio` public signature can stay unchanged; an
  optional configuration may select concurrency/deadline behavior. The
  default mode (sync vs bounded concurrent) is a compatibility decision
  for `v0.2.0-C`.
- Advantages: enables cancellation, deadlines, prompt ping, progress/log
  notifications, and later legacy S2C request correlation; aligns with
  the documented 2026-07-28 stats/stream model later.
- Risks: Spinel thread/IO scheduling and memory behavior must be proven
  on both required targets; concurrency introduces race/cleanup bugs;
  handler code may not be thread-safe (consumers currently assume one
  handler at a time). Keep concurrency opt-in or strictly bounded.

**Option 3 — general async event loop / worker pool / Fibers.**

- Rejected for now: unnecessary for stdio tools, high Spinel risk
  (Fiber untested; no Ractor), adds scheduler/backpressure complexity,
  and conflicts with the explicit/minimal dependency posture. Revisit
  only if a measured requirement cannot be served by Option 2.

### Recommendation

1. Do **not** fold an execution-model rewrite into ordinary feature
   issues. `v0.2.0-A` runs an isolated Spinel feasibility spike and
   records the execution-model decision, using the matrix above.
2. If Option 2 passes on both required native targets and maintainers
   approve the semantics, implement it as a bounded, explicitly
   documented change (`v0.2.0-G`), with progress/log notification output
   built on the same writer contract (`v0.2.0-F`/`v0.2.0-H`).
3. If Option 2 fails Spinel verification or the maintainer keeps the
   synchronous contract, take a **Maintainer Decision** on which features
   remain out of scope or are delivered in a separately approved
   component. Never silently make cancellation/concurrency CRuby-only.

**Update 2027-01-01 (issue #111):** this recommendation is recorded in
[ADR 0009](decisions/0009-execution-model-and-concurrency.md) with the
[probe result](results/2027-01-01-v020-a-execution-model-probe.md).
Option 2 is chosen as the target model with synchronous v0.x default
behavior preserved; the pinned Spinel probe battery passes on the
non-target local macOS 26 arm64 host and is **NOT RUN** on the required
native targets (macOS 15 arm64 and Linux x86-64), carried as a required
native gate for #118 before concurrency product code ships. No Spinel
blocker was found on the local macOS 26 arm64 host; no CRuby-only
fallback is introduced. **Update 2027-01-01 (issue #114):**
[ADR 0012](decisions/0012-v020-public-api-protocol-contract.md) confirms
`:sync` remains the v0.2.0 default and `:bounded` is explicit opt-in,
with the required-target probe gate still carried to #118 and cancellation/
deadlines cooperative only; no product code is authorized by #114.

### Invariants the execution model must continue to enforce

- Every reply/notification is one complete M1-serialized envelope + LF;
  one writer owns output; nothing else writes to stdout; no partial
  retry after a possibly partial write.
- Existing lifecycle commit rule: `initialize` enters accepted only
  after the reply is written and flushed.
- Request ID echo is exact; IDs are never reused by the server; no
  lifetime completed-ID history; bounded outstanding state.
- No handler invocation before params validation, tool lookup and schema
  validation; error channels and sanitization unchanged.
- Notifications never produce replies; inbound responses never produce
  replies unless correlated to a server-initiated request that is in
  scope.
- Progress tokens are accepted only from active requests, progress values
  increase, no progress or log notification after completion; every
  notification is bounded by the output limit (or terminated/failed
  closed per contract).
- EOF/close releases all state and terminates promptly when a handler is
  not running; defined behavior while a handler runs.
- No unbounded queue, thread pool, timer or per-request state without a
  documented bound.

---

## B. Transport abstraction

### Current shape

`Transport::Stdio` currently combines two concerns:

1. **Framing** — byte buffer, LF delimiter, 1 MiB bound, UTF-8/trailing-CR
   validation, `read_outcome` typed outcomes (`Frame`, `OversizeFrame`,
   `InvalidEncoding`, `EndOfInput`, `ReadFailure`).
2. **Connection I/O** — `write_message` validates/copies a String, appends
   LF, writes and flushes, maps failures to `InvalidOutput`/`WriteFailure`.

`Server` owns the loop and calls this concrete class directly. The
protocol core (`Envelope`, `Payload`, `Boundary`) is already
transport-independent. The transport contract is therefore not missing
at the protocol layer; it is missing at the **connection/session** layer.

### What future transports need, without over-abstracting

| Need | stdio | Streamable HTTP (future) |
| --- | --- | --- |
| Inbound unit | one LF-delimited message at a time | one JSON-RPC message per POST body; optional concurrent requests |
| Outbound unit | one complete message per LF on stdout | response body (JSON or SSE stream) for that POST; notifications on request-scoped or listen streams |
| Session scope | one connection/process | 2025-11-25: per-session state; 2026-07-28: per-request/stateless |
| Ordering | total order on one stream | per-request/response-stream order; concurrent streams |
| Cancellation | `notifications/cancelled` over stdin | close SSE response stream (modern and 2025-11-25 behavior differs by era) |
| Shutdown | stdin EOF / process exit | HTTP server lifecycle / DELETE / stream close |

A minimal internal boundary should separate:

- **Message framing** (bytes ↔ complete JSON-RPC text frame): the stdio
  LF framing can be reused by custom byte-stream transports per the spec;
  it should not be duplicated inside protocol logic.
- **Connection/channel transport** (receive inbound messages; send
  outbound messages; close; report I/O failure; expose whether the
  transport supports concurrent request streams). `Transport::Stdio`
  remains the concrete byte-stream implementation.
- **Session/request context** (server lifecycle, per-request ID, output
  ordering). Do not force HTTP session semantics into `Session::Lifecycle`;
  legacy HTTP sessions and modern stateless requests have different
  state boundaries.

The 2026-07-28 `subscriptions/listen` and HTTP SSE work prove that a
single `read_outcome`/`write_message` loop is enough for a stdio client/
server but not for all transports. The seam must allow a transport to
route an inbound request to a response sink, while preserving the
single-writer and bounded-buffer rules for stdio.

### Explicit non-goals for this abstraction

- No plugin registry, no runtime transport discovery, no `const_get`
  loading, no dynamic `require` of transport files.
- No generic async framework, middleware pipeline or Rack compatibility
  in the stdio core.
- No HTTP transport implementation in v0.2.0; design only what stdio and
  a future HTTP adapter need.
- No change to the frozen public `Transport::Stdio` methods/constants
  without a reviewed API decision; internal seams may be introduced
  behind it.

### Recommendation

`v0.2.0-B` records the transport contract minimally: framing vs channel
responsibilities, read/write/error/close outcomes, ordering and
backpressure rules, and how a request-scoped stream maps to the existing
`Envelope`/`Boundary` outputs. Implement only the seam needed by the
approved v0.2.0 features (progress/cancellation/notification output).
Reuse stdio framing for any future byte-stream transport. Defer any
HTTP-shaped adapter until the v0.6.0 feasibility gate. The decision is
recorded in [ADR 0010](decisions/0010-transport-and-client-server-boundary.md)
(issue #112); it authorizes no implementation or public API change.

---

## C. Client/Server boundary

### What is shareable today, and what is server-specific

| Concern | Current module | Shareable with a future client? | Notes |
| --- | --- | --- | --- |
| JSON value domain/codec | `Protocol::JSONCodec` | Yes, as-is | Pure; bounds and duplicate-key policy |
| Message classification/envelopes/error builders | `Protocol::Envelope` | Yes, with client-side result/error validation additions | Already classifies `InboundResponse`; client needs request sending and pending correlation |
| Payload shapes/validators | `Protocol::Payload` | Mostly yes | Client needs result/notification validation; server-specific initialize result shape is parameterized by capabilities |
| Schema declaration/instance validation | `Schema::Definition`, `Validator` | Yes | Shared by client result validation too |
| Boundary channel mapping | `Protocol::Boundary` | Partly: server result/error mapping is server-only; client needs response-to-caller mapping and notification dispatch | Keep server Boundary as is; factor pure helpers only if needed |
| Lifecycle state | `Session::Lifecycle` | **No** for the state machine | Server admission rules (`initialize` once, ready) differ from client initiation/era negotiation; only the shared payload types are common |
| Request accounting | `Session::RequestTracker` | Conceptually similar, **different roles** | Server tracks inbound pending/active IDs; client tracks outbound request IDs, non-reuse, pending responses, timeouts/cancellation, and needs a pending map. Do not reuse server admission semantics for client sends. |
| Registry/dispatch | `ToolRegistry`, `ToolDispatch` | **No** | Server-only tool registry; client has server-advertised tool metadata but no handler registry |
| Transport framing | `Transport::Stdio` | Framing reusable; connection loop semantics differ | Client needs subprocess spawn/close, stderr handling, request write + response read while handling server notifications; server needs stdin/stdout lifecycle |
| Tool content/prompts/resources | Payload/content modules | Mostly shared types; server registries client-side absent | Future shared content model should avoid server-only registry dependencies |

### Client/Server boundary proposal

- Treat `AotMCP::Protocol::*` and `AotMCP::Schema::*` as the shared
  protocol core. New shared pieces should live there only if both sides
  need them and they stay pure (no transport, no registry, no server
  lifecycle state).
- Add a separate `AotMCP::Client` namespace (files under
  `lib/aot_mcp/client/`) for the client state machine, request IDs,
  pending requests, capability negotiation, era negotiation, and
  client-side handler dispatch. **Never** make server classes branch on
  a client flag or load client code dynamically.
- Keep `Session::Lifecycle` and `Session::RequestTracker` server-owned,
  or rename/split them only under a reviewed decision. A common
  "negotiation result" value type (protocol version, capabilities,
  server/client info, instructions) can be shared, but server admission
  and client initiation remain distinct behaviors.
- Client transport contracts: reuse the framed stdio message codec and
  write/read boundaries, but define a client transport interface
  separately where needed (send request/notification, read inbound
  message/notification/response, close/EOF). A client talking stdio must
  handle server-originated notifications and (for legacy 2025-11-25)
  server-originated requests while waiting for its own response. Modern
  2026-07-28 clients instead need MRTR retry handling; sharing message
  and payload types makes both possible without merging state machines.
- Compile shape: static `require_relative` only; a server-only consumer
  should be able to require the server entry without pulling in a
  `net/http` client stack. Keep client adapters separate so binary size
  and Spinel whole-program analysis stay predictable.

### TTBC use cases

- `coding-worker` and a TTBC coding agent can act as **MCP clients** to
  consume external MCP servers (stdio first) and as **servers** to expose
  tools to their host. Sharing the protocol core avoids two independent
  JSON/schema/error implementations and makes wire parity testable once.
- The server must remain usable standalone (current consumer pattern),
  and the client must not require the server's `ToolRegistry` or
  lifecycle admission rules. Both should be testable independently and
  together (client ↔ server over pipes, and client ↔ pinned ruby-sdk
  server).
- A future client expects the same runtime contract: CRuby series plus
  pinned Spinel native targets, zero runtime dependencies, bounded
  processing, sanitized errors, no reflection-driven loading.

### Recommendation

`v0.2.0-B` records the boundary and keeps it internal until the client
milestone. `v0.2.0-C` confirms which shared types/API additions are
needed now (progress/cancellation context, notification output, error
helpers) versus deferred. Implement the client in v0.4.0 as an additive
namespace with its own state machine and contract tests; do not refactor
the server solely for hypothetical reuse unless a concrete client
requirement demands it. The decision is recorded in
[ADR 0010](decisions/0010-transport-and-client-server-boundary.md)
(issue #112); it authorizes no implementation or public API change.

---

## Decisions that require maintainer disposition

| # | Decision | Options / recommendation | Blocking milestone |
| --- | --- | --- | --- |
| A1 | Execution model upgrade | Keep sync limits (Option 1) vs bounded reader/worker + single writer (Option 2, recommended if Spinel PASS) vs reject async | v0.2.0-A/C |
| A2 | Default concurrency behavior | Keep synchronous default and opt-in bounded mode vs change default (observable v0.x change with migration note) | v0.2.0-C |
| A3 | Handler context API | Additive optional context (e.g. handler receives context/progress/cancel/deadline accessors) while preserving `call(arguments)` compatibility; required keyword vs context method | v0.2.0-C/F/G |
| A4 | Cancellation/deadline semantics | Cooperative only; define whether reply is suppressed, replaced with error, or race-resolved; define deadline outcome and whether a hard preemption is ever promised | v0.2.0-A/C |
| A5 | Legacy server-to-client requests / sampling / roots | Implement legacy S2C requests or defer given 2026-07-28 deprecation/MRTR | v0.4.0/v0.5.0 |
| B1 | Transport seam scope | Minimal internal framing/channel split now vs concrete `Transport` interface; no plugin/async framework | v0.2.0-B |
| C1 | Shared protocol core vs server module refactor | Keep existing server modules stable; extract only pure shared pieces when client lands; new `Client` namespace | v0.2.0-B / v0.4.0 |
| C2 | Spec pin and modern revision scope | Stay 2025-11-25 only until v0.5.0; then update spec pin and dual-era or modern-only decision | v0.5.0 |
| D1 | Spinel fallback policy | If a feature cannot compile/run on the pinned Spinel: defer, narrow, or explicitly approve a separate component; never silently CRuby-only | Every high/unknown-risk feature |
| D2 | Remote transport support matrix | Native both targets if HTTP/TLS feasibility PASS; otherwise explicit maintainer decision for a separate optional non-native/CRuby artifact | v0.6.0 |
| E1 | External dependencies | Preserve zero runtime dependencies; any exception requires license + native review | All milestones |

## Evidence basis

- Current behavior/limits: [api-reference.md](api-reference.md),
  [server-contract.md](server-contract.md),
  [server-composition.md](server-composition.md),
  [protocol-boundary.md](protocol-boundary.md).
- Spinel probe: [results/2026-12-30-post-v010-spinel-feasibility-probe.md](results/2026-12-30-post-v010-spinel-feasibility-probe.md)
  and the #111 execution-model probe/decision:
  [results/2027-01-01-v020-a-execution-model-probe.md](results/2027-01-01-v020-a-execution-model-probe.md),
  [ADR 0009](decisions/0009-execution-model-and-concurrency.md).
- Official SDK comparison: [post-v010-feature-gap-analysis.md](post-v010-feature-gap-analysis.md)
  and the pinned SDK research record in
  [reference-implementation.md](reference-implementation.md).
