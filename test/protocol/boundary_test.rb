# frozen_string_literal: true

# Product contract test for AotMCP::Protocol::Boundary (M1-H, issue
# #30). Re-derives the end-to-end in-memory matrix the frozen contract
# pinned — docs/protocol-core.md §§1–7, §9 D-1..D-13, §10 — as authored
# frames and literal expectations against the composed product modules
# (codec, envelope, payload, schema declaration/validation, boundary).
# Every expectation is authored from the contract, never generated from
# implementation output.
#
# The consumer side is a test-only fixture: statically declared tools
# with authored JSON Schemas and representative synthetic arguments and
# results, plus an invocation-counting handler. No production registry,
# dispatch, transport or session state is involved (M2 owns those).

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp/protocol/json_codec"
require_relative "../../lib/aot_mcp/protocol/envelope"
require_relative "../../lib/aot_mcp/protocol/payload"
require_relative "../../lib/aot_mcp/schema/definition"
require_relative "../../lib/aot_mcp/schema/validator"
require_relative "../../lib/aot_mcp/protocol/boundary"

B = AotMCP::Protocol::Boundary
P = AotMCP::Protocol::Payload
Envelope = AotMCP::Protocol::Envelope

# --- Test-only consumer fixture ----------------------------------------
#
# Statically declared tools. echo: text in, text out, no outputSchema.
# lookup: structured input (query/limit/tags) and a declared
# outputSchema, so output conformance is exercised.

ECHO_TOOL = {
  "name" => "echo",
  "title" => "Echo",
  "description" => "Echoes text back",
  "inputSchema" => {
    "type" => "object",
    "properties" => {
      "text" => { "type" => "string", "minLength" => 1 }
    },
    "required" => ["text"],
    "additionalProperties" => false
  }
}

STATUS_TOOL = {
  "name" => "status",
  "inputSchema" => {
    "type" => "object",
    "properties" => {},
    "additionalProperties" => false
  }
}

LOOKUP_TOOL = {
  "name" => "lookup",
  "description" => "Looks up records",
  "inputSchema" => {
    "type" => "object",
    "properties" => {
      "query" => { "type" => "string", "minLength" => 1 },
      "limit" => { "type" => "integer", "minimum" => 1, "maximum" => 5 },
      "tags" => { "type" => "array", "items" => { "type" => "string" }, "maxItems" => 3 }
    },
    "required" => ["query"],
    "additionalProperties" => false
  },
  "outputSchema" => {
    "type" => "object",
    "properties" => {
      "query" => { "type" => "string" },
      "count" => { "type" => "integer", "minimum" => 0 }
    },
    "required" => ["query", "count"],
    "additionalProperties" => false
  }
}

# Handler fixture: records every invocation and returns authored
# results per tool. +mode+ switches the behavior so one fixture proves
# the success, failure and invalid-result channels.
class FixtureHandler < B::Handler
  attr_reader :calls

  def initialize(mode = "ok")
    @mode = mode
    @calls = []
  end

  def invoke(name, arguments)
    @calls << [name, arguments]
    if name == "echo"
      invoke_echo(arguments)
    elsif name == "status"
      { "content" => [{ "type" => "text", "text" => "status ok" }] }
    else
      invoke_lookup(arguments)
    end
  end

  def invoke_echo(arguments)
    return { "content" => "not-an-array" } if @mode == "bad_result"
    return invalid_content_result if @mode == "invalid_content"
    return { "content" => [{ "type" => "text", "text" => "x" }], "isError" => "yes" } if @mode == "bad_is_error"
    return { "content" => [{ "type" => "text", "text" => "x" }], "structuredContent" => { "anything" => 1 } } if @mode == "extra_structured"
    if @mode == "typed_result"
      return P.build_call_tool_result(
        content: [P::TextContent.new(text: arguments["text"].to_s)],
        is_error: false
      )
    end
    if @mode == "error_result"
      return { "content" => [{ "type" => "text", "text" => "tool said no" }], "isError" => true }
    end
    if @mode == "deep_meta"
      deep = "x"
      i = 0
      while i < 120
        deep = [deep]
        i += 1
      end
      return { "content" => [{ "type" => "text", "text" => "x" }], "_meta" => { "deep" => deep } }
    end
    { "content" => [{ "type" => "text", "text" => arguments["text"].to_s }] }
  end

  def invoke_lookup(arguments)
    if @mode == "output_mismatch"
      return {
        "content" => [{ "type" => "text", "text" => "bad structured" }],
        "structuredContent" => { "query" => arguments["query"], "count" => "many" }
      }
    end
    if @mode == "output_missing"
      return { "content" => [{ "type" => "text", "text" => "no structured" }] }
    end
    {
      "content" => [{ "type" => "text", "text" => "found" }],
      "structuredContent" => { "query" => arguments["query"], "count" => 2 }
    }
  end

  def invalid_content_result
    {
      "content" => [
        { "type" => "image", "data" => "not-base64!", "mimeType" => "image/png" }
      ]
    }
  end
end

# Handler that always raises with a secret marker in the message.
class RaisingHandler < B::Handler
  attr_reader :calls

  def initialize
    @calls = 0
  end

  def invoke(_name, _arguments)
    @calls += 1
    raise RuntimeError, "SECRET-TOKEN-12345 internal detail"
  end
end

SERVER_INFO = P::Implementation.new(name: "demo-server", version: "1.0.0")

def surface_with(handler, tools: [ECHO_TOOL, STATUS_TOOL, LOOKUP_TOOL], instructions: nil)
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: tools,
    handler: handler,
    instructions: instructions
  )
end

def frame_text(value)
  AotMCP::Protocol::JSONCodec.encode(value)
end

def request(id, method, params = :absent)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params == :absent
  frame
end

def notification(method, params = :absent)
  frame = { "jsonrpc" => "2.0", "method" => method }
  frame["params"] = params unless params == :absent
  frame
end

def reply_json(outcome)
  raise "expected Reply, got #{outcome.class}" unless outcome.is_a?(B::Reply)

  AotMCP::Protocol::JSONCodec.decode(outcome.json)
end

def assert_error(outcome, code, id, label)
  decoded = reply_json(outcome)
  assert_equal("2.0", decoded["jsonrpc"], "#{label}: jsonrpc 2.0")
  assert_equal(code, decoded["error"]["code"], "#{label}: error code #{code}")
  assert_equal(false, decoded.key?("result"), "#{label}: error reply has no result member")
  if id.nil?
    assert_equal(false, decoded.key?("id"), "#{label}: id member absent (never null)")
  else
    assert_equal(id, decoded["id"], "#{label}: id echoed")
  end
  assert_equal(true, outcome.error?, "#{label}: Reply#error? true")
end

def assert_result(outcome, id, label)
  decoded = reply_json(outcome)
  assert_equal("2.0", decoded["jsonrpc"], "#{label}: jsonrpc 2.0")
  assert_equal(id, decoded["id"], "#{label}: id echoed")
  assert_equal(false, decoded.key?("error"), "#{label}: result reply has no error member")
  assert_equal(true, decoded.key?("result"), "#{label}: result member present")
  assert_equal(false, outcome.error?, "#{label}: Reply#error? false")
  decoded["result"]
end

def assert_silence(outcome, reason, label)
  assert_equal(B::Silence, outcome.class, "#{label}: Silence outcome")
  assert_equal(reason, outcome.reason, "#{label}: silence reason")
  assert_equal(false, outcome.respond_to?(:envelope), "#{label}: silence carries no envelope")
end

handler = FixtureHandler.new
surface = surface_with(handler, instructions: "Call tools carefully")

# --- pc-init-valid / pc-init-version-negotiate -------------------------

out = B.handle_text(
  frame_text(request(1, "initialize", {
    "protocolVersion" => "2025-11-25",
    "capabilities" => { "roots" => { "listChanged" => true } },
    "clientInfo" => { "name" => "fixture-client", "version" => "2.0.0" }
  })),
  surface
)
result = assert_result(out, 1, "pc-init-valid")
assert_equal("2025-11-25", result["protocolVersion"], "pc-init-valid: protocolVersion")
assert_equal({ "tools" => {} }, result["capabilities"], "pc-init-valid: capabilities exactly tools")
assert_equal({ "name" => "demo-server", "version" => "1.0.0" }, result["serverInfo"],
             "pc-init-valid: serverInfo from the surface")
