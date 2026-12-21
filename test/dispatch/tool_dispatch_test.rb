# frozen_string_literal: true

# Product contract test for RubyMCP::ToolDispatch (M2-E, issue #44).
# Exercises the real sealed RubyMCP::ToolRegistry through the production
# registry-backed M1-H Boundary adapter: tools/list single-page cursor
# policy, tools/call params/arguments channels, schema/budget validation,
# handler result/outputSchema validation, sanitized error channels,
# invocation counters and recovery on CRuby and the pinned native
# runtime. No transport or lifecycle state is involved.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"
require_relative "../support/consumer_tools/echo_tool"
require_relative "../support/consumer_tools/sum_tool"
require_relative "../support/consumer_tools/shout_tool"

Registry = RubyMCP::ToolRegistry
Dispatch = RubyMCP::ToolDispatch
Boundary = RubyMCP::Protocol::Boundary
Envelope = RubyMCP::Protocol::Envelope
Payload = RubyMCP::Protocol::Payload
Codec = RubyMCP::Protocol::JSONCodec

SERVER_INFO = { "name" => "dispatch-server", "version" => "1.0.0" }

def dispatch_frame(dispatch, id, method, params = :absent)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params == :absent
  dispatch.handle_classified(Envelope.classify(frame))
end

def reply_json(outcome, label)
  assert_equal(Boundary::Reply, outcome.class, "#{label}: Reply outcome")
  Codec.decode(outcome.json)
end

def assert_result_reply(outcome, id, label)
  decoded = reply_json(outcome, label)
  assert_equal("2.0", decoded["jsonrpc"], "#{label}: jsonrpc 2.0")
  assert_equal(id, decoded["id"], "#{label}: exact id echoed")
  assert_equal(false, decoded.key?("error"), "#{label}: result reply has no error member")
  assert_equal(true, decoded.key?("result"), "#{label}: result member present")
  assert_equal(false, outcome.error?, "#{label}: Reply#error? false")
  decoded["result"]
end

def assert_error_reply(outcome, code, id, label)
  decoded = reply_json(outcome, label)
  assert_equal("2.0", decoded["jsonrpc"], "#{label}: jsonrpc 2.0")
  assert_equal(code, decoded["error"]["code"], "#{label}: error code")
  assert_equal(false, decoded.key?("result"), "#{label}: error reply has no result member")
  assert_equal(true, decoded.key?("error"), "#{label}: error member present")
  if id.nil?
    assert_equal(false, decoded.key?("id"), "#{label}: id member absent")
  else
    assert_equal(id, decoded["id"], "#{label}: exact id echoed")
  end
  assert_equal(true, outcome.error?, "#{label}: Reply#error? true")
  decoded
end

def echo_declaration(name = "echo")
  {
    "name" => name,
    "description" => "Echo text",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string", "minLength" => 1 } },
      "required" => ["text"],
      "additionalProperties" => false
    }
  }.freeze
end

def status_declaration(name = "status")
  {
    "name" => name,
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze
end

def structured_declaration(name)
  {
    "name" => name,
    "description" => "Structured numbers tool",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "numbers" => { "type" => "array", "items" => { "type" => "number" } }
      },
      "required" => ["numbers"],
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => { "total" => { "type" => "number" } },
      "required" => ["total"],
      "additionalProperties" => false
    }
  }.freeze
end

class DispatchEchoHandler
  attr_reader :calls

  def initialize
    @calls = []
  end

  def call(arguments)
    @calls << arguments
    { "content" => [{ "type" => "text", "text" => "echo:#{arguments["text"]}" }] }
  end
end

class DispatchStatusHandler
  attr_reader :calls

  def initialize
    @calls = []
  end

  def call(arguments)
    @calls << arguments
    { "content" => [{ "type" => "text", "text" => "status ok" }] }
  end
end

