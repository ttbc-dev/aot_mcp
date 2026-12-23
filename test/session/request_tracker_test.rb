# frozen_string_literal: true

# Product contract test for RubyMCP::Session::RequestTracker (M2-C,
# issue #42; bounded outstanding-request accounting amendment, issue
# #79). Re-derives docs/server-contract.md "Execution and request
# accounting" as authored deterministic assertions against the actual
# product tracker. Transport, lifecycle, registry and dispatch are out
# of scope: the tracker is exercised directly at the session boundary.
#
# Issue #79 contract change: the tracker keeps no session-lifetime
# completed-ID history and no cumulative count/byte cap. Completed-ID
# reuse is a sender violation that the server no longer detects; only
# duplicate pending/active IDs are rejected -32600.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"

Tracker = RubyMCP::Session::RequestTracker
Envelope = RubyMCP::Protocol::Envelope

def make_request(id, method = "ping", params = nil)
  Envelope::Request.new(id: id, method_name: method, params: params)
end

def make_notification(method, params = nil)
  Envelope::Notification.new(method_name: method, params: params)
end

def classify_request(id, method = "ping", params = nil)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params.nil?
  outcome = Envelope.classify(frame)
  assert_equal(Envelope::Request, outcome.class, "fixture request classifies")
  outcome
end

def classify_notification(method, params = nil)
  frame = { "jsonrpc" => "2.0", "method" => method }
  frame["params"] = params unless params.nil?
  outcome = Envelope.classify(frame)
  assert_equal(Envelope::Notification, outcome.class, "fixture notification classifies")
  outcome
end

def classify_response(frame)
  outcome = Envelope.classify(frame)
  assert_equal(Envelope::InboundResponse, outcome.class, "fixture response classifies")
  outcome
end

def start_request(tracker, id, method = "ping", token = nil)
  request = make_request(id, method)
  recorded = tracker.record(request)
  assert_equal(Tracker::Recorded, recorded.class, "record #{id.inspect}")
  started = tracker.start(request, progress_token: token)
  assert_equal(Tracker::Started, started.class, "start #{id.inspect}")
  started
end

def assert_rejected(outcome, code, id, label)
  assert_equal(Tracker::Rejected, outcome.class, "#{label}: Rejected outcome")
  assert_equal(code, outcome.code, "#{label}: error code")
  assert_equal(id, outcome.id, "#{label}: id preserved")
  assert_equal(false, outcome.accepted?, "#{label}: not accepted")
  outcome
end

def assert_ignored(outcome, label)
  assert_equal(Tracker::Ignored, outcome.class, "#{label}: Ignored silent outcome")
  assert_equal(true, outcome.silent?, "#{label}: silent")
  outcome
end

def assert_clear(tracker, label)
  assert_equal(false, tracker.active?, "#{label}: no active record")
  assert_equal(false, tracker.pending?, "#{label}: no pending id")
  assert_equal(nil, tracker.pending_id, "#{label}: pending id nil")
end

# --- initial state ------------------------------------------------------

tracker = Tracker.new
assert_equal(false, tracker.active?, "new tracker has no active request")
assert_equal(nil, tracker.active, "new tracker active is nil")
assert_equal(false, tracker.pending?, "new tracker has no pending id")
assert_equal(nil, tracker.pending_id, "new tracker pending id is nil")
assert_equal(false, tracker.closed?, "new tracker is open")

# --- exact ID identity, distinctness and no completed-ID history --------

distinct_ids = [0, -3, 9_007_199_254_740_993, -9_007_199_254_740_993,
                123_456_789_012_345_678_901_234_567_890,
                "", "0", "req-1", "日本語"]