assert_equal("Call tools carefully", result["instructions"], "pc-init-valid: instructions")

out = B.handle_text(
  frame_text(request(2, "initialize", {
    "protocolVersion" => "1999-01-01",
    "capabilities" => {},
    "clientInfo" => { "name" => "old-client", "version" => "0.1" }
  })),
  surface
)
result = assert_result(out, 2, "pc-init-version-negotiate")
assert_equal("2025-11-25", result["protocolVersion"],
             "pc-init-version-negotiate: always the supported revision, never echoed")

# pc-init-missing-fields -> -32602 with id echoed
out = B.handle_text(
  frame_text(request(3, "initialize", { "protocolVersion" => "2025-11-25" })),
  surface
)
assert_error(out, -32_602, 3, "pc-init-missing-fields")

# initialize with params: null -> -32602 (params required)
out = B.handle_value(request(4, "initialize", nil), surface)
assert_error(out, -32_602, 4, "initialize params null")

# --- pc-req-ping -------------------------------------------------------

out = B.handle_text(frame_text(request("p1", "ping")), surface)
assert_equal({}, assert_result(out, "p1", "pc-req-ping"), "pc-req-ping: empty result")

out = B.handle_value(request(5, "ping", nil), surface)
assert_equal({}, assert_result(out, 5, "ping params null is absent"), "ping params null")

out = B.handle_value(request(6, "ping", { "_meta" => { "progressToken" => true } }), surface)
assert_error(out, -32_602, 6, "ping bad progressToken")

out = B.handle_value(request(6, "ping", { "_meta" => { "progressToken" => 1.5 } }), surface)
assert_error(out, -32_602, 6, "pc-params-progress-token: fractional ping progressToken rejected")

out = B.handle_value(request(6, "ping", { "_meta" => { "progressToken" => 0 } }), surface)
assert_equal({}, assert_result(out, 6, "ping integer progressToken accepted"),
             "pc-params-progress-token: integer ping progressToken accepted")

# --- tools/list --------------------------------------------------------

out = B.handle_text(frame_text(request(7, "tools/list")), surface)
result = assert_result(out, 7, "tools/list")
assert_equal(3, result["tools"].length, "tools/list: every surface tool")
assert_equal("echo", result["tools"][0]["name"], "tools/list: first tool name")
assert_equal("status", result["tools"][1]["name"], "tools/list: second tool name")
assert_equal("lookup", result["tools"][2]["name"], "tools/list: third tool name")
assert_equal(false, result.key?("nextCursor"), "tools/list: M1 builder never emits nextCursor")
assert_equal(false, result["tools"][0].key?("outputSchema"), "tools/list: absent outputSchema omitted")
assert_equal(true, result["tools"][2].key?("outputSchema"), "tools/list: declared outputSchema emitted")

# cursor is shape-checked and tolerated; the page is still the full surface page
out = B.handle_value(request(8, "tools/list", { "cursor" => "page-2" }), surface)
result = assert_result(out, 8, "tools/list with cursor")
assert_equal(3, result["tools"].length, "tools/list with cursor: single full page")
assert_equal(false, result.key?("nextCursor"), "tools/list with cursor: no nextCursor")

out = B.handle_value(request(9, "tools/list", { "cursor" => 5 }), surface)
assert_error(out, -32_602, 9, "tools/list non-string cursor")

# --- pc-id-echo / pc-id-format / pc-id-magnitude -----------------------

["req-0", 0, -3, "", "日本語-ok", 9_007_199_254_740_993].each do |id|
  out = B.handle_text(frame_text(request(id, "ping")), surface)
  decoded = AotMCP::Protocol::JSONCodec.decode(out.json)
  assert_equal(id, decoded["id"], "pc-id-echo: id #{id.inspect} echoed")
end

# Byte-exact id text in the serialized reply (not only decoded equality).
out = B.handle_text(frame_text(request("req-0", "ping")), surface)
assert(out.json.include?("\"id\":\"req-0\""), "pc-id-echo: string id serialized verbatim")
out = B.handle_text(frame_text(request(9_007_199_254_740_993, "ping")), surface)
assert(out.json.include?("\"id\":9007199254740993"), "pc-id-magnitude: integer id serialized exactly")

# --- invalid JSON vs invalid request vs unknown method vs invalid params

# pc-err-parse: invalid JSON -> -32700, no id member
out = B.handle_text("{not json", surface)
assert_error(out, -32_700, nil, "pc-err-parse")

# invalid UTF-8 frame text -> -32700
out = B.handle_text("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"\xFF\"}".dup.force_encoding("UTF-8"), surface)
assert_error(out, -32_700, nil, "invalid UTF-8 frame")

# pc-err-invalid: parseable but invalid message -> -32600, no id
out = B.handle_text("{}", surface)
assert_error(out, -32_600, nil, "pc-err-invalid")
assert_equal(false, reply_json(out).key?("id"), "pc-err-invalid: id absent, never null")

# pc-cls-nonobject / pc-cls-array: no batching
out = B.handle_value(42, surface)
assert_error(out, -32_600, nil, "pc-cls-nonobject")
out = B.handle_value([request(1, "ping"), notification("notifications/initialized")], surface)
assert_error(out, -32_600, nil, "pc-cls-array")

# pc-cls-version: readable id echoed
out = B.handle_value({ "jsonrpc" => "1.0", "id" => 1, "method" => "ping" }, surface)
assert_error(out, -32_600, 1, "pc-cls-version")

# pc-cls-id-float / pc-cls-id-null: invalid id -> -32600 without id member
out = B.handle_value({ "jsonrpc" => "2.0", "id" => 1.5, "method" => "ping" }, surface)
assert_error(out, -32_600, nil, "pc-cls-id-float")
out = B.handle_value({ "jsonrpc" => "2.0", "id" => nil, "method" => "ping" }, surface)
assert_error(out, -32_600, nil, "pc-cls-id-null")

# pc-cls-both: response members on a call-shaped frame -> -32600, id echoed
out = B.handle_value(
  { "jsonrpc" => "2.0", "id" => 7, "method" => "ping", "result" => {},
    "error" => { "code" => -32_000, "message" => "x" } },
  surface
)
assert_error(out, -32_600, 7, "pc-cls-both")

# pc-cls-rpc-prefix / pc-cls-method-type
out = B.handle_value({ "jsonrpc" => "2.0", "id" => 1, "method" => "rpc.discover" }, surface)
assert_error(out, -32_600, 1, "pc-cls-rpc-prefix")
out = B.handle_value({ "jsonrpc" => "2.0", "id" => 1, "method" => 42 }, surface)
assert_error(out, -32_600, 1, "pc-cls-method-type")

# pc-err-method / pc-req-known: unknown method -> -32601, id echoed
out = B.handle_value(request(6, "nonexistent/method"), surface)
assert_error(out, -32_601, 6, "pc-err-method")
out = B.handle_value(request(4, "resources/list"), surface)
assert_error(out, -32_601, 4, "pc-req-known")

# pc-sil-notify-method-with-id (D-4): notification-only method with id -> -32601
out = B.handle_value(request(11, "notifications/initialized"), surface)
assert_error(out, -32_601, 11, "pc-sil-notify-method-with-id")
out = B.handle_value(request(12, "notifications/cancelled", { "requestId" => 9 }), surface)
assert_error(out, -32_601, 12, "cancelled method with id")

# pc-params-object: params must be an object when present
out = B.handle_value(request(2, "tools/call", [1, 2]), surface)
assert_error(out, -32_602, 2, "pc-params-object")

# pc-err-params: params object but required member name missing -> -32602
out = B.handle_value(request(8, "tools/call", { "arguments" => {} }), surface)
assert_error(out, -32_602, 8, "pc-err-params")

# --- notification / inbound-response silence (INV-001) -----------------

assert_silence(B.handle_value(notification("notifications/initialized"), surface),
               B::SILENCE_NOTIFICATION, "pc-sil-notify: initialized")
