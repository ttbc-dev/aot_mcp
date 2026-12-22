# Session request accounting and notification routing (M2-C)

Status: implementation notes for
[issue #42](https://github.com/ttbc-dev/ruby-mcp/issues/42), 2026-12-21.
This document describes `RubyMCP::Session::RequestTracker`
(`lib/ruby_mcp/session/request_tracker.rb`) — the transport- and
registry-independent M2 request accounting layer implementing
[server-contract.md](server-contract.md) "Execution and request
accounting". The normative contract remains
[protocol-core.md](protocol-core.md) (§10) and
[server-contract.md](server-contract.md); the M1 boundary is described
in [protocol-boundary.md](protocol-boundary.md).

The tracker owns one connection's typed request IDs, bounded seen-ID
history, one active request record and its optional progress token. It
owns no transport, lifecycle state, registry, handler dispatch or
server-initiated requests.

## Transitions

One tracker belongs to one connection. The serving loop drives the
explicit transitions:

| Transition | Behavior |
| --- | --- |
| `RequestTracker.new` | Empty active record, empty seen-ID history, zero owned ID bytes, open. |
| `record(request)` | Classified-Request seen-history transition. Validates the exact ID, rejects duplicate/seen IDs `-32600` and the history limits (see below), records a new ID in seen history and returns `Recorded(id:)`. Called for every classified Request before lifecycle/method/payload checks so a rejected request still consumes its ID budget. Envelope-invalid frames never reach this transition. |
| `start(request, progress_token: nil)` | Active-work start for an admitted request. Requires the ID to have been recorded and not already started; consumes the pending ID even when rejected; rejects a second active request `-32600` without altering the first; starts the one frozen `ActiveRequest(id:, method_name:, progress_token:, cancellation_requested:)`. `progress_token` is the exact value from the M1 payload validator outcome (`meta["progressToken"]`, corrected by #49), or `nil`; M1 owns the wire token-type rule and the tracker does not re-check it (a non-String/Integer value passed directly is a programmer error `ArgumentError`, not a wire rejection, and starts no active work). `method_name` must be a plain UTF-8/US-ASCII String (the M1 `Envelope::Request` guarantee); a defensive guard rejects a subclass/non-encodable value `-32600` without active work after consuming the pending ID. |
| `discard(request)` | Pending-ID consumption for a recorded request the serving loop answers without active work (a lifecycle rejection or a pre-dispatch payload rejection). Removes the ID from the pending tables — it stays in seen history — and returns `Ignored`, so a later `start` on the same request is rejected. A closed tracker, an unreadable ID or a non-pending ID (never recorded, already started, already discarded) is a silent no-op; the active record is never touched. |
| `finish(id)` | Releases the active record exactly once when the exact ID matches, returning `Released(active:)`. No active record, a different/mismatched ID, or a repeated finish is a no-op returning `NotActive` and leaves state intact. Seen history is retained. |
| `route_notification(notification)` | Always silent. `notifications/cancelled` is validated with `Payload.validate_cancelled_params` and its outcome is consumed directly (internal validator failures are not masked as a malformed-payload ignore); a matching active non-initialize request is marked cancellation-requested and returns `CancellationObserved(active:, execution_policy: "non-cancellable")` without releasing work. Malformed, absent-ID, unknown/stale, type-mismatched, duplicate and initialize cancellations return `Ignored` and change no state. `notifications/progress` and every other notification return `Ignored`; no notification manufactures a reply. |
| `route_response(response)` | Consumes an inbound response-shaped frame (well-formed or malformed) silently as `Ignored`; no state changes and no server-side handler is dispatched (M2 sends no requests). |
| `close` | Clears active record, seen IDs, pending IDs and owned ID bytes, and marks the tracker closed. A closed tracker rejects `record`/`start` as `Closed` and ignores routing; a new connection uses a new tracker. |

Queries: `active`, `active?`, `seen_count`, `seen_bytes`, `seen?(id)`,
`closed?`.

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
  with no `id` and no history/active state, matching the M1 D-1
  unreadable-ID rule.

## Bounded history and completed-ID reuse policy

Limits are fixed for M2: one active request, at most **4,096 distinct
classified request IDs** per connection and **4 MiB cumulative owned ID
bytes** (UTF-8 string bytes, or canonical decimal integer byte length),
excluding fixed record overhead. There is no eviction and no ID reuse.

- A new classified Request consumes its ID budget even when a later
  lifecycle, method or payload check rejects it (burn-on-reject). A
  duplicate/seen ID adds no entry.
- Exceeding either limit returns `Rejected(code: -32600, id: <exact
  ID>, close_after_flush: true)` without starting active work. The
  composition writes that final error, flushes, then closes the
  connection.
- Completed-ID reuse is rejected `-32600` for the connection's
  lifetime: the pinned specification binds non-reuse to the sender
  (pc-id-uniqueness), so this server-side rejection is a documented
  product policy beyond the spec requirement.

These burn-on-reject and hard-cap semantics are the proposed #40
contract policy. Their maintainer disposition at the #40/#42 gate
remains open; changing them requires a tracked contract decision, not
a local edit here.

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
- **Progress tokens are stored, not acted on.** A valid String/Integer
  token is stored on the active request with type-sensitive equality;
  token reuse after completion is permitted. A token collision among
  multiple active requests is unreachable under the one-active-request
  model (a second active request is rejected `-32600` first); the
  uniqueness invariant's disposition remains open at the #40/#42 gate.
  No handler progress API or outbound progress notifications exist in
  M2. Inbound `notifications/progress` is silent regardless of shape;
  other `_meta` members remain uninterpreted. An ID-bearing
  `notifications/progress` request is answered `-32601` by M1 dispatch,
  not by the tracker.
- **No prompt-ping guarantee during long work.** Synchronous execution
  cannot guarantee a prompt `ping` response while a long or blocked
  handler runs, nor observe EOF/cancellation until the handler returns.
  No library-enforced handler deadline exists. This is the mandatory
  M2-A ping gate; actual wire measurement and any scoped maintainer
  acceptance belong to #47 and the M2 gate, not to this module.

## Tests and evidence

Authored product tests live in
[test/session/request_tracker_test.rb](../test/session/request_tracker_test.rb)
and exercise the actual library module: exact ID matrix and
string-vs-integer distinction, duplicate in-flight and second-active
rejection with the original record intact, caller-mutation ownership,
unreadable IDs and Envelope-invalid frames, count/byte limits with
`close_after_flush`, burn-on-reject, repeated error-path cleanup,
pending-ID discard on requests answered without active work,
cancellation/progress routing, stale/duplicate cancellation, response
consumption, close clearing and new-connection isolation. Evidence is
recorded in [results/2026-12-21-m2-c-request-tracking.md](results/2026-12-21-m2-c-request-tracking.md).