class DispatchStructuredHandler
  attr_reader :calls

  def initialize(mode)
    @mode = mode
    @calls = []
  end

  def call(arguments)
    @calls << arguments
    if @mode == "tool_error"
      { "content" => [{ "type" => "text", "text" => "tool said no" }], "isError" => true }
    elsif @mode == "mismatch"
      { "content" => [{ "type" => "text", "text" => "sum:6" }],
        "structuredContent" => { "total" => "six" } }
    elsif @mode == "missing_structured"
      { "content" => [{ "type" => "text", "text" => "sum:6" }] }
    elsif @mode == "bad_content"
      { "content" => "not-an-array" }
    elsif @mode == "non_json"
      { "content" => [{ "type" => "text", "text" => "sum:6" }],
        "structuredContent" => { "total" => Object.new } }
    elsif @mode == "raise"
      raise RuntimeError, "SECRET-TOKEN-12345 internal detail"
    else
      total = 0
      arguments["numbers"].each { |number| total += number }
      { "content" => [{ "type" => "text", "text" => "sum:#{total}" }],
        "structuredContent" => { "total" => total } }
    end
  end
end

# --- construction requires a sealed real registry ----------------------

unsealed = Registry.new
unsealed.register(echo_declaration, DispatchEchoHandler.new)
assert_raises(ArgumentError, "unsealed registry is rejected") do
  Dispatch.new(registry: unsealed, server_info: SERVER_INFO)
end
assert_raises(ArgumentError, "non-registry object is rejected") do
  Dispatch.new(registry: Object.new, server_info: SERVER_INFO)
end
assert_raises(ArgumentError, "invalid server_info is rejected") do
  empty_registry = Registry.new
  empty_registry.seal
  Dispatch.new(registry: empty_registry, server_info: { "name" => "missing-version" })
end

empty_registry = Registry.new
empty_registry.seal
empty_dispatch = Dispatch.new(registry: empty_registry, server_info: SERVER_INFO)
assert_equal(true, empty_dispatch.handler_adapter.is_a?(Boundary::Handler),
             "registry adapter subclasses Boundary::Handler")
assert_raises(Boundary::HandlerContractError, "adapter direct miss fails closed") do
  empty_dispatch.handler_adapter.invoke("missing", {})
end

# Empty registry still serves the single-page empty tools/list result.
empty_result = assert_result_reply(
  dispatch_frame(empty_dispatch, "empty-list", "tools/list"), "empty-list", "empty tools/list"
)
assert_equal({ "tools" => [] }, empty_result, "empty registry tools/list is []")
assert_equal(false, empty_result.key?("nextCursor"), "empty tools/list has no nextCursor")

# --- M2-A single-page cursor policy -------------------------------------

cursor_cases = [
  [:absent, :absent],
  ["omitted", {}],
  ["empty string", { "cursor" => "" }],
  ["unrecognized", { "cursor" => "page-2" }],
  ["unicode string", { "cursor" => "ページ" }]
]
cursor_cases.each do |label, params|
  result = assert_result_reply(
    dispatch_frame(empty_dispatch, 0, "tools/list", params), 0, "cursor #{label}"
  )
  assert_equal({ "tools" => [] }, result, "cursor #{label}: same single page")
  assert_equal(false, result.key?("nextCursor"), "cursor #{label}: no nextCursor")
end

assert_error_reply(dispatch_frame(empty_dispatch, "null-cursor", "tools/list", { "cursor" => nil }),
                   -32_602, "null-cursor", "tools/list null cursor")
assert_error_reply(dispatch_frame(empty_dispatch, -3, "tools/list", { "cursor" => 5 }),
                   -32_602, -3, "tools/list non-string cursor")

# --- multiple consumer tools through real registry ----------------------

consumer_registry = Registry.new
consumer_registry.register(EchoTool::METADATA, EchoTool.new)
consumer_registry.register(SumTool::METADATA, SumTool.new)
consumer_registry.register(ShoutTool::METADATA, ShoutTool.new)
consumer_registry.seal
consumer_dispatch = Dispatch.new(registry: consumer_registry, server_info: SERVER_INFO)

list_result = assert_result_reply(
  dispatch_frame(consumer_dispatch, "list-1", "tools/list"), "list-1", "multiple tools/list"
)
assert_equal(["echo", "sum", "shout"], list_result["tools"].map { |tool| tool["name"] },
             "tools/list preserves sealed insertion order")
assert_equal(false, list_result.key?("nextCursor"), "multiple tools/list has no nextCursor")
assert_equal(Payload::ListToolsResult, Payload.validate_list_tools_result(list_result).class,
             "tools/list result validates as M1 ListToolsResult")
assert_equal(["description", "inputSchema", "name"], list_result["tools"][0].keys.sort,
             "echo metadata contains only Tool members")
list_result["tools"].each do |tool|
  assert_equal(false, tool.key?("handler"), "tools/list never exposes handler member")
  assert_equal(false, tool.key?("call"), "tools/list never exposes handler call interface")