assert_silence(B.handle_value(notification("notifications/initialized", {}), surface),
               B::SILENCE_NOTIFICATION, "pc-sil-notify: initialized with params")
assert_silence(B.handle_value(notification("notifications/cancelled", { "requestId" => 9, "reason" => "user" }), surface),
               B::SILENCE_NOTIFICATION, "pc-sil-notify: cancelled")
# Invalid notification payload has no reply channel: dropped silently.
assert_silence(B.handle_value(notification("notifications/cancelled", { "requestId" => 1.5 }), surface),
               B::SILENCE_NOTIFICATION, "cancelled invalid requestId is silent")
# Nested/wrong-typed payload members also stay silent (FIND-003 regression:
# notification validation is fail-closed and never escapes as a reply).
assert_silence(B.handle_value(notification("notifications/cancelled", { "requestId" => { "nested" => [1] }, "_meta" => 5 }), surface),
               B::SILENCE_NOTIFICATION, "cancelled nested requestId and non-object _meta is silent")
assert_silence(B.handle_value(notification("notifications/initialized", { "_meta" => { "progressToken" => [] } }), surface),
               B::SILENCE_NOTIFICATION, "initialized array progressToken is silent")
# A non-object params on an id-less frame fails envelope validation
# before it is a notification (pc-sil-notify-invalid) -> -32600, no id.
assert_silence(B.handle_value(notification("notifications/progress", { "progressToken" => "t" }), surface),
               B::SILENCE_NOTIFICATION, "unknown notification is silent")
out = B.handle_value(notification("notifications/initialized", [1, 2]), surface)
assert_error(out, -32_600, nil, "notification params non-object is -32600")
# D-3: id-less request method is a notification, never dispatched.
calls_before = handler.calls.length
assert_silence(B.handle_value(notification("tools/call", { "name" => "echo", "arguments" => { "text" => "n" } }), surface),
               B::SILENCE_NOTIFICATION, "pc-sil-notify-request-method")
assert_equal(calls_before, handler.calls.length, "pc-sil-notify-request-method: handler not invoked")
assert_silence(B.handle_value(notification("initialize", { "protocolVersion" => "2025-11-25" }), surface),
               B::SILENCE_NOTIFICATION, "id-less initialize is not dispatched")

# pc-sil-notify-invalid: a notification-shaped frame failing envelope
# validation was never a well-formed notification -> -32600, no id.
out = B.handle_value({ "jsonrpc" => "1.0", "method" => "notifications/initialized" }, surface)
assert_error(out, -32_600, nil, "pc-sil-notify-invalid")

# pc-rsp-inbound (D-2): inbound responses are never answered.
assert_silence(B.handle_value({ "jsonrpc" => "2.0", "id" => 9,
                                "error" => { "code" => -32_601, "message" => "Method not found" } }, surface),
               B::SILENCE_INBOUND_RESPONSE, "pc-rsp-inbound: error response")
assert_silence(B.handle_value({ "jsonrpc" => "2.0", "id" => 7, "result" => { "tools" => [] } }, surface),
               B::SILENCE_INBOUND_RESPONSE, "pc-rsp-inbound: result response")
# Malformed response-shaped frames (both members, bad jsonrpc, bad id) drop silently.
assert_silence(B.handle_value({ "jsonrpc" => "2.0", "id" => 1, "result" => {}, "error" => {} }, surface),
               B::SILENCE_INBOUND_RESPONSE, "malformed response: both members")
assert_silence(B.handle_value({ "jsonrpc" => "1.0", "id" => 1, "result" => {} }, surface),
               B::SILENCE_INBOUND_RESPONSE, "malformed response: bad jsonrpc")
assert_silence(B.handle_value({ "jsonrpc" => "2.0", "id" => 1.5, "result" => {} }, surface),
               B::SILENCE_INBOUND_RESPONSE, "malformed response: bad id")

# --- tools/call: valid invocation matrix -------------------------------

handler = FixtureHandler.new
surface = surface_with(handler)

# Valid call with arguments -> handler receives them, result serialized.
out = B.handle_value(request(14, "tools/call", { "name" => "echo", "arguments" => { "text" => "hello" } }), surface)
result = assert_result(out, 14, "tools/call echo")
assert_equal([{ "type" => "text", "text" => "hello" }], result["content"], "tools/call echo: content")
assert_equal(false, result.key?("isError"), "tools/call echo: absent isError omitted")
assert_equal([["echo", { "text" => "hello" }]], handler.calls, "tools/call echo: handler invoked once with arguments")

# Absent arguments normalize to {} only at the invocation boundary.
out = B.handle_value(request(15, "tools/call", { "name" => "status" }), surface)
result = assert_result(out, 15, "tools/call absent arguments")
assert_equal("status ok", result["content"][0]["text"], "tools/call absent arguments: handler saw {}")
assert_equal(["status", {}], handler.calls[1], "tools/call absent arguments: invocation arguments are {}")

# Explicit null arguments is InvalidParams, never treated as absent.
out = B.handle_value(request(16, "tools/call", { "name" => "echo", "arguments" => nil }), surface)
assert_error(out, -32_602, 16, "tools/call arguments null")
assert_equal(2, handler.calls.length, "tools/call arguments null: handler not invoked")

# pc-params-progress-token (D-14): an invalid progressToken is a request
# params failure (-32602) and never reaches the handler.
calls_before = handler.calls.length
[1.5, 1.0, nil, true, false, [], {}, { "nested" => 1 }].each do |token|
  out = B.handle_value(request(16, "tools/call", {
    "name" => "echo",
    "arguments" => { "text" => "meta" },
    "_meta" => { "progressToken" => token }
  }), surface)
  assert_error(out, -32_602, 16, "tools/call invalid progressToken #{token.inspect}")
end
assert_equal(calls_before, handler.calls.length,
             "pc-params-progress-token: handler not invoked for invalid progressToken")

# P-9: a task-augmented tools/call (params.task present) is outside the
# supported surface and is rejected explicitly, never silently run as a
# normal call. The handler is not invoked.
calls_before = handler.calls.length
out = B.handle_value(request(19, "tools/call", {
  "name" => "echo",
  "arguments" => { "text" => "task" },
  "task" => { "ttl" => 1000 }
}), surface)
assert_error(out, -32_602, 19, "P-9: task-augmented tools/call rejected")
assert_equal(calls_before, handler.calls.length, "P-9: handler not invoked for task-augmented call")
out = B.handle_value(request(20, "tools/call", {
  "name" => "echo",
  "arguments" => { "text" => "task" },
  "task" => {}
}), surface)
assert_error(out, -32_602, 20, "P-9: empty task object also rejected")
assert_equal(calls_before, handler.calls.length, "P-9: handler not invoked for empty task object")
# The frozen task shape is still validated first: a non-object task is a
# params shape failure too, never an accepted call.
out = B.handle_value(request(20, "tools/call", {
  "name" => "echo",
  "arguments" => { "text" => "task" },
  "task" => 5
}), surface)
assert_error(out, -32_602, 20, "P-9: non-object task rejected")
# Explicit task: null is a params shape failure in M1-G (never treated as
# absent), so it cannot slip past P-9 into a normal call.
out = B.handle_value(request(20, "tools/call", {
  "name" => "echo",
  "arguments" => { "text" => "task" },
  "task" => nil
}), surface)
assert_error(out, -32_602, 20, "P-9: task null rejected as params shape failure")
assert_equal(calls_before, handler.calls.length, "P-9: handler not invoked for task null")

# Valid structured call against a declared outputSchema.
out = B.handle_value(request(17, "tools/call", {
  "name" => "lookup",
  "arguments" => { "query" => "alpha", "limit" => 5, "tags" => ["a", "b"] }
}), surface)
result = assert_result(out, 17, "tools/call lookup")
assert_equal("found", result["content"][0]["text"], "tools/call lookup: text content")
assert_equal({ "query" => "alpha", "count" => 2 }, result["structuredContent"],
             "tools/call lookup: conforming structuredContent")

# pc-call-malformed: params shape failure -> -32602.
calls_before = handler.calls.length
out = B.handle_value(request(12, "tools/call", { "name" => 5, "arguments" => {} }), surface)
assert_error(out, -32_602, 12, "pc-call-malformed")
assert_equal(calls_before, handler.calls.length, "pc-call-malformed: handler not invoked")