distinct_ids.each do |id|
  request = make_request(id)
  recorded = tracker.record(request)
  assert_equal(Tracker::Recorded, recorded.class, "record distinct id #{id.inspect}")
  assert_equal(id, recorded.id, "recorded id preserved #{id.inspect}")
  assert_equal(true, tracker.pending?, "pending slot occupied #{id.inspect}")
  assert_equal(id, tracker.pending_id, "pending id preserved #{id.inspect}")
  started = tracker.start(request)
  assert_equal(Tracker::Started, started.class, "start distinct id #{id.inspect}")
  assert_equal(id, started.active.id, "active id preserved #{id.inspect}")
  assert_equal("ping", started.active.method_name, "active method preserved")
  assert_equal(false, tracker.pending?, "pending consumed by start #{id.inspect}")
  released = tracker.finish(id)
  assert_equal(Tracker::Released, released.class, "finish distinct id #{id.inspect}")
  assert_equal(id, released.active.id, "released id preserved #{id.inspect}")
  assert_clear(tracker, "resolved distinct id #{id.inspect}")

  # Issue #79: completed-ID reuse is not detected. The same ID is
  # processed again as a fresh request (sender-side non-reuse obligation).
  reused = tracker.record(request)
  assert_equal(Tracker::Recorded, reused.class, "completed-ID reuse recorded #{id.inspect}")
  assert_equal(Tracker::Started, tracker.start(request).class,
               "completed-ID reuse started #{id.inspect}")
  assert_equal(Tracker::Released, tracker.finish(id).class,
               "completed-ID reuse finished #{id.inspect}")
  assert_clear(tracker, "reused distinct id #{id.inspect}")
end

# String "0" and integer 0 are distinct: an active integer 0 does not
# collide with a pending string "0", while the same exact ID does.
tracker_zero = Tracker.new
start_request(tracker_zero, 0)
dup_zero = tracker_zero.record(make_request(0))
assert_rejected(dup_zero, -32_600, 0, "duplicate active integer 0")
assert_equal(0, tracker_zero.active.id, "duplicate active keeps original id")
str_zero = make_request("0")
assert_equal(Tracker::Recorded, tracker_zero.record(str_zero).class,
             "string 0 distinct from active integer 0")
assert_equal("0", tracker_zero.pending_id, "string 0 owns the pending slot")
assert_rejected(tracker_zero.start(str_zero), -32_600, "0",
                "second active string 0 rejected as busy")
assert_equal(0, tracker_zero.active.id, "busy string 0 keeps integer 0 active")
assert_equal(false, tracker_zero.pending?, "busy string 0 consumed its pending id")
tracker_zero.finish(0)
assert_clear(tracker_zero, "after integer 0 finish")
start_request(tracker_zero, "0")
assert_equal("0", tracker_zero.active.id, "string 0 active after integer 0 completed")
tracker_zero.finish("0")
assert_clear(tracker_zero, "after string 0 completed")

# --- duplicate pending/active IDs and bounded pending admission ---------

tracker_dup = Tracker.new
req7 = make_request(7)
assert_equal(Tracker::Recorded, tracker_dup.record(req7).class, "record pending id 7")
dup_pending = tracker_dup.record(req7)
assert_rejected(dup_pending, -32_600, 7, "duplicate pending ID")
assert_equal(7, tracker_dup.pending_id, "duplicate pending keeps original pending id")

# One pending slot: a different ID cannot occupy a second pending slot.
other_pending = tracker_dup.record(make_request(70))
assert_rejected(other_pending, -32_600, 70, "second pending ID rejected")
assert_equal(7, tracker_dup.pending_id, "second pending rejection keeps original pending id")

assert_equal(Tracker::Started, tracker_dup.start(req7).class, "start in-flight id 7")
assert_equal(false, tracker_dup.pending?, "id 7 active, pending consumed")
dup7 = tracker_dup.record(req7)
assert_rejected(dup7, -32_600, 7, "duplicate active ID")
assert_equal(true, tracker_dup.active?, "duplicate leaves active tracked")
assert_equal(7, tracker_dup.active.id, "duplicate leaves original active id")
assert_equal(false, tracker_dup.pending?, "duplicate active creates no pending id")

# A second active request at the direct session boundary is rejected -32600
# without altering the first; its pending ID is consumed by the attempt
# and no completed-ID history is retained.
req8 = make_request(8)
assert_equal(Tracker::Recorded, tracker_dup.record(req8).class, "record second id 8")
busy = tracker_dup.start(req8)
assert_rejected(busy, -32_600, 8, "second active request at direct boundary")
assert_equal(7, tracker_dup.active.id, "busy rejection keeps original active request")
assert_equal(false, tracker_dup.pending?, "busy rejection consumed pending 8")
assert_equal(Tracker::NotActive, tracker_dup.finish(8).class, "finish wrong id is no-op")
assert_equal(7, tracker_dup.active.id, "wrong finish keeps original active request")
assert_equal(Tracker::Released, tracker_dup.finish(7).class, "finish original id")
assert_equal(false, tracker_dup.active?, "original active released")
assert_equal(Tracker::NotActive, tracker_dup.finish(7).class, "second finish is no-op")
# The busy-rejected ID 8 left no history: it is accepted fresh.
assert_equal(Tracker::Recorded, tracker_dup.record(req8).class,
             "busy-rejected id 8 has no retained history")
