# Session request accounting and notification routing (M2-C)

Status: implementation notes for
[issue #42](https://github.com/ttbc-dev/aot_mcp/issues/42), 2026-12-21;
amended 2026-12-23 by [issue #79](https://github.com/ttbc-dev/aot_mcp/issues/79)
to bounded outstanding-request accounting only (the lifetime
4,096-ID / 4 MiB history cap and completed-ID rejection are removed);
amended 2027-01-01 by [issue #117](https://github.com/ttbc-dev/aot_mcp/issues/117)
to note outbound progress emission owned by `HandlerContext` and
`Server` composition (the tracker still owns only active request/token
state), and 2027-01-01 by [issue #118](https://github.com/ttbc-dev/aot_mcp/issues/118)
to add the internal bounded execution tracker and cooperative
cancellation/deadline context ownership, and by [issue #119](https://github.com/ttbc-dev/aot_mcp/issues/119)
to note opt-in logging level state owned by `Session::Lifecycle` and
outbound `notifications/message` emission owned by `HandlerContext`/`Server`
(the trackers still own only active request/token state). This document describes
`AotMCP::Session::RequestTracker`
(`lib/aot_mcp/session/request_tracker.rb`) and the internal
`AotMCP::Session::BoundedRequestTracker`
(`lib/aot_mcp/session/bounded_request_tracker.rb`) — the transport- and
registry-independent M2 request accounting layer implementing
[server-contract.md](server-contract.md) "Execution and request
accounting". The normative contract remains
[protocol-core.md](protocol-core.md) (§10) and
[server-contract.md](server-contract.md); the M1 boundary is described
in [protocol-boundary.md](protocol-boundary.md).

The synchronous tracker owns one connection's typed request IDs for the
one pending admission slot and the one active request record (with its
optional progress token). The internal bounded tracker (used only by
`Server` with `execution: :bounded`) owns the same one pending slot and
at most `MAX_ACTIVE_REQUESTS = 2` active records: at most one handler
request (`tools/call` on the single handler worker slot) plus at most one
reader-processed control/lifecycle request. Neither tracker owns
transport, lifecycle state, registry, handler dispatch, progress/log
emission, per-connection logging level state or server-initiated
requests. Cancellation/deadline context
flags and terminal suppression belong to `HandlerContext`/`Server`
composition; the bounded tracker only owns active request records,
cancellation-requested marks and progress-token admission.

## Transitions

One tracker belongs to one connection. The serving loop drives the
explicit transitions:

| Transition | Behavior |
| --- | --- |
| `RequestTracker.new` | No pending ID, no active record, open. |
| `record(request)` | Classified-Request pending transition. Validates the exact ID (unreadable or over the 1 MiB per-ID bound → `-32600`, no id echoed, no state), rejects a duplicate pending ID, a request while the one pending slot is occupied, and a duplicate active ID `-32600` with the exact ID without mutating outstanding state, then occupies the pending slot and returns `Recorded(id:)`. Called for every classified Request before lifecycle/method/payload checks so a rejected request still needs its pending ID consumed. Envelope-invalid frames never reach this transition. Completed-ID reuse is not checked: an ID from an earlier resolved request is recorded as a fresh request. |
| `start(request, progress_token: nil)` | Active-work start for an admitted request. Unreadable or over-bound IDs are rejected `-32600` with no id echoed and no state change (the same per-ID bound as `record`). Requires the ID to be the pending ID; a stale start for a different ID is rejected `-32600` and leaves the pending ID intact. Consumes the pending ID even when a later check rejects; rejects a second active request `-32600` without altering the first; starts the one frozen `ActiveRequest(id:, method_name:, progress_token:, cancellation_requested:)`. `progress_token` is the exact value from the M1 payload validator outcome (`meta["progressToken"]`, corrected by #49), or `nil`; M1 owns the wire token-type rule and the tracker does not re-check it (a non-String/Integer value passed directly is a programmer error `ArgumentError`, not a wire rejection, and starts no active work). `method_name` must be a plain UTF-8/US-ASCII String (the M1 `Envelope::Request` guarantee); a defensive guard rejects a subclass/non-encodable value `-32600` without active work after consuming the pending ID. |
| `discard(request)` | Pending-ID consumption for a recorded request the serving loop answers without active work (a lifecycle rejection or a pre-dispatch payload rejection). Removes the pending ID only when it matches, returning `Ignored`, so a later `start` on the same request is rejected. A closed tracker, an unreadable ID or a non-pending ID (never recorded, already started, already discarded, or a different request) is a silent no-op; the pending and active records are never touched otherwise. |
| `finish(id)` | Releases the active record exactly once when the exact ID matches, returning `Released(active:)`. No active record, a different/mismatched ID, or a repeated finish is a no-op returning `NotActive` and leaves state intact. No completed-ID state is retained. |
| `route_notification(notification)` | Always silent. `notifications/cancelled` is validated with `Payload.validate_cancelled_params` and its outcome is consumed directly (internal validator failures are not masked as a malformed-payload ignore); a matching active non-initialize request is marked cancellation-requested and returns `CancellationObserved(active:, execution_policy: "non-cancellable")` without releasing work. Malformed, absent-ID, unknown/stale, type-mismatched, duplicate and initialize cancellations return `Ignored` and change no state. `notifications/progress`, `notifications/message` and every other notification return `Ignored`; no notification manufactures a reply. |
| `route_response(response)` | Consumes an inbound response-shaped frame (well-formed or malformed) silently as `Ignored`; no state changes and no server-side handler is dispatched (M2 sends no requests). |
| `close` | Clears the pending ID and active record and marks the tracker closed. A closed tracker rejects `record`/`start` as `Closed` and ignores routing; a new connection uses a new tracker. |

Queries: `active`, `active?`, `pending?`, `pending_id`, `closed?`.

Transitions accept only their classified `Envelope` outcome class
(`Request` for `record`/`start`/`discard`, `Notification` for
`route_notification`, `InboundResponse` for `route_response`). Any
other object raises `ArgumentError` as a programmer error in every
state, including closed; Envelope-invalid frames must be handled by the
serving loop before the tracker.

### Internal bounded tracker (`execution: :bounded`, issue #118)

`AotMCP::Session::BoundedRequestTracker` is internal implementation
surface (not public consumer API; the synchronous `RequestTracker`
contract above is unchanged). It mirrors the exact ID, owned-copy,
per-ID bound, pending-slot and no-completed-ID-history rules and adds:

| Transition / rule | Bounded behavior |
| --- | --- |
| `record(request)` | Same unreadable/over-bound `-32600` no-state rejection, one pending slot, duplicate pending and duplicate active rejection with exact ID without mutation. A distinct request while `MAX_ACTIVE_REQUESTS = 2` active records already exist is rejected `-32600` without mutating existing work. |
| `start(request, progress_token: nil)` | Consumes the matched pending ID even on rejection; rejects a third active record `-32600`, duplicate active ID `-32600`, a second concurrent handler-slot `tools/call` `-32600`, or a second control record `-32600`; a non-nil `progress_token` equal (type-sensitive) to any active request's token rejects `-32602` with the exact ID without replacing the existing token; exact string `"0"` vs integer `0` stay distinct. Starts a frozen active record; all records release exactly once on `finish(id)`/`close`. |
| `finish(id)` | Removes the exact matching active record (handler or control) once; missing/wrong/already-finished/closed is a no-op `NotActive`. |
| `route_notification(notification)` | Same cancellation validation/matching over all active records: exact active non-initialize record marked once and returns `CancellationObserved`; malformed/absent/unknown/completed/type-mismatch/duplicate/initialize cancels stay `Ignored` with no state change; progress/other notifications silent. Server composition also sets the matching active context `cancelled?` under the shared request-state lock so terminal writer commit order decides suppression. |
| `close` | Clears pending and all active records/tokens and marks closed; a new connection uses a fresh tracker/state. |

Server composition serializes tracker/lifecycle transitions and
cancellation observation with terminal commit under one connection state
mutex; the bounded writer owns the outbound total order. See
[server-contract.md](server-contract.md) and
[server-composition.md](server-composition.md).

## Identity and owned state

- String IDs compare by exact decoded string value; integer IDs by
  exact integer value. `0`, `"0"`, negative and large integers, empty
  string and non-empty strings are distinct; no coercion or
  floating-point representation is used.
- The tracker stores its own frozen copies of String IDs, method names
  and progress tokens (`String.new(...).freeze`), so caller mutation
  after `record`/`start` cannot change active keys or tokens. Integer
  IDs and tokens are immutable.
- Unreadable IDs (non-String/Integer, String subclasses, or strings
  outside UTF-8/US-ASCII with valid encoding) are rejected `-32600`
  with no `id` and no pending/active state, matching the M1 D-1
  unreadable-ID rule.
- A per-ID bound at the direct seam (`MAX_ID_BYTES = 1_048_576`, the
  transport frame bound) rejects an over-bound ID `-32600` with no id
  echoed, no state retained and no session close on `record` and
  `start`; `discard`/`finish` with an over-bound ID are silent no-ops.
  Over the wire such an ID is already rejected as an oversized frame.

## Bounded outstanding state and completed-ID reuse policy

The synchronous tracker holds at most one pending ID and one active
record; the internal bounded tracker holds the same one pending slot and
at most `MAX_ACTIVE_REQUESTS = 2` active records (one handler request on
the single handler slot plus at most one reader-processed control/lifecycle
request). Neither tracker has session-lifetime accumulation,
eviction-dependent semantics, a cumulative request-count or byte
counter, or a forced session close based on cumulative completed work.

- A new classified Request occupies the one pending slot even when a
  later lifecycle, method or payload check rejects it; the serving loop
  consumes that pending ID via `start` or `discard`. A duplicate pending
  ID, a second request while the pending slot is occupied, and a
  duplicate active ID are rejected `-32600` with the exact ID and leave
  the existing outstanding record intact; the bounded tracker also
  rejects a distinct request exceeding its two-active-record limit
  `-32600` without mutating existing work.
- The pinned specification binds non-reuse to the sender
  (pc-id-uniqueness), so completed-ID reuse is a client violation, not
  a receiver accounting event. The server promises no lifetime detection
  or replay protection and does not imply idempotence: a repeated
  completed ID is processed as a fresh request. This removes the
  provisional #40/#42 burn-on-reject and 4,096-ID / 4 MiB hard-cap
  policy per the #79 maintainer direction (2026-12-23).

## Cancellation, progress and execution limits

The default M2-A `:sync` execution model is synchronous,
single-reader, single-writer: one frame is validated, handled,
serialized and flushed before the next frame is read; one handler runs
at a time; there is no worker queue, background handler,
server-initiated request, retry or replay. Opt-in `:bounded` (issue
#118, ADR 0012) keeps the single writer but adds the bounded reader,
one handler worker slot and interleaved control/cancellation processing
described in [server-contract.md](server-contract.md).

- **Cooperative cancellation (`cancelled?`).** Cancellation is
  non-preemptive: no `Timeout`/`Thread#raise`/`Thread#kill` product
  machinery exists. A matching `notifications/cancelled` for the active
  non-initialize request sets `HandlerContext#cancelled?` once in
  `:bounded` mode while the reader consumes input during work; the
  handler may stop/free resources/return/raise/ignore and is never
  interrupted. Cancellation observed before terminal writer commit
  suppresses that request's terminal reply and releases active/token
  state exactly once; after commit the reply stands and the cancellation
  is stale/ignored. Progress already committed before cancellation
  stands; no notification is emitted after completion/close. Malformed/
  absent/unknown/completed/type-mismatched/duplicate/initialize
  cancellations are silent and state-preserving. In `:sync` mode a
  cancellation received during work stays unread until the reply is
  flushed and the reply always stands; the context stays `cancelled?
  false` during the call (a fatal context-emission write failure still
  marks it cancelled for cleanup). Connection EOF/fatal read/write
  failure while active also marks the active context cancelled/inert and
  suppresses its terminal reply (clean EOF returns `0`, fatal I/O/write
  failure returns `1`).
- **Handler deadline (`deadline_at`, `deadline_exceeded?`).**
  `Server.new(handler_deadline:)` configures a positive finite
  Integer/Float seconds deadline fixed on the active `tools/call` start;
  the handler queries `deadline_exceeded?` cooperatively; no timer or
  thread injection exists. Pre-handler params/tool-lookup/schema-
  validation error channels are never replaced. After validated handler
  execution entry, an expired pre-invocation deadline skips the handler
  and terminal writer commit replaces any handler result/error with the
  fixed in-band `isError: true` result text
  `Protocol::Boundary::DEADLINE_ERROR_TEXT` (exact ID, no
  `structuredContent`/`_meta`); cancellation before commit takes
  precedence; a result committed before expiry stands; blocked handlers
  cannot be forced to return.
- **Progress tokens and outbound progress (issue #117).** The tracker
  stores a valid String/Integer token on each active request with
  type-sensitive equality and releases it exactly once on finish/close;
  it emits no notification itself. `AotMCP::HandlerContext#progress`
  emits strictly increasing `notifications/progress` notifications for
  the active validated token through the single writer before the
  terminal reply/error/deadline outcome; per-request monotonic state
  lives in that context and is discarded on finish/close. Token reuse
  after completion starts a fresh monotonic sequence; a retained/closed
  context is inert. Under bounded concurrency, a token collision among
  active requests (one handler plus one control) rejects `-32602` with
  the exact ID without replacing the existing token (resolving the
  carried disposition); in `:sync` one active request keeps collision
  unreachable. Inbound `notifications/progress` remains silent
  regardless of shape; other `_meta` members remain uninterpreted; an
  ID-bearing `notifications/progress` request remains `-32601` by M1
  dispatch.
- **Logging level and outbound messages (issue #119).** The tracker does
  not own log level or logging state: the per-connection level (default
  `"info"`, updated by `logging/setLevel`, reset on close) lives in
  `Session::Lifecycle`, and accepted `HandlerContext#log` emissions are
  serialized through the same single writer before the terminal reply.
  Inbound `notifications/message` is ignored/silent here like other
  notifications; an ID-bearing `notifications/message` is `-32601` by M1
  dispatch, not by the tracker.
- **Prompt ping/control during work.** In `:bounded` mode the reader
  handles `ping`/control/lifecycle requests while one handler runs
  through the single writer/bounded queue, subject to ordering and
  backpressure, without disrupting active work; default `:sync` retains
  the documented v0.1.x prompt-ping limit (unread until handler
  returns).

## Tests and evidence

Authored product tests live in
[test/session/request_tracker_test.rb](../test/session/request_tracker_test.rb),
[test/server/long_session_test.rb](../test/server/long_session_test.rb),
[test/server/progress_test.rb](../test/server/progress_test.rb),
[test/server/logging_test.rb](../test/server/logging_test.rb) and
[test/server/bounded_execution_test.rb](../test/server/bounded_execution_test.rb)
(which also exercises the internal bounded tracker, cancellation/deadline
terminal order/logging wire behavior).
They exercise the actual library modules: exact ID matrix and
string-vs-integer distinction, duplicate pending/active rejection with
the original record intact, bounded pending slot, stale-transition
safety, caller-mutation ownership, unreadable and over-bound IDs,
Envelope-invalid frames, no completed-ID history (reuse accepted as a
fresh request), a long uninterrupted initialized session with more than
4,096 valid distinct requests and cumulative ID bytes above 4 MiB (mixed
ping/tools calls, valid/invalid classified requests, string/integer,
large and Unicode IDs, reused early IDs and a final valid tool call)
with exact outstanding-state cleanup and clean EOF,
pending-ID discard on requests answered without active work,
cancellation/progress routing, stale/duplicate cancellation, response
consumption, close clearing and new-connection isolation. Issue #79
evidence is recorded in
[results/2026-12-23-request-id-history-removal.md](results/2026-12-23-request-id-history-removal.md);
issue #118 evidence is recorded in
[results/2027-01-01-v020-g-cancellation-deadlines.md](results/2027-01-01-v020-g-cancellation-deadlines.md).