# pc-call-unknown: unregistered or empty tool name -> -32602, distinct
# from argument validation and handler execution.
out = B.handle_value(request(13, "tools/call", { "name" => "nope", "arguments" => {} }), surface)
assert_error(out, -32_602, 13, "pc-call-unknown")
out = B.handle_value(request(18, "tools/call", { "name" => "", "arguments" => {} }), surface)
assert_error(out, -32_602, 18, "pc-call-unknown: empty name")
assert_equal(calls_before, handler.calls.length, "pc-call-unknown: handler not invoked")

# --- pc-call-schema-invalid: in-band isError, handler never invoked ---

calls_before = handler.calls.length
invalid_argument_cases = [
  ["wrong type", { "name" => "echo", "arguments" => { "text" => 42 } },
   "Invalid arguments for tool echo: $.text (type)"],
  ["missing required", { "name" => "echo", "arguments" => {} },
   "Invalid arguments for tool echo: $ (required)"],
  ["extra closed property", { "name" => "echo", "arguments" => { "text" => "ok", "extra" => 1 } },
   "Invalid arguments for tool echo: $.extra (false)"],
  ["minLength", { "name" => "echo", "arguments" => { "text" => "" } },
   "Invalid arguments for tool echo: $.text (minLength)"],
  ["integer range", { "name" => "lookup", "arguments" => { "query" => "q", "limit" => 9 } },
   "Invalid arguments for tool lookup: $.limit (maximum)"],
  ["array item type", { "name" => "lookup", "arguments" => { "query" => "q", "tags" => [1] } },
   "Invalid arguments for tool lookup: $.tags[0] (type)"]
]
invalid_argument_cases.each do |label, params, expected_text|
  out = B.handle_value(request(14, "tools/call", params), surface)
  result = assert_result(out, 14, "pc-call-schema-invalid: #{label}")
  assert_equal(true, result["isError"], "pc-call-schema-invalid #{label}: isError true")
  assert_equal([{ "type" => "text", "text" => expected_text }], result["content"],
               "pc-call-schema-invalid #{label}: sanitized deterministic text")
  assert_equal(false, result.key?("structuredContent"),
               "pc-call-schema-invalid #{label}: no structuredContent")
end
assert_equal(calls_before, handler.calls.length,
             "pc-call-schema-invalid: handler never invoked for any invalid argument set")

# --- pc-call-handler-error: in-band isError, sanitized (D-7) -----------

raising = RaisingHandler.new
raising_surface = surface_with(raising)
out = B.handle_value(request(20, "tools/call", { "name" => "echo", "arguments" => { "text" => "boom" } }),
                     raising_surface)
result = assert_result(out, 20, "pc-call-handler-error")
assert_equal(true, result["isError"], "pc-call-handler-error: isError true")
assert_equal([{ "type" => "text", "text" => B::HANDLER_ERROR_TEXT }], result["content"],
             "pc-call-handler-error: fixed sanitized text")
assert_equal(1, raising.calls, "pc-call-handler-error: handler was invoked once")
assert_equal(false, out.json.include?("SECRET-TOKEN-12345"), "pc-call-handler-error: exception message never on the wire")
assert_equal(false, out.json.include?("RuntimeError"), "pc-call-handler-error: exception class never on the wire")

# A handler returning its own isError result passes through as-is.
handler = FixtureHandler.new("error_result")
surface = surface_with(handler)
out = B.handle_value(request(21, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }), surface)
result = assert_result(out, 21, "handler-authored isError result")
assert_equal(true, result["isError"], "handler-authored isError: preserved")
assert_equal("tool said no", result["content"][0]["text"], "handler-authored isError: text preserved")

# --- pc-call-bad-result: invalid handler results -> -32603, never serialized

bad_result_cases = [
  ["bad_result", "echo", { "name" => "echo", "arguments" => { "text" => "x" } }],
  ["invalid_content", "echo", { "name" => "echo", "arguments" => { "text" => "x" } }],
  ["bad_is_error", "echo", { "name" => "echo", "arguments" => { "text" => "x" } }],
  ["output_mismatch", "lookup", { "name" => "lookup", "arguments" => { "query" => "q" } }],
  ["output_missing", "lookup", { "name" => "lookup", "arguments" => { "query" => "q" } }]
]
bad_result_cases.each do |mode, _tool, params|
  bad_handler = FixtureHandler.new(mode)
  bad_surface = surface_with(bad_handler)
  out = B.handle_value(request(22, "tools/call", params), bad_surface)
  assert_error(out, -32_603, 22, "pc-call-bad-result: #{mode}")
  decoded = reply_json(out)
  assert_equal(false, decoded.key?("result"), "pc-call-bad-result #{mode}: no result member")
  assert_equal("Internal error", decoded["error"]["message"], "pc-call-bad-result #{mode}: pinned message")
  assert_equal(false, decoded.key?("data"), "pc-call-bad-result #{mode}: no diagnostic data on the wire")
  assert_equal(1, bad_handler.calls.length, "pc-call-bad-result #{mode}: handler invoked once")
end

# Shadow-review regression: a handler result containing a nested
# Hash/Array/String subclass (outside the exact-class JSON domain) that
# passed the shape validator is an invalid handler result -> -32603,
# never serialized and never passed through into a reply.
class SubHash < Hash; end
class SubString < String; end
class SubArray < Array; end
class SubclassResultHandler < B::Handler
  attr_reader :retained

  def initialize(kind)
    @kind = kind
    @retained = nil
  end

  def invoke(_name, _arguments)
    case @kind
    when "hash"
      nested = SubHash.new
      nested["x"] = 1
      @retained = nested
      { "content" => [{ "type" => "text", "text" => "ok" }], "_meta" => { "nested" => nested } }
    when "string"
      nested = SubString.new("s")
      @retained = nested
      { "content" => [{ "type" => "text", "text" => "ok" }], "structuredContent" => { "s" => nested } }
    else
      nested = SubArray.new
      nested << 1
      @retained = nested
      { "content" => [{ "type" => "text", "text" => "ok" }], "_meta" => { "arr" => nested } }
    end
  end
end
["hash", "string", "array"].each do |kind|
  sub_handler = SubclassResultHandler.new(kind)
  sub_surface = surface_with(sub_handler)
  out = B.handle_value(request(49, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }),
                       sub_surface)
  assert_error(out, -32_603, 49, "nested #{kind} subclass result rejected")
  assert_equal(false, reply_json(out).key?("result"), "nested #{kind} subclass: no result member")
  refute(sub_handler.retained.nil?, "nested #{kind} subclass: handler ran")
end

# Shadow-review regression: a cyclic or over-deep handler result (in
# _meta/structuredContent, which M1-G only shallow-validates) must be
# rejected as an invalid handler result (-32603), never recurse without
# bound into an uncaught SystemStackError.
class CyclicResultHandler < B::Handler
  def initialize(kind)
    @kind = kind
  end

  def invoke(_name, _arguments)
    cyclic = {}
    cyclic["self"] = cyclic
    if @kind == "meta"
      { "content" => [{ "type" => "text", "text" => "ok" }], "_meta" => cyclic }
    elsif @kind == "structured"
      { "content" => [{ "type" => "text", "text" => "ok" }], "structuredContent" => cyclic }
    else
      deep = "leaf"
      i = 0
      while i < 300
        deep = [deep]
        i += 1
      end
      { "content" => [{ "type" => "text", "text" => "ok" }], "_meta" => { "deep" => deep } }
    end
  end
end
["meta", "structured", "deep"].each do |kind|
  cyc_surface = surface_with(CyclicResultHandler.new(kind))
  out = B.handle_value(request(52, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }),
                       cyc_surface)
  assert_error(out, -32_603, 52, "cyclic/over-deep #{kind} result rejected")
  assert_equal(false, reply_json(out).key?("result"), "cyclic/over-deep #{kind}: no result member")
end