tracker_dup.discard(req8)
assert_clear(tracker_dup, "discard frees the pending slot")

# --- owned immutable keys independent of caller mutation ----------------

mut_id = "mut".dup
mut_request = make_request(mut_id)
assert_equal(Tracker::Recorded, tracker.record(mut_request).class, "record mutable id")
assert_equal(Tracker::Started, tracker.start(mut_request).class, "start mutable id")
mut_id.replace("changed")
assert_equal("mut", tracker.active.id, "active id is an owned copy")
assert_equal(Tracker::NotActive, tracker.finish("changed").class, "mutated id does not match")
assert_equal(true, tracker.active?, "mutated id finish leaves active intact")
assert_equal(Tracker::Released, tracker.finish("mut").class, "original value releases active")

mut_token = "tok".dup
token_request = make_request(21)
assert_equal(Tracker::Recorded, tracker.record(token_request).class, "record token request")
started = tracker.start(token_request, progress_token: mut_token)
assert_equal(Tracker::Started, started.class, "start token request")
mut_token.replace("changed")
assert_equal("tok", tracker.active.progress_token, "active token is an owned copy")
cancel21 = classify_notification("notifications/cancelled", { "requestId" => 21 })
observed = tracker.route_notification(cancel21)
assert_equal(Tracker::CancellationObserved, observed.class, "owned token cancellation matches")
assert_equal(true, tracker.active.cancellation_requested?, "cancellation flag set")
tracker.finish(21)
assert_clear(tracker, "after token cancellation finish")

# --- unreadable and oversized IDs fail closed without state --------------

tracker_bad = Tracker.new
bad_float = make_request(1.5)
assert_rejected(tracker_bad.record(bad_float), -32_600, nil, "float id rejected")
assert_clear(tracker_bad, "float id rejected")

class SessionIdString < String
end
bad_subclass = make_request(SessionIdString.new("abc"))
assert_rejected(tracker_bad.record(bad_subclass), -32_600, nil, "String subclass id rejected")
assert_clear(tracker_bad, "subclass id rejected")

bad_encoding = "bad".dup.force_encoding("ASCII-8BIT")
bad_encoding_request = make_request(bad_encoding)
assert_rejected(tracker_bad.record(bad_encoding_request), -32_600, nil,
                 "unencodable id rejected")
assert_clear(tracker_bad, "unencodable id rejected")

# Per-ID bound at the direct seam matches the 1 MiB transport frame bound:
# the exact bound is accepted, one byte over is rejected -32600 with no id
# echoed, no state retained and no session close.
bound_id = "a" * Tracker::MAX_ID_BYTES
bound_request = make_request(bound_id)
assert_equal(Tracker::Recorded, tracker_bad.record(bound_request).class,
             "exact per-id bound accepted")
assert_rejected(tracker_bad.record(make_request("x")), -32_600, "x",
                "second pending rejected while bound id pending")
tracker_bad.discard(bound_request)
assert_clear(tracker_bad, "exact per-id bound discarded")

over_id = "a" * (Tracker::MAX_ID_BYTES + 1)
over_request = make_request(over_id)
assert_rejected(tracker_bad.record(over_request), -32_600, nil, "over-bound id rejected")
assert_clear(tracker_bad, "over-bound id rejected")
assert_equal(false, tracker_bad.closed?, "over-bound id never closes the tracker")

# The same per-ID bound applies to a direct-seam start: an over-bound ID
# is rejected -32600 with no id echoed and no state change, never an
# oversized-id echo.
assert_rejected(tracker_bad.start(over_request), -32_600, nil,
                "over-bound id rejected at start")
assert_clear(tracker_bad, "over-bound start leaves no state")
# A pending ID is not consumed by an over-bound stale start.
pending_keep = make_request(67)
assert_equal(Tracker::Recorded, tracker_bad.record(pending_keep).class,
             "record pending 67 before over-bound start")
assert_rejected(tracker_bad.start(over_request), -32_600, nil,
                "over-bound start rejected while 67 pending")
