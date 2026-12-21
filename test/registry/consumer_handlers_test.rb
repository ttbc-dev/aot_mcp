# frozen_string_literal: true

# Product contract test for consumer-defined static handlers (M2-D,
# issue #43): three independently authored classes loaded by literal
# require_relative, registered without touching library internals, and
# invoked through the fixed call(arguments) interface on CRuby and the
# pinned native runtime.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"
require_relative "../support/consumer_tools/echo_tool"
require_relative "../support/consumer_tools/sum_tool"
require_relative "../support/consumer_tools/shout_tool"

Registry = RubyMCP::ToolRegistry
Payload = RubyMCP::Protocol::Payload

registry = Registry.new
echo = EchoTool.new
sum = SumTool.new
shout = ShoutTool.new

assert_equal(nil, registry.register(EchoTool::METADATA, echo), "echo registered")
assert_equal(nil, registry.register(SumTool::METADATA, sum), "sum registered")
assert_equal(nil, registry.register(ShoutTool::METADATA, shout), "shout registered")
assert_equal(nil, registry.seal, "registry sealed")

assert_equal(["echo", "sum", "shout"], registry.names,
             "all three consumer tool names in insertion order")
assert(registry.lookup("echo").equal?(registry.list[0]), "echo metadata is canonical list entry")
assert(registry.lookup("sum").equal?(registry.list[1]), "sum metadata is canonical list entry")
assert(registry.lookup("shout").equal?(registry.list[2]), "shout metadata is canonical list entry")
assert_equal(false, registry.lookup("sum").output_schema.nil?,
             "sum keeps its declared outputSchema")
assert_equal(nil, registry.lookup("echo").output_schema,
             "echo has no outputSchema")
assert_equal({ "readOnlyHint" => true }, registry.lookup("shout").to_h["annotations"],
             "shout keeps its annotations")

assert(registry.handler_for("echo").equal?(echo), "echo handler instance returned")
assert(registry.handler_for("sum").equal?(sum), "sum handler instance returned")
assert(registry.handler_for("shout").equal?(shout), "shout handler instance returned")
assert_equal(nil, registry.handler_for("unknown"), "unknown handler lookup misses")

echo_result = registry.handler_for("echo").call({ "text" => "hi" })
assert_equal({ "content" => [{ "type" => "text", "text" => "echo:hi" }] }, echo_result,
             "echo consumer handler called through fixed interface")

sum_result = registry.handler_for("sum").call({ "numbers" => [1, 2, 3] })
assert_equal("sum:6", sum_result["content"][0]["text"], "sum consumer handler call")
assert_equal({ "total" => 6 }, sum_result["structuredContent"],
             "sum consumer handler structured content")

shout_result = registry.handler_for("shout").call({ "text" => "yo" })
assert_equal("shout:YO!", shout_result["content"][0]["text"], "shout consumer handler call")

# Consumer handlers are plain classes (not Boundary::Handler subclasses
# and not reflection-driven dispatch): the registry accepts them through
# the single call(arguments) contract only.
assert_equal(false, EchoTool.new.is_a?(RubyMCP::Protocol::Boundary::Handler),
             "echo handler is a plain consumer class")
assert_equal(false, SumTool.new.is_a?(RubyMCP::Protocol::Boundary::Handler),
             "sum handler is a plain consumer class")
assert_equal(false, ShoutTool.new.is_a?(RubyMCP::Protocol::Boundary::Handler),
             "shout handler is a plain consumer class")

# The sealed list result still contains only M1 metadata, never handlers.
wire = registry.list_result.to_h
assert_equal(["echo", "sum", "shout"], wire["tools"].map { |tool| tool["name"] },
             "consumer tools list in insertion order")
assert_equal(false, wire.key?("nextCursor"), "consumer tools list has no nextCursor")
assert_equal(Payload::ListToolsResult, Payload.validate_list_tools_result(wire).class,
             "consumer tools list validates as M1 ListToolsResult")

# --- Invalid handlers rejected before mutation ------------------------

class PrivateCallConsumer
  def call(_arguments)
    { "content" => [] }
  end
  private :call
end

bad = Registry.new
assert_raises(Registry::InvalidHandlerError, "nil consumer handler rejected") do
  bad.register(EchoTool::METADATA, nil)
end
assert_raises(Registry::InvalidHandlerError, "private call consumer rejected") do
  bad.register(EchoTool::METADATA, PrivateCallConsumer.new)
end
assert_equal([], bad.names, "rejected consumer handlers leave registry empty")

puts "consumer_handlers: PASS"