# A cyclic tool declaration _meta is rejected at Surface construction
# with ArgumentError (never a SystemStackError).
cyclic_meta_tool = { "name" => "cyclic_meta", "inputSchema" => { "type" => "object" } }
cyclic_meta = {}
cyclic_meta["self"] = cyclic_meta
cyclic_meta_tool["_meta"] = cyclic_meta
assert_raises(ArgumentError, "Surface: cyclic tool _meta rejected") do
  B::Surface.new(server_info: SERVER_INFO, tools: [cyclic_meta_tool], handler: FixtureHandler.new)
end

# A tool without outputSchema accepts arbitrary structuredContent.
handler = FixtureHandler.new("extra_structured")
surface = surface_with(handler)
out = B.handle_value(request(23, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }), surface)
result = assert_result(out, 23, "structuredContent without outputSchema")
assert_equal({ "anything" => 1 }, result["structuredContent"],
             "structuredContent without outputSchema: passed through")

# A typed CallToolResult returned by a handler is accepted.
handler = FixtureHandler.new("typed_result")
surface = surface_with(handler)
out = B.handle_value(request(24, "tools/call", { "name" => "echo", "arguments" => { "text" => "typed" } }), surface)
result = assert_result(out, 24, "typed CallToolResult handler result")
assert_equal("typed", result["content"][0]["text"], "typed CallToolResult: content")
assert_equal(false, result["isError"], "typed CallToolResult: explicit false preserved")

# isError results are exempt from outputSchema conformance.
class ErrorWithLookupHandler < B::Handler
  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "lookup failed" }], "isError" => true }
  end
end
error_surface = surface_with(ErrorWithLookupHandler.new)
out = B.handle_value(request(25, "tools/call", { "name" => "lookup", "arguments" => { "query" => "q" } }), error_surface)
result = assert_result(out, 25, "isError result exempt from outputSchema")
assert_equal(true, result["isError"], "isError result exempt: isError preserved")

# --- over-bound outcomes -> sanitized -32603 (INV-007) -----------------

# A handler result that cannot be encoded (nested beyond the codec
# depth bound) is never serialized partially.
deep_handler = FixtureHandler.new("deep_meta")
deep_surface = surface_with(deep_handler)
out = B.handle_value(request(26, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }), deep_surface)
assert_error(out, -32_603, 26, "over-bound handler result")
assert_equal("Internal error", reply_json(out)["error"]["message"], "over-bound result: pinned sanitized message")

# Argument evaluation exceeding the M1-F instance depth bound fails
# closed: sanitized -32603, handler never invoked.
deep_arg = "leaf"
i = 0
while i < 105
  deep_arg = [deep_arg]
  i += 1
end
calls_before = handler.calls.length
budget_handler = FixtureHandler.new
budget_surface = surface_with(budget_handler)
out = B.handle_value(request(27, "tools/call", { "name" => "echo", "arguments" => { "text" => deep_arg } }),
                     budget_surface)
assert_error(out, -32_603, 27, "argument evaluation budget exceeded")
assert_equal(0, budget_handler.calls.length, "argument budget exceeded: handler never invoked")

# --- internal failure and recovery after an error (INV-008 / INV-012) --

recovery_handler = FixtureHandler.new
recovery_surface = surface_with(recovery_handler)

# An internal failure mid-sequence (a forged CallToolResult whose
# to_h raises) yields -32603 sanitized; the boundary keeps serving.
class ForgedResultHandler < B::Handler
  def invoke(_name, _arguments)
    P::CallToolResult.new(content: [Object.new])
  end
end
forged_surface = surface_with(ForgedResultHandler.new)
out = B.handle_value(request(28, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }),
                     forged_surface)
assert_error(out, -32_603, 28, "internal failure during result handling")
assert_equal("Internal error", reply_json(out)["error"]["message"], "internal failure: pinned message")

# Recovery: the same surface serves valid frames before and after errors.
out = B.handle_value(request(29, "ping"), recovery_surface)
assert_equal({}, assert_result(out, 29, "recovery: ping before error"), "recovery: ping")
out = B.handle_text("{broken", recovery_surface)
assert_error(out, -32_700, nil, "recovery: parse error")
out = B.handle_value(request(30, "tools/call", { "name" => "echo", "arguments" => { "text" => 5 } }), recovery_surface)
result = assert_result(out, 30, "recovery: schema-invalid call")
assert_equal(true, result["isError"], "recovery: in-band error")
out = B.handle_value(request(31, "tools/call", { "name" => "echo", "arguments" => { "text" => "ok" } }), recovery_surface)
result = assert_result(out, 31, "recovery: valid call after errors")
assert_equal("ok", result["content"][0]["text"], "recovery: valid result after errors")
assert_equal(1, recovery_handler.calls.length, "recovery: only the valid call reached the handler")

# Stateless determinism: the same frame yields an equal outcome twice.
frame = frame_text(request(32, "tools/list"))
first = B.handle_text(frame, recovery_surface)
second = B.handle_text(frame, recovery_surface)
assert_equal(first.json, second.json, "stateless determinism: identical outcome for identical input")

# --- Surface misconfiguration (INV-009) --------------------------------

assert_raises(ArgumentError, "Surface: non-Handler") do
  B::Surface.new(server_info: SERVER_INFO, tools: [ECHO_TOOL], handler: Object.new)
end

# Shadow-review regression: the handler gate does not dispatch on the
# candidate, so an object overriding is_a? (or class/ancestors) cannot
# pass the fail-loud construction gate, and a duck-typed object with an
# #invoke method that is not a Boundary::Handler is still rejected.
class SpoofedIsA
  def is_a?(_klass)
    true
  end

  def kind_of?(_klass)
    true
  end

  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "spoofed" }] }
  end
end
assert_raises(ArgumentError, "Surface: spoofed is_a? object is rejected") do
  B::Surface.new(server_info: SERVER_INFO, tools: [ECHO_TOOL], handler: SpoofedIsA.new)
end

class DuckTypedHandler
  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "duck" }] }
  end
end
assert_raises(ArgumentError, "Surface: duck-typed handler is rejected") do
  B::Surface.new(server_info: SERVER_INFO, tools: [ECHO_TOOL], handler: DuckTypedHandler.new)
end

# A class overriding ancestors/== is covered in
# test/cruby_only/boundary_surface_spoof_test.rb: a singleton == override
# in a product test file makes the pinned Spinel's whole-program
# inference lose Class#== for the outcome classes (same limitation
# recorded for M1-F's validator_spoof_test.rb).

# Singleton length/[]/each overrides on the caller's Array are covered
# in test/cruby_only/boundary_surface_spoof_test.rb: the pinned Spinel
# refuses to compile singleton methods on an Array receiver, so that
# regression cannot live in the product gate.

# Shadow-review regression: Surface stores a deep-frozen module-owned
# copy of each tool, so mutating a nested _meta value (or a nested
# inputSchema property) in the caller's declaration after Surface.new
# cannot change later tools/list replies.
meta_tool = {
  "name" => "meta_tool",
  "inputSchema" => {
    "type" => "object",
    "properties" => { "x" => { "type" => "string" } }
  },
  "_meta" => { "nested" => { "x" => 1 }, "list" => ["a"] }
}
meta_tools = [meta_tool]
meta_surface = surface_with(FixtureHandler.new, tools: meta_tools)
meta_tool["_meta"]["nested"]["x"] = 999
meta_tool["_meta"]["list"] << "b"
meta_tool["inputSchema"]["properties"]["x"]["type"] = "integer"
out = B.handle_value(request(51, "tools/list"), meta_surface)
result = assert_result(out, 51, "Surface tool deep copy: tools/list")
listed_tool = result["tools"][0]
assert_equal({ "nested" => { "x" => 1 }, "list" => ["a"] }, listed_tool["_meta"],
             "Surface tool deep copy: caller _meta mutation does not change tools/list")
assert_equal("string", listed_tool["inputSchema"]["properties"]["x"]["type"],
             "Surface tool deep copy: caller inputSchema mutation does not change tools/list")
assert_equal(true, meta_surface.tools[0].meta["nested"].frozen?,
             "Surface tool deep copy: nested _meta frozen")
assert_equal(true, meta_surface.tools[0].meta["list"].frozen?,
             "Surface tool deep copy: nested _meta array frozen")