assert_equal(67, tracker_bad.pending_id, "over-bound start leaves pending 67 intact")
tracker_bad.discard(pending_keep)
assert_clear(tracker_bad, "discard pending 67")
# discard/finish with an over-bound ID are silent no-ops with no state.
assert_ignored(tracker_bad.discard(over_request), "over-bound discard is a no-op")
assert_equal(Tracker::NotActive, tracker_bad.finish(over_id).class,
             "over-bound finish is a no-op")
assert_clear(tracker_bad, "over-bound discard/finish leave no state")

# Envelope-invalid frames are not classified requests: tracker refuses them
# and creates no state.
invalid_frame = Envelope.process("{not json")
assert_equal(Envelope::Invalid, invalid_frame.class, "invalid frame classifies Invalid")
assert_raises(ArgumentError, "Invalid is not a classified Request") do
  tracker_bad.record(invalid_frame)
end
assert_clear(tracker_bad, "invalid frame never creates state")

# Wrong outcome classes are programmer errors in the open state too.
assert_raises(ArgumentError, "open record rejects non-Request class") do
  tracker_bad.record(make_notification("notifications/initialized"))
end
assert_raises(ArgumentError, "open start rejects non-Request class") do
  tracker_bad.start(make_notification("notifications/initialized"))
end
assert_raises(ArgumentError, "open route_notification rejects non-Notification class") do
  tracker_bad.route_notification(make_request(63))
end
assert_raises(ArgumentError, "open route_response rejects non-InboundResponse class") do
  tracker_bad.route_response(make_request(63))
end
assert_clear(tracker_bad, "wrong-class open calls create no state")

# start without record (or a second start after the pending ID was consumed)
# is rejected -32600 with no active work.
tracker_unrecorded = Tracker.new
unrecorded_req = make_request(60)
unrecorded = tracker_unrecorded.start(unrecorded_req)
assert_rejected(unrecorded, -32_600, 60, "start without record rejected")
assert_clear(tracker_unrecorded, "start without record creates no state")

# A stale start for a different ID leaves the pending ID intact.
pending_owner = make_request(65)
assert_equal(Tracker::Recorded, tracker_unrecorded.record(pending_owner).class,
             "record pending owner 65")
stale_start = tracker_unrecorded.start(make_request(66))
assert_rejected(stale_start, -32_600, 66, "stale start for different id rejected")
assert_equal(65, tracker_unrecorded.pending_id, "stale start leaves pending owner intact")
assert_equal(Tracker::Started, tracker_unrecorded.start(pending_owner).class,
             "pending owner still starts after stale start")
tracker_unrecorded.finish(65)

recorded_twice = Tracker.new
twice_req = make_request(61)
assert_equal(Tracker::Recorded, recorded_twice.record(twice_req).class, "record for double start")
assert_equal(Tracker::Started, recorded_twice.start(twice_req).class, "first start accepted")
recorded_twice.finish(61)
second_start = recorded_twice.start(twice_req)
assert_rejected(second_start, -32_600, 61, "second start with consumed pending ID rejected")
assert_clear(recorded_twice, "rejected second start creates no state")

# Defensive method_name guard: a non-plain / unencodable method_name fails
# closed -32600 without active work and the pending ID is consumed; no
# history is retained so the ID is recordable again.
tracker_bad_method = Tracker.new
bad_method_req = Envelope::Request.new(
  id: 62,
  method_name: SessionIdString.new("ping"),
  params: nil
)
assert_equal(Tracker::Recorded, tracker_bad_method.record(bad_method_req).class,
             "record request with subclass method_name")
bad_method = tracker_bad_method.start(bad_method_req)
assert_rejected(bad_method, -32_600, 62, "unreadable method_name rejected")
assert_clear(tracker_bad_method, "unreadable method_name creates no state")
assert_equal(Tracker::Recorded, tracker_bad_method.record(bad_method_req).class,
             "unreadable method_name ID is recordable again (no history)")
tracker_bad_method.discard(bad_method_req)

tracker_bad_method2 = Tracker.new
ascii_method_req = Envelope::Request.new(
  id: 63,
  method_name: "ping".dup.force_encoding("ASCII-8BIT"),
  params: nil
)
assert_equal(Tracker::Recorded, tracker_bad_method2.record(ascii_method_req).class,
             "record request with ASCII-8BIT method_name")
bad_method2 = tracker_bad_method2.start(ascii_method_req)
assert_rejected(bad_method2, -32_600, 63, "ASCII-8BIT method_name rejected")
assert_clear(tracker_bad_method2, "ASCII-8BIT method_name creates no state")