end
list_json = Codec.encode(list_result)
assert_equal(false, list_json.include?("EchoTool"), "tools/list never leaks handler class names")
assert_equal(false, list_json.include?("SumTool"), "tools/list never leaks handler class names")

cursor_page = assert_result_reply(
  dispatch_frame(consumer_dispatch, "cursor-page", "tools/list", { "cursor" => "whatever" }),
  "cursor-page", "non-empty registry string cursor"
)
assert_equal(["echo", "sum", "shout"], cursor_page["tools"].map { |tool| tool["name"] },
             "non-empty string cursor returns the same full page")
assert_equal(false, cursor_page.key?("nextCursor"), "non-empty string cursor emits no nextCursor")

echo_result = assert_result_reply(
  dispatch_frame(consumer_dispatch, 1, "tools/call", { "name" => "echo", "arguments" => { "text" => "hi" } }),
  1, "consumer echo tools/call"
)
assert_equal([{ "type" => "text", "text" => "echo:hi" }], echo_result["content"],
             "consumer echo result content")
sum_result = assert_result_reply(
  dispatch_frame(consumer_dispatch, 2, "tools/call", { "name" => "sum", "arguments" => { "numbers" => [1, 2, 3] } }),
  2, "consumer sum tools/call"
)
assert_equal("sum:6", sum_result["content"][0]["text"], "consumer sum result text")
assert_equal({ "total" => 6 }, sum_result["structuredContent"], "consumer sum structured content")
shout_result = assert_result_reply(
  dispatch_frame(consumer_dispatch, 3, "tools/call", { "name" => "shout", "arguments" => { "text" => "yo" } }),
  3, "consumer shout tools/call"
)
assert_equal("shout:YO!", shout_result["content"][0]["text"], "consumer shout result text")

# --- full dispatch error-channel and recovery matrix --------------------

echo_handler = DispatchEchoHandler.new
status_handler = DispatchStatusHandler.new
structured_ok = DispatchStructuredHandler.new("ok")
structured_tool_error = DispatchStructuredHandler.new("tool_error")
structured_mismatch = DispatchStructuredHandler.new("mismatch")
structured_missing = DispatchStructuredHandler.new("missing_structured")
structured_bad = DispatchStructuredHandler.new("bad_content")
structured_non_json = DispatchStructuredHandler.new("non_json")
structured_raising = DispatchStructuredHandler.new("raise")

matrix_registry = Registry.new
matrix_registry.register(echo_declaration("echo"), echo_handler)
matrix_registry.register(status_declaration("status"), status_handler)
matrix_registry.register(structured_declaration("structured_ok"), structured_ok)
matrix_registry.register(structured_declaration("structured_tool_error"), structured_tool_error)
matrix_registry.register(structured_declaration("structured_mismatch"), structured_mismatch)
matrix_registry.register(structured_declaration("structured_missing"), structured_missing)
matrix_registry.register(structured_declaration("structured_bad"), structured_bad)
matrix_registry.register(structured_declaration("structured_non_json"), structured_non_json)
matrix_registry.register(structured_declaration("structured_raising"), structured_raising)
matrix_registry.seal
matrix_dispatch = Dispatch.new(registry: matrix_registry, server_info: SERVER_INFO)

# Valid arguments invoke the handler exactly once with frozen arguments.
valid = assert_result_reply(
  dispatch_frame(matrix_dispatch, 0, "tools/call", { "name" => "echo", "arguments" => { "text" => "hello" } }),
  0, "valid echo call"
)
assert_equal([{ "type" => "text", "text" => "echo:hello" }], valid["content"], "valid echo content")
assert_equal(1, echo_handler.calls.length, "valid echo invoked once")
assert_equal({ "text" => "hello" }, echo_handler.calls[0], "valid echo received arguments")
assert_equal(true, echo_handler.calls[0].frozen?, "valid echo received frozen arguments")

