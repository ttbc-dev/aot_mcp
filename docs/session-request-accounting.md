# Session request accounting and notification routing (M2-C)

Status: implementation notes for
[issue #42](https://github.com/ttbc-dev/aot_mcp/issues/42), 2026-12-21;
amended 2026-12-23 by [issue #79](https://github.com/ttbc-dev/aot_mcp/issues/79)
to bounded outstanding-request accounting only (the lifetime
4,096-ID / 4 MiB history cap and completed-ID rejection are removed);
amended 2027-01-01 by [issue #117](https://github.com/ttbc-dev/aot_mcp/issues/117)
to note outbound progress emission owned by `HandlerContext` and
`Server` composition, and by [issue #119](https://github.com/ttbc-dev/aot_mcp/issues/119)
to note opt-in logging level state owned by `Session::Lifecycle` and
outbound `notifications/message` emission owned by `HandlerContext`/`Server`
(the tracker still owns only active request/token state). This document describes `AotMCP::Session::RequestTracker`
(`lib/aot_mcp/session/request_tracker.rb`) — the transport- and
registry-independent M2 request accounting layer implementing
[server-contract.md](server-contract.md) "Execution and request
accounting". The normative contract remains
[protocol-core.md](protocol-core.md) (§10) and
[server-contract.md](server-contract.md); the M1 boundary is described
in [protocol-boundary.md](protocol-boundary.md).

The tracker owns one connection's typed request IDs for the one pending
admission slot and the one active request record (with its optional
progress token). It owns no transport, lifecycle state, registry,
handler dispatch, progress/log emission, per-connection logging level
state or server-initiated requests.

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
| `route_notification(notification)` | Always silent. `notifications/cancelled` is validated with `Payload.validate_cancelled_params` and its outcome is consumed directly (internal validator failures are not masked as a malformed-payload ignore); a matching active non-initialize request is marked cancellation-requested and returns `CancellationObserved(active:, execution_policy: "non-cancellable")` without releasing work. Malformed, absent-ID, unknown/stale, type-mismatched, duplicate and initialize cancellations return `Ignored` and change no state. `notifications/progress`, `notifications/message` and every other
notification return `Ignored`; no notification manufactures a reply. |
| `route_response(response)` | Consumes an inbound response-shaped frame (well-formed or malformed) silently as `Ignored`; no state changes and no server-side handler is dispatched (M2 sends no requests). |
| `close` | Clears the pending ID and active record and marks the tracker closed. A closed tracker rejects `record`/`start` as `Closed` and ignores routing; a new connection uses a new tracker. |

Queries: `active`, `active?`, `pending?`, `pending_id`, `closed?`.

Transitions accept only their classified `Envelope` outcome class
(`Request` for `record`/`start`/`discard`, `Notification` for
`route_notification`, `InboundResponse` for `route_response`). Any
other object raises `ArgumentError` as a programmer error in every
state, including closed; Envelope-invalid frames must be handled by the
serving loop before the tracker.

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

The tracker holds at most one pending ID and one active record. There is
no session-lifetime accumulation, no eviction-dependent semantics, no
cumulative request-count or byte counter, and no forced session close
based on cumulative completed work.

- A new classified Request occupies the one pending slot even when a
  later lifecycle, method or payload check rejects it; the serving loop
  consumes that pending ID via `start` or `discard`. A duplicate pending
  ID, a second request while the pending slot is occupied, and a
  duplicate active ID are rejected `-32600` with the exact ID and leave
  the existing outstanding record intact.
- The pinned specification binds non-reuse to the sender
  (pc-id-uniqueness), so completed-ID reuse is a client violation, not
  a receiver accounting event. The server promises no lifetime detection
  or replay protection and does not imply idempotence: a repeated
  completed ID is processed as a fresh request. This removes the
  provisional #40/#42 burn-on-reject and 4,096-ID / 4 MiB hard-cap
  policy per the #79 maintainer direction (2026-12-23).

## Cancellation, progress and synchronous execution limits

The M2-A execution model is synchronous, single-reader, single-writer:
one frame is validated, handled, serialized and flushed before the next
frame is read; one handler runs at a time; there is no worker queue,
background handler, server-initiated request, retry or replay.

- **Cancellation cannot interrupt live work.** The handler API has no
  cancellation callback. A matching `notifications/cancelled` only
  marks the active non-initialize request as cancellation-requested and
  reports the non-cancellable policy; it never releases active work or
  changes another record. In stdio operation a cancellation received
  during work stays unread until the reply has been flushed, at which
  point the ID is stale and the notification is ignored. Tests exercise
  the direct-boundary matching, duplicate, stale-after-finish and
  unknown/malformed cases; actual wire-level timing belongs to
  #45/#47. No successful concurrent cancellation is claimed or
  simulated.
- **Progress tokens and outbound progress (issue #117).** The tracker
  stores a valid String/Integer token on the active request with
  type-sensitive equality and releases it exactly once on finish/close;
  it emits no notification itself. Issue #117 adds the additive
  context-aware handler `AotMCP::HandlerContext#progress`, which emits
  strictly increasing `notifications/progress` notifications for the
  active validated token through the server's single writer before the
  terminal reply; per-request monotonic state lives in that request
  context and is discarded on finish/close. Token reuse after completion
  is permitted and starts a fresh monotonic sequence for the new active
  request; a retained/closed context is inert. A token collision among
  simultaneously active requests is unreachable under the
  one-active-request model (a second active request with the same token
  is rejected `-32600` first; the distinct `-32602` collision path is
  carried to #118/bounded model disposition without changing tracker
  accounting). Inbound `notifications/progress` remains silent
  regardless of shape; other `_meta` members remain uninterpreted. An
  ID-bearing `notifications/progress` request is answered `-32601` by M1
  dispatch, not by the tracker.
- **Logging level and outbound messages (issue #119).** The tracker does
  not own log level or logging state: the per-connection level (default
  `"info"`, updated by `logging/setLevel`, reset on close) lives in
  `Session::Lifecycle`, and accepted `HandlerContext#log` emissions are
  serialized through the same single writer before the terminal reply.
  Inbound `notifications/message` is ignored/silent here like other
  notifications; an ID-bearing `notifications/message` is `-32601` by M1
  dispatch, not by the tracker.
- **No prompt-ping guarantee during long work.** Synchronous execution
  cannot guarantee a prompt `ping` response while a long or blocked
  handler runs, nor observe EOF/cancellation until the handler returns.
  No library-enforced handler deadline exists. This is the mandatory
  M2-A ping gate; actual wire measurement and any scoped maintainer
  acceptance belong to #47 and the M2 gate, not to this module.

## Tests and evidence

Authored product tests live in
[test/session/request_tracker_test.rb](../test/session/request_tracker_test.rb),
[test/server/long_session_test.rb](../test/server/long_session_test.rb),
[test/server/progress_test.rb](../test/server/progress_test.rb) and
[test/server/logging_test.rb](../test/server/logging_test.rb).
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
[results/2026-12-23-request-id-history-removal.md](results/2026-12-23-request-id-history-removal.md).