# --- bounded outstanding state, no cumulative history cap ----------------

# No cumulative count limit: substantially more than 4,096 resolved
# requests with cumulative ID bytes above 4 MiB leave no retained state
# and never close the session.
tracker_long = Tracker.new
i = 0
large_id = "L" * 4_096
while i < 4_200
  id = i < 1_100 ? "#{large_id}-#{i}" : i
  request = make_request(id)
  assert_equal(Tracker::Recorded, tracker_long.record(request).class,
               "long record #{i}")
  assert_equal(true, tracker_long.pending?, "long pending #{i}")
  assert_equal(Tracker::Started, tracker_long.start(request).class,
               "long start #{i}")
  assert_equal(false, tracker_long.pending?, "long pending consumed #{i}")
  assert_equal(Tracker::Released, tracker_long.finish(id).class,
               "long finish #{i}")
  assert_clear(tracker_long, "long resolved #{i}")
  i += 1
end
assert_equal(false, tracker_long.closed?, "long session stays open without cumulative cap")
# No retained completed-ID set: the very first IDs are fresh requests again.
assert_equal(Tracker::Recorded, tracker_long.record(make_request(0)).class,
             "early integer id 0 is fresh after long session")
assert_equal(Tracker::Started, tracker_long.start(make_request(0)).class,
             "early integer id 0 starts after long session")
tracker_long.finish(0)
early_string = "#{large_id}-0"
assert_equal(Tracker::Recorded, tracker_long.record(make_request(early_string)).class,
             "early large string id is fresh after long session")
tracker_long.discard(make_request(early_string))
assert_clear(tracker_long, "long session end")

# --- discard consumes the pending ID without active work ------------------

tracker_discard = Tracker.new
discard_req = make_request(52)
assert_equal(Tracker::Recorded, tracker_discard.record(discard_req).class,
             "record discard id")
assert_ignored(tracker_discard.discard(discard_req), "discard pending id")
assert_clear(tracker_discard, "discard leaves no outstanding state")
assert_rejected(tracker_discard.start(discard_req), -32_600, 52,
                "start after discard rejected")
assert_clear(tracker_discard, "rejected start after discard creates no state")
assert_ignored(tracker_discard.discard(discard_req), "second discard is a silent no-op")
# Issue #79: a discarded (answered) ID is not retained; reuse is a fresh request.
assert_equal(Tracker::Recorded, tracker_discard.record(discard_req).class,
             "discarded ID is recordable again (no history)")
tracker_discard.discard(discard_req)

# discard on an ID that was never recorded, an active ID, a finished ID or
# an unreadable ID is a silent no-op that mutates nothing.
assert_ignored(tracker_discard.discard(make_request(53)), "discard unrecorded id")
assert_ignored(tracker_discard.discard(make_request(1.5)),
               "discard non-string/integer id is a silent no-op")
assert_ignored(tracker_discard.discard(make_request("\xff".b)),
               "discard bad-encoding id is a silent no-op")
assert_clear(tracker_discard, "unrecorded discard mutates no state")
active_req = make_request(54)
assert_equal(Tracker::Recorded, tracker_discard.record(active_req).class, "record active id")
assert_equal(Tracker::Started, tracker_discard.start(active_req).class, "start active id")
assert_ignored(tracker_discard.discard(active_req), "discard does not touch an active record")
assert_equal(true, tracker_discard.active?, "active record survives discard")
# A pending ID belonging to another request is not touched by a stale discard.
other_req = make_request(55)
assert_equal(Tracker::Recorded, tracker_discard.record(other_req).class,
             "record pending 55 while 54 active")
assert_ignored(tracker_discard.discard(make_request(56)),
               "discard for different id is a no-op")
assert_equal(55, tracker_discard.pending_id, "stale discard leaves pending 55 intact")
tracker_discard.discard(other_req)
assert_equal(Tracker::Released, tracker_discard.finish(54).class, "finish after discard attempt")
assert_clear(tracker_discard, "finish after discard attempt")
assert_ignored(tracker_discard.discard(active_req), "discard after finish is a no-op")

assert_raises(ArgumentError, "open discard rejects non-Request class") do
  tracker_discard.discard(make_notification("notifications/initialized"))
end

tracker_discard.close
assert_ignored(tracker_discard.discard(make_request(52)), "discard on closed tracker ignored")
assert_raises(ArgumentError, "closed discard rejects non-Request class") do
  tracker_discard.discard(make_notification("notifications/initialized"))