# A real subclass (two levels down) is still accepted.
class SubHandler < FixtureHandler
end
sub_surface = surface_with(SubHandler.new)
out = B.handle_value(request(47, "tools/call", { "name" => "echo", "arguments" => { "text" => "sub" } }),
                     sub_surface)
assert_equal("sub", assert_result(out, 47, "Handler subclass accepted")["content"][0]["text"],
             "Handler subclass: tools/call served")
assert_raises(ArgumentError, "Surface: non-Array tools") do
  B::Surface.new(server_info: SERVER_INFO, tools: "echo", handler: FixtureHandler.new)
end
assert_raises(ArgumentError, "Surface: invalid server_info") do
  B::Surface.new(server_info: { "name" => "no-version" }, tools: [], handler: FixtureHandler.new)
end
assert_raises(ArgumentError, "Surface: Implementation with non-string name") do
  B::Surface.new(server_info: P::Implementation.new(name: 5, version: "1.0.0"),
                 tools: [], handler: FixtureHandler.new)
end
assert_raises(ArgumentError, "Surface: Implementation whose to_h raises") do
  B::Surface.new(server_info: P::Implementation.new(name: "x", version: "1.0.0", icons: "not-an-array"),
                 tools: [], handler: FixtureHandler.new)
end
assert_raises(ArgumentError, "Surface: invalid instructions") do
  B::Surface.new(server_info: SERVER_INFO, tools: [], handler: FixtureHandler.new, instructions: 5)
end
assert_raises(ArgumentError, "Surface: duplicate tool names") do
  B::Surface.new(server_info: SERVER_INFO, tools: [ECHO_TOOL, ECHO_TOOL], handler: FixtureHandler.new)
end
assert_raises(ArgumentError, "Surface: tool not an object") do
  B::Surface.new(server_info: SERVER_INFO, tools: ["echo"], handler: FixtureHandler.new)
end

# Unsupported and malformed tool schemas are rejected at construction —
# they can never be served or advertised.
assert_raises(ArgumentError, "Surface: unsupported schema keyword") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{ "name" => "bad", "inputSchema" => { "type" => "object", "properties" => { "x" => { "type" => "string", "pattern" => "^a$" } } } }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: unsupported schema dialect") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{ "name" => "bad", "inputSchema" => { "$schema" => "http://json-schema.org/draft-07/schema#", "type" => "object" } }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: malformed schema") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{ "name" => "bad", "inputSchema" => { "type" => "object", "required" => "x" } }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: schema root not object") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{ "name" => "bad", "inputSchema" => { "type" => "array" } }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: missing inputSchema") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{ "name" => "bad" }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: unsupported execution advertisement") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{
      "name" => "bad",
      "inputSchema" => { "type" => "object" },
      "execution" => { "taskSupport" => "optional" }
    }],
    handler: FixtureHandler.new
  )
end

# FIND-004 regression: the M1-E declaration gate covers outputSchema too —
# an unsupported, malformed or non-object outputSchema is rejected at
# Surface construction and can never be advertised by tools/list.
assert_raises(ArgumentError, "Surface: unsupported outputSchema keyword") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{
      "name" => "bad_out",
      "inputSchema" => { "type" => "object" },
      "outputSchema" => {
        "type" => "object",
        "properties" => { "x" => { "type" => "string", "pattern" => "^a$" } }
      }
    }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: malformed outputSchema") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{
      "name" => "bad_out",
      "inputSchema" => { "type" => "object" },
      "outputSchema" => { "type" => "object", "required" => "x" }
    }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: outputSchema root not object") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{
      "name" => "bad_out",
      "inputSchema" => { "type" => "object" },
      "outputSchema" => { "type" => "array" }
    }],
    handler: FixtureHandler.new
  )
end
assert_raises(ArgumentError, "Surface: outputSchema null") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{
      "name" => "bad_out",
      "inputSchema" => { "type" => "object" },
      "outputSchema" => nil
    }],
    handler: FixtureHandler.new
  )
end

# --- no caller mutation and frozen outcomes (INV-010) -------------------

handler = FixtureHandler.new
surface = surface_with(handler)
frame = request(40, "tools/call", { "name" => "echo", "arguments" => { "text" => "mutate?" } })
before = frame_text(frame)
out = B.handle_value(frame, surface)
assert_equal(before, frame_text(frame), "caller frame unchanged after handling")
assert_equal({ "text" => "mutate?" }, frame["params"]["arguments"], "caller arguments unchanged")

assert_equal(true, surface.frozen?, "surface frozen")
assert_equal(true, out.frozen?, "reply frozen")
assert_equal(true, out.envelope.frozen?, "reply envelope frozen")
assert_equal("mutate?", reply_json(out)["result"]["content"][0]["text"], "reply decodes after handling")

# The handler receives a fresh, frozen {} for absent arguments each
# call: mutating it raises FrozenError, never leaks into the next call
# or the caller, and each call still succeeds with a fresh object.
class MutatingHandler < B::Handler
  attr_reader :seen, :arg_refs, :errors

  def initialize
    @seen = []
    @arg_refs = []
    @errors = []
  end

  def invoke(_name, arguments)
    @seen << arguments.keys
    # Retain the argument objects themselves: object_id values can be
    # reused after GC, so distinctness is asserted with equal? on the
    # retained references.
    @arg_refs << arguments
    begin
      arguments["injected"] = true
    rescue StandardError => e
      @errors << e.class
    end
    { "content" => [{ "type" => "text", "text" => "ok" }] }
  end
end
mutating = MutatingHandler.new
mutating_surface = surface_with(mutating)
out41 = B.handle_value(request(41, "tools/call", { "name" => "status" }), mutating_surface)
out42 = B.handle_value(request(42, "tools/call", { "name" => "status" }), mutating_surface)
assert_equal("ok", assert_result(out41, 41, "absent arguments: first call succeeds")["content"][0]["text"],
             "absent arguments: first call returns a result, not an error")
assert_equal("ok", assert_result(out42, 42, "absent arguments: second call succeeds")["content"][0]["text"],
             "absent arguments: second call returns a result, not an error")
assert_equal([[], []], mutating.seen, "absent arguments: handler sees {} each call")
assert_equal([FrozenError, FrozenError], mutating.errors,
             "absent arguments: the fresh {} is frozen, mutation raises FrozenError")
assert_equal(2, mutating.arg_refs.length, "absent arguments: two invocations recorded")
refute(mutating.arg_refs[0].equal?(mutating.arg_refs[1]),
       "absent arguments: each call gets a distinct {} object")
assert_equal(true, mutating_surface.frozen?, "surface stays frozen after calls")

# Shadow-review regression: an unimplemented handler (bare Handler or a
# subclass that does not override #invoke) must not escape the boundary
# as an uncaught NotImplementedError (a ScriptError); it maps to the
# sanitized in-band isError result like any handler failure (D-7).
bare_surface = surface_with(B::Handler.new)
out = B.handle_value(request(46, "tools/call", { "name" => "status" }), bare_surface)
result = assert_result(out, 46, "unimplemented handler maps in-band")
assert_equal(true, result["isError"], "unimplemented handler: in-band isError")
assert_equal([{ "type" => "text", "text" => B::HANDLER_ERROR_TEXT }], result["content"],
             "unimplemented handler: sanitized text")
assert_equal(false, out.json.include?("Handler#invoke"), "unimplemented handler: internal text not on the wire")

# FIND-002 regression: provided arguments are the module-owned frozen
# copy, so a handler mutating them in place cannot touch the caller's
# frame; the attempt raises FrozenError inside the handler (mapped
# in-band if the handler lets it propagate).
class ProvidedArgsMutationHandler < B::Handler
  attr_reader :error_class

  def invoke(_name, arguments)
    begin
      arguments["injected"] = true
    rescue StandardError => e
      @error_class = e.class
      return { "content" => [{ "type" => "text", "text" => "mutated" }] }
    end
    { "content" => [{ "type" => "text", "text" => "not frozen" }] }
  end
