# frozen_string_literal: true

# Product contract test for RubyMCP::Session::RequestTracker (M2-C,
# issue #42). Re-derives docs/server-contract.md "Execution and request
# accounting" as authored deterministic assertions against the actual
# product tracker. Transport, lifecycle, registry and dispatch are out
# of scope: the tracker is exercised directly at the session boundary.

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

# --- initial state ------------------------------------------------------

tracker = Tracker.new
assert_equal(false, tracker.active?, "new tracker has no active request")
assert_equal(nil, tracker.active, "new tracker active is nil")
assert_equal(0, tracker.seen_count, "new tracker seen_count is 0")
assert_equal(0, tracker.seen_bytes, "new tracker seen_bytes is 0")
assert_equal(false, tracker.closed?, "new tracker is open")

# --- exact ID identity, distinctness and completed-ID reuse policy -----

distinct_ids = [0, -3, 9_007_199_254_740_993, -9_007_199_254_740_993,
                123_456_789_012_345_678_901_234_567_890,
                "", "0", "req-1", "日本語"]
expected_bytes = 0
distinct_ids.each do |id|
  request = make_request(id)
  recorded = tracker.record(request)
  assert_equal(Tracker::Recorded, recorded.class, "record distinct id #{id.inspect}")
  assert_equal(id, recorded.id, "recorded id preserved #{id.inspect}")
  started = tracker.start(request)
  assert_equal(Tracker::Started, started.class, "start distinct id #{id.inspect}")
  assert_equal(id, started.active.id, "active id preserved #{id.inspect}")
  assert_equal("ping", started.active.method_name, "active method preserved")
  released = tracker.finish(id)
  assert_equal(Tracker::Released, released.class, "finish distinct id #{id.inspect}")
  assert_equal(id, released.active.id, "released id preserved #{id.inspect}")
  assert_equal(false, tracker.active?, "finish releases active #{id.inspect}")
  assert_equal(true, tracker.seen?(id), "seen history retains #{id.inspect}")
  expected_bytes += id.is_a?(String) ? id.bytesize : id.to_s.bytesize

  again = tracker.record(request)
  assert_rejected(again, -32_600, id, "completed-ID reuse rejected #{id.inspect}")
end
assert_equal(distinct_ids.length, tracker.seen_count, "seen_count counts distinct IDs")
assert_equal(expected_bytes, tracker.seen_bytes, "seen_bytes counts owned ID bytes")

# String "0" and integer 0 are distinct, as are negative and large integers.
tracker_zero = Tracker.new
start_request(tracker_zero, "0")
tracker_zero.finish("0")
start_request(tracker_zero, 0)
tracker_zero.finish(0)
assert_equal(2, tracker_zero.seen_count, "string 0 and integer 0 are distinct IDs")

# Duplicate in-flight ID is rejected -32600 and the original stays tracked.
tracker_dup = Tracker.new
req7 = make_request(7)
assert_equal(Tracker::Recorded, tracker_dup.record(req7).class, "record in-flight id 7")
assert_equal(Tracker::Started, tracker_dup.start(req7).class, "start in-flight id 7")
dup7 = tracker_dup.record(req7)
assert_rejected(dup7, -32_600, 7, "duplicate in-flight ID")
assert_equal(true, tracker_dup.active?, "duplicate leaves active tracked")
assert_equal(7, tracker_dup.active.id, "duplicate leaves original active id")

# A second active request at the direct session boundary is rejected -32600
# without altering the first; the new classified ID still consumes history.
req8 = make_request(8)
assert_equal(Tracker::Recorded, tracker_dup.record(req8).class, "record second id 8")
busy = tracker_dup.start(req8)
assert_rejected(busy, -32_600, 8, "second active request at direct boundary")
assert_equal(7, tracker_dup.active.id, "busy rejection keeps original active request")
assert_equal(true, tracker_dup.seen?(8), "classified busy ID consumed history budget")
assert_equal(Tracker::NotActive, tracker_dup.finish(8).class, "finish wrong id is no-op")
assert_equal(7, tracker_dup.active.id, "wrong finish keeps original active request")
assert_equal(Tracker::Released, tracker_dup.finish(7).class, "finish original id")
assert_equal(false, tracker_dup.active?, "original active released")
assert_equal(Tracker::NotActive, tracker_dup.finish(7).class, "second finish is no-op")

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

# --- unreadable IDs fail closed without creating active state -----------

tracker_bad = Tracker.new
bad_float = make_request(1.5)
assert_rejected(tracker_bad.record(bad_float), -32_600, nil, "float id rejected")
assert_equal(0, tracker_bad.seen_count, "unreadable float id adds no history")