end

# The token type is owned by the M1 payload validator (D-14); the tracker
# trusts the M1-admitted value. A non-String/Integer token passed directly
# is a programmer error (ArgumentError), not a wire -32602 rejection, and
# starts no active work; the pending ID is consumed.
tracker_bad_token = Tracker.new
bad_token_req = make_request(51)
assert_equal(Tracker::Recorded, tracker_bad_token.record(bad_token_req).class,
             "record bad-token request")
assert_raises(ArgumentError, "fractional progress token is a programmer error") do
  tracker_bad_token.start(bad_token_req, progress_token: 1.5)
end
assert_clear(tracker_bad_token, "bad token starts no active work and consumes pending")
assert_equal(Tracker::Recorded, tracker_bad_token.record(bad_token_req).class,
             "bad-token ID is recordable again (no history)")
tracker_bad_token.discard(bad_token_req)

# Repeated error paths release active exactly once and retain no state.
tracker_errors = Tracker.new
i = 0
while i < 100
  req = make_request(1000 + i)
  assert_equal(Tracker::Recorded, tracker_errors.record(req).class, "error-path record #{i}")
  assert_equal(Tracker::Started, tracker_errors.start(req).class, "error-path start #{i}")
  begin
    raise RuntimeError, "dispatch failure"
  rescue StandardError
    assert_equal(Tracker::Released, tracker_errors.finish(1000 + i).class,
                 "error-path finish #{i}")
  end
  assert_clear(tracker_errors, "error-path cleared #{i}")
  assert_equal(Tracker::NotActive, tracker_errors.finish(1000 + i).class,
               "error-path double finish is no-op #{i}")
  i += 1
end
assert_equal(Tracker::Recorded, tracker_errors.record(make_request(1000)).class,
             "error paths retain no completed-ID history")
tracker_errors.discard(make_request(1000))

# --- cancellation and progress routing ----------------------------------

tracker_cancel = Tracker.new
start_request(tracker_cancel, 1, "tools/call", "t1")

# Malformed / absent / unknown / type-mismatched cancellations are silent
# and change no state.
assert_ignored(tracker_cancel.route_notification(make_notification("notifications/cancelled", nil)),
               "cancelled absent params")
assert_ignored(tracker_cancel.route_notification(make_notification("notifications/cancelled", {})),
               "cancelled absent requestId")
assert_ignored(tracker_cancel.route_notification(make_notification("notifications/cancelled", [])),
               "cancelled non-object params")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => 1.5 })
               ), "cancelled float requestId")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => "1" })
               ), "cancelled string-vs-integer mismatch")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => 99 })
               ), "cancelled unknown id")
assert_equal(1, tracker_cancel.active.id, "ignored cancellations keep active request")
assert_equal(false, tracker_cancel.active.cancellation_requested?,
             "ignored cancellations do not set cancellation flag")

# Matching cancellation observes the active non-cancellable operation but
# never releases it; duplicate cancellation is silent and changes no state.
observed = tracker_cancel.route_notification(
  classify_notification("notifications/cancelled", { "requestId" => 1, "reason" => "user" })
)
assert_equal(Tracker::CancellationObserved, observed.class, "matching cancellation observed")
assert_equal("non-cancellable", observed.execution_policy, "cancellation execution policy")
assert_equal(1, observed.active.id, "cancellation outcome carries active id")
assert_equal(true, tracker_cancel.active.cancellation_requested?, "cancellation flag set")
assert_equal(true, tracker_cancel.active?, "cancellation never releases live work")
dup_cancel = tracker_cancel.route_notification(
  make_notification("notifications/cancelled", { "requestId" => 1 })
)
assert_ignored(dup_cancel, "duplicate cancellation ignored")

# notifications/progress is silent regardless of shape and never mutates
# the active request or its token.
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/progress",
                                   { "progressToken" => "t1", "progress" => 0.5, "total" => 1.0 })
               ), "progress notification with active token")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/progress", { "progressToken" => "other" })
               ), "progress notification with different token")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/progress", nil)
               ), "progress notification without params")
assert_ignored(tracker_cancel.route_notification(make_notification("notifications/initialized", {})),
               "initialized notification ignored")
assert_ignored(tracker_cancel.route_notification(make_notification("unknown/notification", {})),
               "unknown notification ignored")