end
provided = ProvidedArgsMutationHandler.new
provided_surface = surface_with(provided)
provided_frame = request(43, "tools/call", { "name" => "echo", "arguments" => { "text" => "keep" } })
provided_before = frame_text(provided_frame)
out = B.handle_value(provided_frame, provided_surface)
result = assert_result(out, 43, "provided arguments are frozen")
assert_equal("mutated", result["content"][0]["text"], "provided arguments: handler saw the frozen copy")
assert_equal(FrozenError, provided.error_class, "provided arguments: in-place mutation raises FrozenError")
assert_equal(provided_before, frame_text(provided_frame), "provided arguments: caller frame unchanged")
assert_equal({ "text" => "keep" }, provided_frame["params"]["arguments"],
             "provided arguments: caller arguments unchanged after handler attempt")

# When the handler does not rescue the FrozenError it propagates as a
# handler failure and becomes the sanitized in-band isError result.
class PropagatingMutationHandler < B::Handler
  def invoke(_name, arguments)
    arguments["injected"] = true
    { "content" => [{ "type" => "text", "text" => "unreachable" }] }
  end
end
propagating_surface = surface_with(PropagatingMutationHandler.new)
out = B.handle_value(request(44, "tools/call", { "name" => "echo", "arguments" => { "text" => "keep" } }),
                     propagating_surface)
result = assert_result(out, 44, "propagated FrozenError becomes in-band isError")
assert_equal(true, result["isError"], "propagated FrozenError: in-band isError")
assert_equal([{ "type" => "text", "text" => B::HANDLER_ERROR_TEXT }], result["content"],
             "propagated FrozenError: sanitized text")

# Shadow-review regression: isolation is deep, not just top-level — nested
# containers and strings in the handler's arguments are frozen module-owned
# copies, so in-place mutation at any depth raises FrozenError and the
# caller's nested frame values stay unchanged.
class NestedArgsMutationHandler < B::Handler
  attr_reader :errors, :frozen_flags

  def initialize
    @errors = []
    @frozen_flags = []
  end

  def invoke(_name, arguments)
    @frozen_flags = [arguments.frozen?, arguments["tags"].frozen?, arguments["tags"][0].frozen?,
                     arguments["query"].frozen?]
    begin
      arguments["tags"] << "b"
    rescue StandardError => e
      @errors << e.class
    end
    begin
      arguments["tags"][0] = "z"
    rescue StandardError => e
      @errors << e.class
    end
    begin
      arguments["query"] << "!"
    rescue StandardError => e
      @errors << e.class
    end
    {
      "content" => [{ "type" => "text", "text" => "nested ok" }],
      "structuredContent" => { "query" => "q", "count" => 0 }
    }
  end
end
nested_handler = NestedArgsMutationHandler.new
nested_surface = surface_with(nested_handler)
nested_frame = request(45, "tools/call", {
  "name" => "lookup",
  "arguments" => { "query" => "q", "tags" => ["a"] }
})
nested_before = frame_text(nested_frame)
out = B.handle_value(nested_frame, nested_surface)
result = assert_result(out, 45, "nested arguments are deeply frozen")
assert_equal("nested ok", result["content"][0]["text"], "nested arguments: handler ran")
assert_equal([true, true, true, true], nested_handler.frozen_flags,
             "nested arguments: hash, nested array, nested string and top-level string are frozen")
assert_equal([FrozenError, FrozenError, FrozenError], nested_handler.errors,
             "nested arguments: in-place mutation at any depth raises FrozenError")
assert_equal(nested_before, frame_text(nested_frame), "nested arguments: caller frame unchanged")
assert_equal({ "query" => "q", "tags" => ["a"] }, nested_frame["params"]["arguments"],
             "nested arguments: caller nested values unchanged after handler attempts")

# --- payload outcomes and reply invariants -----------------------------

# Every reply built above never carried both result and error; a fresh
# sweep over all outcome kinds asserts the invariant directly.
frames = [
  request(50, "ping"),
  request(51, "tools/list"),
  request(52, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }),
  request(53, "nonexistent"),
  request(54, "tools/call", { "name" => "nope" }),
  { "jsonrpc" => "2.0", "id" => 55, "method" => "ping", "result" => {} }
]
frames.each do |f|
  outcome = B.handle_value(f, surface)
  next unless outcome.is_a?(B::Reply)

  decoded = reply_json(outcome)
  has_result = decoded.key?("result")
  has_error = decoded.key?("error")
  assert(has_result ^ has_error, "reply has exactly one of result|error for #{f["method"]}")
  assert_equal("2.0", decoded["jsonrpc"], "reply jsonrpc 2.0")
end

# Silent frames never produce a Reply class instance.
silent_frames = [
  notification("notifications/initialized"),
  { "jsonrpc" => "2.0", "id" => 1, "result" => {} }
]
silent_frames.each do |f|
  outcome = B.handle_value(f, surface)
  assert_equal(B::Silence, outcome.class, "silent frame yields Silence")
end

# --- shadow-review regressions: unencodable id and retained results -----

# An id String that cannot be encoded as wire JSON (ASCII-8BIT) is
# admitted by Envelope's type-only check through handle_value; the reply
# must not raise while echoing it — it is treated as unreadable and the
# id member is omitted (-32600, never null).
bad_id_string = "bad-id".dup.force_encoding(Encoding::ASCII_8BIT)
out = B.handle_value({ "jsonrpc" => "2.0", "id" => bad_id_string, "method" => "ping" }, surface)
assert_error(out, -32_600, nil, "unencodable ASCII-8BIT id is rejected without id member")
out = B.handle_value({ "jsonrpc" => "2.0", "id" => bad_id_string, "method" => "tools/call",
                       "params" => { "name" => "status" } }, surface)
assert_error(out, -32_600, nil, "unencodable id on tools/call is rejected without id member")
out = B.handle_value({ "jsonrpc" => "1.0", "id" => bad_id_string, "method" => "ping" }, surface)
assert_error(out, -32_600, nil, "unencodable id on invalid envelope keeps no id member")
out = B.handle_value({ "jsonrpc" => "2.0", "id" => "ok-id".dup.force_encoding(Encoding::US_ASCII),
                       "method" => "ping" }, surface)
assert_equal({}, assert_result(out, "ok-id", "US-ASCII id is echoed"), "US-ASCII id: result {}")

# A handler that retains the Hash it returned and mutates nested values
# after the call cannot change a built Reply: the envelope is a deeply
# frozen module-owned copy, and Reply#json still serializes it.
class RetainingHandler < B::Handler
  attr_reader :retained

  def initialize
    @retained = nil
  end

  def invoke(_name, arguments)
    @retained = {
      "content" => [{ "type" => "text", "text" => "retained" }],
      "structuredContent" => { "query" => arguments["query"], "count" => 1 }
    }
    @retained
  end
end
retaining = RetainingHandler.new
retaining_surface = surface_with(retaining)
retained_frame = request(48, "tools/call", { "name" => "lookup", "arguments" => { "query" => "q" } })
out = B.handle_value(retained_frame, retaining_surface)
assert_result(out, 48, "retained handler result built")
before_json = out.json
before_structured = reply_json(out)["result"]["structuredContent"]
assert_equal(true, out.envelope.frozen?, "reply envelope frozen")
assert_equal(true, out.envelope["result"].frozen?, "reply result hash frozen")
assert_equal(true, out.envelope["result"]["structuredContent"].frozen?,
             "reply nested structuredContent frozen")
assert_equal(true, out.envelope["result"]["content"][0].frozen?,
             "reply nested content block frozen")
# The handler mutates its retained Hash (top level and nested) after the reply.
retaining.retained["structuredContent"]["count"] = 999
retaining.retained["content"][0]["text"] = "tampered"
retaining.retained["injected"] = true
assert_equal(before_json, out.json, "retained result mutation does not change Reply#json")
assert_equal(before_structured, reply_json(out)["result"]["structuredContent"],
             "retained result mutation does not change the reply envelope")
assert_equal("retained", reply_json(out)["result"]["content"][0]["text"],
             "retained content text unchanged")

# --- error-oracle negative cases ---------------------------------------
#
# Deliberately wrong reply shapes are asserted against explicitly, so a
# future change cannot quietly swap one for another and still pass.

handler = FixtureHandler.new
surface = surface_with(handler)

