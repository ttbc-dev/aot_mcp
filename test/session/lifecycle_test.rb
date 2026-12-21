# frozen_string_literal: true

# Product contract test for RubyMCP::Session::Lifecycle (M2-B, issue
# #41). Re-derives docs/server-contract.md "Lifecycle and method
# admission" as authored deterministic assertions against the actual
# product lifecycle. Transport, registry, request tracking and dispatch
# are out of scope: the lifecycle is exercised directly at the session
# boundary.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"

Lifecycle = RubyMCP::Session::Lifecycle
Envelope = RubyMCP::Protocol::Envelope
Payload = RubyMCP::Protocol::Payload

SERVER_INFO = { "name" => "demo-server", "version" => "1.0.0" }

def classify_request(id, method, params = :absent)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params == :absent
  outcome = Envelope.classify(frame)
  assert_equal(Envelope::Request, outcome.class, "fixture request classifies")
  outcome
end

def classify_notification(method, params = :absent)
  frame = { "jsonrpc" => "2.0", "method" => method }
  frame["params"] = params unless params == :absent
  outcome = Envelope.classify(frame)
  assert_equal(Envelope::Notification, outcome.class, "fixture notification classifies")
  outcome
end

def classify_response(frame)
  outcome = Envelope.classify(frame)
  assert_equal(Envelope::InboundResponse, outcome.class, "fixture response classifies")
  outcome
end

def valid_init_params(version = "2025-11-25", client_name = "client", extra_caps = nil)
  caps = {}
  caps["roots"] = { "listChanged" => true }
  caps["x-custom"] = extra_caps unless extra_caps.nil?
  {
    "protocolVersion" => version,
    "capabilities" => caps,
    "clientInfo" => { "name" => client_name, "version" => "2.0.0" }
  }
end

def assert_error(outcome, code, id, label, message = nil)
  assert_equal(Lifecycle::Error, outcome.class, "#{label}: Error outcome")
  assert_equal(code, outcome.code, "#{label}: error code")
  assert_equal(id, outcome.id, "#{label}: id preserved")
  if message.nil?
    assert_equal(nil, outcome.message, "#{label}: default message")
  else
    assert_equal(message, outcome.message, "#{label}: explicit message")
  end
end

def assert_silent(outcome, label)
  assert_equal(Lifecycle::Silent, outcome.class, "#{label}: Silent outcome")
  assert_equal(true, outcome.silent?, "#{label}: silent")
end

def assert_admitted(outcome, label)
  assert_equal(Lifecycle::Admitted, outcome.class, "#{label}: Admitted outcome")
  assert_equal(true, outcome.accepted?, "#{label}: accepted")
end

def new_lifecycle(instructions = "Call tools carefully")
  Lifecycle.new(server_info: SERVER_INFO, instructions: instructions)
end

def commit_valid_initialize(lifecycle, id = 1, params = valid_init_params)
  outcome = lifecycle.admit_request(classify_request(id, "initialize", params))
  assert_equal(Lifecycle::InitializePending, outcome.class, "fixture initialize pending")
  assert_equal(true, lifecycle.commit_initialize(outcome), "fixture commit initialize")
  outcome
end

# --- construction and initial state ------------------------------------

assert_equal(-32_603, Envelope::INTERNAL_ERROR,
             "defensive internal-error code is the pinned M1 constant")

lifecycle = new_lifecycle
assert_equal(:fresh, lifecycle.state, "new lifecycle is fresh")
assert_equal(true, lifecycle.fresh?, "fresh? true")
assert_equal(false, lifecycle.initialize_accepted?, "initialize_accepted? false")
assert_equal(false, lifecycle.ready?, "ready? false")
assert_equal(false, lifecycle.closed?, "closed? false")
assert_equal(nil, lifecycle.negotiated_version, "negotiated_version nil before initialize")
assert_equal(nil, lifecycle.client_info, "client_info nil before initialize")
assert_equal(nil, lifecycle.client_capabilities, "client_capabilities nil before initialize")

# server_info/instructions are validated eagerly through M1 and bounded.
assert_raises(ArgumentError, "invalid server_info fails at construction") do
  Lifecycle.new(server_info: { "name" => "missing-version" })
end
assert_raises(ArgumentError, "invalid instructions fails at construction") do
  Lifecycle.new(server_info: SERVER_INFO, instructions: 5)
end
assert_raises(ArgumentError, "oversized initialize result fails at construction") do
  Lifecycle.new(server_info: SERVER_INFO, instructions: "x" * 1_100_000)