# Omitted arguments normalize to a fresh {} at invocation.
absent = assert_result_reply(
  dispatch_frame(matrix_dispatch, "absent", "tools/call", { "name" => "status" }),
  "absent", "omitted arguments call"
)
assert_equal("status ok", absent["content"][0]["text"], "omitted arguments result")
assert_equal(1, status_handler.calls.length, "omitted arguments invoked once")
assert_equal({}, status_handler.calls[0], "omitted arguments normalized to {}")
assert_equal(true, status_handler.calls[0].frozen?, "normalized arguments frozen")
absent2 = assert_result_reply(
  dispatch_frame(matrix_dispatch, "absent-2", "tools/call", { "name" => "status" }),
  "absent-2", "second omitted arguments call"
)
assert_equal(2, status_handler.calls.length, "second omitted call invoked once")
assert_equal(false, status_handler.calls[0].equal?(status_handler.calls[1]),
             "each omitted-arguments invocation receives a fresh {}")

# Explicit null and malformed arguments/params are -32602 with zero calls.
calls_before = status_handler.calls.length
assert_error_reply(
  dispatch_frame(matrix_dispatch, -3, "tools/call", { "name" => "status", "arguments" => nil }),
  -32_602, -3, "explicit null arguments"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 4, "tools/call", { "name" => "status", "arguments" => [] }),
  -32_602, 4, "array arguments"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 5, "tools/call", { "name" => "status", "arguments" => "x" }),
  -32_602, 5, "string arguments"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 6, "tools/call", { "arguments" => {} }),
  -32_602, 6, "missing name"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 7, "tools/call", { "name" => 5, "arguments" => {} }),
  -32_602, 7, "non-string name"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 8, "tools/call", []),
  -32_602, 8, "non-object params"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 9, "tools/call", nil),
  -32_602, 9, "null params"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 10, "tools/call", { "name" => "status", "task" => { "ttl" => 1000 } }),
  -32_602, 10, "task-augmented call"
)
assert_equal(calls_before, status_handler.calls.length, "invalid arguments/task invoke no handler")

# Unknown and empty tool names are -32602 with zero calls.
assert_error_reply(
  dispatch_frame(matrix_dispatch, 11, "tools/call", { "name" => "nope", "arguments" => {} }),
  -32_602, 11, "unknown tool name"
)
assert_error_reply(
  dispatch_frame(matrix_dispatch, 12, "tools/call", { "name" => "", "arguments" => {} }),
  -32_602, 12, "empty tool name"
)
assert_equal(1, echo_handler.calls.length, "unknown/empty names invoke no echo handler")
assert_equal(calls_before, status_handler.calls.length, "unknown/empty names invoke no status handler")

# Schema-invalid arguments are in-band isError with pinned sanitized text and
# never invoke the handler.
invalid_argument_cases = [
  ["wrong type", { "text" => 42 }, "Invalid arguments for tool echo: $.text (type)"],
  ["missing required", {}, "Invalid arguments for tool echo: $ (required)"],
  ["extra closed property", { "text" => "ok", "extra" => 1 },
   "Invalid arguments for tool echo: $.extra (false)"],
  ["minLength", { "text" => "" }, "Invalid arguments for tool echo: $.text (minLength)"]
]
invalid_argument_cases.each do |label, arguments, expected_text|
  result = assert_result_reply(
    dispatch_frame(matrix_dispatch, "schema-bad", "tools/call",
                   { "name" => "echo", "arguments" => arguments }),
    "schema-bad", "schema-invalid #{label}"
  )
  assert_equal(true, result["isError"], "schema-invalid #{label}: isError true")
  assert_equal([{ "type" => "text", "text" => expected_text }], result["content"],
               "schema-invalid #{label}: sanitized deterministic text")
  assert_equal(false, result.key?("structuredContent"), "schema-invalid #{label}: no structuredContent")
end
assert_equal(1, echo_handler.calls.length, "schema-invalid arguments never invoke echo handler")

# Budget-exhausted arguments fail closed -32603 sanitized with no invocation.
deep_arg = "leaf"
depth_i = 0
while depth_i < 105
  deep_arg = [deep_arg]
  depth_i += 1
end
budget_error = assert_error_reply(
  dispatch_frame(matrix_dispatch, 13, "tools/call",
                 { "name" => "echo", "arguments" => { "text" => deep_arg } }),
  -32_603, 13, "argument evaluation budget exceeded"
)
assert_equal("Internal error", budget_error["error"]["message"],
             "budget exceeded uses sanitized internal message")
assert_equal(false, budget_error.key?("result"), "budget exceeded has no result")
assert_equal(1, echo_handler.calls.length, "budget exceeded never invokes handler")