assert_equal("t1", tracker_cancel.active.progress_token, "progress notification keeps token")
assert_equal(true, tracker_cancel.active.cancellation_requested?,
             "progress notification keeps cancellation state")

# Cancellation of initialize is silent and changes no state.
tracker_init = Tracker.new
start_request(tracker_init, 2, "initialize")
assert_ignored(tracker_init.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => 2 })
               ), "initialize cancellation ignored")
assert_equal(false, tracker_init.active.cancellation_requested?,
             "initialize cancellation sets no flag")
assert_equal(true, tracker_init.active?, "initialize cancellation never releases work")
tracker_init.finish(2)

# Late/stale cancellation after the reply is flushed is ignored; token reuse
# after completion is permitted.
assert_equal(Tracker::Released, tracker_cancel.finish(1).class, "finish cancelled active")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => 1 })
               ), "stale cancellation after finish ignored")
assert_ignored(tracker_cancel.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => 1 })
               ), "duplicate stale cancellation ignored")
assert_clear(tracker_cancel, "stale cancellation creates no state")

reuse_req = make_request(3)
assert_equal(Tracker::Recorded, tracker_cancel.record(reuse_req).class, "record token reuse request")
reused = tracker_cancel.start(reuse_req, progress_token: "t1")
assert_equal(Tracker::Started, reused.class, "token reuse after completion permitted")
assert_equal("t1", tracker_cancel.active.progress_token, "reused token stored")
tracker_cancel.finish(3)

# --- inbound response consumption ---------------------------------------

tracker_response = Tracker.new
start_request(tracker_response, 20, "tools/call", "resp-token")
well_formed_response = classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {} })
assert_ignored(tracker_response.route_response(well_formed_response),
               "well-formed unsolicited response consumed")
malformed_response = classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {}, "error" => {} })
assert_ignored(tracker_response.route_response(malformed_response),
               "malformed response-shaped frame consumed")
assert_equal(20, tracker_response.active.id, "response consumption leaves active request intact")
assert_equal("resp-token", tracker_response.active.progress_token,
             "response consumption leaves active token intact")
assert_equal(false, tracker_response.pending?, "response consumption mutates no pending state")
tracker_response.finish(20)
assert_clear(tracker_response, "response tracker end")

# --- close clears all session state -------------------------------------

tracker_close = Tracker.new
start_request(tracker_close, 30, "ping", "close-token")
pending_req = make_request(31)
assert_equal(Tracker::Recorded, tracker_close.record(pending_req).class, "record pending before close")
assert_equal(31, tracker_close.pending_id, "pending id set before close")
tracker_close.close
assert_equal(true, tracker_close.closed?, "close marks tracker closed")
assert_equal(false, tracker_close.active?, "close clears active")
assert_equal(false, tracker_close.pending?, "close clears pending")
assert_equal(nil, tracker_close.pending_id, "close clears pending id")
assert_equal(Tracker::NotActive, tracker_close.finish(30).class, "finish after close is no-op")
assert_equal(Tracker::Closed, tracker_close.record(make_request(32)).class, "record after close rejected")
assert_equal(Tracker::Closed, tracker_close.start(make_request(30)).class, "start after close rejected")
assert_ignored(tracker_close.route_notification(
                 make_notification("notifications/cancelled", { "requestId" => 30 })
               ), "notification after close ignored")
assert_ignored(tracker_close.route_response(
                 classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {} })
               ), "response after close ignored")

# Wrong outcome classes are programmer errors in every state, including
# closed (the class guard runs before the closed check).
assert_raises(ArgumentError, "closed record rejects non-Request class") do
  tracker_close.record(make_notification("notifications/initialized"))
end
assert_raises(ArgumentError, "closed start rejects non-Request class") do
  tracker_close.start(make_notification("notifications/initialized"))
end
assert_raises(ArgumentError, "closed route_notification rejects non-Notification class") do
  tracker_close.route_notification(make_request(32))
end
assert_raises(ArgumentError, "closed route_response rejects non-InboundResponse class") do
  tracker_close.route_response(make_request(32))
end

# A new connection starts empty and accepts an ID used on the previous one.
fresh = Tracker.new
assert_clear(fresh, "new tracker after close starts empty")
start_request(fresh, 30)
fresh.finish(30)
assert_clear(fresh, "fresh tracker end")

puts "request_tracker: PASS"