class SessionIdString < String
end
bad_subclass = make_request(SessionIdString.new("abc"))
assert_rejected(tracker_bad.record(bad_subclass), -32_600, nil, "String subclass id rejected")
assert_equal(0, tracker_bad.seen_count, "unreadable subclass id adds no history")

bad_encoding = "bad".dup.force_encoding("ASCII-8BIT")
bad_encoding_request = make_request(bad_encoding)
assert_rejected(tracker_bad.record(bad_encoding_request), -32_600, nil,
                 "unencodable id rejected")
assert_equal(0, tracker_bad.seen_count, "unreadable encoding id adds no history")
assert_equal(false, tracker_bad.active?, "unreadable id never creates active state")

# Envelope-invalid frames are not classified requests: tracker refuses them
# and creates no active record.
invalid_frame = Envelope.process("{not json")
assert_equal(Envelope::Invalid, invalid_frame.class, "invalid frame classifies Invalid")
assert_raises(ArgumentError, "Invalid is not a classified Request") do
  tracker_bad.record(invalid_frame)
end
assert_equal(false, tracker_bad.active?, "invalid frame never creates active state")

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
assert_equal(false, tracker_bad.active?, "wrong-class open calls create no active state")

# start without record (or a second start after the pending ID was consumed)
# is rejected -32600 with no active work.
tracker_unrecorded = Tracker.new
unrecorded_req = make_request(60)
unrecorded = tracker_unrecorded.start(unrecorded_req)
assert_rejected(unrecorded, -32_600, 60, "start without record rejected")
assert_equal(false, tracker_unrecorded.active?, "start without record creates no active work")
assert_equal(0, tracker_unrecorded.seen_count, "start without record adds no history")

recorded_twice = Tracker.new
twice_req = make_request(61)
assert_equal(Tracker::Recorded, recorded_twice.record(twice_req).class, "record for double start")
assert_equal(Tracker::Started, recorded_twice.start(twice_req).class, "first start accepted")
recorded_twice.finish(61)
second_start = recorded_twice.start(twice_req)
assert_rejected(second_start, -32_600, 61, "second start with consumed pending ID rejected")
assert_equal(false, recorded_twice.active?, "rejected second start creates no active work")

# Defensive method_name guard: a non-plain / unencodable method_name fails
# closed -32600 without active work and the recorded ID stays consumed.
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
assert_equal(false, tracker_bad_method.active?, "unreadable method_name creates no active work")
assert_equal(true, tracker_bad_method.seen?(62), "unreadable method_name ID stays consumed")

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
assert_equal(false, tracker_bad_method2.active?, "ASCII-8BIT method_name creates no active work")

# --- bounded seen-ID history -------------------------------------------

# Count limit: 4,096 distinct classified request IDs, no eviction.
tracker_count = Tracker.new
i = 0
while i < 4096
  request = make_request(i)
  assert_equal(Tracker::Recorded, tracker_count.record(request).class,
               "record id #{i} within count limit")
  assert_equal(Tracker::Started, tracker_count.start(request).class,
               "start id #{i} within count limit")
  assert_equal(Tracker::Released, tracker_count.finish(i).class,
               "finish id #{i} within count limit")
  i += 1
end
assert_equal(4096, tracker_count.seen_count, "count limit reached exactly")
limit_over = tracker_count.record(make_request(4096))
assert_rejected(limit_over, -32_600, 4096, "count limit exceeded")
assert_equal(true, limit_over.close_after_flush?, "count limit requests close after flush")
assert_equal(4096, tracker_count.seen_count, "count limit rejection adds no history")
assert_equal(false, tracker_count.active?, "count limit rejection starts no active work")

# Byte limit: exact 4 MiB is allowed; the next byte fails with -32600 and
# close_after_flush, before active work starts.
tracker_bytes = Tracker.new
half_a = "a" * 2_097_152
half_b = "b" * 2_097_152
assert_equal(Tracker::Recorded, tracker_bytes.record(make_request(half_a)).class,
             "record first 2 MiB id")
assert_equal(Tracker::Recorded, tracker_bytes.record(make_request(half_b)).class,
             "record second 2 MiB id at exact byte limit")
assert_equal(4_194_304, tracker_bytes.seen_bytes, "seen bytes equal exact 4 MiB")
over_bytes = tracker_bytes.record(make_request("c"))
assert_rejected(over_bytes, -32_600, "c", "byte limit exceeded")
assert_equal(true, over_bytes.close_after_flush?, "byte limit requests close after flush")
assert_equal(4_194_304, tracker_bytes.seen_bytes, "byte limit rejection adds no history")
assert_equal(false, tracker_bytes.active?, "byte limit rejection starts no active work")

