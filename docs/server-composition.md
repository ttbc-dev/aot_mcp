# Product stdio server composition (M2-G)

Status: implementation notes for
[issue #46](https://github.com/ttbc-dev/aot_mcp/issues/46), 2026-12-21;
amended 2027-01-01 by [issue #115](https://github.com/ttbc-dev/aot_mcp/issues/115)
(`page_size` pagination wiring), [issue #118](https://github.com/ttbc-dev/aot_mcp/issues/118)
(cooperative cancellation, deadline and opt-in bounded execution) and
[issue #119](https://github.com/ttbc-dev/aot_mcp/issues/119) (opt-in
2025-11-25 logging capability and notification/wiring).
This document describes `AotMCP::Server`
(`lib/aot_mcp/server.rb`) — the M2-G composition that owns one
authoritative serving loop, outcome ordering, write/transition commit
and cleanup around the existing M2 modules — and the documented
consumer entry point `examples/stdio_server.rb`. The normative contract
remains [server-contract.md](server-contract.md); the M1 boundary is
[protocol-boundary.md](protocol-boundary.md) and the M2 modules are
[session-lifecycle.md](session-lifecycle.md),
[session-request-accounting.md](session-request-accounting.md) and
[tool-dispatch.md](tool-dispatch.md). The v0.x public API is frozen in
[api-reference.md](api-reference.md) and
[ADR 0006](decisions/0006-v0x-public-consumer-api-freeze.md); the
`Server#registry` accessor and private serving-loop methods are
internal implementation surface.

## Interface

| Item | Contract |
| --- | --- |
| `Server.new(server_info:, instructions: nil, page_size: 256, logging: false, execution: :sync, handler_deadline: nil)` | Validates `server_info`/`instructions` eagerly through the M1 `InitializeResult` construction and 1 MiB bound (via `Session::Lifecycle`) and validates options eagerly with `ArgumentError` before input is read: optional `page_size` (exact Integer `1..256`, issue #115), boolean `logging` (default `false`; issue #119), `execution` (`:sync` default or `:bounded`, issue #118) and `handler_deadline` (`nil` or positive finite Integer/Float seconds, issue #118). `logging: false` keeps capabilities exactly `{"tools"=>{}}`; `logging: true` adds `{"logging"=>{}}` and enables `logging/setLevel`/`HandlerContext#log`. Creates an empty `ToolRegistry`. |
| `Server#register(declaration, handler)` | Delegates atomically to `ToolRegistry#register` (validates metadata/schema/handler before mutation; explicit `ToolRegistry::*Error` failures). |
| `Server#seal` / `#sealed?` | Delegates to `ToolRegistry#seal`; repeated seal is harmless, post-seal registration raises `ToolRegistry::SealedError`. |
| `Server#serve_stdio(input: $stdin, output: $stdout)` | Serves exactly one connection until EOF or a fatal I/O failure. Requires a sealed registry (`ArgumentError` otherwise, before reading input). Each call builds fresh per-connection session state (`Session::Lifecycle` with opt-in logging enablement/per-connection log level, synchronous `Session::RequestTracker` or internal bounded tracker/state/writer/worker) so state never crosses connections. Returns `0` on clean EOF and `1` on unrecoverable read failure, write/flush failure, short write, broken pipe or fatal context-emission writer failure. In `:sync` mode `:bounded`-only threads/queues are not created; both modes write only complete JSON-RPC envelopes + one LF, never diagnostics on stdout. |
| `Server#registry` | Read-only reference to the owned `ToolRegistry`. |

Consumer shape (provisional):

```ruby
require "aot_mcp"
require_relative "stdio_server/tools/echo_tool"

server = AotMCP::Server.new(server_info: {"name" => "example", "version" => "0.1"})
server.register(EchoTool::METADATA, EchoTool.new)
server.seal
exit(server.serve_stdio)
```

A new consumer tool needs only a class with `call(arguments)` (legacy)
or exact additive `call(arguments, context)` (context-aware, issue
#117) plus one `register` line in the consumer entry point — no edits
to protocol, transport or registry internals. The bundled example
[examples/stdio_server.rb](../examples/stdio_server.rb) registers
`echo`, `status` (outputSchema + structured content) and `word_count`
(third tool in its own file under
[examples/stdio_server/tools/](../examples/stdio_server/tools/)).

## Serving loop and ownership

Default `:sync` is one synchronous, single-reader, single-writer loop:
each frame is validated, handled, serialized, written and flushed before
the next frame is read. Opt-in `:bounded` uses one reader (the caller
thread running `serve_stdio`), one writer thread owning all serialized
stdout through a bounded 64-entry outbound queue, and one handler worker
thread executing the single handler slot; non-handler control/lifecycle
requests are answered on the reader path while the handler runs.
Composition owns only ordering and commit; every decision belongs to its
existing owner:

| Step | Owner |
| --- | --- |
| LF framing, 1 MiB input bound, typed outcomes, bounded writes + LF + flush | `Transport::Stdio` |
| JSON decode + envelope classification (`Envelope.process`) once per complete frame | M1 `Protocol::Envelope` |
| Envelope error replies, result/error builders, serialization | M1 `Protocol::Envelope` |
| `initialize`/`ping`/`logging/setLevel` admission, per-connection log level state, era state, duplicate initialize, `notifications/initialized` | `Session::Lifecycle` |
| Bounded pending/active request accounting (duplicate pending/active rejection, no lifetime completed-ID history), active request + progress token, cancellation/progress observation | `Session::RequestTracker` (`:sync`) / internal `Session::BoundedRequestTracker` (`:bounded`; max 2 active: one handler + one control) |
| `tools/list`/`tools/call` params, schema, result validation and error channels | M1 `Protocol::Boundary` via `ToolDispatch` |
| Sealed tool lookup and handler invocation | `ToolRegistry` / `ToolDispatch::HandlerAdapter` |
| Per-request `HandlerContext` (request ID/token/cancellation/deadline/progress/log), logging level filtering and progress/log notification emission/validation/ordering | `HandlerContext` over the single writer (`Transport::Stdio` in `:sync`, bounded writer sink in `:bounded`) and `Session::Lifecycle` level state |
| Deadline terminal outcome selection, cancellation suppression, bounded writer/worker/queue lifetime, EOF/fatal cleanup, output-bound replacement | `Server` (+ internal `Server::BoundedWriter`, `BoundedState`, `InterruptibleInput`, `StopFlag`) |

Frame routing:

1. **Transport errors** — `OversizeFrame` writes `-32600` and
   `InvalidEncoding` writes `-32700`, both with omitted ID, through M1
   builders; the loop continues. `EndOfInput` closes the session and
   returns `0`. `ReadFailure` closes and returns `1`. `WriteFailure` /
   `InvalidOutput` close and return `1` with no retry and no second
   reply.
2. **`Envelope::Invalid`** — answered before session admission with the
   envelope layer's reply (`Invalid#reply`); lifecycle and tracker are
   not touched.
3. **`Envelope::Notification`** — routed to both `Lifecycle` (the
   `notifications/initialized` transition) and `RequestTracker`
   (`notifications/cancelled` / `progress` observation); always silent.
4. **`Envelope::InboundResponse`** — consumed silently by both; M2 sends
   no server-initiated requests.
5. **`Envelope::Request`** — `RequestTracker#record` (occupy the one
   pending ID slot before admission) → `Lifecycle#admit_request` →
   `RequestTracker#start` (with the M1-validated progress token; skipped
   for requests answered without active work, whose pending ID is
   instead consumed by `RequestTracker#discard`) → serve:
   - `InitializePending`: write/flush the result envelope, then
     `Lifecycle#commit_initialize(pending)`, then `finish`.
   - `Result` (`ping`, and `logging/setLevel` when logging is enabled): write/flush the result envelope, then `finish`. `logging/setLevel` updates only that connection's level in `Lifecycle`; disabled logging answers `-32601` through the lifecycle error path and never invokes a handler.
   - `Admitted` (`tools/list`, `tools/call`): the rejections decidable
     from the M1 params-validation outcome alone — invalid/unsupported
     params or a task-augmented call (P-9) — are answered by
     `ToolDispatch#handle_classified`'s own `-32602`/`-32603` reply
     without `start` and without `finish` (before dispatch, no active
     record; `discard` consumes the pending ID). Rejections decided
     only inside dispatch — unregistered/empty tool name, schema-invalid
     arguments — still run under an active record. Otherwise
     `RequestTracker#start` → for a started `tools/call` a per-request
     `HandlerContext` (request ID, validated token, single writer,
     opt-in logging enabled flag and connection `Lifecycle` level state)
     is passed via the internal `ToolDispatch#handle_classified_with_context`
     seam → context-aware handler invocation closes the context's
     emission scope when `call` returns or raises → progress and
     accepted `notifications/message` emissions are written inline before
     the terminal reply → the server serializes the terminal
     `Reply`/sanitized error or nothing for `Silence` under the same
     context coordination lock (marking the context inactive) → `finish`.
     A fatal progress/log writer failure suppresses the terminal reply,
     releases state and returns connection status `1` without retry.
   - `Lifecycle::Error`: write the pinned error envelope with the exact
     ID (`discard` consumes the pending ID; no active record starts).
   - `RequestTracker::Rejected` (unreadable/over-bound/duplicate
     pending or active ID): write `-32600` with the exact ID (or no id
     when unreadable/over-bound) and keep the loop open; no rejection
     closes the session and no completed-ID history is retained.

## Opt-in bounded execution loop (issue #118)

`Server.new(execution: :bounded)` selects the ADR 0009/0012 model.
Per connection, `Server` creates a fresh internal bounded tracker/state,
one `BoundedWriter` thread (serialized `Transport::Stdio#write_message`
over a hard `MAX_OUTBOUND_QUEUE = 64` complete-envelope queue with
backpressure; over-bound terminal replies are replaced by sanitized
`-32603` original ID; over-bound/invalid progress raises `ArgumentError`
before enqueue; failed writes set fatal status `1`, wake blocked
acknowledgements/producers and never retry) and one handler worker
thread (`MAX_HANDLER_SLOTS = 1`). The caller thread is the single reader;
an `InterruptibleInput` adapter lets IO-backed readers observe the stop
flag within a bounded poll interval on fatal writer failure without
`Timeout`/`Thread#raise`/`Thread#kill`. All threads are joined before
`serve_stdio` returns and never shared across connections.

Reader routing:

- Transport outcomes (`OversizeFrame`/`InvalidEncoding`/`EndOfInput`/
  `ReadFailure`) and `Envelope::Invalid` enqueue their pinned replies or
  close as in `:sync`; notifications route through lifecycle + bounded
  tracker; inbound responses remain silent. `notifications/cancelled`
  matching an active non-initialize record marks its context `cancelled?`
  under the connection state mutex (duplicate/malformed/unknown/
  completed/type-mismatched/initialize stay silent/state-preserving).
- `initialize` starts a control record, enqueues its result with a write
  acknowledgement, and calls `Lifecycle#commit_initialize(pending)` only
  after the reply was actually written+flushed; a failed write closes
  without commit/status `1`. `ping` and `tools/list` (control records)
  enqueue their replies through the same writer without taking the
  handler adapter context slot, so they answer promptly while a handler
  runs (subject to single-writer order/backpressure). `tools/list` uses
  the #115 registry-backed pagination surface and enforces `page_size`/
  cursor rules exactly as in `:sync`.
- Admitted pre-dispatch rejections (invalid/unsupported params or
  task-augmented `tools/call`) answer through the boundary on the reader
  path with no active record and consume the pending ID, preserving
  pinned error channels. A started `tools/call` is admitted only when
  the single handler slot is free; a second concurrent `tools/call`
  rejects `-32600` with the exact ID without invoking the handler or
  mutating active work; duplicate pending/active IDs stay `-32600`;
  progress-token collision among active requests rejects `-32602` without
  replacing the existing token. No pending handler backlog exists. A
  started `tools/call` creates a bounded `HandlerContext` with
  `deadline_at` fixed at start (when configured) and queues one job for
  the worker.
- Handler worker invocation uses the same M1-H boundary/context seam as
  `:sync`; context-aware handlers may poll `cancelled?` and
  `deadline_exceeded?`, emit progress/log via the single writer, and
  raise/return normally. Terminal commit is attempted under the
  connection state mutex with a non-blocking writer enqueue; if the
  bounded queue is full it releases the state mutex to wait for space so
  cancellation observation can win before commit. Selection order:
  cancellation/close before commit -> suppress zero bytes; else deadline
  expired before commit after validated handler execution ->
  `Protocol::Boundary::DEADLINE_ERROR_TEXT` fixed in-band result; else
  normal validated result/handler-error/`-32603`. Commit is writer
  enqueue acceptance in total order; after commit a reply stands. Release
  of active/context/token/handler-slot state happens exactly once under
  the state mutex.
- Clean EOF/fatal read failure during work marks the connection closing,
  stops accepting new output while draining already-committed queued
  messages, marks active handler contexts cancelled/inert, clears
  pending/active/tracker/lifecycle state, waits cooperatively for the
  handler job and joins worker+writer; clean EOF returns `0`, fatal
  read/write failure returns `1`. Fatal writer failure marks active
  contexts cancelled/inert/fatal, wakes blocked progress acks/producers,
  requests reader stop, suppresses terminal replies and joins the
  handler cooperatively before returning status `1`. A handler that
  ignores cancellation can delay close (explicit cooperative limit).
- Deadline pre-invocation gate executes inside the M1-H boundary only
  after params validation, tool lookup and schema validation succeed;
  pre-handler protocol/validation errors never get replaced. The handler
  execution marker on the context gates terminal deadline replacement so
  schema-invalid/unknown-tool outcomes keep their pinned channels.
- No lifetime completed-ID history, homegrown async framework, worker
  pool, per-request thread creation, timer thread, hard preemption or
  output retry is introduced.

## Output contract and bounds

Every written message is one complete M1-serialized JSON-RPC envelope
followed by exactly one LF and flushed. Notifications, inbound
responses and blank lines write zero bytes. Composition never writes
diagnostics to stdout (the library emits none at all).

Before any write, the serialized envelope is checked against
`Transport::Stdio::MAX_OUTPUT_BYTES` (8,388,608 bytes excluding LF). A
reply over the bound is replaced with sanitized `-32603` carrying the
original ID; the oversized value is never written. A progress or logging
notification over the bound raises `ArgumentError` before any write and
is never truncated or partially serialized. The replacement error reply
itself is rechecked; if even that cannot be serialized or does not fit,
the loop fails closed with status `1`. M1's `Reply#json` still builds a
complete string, so consumers remain trusted in-process code that bounds
generated results.

## Tests and evidence

- Product tests: [test/server/server_test.rb](../test/server/server_test.rb)
  (startup validation, clean three-tool session, pre-init serving,
  lifecycle commit ordering, error matrix + recovery, invocation counts
  on invalid/reused/silent frames, session isolation, transport
  termination), [test/server/long_session_test.rb](../test/server/long_session_test.rb)
  (one uninterrupted initialized session with >4,096 valid distinct
  requests and >4 MiB cumulative ID bytes, exact outstanding-state
  cleanup, no retained completed-ID set, clean EOF),
  [test/server/output_bound_test.rb](../test/server/output_bound_test.rb)
  (8 MiB reply replacement with original ID, escaped-ID echo, recovery),
  [test/server/progress_test.rb](../test/server/progress_test.rb)
  (context-aware handler invocation, exact progress wire/ordering,
  monotonicity/token cases, bounds, fatal writer failure, cleanup) and
  [test/server/bounded_execution_test.rb](../test/server/bounded_execution_test.rb)
  (#118 mode/option validation, `:sync` regression, cooperative
  cancellation before/during/after completion, exact string/integer ID
  and mismatch cases, malformed/duplicate/initialize/unknown/stale
  cancellations, cancellation+progress/raise/deadline precedence, prompt
  ping/tools/list/initialize/second-call `-32600` while a handler blocks,
  pre-invoke/post-invoke/pre-handler deadline channels and fixed outcome,
  bounded token collision `-32602`, EOF/read failure/broken pipe/progress
  and terminal write/flush/short-write failures, oversized reply
  replacement, queue bound/backpressure/FIFO, direct tracker/context race
  determinism and repeated cancellation/connection cleanup),
  [test/server/logging_test.rb](../test/server/logging_test.rb) plus
  [test/protocol/logging_payload_test.rb](../test/protocol/logging_payload_test.rb)
  (opt-in logging capability, setLevel validation/admission, level reset,
  RFC 5424 filtering boundaries, exact notifications/message shape and
  ordering, invalid/over-bound data, fatal writer failure, handler error
  path, stdout purity and detached context behavior). #115
  pagination tests live in
  [test/pagination/list_pagination_test.rb](../test/pagination/list_pagination_test.rb).
- External pipe driver: [test/cruby_only/stdio_server_driver.rb](../test/cruby_only/stdio_server_driver.rb)
  drives `examples/stdio_server.rb` over real pipes on CRuby and the
  compiled pinned Spinel binary (`make server-test`, 9 cases each).
- #118 real-client cancellation smoke:
  [test/cruby_only/cancel_client_smoke.rb](../test/cruby_only/cancel_client_smoke.rb)
  drives [test/server/fixtures/bounded_cancellation_fixture.rb](../test/server/fixtures/bounded_cancellation_fixture.rb)
  with the pinned ruby-sdk client on CRuby and the compiled pinned Spinel
  binary (`make sdk-cancel-smoke`), recording the SDK cancellation
  raise and server-side observation marker/limitation.
- #118 bounded-resource measurement:
  [test/cruby_only/bounded_resource_measurement.rb](../test/cruby_only/bounded_resource_measurement.rb)
  observes one reader/writer/worker thread shape, thread join on return,
  64-entry queue bound/backpressure/order and repeated-connection heap/RSS
  growth on CRuby.
- Evidence: [results/2026-12-21-m2-g-composition.md](results/2026-12-21-m2-g-composition.md)
  and [results/2027-01-01-v020-g-cancellation-deadlines.md](results/2027-01-01-v020-g-cancellation-deadlines.md).

## Known limits

- Default `:sync` execution cannot answer `ping` during long/blocked
  handler work or observe EOF/cancellation until the handler returns;
  measured at #47 and preserved intentionally by ADR 0012. Cooperative
  deadline queries and terminal deadline enforcement plus #117 progress
  and #119 opt-in logging notifications work inline in `:sync`; logging
  is per-connection only, disabled by default, performs no secret
  redaction or persistence, and has no modern per-request logLevel/OTel
  backend.
- Opt-in `:bounded` execution (issue #118) answers prompt control/ping,
  observes cancellation and enforces deadlines cooperatively, but never
  preempts/kills a blocked handler: a handler ignoring `cancelled?` can
  delay `serve_stdio` return and cooperative close. It admits at most one
  handler and one control active request, rejects a second concurrent
  `tools/call` `-32600`, bounds the outbound queue at 64 envelopes with
  backpressure, and does not implement HTTP/client/modern-protocol
  features or server-initiated requests. Opt-in logging (#119) offers
  only the legacy per-connection 2025-11-25 utility (default disabled)
  and no preemption/kill.
- Completed-ID reuse is not detected: a client MUST NOT reuse an ID in
  a session (sender obligation), and the server promises no lifetime
  detection or replay protection (issue #79 removed the provisional
  lifetime cap and completed-ID rejection).
- Linux x86-64 local legs are NOT RUN on this host; CI covers the
  Ubuntu CRuby legs and the native workflow covers native legs per #21.