end

# --- fresh state admission table ---------------------------------------

fresh = new_lifecycle

# ping serves EmptyResult in fresh without changing state.
ping_out = fresh.admit_request(classify_request(0, "ping"))
assert_equal(Lifecycle::Result, ping_out.class, "fresh ping Result")
assert_equal({}, ping_out.result.to_h, "fresh ping EmptyResult is {}")
assert_equal(:fresh, fresh.state, "fresh ping leaves state unchanged")

# ping params are validated via M1: bad params -> -32602 exact ID.
assert_error(fresh.admit_request(classify_request("bad-ping", "ping", { "_meta" => 5 })),
             -32_602, "bad-ping", "fresh ping non-object params")
assert_error(fresh.admit_request(classify_request(-3, "ping", { "_meta" => { "progressToken" => 1.5 } })),
             -32_602, -3, "fresh ping fractional progressToken")
assert_equal(:fresh, fresh.state, "invalid ping leaves state unchanged")

# tools/list and tools/call are served pre-init (pc-req-preinit).
list_out = fresh.admit_request(classify_request("list-1", "tools/list", {}))
assert_admitted(list_out, "fresh tools/list")
call_out = fresh.admit_request(classify_request(9_007_199_254_740_993, "tools/call",
                                                { "name" => "echo", "arguments" => {} }))
assert_admitted(call_out, "fresh tools/call")
assert_equal(:fresh, fresh.state, "pre-init serving leaves state unchanged")

# Unknown request and notification-only method with ID -> -32601 exact ID.
assert_error(fresh.admit_request(classify_request("", "nope/method")),
             -32_601, "", "unknown request empty-string id")
assert_error(fresh.admit_request(classify_request(12, "notifications/initialized")),
             -32_601, 12, "notification-only method with id")
assert_error(fresh.admit_request(classify_request(13, "notifications/cancelled", { "requestId" => 1 })),
             -32_601, 13, "cancelled notification method with id")
assert_equal(:fresh, fresh.state, "unknown/notification-only requests leave state unchanged")

# Notifications and response-shaped frames are silent and never mutate.
assert_silent(fresh.route_notification(classify_notification("notifications/initialized")),
              "premature initialized notification in fresh")
assert_silent(fresh.route_notification(classify_notification("notifications/initialized", { "_meta" => 5 })),
              "malformed initialized notification in fresh")
assert_silent(fresh.route_notification(classify_notification("initialize", valid_init_params)),
              "id-less initialize request is a silent notification")
assert_silent(fresh.route_notification(classify_notification("unknown/notification", {})),
              "unknown notification")
assert_silent(fresh.route_response(classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {} })),
              "inbound response in fresh")
assert_silent(fresh.route_response(classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {}, "error" => {} })),
              "malformed response-shaped frame in fresh")
assert_equal(:fresh, fresh.state, "notifications/responses leave fresh state unchanged")

# --- valid initialize, commit and negotiation ---------------------------

# A valid initialize does not mutate state until the reply write/flush is
# confirmed through commit_initialize.
init_lifecycle = new_lifecycle
init_frame = {
  "jsonrpc" => "2.0",
  "id" => "init-1",
  "method" => "initialize",
  "params" => valid_init_params("2025-11-25", "client-A", { "enabled" => true })
}
init_request = Envelope.classify(init_frame)
assert_equal(Envelope::Request, init_request.class, "initialize request classifies")
pending = init_lifecycle.admit_request(init_request)
assert_equal(Lifecycle::InitializePending, pending.class, "valid initialize pending")
assert_equal(:fresh, init_lifecycle.state, "admit initialize does not mutate state before commit")
assert_equal(nil, init_lifecycle.negotiated_version, "negotiated_version unset before commit")
assert_equal("2025-11-25", pending.negotiated_version, "pending negotiated version")
assert_equal("2025-11-25", pending.offered_version, "pending offered version")
assert_equal("client-A", pending.client_info["name"], "pending client_info name")
assert_equal("2.0.0", pending.client_info["version"], "pending client_info version")
assert_equal({ "enabled" => true }, pending.client_capabilities["x-custom"],
             "pending client capabilities include unknown extension")