# Burn-on-reject: a recorded request that is never started still consumes
# history and cannot be reused.
tracker_burn = Tracker.new
burn_req = make_request(50)
assert_equal(Tracker::Recorded, tracker_burn.record(burn_req).class, "record burn-on-reject id")
assert_equal(1, tracker_burn.seen_count, "recorded ID consumes history")
assert_rejected(tracker_burn.record(burn_req), -32_600, 50, "recorded ID cannot be reused")
assert_equal(false, tracker_burn.active?, "record alone does not start active work")

# --- discard consumes the pending ID without active work ------------------

# A request answered without active work (lifecycle or pre-dispatch
# rejection) consumes its pending ID exactly once: a later start on the
# same request is rejected, never Started.
tracker_discard = Tracker.new
discard_req = make_request(52)
assert_equal(Tracker::Recorded, tracker_discard.record(discard_req).class,
             "record discard id")
assert_ignored(tracker_discard.discard(discard_req), "discard pending id")
assert_equal(false, tracker_discard.active?, "discard starts no active work")
assert_rejected(tracker_discard.start(discard_req), -32_600, 52,
                "start after discard rejected")
assert_equal(false, tracker_discard.active?, "rejected start after discard creates no work")
assert_ignored(tracker_discard.discard(discard_req), "second discard is a silent no-op")
assert_equal(true, tracker_discard.seen?(52), "discarded ID stays in seen history")
assert_rejected(tracker_discard.record(discard_req), -32_600, 52,
                "discarded ID cannot be reused")

# discard on an ID that was never recorded, an active ID, a finished ID or
# an unreadable ID is a silent no-op that mutates nothing.
assert_ignored(tracker_discard.discard(make_request(53)), "discard unrecorded id")
assert_ignored(tracker_discard.discard(make_request(1.5)),
               "discard non-string/integer id is a silent no-op")
assert_ignored(tracker_discard.discard(make_request("\xff".b)),
               "discard bad-encoding id is a silent no-op")
assert_equal(1, tracker_discard.seen_count, "unrecorded discard mutates no history")
active_req = make_request(54)
assert_equal(Tracker::Recorded, tracker_discard.record(active_req).class, "record active id")
assert_equal(Tracker::Started, tracker_discard.start(active_req).class, "start active id")
assert_ignored(tracker_discard.discard(active_req), "discard does not touch an active record")
assert_equal(true, tracker_discard.active?, "active record survives discard")
assert_equal(Tracker::Released, tracker_discard.finish(54).class, "finish after discard attempt")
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
# starts no active work; the recorded ID stays consumed.
tracker_bad_token = Tracker.new
bad_token_req = make_request(51)
assert_equal(Tracker::Recorded, tracker_bad_token.record(bad_token_req).class,
             "record bad-token request")
assert_raises(ArgumentError, "fractional progress token is a programmer error") do
  tracker_bad_token.start(bad_token_req, progress_token: 1.5)
end
assert_equal(false, tracker_bad_token.active?, "bad token starts no active work")
assert_equal(true, tracker_bad_token.seen?(51), "bad token request still consumed history")
assert_rejected(tracker_bad_token.record(bad_token_req), -32_600, 51,
                "bad-token ID cannot be reused")

# Repeated error paths release active exactly once and retain seen history.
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
  assert_equal(false, tracker_errors.active?, "error-path active released #{i}")
  assert_equal(Tracker::NotActive, tracker_errors.finish(1000 + i).class,
               "error-path double finish is no-op #{i}")
  i += 1
end
assert_equal(100, tracker_errors.seen_count, "error paths retain seen history")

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
assert_equal(false, tracker_cancel.active?, "stale cancellation creates no active work")
assert_equal(1, tracker_cancel.seen_count, "stale cancellation mutates no history")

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
assert_equal(true, tracker_response.seen?(20), "response consumption mutates no history")
tracker_response.finish(20)

# --- close clears all session state -------------------------------------

tracker_close = Tracker.new
start_request(tracker_close, 30, "ping", "close-token")
pending_req = make_request(31)
assert_equal(Tracker::Recorded, tracker_close.record(pending_req).class, "record pending before close")
tracker_close.close
assert_equal(true, tracker_close.closed?, "close marks tracker closed")
assert_equal(false, tracker_close.active?, "close clears active")
assert_equal(0, tracker_close.seen_count, "close clears seen count")
assert_equal(0, tracker_close.seen_bytes, "close clears seen bytes")
assert_equal(false, tracker_close.seen?(30), "close clears seen lookup")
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

# A new connection starts empty.
fresh = Tracker.new
assert_equal(0, fresh.seen_count, "new tracker after close starts empty")
assert_equal(false, fresh.active?, "new tracker after close has no active request")
start_request(fresh, 30)
fresh.finish(30)

puts "request_tracker: PASS"
