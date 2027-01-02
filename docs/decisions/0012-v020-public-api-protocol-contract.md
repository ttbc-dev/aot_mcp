# ADR 0012 — v0.2.0 public API, protocol and compatibility contract

- Status: **reviewed contract; implemented by issues #115–#119 and
  reconciled by the #120 integration gate**, 2027-01-01
  ([issue #114](https://github.com/ttbc-dev/aot_mcp/issues/114),
  `v0.2.0-C`; integration reconciliation in
  [issue #120](https://github.com/ttbc-dev/aot_mcp/issues/120)).
  Maintainer disposition/sign-off of the additive v0.2.0 surface, the
  #113 deferral and remaining limits was requested via #120 at that
  gate; the new 2027-01-02 maintainer approval record below approves
  the product specification (no release candidate or publication
  approval). This ADR is the reviewed v0.2.0 public API, protocol and
  compatibility contract that gates implementation issues `v0.2.0-D`
  through `v0.2.0-H` (#115–#119) and integration gate `v0.2.0-J` (#120).
  It changes no product source (`lib/**`, `examples/**`, `test/**`), no
  toolchain pin, no release artifact, no historically frozen result or
  golden file, and no supported runtime/platform claim.
- Scope: additive v0.2.0 public surface and protocol behavior for the
  2025-11-25 stdio tools server — pagination, tool-result content
  blocks, outbound progress/log notifications, cooperative
  cancellation/deadline execution context, and the opt-in bounded
  execution mode. No new transport, HTTP, OAuth, client,
  modern-protocol, resources/prompts, tasks or server-to-client request
  implementation is authorized here.
- Evidence: [result record](../results/2027-01-01-v020-c-public-api-contract.md)
  and logs under `docs/results/2027-01-01-v020-c-public-api-contract/`.
- Related decisions and contracts:
  - [ADR 0006](0006-v0x-public-consumer-api-freeze.md) and
    [api-reference.md](../api-reference.md) — frozen v0.x public
    surface; this ADR is the ADR 0006 review record for v0.2.0
    additions.
  - [ADR 0009](0009-execution-model-and-concurrency.md) — execution
    model and Spinel concurrency decision (issue #111).
  - [ADR 0010](0010-transport-and-client-server-boundary.md) — transport
    boundary and client/server ownership (issue #112).
  - [ADR 0011](0011-schema-subset-expansion-feasibility.md) — schema
    subset expansion feasibility and `pattern`/`format` decision (issue
    #113).
  - [protocol-core.md](../protocol-core.md),
    [protocol-boundary.md](../protocol-boundary.md),
    [server-contract.md](../server-contract.md),
    [server-composition.md](../server-composition.md),
    [session-request-accounting.md](../session-request-accounting.md),
    [post-v010-roadmap.md](../post-v010-roadmap.md),
    [post-v010-architecture-impact.md](../post-v010-architecture-impact.md),
    [post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md).

## Context and prerequisite decisions

Issue #114 consumes the three merged v0.2.0 decision gates explicitly
rather than re-opening them:

| Prerequisite | Recorded decision / carried condition consumed here |
| --- | --- |
| #111 / [ADR 0009](0009-execution-model-and-concurrency.md) | Option 2 (bounded reader/worker + single writer + cooperative handler context) is the target model. Synchronous v0.1.x behavior stays the v0.x default unless this contract opts into bounded mode; this contract keeps `:sync` default and makes `:bounded` opt-in. The tracked probe battery passed on a non-target local macOS 26 arm64 host; the **required macOS 15 arm64 and Ubuntu 24.04 x86-64 native probe batteries are NOT RUN and remain a required gate for #118 before any concurrency product code ships** (or an explicit Maintainer Decision dispositions the target). No hidden CRuby-only fallback is allowed. Cancellation and deadlines are cooperative, never preemptive; no `Timeout`/`Thread#raise`/`Thread#kill` product deadline machinery. Exact ID rules, no lifetime completed-ID history, single-writer ordering and bounded state are preserved. |
| #112 / [ADR 0010](0010-transport-and-client-server-boundary.md) | Minimal internal framing/channel/session boundary stays behind the frozen `Transport::Stdio` surface; no public transport plugin/registry/HTTP/client API. `Protocol::*`/`Schema::*` stay pure shared modules; server lifecycle/tracker/registry/dispatch/composition remain server-owned; a future `AotMCP::Client` (v0.4.0) is a separate namespace with its own state machine. Legacy 2025-11-25 server-to-client requests stay out of v0.2.0. Static `require_relative` only; no dynamic loading/reflection/engine branch. |
| #113 / [ADR 0011](0011-schema-subset-expansion-feasibility.md) | Bounded non-regexp schema expansion is recommended GO only as a separate maintainer-accepted follow-up; **`pattern` and `patternProperties` are NO-GO for v0.2.0 scope** (pinned Spinel does not enforce `Regexp.timeout`; Ruby regexp is not ECMA-262), `format` is annotation-only with assertion semantics unsupported, and remote/file/URI `$ref`, `$id`/anchors/dynamic refs, `$vocabulary`, `unevaluated*` remain unsupported. No schema keyword expansion is silently included in #115–#119 implementation scope; the v0.1/M1 keyword subset and bounds remain unchanged unless maintainers explicitly accept ADR 0011 and authorize a follow-up implementation before #120. #120 must confirm the disposition (implementation complete or explicit deferral). |

The frozen v0.x public surface remains valid. This contract adds new
opt-in API and behavior; it withdraws no documented v0.1.x entry. Two
observable behavior changes are explicitly reviewed and carry migration
notes in "Compatibility and migration notes": `tools/list` invalid
cursor rejection, and (only when opted in) bounded execution timing and
cancellation suppression. Both alternatives are recorded under
"Alternatives and maintainer disposition".

## Decision overview

| Area | v0.2.0 decision | Default |
| --- | --- | --- |
| Execution model | `Server.new(execution: :sync \| :bounded)`; `:sync` keeps the v0.1.x synchronous single-reader/single-writer loop; `:bounded` opts into the ADR 0009 reader/writer/one-handler-slot model with cooperative context, prompt control/ping while a handler runs, cancellation observation/suppression and EOF-during-work handling. | `:sync` (unchanged v0.1.x) |
| Handler context | Additive optional handler signature `call(arguments, context)` (exactly two positional parameters) receiving `AotMCP::HandlerContext`; existing `call(arguments)` handlers keep working unchanged. | Legacy `call(arguments)` unchanged |
| Handler deadline | `Server.new(handler_deadline: nil \| positive_finite_seconds)`; exposed cooperatively on the context and enforced at terminal commit by a fixed in-band error result. No preemption. | `nil` (no deadline) |
| `tools/list` pagination | `Server.new(page_size: 1..256)` with default `256`; stateless opaque cursor; invalid cursors `-32602`; `nextCursor` emitted only when more tools exist. Default `256` equals `MAX_TOOLS`, so all legal registries fit one page and v0.1.x single-page output is preserved unless a smaller page size is configured. | `page_size: 256` (effectively single page) |
| Result content blocks | Accept all five 2025-11-25 content block types: `text`, `image`, `audio`, `resource_link`, embedded `resource` (text/blob contents), with exact shape validation and content bounds. Text results unchanged. | All five validated; invalid/unknown/over-bound results fail closed `-32603` |
| Progress | Handler context `progress(value, total: nil, message: nil)` emits `notifications/progress` only for the active request's validated token, strictly increasing values, before the request's terminal reply, through the single writer. No token = no emission. | Available in both sync and bounded modes |
| Logging (2025-11-25) | `Server.new(logging: false \| true)`; when enabled, `initialize` capabilities add `"logging": {}`, `logging/setLevel` updates a per-connection level (initial `"info"`, reset on close), and `context.log(level, data, logger: nil)` emits filtered `notifications/message`. When disabled, capabilities stay exactly `{"tools":{}}` and `logging/setLevel` is `-32601`. | `logging: false` (capability unchanged) |
| Capability advertisement | `initialize` capabilities are exactly `{"tools":{}}` by default, or `{"tools":{},"logging":{}}` when logging is enabled. No other capability, including `resources` for `resource_link`/embedded `resource` content, is advertised in v0.2.0. | `{"tools":{}}` |
| Transport / client boundary | No public transport change, no HTTP/OAuth/client/modern-protocol/server-to-client request surface. `Transport::Stdio` public methods/constants unchanged; internal writer/sink seam per ADR 0010. | Unchanged |
| Schema subset | v0.1/M1 keyword subset and bounds unchanged in v0.2.0 implementation scope; ADR 0011 bounded expansion is separate and not silently included. | Unchanged |

## Complete public-surface table

Legend: **new** = additive public symbol/behavior authorized for
v0.2.0; **changed** = existing public entry extended additively (old
calls remain valid); **unchanged** = frozen v0.x entry with identical
contract; **internal** = not supported public surface.

### New public surface

| Symbol / entry | Exact signature or shape | Outcomes / ownership / notes |
| --- | --- | --- |
| `AotMCP::HandlerContext` | Per-request server-owned object passed as the second argument to context-aware handlers. Public readers/methods only: `#request_id`, `#progress_token`, `#cancelled?`, `#deadline_at`, `#deadline_exceeded?`, `#progress(value, total: nil, message: nil)`, `#log(level, data, logger: nil)`. Direct construction is internal/unsupported. | Exact semantics, returns, errors, thread-safety and ownership are fixed in "Handler execution context contract". |
| Context-aware handler signature | Public `call(arguments, context)` with exactly two required positional parameters (`arity == 2`) and no required keyword parameters. | Additive opt-in; legacy `call(arguments)` handlers remain accepted and are invoked with one argument. Return/error mapping is identical to legacy handlers. |
| `Server.new` additive keyword options | `Server.new(server_info:, instructions: nil, page_size: 256, logging: false, execution: :sync, handler_deadline: nil)` | Existing keywords/callers unchanged. Invalid option values raise `ArgumentError` eagerly before any MCP message is read/written. |
| `ToolRegistry#list_result` additive keywords and error class | `#list_result(cursor: nil, page_size: MAX_TOOLS)` (defaults preserve no-arg single-page result); `ToolRegistry::InvalidCursorError < ToolRegistry::Error`. | No-arg result unchanged. Invalid cursor raises `InvalidCursorError` before page selection; registry state unchanged. Server/dispatch maps it to `-32602`. |
| `ToolDispatch.new` additive keywords | `ToolDispatch.new(registry:, server_info:, instructions: nil, page_size: 256, logging: false)` | Existing keyword calls unchanged; `#handle_classified(classified)` signature unchanged. |
| `Protocol::Payload` content value classes | `ImageContent` (`data`, `mime_type`, `annotations`, `meta`, `to_h`), `AudioContent` (same readers), `ResourceLink` (`name`, `title`, `description`, `uri`, `icons`, `mime_type`, `size`, `annotations`, `meta`, `to_h`), `TextResourceContents` (`uri`, `mime_type`, `text`, `meta`, `to_h`), `BlobResourceContents` (`uri`, `mime_type`, `blob`, `meta`, `to_h`), `EmbeddedResource` (`resource`, `annotations`, `meta`, `to_h`). All frozen, module-owned copies. | `CallToolResult#content` may contain any of `TextContent`, `ImageContent`, `AudioContent`, `ResourceLink`, `EmbeddedResource`; existing `TextContent` unchanged. |
| `Protocol::Payload` content constants | `MAX_CONTENT_BLOCKS = 256`, `MAX_CONTENT_BLOCK_BYTES = 1_048_576`, `MAX_CONTENT_TOTAL_BYTES = 4_194_304`. | Bounds fixed in "Content block contract". |
| `Protocol::Payload` logging/progress value classes and validators/builders | `SetLevelParams` (`level`, `meta`, `to_h`), `LoggingMessageParams` (`level`, `logger`, `data`, `meta`, `to_h`), `ProgressParams` (`progress_token`, `progress`, `total`, `message`, `meta`, `to_h`); validators/builders `validate_set_level_params(value)`, `validate_logging_message_params(value)`, `build_logging_message_params(level:, data:, logger: nil, meta: nil)`, `validate_progress_params(value)`, `build_progress_params(progress_token:, progress:, total: nil, message: nil, meta: nil)`; constants `LOGGING_LEVELS = %w[debug info notice warning error critical alert emergency]`, `DEFAULT_LOGGING_LEVEL = "info"`. | Existing builders/validators convention applies: malformed -> `InvalidParams`/`InvalidResult`; unsupported wire shape -> `Unsupported`; valid value classes are frozen. `build_logging_message_params`/`build_progress_params` may return validated value or `InvalidResult` (no side effects; never serialize invalid data). |
| `Protocol::Payload` additive builder keywords | `build_list_tools_result(tools: nil, next_cursor: nil, meta: nil)`; `build_initialize_result(server_info: nil, instructions: nil, meta: nil, logging: false)`. | Existing keyword calls unchanged; default `logging: false`/`next_cursor: nil` preserves prior result shapes. |
| `Protocol::Boundary::DEADLINE_ERROR_TEXT` | Constant String `"Tool execution deadline exceeded"`. | Fixed sanitized in-band text for deadline expiry outcome. |
| `Protocol::Boundary::Surface.new` additive keywords | `Surface.new(server_info:, tools:, handler:, instructions: nil, logging: false, page_size: 256)`. | Existing calls unchanged; validates new options eagerly (`ArgumentError` on invalid). |
| `Session::Lifecycle` additive keyword and methods | `Lifecycle.new(server_info:, instructions: nil, logging: false)`; `#log_level` (frozen String, default `"info"`), `#set_log_level(level)` (accepts one of `Payload::LOGGING_LEVELS`; invalid raises `ArgumentError`; returns frozen assigned level). | Existing states/outcomes/readers unchanged. `close` resets level to `"info"`. When `logging: false`, `logging/setLevel` admission returns the pinned `-32601` error; when `logging: true`, it is admitted. |
| `Payload` method contract for logging | `Payload.contract_for("logging/setLevel")` returns a request `MethodContract` (additive known method). | Server/lifecycle configuration decides whether the method is enabled (`:sync` and `:bounded` both when `logging: true`). Disabled server still answers `-32601`. Inbound `notifications/message` and `notifications/progress` are not added as server request methods; notification/id-bearing behavior remains silence/`-32601` per M1. |

### Changed public entries (additive extensions)

| Symbol / entry | v0.2.0 additive change | Backward compatibility rule |
| --- | --- | --- |
| `AotMCP::Server` | New optional constructor keywords (`page_size`, `logging`, `execution`, `handler_deadline`) and behavior when opted in. | `Server.new(server_info:, instructions: nil)`, `#register`, `#seal`, `#sealed?`, `#serve_stdio(input:, output:)` signatures and defaults unchanged. |
| Handler contract / `ToolRegistry#register` | Accepts the existing legacy one-positional-argument `call(arguments)` contract and additionally accepts exact `call(arguments, context)` (`arity == 2`, no required keyword). | Existing handler validation and behavior unchanged for legacy signatures. Optional/variadic signatures (`arity == -1/-2`, e.g. `def call(arguments, opt = nil)`) remain legacy and are invoked with one argument — they are not reinterpreted as context-aware. Invalid/private/keyword-only signatures still raise `InvalidHandlerError` atomically. |
| `Protocol::Payload::CallToolResult` and content validation | `#content` accepts the five content block types; `build_call_tool_result`/`validate_call_tool_result` accept the new shapes under the same signatures; `#content` exposes frozen typed blocks. | Existing text results produce identical wire output; previously unsupported variants are now validated instead of `Unsupported`; malformed/unknown/over-bound results still map `-32603`. |
| `Protocol::Payload::InitializeResult` | `#capabilities` may be `{"tools" => {}}` (default) or `{"tools" => {}, "logging" => {}}` (opt-in `logging: true`). `#to_h` emits only the enabled capabilities. | Default capability map stays exactly `{"tools" => {}}`; validators accept optional empty `logging` object and still reject any other capability/sub-member as `Unsupported`. |
| `Session::Lifecycle#admit_request` | Additionally admits `logging/setLevel` when `logging: true` (served in fresh/initialize_accepted/ready like other pre-ready server policy) and returns the existing `-32601` outcome when disabled. | `initialize`/`ping`/`tools/list`/`tools/call` admission and outcome classes unchanged. |
| `ToolRegistry#list_result` / `ToolDispatch` / `Boundary::Surface` | Optional `page_size:`/`cursor:`/`logging:` keywords as listed above; cursor outcomes `-32602`; `ToolDispatch`/`Surface` also accept opt-in logging capability advertisement. | Existing single-page `ToolRegistry#list_result`, `ToolDispatch#handle_classified`, and `Boundary.handle_*` calls remain valid with full list, tools-only capability and no outbound notifications. |

### Unchanged frozen public surface

All other entries under "Supported public surface" in
[api-reference.md](../api-reference.md) remain valid with their listed
methods/constants/outcomes and ownership rules, including:
`AotMCP::VERSION`; `Server#register`, `#seal`, `#sealed?`,
`#serve_stdio`; `ToolRegistry` registration/seal/read view/limits and
error classes; `ToolDispatch#handle_classified`; `Transport::Stdio`
constructor/methods/constants/errors; `Session::Lifecycle` states,
transitions, outcomes and queries (except the additive logging
configuration/methods above); `Session::RequestTracker` public
methods/queries/outcomes (single-connection direct-seam behavior
unchanged); `Protocol::JSONCodec`/`CodecError`; `Protocol::Envelope`
constants/builders/outcomes; existing `Protocol::Payload` constants,
validators/builders and value classes not extended above;
`Protocol::Boundary` `handle_text`/`handle_value`/`handle_classified`,
`Reply`, `Silence`, `Handler#invoke(name, arguments)`,
`HandlerContractError`, `Surface` existing readers/validation;
`Schema::Definition`/`Schema::Validator` declarations, keyword subset,
constants and outcomes; documented example consumer pattern.

### Internal surface (not public API)

The following are internal and may be implemented/changed without a
v0.2.0 public stability claim: handler-context construction and mutable
coordination state; bounded-mode reader/writer/handler worker threads,
outbox queue, cancellation flag/wakeup and deadline bookkeeping;
bounded pending/active request map internals; pagination cursor codec,
registry fingerprint/macros and page-selection helpers; outbound
notification envelope builders and JSON-base64/content-shape validation
helpers beyond listed `Payload` entries; `HandlerAdapter` context
plumbing; `Server#registry` and private methods; all previously listed
internal helpers in `api-reference.md`; `experiments/**`, `probes/**`,
`test/**`, `tools/**`, historical `docs/results/**`, and harness-only
dependencies remain outside product API.

## Handler execution context contract

### Handler signature compatibility

`ToolRegistry#register` validates the public `call` method before any
state mutation. Accepted shapes:

1. **Legacy** (unchanged): public `call` callable with exactly one
   positional argument under the existing rule (arity `1`, `-1` or `-2`;
   at least one positional slot; at most one required positional
   parameter; no required keyword parameter). Invoked as
   `call(arguments)`; no context is passed.
2. **Context-aware** (new): public `call` with exactly two required
   positional parameters (`arity == 2`) and no required keyword
   parameter. Invoked as `call(arguments, context)` where `arguments`
   is the existing deeply frozen M1-validated module-owned copy (`{}`
   frozen when absent) and `context` is the per-request
   `AotMCP::HandlerContext`. Optional/variadic signatures (`arity`
   `-1`/`-2`, including `def call(arguments, context = nil)`) stay
   legacy and are invoked with one argument — no existing handler
   changes category.

Both signatures return either a `CallToolResult`-shaped Hash (now with
five supported content block types) or a
`AotMCP::Payload::CallToolResult`; invalid/unsupported/over-bound
results still map to sanitized `-32603` (D-8) and are never serialized
partially. Raising `StandardError` still maps to the in-band result
`isError: true` with fixed text `Tool execution failed` (D-7);
exception class/message/backtrace never reach the wire. Context-aware
handlers that raise `ArgumentError` from invalid context method
arguments follow the same D-7 mapping if uncaught; the invalid emission
writes nothing before raising.

### `AotMCP::HandlerContext` exact method contract

| Method | Signature | Active behavior / return / error | Inactive / closed behavior |
| --- | --- | --- | --- |
| `request_id` | `#request_id` | Frozen module-owned copy of the exact request ID (UTF-8/US-ASCII String or Integer preserving original wire value). | Same immutable value retained. |
| `progress_token` | `#progress_token` | Frozen module-owned copy of the exact validated token (String or Integer) or `nil` when the active request had no token. | Same immutable value retained. |
| `cancelled?` | `#cancelled?` | Boolean; `true` once the server has marked this active request for cooperative cancellation: either a valid `notifications/cancelled` matching this exact active non-initialize request was observed by the reader/control path, or the connection entered closing/fatal state (clean EOF, fatal read/write failure, or fatal context-emission write failure) while this request was active. Monotonic true for this context until close. In `:sync` mode client cancellation cannot be read while the handler runs, so it stays `false` during handler execution (documented v0.1.x limit); a fatal context-emission write failure during that execution does set it true for cleanup. A normal terminal commit/completion does not retroactively flip `false` to `true`; only cancellation or connection-closing while active does. | Returns the retained final value (`true` if set before completion/close, else `false`). |
| `deadline_at` | `#deadline_at` | `Float` monotonic (`Process::CLOCK_MONOTONIC`) deadline timestamp when `handler_deadline` is configured for this `tools/call` request, else `nil`. Immutable. | Same immutable value retained. |
| `deadline_exceeded?` | `#deadline_exceeded?` | Boolean; `false` when `deadline_at` is `nil`; otherwise true iff `Process::CLOCK_MONOTONIC` is at/after `deadline_at`. Cooperative query only; no timer/preemption. | Computes against the retained deadline (no write). |
| `progress` | `#progress(value, total: nil, message: nil)` | Validates arguments first: `value` finite JSON number (Integer or finite Float; no NaN/Infinity); optional `total` finite JSON number with `total >= value` when both present; optional `message` String. If the request has no `progress_token`, returns `false` and writes nothing. If token present, the value must be strictly greater than the last accepted progress for this active request (first accepted value unconstrained finite number; subsequent must be `> previous`). Accepted emission writes one complete `notifications/progress` envelope through the single writer (bounds/ordering below) and returns `true`. Invalid shape/non-finite/non-increasing value raises `ArgumentError` before any write and does not advance the last value. A writer failure while emitting is fatal to the connection (status `1`, no retry, no terminal reply), even if the handler rescues it. | Valid arguments return `false` and write nothing; no notification after terminal commit/close. Invalid arguments may still raise `ArgumentError`; in practice handlers must not rely on a retained context. |
| `log` | `#log(level, data, logger: nil)` | Validates first: `level` exact String in `Payload::LOGGING_LEVELS`; `logger` `nil` or String; `data` a valid exact-class JSON value within codec depth/value bounds and the notification output bound. If logging is disabled, the context is inactive/closed, or severity(level) is below the connection's current log level, returns `false` and writes nothing. Otherwise emits one complete `notifications/message` notification through the single writer and returns `true`. Invalid shape/unencodable/over-bound emission raises `ArgumentError` before any write; writer failure is fatal to the connection as for `progress`. | Valid arguments return `false` and write nothing; no log after terminal commit/close. |

Context emission wire ordering, bounds and failures:

- Every emitted notification is one complete M1-serialized JSON-RPC
  envelope with no `id`, followed by exactly one LF, written/flushed
  through the single writer. Request-scoped progress/log notifications
  from a handler are ordered before that request's terminal reply;
  notifications from output committed before cancellation/deadline
  remain valid; no notification is emitted after terminal commit or
  connection close.
- `progress` wire params (key order canonical):
  `{"progressToken":<exact token>,"progress":<number>[,"total":<number>][,"message":<string>]}`; method
  `notifications/progress`.
- `log` wire params (key order canonical):
  `{"level":<level>[,"logger":<string>],"data":<json>}`; method
  `notifications/message`; no `_meta` is added by the context API.
- Notification envelopes are subject to the existing 8,388,608-byte
  `Transport::Stdio::MAX_OUTPUT_BYTES` bound; over-bound/invalid
  emissions raise `ArgumentError` before enqueue/write and never
  truncate or partially serialize. Write/flush failure is fatal
  (status `1`), never mapped to an in-band tool error.
- Notifications are silent (no JSON-RPC reply expected); no handler
  re-entry occurs from emitting progress/log.

### Detached context for direct library use

Advanced direct calls that are not inside a serving connection
(`ToolDispatch#handle_classified`, `Boundary.handle_*`) that invoke a
context-aware handler pass a detached, inert `HandlerContext`:
`#request_id`/`#progress_token` reflect the supplied request where
available (else `nil`), `#cancelled?` is `false`, `#deadline_at` is
`nil`, `#deadline_exceeded?` is `false`, and valid `progress`/`log`
calls return `false` and write nothing (there is no session writer or
logging state). This preserves stateless M1-H behavior and existing
advanced integrations.

### Thread-safety and ownership expectations

- `HandlerContext` is server-owned and per-request; handlers must treat
  it as read-only and must not store it for use after `call` returns.
  Public methods never expose mutable internals.
- The server serializes all context emissions, terminal commit,
  cancellation updates and queue enqueue under the single-writer /
  request-state coordination rules. `cancelled?`/`deadline_exceeded?`
  and `progress`/`log` are safe to call from the handler invocation
  thread and from threads the handler itself creates while that request
  is active; concurrent calls are serialized and cannot interleave
  envelopes or corrupt monotonic state (among concurrent `progress`
  calls, whichever acquires coordination first wins and the other must
  still strictly exceed it or receive `ArgumentError`).
- Handler instances remain single-threaded consumer state in both
  modes: `:sync` runs one handler at a time inline, and `:bounded`
  keeps at most one handler-executing slot. The library never invokes
  the same handler instance concurrently; handlers do not need to be
  thread-safe for server concurrency. In `:sync` mode no reader thread
  observes cancellation/EOF while the handler runs, so cancellation
  queries cannot flip true during the call.
- Evidence/ownership guarantees unchanged: arguments are deeply frozen
  module-owned copies; results are validated and frozen before
  serialization; handler-retained mutation cannot change a reply;
  `progress`/`log` validate and emit immediately without retaining the
  caller's mutable data object.

## Execution model, cancellation and deadline contract

### Modes and defaults

`Server.new(execution: :sync)` is the v0.1.x-compatible default.

- **`:sync` (default):** one synchronous single-reader/single-writer
  loop; one active request; one handler at a time; one frame is
  validated, handled, serialized, written and flushed before reading
  the next. Ping/cancellation/EOF during long or blocked handler work
  stay delayed/not observed; no concurrent handler admission; no
  library preemption. The additive handler context, inline
  progress/log emission (through the same single synchronous writer),
  cooperative deadline queries and terminal deadline check work in
  this mode; a cancellation arriving during work remains unread until
  the reply is flushed and is stale/ignored, so its reply always
  stands; `context.cancelled?` remains `false` during the call.
- **`:bounded` (opt-in):** ADR 0009 Option 2. One dedicated reader
  consumes frames while work runs; one writer owns all stdout
  serialization/flush; at most one handler-executing worker slot; a
  bounded pending/active request representation. Non-handler
  control/lifecycle requests (`ping`, `initialize`, `tools/list`,
  `logging/setLevel` when enabled) can be handled through the
  reader/control path while a handler runs, subject to writer ordering
  and Ruby/OS scheduling/backpressure. Only one handler request may be
  active; a second `tools/call` received while a handler is active is
  rejected `-32600` with the exact ID before any handler invocation and
  without altering active work (no unbounded queue and no pending
  handler backlog). Duplicate pending/active IDs remain `-32600`
  without mutating existing state. No lifetime completed-ID history is
  retained; completed-ID reuse remains a sender violation with no
  server detection. Lifecycle/admission and tracker transitions are
  serialized; `initialize` still enters `initialize_accepted` only
  after its reply was written and flushed.
- On validation/configuration: `execution` must be exactly `:sync` or
  `:bounded`; `page_size` must be an exact Integer in `1..256`;
  `logging` must be `true`/`false`; `handler_deadline` must be `nil` or
  a positive finite Integer/Float number of seconds. Invalid values
  raise `ArgumentError` eagerly before input is read.

### Bounded-mode ordering, bounds and cleanup

- **Single writer:** all replies/notifications are complete envelopes
  plus one LF through one writer; no other thread writes/flushes; no
  partial-write retry; write failure closes the connection with status
  `1`, wakes blocked producers and suppresses further output. The
  8,388,608-byte output bound applies to every envelope; an over-bound
  terminal reply is replaced by sanitized `-32603` with the original ID
  before write; over-bound progress/log emissions raise `ArgumentError`
  before enqueue.
- **Numeric bounds:** input framing stays `MAX_FRAME_BYTES =
  1_048_576` and `READ_CHUNK_BYTES = 4_096`; output stays
  `MAX_OUTPUT_BYTES = 8_388_608`; `MAX_HANDLER_SLOTS = 1`;
  `MAX_OUTBOUND_QUEUE = 64` complete envelopes (bounded queue;
  producers wait under backpressure, no drop/reorder/unbounded
  growth); at most one active handler request plus at most one
  reader-processed non-handler control request at a time (bounded
  outstanding map `MAX_ACTIVE_REQUESTS = 2`; exceeding the bound with a
  distinct ID rejects `-32600` without mutating existing work); no
  pending handler request queue; at most one reader thread, one writer
  thread and one handler-executing worker/connection, with no
  per-request thread creation or worker pool. All server-owned threads
  are created per connection, joined/cleaned before `serve_stdio`
  returns and never shared across connections.
- **Terminal commit rule:** cancellation, deadline and reply races are
  resolved by a single terminal commit under writer/request
  coordination: an emission/reply is committed when accepted by the
  writer in its total order. If a matching cancellation was observed
  before terminal commit, the terminal reply is suppressed (zero bytes
  for that request) and state is released exactly once; if it was
  observed after commit, the committed reply stands. If no cancellation
  suppressed the reply and a configured deadline had expired before
  terminal commit, the successful/handler-failed result is abandoned
  and the fixed deadline outcome is committed; after commit the reply
  stands. No concurrent writes exist, so the race has one deterministic
  outcome.
- **Prompt control/ping while a handler runs:** in `:bounded` mode a
  valid `ping` (or other non-handler control/lifecycle request)
  received while a handler is running is processed through the
  reader/control path and its reply enqueued/written without waiting
  for the handler to return, subject to single-writer ordering,
  output-bound/queue backpressure, output stream readiness and Ruby/OS
  scheduling. It does not disrupt the active handler request or its
  state.
- **EOF/close during work:** the reader observes EOF/fatal input close,
  admits no new work, clears pending/queued state, marks the active
  handler's context cancelled (`cancelled?` becomes `true`) and inert,
  and waits for the cooperative handler to return (bounded join only
  in the sense of one handler slot and cleanup; the server never
  preempts/kills a blocked handler). Once the handler returns, its
  terminal reply is suppressed because the connection is closing, all
  state is released, and clean EOF returns `0` (fatal read/write
  failure returns `1`). A handler that ignores cancellation and blocks
  forever delays `serve_stdio` return — this is the explicit
  cooperative limit, not a forced-termination claim.
- **Write failure during work:** fatal close status `1`, no retry,
  active context marked cancelled (`cancelled?` becomes `true` even if
  a handler rescues the fatal emission error) and inert, blocked
  emitters wake and write nothing further, terminal reply suppressed,
  handler joined cooperatively before returning to the caller.

### Cooperative cancellation contract

- Cancellation is non-preemptive and observed at cooperative points
  through `context.cancelled?`. In `:sync` mode a cancellation arriving
  during work is unread until the reply is flushed (v0.1.x observation
  limit unchanged); in `:bounded` mode the reader consumes
  `notifications/cancelled` while work runs.
- `notifications/cancelled` validation remains M1
  `Payload.validate_cancelled_params`: exact string/integer
  `requestId` (type-sensitive equality, no coercion), optional string
  `reason`, optional `_meta`; malformed/absent/unknown/completed/type
  mismatch/duplicate cancellation and cancellation of `initialize` are
  silent and change no state.
- Only an exact active non-initialize request matches; matched state
  is marked cancellation-requested once (duplicate cancellation
  ignored) and the handler sees `cancelled? == true`. The handler may
  stop/free resources and return early, raise, or ignore the flag; the
  server does not interrupt it. The cancellation notification itself
  never produces a reply.
- If observed before terminal commit, the matching request's terminal
  reply is suppressed and active/pending/token state is released
  exactly once (an in-band handler error/return after cancellation does
  not produce a reply). If observed after commit, the committed reply
  stands and the cancellation is stale/ignored. Progress/log
  notifications already committed before cancellation stand; no
  notification is emitted after completion/close.
- Cancellation does not release another record's state, does not
  mutate duplicate/mismatched requests, and cannot cancel
  `initialize`. Connection EOF/fatal close/write failure while work is
  active also sets `context.cancelled?` true for cooperative cleanup
  (and suppresses the terminal reply because the connection is
  closing); that shutdown flag is not a client
  `notifications/cancelled` event and does not emit or require a
  reply. No `Timeout`/`Thread#raise`/`Thread#kill` product cancellation
  machinery is used.

### Cooperative deadline contract

- `handler_deadline:` configures a per-`tools/call` active-request
  deadline in positive finite seconds; `deadline_at =
  Process::CLOCK_MONOTONIC + seconds` is fixed when the active
  `tools/call` request starts and is exposed as `context.deadline_at`
  (nil when unconfigured). Non-handler requests have `deadline_at =
  nil`.
- The handler checks `deadline_exceeded?` cooperatively. The server
  does not interrupt or kill blocked handler code; no timer/thread
  injection or preemption exists. **Pre-handler protocol/validation
  outcomes are never replaced by the deadline outcome:** params
  validation failures (`-32602`), unknown/empty tool name (`-32602`),
  task-augmented call (`-32602`), schema-invalid arguments (in-band
  `isError: true` argument-validation result), and argument validation
  `BudgetExceeded`/`InvalidDefinition` (`-32603`) keep their existing
  channels exactly (INV-EXEC-04). Only after params validation, tool
  lookup and argument schema validation succeed does the deadline gate
  apply: if the deadline is already exceeded when a validated handler
  invocation would start, the handler is not invoked and the fixed
  deadline outcome is committed for that validated call.
- At terminal commit, if no cancellation suppressed the reply and the
  request reached handler execution (handler invoked or pre-invocation
  deadline outcome) and the deadline has expired, the server abandons
  any handler-produced result/error and commits the fixed in-band
  outcome: JSON-RPC result with `isError: true`, content
  `[{"type":"text","text":"Tool execution deadline exceeded"}]`
  (constant `Protocol::Boundary::DEADLINE_ERROR_TEXT`), exact request
  ID, no `structuredContent`, no `_meta`, no `data`. If the
  handler-produced result or error was committed before expiry, it
  stands. The deadline outcome is sanitized and never includes
  exception/deadline internals.
- Precedence at terminal commit for a request that reached handler
  execution: cancellation observed before commit → suppress reply;
  else deadline expired before commit → fixed deadline outcome; else
  normal validated result/handler-error result. Pre-handler
  protocol/validation errors were already determined before handler
  execution and commit through their pinned error/in-band channels
  unchanged; they are not replaced by the deadline outcome. Prior
  progress/log notifications committed before the terminal outcome
  stand; no output is emitted after the terminal outcome/close.

### Execution invariants (v0.2.0 concrete form)

| Invariant | Contract |
| --- | --- |
| INV-EXEC-01 single writer | Every outbound reply/notification is one M1-serialized envelope + one LF produced by one writer owner; no interleaving/partial write/retry; max 8,388,608 output bytes; over-bound reply replaced by sanitized `-32603` original ID; write failure closes status `1`. |
| INV-EXEC-02 bounded input/output/queues/threads | Input 1 MiB/4,096-byte chunks; output 8 MiB; outbound queue ≤64; handler slots ≤1; active requests ≤2 (one handler + one control); no pending handler queue/per-request thread/pool; explicit cursor/content/notification bounds below. |
| INV-EXEC-03 request accounting | Exact type-sensitive ID echo and owned keys; duplicate pending/active rejected `-32600` without mutating state; bounded outstanding state, released exactly once on reply/suppression/error/close; no lifetime completed-ID history; completed-ID reuse remains a sender violation. |
| INV-EXEC-04 dispatch/validation ordering | No handler invocation before params validation, tool lookup and schema validation; error channels/texts unchanged; unexpected failures sanitized `-32603`; no exception detail on the wire; no partial serialization. |
| INV-EXEC-05 lifecycle commit | `initialize` enters `initialize_accepted` only after its reply is written and flushed; failed write closes without commit; duplicate initialize remains `-32600` with frozen message; `initialized` transition serialized. |
| INV-EXEC-06 notification ordering/silence | Request-scoped progress/log notifications precede that request's terminal reply; no notification after completion/close; notifications are silent; inbound notifications/uncorrelated responses silent; cancellation validation/matching unchanged. |
| INV-EXEC-07 cooperative cancellation | Non-preemptive flag observed at safe points; `:bounded` reader observes while work runs; suppression/race resolved by terminal commit order; release exactly once; no `Timeout`/`Thread#kill` preemption; `:sync` keeps observation-only v0.1.x limit. |
| INV-EXEC-08 deadline | `Process::CLOCK_MONOTONIC` timestamp; cooperative query + terminal-commit enforcement; fixed sanitized outcome; blocked handler cannot be forced; no hard preemption claim. |
| INV-EXEC-09 EOF/close | `:bounded` reader observes EOF/close; no new work; pending/queued state cleared; active work cooperatively cancelled and joined before return; no orphan threads/queues; new connection starts fresh. |
| INV-EXEC-10 runtime parity | Same Ruby source must compile/run under pinned Spinel on both required native targets and pass CRuby 3.4.13/4.0.10/4.1.0 plus the 4.1.0 frozen-string-literal oracle; if a required shape fails on pinned Spinel, stop for Maintainer Decision; never silent CRuby-only fallback. |

## Pagination contract (`tools/list`)

- **Options:** `page_size` is an exact Integer `1..256`; default `256`
  (`ToolRegistry::MAX_TOOLS`). With default `256`, every legal registry
  (≤256 tools) returns one full page with no `nextCursor`, preserving
  v0.1.x single-page output. A configured smaller page size returns
  bounded pages of that size. Invalid option values raise
  `ArgumentError` before serving.
- **Page selection/order:** tools are sliced from the sealed registry in
  stable insertion order. Each page contains at most `page_size` tools;
  `nextCursor` is emitted only when at least one later tool exists; the
  final page omits `nextCursor`. Following server-issued cursors from
  first page to final page enumerates every tool exactly once, without
  gaps/duplicates, for the sealed immutable registry. `tools/list` never
  invokes handlers.
- **Cursor shape and state:** server-issued cursors are opaque non-empty
  String values (US-ASCII/UTF-8, no LF/whitespace, at most 256 bytes)
  generated by the server; clients MUST treat them as opaque and MUST
  NOT parse/modify them. Cursors are **stateless**: they carry the
  page offset, page size and an integrity/registry fingerprint check,
  with no per-connection/server-side history, token ledger or
  unbounded stored pagination state. Repeated use of the same valid
  cursor is idempotent and returns the same page. A cursor generated
  for a different registry, page size, malformed/tampered/truncated
  value, wrong offset alignment, empty string, out-of-range offset, or
  other-server cursor is invalid → `-32602` with exact request ID and
  no handler invocation. `null`/non-string cursor remains `-32602` by
  M1 params validation. Cursor reuse/validity remains deterministic
  while the sealed registry/configuration is unchanged.
- **Bounds:** existing registry caps remain `MAX_TOOLS = 256` and
  `MAX_LIST_BYTES = 1_048_576` for the complete validated list result
  in compact serialized UTF-8 excluding the enclosing reply. Each
  returned page result must also fit `MAX_LIST_BYTES`; because the
  sealed total list fits the cap, page validation/preflight never
  silently truncates or emits a partial list. A cursor never causes
  list mutation, new tool injection or re-ordered output. No
  `list_changed` notification or dynamic registry is added.
- **Public signatures:** `ToolRegistry#list_result(cursor: nil,
  page_size: MAX_TOOLS)` returns the validated `Payload::ListToolsResult`
  (with `next_cursor` when more tools exist); an invalid cursor raises
  `ToolRegistry::InvalidCursorError` before page selection, an invalid
  `page_size` raises `ArgumentError`, and registry state is unchanged.
  `Server.new(page_size:)`,
  `ToolDispatch.new(..., page_size:)` and `Boundary::Surface.new(...,
  page_size:)` propagate the same contract; wire invalid cursor maps to
  `-32602` with exact ID. Existing no-arg `#list_result` behavior is
  unchanged.
- **Migration behavior change:** v0.1.x accepted/ignored any string
  cursor (including empty/unrecognized) and always returned the full
  list without `nextCursor`. v0.2.0 rejects invalid cursors `-32602`
  even at the default page size, except that no cursor is needed for
  the first/only page. Clients must omit `cursor` for the first page
  and only replay server-issued cursors; this is a documented
  release-note/migration entry.

## Tool result content block contract

`CallToolResult.content` is a required Array of 0..`MAX_CONTENT_BLOCKS`
(256) blocks; empty `[]` remains valid. Every block is an exact-class
JSON object with required String `type`; unknown block types are
malformed (`InvalidResult`), unsupported/unknown members within a known
block type are explicit `Unsupported`, and both map to sanitized
`-32603` (handler result invalid/unsupported; never partial
serialization). `annotations` (when present) and `_meta` (when present,
object with String keys/JSON values) keep the existing v0.1 rules:
`audience` array of `"user"`/`"assistant"`; `priority` finite number
`0..1`; `lastModified` String; unknown annotation member `Unsupported`.

| `type` | Required members | Optional members | Rules |
| --- | --- | --- | --- |
| `text` | `type: "text"`, `text: String` | `annotations`, `_meta` | Existing text block unchanged; exact member set `type,text,annotations,_meta`; empty text String allowed. |
| `image` | `type: "image"`, `data: String`, `mimeType: String` | `annotations`, `_meta` | `data` is valid standard RFC 4648 base64 (alphabet/padding/no whitespace/newlines; empty String is valid zero-byte encoding); `mimeType` non-empty String. No image decoding, dimension/size sniffing or content-type verification. |
| `audio` | `type: "audio"`, `data: String`, `mimeType: String` | `annotations`, `_meta` | Same base64/mimeType rules as `image`; no audio decoding or sniffing. |
| `resource_link` | `type: "resource_link"`, `name: String`, `uri: String` | `title`, `description`, `icons`, `mimeType`, `size`, `annotations`, `_meta` | `name`/`uri` non-empty Strings (URI format/scheme is not parsed, resolved or fetched; resource links are opaque references). `title`/`description` Strings; `icons` uses the existing `Icon` array shape (`src` required String; optional `mimeType`, `sizes`, `theme light/dark`); `mimeType` when present non-empty String; `size` when present non-negative Integer bytes; exact member set; unknown member `Unsupported`. |
| `resource` (embedded resource) | `type: "resource"`, `resource: TextResourceContents \| BlobResourceContents` | `annotations`, `_meta` | `resource` is an exact-class object with **exactly one** of `text` or `blob`: `uri` required non-empty String; `mimeType` optional non-empty String; `text` String (empty allowed) or `blob` valid standard base64 String (empty allowed); `_meta` optional; unknown member `Unsupported`; both `text` and `blob` or neither -> malformed `InvalidResult`. No resource read/fetch or base64 decoding. |

Content bounds, ownership and capability policy:

- Bounds (public constants on `Protocol::Payload`):
  `MAX_CONTENT_BLOCKS = 256` entries; per block compact serialized
  UTF-8 JSON ≤ `MAX_CONTENT_BLOCK_BYTES = 1_048_576` bytes; content
  array compact serialized UTF-8 JSON ≤ `MAX_CONTENT_TOTAL_BYTES =
  4_194_304` bytes. The complete `CallToolResult`/reply remains subject
  to the existing 8,388,608-byte wire output bound; an over-bound
  complete reply is replaced before write by sanitized `-32603` with
  the original ID (existing rule). Over-bound content is rejected
  fail-closed as invalid/over-bound handler result (`-32603`), never
  truncated or partially written.
- `structuredContent` remains optional JSON object (not widened to
  arbitrary JSON in v0.2.0; modern 2026-07-28 widening is forward-only
  context); `outputSchema` conformance requirement and `isError`
  exemption (P-4) are unchanged. `isError` remains optional boolean.
  Handler result isolation/frozen ownership is unchanged: validated
  result and blocks are module-owned frozen copies; retained handler
  mutation cannot change a serialized reply.
- **Embedded resource / resource_link capability policy:** v0.2.0 tools
  may return `resource_link` and embedded `resource` blocks without
  advertising a `resources` capability (initialize capabilities remain
  `{"tools":{}}` or `{"tools":{},"logging":{}}`). No
  `resources/list`/`resources/read` endpoints exist; resource links are
  opaque external references and embedded resources are self-contained
  content. This explicitly records that the tools spec SHOULD
  recommendation to implement resources capability when returning
  embedded resources is **not** satisfied in v0.2.0; clients must not
  infer resource endpoints from these content blocks. Resources/
  prompts remain v0.3.0.

## Outbound progress notification contract

- **Trigger/token:** only a handler calling `context.progress` for an
  active request that supplied a valid `params._meta.progressToken`
  (String or Integer, exact type-sensitive value; D-14/#49 unchanged)
  emits `notifications/progress`. A request without a token emits
  nothing and `progress` returns `false`. The token is echoed exact
  type/value (including `0`, negative integers, empty string and large
  integers within codec range). Token admission and reuse rules remain:
  invalid token type -> `-32602` before handler; token must be unique
  among active requests (collision -> `-32602` without replacing another
  request's token); reuse after completion is permitted and starts a
  fresh monotonic sequence for the new active request.
- **Values:** `progress` requires finite JSON number; optional `total`
  finite JSON number with `total >= progress` when present; optional
  `message` String. Accepted values strictly increase per active
  request/token (`> previous accepted`); non-increasing, non-finite,
  wrong-type or invalid `total`/`message` raises `ArgumentError`
  before any write. First accepted value is any finite number; no
  automatic progress is generated by the server.
- **Wire shape:** notification only (no `id`):
  `{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":<exact>,"progress":<number>[,"total":<number>][,"message":<string>]}}`.
  Complete envelope + one LF through the single writer; silence on
  receiver side; no reply is generated by the server; inbound
  `notifications/progress` remains ignored/silent (id-bearing ->
  `-32601`) unchanged.
- **Ordering/lifecycle:** progress committed while handling a request
  precedes that request's terminal reply/error/deadline outcome;
  notifications stop at terminal commit/close; a retained/closed context
  returns `false`/writes nothing; no progress for non-active tokens or
  after completion. Handler raise/result-invalid/close paths release
  token/active state and suppress further notifications; progress
  already committed stands.
- **Bounds/failure:** each notification envelope ≤8,388,608 bytes;
  codec depth/value bounds and output-bound validation apply before
  write; over-bound/invalid emission raises `ArgumentError` no write;
  write/flush failure is fatal connection close status `1` (no retry,
  no terminal reply). No unbounded emission queue/history is added.

## 2025-11-25 logging contract

- **Enablement and capability:** `Server.new(logging: true)` opts in;
  default `false` preserves v0.1.x. When enabled, the initialize result
  `capabilities` is exactly `{"tools" => {}, "logging" => {}}`; when
  disabled it is exactly `{"tools" => {}}`. No logging sub-capability
  members or other capabilities are advertised; existing 1 MiB
  initialize-result bound and validation remain. `logging` is legacy
  2025-11-25 only; modern 2026-07-28 per-request `_meta` logLevel is
  not implemented (v0.5.0).
- **`logging/setLevel` request:** available only when logging is
  enabled; when disabled it is an unknown method → `-32601` with exact
  ID in every open state. When enabled it is admitted in fresh,
  initialize_accepted and ready states (consistent pre-ready serving
  policy; closed no reply). Params must be a JSON object with required
  `level` exact String in `Payload::LOGGING_LEVELS`
  (`debug`,`info`,`notice`,`warning`,`error`,`critical`,`alert`,`emergency`),
  optional `_meta` object, and no other members; missing params/level,
  wrong type, unrecognized level or extra member -> `-32602` with exact
  ID and no state change. Valid params return result `{}`
  (`EmptyResult`) exact ID and update only the current connection's
  log level. Request is idempotent; valid level changes affect only
  subsequent emissions on that connection.
- **Level state/filtering:** per-connection level initializes to
  `Payload::DEFAULT_LOGGING_LEVEL = "info"`; `close`/new connection
  resets it; it never crosses connections. Severity order is RFC 5424:
  debug(0) < info(1) < notice(2) < warning(3) < error(4) < critical(5)
  < alert(6) < emergency(7). `context.log(level, data, logger: nil)`
  emits only when logging is enabled, the context/connection is active,
  and `severity(level) >= severity(current_level)`; below threshold
  returns `false` with no write. Equal threshold emits.
- **Handler emission API/wire:** `context.log(level, data, logger: nil)`
  validates exact level String, optional `logger` String, required
  `data` exact-class JSON value within codec/notification bounds;
  invalid/unencodable/over-bound raises `ArgumentError` before write.
  Emitted notification: no `id`, method `notifications/message`,
  params canonical member order
  `{"level":<level>[,"logger":<string>],"data":<json>}` (no extra
  `_meta` added by context API). Complete envelope + one LF through the
  single writer; subject to 8 MiB output bound; request-scoped handler
  logs precede that request's terminal reply; no log after terminal
  commit/close; write failure fatal status `1`. Logging is silent; no
  reply; inbound `notifications/message` on the server is silent as an
  unknown notification (id-bearing -> `-32601`).
- **Security/ownership:** `data` is consumer-supplied JSON; the library
  performs no automatic secret redaction/scrubbing and does not write
  logs to stdout outside MCP envelopes; consumers must not put secrets
  in `data`/`logger` and should use stderr for non-MCP diagnostics.
  Ownership/copying follows handler-context rules (no retention of
  caller mutable data; results frozen).
- **Logging limits:** no structured logging backend/OTel dependency, no
  rate-limiting framework beyond bounded queue/output, no persistence
  across connections, no modern logging mapping in v0.2.0.

## Capability advertisement summary

| `Server.new` option | `initialize` result `capabilities` | Supported request/notification surface |
| --- | --- | --- |
| default (`logging: false`) | exactly `{"tools":{}}` (no sub-members) | `initialize`, `notifications/initialized`, `ping`, `tools/list` (pagination per page_size), `tools/call`, `notifications/cancelled` (observed; suppression only in opt-in bounded mode). `logging/setLevel` -> `-32601`. No `listChanged`/`resources`/`prompts`/`tasks`/`experimental`. |
| `logging: true` | exactly `{"tools":{},"logging":{}}` (no sub-members) | Above plus `logging/setLevel` request and outbound `notifications/message` from handler context per level filtering. Same protocol version `2025-11-25` (D-12 single-version negotiation unchanged). |

`protocolVersion` stays always `"2025-11-25"`; client capabilities are
stored as owned data and never infer support from unknown keys. Handler
context/progress/content/pagination/bounded execution do not add
capabilities beyond the existing `tools` advertisement.

## Error mappings

| Condition | Wire / outcome | Handler invoked? | Notes / migration |
| --- | --- | --- | --- |
| Invalid/non-string/`null`/empty/forged/mismatched/out-of-range `tools/list` cursor | JSON-RPC `-32602`, exact ID, no `data` | 0 | `null`/non-string already M1 params invalid; other invalid cursors are the documented behavior change from v0.1.x ignored cursors. Direct `ToolRegistry#list_result` raises `InvalidCursorError`. |
| Valid page / final page | `result` validated `ListToolsResult`; `nextCursor` only when later tools exist | 0 | Per-page ≤1 MiB; deterministic insertion order. |
| Content block invalid shape / unknown type / unsupported member / text or embedded resource both/neither / invalid base64 / over-bound content | Sanitized JSON-RPC `-32603` (`Internal error`), exact ID, no `data` | 1 (returned invalid result) | Existing D-8/P-3 channel; never serialize invalid/partial result; original ID preserved on output-bound replacement. |
| Valid `text`/`image`/`audio`/`resource_link`/`resource` result | `result` validated `CallToolResult` | 1 | Text wire unchanged; structuredContent/outputSchema/isError rules unchanged. |
| Handler raises `StandardError` (including unrescued `ArgumentError` from invalid context emission) | In-band `result`: `isError: true`, text `Tool execution failed`, exact ID | 1 | D-7/P-5 sanitized; no exception/context internals on wire; invalid emission wrote nothing before raise. |
| `context.progress` invalid value/total/message or non-increasing value; `context.log` invalid level/logger/data/over-bound | `ArgumentError` raised before any write (if uncaught, maps as handler raise above) | 1 | No partial/oversize notification; monotonic state unchanged on rejected progress. |
| Progress/log emission when token absent / logging disabled / below threshold / context closed | No wire output; method returns `false` | 1 | Not an error. |
| Writer/transport failure during progress/log emission or terminal write | Fatal connection close, `serve_stdio` returns `1`, no retry/second reply | n/a | Overrides in-band handler mapping; no partial retry; diagnostics stderr only. |
| Configured deadline expired after pre-handler validation succeeded, before handler invocation or before terminal commit (and no cancellation suppress) | In-band `result`: `isError: true`, content `[{"type":"text","text":"Tool execution deadline exceeded"}]`, exact ID, no `structuredContent`/`_meta` | 0 (pre-invoke) or 1 (post-invoke) | Fixed sanitized text `Protocol::Boundary::DEADLINE_ERROR_TEXT`; no preemption claim; cancellation suppression takes precedence; pre-handler protocol/validation errors (`-32602`/`-32603`/in-band argument error) keep their channels and are never replaced by deadline. |
| Matching cancellation observed before terminal commit (`:bounded` only) | No reply for that request (silence for the request), state released once | n/a | Spec cancellation suppression; progress/log already committed stand; no duplicate reply. `:sync` mode reply stands due observation limit. |
| Second `tools/call` while handler slot active (`:bounded`) | JSON-RPC `-32600`, exact ID, no `data` | 0 | Bounded execution limit; active work unchanged; no handler backlog; duplicate pending/active ID same `-32600`. |
| `logging/setLevel` disabled server | JSON-RPC `-32601`, exact ID | 0 | Same unknown method as v0.1.x; capability absent. |
| `logging/setLevel` enabled, malformed/missing/wrong-type/unknown level/extra member | JSON-RPC `-32602`, exact ID, no `data` | 0 | Level unchanged. |
| `logging/setLevel` enabled valid level | `result: {}` exact ID | 0 | Updates only current connection level. |
| `initialize` duplicate / lifecycle / params / unknown method / notification / inbound response / schema-invalid arguments / unknown tool | Unchanged frozen M1/M2 mappings (including `pc-req-dup-init`, D-1/D-2/D-3/D-4/D-11, P-1..P-9) | unchanged | No v0.2 change to error codes/messages/data policy. |

## Bounds and limits summary

| Area | Bound |
| --- | --- |
| Transport input | `MAX_FRAME_BYTES = 1_048_576`, `READ_CHUNK_BYTES = 4_096`; strict LF/UTF-8; no unbounded input queue. |
| Transport output | `MAX_OUTPUT_BYTES = 8_388_608` per complete envelope + LF; no partial-write retry; over-bound reply replaced by sanitized `-32603` original ID. |
| Codec/schema | Existing M1/C bounds unchanged: codec depth 100/1,000,000 values; schema declaration depth 64/10,000 subschemas/JSON depth 256/100,000 values; instance depth 100/work 5,000/errors 100; M1 keyword subset unchanged. |
| Registry/list | `MAX_TOOLS = 256`, `MAX_LIST_BYTES = 1_048_576`; `page_size 1..256`; cursor String ≤256 bytes; per-page ≤1 MiB. |
| Content | `MAX_CONTENT_BLOCKS = 256`; block ≤1,048,576 compact UTF-8 JSON bytes; content array ≤4,194,304 compact UTF-8 JSON bytes; whole reply ≤8 MiB output bound. |
| Handler context/deadline | Lazy deadline timestamp; no timer/preemption thread; `handler_deadline` positive finite seconds; monotonic clock. |
| Bounded execution | `MAX_HANDLER_SLOTS = 1`; `MAX_ACTIVE_REQUESTS = 2` (one handler + at most one reader-processed control); no pending handler queue; `MAX_OUTBOUND_QUEUE = 64`; ≤1 reader + 1 writer + 1 handler worker per connection; all joined/cleaned before return. |
| Request IDs | Exact type-sensitive echo; `MAX_ID_BYTES = 1_048_576` direct seam; bounded outstanding only; no lifetime completed-ID history. |
| Logging | Levels 8 RFC 5424; per-connection threshold; output bound; no persistence/history. |

## Unsupported features and limits

- Protocol scope remains **MCP 2025-11-25 over stdio tools server
  only**. No HTTP/SSE/OAuth, MCP client, resources/prompts/sampling/
  roots/elicitation/completions/tasks, batching, dynamic tool
  registration/list-change notifications, legacy server-to-client
  requests, or 2026-07-28 lifecycle/MRTR/subscriptions/caching/
  per-request metadata/logLevel. Forward references are spec context
  only; revisions never mix.
- `:sync` remains the default and keeps the documented v0.1.x limits:
  no prompt ping/EOF/cancellation observation while a handler runs, no
  concurrent handler admission, no concurrent request mutator. Progress/
  log emission and deadline terminal checks are additive inline; no
  preemption.
- `:bounded` is opt-in and bounded: one handler slot, second
  `tools/call` rejected `-32600` (no queueing), cooperative cancellation
  and deadlines never force a blocked handler to return, EOF/fatal close
  waits cooperatively for handler return (a non-cooperative blocked
  handler can delay shutdown), and bounded queues apply backpressure
  rather than unbounded buffering or silent drops. **Required native
  target probe battery (macOS 15 arm64 and Ubuntu 24.04 x86-64) is a
  prerequisite for #118 concurrency product code**; if pinned Spinel
  cannot support a required shape, implementation stops for Maintainer
  Decision (defer/narrow/separately approved component), never a
  CRuby-only fallback.
- No cancellation of `initialize`; cancellation of unknown/stale/
  malformed/duplicate/type-mismatched notifications silent; no reply
  after cancellation suppression; no lifetime completed-ID detection/
  replay protection.
- Content: five 2025-11-25 content types only; no image/audio decoding,
  MIME sniffing, base64 decode, URI validation/resolution/fetch,
  resource read endpoint, or arbitrary-JSON `structuredContent` widening
  (object remains required); invalid/unknown/over-bound fail `-32603`.
  `resource_link`/embedded `resource` accepted without `resources`
  capability (explicit SHOULD deviation above).
- Schema: M1/M1-H bounded subset unchanged in v0.2.0 implementation
  scope; ADR 0011 `pattern`/`patternProperties` stay NO-GO/unsupported;
  `format` remains annotation-only if/when ADR 0011 follow-up is
  approved; format assertion, `$vocabulary`, remote/file `$ref`,
  `$id`/anchors/dynamic refs, `unevaluated*`, `contentSchema` and other
  dialects remain unsupported. No regexp/format engine or external
  dependencies.
- Logging: legacy 2025-11-25 utility only; disabled by default; no
  automatic secret redaction, no log persistence, no modern per-request
  level; consumer owns secret-safe data and stderr diagnostics.
- Cursor: opaque; client must not parse; invalid cursors rejected;
  no pagination for resources/prompts (future v0.3.0), no client page
  iteration loop (v0.4.0), no caching hints (v0.5.0).
- Static structure: no `eval`, `method_missing` dispatch, runtime code
  generation, dynamic require/`autoload`/`const_get`, reflection-driven
  handler lookup, engine branch or new runtime dependency (stdlib `json`
  only). Native target support claims unchanged until implementation
  issues verify both required targets; CRuby pass never implies native.

## Compatibility and migration notes

Existing v0.1.x callers using `require "aot_mcp"`,
`AotMCP::Server.new(server_info:, instructions:)`,
`call(arguments)` handlers, text content results, no-arg
`ToolRegistry#list_result`, `ToolDispatch`, `Transport::Stdio`,
`Session::*`, `Protocol::*` and `Schema::*` documented entries remain
valid with their frozen behavior, subject to the explicit behavior
changes below. Release-note/CHANGELOG draft entries to carry into
v0.2.0 (#120):

1. **Additive API (no migration required):** optional `HandlerContext`
   second handler argument for context-aware handlers; optional
   `Server.new` keywords (`page_size`, `logging`, `execution`,
   `handler_deadline`); optional `ToolRegistry#list_result` keywords and
   `InvalidCursorError`; new content value classes/validators/builders;
   additive payload builder keywords/constants; optional Lifecycle
   logging configuration/methods; `Boundary::Surface`/`ToolDispatch`
   optional keywords/constants. Existing calls/defaults are unchanged.
2. **New result content types (compatible extension):** clients must
   handle/validate the five MCP content block types; existing
   text-only clients see unchanged text output; previously rejected
   image/audio/resource_link/resource handler results become valid when
   shaped/bounded correctly. `structuredContent`/outputSchema behavior
   unchanged.
3. **`tools/list` cursor behavior change (release-note migration):**
   v0.1.x ignored any string cursor; v0.2.0 rejects invalid/empty/
   foreign/forged cursors `-32602`. Omit `cursor` for first page; replay
   only server-issued cursors; default `page_size: 256` returns one full
   page without `nextCursor` for all legal registries, preserving
   single-page clients. To enable paging configure `page_size < 256`.
4. **Logging opt-in capability change (release-note migration):** only
   `Server.new(logging: true)` changes initialize capabilities to
   `{"tools":{},"logging":{}}` and enables `logging/setLevel` +
   `notifications/message`; default capabilities stay exactly
   `{"tools":{}}` and `logging/setLevel` stays `-32601`. Per-connection
   level defaults to `"info"` and resets on close/new connection.
5. **Cooperative deadline (opt-in):** only `handler_deadline:` non-nil
   introduces deadline outcome; default `nil` preserves no-deadline
   behavior. When enabled, expiry before terminal commit returns the
   fixed in-band `isError` result text `Tool execution deadline
   exceeded`; no preemption.
6. **Bounded execution mode (opt-in behavior change, release-note
   migration):** only `execution: :bounded` enables reader/writer/
   one-handler-slot concurrency, prompt control/ping while work runs,
   cancellation observation/suppression and EOF-during-work cooperative
   cleanup. Default `:sync` keeps v0.1.x timing and limits. Under
   `:bounded`, a second concurrent `tools/call` is rejected `-32600`,
   cancellation observed before terminal commit suppresses that reply,
   and a blocked handler can delay cooperative close.
7. **Schema subset:** no keyword addition in #115–#119; ADR 0011
   follow-up remains separately gated/dispositioned at #120. Existing
   unsupported keywords continue explicit rejection.
8. **No runtime/platform/release change:** no new dependency; support
   matrix unchanged (CRuby 3.4.13/4.0.10/4.1.0 + 4.1.0 frozen oracle;
   pinned Spinel native macOS 15 arm64 + Ubuntu 24.04 x86-64 when
   product implementation lands). No v0.1.0/v0.1.1 artifact or
   historical record changes; final api-reference reconciliation and
   @120 freeze/evidence remain with #120. This ADR is proposed for
   maintainer approval via the #114 PR; no tag/release/publication is
   authorized.

## Specification references

- MCP 2025-11-25 (spec pin `f440e1ea5997b8d47a736435652f99ccb7b5eeed`,
  see [pins/toolchain.json](../pins/toolchain.json)):
  `basic/lifecycle.mdx`, `basic/index.mdx` (`_meta`/progressToken),
  `basic/utilities/progress.mdx`, `basic/utilities/cancellation.mdx`,
  `basic/utilities/ping.mdx`, `basic/transports.mdx`,
  `server/tools.mdx` (content types, annotations, structured content,
  output schema, error handling), `server/resources.mdx` (resource
  contents/annotations/resource links/embedded resources),
  `server/utilities/pagination.mdx`,
  `server/utilities/logging.mdx` (`logging/setLevel`,
  `notifications/message`, RFC 5424 levels),
  `schema/2025-11-25/schema.ts` (`ListToolsRequest`/`Result`/`Cursor`,
  `ContentBlock` union, `TextContent`, `ImageContent`, `AudioContent`,
  `ResourceLink`, `EmbeddedResource`, `TextResourceContents`,
  `BlobResourceContents`, `Annotations`, `ProgressNotification`,
  `CancelledNotification`, `SetLevelRequest`, `LoggingMessageNotification`,
  `LoggingLevel`).
- MCP 2026-07-28 (tag `2026-07-28`): `basic/patterns/progress.mdx`,
  `basic/patterns/cancellation.mdx`, `basic/patterns/logging.mdx`
  (deprecated logging/per-request logLevel), `basic/index.mdx`
  (`_meta`/resultType), `basic/versioning.mdx`,
  `server/utilities/pagination.mdx`/caching — forward-compatibility
  boundaries only; no modern revision implementation in v0.2.0.
- Project: [api-reference.md](../api-reference.md),
  [ADR 0006](0006-v0x-public-consumer-api-freeze.md),
  [protocol-core.md](../protocol-core.md),
  [protocol-boundary.md](../protocol-boundary.md),
  [server-contract.md](../server-contract.md),
  [server-composition.md](../server-composition.md),
  [session-request-accounting.md](../session-request-accounting.md),
  [post-v010-architecture-impact.md](../post-v010-architecture-impact.md),
  [post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md),
  [ADR 0009](0009-execution-model-and-concurrency.md),
  [ADR 0010](0010-transport-and-client-server-boundary.md),
  [ADR 0011](0011-schema-subset-expansion-feasibility.md).

## Required tests and evidence per feature

Every product implementation issue (#115–#119) must provide authored
plain-Ruby happy/error/boundary tests (`test/*.rb` Spinel-compatible;
CRuby-only harness code under `test/cruby_only/`), CRuby 3.4.13/4.0.10/
4.1.0 checks, the separate 4.1.0 `--enable-frozen-string-literal`
product oracle (4.0.10 comparison where the existing contract asks),
pinned Spinel native product tests on **both** required targets (macOS 15
arm64 and Ubuntu 24.04 x86-64) with honest per-platform statuses, real
client harness checks where wire changes (pinned ruby-sdk `87cb94cc` in
legacy mode and MCP Inspector 2.13.0 where harness covers it), wire
parity via JSON (never `Hash#inspect`), docs/API/limits updates and a
`docs/results/` record with exact source revision/commands/statuses.
A CRuby pass never implies a native pass; if pinned Spinel cannot
support a required shape, stop for Maintainer Decision (never silent
CRuby-only).

| Issue / feature | Specification references | Required tests / evidence | Limits / carried gate |
| --- | --- | --- | --- |
| #115 `tools/list` pagination | 2025-11-25 pagination/tools; schema `Cursor`/`ListToolsRequest`/`ListToolsResult`; 2026-07-28 pagination/caching forward only | Page boundaries (page_size 1, exact one page, last partial), cursor round-trip/opaque string, invalid/forged/foreign/empty cursor `-32602`, `null`/non-string `-32602`, empty registry, deterministic order, >page-size enumeration no gaps/duplicates, repeated cursor idempotence, total/page byte bounds, over-limit failure/recovery, no handler invocation; exact JSON envelope/id echo; pinned ruby-sdk client page iteration over stdio against >page_size tools (or authored wire driver with recorded client limitation); CRuby/native parity all oracles; result doc + API/docs/compatibility notes | Default `page_size 256` single page; invalid-cursor migration behavior; no resources/prompts/client loop/caching/list_changed |
| #116 content blocks | 2025-11-25 tools/resources/schema content unions; 2026-07-28 structuredContent widening forward only | Each of five types valid/invalid; mixed arrays; empty content; annotations audience/priority/lastModified bounds; `_meta` string-keyed objects; embedded text/blob; base64 syntax/padding/size; resource link name/uri/size/icons; unknown extra members/type rejection; `structuredContent`/outputSchema/isError unchanged; frozen/isolation; boundary/wire `-32603` for invalid handler result, output-bound replacement original ID, no partial output, recovery; pinned ruby-sdk/Inspector parsing or authored wire driver with recorded client check; CRuby/native parity all oracles; result doc + capability/resource policy docs | Bounds 256 blocks/1 MiB block/4 MiB content/8 MiB reply; no decode/MIME sniffing/resource endpoints; resources SHOULD deviation recorded |
| #117 progress + handler notification context | 2025-11-25 progress/cancellation/ping/lifecycle/`_meta`; schema `ProgressNotification`, progressToken D-14; 2026-07-28 progress forward only | String/integer tokens (0, negative, large, empty), no-token request, monotonic increase enforcement, non-increasing/invalid value errors, optional total/message, notification ordering before reply, handler raise after progress, cleanup/close, token reuse/collision, output-bound/oversize behavior; exact notification JSON shape/no id/token echo/no reply/stdout purity/recovery; pinned ruby-sdk/Inspector observation if exposed else authored wire client + recorded client limitation; CRuby/native parity all oracles; result doc + API/behavior/limits docs | Active token only; no progress for no-token; queue/output bounds; context emission fatal write failure behavior |
| #118 cancellation/deadline/interleaved input | 2025-11-25 cancellation/ping/progress/lifecycle/stdio; schema `CancelledNotification`; 2026-07-28 cancellation/progress/stdio forward only | `:sync` regression vs v0.1.x; `:bounded` cancellation before/during/after completion, exact string/integer IDs, type mismatch, unknown/completed, duplicate, malformed payload, initialize cancellation, cancellation + progress, cancellation + handler raise, suppression/race at terminal commit, deadline expiry/pre-invoke/post-invoke/cooperative query, fixed deadline outcome/precedence, ping during blocked handler, EOF during handler, broken pipe, concurrent `tools/list`/`ping`/control vs second `tools/call` rejection, queue backpressure/full, deterministic synchronization (no flaky sleeps), cleanup/no duplicate/post-completion output/state release, wire envelopes/id echo/silence/stdout purity/oversize replacement; pinned ruby-sdk cancellation path where supported else authored wire driver; native tests both targets with blocking handlers repeated race stability/no hangs; result doc with timing/bounds/memory/interop and API/limits docs | **#111 required-target native probe battery (macOS 15 arm64 + Ubuntu 24.04 x86-64) must run first**; cooperative only/no preemption; one handler slot; second handler request `-32600`; blocked handler delays close; no S2C/modern/HTTP |
| #119 2025-11-25 logging | 2025-11-25 logging/lifecycle/transports; schema `SetLevelRequest`/`LoggingMessageNotification`/`LoggingLevel`; 2026-07-28 deprecated logging forward only | Capability on/off per contract (`{"tools":{}}` vs `{"tools":{},"logging":{}}`), `logging/setLevel` disabled `-32601`, all 8 levels accepted, invalid/unknown/non-string/missing/extra params `-32602` exact ID/no state change, setLevel before/after initialize, default `"info"` + all filtering boundaries, notification shape level/logger/data, invalid/unsupported/oversize data, level reset across connections/close no emission after close, handler error path, ordering before reply, stdout purity/recovery; pinned ruby-sdk/Inspector log receipt where exposed else authored wire driver + recorded limitation; CRuby/native parity all oracles; result doc + capability/consumer-security/limits docs | Disabled default; per-connection only; no secret redaction/persistence/modern logLevel/OTel |
| #120 integration/API freeze gate | All above plus ADR 0006/0012, M3 distribution contract, roadmap | Full CRuby 3.4.13/4.0.10/4.1.0 + 4.1.0 frozen oracle; pinned native product tests both targets; wire parity; pinned ruby-sdk + Inspector gates; fresh candidate distribution/clean-runtime/measurement from exact source; docs links; confirm #113 outcome deferred/implemented; result doc + maintainer disposition request | No tag/release/publication/v0.1.x artifact/pin change; no v0.3+/modern/HTTP/client/resource/prompt/task |

## Alternatives and maintainer disposition

| Decision | Chosen contract | Explicit alternative / note |
| --- | --- | --- |
| Default execution mode | Preserve `:sync` default; `:bounded` opt-in (per ADR 0009 default preservation). | Alternative: make `:bounded` default in v0.2.0. Rejected here because it changes v0.1.x observable ping/cancellation/EOF timing for existing callers and needs a separate reviewed breaking decision/migration; if maintainers prefer default concurrency, it must be approved explicitly before #118. |
| Handler context delivery | Additive second positional signature `call(arguments, context)` (arity exactly 2); legacy `call(arguments)` unchanged. | Alternative: optional keyword parameter or always passing context to all handlers. Rejected because optional/variadic signatures currently accepted as legacy would change meaning/break existing handlers; keyword delivery complicates static signature checks/Spinel parity. Explicit 2-positional signature is opt-in and unambiguous. |
| Pagination default/behavior | `page_size: 256` default preserves single-page output; invalid cursors now `-32602` (migration notes). | Alternative: keep v0.1.x tolerance of arbitrary string cursors (invalid cursor returns full page/ignored) for maximum compatibility but violates spec SHOULD reject invalid cursors/#115 expected `-32602` tests. Chosen rejection with explicit migration entry; alternative is retain tolerance if maintainers reject the behavior change. |
| Deadline outcome | In-band fixed `isError: true` text `Tool execution deadline exceeded`; handler cooperative; no preemption. | Alternative: JSON-RPC `-32603` error or suppress reply. Suppression risks hanging client with no timeout contract; `-32603` conflates server internal error with tool execution limit. Chosen fixed in-band tool-error channel; alternative is an error code/message if maintainers require. No timer/preemptive killing considered due #111 cleanup/Spinel hazards. |
| Logging default/enablement | `logging: false` default (capabilities same), opt-in `logging: true` adds capability; default level `"info"` per connection. | Alternative: always advertise logging/capability or require setLevel before any emission. Rejected because it breaks v0.1.x capability map/default; before-setLevel "no emission" alternative is stricter but less useful; chosen `"info"` reset per connection and documented; maintainers may require no emission until setLevel if preferred (would need test/documentation update). |
| Content bounds | 256 blocks, 1 MiB/block, 4 MiB content array, existing 8 MiB reply cap. | Alternatives: only 8 MiB total with no content sub-bounds (weaker early fail-closed/memory bound) or larger per-block; chosen explicit bounded values with fail-closed `-32603`. |
| Schema expansion in v0.2.0 | Existing v0.1/M1 keyword subset unchanged; ADR 0011 decided separately, `pattern`/`patternProperties` NO-GO, format annotation-only if approved. | Alternative: implement ADR 0011 bounded expansion inside #120/v0.2.0. Not authorized by #114 dependency; requires maintainer acceptance of ADR 0011 and follow-up implementation issues + native evidence, or explicit deferral at #120. |

## Implementation and integration reconciliation (issue #120)

Issue #120 reconciles this contract with the implemented and merged
#115–#119 code/tests/docs:

- The authoritative public surface in
  [api-reference.md](../api-reference.md) now documents the exact final
  additive v0.2.0 entries (`Server.new` options `page_size`, `logging`,
  `execution`, `handler_deadline`; `HandlerContext` `request_id`,
  `progress_token`, `cancelled?`, `deadline_at`, `deadline_exceeded?`,
  `progress`, `log`; `ToolRegistry#list_result(cursor:, page_size:)` and
  `InvalidCursorError`; `ToolDispatch`/`Boundary::Surface`/`Lifecycle`
  logging/page-size options and `Boundary::DEADLINE_ERROR_TEXT`;
  `Payload` content/logging/progress value classes, constants,
  validators/builders and additive builder keywords; opt-in logging
  capability/`logging/setLevel`/`notifications/message`; cooperative
  cancellation/deadline and opt-in bounded execution; five content block
  types/bounds) plus the migration notes (invalid cursor rejection,
  tightened oversized-text content bounds, opt-in logging/deadline/
  bounded behavior). No v0.1.x frozen entry is removed or renamed.
- Issue #119 logging is integrated with the #118 opt-in bounded
  execution mode (`HandlerContext#log` uses the bounded single-writer
  queue/ack path and honors cancellation/terminal-close suppression;
  `logging/setLevel` is served through the per-connection lifecycle in
  both `:sync` and `:bounded` modes), and bounded-mode logging coverage
  was added to the product tests in #120.
- **#113 disposition:** the v0.2.0 schema keyword subset remains the
  v0.1/M1 bounded 2020-12 subset; ADR 0011 bounded non-regexp expansion
  is **not implemented in v0.2.0** and is explicitly deferred for
  maintainer acceptance/follow-up issues. `pattern`/
  `patternProperties` remain NO-GO/Unsupported; `format` assertion,
  remote/file `$ref`, `$id`/anchors/dynamic refs, `$vocabulary`,
  `unevaluated*`, `contentSchema` and other dialects remain explicitly
  unsupported. No schema keyword was silently added.
- The accepted pinned Spinel MT runtime/JSON variant
  (`libspinel_rt_mt.a` + `sp_json_mt.o`, same source/license/notice
  obligations) is recorded in
  [embedded-component-inventory.md](../embedded-component-inventory.md)
  with matching notice digests; fresh candidate inventory evidence is in
  the [v0.2.0 integration result](../results/2027-01-01-v020-j-integration.md).
- Release-note/CHANGELOG migration draft is
  [release-notes/v0.2.0.md](../release-notes/v0.2.0.md) and the
  CHANGELOG v0.2.0 draft section, preserving v0.1.0/v0.1.1 material.
  ADR 0006 and ADR 0011 carry the matching review/deferral records.
- No tag, GitHub Release, RubyGems/npm publication, repository
  visibility change, toolchain pin change, v0.1.x artifact change or
  v0.3+/modern/HTTP/OAuth/client/resources/prompts/task feature is
  included. Maintainer disposition/sign-off remains open; this record
  does not self-approve the contract or authorize release.

## Review and approval record

- Independent manifest-contract review: pi reviewer (`packet-only`,
  separate no-session process) reviewed the `origin/main...HEAD`
  packet with the impact manifest and ADR 0009/0010/0011 context on
  2027-01-01; result: **no findings** (no CRITICAL/CONSIDER/MINOR
  FIND-NNN). Its three context requests were checked against the
  repository: (1) the pinned SDK reference is commit `87cb94cc`
  (v1.13.1) per `docs/pins/toolchain.json`, while the gap-analysis
  v1.15.0 note is broader behavior research — no contradiction with
  the pinned interop harness; (2) existing `Session::Lifecycle`
  admission serves `tools/list`/`tools/call` in every open state, so
  admitting `logging/setLevel` in fresh/initialize_accepted/ready when
  enabled is consistent; (3) existing `Payload.build_initialize_result`,
  `Icon`, `ToolRegistry::Error`, `Boundary::Handler#invoke` and
  detached direct-dispatch context behavior match the additive/
  unchanged table in this ADR and `api-reference.md`. No product code
  was changed by the review.
- Findings ledger: empty (no findings from the independent pi review);
  no provider_refused/outage was encountered for that independent
  review. External shadow-review advisory findings posted on the PR
  are dispositioned in the tracked
  [review disposition log](../results/2027-01-01-v020-c-public-api-contract/review-disposition.log)
  and result record; fixed findings are rechecked on the next head.
- Maintainer review/approval: this ADR is the #114 deliverable and
  requires maintainer review/approval of the PR (and ADR 0006 change
  review) before implementation issues #115–#119 treat it as accepted.
  No maintainer approval was claimed before PR review/merge; the review
  disposition and check evidence are in the
  [result record](../results/2027-01-01-v020-c-public-api-contract.md).

## v0.2.0 maintainer approval record (2027-01-02)

A new maintainer approval record (issue #120 2027-01-02 comment; release
tracking issue #154) approves, as product-specification decisions:

1. this ADR 0012 v0.2.0 Public API, protocol and compatibility contract
   together with the implemented/verified additive surface and migration
   notes (#114–#120, reconciled in
   [api-reference.md](../api-reference.md) and the
   [#120 integration result](../results/2027-01-01-v020-j-integration.md));
2. the explicit #113 / ADR 0011 deferral: bounded non-regexp JSON Schema
   expansion is not implemented in v0.2.0 and is deferred beyond v0.2.0
   to v0.3.0 or later, with `pattern`/`patternProperties` NO-GO
   maintained and the bounded M1/v0.1 subset unchanged;
3. the documented remaining limitations (default synchronous execution,
   opt-in bounded execution, cooperative cancellation and deadline
   semantics, no forced handler interruption, explicit protocol/content
   bounds, Resources/Prompts/Completion not implemented, and MCP
   2025-11-25 stdio tools server scope).

This approval covers the product specification only. It is not approval
of a release candidate, tag, GitHub Release, RubyGems publication or any
Gate 1/Gate 2 action, and it does not rewrite historical verification or
review records. The v0.2.0 release preparation (issue #154) sets the
version constant and release metadata only; product behavior remains as
reconciled by #120.