result = pending.result
assert_equal("2025-11-25", result.protocol_version, "initialize result protocolVersion")
assert_equal({ "tools" => {} }, result.capabilities, "initialize result capabilities exactly tools")
assert_equal("demo-server", result.server_info.name, "initialize result serverInfo")
assert_equal("Call tools carefully", result.instructions, "initialize result instructions")
result_hash = result.to_h
assert_equal("2025-11-25", result_hash["protocolVersion"], "result to_h protocolVersion")
assert_equal({ "tools" => {} }, result_hash["capabilities"], "result to_h capabilities")
assert_equal(false, result_hash.key?("logging"), "no unsupported capability advertised")

# Caller mutation of nested initialize params after admission cannot change
# the pending/lifecycle owned copies.
init_frame["params"]["capabilities"]["roots"]["listChanged"] = false
init_frame["params"]["clientInfo"]["name"] = "mutated"
assert_equal("client-A", pending.client_info["name"], "pending client_info is owned")
assert_equal(true, pending.client_capabilities["roots"]["listChanged"],
             "pending client capabilities are owned deep copies")

assert_equal(false, init_lifecycle.commit_initialize("not-a-pending-outcome"),
             "commit rejects a foreign object")
assert_equal(:fresh, init_lifecycle.state, "rejected commit leaves state fresh")
assert_equal(true, init_lifecycle.commit_initialize(pending), "commit valid pending")
assert_equal(:initialize_accepted, init_lifecycle.state, "state enters initialize_accepted")
assert_equal(true, init_lifecycle.initialize_accepted?, "initialize_accepted? true")
assert_equal("2025-11-25", init_lifecycle.negotiated_version, "negotiated version captured")
assert_equal("client-A", init_lifecycle.client_info["name"], "client info captured")
assert_equal("2.0.0", init_lifecycle.client_info["version"], "client version captured")
assert_equal({ "enabled" => true }, init_lifecycle.client_capabilities["x-custom"],
             "client capabilities captured")
assert_equal(true, init_lifecycle.client_info.frozen?, "client_info frozen")
assert_equal(true, init_lifecycle.client_capabilities.frozen?, "client_capabilities frozen")
assert_equal(true, init_lifecycle.client_capabilities["x-custom"].frozen?,
             "nested client capabilities frozen")
assert_equal(false, init_lifecycle.commit_initialize(pending), "second commit is a no-op")
assert_equal(:initialize_accepted, init_lifecycle.state, "second commit leaves state")

# Unsupported offered versions still negotiate 2025-11-25 (D-12).
old_lifecycle = new_lifecycle
old_pending = old_lifecycle.admit_request(
  classify_request(2, "initialize", valid_init_params("1999-01-01", "old-client"))
)
assert_equal(Lifecycle::InitializePending, old_pending.class, "unsupported offered version accepted")
assert_equal("1999-01-01", old_pending.offered_version, "offered version preserved")
assert_equal("2025-11-25", old_pending.negotiated_version, "negotiated version is single supported")
assert_equal("2025-11-25", old_pending.result.to_h["protocolVersion"],
             "result never echoes unsupported offered version")
assert_equal({ "tools" => {} }, old_pending.result.to_h["capabilities"],
             "unsupported version result capabilities")
assert_equal(true, old_lifecycle.commit_initialize(old_pending), "old-client commit accepted")

# Invalid initialize payload in fresh -> -32602 exact ID, state unchanged.
invalid_init = new_lifecycle
assert_error(invalid_init.admit_request(classify_request(3, "initialize", { "protocolVersion" => "2025-11-25" })),
             -32_602, 3, "initialize missing capabilities/clientInfo")
assert_error(invalid_init.admit_request(classify_request("init-null", "initialize", nil)),
             -32_602, "init-null", "initialize params nil")
assert_error(invalid_init.admit_request(classify_request(4, "initialize",
                                                        valid_init_params.merge("_meta" => { "progressToken" => 1.5 }))),
             -32_602, 4, "initialize fractional progressToken")
assert_equal(:fresh, invalid_init.state, "invalid initialize leaves state fresh")
assert_equal(nil, invalid_init.negotiated_version, "invalid initialize captures no version")
assert_equal(nil, invalid_init.client_info, "invalid initialize captures no client info")

# A failed write closes the session and never enters accepted.
write_fail = new_lifecycle
write_pending = write_fail.admit_request(
  classify_request(5, "initialize", valid_init_params)
)
assert_equal(Lifecycle::InitializePending, write_pending.class, "write-fail pending initialize")
write_fail.close
assert_equal(true, write_fail.closed?, "write failure close marks closed")
assert_equal(:closed, write_fail.state, "write failure close state")
assert_equal(false, write_fail.commit_initialize(write_pending),
             "commit after close never enters accepted")
