# frozen_string_literal: true

# CRuby-only regression for RubyMCP::Protocol::Boundary::Surface
# (M1-H, issue #30). The pinned Spinel refuses to compile singleton
# methods on an Array receiver ("singleton method on a receiver spinel
# cannot trace to one `new` ..."), so the Array-override cases live
# outside the product gate and are executed manually on CRuby only.
# Excluded from both runners by test/cruby_only/ and never compiled
# natively.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/protocol/boundary"
require_relative "../../lib/ruby_mcp/protocol/payload"

B = RubyMCP::Protocol::Boundary
P = RubyMCP::Protocol::Payload

class SpoofHandler < B::Handler
  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "ok" }] }
  end
end

INFO = P::Implementation.new(name: "spoof-test", version: "1.0.0")
GOOD_TOOL = { "name" => "echo", "inputSchema" => { "type" => "object" } }
BAD_TOOL = { "name" => "bad", "inputSchema" => { "type" => "array" } }

# A caller Array with singleton length/[]/each overrides cannot hide a
# bad tool: elements are read through bound Array#each into a
# module-owned list before validation.
hiding_tools = [BAD_TOOL]
def hiding_tools.length
  0
end
def hiding_tools.[](_i)
  nil
end
def hiding_tools.each
  nil
end
assert_raises(ArgumentError, "Surface: singleton length/[]/each cannot hide a bad tool") do
  B::Surface.new(server_info: INFO, tools: hiding_tools, handler: SpoofHandler.new)
end

# A caller Array with singleton length/[] overrides cannot substitute
# fake entries for the real elements that get validated.
substituting_tools = [GOOD_TOOL]
def substituting_tools.length
  5
end
def substituting_tools.[](_i)
  BAD_TOOL
end
surface = B::Surface.new(server_info: INFO, tools: substituting_tools, handler: SpoofHandler.new)
assert_equal(["echo"], surface.tool_names,
             "Surface: real array element validated, singleton overrides ignored")
assert_equal(BAD_TOOL, substituting_tools[0], "Surface: singleton [] override still works for the caller")

# A class with singleton ancestors/== cannot impersonate a Handler.
class AncestorsSpoof
  def self.ancestors
    [B::Handler]
  end

  def self.==(_other)
    true
  end

  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "spoofed" }] }
  end
end
assert_raises(ArgumentError, "Surface: spoofed class ancestors/== is rejected") do
  B::Surface.new(server_info: INFO, tools: [GOOD_TOOL], handler: AncestorsSpoof.new)
end

# An id String with a singleton encoding override cannot break reply
# construction: reply_id validates with bound String#encoding and echoes
# a module-owned plain String copy.
bad_encoding_id = "spoof-id".dup
def bad_encoding_id.encoding
  raise "singleton encoding must not be called"
end
surface2 = B::Surface.new(server_info: INFO, tools: [GOOD_TOOL], handler: SpoofHandler.new)
out = B.handle_value({ "jsonrpc" => "2.0", "id" => bad_encoding_id, "method" => "ping" }, surface2)
decoded = RubyMCP::Protocol::JSONCodec.decode(out.json)
assert_equal("spoof-id", decoded["id"], "singleton encoding id is echoed from a plain copy")
assert_equal({}, decoded["result"], "singleton encoding id: ping result")
refute(decoded["id"].equal?(bad_encoding_id), "singleton encoding id: echoed id is not the caller object")

# A plain Hash with a singleton equal? override cannot spoof cycle
# detection in Boundary.isolate_json: valid nested arguments are still
# accepted and served.
spoof_equal = { "x" => 1 }
def spoof_equal.equal?(_other)
  true
end
args = { "text" => "x" }
args["opts"] = spoof_equal
spoof_surface = B::Surface.new(server_info: INFO, tools: [
  { "name" => "echo", "inputSchema" => { "type" => "object", "additionalProperties" => true } }
], handler: SpoofHandler.new)
out = B.handle_value({ "jsonrpc" => "2.0", "id" => 7, "method" => "tools/call",
                       "params" => { "name" => "echo", "arguments" => args } }, spoof_surface)
decoded = RubyMCP::Protocol::JSONCodec.decode(out.json)
assert_equal("ok", decoded["result"]["content"][0]["text"],
             "singleton equal? on a nested Hash does not spoof cycle detection")

# A compare_by_identity Hash can iterate string-equal-but-distinct
# keys — members an ordinary String-keyed Hash cannot retain — so the
# isolate_json copy would silently lose one. It must be rejected as
# Boundary::NonJsonValue instead (M1-E copy_json_value admission
# parity). A plain Hash cannot hold duplicate string-equal keys —
# String keys are duplicated+frozen at insertion — so identity-keyed
# input is the only collapse vector.
collapsing_meta = {}
collapsing_meta.compare_by_identity
collapsing_meta["x".dup] = 1
collapsing_meta["x".dup] = 2

class CollapsingResultHandler < B::Handler
  def initialize(meta)
    @meta = meta
  end

  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "ok" }],
      "structuredContent" => { "data" => @meta } }
  end
end

# Nested inside a handler result's structuredContent, the collapsing
# Hash survives M1-G's top-level shape copy and reaches isolate_json.
collapse_surface = B::Surface.new(server_info: INFO, tools: [GOOD_TOOL],
                                  handler: CollapsingResultHandler.new(collapsing_meta))
out = B.handle_value({ "jsonrpc" => "2.0", "id" => 8, "method" => "tools/call",
                       "params" => { "name" => "echo", "arguments" => {} } }, collapse_surface)
decoded = RubyMCP::Protocol::JSONCodec.decode(out.json)
assert_equal(-32603, decoded["error"]["code"],
             "collapsing nested Hash in a handler result is sanitized -32603")

# The same collapse nested inside a tool declaration's _meta is
# rejected at Surface construction.
collapsing_tool_meta = {}
collapsing_tool_meta.compare_by_identity
collapsing_tool_meta["k".dup] = 1
collapsing_tool_meta["k".dup] = 2
assert_raises(ArgumentError, "Surface: tool _meta with collapsing keys is rejected") do
  B::Surface.new(server_info: INFO, handler: SpoofHandler.new, tools: [
    { "name" => "meta-tool", "inputSchema" => { "type" => "object" },
      "_meta" => { "nested" => collapsing_tool_meta } }
  ])
end

# A unique-key compare_by_identity Hash collapses nothing: the copy
# normalizes it to a plain Hash and the value is served (M1-E
# copy_json_value semantics — only a shrinking copy is non-JSON).
unique_meta = {}
unique_meta.compare_by_identity
unique_meta["a".dup] = 1
unique_meta["b".dup] = 2
class UniqueMetaHandler < B::Handler
  def initialize(meta)
    @meta = meta
  end

  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "ok" }],
      "_meta" => { "nested" => @meta } }
  end
end
unique_surface = B::Surface.new(server_info: INFO, tools: [GOOD_TOOL],
                                handler: UniqueMetaHandler.new(unique_meta))
out = B.handle_value({ "jsonrpc" => "2.0", "id" => 10, "method" => "tools/call",
                       "params" => { "name" => "echo", "arguments" => {} } }, unique_surface)
decoded = RubyMCP::Protocol::JSONCodec.decode(out.json)
assert_equal({ "a" => 1, "b" => 2 }, decoded["result"]["_meta"]["nested"],
             "unique-key compare_by_identity Hash is normalized, not rejected")

puts "boundary_surface_spoof: PASS"
