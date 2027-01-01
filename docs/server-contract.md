# M2 stdio server and session contract

Status: **Accepted for M2 implementation**, 2026-12-21 ([issue #40](https://github.com/ttbc-dev/aot_mcp/issues/40), PR [#50](https://github.com/ttbc-dev/aot_mcp/pull/50), merged at `0b20257`).
Issue #40 was closed on 2026-12-21 after the independent `pr-review-v2 quick`
review pass on PR #50 (7 findings fixed at `ded0708` and their threads
resolved). The decisions below describe observable behavior for the M2
product server; the remaining open gates in the table below still require
explicit disposition before M2 sign-off. The API is provisional until M4.

## Basis and prerequisites

The reviewed source is M1-H candidate
`373bdcd0c7dcb6c514d98d5b9d7a2cb03b263bbc` (PR [#48](https://github.com/ttbc-dev/aot_mcp/pull/48),
base `665d7d4e034e5f76d6215abdcb97c1377723e505`).
Evidence was refreshed at `7c4678923b4b7bc173d86e1d54e0bb79aaf0b0c8`;
`lib/` and `test/` are identical between the two revisions.
Issues #23–#29 and #31 are closed. #30 was open at this snapshot and
closed on 2026-12-21.
The final acceptance record must cite the merged source and the evidence
for that source, or an explicit maintainer-approved scoped condition.
Verification and review disposition are recorded in [M2-A results](results/2026-12-21-m2-a-contract.md).

| Evidence | Status at the reviewed revision | Consequence |
| --- | --- | --- |
| [M1-H integration report](results/2026-12-21-m1-h-integration.md) | CRuby 3.4.13 and 4.0.10 PASS in the report. Final-head scaffold CI passes on both series and both platforms. | Carry the actual core interfaces and wire policies forward. |
| M1 native product tests | Both platforms PASS at `0ce24e4b72a85b6b1793917f7d8ed76cf6534c94` ([run 50693253088](https://github.com/ttbc-dev/aot_mcp/actions/runs/50693253088)). `lib/` and `test/` changed at `373bdcd`; final-source [run 50695495196](https://github.com/ttbc-dev/aot_mcp/actions/runs/50695495196) records 10/10 native product tests PASS on both platforms, harvested at `7c46789` with per-platform provenance in the M1-H report. | M1 gate awaited #30 closure or explicit hand-off; #30 closed on 2026-12-21. No native M2 results inferred. |
| CRuby frozen-string-literal oracle | PASS in the M1-H report. #30 must confirm the local oracle provenance at final approval. | Separate from the two compatibility checks. |
| External schema oracle | NOT RUN (optional harness dependency absent). | Authored M1 cases govern; no external-oracle claim. |
| [M0-C framing](results/2026-12-14-stdio-transport.md) (#4) | 16/16 on CRuby and historical native pin. | Case seeds for #45. |
| [M0-D registration](results/2026-12-14-static-dispatch.md) (#5) | 28/28 on both runtimes. | Case seeds for #43/#44. |
| [M0-E slice](results/2026-12-15-vertical-slice.md) (#6) | 24/24 wire and 8/8 SDK checks on both runtimes. | Case seeds for #46/#47; pre-initialize list and second initialize policy observed. |

The authorities are [ADR 0002](decisions/0002-protocol-revision-2025-11-25.md),
[ADR 0003](decisions/0003-spinel-candidate-pin.md),
[ADR 0004](decisions/0004-runtime-compatibility-and-oracles.md),
[ADR 0005](decisions/0005-m0-verdict-conditional-go.md), and
[pins/toolchain.json](pins/toolchain.json). The protocol is MCP
2025-11-25 at `f440e1ea5997b8d47a736435652f99ccb7b5eeed`.
The reference client is the Ruby SDK at
`87cb94cc67996bfe15186984e58a128848b20f11` in legacy mode.
M0 uses the historical `355f03cb` compiler and CRuby 3.3.6.
M2 uses Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`
(R01 fixed by #14), CRuby 3.4.13 and 4.0.10, and the separate
4.0.10 frozen-string-literal oracle. Preserve ADR 0005's remaining
conditions for M2 consumer integration, M3 artifact verification, and M4
release. Preserve JSON wire serialization and original implementation.
M0 artifacts are evidence and authored case seeds. Product tests exercise
`lib/` on both runtimes.

## Composition and ownership

[Protocol core §10](protocol-core.md), [payloads](protocol-payloads.md),
and the [M1-H boundary](protocol-boundary.md) are binding inputs.
M2 adds state and I/O around existing outcomes.

| Owner | Existing interface or M2 responsibility |
| --- | --- |
| M1 codec/envelope | `Protocol::JSONCodec.decode` / `encode`, `Envelope.process(text)` / `classify(value)`, `Envelope::Request`, `Notification`, `InboundResponse`, `Invalid#reply`, `result_envelope`, `error_envelope`, `reply_json` |
| M1 payload/schema | `Payload.contract_for`, method-specific validators/builders, `Schema::Definition.declare_tool_root`, `Schema::Validator.validate_tool`; bounded typed outcomes |
| M1 composition | `Boundary.handle_text` / `handle_value` and the public classified-frame seam `Boundary.handle_classified(classified, surface)` ([#51](https://github.com/ttbc-dev/aot_mcp/issues/51)), returning `Reply#envelope`, `#json`, `#error?` or `Silence#reason`; `Surface.new(server_info:, tools:, handler:, instructions: nil)` and `Handler#invoke(name, arguments)`. |
| Lifecycle (#41) | Own state and validated client info, capabilities and negotiated version. Return admission/transition outcomes. |
| Request accounting (#42) | Own typed IDs, active work and tokens. Route validated notifications and consume responses. |
| Registry (#43) | Own startup declarations, handler instances and sealed lookup/list view. |
| Dispatch (#44) | Connect the registry adapter to M1-H mapping and validation, including v0.2.0 (#116) five-type content shape/bounds validation. |
| Transport (#45) | Own bounded byte framing, writes and connection errors. |
| Composition (#46) | Own one serving loop, outcome ordering, write/transition commit and cleanup. |

Process each complete text frame once with `Envelope.process`.
Handle `Invalid` before session admission, and route `InboundResponse`
and `Notification` independently from requests. For a request, apply
session admission and call the public classified-frame boundary seam
`Boundary.handle_classified(classified, surface)` (exposed by
[#51](https://github.com/ttbc-dev/aot_mcp/issues/51)) with the sealed
surface. Use existing payload validators when lifecycle or token state
needs typed params; do not dispatch until validation succeeds. Reuse
M1-H through the registry-backed `Boundary::Handler` adapter, which
chooses the statically registered handler. The boundary already validates
arguments and results and owns their error channels. The server loop
serializes replies through M1 and writes silence as zero bytes. No
second parser, duplicate schema evaluator or reflection dispatch.

## Lifecycle and method admission (#41)

The session begins `fresh`, enters `initialize_accepted` after a valid
initialize reply is successfully written and flushed, enters `ready`
after a valid `notifications/initialized`, and enters terminal `closed`
on connection termination. Receiving the notification is the event
between accepted and ready. There is no extra intermediate state.

| Input, after envelope and identity checks | Fresh | Initialize accepted | Ready | Closed |
| --- | --- | --- | --- | --- |
| Valid `initialize` request | Send result, then capture negotiated version and owned client info/capabilities; transition to accepted | `-32600`, unchanged | `-32600`, unchanged | No read or reply |
| Invalid initialize payload | `-32602`, unchanged | `-32600` duplicate, unchanged | `-32600` duplicate, unchanged | No read or reply |
| Valid `notifications/initialized` | Ignore, silent | Ready, silent | Ignore duplicate, silent | No read or reply |
| Invalid initialized payload | Ignore, silent | Ignore, silent | Ignore, silent | No read or reply |
| Valid `ping` | `{}`, unchanged | `{}`, unchanged | `{}`, unchanged | No read or reply |
| Valid `tools/list` or `tools/call` | Serve | Serve | Serve | No read or reply |
| Valid `logging/setLevel` when `logging: true` | `{}`, update connection level | `{}`, update connection level | `{}`, update connection level | No read or reply |
| `logging/setLevel` when `logging: false` (valid or invalid params) | `-32601` | `-32601` | `-32601` | No read or reply |
| Invalid `logging/setLevel` params when `logging: true` | `-32602`, level unchanged | `-32602`, level unchanged | `-32602`, level unchanged | No read or reply |
| Unknown request or notification-only method with ID | `-32601` | `-32601` | `-32601` | No read or reply |
| Valid-envelope unknown notification, id-less request method, inbound response (even malformed response-shaped) | Silent | Silent | Silent | No read or reply |
| EOF or fatal I/O | Closed | Closed | Closed | Closed |

All replies echo a readable valid request ID. Envelope errors take
precedence over duplicate initialize, identity and payload checks.
Duplicate initialize uses `-32600` with `Server already initialized`
(`pc-req-dup-init`); it cannot replace client info or capabilities.
A failed initialize, including invalid params, internal result failure or
write failure, never enters accepted. Write failure closes the session.
Malformed notification envelopes follow M1's error rule, while invalid
notification payloads stay silent (P-1). Close clears all session-owned
state and cannot reopen the connection.

Version negotiation returns `2025-11-25` for any valid offered version,
including unsupported version strings, per D-12. The client decides
whether to disconnect if it cannot use the selected revision.
The result advertises exactly `{"tools":{}}` by default, or exactly
`{"tools":{},"logging":{}}` when `Server.new(logging: true)` opts into
the 2025-11-25 logging utility (issue #119), plus server info and
optional instructions from the surface. Keep the validated client
capabilities as owned data and never infer feature support from an
unknown key. No logging sub-members, list-change, resources, prompts,
tasks or other capability is advertised in v0.2.0; `logging` is legacy
2025-11-25 only and 2026-07-28 per-request `_meta` logLevel is not
implemented.

Retain `pc-req-preinit`: serve list and call in both pre-ready states.
The pinned [lifecycle](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/f440e1ea5997b8d47a736435652f99ccb7b5eeed/docs/specification/2025-11-25/basic/lifecycle.mdx)
requires the client to initiate initialization and advises it to avoid
non-ping requests before the initialize response. It specifies no server
rejection for these requests. M0-E's `pre_init_serving` and M1-H's
stateless dispatch support this compatibility policy. Serving a tool
before readiness never advances session state or bypasses validation or
consumer authorization. M2 sends no server-initiated requests.

## Execution and request accounting (#42, #46; #79 amendment; #118 bounded mode)

Two execution modes share the same protocol core, lifecycle, tracker
identity rules, registry and dispatch validation:

- **`:sync` (default, v0.1.x-compatible):** a synchronous,
  single-reader, single-writer loop. Process one frame through
  validation, handler execution, reply serialization and flush before
  reading the next frame. No internal worker queue, background handler,
  server-initiated request, retry or automatic replay. Kernel pipe
  backpressure applies to pipelined input. One handler runs at a time.
  Cooperative deadline context queries and the terminal deadline gate
  work inline; client cancellation received during work stays unread
  until the reply is flushed and is stale/ignored, and EOF is not
  observed until the handler returns. The synchronous observation limit
  remains intentionally unchanged.
- **`:bounded` (opt-in, issue #118 / ADR 0012):** one reader consumes
  frames while one handler worker slot executes, one writer owns all
  stdout serialization/flush over a bounded `MAX_OUTBOUND_QUEUE = 64`
  complete-envelope queue, and at most two active requests
  (`MAX_ACTIVE_REQUESTS = 2`: one handler request plus at most one
  reader-processed non-handler control/lifecycle request) are tracked;
  `MAX_HANDLER_SLOTS = 1`, no pending handler queue, no per-request
  thread creation or worker pool. Non-handler control/lifecycle requests
  (`ping`, `initialize`, `tools/list`, and `logging/setLevel` when
  enabled) are answered through the reader/control path while work runs,
  subject to single-writer ordering, bounded queue backpressure, output
  readiness and Ruby/OS scheduling. A second concurrent `tools/call` is
  rejected `-32600` with the exact ID before any handler invocation
  without altering active work. All server-owned threads (writer and
  handler worker; the reader is the caller thread) are created per
  connection, joined and cleaned before `serve_stdio` returns, and never
  shared across connections. Cooperative cancellation, deadline,
  interleaved input, prompt control and EOF/fatal cleanup apply in this
  mode; a blocked handler is never preempted or killed and can delay
  cooperative close.

Bounded execution invariants:
`INV-EXEC-01` single writer (one complete M1 envelope + LF, max 8 MiB
output, no partial retry, fatal write closes status `1`),
`INV-EXEC-02` bounded input/output/queues/threads (input 1 MiB/4,096-byte
chunks, outbound queue 64, one handler slot, two active requests, no
pending handler queue/thread pool),
`INV-EXEC-03` request accounting (exact type-sensitive ID echo, owned
keys, duplicate pending/active `-32600` without mutation, bounded
outstanding state released exactly once, no lifetime completed-ID
history),
`INV-EXEC-04` dispatch/validation ordering (no handler invocation before
params/tool/schema validation; pinned channels unchanged; sanitized
`-32603` on unexpected failure),
`INV-EXEC-05` lifecycle commit (`initialize` enters
`initialize_accepted` only after reply written+flushed; failed write
never commits),
`INV-EXEC-06` notification ordering/silence (request-scoped progress/log
precede terminal reply; no notification after completion/close;
notifications silent),
`INV-EXEC-07` cooperative cancellation (non-preemptive flag observed at
safe points; bounded reader observes while work runs; suppression/race
resolved by terminal writer commit order; released once; no
`Timeout`/`Thread#kill` preemption),
`INV-EXEC-08` deadline (monotonic `CLOCK_MONOTONIC` timestamp;
cooperative query and terminal commit enforcement; fixed sanitized
outcome; blocked handler cannot be forced),
`INV-EXEC-09` EOF/close (bounded reader observes EOF; admits no new
work, clears pending/active/queued state, cooperatively cancels/joins
active work before return; no orphan threads/queues) and
`INV-EXEC-10` runtime parity (same source must compile/run on pinned
Spinel both required native targets and pass CRuby 3.4.13/4.0.10/4.1.0
plus the 4.1.0 frozen-string-literal oracle; a required native shape
failure stops for Maintainer Decision, never silent CRuby-only fallback).

### Identity and bounded outstanding accounting (#42, #79)

The session begins with no pending ID and no active record. Compare
string IDs by exact decoded string value and integer IDs by exact integer
value. `0`, `"0"`, negative integers, empty string and large integers
within the codec range are distinct as appropriate. Never coerce types or
use a floating-point representation. Keep an owned immutable key
independent of caller mutations. Same decoded strings with different JSON
escapes identify the same ID. Preserve the original decoded value in
replies.

| event | behavior |
| --- | --- |
| Classified request, ID already pending or active | `-32600`, exact ID, no handler invocation; existing pending/active record remains intact. |
| New classified request | Occupy the one bounded pending slot even if its method/payload is later rejected; a second pending request while the slot is occupied is rejected `-32600` without altering the first. Envelope-invalid frames retain M1 precedence and never create a record. |
| Request passes admission | Consume the pending ID and start one active record containing ID, method and optional valid progress token; token and ID checks are atomic. A second active record at the direct session boundary is rejected `-32600` without altering the first; a stale start for a different ID leaves the pending ID intact. |
| Request answered without active work | Consume its pending ID exactly once (lifecycle or pre-dispatch rejection) so it cannot start after its reply was written. |
| Reply, exception, cancellation outcome, or fatal write | Release the active record and token exactly once, including failures. |
| Close | Clear pending and active state and client state. A new connection starts empty. |

The synchronous tracker retains only outstanding state: at most one
pending ID (between record and its start/discard resolution) and at most
one active record; the bounded internal tracker retains one pending ID
and at most two active records (one handler plus at most one control)
with the same exact-ID, owned-copy, duplicate-pending/active `-32600`
and close rules. There is no session-lifetime history of completed IDs,
no cumulative request count or byte counter, and no session close driven
by cumulative completed work. A per-ID bound at the direct tracker seam
(1 MiB, matching the transport frame bound) rejects an over-bound ID
`-32600` with no id echoed and no state retained; over the wire an ID
larger than a frame is already rejected as an oversized frame. Frame and
result bounds are unchanged. Progress tokens are unique among active
requests: bounded concurrent requests that reuse an active token reject
`-32602` with the exact ID without replacing the existing token (exact
type-sensitive equality; reuse after completion starts a fresh sequence).

Completed-ID reuse is **not** detected. The pinned
[basic protocol](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/f440e1ea5997b8d47a736435652f99ccb7b5eeed/docs/specification/2025-11-25/basic/index.mdx)
binds non-reuse to the sender (pc-id-uniqueness, owner M2): a client MUST
NOT reuse an ID in a session, and a repeated completed ID is processed as
a fresh request with no lifetime detection or replay protection. Reuse is
not compliant and the server does not imply idempotence. This amends the
provisional #40/#42 completed-ID/history policy per the #79 maintainer
direction (2026-12-23).

### Cancellation, progress and ping

The pinned [cancellation](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/f440e1ea5997b8d47a736435652f99ccb7b5eeed/docs/specification/2025-11-25/basic/utilities/cancellation.mdx)
allows ignoring work that cannot be cancelled, but recommends stopping
cancellable work, freeing resources and suppressing its response.
Validate `notifications/cancelled` via `Payload.validate_cancelled_params`.
An absent request ID, unknown or completed ID, type mismatch, malformed
payload, duplicate cancellation, or cancellation of `initialize` is
silent and changes no state. Only an exact active non-initialize request
in the active record set matches; a duplicate cancellation does not
mutate state again, and no cancellation can release another record or
mutate duplicate/mismatched requests.

In `:sync` operation a cancellation received during work stays unread
until the reply has been flushed, at which point the ID is stale and the
notification is ignored; a direct session boundary still reports the
observation policy without interrupting work. In opt-in `:bounded` mode
the reader consumes `notifications/cancelled` while work runs, marks the
matching active request's `HandlerContext#cancelled?` true once
(cooperative, non-preemptive: the handler may stop/free resources/return
early/raise/ignore and is never interrupted by the server), and resolves
terminal suppression/race by single-writer commit order: cancellation
observed before terminal writer commit suppresses that request's terminal
reply (zero bytes, state released once; progress committed before
cancellation stands; an in-band handler return/error after cancellation
emits nothing), while cancellation observed after commit is stale and
the committed reply stands. The cancellation notification itself never
produces a reply. Connection EOF, fatal read/write failure or fatal
context-emission write failure while active also marks `cancelled?` true
and inert for cooperative cleanup and suppresses the terminal reply
because the connection is closing; that shutdown flag is not a client
cancellation event and emits no reply. No `Timeout`/`Thread#raise`/
`Thread#kill` product cancellation machinery is used.

`handler_deadline:` (positive finite Integer/Float seconds; default
`nil`) configures a per-`tools/call` cooperative deadline fixed as
`deadline_at = Process::CLOCK_MONOTONIC + seconds` when the active call
starts; non-handler requests and detached contexts have `deadline_at =
nil`. The handler polls `context.deadline_exceeded?`; no timer/preemption
thread exists. Pre-handler protocol/validation outcomes are never
replaced by deadline: invalid/unsupported params (`-32602`),
unknown/empty tool (`-32602`), task-augmented call (`-32602`),
schema-invalid arguments (in-band `isError` argument result), and
argument validation `BudgetExceeded`/`InvalidDefinition` (`-32603`) keep
their pinned channels. Only after params validation, tool lookup and
schema validation succeed does the deadline gate apply: if already
expired before a validated invocation would start, the handler is not
invoked and the fixed deadline outcome is committed; at terminal writer
commit, if not cancelled and the deadline expired before commit, any
handler-produced result/error is abandoned for the same fixed outcome
(if committed before expiry the result/error stands). The fixed outcome
is JSON-RPC `result` with `isError: true`, content
`[{"type":"text","text":"Tool execution deadline exceeded"}]` (constant
`Protocol::Boundary::DEADLINE_ERROR_TEXT`), exact request ID, no
`structuredContent`, no `_meta`, no `data`. Cancellation observed before
commit takes precedence over deadline. No preemption or forced
termination of a blocked handler is claimed.

The pinned [progress](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/f440e1ea5997b8d47a736435652f99ccb7b5eeed/docs/specification/2025-11-25/basic/utilities/progress.mdx)
permits withholding progress updates. Track a supplied valid token
with its active request, using the same type-sensitive equality as IDs.
A string or integer token must be unique among active requests; under
the one-active-request synchronous model a second active request,
including a token collision, is rejected `-32600` without replacing
another request's token and the distinct collision `-32602` path is
unreachable (recorded disposition carried to #118). Token reuse after
completion is permitted and starts a fresh monotonic sequence for the
new request. Other `_meta` fields remain uninterpreted.

Issues #117/#118 implement the additive handler context/progress
foundation over the single writer: a context-aware handler
(`call(arguments, context)`,
exact two required positional parameters) receives a per-request
`AotMCP::HandlerContext`; `context.progress(value, total: nil,
message: nil)` validates finite JSON number values, optional finite
`total >= value` and optional String `message`, enforces strictly
increasing values per active request (first accepted value
unconstrained), and emits one complete `notifications/progress`
envelope with no `id`, canonical params order and exact token echo
before the request's terminal reply. A request without a token emits
nothing and returns `false`; inactive/closed/retained/detached contexts
emit nothing and return `false` for valid arguments. Invalid or
non-finite or non-increasing arguments and over-bound (`> 8,388,608`
byte) notifications raise `ArgumentError` before any write without
advancing accepted progress; an uncaught `ArgumentError` follows the
D-7 sanitized in-band tool-error mapping. A writer/flush failure during
progress is fatal (`serve_stdio` returns `1`, no retry, no terminal
reply even if rescued). Notifications are silent and never trigger
handler re-entry; progress already committed before a handler raise,
invalid result or close stands, while active/token state is released
once and further retained-context emissions are suppressed. Inbound
`notifications/progress` remains silent regardless of shape at the
payload level; an ID-bearing `notifications/progress` method remains
unknown (`-32601`). Issue #118 implements `cancelled?`, `deadline_at`,
`deadline_exceeded?`, cooperative cancellation/deadline terminal
semantics and opt-in bounded execution as specified above; issue #119
implements the opt-in logging utility below; the default `:sync`
cancellation observation limit is unchanged.

### 2025-11-25 logging utility (issue #119 / ADR 0012)

`Server.new(logging: false)` is the default and preserves capabilities
exactly `{"tools":{}}` with `logging/setLevel` answered as an unknown
method `-32601` in every open state. `Server.new(logging: true)` opts in:
`Payload.contract_for("logging/setLevel")` is a known request method,
its params are the closed object `{"level":<one of
debug/info/notice/warning/error/critical/alert/emergency>}` with optional
object `_meta` and no other members, and it is served in fresh,
initialize_accepted and ready states via `Session::Lifecycle`. Valid
params return `{}` with the exact ID and update only the current
connection's level (initial `"info"`, reset on `close`/new connection;
`Lifecycle#set_log_level` accepts one of `Payload::LOGGING_LEVELS` and
raises `ArgumentError` without state change on invalid input); invalid
params return `-32602` with exact ID, no `data` and no state change.
Level changes are idempotent and affect later emissions on that
connection only. RFC 5424 severity order is `debug(0) < info(1) <
notice(2) < warning(3) < error(4) < critical(5) < alert(6) <
emergency(7)`.

A context-aware handler calls `context.log(level, data, logger: nil)`.
Arguments validate first (exact level String, nil/String logger, exact
JSON `data` within codec depth/value bounds and the output bound); invalid
or over-bound arguments raise `ArgumentError` before any write without
partial serialization. When logging is enabled, the context/connection is
active, and `severity(level) >= severity(current_level)` (equal emits), it
writes one complete `notifications/message` envelope with no `id`,
canonical params order `level[,logger],data` (no added `_meta`), and one
LF through the single writer, returning `true`; otherwise valid calls
return `false` and write nothing. Notifications are ordered before the
request's terminal reply and stop at terminal commit/close/handler return;
inbound `notifications/message` is silent, and an identity-bearing
`notifications/message` is `-32601`. Output is subject to the 8 MiB
envelope bound; a writer/flush failure is fatal (`serve_stdio` returns
`1`, no retry, no terminal reply even if rescued). Logging performs no
secret redaction or persistence and writes no diagnostics to stdout;
consumers must keep secrets out of `data`/`logger` and use stderr for
non-MCP diagnostics. No structured logging backend/OTel dependency or
modern per-request logLevel mapping is added.

The M1 discrepancy identified by #40 was corrected by
[#49](https://github.com/ttbc-dev/aot_mcp/issues/49):
`Payload.check_request_meta` now accepts only a string or integer
(including `0`, negative and large integers) and rejects fractional or
floating-point numbers, `null`, booleans, arrays and objects as
`InvalidParams` (`-32602` on requests, before dispatch and without an
active record; notification payload failures remain silent per P-1).
M2's token admission consumes that corrected M1 outcome; no server
module reinterprets the token type.

The pinned [ping](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/f440e1ea5997b8d47a736435652f99ccb7b5eeed/docs/specification/2025-11-25/basic/utilities/ping.mdx)
requires a prompt empty response. Opt-in `:bounded` execution (issue
#118, ADR 0009/0012) resolves the prompt ping/control path: a valid
`ping` (or other non-handler control/lifecycle request) received while a
handler runs is processed through the reader/control path and its reply
is enqueued/written without waiting for the handler to return, subject
to single-writer ordering, bounded output-queue backpressure, output
stream readiness and Ruby/OS scheduling; it does not disrupt the active
handler request/state. Default `:sync` retains the scoped v0.1.x limit:
ping/EOF/cancellation during long or blocked handler work are delayed or
unread until the handler returns, documented and measured by existing
#47 evidence, not silently upgraded. A quick-handler-only test cannot
close the bounded prompt-ping behavior; tests/interop for #118 cover a
blocked handler with prompt control/recovery on CRuby/native targets.

## Static registry and consumer boundary (#43, #44, #46)

Registration accepts a tool declaration and a statically constructed
handler instance with one fixed interface: legacy `call(arguments)` or
exact additive context-aware `call(arguments, context)` (issue #117). Validate
metadata and schemas using `Payload.validate_tool` and its M1 schema
validators. Reject duplicate or invalid names (M1 alphabet and 1–128
characters), unsupported capability/metadata/schema declarations and
invalid handlers before altering either registry index or order.
The registry owns a deep canonical copy of the declaration. Handler
instances are never serialized or exposed through list metadata.

Register before serving and seal once before accepting input. Repeated
seal is harmless. Post-seal registration raises a configuration error
and leaves the registry unchanged. Stable insertion order for list and
exact-name lookup (hit or miss). Returned list and lookup metadata are
immutable or isolated copies at every depth, including schemas, strings,
arrays, annotations and `_meta`. An invalid startup fails before any MCP
message is read or written. Maximum 256 tools and 1 MiB for the complete validated `tools/list`
result in compact serialized UTF-8, excluding the enclosing reply. Reject
a registration atomically if it would exceed either limit; recheck at seal. Bound server-info/instructions in
the initialize result to the same size. Preflight both result shapes
through M1's codec and validators before serving. No partial registration
or partial listing. A complete list fits the output limit with any
admissible request ID.

`tools/list` pagination is amended by v0.2.0 (issue #115,
[ADR 0012](decisions/0012-v020-public-api-protocol-contract.md) and
[api-reference.md](api-reference.md)), superseding the M2-A ignored-
cursor policy below. `Server.new(page_size: 1..256)` defaults to `256`
(`ToolRegistry::MAX_TOOLS`), so every legal sealed registry (including
`[]`) returns one full insertion-ordered page without `nextCursor` and
existing single-page clients keep the v0.1.x result shape. A smaller
`page_size` returns bounded pages; `nextCursor` is emitted only when
later tools exist and the final page omits it. Cursors are opaque,
deterministic, stateless non-empty ASCII/UTF-8 strings (no LF/whitespace,
<=256 bytes) carrying offset, page size, registry fingerprint and an
integrity check; no per-connection/server history or token ledger
exists, and repeated use is idempotent. Following issued cursors
enumerates every tool exactly once in stable insertion order with no
mutation/injection/reordering and no handler invocation. Invalid/empty/
forged/tampered/foreign/wrong-page-size/misaligned/out-of-range cursors
return `-32602` with exact ID and no `data`; `null`/non-string cursors
remain `-32602` by M1 payload validation; direct
`ToolRegistry#list_result` raises `InvalidCursorError`. Malformed or
over-bound page results fail closed without truncation; the 256-tool and
1 MiB compact validated result caps remain. **Migration:** v0.1.x
ignored arbitrary string cursors; v0.2.0 rejects unissued/empty/forged
cursors even at the default page size. Clients must omit `cursor` on the
first page and replay only server-issued cursors. Resources/prompts
pagination, client iteration loops, caching hints and `list_changed`
notifications remain out of scope. This paragraph replaces the M2-A
"tolerate any string cursor" policy recorded at the M2-A acceptance
revision; the other M2 contracts above remain in force.

Proposed consumer shape (names remain provisional):

```ruby
require "aot_mcp"
require_relative "tools/echo"
require_relative "tools/status"

server = AotMCP::Server.new(server_info: {"name" => "example", "version" => "0.1"})
server.register(EchoTool::METADATA, EchoTool.new)
server.register(StatusTool::METADATA, StatusTool.new)
server.seal
server.serve_stdio
```

Each consumer handler implements either legacy `call(arguments)` or the
additive context-aware exact `call(arguments, context)` (issue #117) and
returns a `CallToolResult`-shaped Hash or `Payload::CallToolResult`.
Optional/variadic signatures remain legacy and are invoked with one
argument. The registry adapter subclasses `Boundary::Handler` and
implements `invoke(name, arguments)` by looking up the corresponding
instance and calling the matching fixed interface; context-aware
handlers receive the per-request `HandlerContext` (or an inert detached
context for direct `ToolDispatch#handle_classified` use outside a
serving connection), exposing progress plus opt-in logging
(`context.log`) with per-connection level state owned by
`Session::Lifecycle`. All classes and require paths are statically
declared. A third consumer tool needs a new class and a registration in
the consumer entry point only. Handler arguments are the deeply frozen
M1-H-owned copy, with missing arguments normalized to a fresh `{}` at
invocation. Consumers can keep domain state, but must not mutate inputs,
write to stdout, or access the session registry directly. Use stderr for
diagnostics. No eval, dynamic loading, reflection-driven dispatch or
engine-specific branch.

### Dispatch and response channels

| Condition | Result / error | Handler calls |
| --- | --- | --- |
| Unknown method; notification-only method with ID | `-32601` | 0 |
| Invalid call params, `arguments: null`, task-augmented request, unknown or empty tool name | `-32602` | 0 |
| Valid params, input schema mismatch | In-band `isError: true` per D-11/P-5 | 0 |
| Input validation budget or definition failure | Sanitized `-32603` per P-2 | 0 |
| Valid call and result, including explicitly returned tool error | Validated `CallToolResult` | 1 |
| Handler raises `StandardError` | In-band `isError: true`, `Tool execution failed` | 1 |
| Bad/unknown/unsupported/over-bound/unencodable result, or missing/nonconforming structured result with output schema | Sanitized `-32603` | 1 |

Preserve M1-H P-1–P-9, including exemption of explicit tool-error
results from output-schema validation, no tasks, no raw exception
details and no error `data`. v0.2.0 (#116/ADR 0012) extends result
content to the five 2025-11-25 block types (`text`, `image`, `audio`,
`resource_link`, embedded `resource` text/blob) with exact shape/
base64/annotations/`_meta` validation and content bounds
(`MAX_CONTENT_BLOCKS = 256`, `MAX_CONTENT_BLOCK_BYTES = 1_048_576`,
`MAX_CONTENT_TOTAL_BYTES = 4_194_304`); invalid/unknown/unsupported/
over-bound content maps to sanitized `-32603` without partial
serialization and the complete reply keeps the 8 MiB output-bound
replacement rule with the original request ID. The tools-only
capability map is unchanged: `resource_link`/embedded `resource`
do not advertise a `resources` capability and no resources endpoints
exist (recorded ADR 0012 SHOULD deviation). For codec depth 100 and
1,000,000 values, schema depth 64 and 10,000 subschemas (declaration copy
limits depth 256 and 100,000 values), instance depth 100, work 5,000
and errors 100, keep the existing typed failure outcomes. Never coerce
invalid inputs, retry a handler, or serialize a partially validated result.

## Stdio framing (#45, #46)

Follow the pinned [stdio transport](https://github.com/modelcontextprotocol/modelcontextprotocol/blob/f440e1ea5997b8d47a736435652f99ccb7b5eeed/docs/specification/2025-11-25/basic/transports.mdx)
with M0-C/E's strict LF policy. Limits count bytes excluding LF.
Read at most 4,096 bytes per chunk. Process one frame at a time with a
maximum 1,048,576 input bytes. Retain at most that many pending frame
bytes plus one read chunk; never keep an unbounded input queue. Discard
crossing the limit until the next LF, without accumulating discarded bytes.
After resynchronization, serve remaining frames in stream order.

| Input or I/O event | Observable behavior |
| --- | --- |
| Zero-byte line (`LF`) | Ignore silently. A whitespace-only nonempty line goes to the JSON codec. |
| Split/coalesced frame, split UTF-8 character | Assemble bytes until LF. No decode or reply for an incomplete frame. |
| Size = 1 MiB | Admit a complete frame subject to codec and message checks. |
| Size > 1 MiB, even without LF | Emit one `-32600` with omitted ID immediately on crossing; discard through LF or EOF. Size precedes UTF-8, CR and JSON checks. |
| Complete invalid UTF-8 or trailing CR (`CRLF`, including bare CR followed by LF) | `-32700`, omitted ID. Strict LF policy rejects trailing CR before decode. |
| Complete invalid JSON | `-32700`, omitted ID from `Envelope.process`. |
| Valid JSON with invalid envelope | M1 outcome (`-32600` or `-32602`), echo readable valid ID or omit. |
| Unterminated tail at EOF | Drop silently; clean shutdown, no synthetic response or summary. An earlier oversize error is not repeated. |
| Write/flush failure or broken pipe; unrecoverable read failure | Close session and terminate with failure status. No second reply or retry after a potentially partial write. Diagnostics stderr only. |

Oversize and encoding errors are typed transport outcomes. The server
composition builds their JSON-RPC errors with `Envelope.error_envelope`,
never extracting an ID from discarded or unreadable bytes. M0-E's null-ID
shortcut is superseded by D-1. Response-shaped decoded input stays silent
per D-2. On output, validate and serialize one full envelope before any
write. Maximum 8,388,608 output bytes excluding LF. This reserves
1 MiB for the metadata result, up to six serialized bytes per input byte
for an escaped ID, and space for the reply envelope. If a validated
response exceeds the wire bound, replace it
before writing with sanitized `-32603` and the original ID. Error replies
fit the output bound for admitted IDs. Verify worst-case escaped IDs and
size boundaries. Transport receives a bounded serialized message, writes
all bytes plus exactly one LF and flushes. No raw embedded LF, batching,
pretty-print or EOF text. #45/#46 must verify bounded output assembly and
avoid additional unbounded buffering. M1's `Reply#json` builds a complete
string, so it does not guarantee a memory bound on arbitrary consumer
results. Consumers are trusted in-process code and must bound generated
results; a hard allocation bound beyond the wire cap requires a reviewed
codec decision before claiming it.

## Gate and dependency graph

The issue graph is the unit of execution. Every feature issue requires
this contract's approval and its listed predecessors. The predecessor
edges below mirror the GitHub issue Dependencies sections and add the
progress-token correction identified by this draft.

| Issue | Depends on | Required product proof |
| --- | --- | --- |
| #40 M2-A | #30 | Accepted contract, reconciled evidence, independent review |
| #41 M2-B | #40 | Transition/admission table, exact replies, two isolated sessions |
| #49 M1 correction | #30 | Align progress token payload contract and implementation with the pin. |
| #51 M1 correction | #30 | Expose the classified-frame boundary seam so M2 routes classified outcomes before request admission without a second classification. |
| #42 M2-C | #40; #49 for token correlation | Identity/type, bounds/cleanup, token/cancel handling and execution-model gate |
| #43 M2-D | #40 | Atomic registration, metadata isolation, seal, stable order, consumer-defined classes |
| #44 M2-E | #43; #51 for the classified-frame dispatch seam | Registry-backed M1 channels and invocation counts, recovery |
| #45 M2-F | #40 | Standalone pipe fixture, split/exact-limit/oversize/resync/EOF/broken-pipe/deadline cases |
| #46 M2-G | #41, #42, #44, #45; #51 for the classified-frame dispatch seam | One consumer source, three tools, composed session and stdout isolation |
| #47 M2-H | #46 | Authored wire and negative-oracle matrix, real pinned SDK client on every required runtime/platform, M3 hand-off |

Additional gates requiring explicit disposition:

| Open condition | Owner and gate |
| --- | --- |
| M1 final-head evidence and approval | #30 closed on 2026-12-21, before the #40 freeze. Preserve every scoped maintainer acceptance verbatim. |
| Progress-token integer discrepancy | Resolved by #49: the M1 decision, documentation and tests land with the correction; #42 consumes the corrected M1 outcome for token correlation. |
| Classified-frame boundary seam | Resolved by #51: `Boundary.handle_classified(classified, surface)` is public with authored tests for every classified outcome shape; #44 and #46 consume the seam for the dispatch path. |
| Seen-history burn and hard cap | Resolved by #79 (maintainer direction 2026-12-23): the lifetime 4,096-ID / 4 MiB history cap and completed-ID rejection are removed as release blockers. Bounded outstanding-request accounting only (one pending ID, one active record); duplicate pending/active IDs are still `-32600`; completed-ID reuse is a sender violation the server no longer detects. |
| Progress-token uniqueness invariant | "Unique among active requests" is unreachable under the one-active-request model; #117 actioned progress notifications while preserving the existing one-active `-32600` rejection without changing tracker accounting; the distinct collision path remains carried to #118/bounded model disposition. |
| Prompt ping during long work, cancellation and shutdown limits | #42/#46 model, #47 actual wire measurement. #40 records verified model or scoped maintainer acceptance before M2 sign-off. |
| Pinned tools security requirements (access control, rate limiting, output sanitization) | #44/#46 own validation and sanitized wire outcomes. Local stdio process trust alone is insufficient for arbitrary sensitive tools. Consumer must define access control and rate limits; #40 and #47 must review the enforcement contract and tests or obtain explicit scoped acceptance before sign-off. |
| M1 bounded 2020-12 subset and SDK disagreements | #40/#47 preserve M1's documented explicit unsupported outcomes and reconcile any normative coverage gap by tracked decision before sign-off. SDK client success alone is insufficient. |
| Independent decision/dependency review | Recorded 2026-12-21: independent `pr-review-v2 quick` pass on PR #50 (`9c7f6c7`); the 7 posted findings were fixed at `ded0708` and their threads resolved; #40 closed and PR #50 merged at `0b20257`. |

Run `make check` with both pinned CRuby versions for each issue. Use
plain-Ruby tests against actual library modules, plus CRuby-only external
pipe drivers where necessary. At #47, execute native product tests and
real-client sessions on macOS arm64 and Linux x86-64 at the pinned
Spinel revision, following #21 CI spend rules. Exercise the same consumer
source in CRuby and native; the pinned SDK is a harness dependency only.
Authored assertions must reject wrong ID/code/channel, result+error,
invalid result, invalid-call invocation, missing/unexpected reply and
timeout. Record source revision, binary identity, commands, exact tool
versions/platforms and per-case PASS, FAIL, COMPILE-FAIL, TIMEOUT or
NOT RUN under `docs/results/` using its template. Missing native legs
and unresolved normative requirements block M2 sign-off unless a
maintainer explicitly accepts a scoped condition. Only #47 after evidence
can hand off to M3 distribution. M4 owns the API freeze and release.