assert_equal(:closed, write_fail.state, "commit after close keeps closed")
assert_equal(nil, write_fail.client_info, "closed lifecycle captures no client info")

# --- initialize_accepted -> ready and duplicate initialize --------------

accepted = new_lifecycle
accepted_pending = commit_valid_initialize(accepted, 10, valid_init_params("2025-11-25", "client-B"))
assert_equal(:initialize_accepted, accepted.state, "accepted fixture state")

# Duplicate initialize (valid or invalid payload) is -32600 with the exact
# ID and the contract message; client info/capabilities are not replaced.
assert_error(accepted.admit_request(classify_request(0, "initialize", valid_init_params("2025-11-25", "replacement"))),
             -32_600, 0, "duplicate initialize valid payload", "Server already initialized")
assert_error(accepted.admit_request(classify_request("dup", "initialize", { "protocolVersion" => "2025-11-25" })),
             -32_600, "dup", "duplicate initialize invalid payload", "Server already initialized")
assert_error(accepted.admit_request(classify_request(-9_007_199_254_740_993, "initialize", nil)),
             -32_600, -9_007_199_254_740_993, "duplicate initialize null params",
             "Server already initialized")
assert_equal(:initialize_accepted, accepted.state, "duplicate initialize leaves state")
assert_equal("client-B", accepted.client_info["name"], "duplicate initialize keeps client info")
assert_equal(true, accepted_pending.client_capabilities["roots"]["listChanged"],
             "duplicate initialize keeps client capabilities")

# ping and tools admission work in initialize_accepted.
ping_accepted = accepted.admit_request(classify_request("ping-a", "ping"))
assert_equal(Lifecycle::Result, ping_accepted.class, "accepted ping Result")
assert_equal({}, ping_accepted.result.to_h, "accepted ping result")
assert_admitted(accepted.admit_request(classify_request("list-a", "tools/list")), "accepted tools/list")
assert_admitted(accepted.admit_request(classify_request("call-a", "tools/call", { "name" => "echo" })),
                "accepted tools/call")
assert_equal(:initialize_accepted, accepted.state, "accepted ping/tools leave state")

# Invalid initialized payload is silent and leaves accepted unchanged.
assert_silent(accepted.route_notification(classify_notification("notifications/initialized", { "_meta" => 5 })),
              "invalid initialized notification in accepted")
assert_equal(:initialize_accepted, accepted.state, "invalid initialized leaves accepted")

# Valid notifications/initialized moves accepted -> ready silently.
assert_silent(accepted.route_notification(classify_notification("notifications/initialized")),
              "valid initialized notification in accepted")
assert_equal(:ready, accepted.state, "valid initialized enters ready")
assert_equal(true, accepted.ready?, "ready? true")
assert_equal("2025-11-25", accepted.negotiated_version, "ready keeps negotiated version")
assert_equal("client-B", accepted.client_info["name"], "ready keeps client info")

# Duplicate initialized notification in ready is ignored silently.
assert_silent(accepted.route_notification(classify_notification("notifications/initialized", {})),
              "duplicate initialized notification in ready")
assert_equal(:ready, accepted.state, "duplicate initialized keeps ready")

# --- ready state admission table ----------------------------------------

ready = new_lifecycle
commit_valid_initialize(ready, 20, valid_init_params("2025-11-25", "client-C"))
assert_silent(ready.route_notification(classify_notification("notifications/initialized")),
              "ready fixture initialized")
assert_equal(:ready, ready.state, "ready fixture state")

ping_ready = ready.admit_request(classify_request("", "ping"))
assert_equal(Lifecycle::Result, ping_ready.class, "ready ping Result")
assert_equal({}, ping_ready.result.to_h, "ready ping result")
assert_admitted(ready.admit_request(classify_request("list-r", "tools/list", { "cursor" => "x" })),
                "ready tools/list")
assert_admitted(ready.admit_request(classify_request("call-r", "tools/call",
                                                    { "name" => "echo", "arguments" => {} })),
                "ready tools/call")
assert_error(ready.admit_request(classify_request(21, "initialize", valid_init_params("2025-11-25", "other"))),
             -32_600, 21, "duplicate initialize in ready", "Server already initialized")
assert_error(ready.admit_request(classify_request(22, "unknown/method")),
             -32_601, 22, "unknown request in ready")
