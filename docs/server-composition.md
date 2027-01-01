# Product stdio server composition (M2-G)

Status: implementation notes for
[issue #46](https://github.com/ttbc-dev/aot_mcp/issues/46), 2026-12-21.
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
| `Server.new(server_info:, instructions: nil, page_size: 256, logging: false)` | Validates `server_info`/`instructions`, boolean `logging` and exact-Integer `page_size` `1..256` eagerly through M1 construction and the 1 MiB bound (via `Session::Lifecycle`/`ListPagination`); invalid metadata/options raise `ArgumentError` before any MCP message is read or written. `logging: false` (default) keeps capabilities exactly `{"tools"=>{}}`; `logging: true` adds `{"logging"=>{}}` and enables `logging/setLevel`/`HandlerContext#log`. Creates an empty `ToolRegistry`. |
| `Server#register(declaration, handler)` | Delegates atomically to `ToolRegistry#register` (validates metadata/schema/handler before mutation; explicit `ToolRegistry::*Error` failures). |
| `Server#seal` / `#sealed?` | Delegates to `ToolRegistry#seal`; repeated seal is harmless, post-seal registration raises `ToolRegistry::SealedError`. |
| `Server#serve_stdio(input: $stdin, output: $stdout)` | Serves exactly one connection until EOF or a fatal I/O failure. Requires a sealed registry (`ArgumentError` otherwise, before reading input). Each call builds a fresh `Session::Lifecycle` and `Session::RequestTracker`, so session state never crosses connections. Returns `0` on clean EOF and `1` on unrecoverable read failure, write/flush failure, short write or broken pipe. |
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

One synchronous, single-reader, single-writer loop: each frame is
validated, handled, serialized, written and flushed before the next
frame is read. Composition owns only ordering and commit; every
decision belongs to its existing owner:

| Step | Owner |
| --- | --- |
| LF framing, 1 MiB input bound, typed outcomes, bounded writes + LF + flush | `Transport::Stdio` |
| JSON decode + envelope classification (`Envelope.process`) once per complete frame | M1 `Protocol::Envelope` |
| Envelope error replies, result/error builders, serialization | M1 `Protocol::Envelope` |
| `initialize`/`ping`/`logging/setLevel` admission, per-connection log level state, era state, duplicate initialize, `notifications/initialized` | `Session::Lifecycle` |
| Bounded pending/active request accounting (duplicate pending/active rejection, no lifetime completed-ID history), active request + progress token, cancellation/progress observation | `Session::RequestTracker` |
| `tools/list`/`tools/call` params, schema, result validation and error channels | M1 `Protocol::Boundary` via `ToolDispatch` |
| Sealed tool lookup and handler invocation | `ToolRegistry` / `ToolDispatch::HandlerAdapter` |
| Per-request `HandlerContext` (request ID/token/progress/log), logging level filtering and progress/log notification emission/validation/ordering | `HandlerContext` over the single `Transport::Stdio` writer and `Session::Lifecycle` level state |
| Outcome ordering, write/transition commit, output-bound replacement, cleanup | `Server` |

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
  cleanup, no retained completed-ID set, clean EOF) and
  [test/server/output_bound_test.rb](../test/server/output_bound_test.rb)
  (8 MiB reply replacement with original ID, escaped-ID echo, recovery)
  and [test/server/progress_test.rb](../test/server/progress_test.rb)
  (context-aware handler invocation, exact progress wire/ordering,
  monotonicity/token cases, bounds, fatal writer failure, cleanup) and
  [test/server/logging_test.rb](../test/server/logging_test.rb) plus
  [test/protocol/logging_payload_test.rb](../test/protocol/logging_payload_test.rb)
  (opt-in logging capability, setLevel validation/admission, level reset,
  RFC 5424 filtering boundaries, exact notifications/message shape and
  ordering, invalid/over-bound data, fatal writer failure, handler error
  path, stdout purity and detached context behavior).
- External pipe driver: [test/cruby_only/stdio_server_driver.rb](../test/cruby_only/stdio_server_driver.rb)
  drives `examples/stdio_server.rb` over real pipes on CRuby and the
  compiled pinned Spinel binary (`make server-test`, 9 cases each).
- Evidence: [results/2026-12-21-m2-g-composition.md](results/2026-12-21-m2-g-composition.md).

## Known limits (unchanged from the M2-A contract)

- Synchronous execution cannot answer `ping` during long/blocked handler
  work or observe EOF/cancellation until the handler returns; measured
  at #47. Issue #117 progress notifications and issue #119 opt-in logging
  notifications are additive inline through the same single writer;
  logging is per-connection only, disabled by default, performs no
  secret redaction or persistence, and has no modern per-request
  logLevel/OTel backend. Cancellation/deadline context methods and
  bounded execution remain #118.
- Completed-ID reuse is not detected: a client MUST NOT reuse an ID in
  a session (sender obligation), and the server promises no lifetime
  detection or replay protection (issue #79 removed the provisional
  lifetime cap and completed-ID rejection).
- Linux x86-64 local legs are NOT RUN on this host; CI covers the
  Ubuntu CRuby legs and the native workflow covers native legs per #21.