# Structured success with declared outputSchema.
structured = assert_result_reply(
  dispatch_frame(matrix_dispatch, 14, "tools/call",
                 { "name" => "structured_ok", "arguments" => { "numbers" => [1, 2, 3] } }),
  14, "structured success"
)
assert_equal("sum:6", structured["content"][0]["text"], "structured success text")
assert_equal({ "total" => 6 }, structured["structuredContent"], "structured success content")
assert_equal(1, structured_ok.calls.length, "structured success invoked once")

# Explicitly returned tool error is in-band and exempt from outputSchema.
tool_error = assert_result_reply(
  dispatch_frame(matrix_dispatch, "tool-error", "tools/call",
                 { "name" => "structured_tool_error", "arguments" => { "numbers" => [1] } }),
  "tool-error", "explicit tool error"
)
assert_equal(true, tool_error["isError"], "explicit tool error isError true")
assert_equal("tool said no", tool_error["content"][0]["text"], "explicit tool error content preserved")
assert_equal(false, tool_error.key?("structuredContent"), "explicit tool error has no structuredContent")
assert_equal(1, structured_tool_error.calls.length, "explicit tool error invoked once")

# Output-schema mismatch / missing structuredContent / malformed / non-JSON
# results are sanitized -32603 and never serialized.
mismatch_error = assert_error_reply(
  dispatch_frame(matrix_dispatch, 15, "tools/call",
                 { "name" => "structured_mismatch", "arguments" => { "numbers" => [1] } }),
  -32_603, 15, "output schema mismatch"
)
assert_equal("Internal error", mismatch_error["error"]["message"], "mismatch sanitized message")
assert_equal(false, Codec.encode(mismatch_error).include?("six"), "mismatch result never serialized")
assert_equal(1, structured_mismatch.calls.length, "mismatch invoked once")

assert_error_reply(
  dispatch_frame(matrix_dispatch, 16, "tools/call",
                 { "name" => "structured_missing", "arguments" => { "numbers" => [1] } }),
  -32_603, 16, "missing structuredContent"
)
assert_equal(1, structured_missing.calls.length, "missing structuredContent invoked once")

bad_error = assert_error_reply(
  dispatch_frame(matrix_dispatch, 17, "tools/call",
                 { "name" => "structured_bad", "arguments" => { "numbers" => [1] } }),
  -32_603, 17, "malformed handler result"
)
assert_equal(false, Codec.encode(bad_error).include?("not-an-array"),
             "malformed result never serialized")
assert_equal(1, structured_bad.calls.length, "malformed result invoked once")

assert_error_reply(
  dispatch_frame(matrix_dispatch, 18, "tools/call",
                 { "name" => "structured_non_json", "arguments" => { "numbers" => [1] } }),
  -32_603, 18, "non-JSON handler result"
)
assert_equal(1, structured_non_json.calls.length, "non-JSON result invoked once")

# Handler raise is in-band sanitized text, never -32603 or raw exception text.
raise_result = assert_result_reply(
  dispatch_frame(matrix_dispatch, 19, "tools/call",
                 { "name" => "structured_raising", "arguments" => { "numbers" => [1] } }),
  19, "handler raise"
)
assert_equal(true, raise_result["isError"], "handler raise isError true")
assert_equal([{ "type" => "text", "text" => Boundary::HANDLER_ERROR_TEXT }],
             raise_result["content"], "handler raise fixed sanitized text")
assert_equal(1, structured_raising.calls.length, "handler raise invoked once")
raise_json = Codec.encode(raise_result)
assert_equal(false, raise_json.include?("SECRET-TOKEN-12345"), "handler exception text never on wire")
assert_equal(false, raise_json.include?("RuntimeError"), "handler exception class never on wire")

# Recovery: the same dispatch serves a subsequent successful call after all
# failure classes, with exact IDs and exactly-one result/error channel.
recovery = assert_result_reply(
  dispatch_frame(matrix_dispatch, "", "tools/call", { "name" => "echo", "arguments" => { "text" => "recovered" } }),
  "", "recovery call after failures"
)
assert_equal("echo:recovered", recovery["content"][0]["text"], "recovery result content")
assert_equal(2, echo_handler.calls.length, "recovery call invoked echo once more")
assert_equal(2, status_handler.calls.length, "no stray status invocations")
assert_equal(1, structured_raising.calls.length, "no retry of raising handler")
assert_equal(1, structured_bad.calls.length, "no retry of malformed-result handler")

puts "tool_dispatch: PASS"