assert_error(ready.admit_request(classify_request(23, "notifications/initialized")),
             -32_601, 23, "notification-only method with id in ready")
assert_equal(:ready, ready.state, "ready requests leave state ready")
assert_equal("client-C", ready.client_info["name"], "duplicate initialize in ready keeps client info")

assert_silent(ready.route_notification(classify_notification("notifications/cancelled", { "requestId" => 1 })),
              "cancelled notification silent in ready")
assert_silent(ready.route_notification(classify_notification("tools/call", { "name" => "echo" })),
              "id-less request method silent in ready")
assert_silent(ready.route_response(classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {} })),
              "response-shaped frame silent in ready")
assert_equal(:ready, ready.state, "ready notifications/responses leave state ready")

# --- closed state and per-session isolation -----------------------------

closed = new_lifecycle
closed_pending = closed.admit_request(classify_request(30, "initialize", valid_init_params))
closed.close
assert_equal(true, closed.closed?, "closed? true")
assert_equal(:closed, closed.state, "closed state")
assert_equal(false, closed.fresh?, "closed is not fresh")
assert_equal(false, closed.initialize_accepted?, "closed is not initialize_accepted")
assert_equal(false, closed.ready?, "closed is not ready")
assert_equal(nil, closed.negotiated_version, "close clears negotiated version")
assert_equal(nil, closed.client_info, "close clears client info")
assert_equal(nil, closed.client_capabilities, "close clears client capabilities")
closed.close
assert_equal(:closed, closed.state, "repeated close is idempotent")
assert_equal(false, closed.commit_initialize(closed_pending), "close prevents pending initialize commit")

assert_equal(Lifecycle::Closed, closed.admit_request(classify_request(31, "initialize", valid_init_params)).class,
             "closed initialize returns Closed")
assert_equal(Lifecycle::Closed, closed.admit_request(classify_request(32, "ping")).class,
             "closed ping returns Closed")
assert_equal(Lifecycle::Closed, closed.admit_request(classify_request(33, "tools/list")).class,
             "closed tools/list returns Closed")
assert_equal(Lifecycle::Closed, closed.route_notification(classify_notification("notifications/initialized")).class,
             "closed notification returns Closed")
assert_equal(Lifecycle::Closed, closed.route_response(classify_response({ "jsonrpc" => "2.0", "id" => 1, "result" => {} })).class,
             "closed response returns Closed")
assert_equal(:closed, closed.state, "closed cannot reopen")

# Wrong outcome classes are programmer errors in every state, including closed.
assert_raises(ArgumentError, "admit_request requires a Request") do
  closed.admit_request(classify_notification("notifications/initialized"))
end
assert_raises(ArgumentError, "route_notification requires a Notification") do
  closed.route_notification(classify_request(34, "ping"))
end
assert_raises(ArgumentError, "route_response requires an InboundResponse") do
  closed.route_response(classify_request(34, "ping"))
end

# Two lifecycle instances never share state.
session_a = new_lifecycle
session_b = new_lifecycle
commit_valid_initialize(session_a, 40, valid_init_params("2025-11-25", "client-A"))
assert_silent(session_a.route_notification(classify_notification("notifications/initialized")),
              "session A ready")
assert_equal(:ready, session_a.state, "session A ready state")
assert_equal(:fresh, session_b.state, "session B stays fresh")
assert_equal(nil, session_b.client_info, "session B has no client info")

commit_valid_initialize(session_b, 41, valid_init_params("2025-11-25", "client-B"))
assert_silent(session_b.route_notification(classify_notification("notifications/initialized")),
              "session B ready")
assert_equal("client-A", session_a.client_info["name"], "session A keeps its client info")
assert_equal("client-B", session_b.client_info["name"], "session B keeps its client info")

session_a.close
assert_equal(:closed, session_a.state, "session A closed")
assert_equal(:ready, session_b.state, "closing session A leaves session B ready")
assert_equal("client-B", session_b.client_info["name"], "closing session A leaves session B client info")
session_c = new_lifecycle
assert_equal(:fresh, session_c.state, "new session starts fresh after close")
assert_equal(nil, session_c.client_info, "new session has no client info")

# Returned owned client data cannot be mutated by callers.
assert_raises(FrozenError, "client_info is frozen") do
  session_b.client_info["name"] = "hijacked"
end
assert_raises(FrozenError, "nested client capabilities are frozen") do
  session_b.client_capabilities["roots"]["listChanged"] = false
end

puts "lifecycle: PASS"