# 1. Wrong code: each failure class keeps its own pinned code.
unknown = reply_json(B.handle_value(request(60, "nope/method"), surface))
assert_equal(-32_601, unknown["error"]["code"], "oracle: unknown method is -32601")
refute(unknown["error"]["code"] == -32_603, "oracle: unknown method is not -32603")
parse = reply_json(B.handle_text("nope", surface))
assert_equal(-32_700, parse["error"]["code"], "oracle: bad JSON is -32700")
malformed_params = reply_json(B.handle_value(request(61, "tools/call", { "name" => 5 }), surface))
assert_equal(-32_602, malformed_params["error"]["code"],
             "oracle: known method with bad params is -32602, not -32601")
refute(malformed_params["error"]["code"] == -32_601, "oracle: bad params is not method-not-found")

# 2. Missing / changed id: echoed exactly or absent, never null.
for id in ["abc", 0, -1, 12_345]
  decoded = reply_json(B.handle_value(request(id, "nope/method"), surface))
  assert_equal(id, decoded["id"], "oracle: error reply echoes id #{id.inspect}")
  assert_equal(false, decoded["id"].nil?, "oracle: echoed id is never null")
end
bad_id = reply_json(B.handle_value({ "jsonrpc" => "2.0", "id" => { "x" => 1 }, "method" => "ping" }, surface))
assert_equal(false, bad_id.key?("id"), "oracle: unreadable id is omitted")
assert_equal(false, bad_id.key?("id") && bad_id["id"].nil?, "oracle: no null id member is emitted")

# 3. Result + error never coexist; every reply has exactly one channel.
all_outcomes = [
  B.handle_text("bad", surface),
  B.handle_value({}, surface),
  B.handle_value(request(62, "ping"), surface),
  B.handle_value(request(63, "nope/method"), surface),
  B.handle_value(request(64, "tools/call", { "name" => "echo", "arguments" => { "text" => 1 } }), surface),
  B.handle_value(request(65, "tools/call", { "name" => "nope" }), surface)
]
all_outcomes.each_with_index do |outcome, index|
  decoded = reply_json(outcome)
  assert(decoded.key?("result") ^ decoded.key?("error"),
         "oracle: outcome #{index} has exactly one of result|error")
end

# 4. Wrong error channel: argument values are in-band, params shape is
# out-of-band -32602, and neither crosses over.
inband = reply_json(B.handle_value(
  request(66, "tools/call", { "name" => "echo", "arguments" => { "text" => 7 } }), surface
))
assert_equal(false, inband.key?("error"), "oracle: schema-invalid arguments never become -32602")
assert_equal(true, inband["result"]["isError"], "oracle: schema-invalid arguments are in-band isError")
shape = reply_json(B.handle_value(request(67, "tools/call", { "name" => 7 }), surface))
assert_equal(false, shape.key?("result"), "oracle: params shape failure never becomes an in-band result")
assert_equal(-32_602, shape["error"]["code"], "oracle: params shape failure is -32602")

# 5. Silently accepted invalid schema: no surface accepts one, and
# tools/list never advertises one.
assert_raises(ArgumentError, "oracle: invalid schema is never silently accepted") do
  B::Surface.new(
    server_info: SERVER_INFO,
    tools: [{ "name" => "broken", "inputSchema" => { "type" => "object", "properties" => { "x" => { "type" => "string", "allOf" => [] } } } }],
    handler: FixtureHandler.new
  )
end
listed = reply_json(B.handle_value(request(68, "tools/list"), surface))
listed["result"]["tools"].each do |tool|
  declared = P.validate_tool(tool)
  assert_equal(P::ToolMetadata, declared.class, "oracle: advertised tool #{tool["name"]} revalidates")
end

# 6. Unexpected notification reply: notification-shaped frames never
# yield a Reply, whatever the method or payload.
silent_notifications = [
  notification("notifications/initialized"),
  notification("notifications/cancelled", { "requestId" => 1 }),
  notification("tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }),
  notification("initialize", { "protocolVersion" => "2025-11-25" }),
  notification("nope/notification"),
  notification("notifications/cancelled", { "requestId" => 2.5 })
]
silent_notifications.each do |frame|
  outcome = B.handle_value(frame, surface)
  assert_equal(B::Silence, outcome.class,
               "oracle: notification #{frame["method"]} never yields a reply")
end

# --- classified-frame seam (#51) ---------------------------------------
# M2 session routing classifies a complete frame once and routes Invalid /
# InboundResponse / Notification itself before handing Request to the
# public boundary seam; handle_classified must be callable without
# re-running Envelope.process/classify and must preserve every outcome.

assert_equal(true, B.respond_to?(:handle_classified),
             "#51: handle_classified is a public boundary seam")

seam_handler = FixtureHandler.new
seam_surface = surface_with(seam_handler)

invalid_classified = Envelope.process("{not json")
assert_equal(Envelope::Invalid, invalid_classified.class,
             "#51: fixture classifies Invalid")
out = B.handle_classified(invalid_classified, seam_surface)
assert_error(out, -32_700, nil, "#51: Invalid classified outcome")

response_classified = Envelope.classify({ "jsonrpc" => "2.0", "id" => 9, "result" => {} })
assert_equal(Envelope::InboundResponse, response_classified.class,
             "#51: fixture classifies InboundResponse")
out = B.handle_classified(response_classified, seam_surface)
assert_silence(out, B::SILENCE_INBOUND_RESPONSE, "#51: InboundResponse classified outcome")

notification_classified = Envelope.classify(notification("notifications/initialized", {}))
assert_equal(Envelope::Notification, notification_classified.class,
             "#51: fixture classifies Notification")
out = B.handle_classified(notification_classified, seam_surface)
assert_silence(out, B::SILENCE_NOTIFICATION, "#51: Notification classified outcome")

request_classified = Envelope.classify(request(70, "ping"))
assert_equal(Envelope::Request, request_classified.class,
             "#51: fixture classifies Request")
out = B.handle_classified(request_classified, seam_surface)
assert_equal({}, assert_result(out, 70, "#51: Request classified outcome"),
             "#51: ping handled through the seam")

call_classified = Envelope.classify(
  request(71, "tools/call", { "name" => "echo", "arguments" => { "text" => "seam" } })
)
out = B.handle_classified(call_classified, seam_surface)
result = assert_result(out, 71, "#51: tools/call through the seam")
assert_equal([{ "type" => "text", "text" => "seam" }], result["content"],
             "#51: seam result content")
assert_equal([["echo", { "text" => "seam" }]], seam_handler.calls,
             "#51: seam dispatches through the surface handler once")

same_frame = request(72, "ping")
direct = B.handle_value(same_frame, seam_surface)
seam = B.handle_classified(Envelope.classify(same_frame), seam_surface)
assert_equal(direct.json, seam.json, "#51: seam matches handle_value for Request")
assert_equal(true, seam.is_a?(B::Reply), "#51: seam Request outcome is a Reply")

bogus = B.handle_classified("not-an-envelope-outcome", seam_surface)
assert_error(bogus, -32_603, nil, "#51: non-Envelope classified value fails closed")

# The public seam does not dispatch on the candidate's class/is_a? and
# rejects BasicObject descendants: both fail closed sanitized without an
# id member and without raising.
class ClassifiedSpoof
  def class
    AotMCP::Protocol::Envelope::Invalid
  end

  def is_a?(_klass)
    true
  end

  def kind_of?(_klass)
    true
  end

  def code
    -32_700
  end

  def id
    1
  end
end
out = B.handle_classified(ClassifiedSpoof.new, seam_surface)
assert_error(out, -32_603, nil, "#51: class/is_a? spoof classified value fails closed")

class ClassifiedBare < BasicObject
end
out = B.handle_classified(ClassifiedBare.new, seam_surface)
assert_error(out, -32_603, nil, "#51: BasicObject classified value fails closed")

# An unencodable id classified by Envelope.classify is also reachable
# through the public seam (not only handle_value); it still fails closed
# as -32600 with the id member absent.
bad_encoding_frame = { "jsonrpc" => "2.0", "id" => "bad".dup.force_encoding("ASCII-8BIT"),
                       "method" => "ping" }
unencodable = B.handle_classified(Envelope.classify(bad_encoding_frame), seam_surface)
assert_error(unencodable, -32_600, nil, "#51: unencodable id through the classified seam")

puts "boundary: PASS"
