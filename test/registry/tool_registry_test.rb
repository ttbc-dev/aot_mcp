# frozen_string_literal: true

# Product contract test for the M2-D static tool registry (issue #43):
# validated registration, deep canonical metadata ownership, atomic
# rejection, seal, stable ordering, explicit lookup, single-page
# tools/list preflight and bounded list size. Expectations are authored
# from docs/server-contract.md (M2-A) and the M1 payload contract.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Registry = AotMCP::ToolRegistry
Payload = AotMCP::Protocol::Payload
Codec = AotMCP::Protocol::JSONCodec

class NoopTool
  def call(_arguments)
    { "content" => [] }
  end
end

def minimal_tool(name)
  { "name" => name, "inputSchema" => { "type" => "object" } }
end

def state_of(registry)
  {
    "sealed" => registry.sealed?,
    "size" => registry.size,
    "names" => registry.names,
    "list" => registry.list_result.to_h
  }
end

def contains_identity?(value, target)
  return true if value.equal?(target)

  if value.is_a?(Hash)
    value.each_value do |entry|
      return true if contains_identity?(entry, target)
    end
  elsif value.is_a?(Array)
    value.each do |entry|
      return true if contains_identity?(entry, target)
    end
  end
  false
end

# --- Valid registration: multiple tools, optional outputSchema --------

registry = Registry.new
assert_equal(false, registry.sealed?, "new registry is unsealed")
assert_equal([], registry.names, "new registry has no names")
assert_equal([], registry.list, "new registry list is empty")

handler_a = NoopTool.new
handler_b = NoopTool.new
assert_equal(nil, registry.register(minimal_tool("alpha"), handler_a),
             "register returns nil on success")
full_output = {
  "type" => "object",
  "properties" => { "count" => { "type" => "integer", "minimum" => 0 } },
  "required" => ["count"]
}
full_decl = {
  "name" => "beta",
  "title" => "Beta tool",
  "description" => "Second tool",
  "inputSchema" => {
    "type" => "object",
    "properties" => { "query" => { "type" => "string", "minLength" => 1 } },
    "required" => ["query"],
    "additionalProperties" => false
  },
  "outputSchema" => full_output,
  "annotations" => { "readOnlyHint" => true, "openWorldHint" => false },
  "icons" => [{ "src" => "https://example.com/i.png", "sizes" => ["48x48"] }],
  "execution" => { "taskSupport" => "forbidden" },
  "_meta" => { "owner" => "team", "labels" => ["a", "b"] }
}
registry.register(full_decl, handler_b)
assert_equal(2, registry.size, "two tools registered")
assert_equal(["alpha", "beta"], registry.names, "insertion order preserved")
assert_equal("Beta tool", registry.lookup("beta").title, "full metadata parsed")
assert_equal(full_output, registry.lookup("beta").output_schema,
             "optional outputSchema accepted and stored")
assert_equal(nil, registry.lookup("alpha").output_schema,
             "absent outputSchema stays nil")
assert_equal(handler_a, registry.handler_for("alpha"), "handler lookup hit")
assert_equal(handler_b, registry.handler_for("beta"), "second handler lookup hit")
assert_equal(nil, registry.handler_for("missing"), "handler lookup miss is nil")

# --- tools/list metadata conforms to M1 and leaks no handler/internal --

result = registry.list_result
assert_equal(Payload::ListToolsResult, result.class, "list_result is M1 ListToolsResult")
wire = result.to_h
assert_equal(["tools"], wire.keys, "tools/list result has only the tools member")
assert_equal(false, wire.key?("nextCursor"), "single-page result never emits nextCursor")
revalidated = Payload.validate_list_tools_result(wire)
assert_equal(Payload::ListToolsResult, revalidated.class,
             "list_result.to_h re-validates as M1 ListToolsResult")
assert_equal(wire, Codec.decode(Codec.encode(wire)),
             "tools/list result round-trips through the M1 codec")
assert_equal(["alpha", "beta"], wire["tools"].map { |tool| tool["name"] },
             "wire list preserves insertion order")
allowed_tool_keys = %w[
  name title description inputSchema outputSchema annotations icons _meta execution
]
wire["tools"].each do |tool|
  tool.each_key do |key|
    assert(allowed_tool_keys.include?(key), "tool metadata member #{key} is an M1 member")
  end
end
assert_equal(false, contains_identity?(wire, handler_a),
             "list metadata never contains handler object A")
assert_equal(false, contains_identity?(wire, handler_b),
             "list metadata never contains handler object B")
assert_equal(false, Codec.encode(wire).include?("handler"),
             "serialized list has no handler field")
assert_equal(false, Codec.encode(wire).include?("sealed"),
             "serialized list has no registry internals")

# --- Invalid names rejected atomically --------------------------------

before = state_of(registry)
invalid_names = ["", "a" * 129, "has space", "bad/slash", "caf\u00e9", 42, nil]
invalid_names.each do |name|
  declaration = { "name" => name, "inputSchema" => { "type" => "object" } }
  e = assert_raises(Registry::InvalidDeclarationError,
                    "invalid tool name #{name.inspect} rejected") do
    registry.register(declaration, NoopTool.new)
  end
  assert(e.message.include?("$.name"), "invalid name error carries M1 path for #{name.inspect}")
  assert_equal(before, state_of(registry), "invalid name leaves registry unchanged")
end

# Missing name member is invalid too.
assert_raises(Registry::InvalidDeclarationError, "missing name rejected") do
  registry.register({ "inputSchema" => { "type" => "object" } }, NoopTool.new)
end
assert_equal(before, state_of(registry), "missing name leaves registry unchanged")

# --- Invalid and unsupported schema/metadata rejected atomically ------

invalid_declarations = [
  ["missing inputSchema", { "name" => "t" }, "$.inputSchema"],
  ["null inputSchema", { "name" => "t", "inputSchema" => nil }, "$.inputSchema"],
  ["array root inputSchema", { "name" => "t", "inputSchema" => { "type" => "array" } }, "$.inputSchema"],
  ["union root inputSchema", { "name" => "t", "inputSchema" => { "type" => ["object"] } }, "$.inputSchema"],
  ["malformed required keyword",
   { "name" => "t", "inputSchema" => { "type" => "object", "required" => "q" } },
   "$.inputSchema.required"],
  ["null outputSchema",
   { "name" => "t", "inputSchema" => { "type" => "object" }, "outputSchema" => nil },
   "$.outputSchema"],
  ["array root outputSchema",
   { "name" => "t", "inputSchema" => { "type" => "object" }, "outputSchema" => { "type" => "array" } },
   "$.outputSchema"],
  ["bad annotation type",
   { "name" => "t", "inputSchema" => { "type" => "object" },
     "annotations" => { "readOnlyHint" => "yes" } },
   "$.annotations.readOnlyHint"],
  ["non-JSON nested _meta",
   { "name" => "t", "inputSchema" => { "type" => "object" },
     "_meta" => { "nested" => Object.new } },
   nil]
]
invalid_declarations.each do |label, declaration, expected_path|
  e = assert_raises(Registry::InvalidDeclarationError, "#{label} rejected") do
    registry.register(declaration, NoopTool.new)
  end
  if expected_path
    assert(e.message.include?(expected_path), "#{label}: error carries M1 path #{expected_path}")
  end
  assert_equal(before, state_of(registry), "#{label} leaves registry unchanged")
end

cyclic_meta = { "loop" => nil }
cyclic_meta["loop"] = cyclic_meta
assert_raises(Registry::InvalidDeclarationError, "cyclic _meta rejected atomically") do
  registry.register({ "name" => "t", "inputSchema" => { "type" => "object" }, "_meta" => cyclic_meta },
                    NoopTool.new)
end
assert_equal(before, state_of(registry), "cyclic _meta leaves registry unchanged")

unsupported_declarations = [
  ["unsupported schema keyword",
   { "name" => "t", "inputSchema" => { "type" => "object", "pattern" => "^x$" } },
   "$.inputSchema.pattern"],
  ["unsupported schema dialect",
   { "name" => "t", "inputSchema" => { "type" => "object", "$schema" => "http://json-schema.org/draft-07/schema#" } },
   "$.inputSchema.$schema"],
  ["unsupported outputSchema keyword",
   { "name" => "t", "inputSchema" => { "type" => "object" },
     "outputSchema" => { "type" => "object", "allOf" => [] } },
   "$.outputSchema.allOf"],
  ["task-augmented execution advertisement",
   { "name" => "t", "inputSchema" => { "type" => "object" },
     "execution" => { "taskSupport" => "optional" } },
   "$.execution.taskSupport"],
  ["unknown tool member",
   { "name" => "t", "inputSchema" => { "type" => "object" }, "futureField" => true },
   "$.futureField"],
  ["unknown annotation member",
   { "name" => "t", "inputSchema" => { "type" => "object" },
     "annotations" => { "futureHint" => true } },
   "$.annotations.futureHint"]
]
unsupported_declarations.each do |label, declaration, expected_path|
  e = assert_raises(Registry::UnsupportedDeclarationError, "#{label} rejected") do
    registry.register(declaration, NoopTool.new)
  end
  assert(e.message.include?(expected_path), "#{label}: error carries M1 path #{expected_path}")
  assert_equal(before, state_of(registry), "#{label} leaves registry unchanged")
end

# --- Invalid handlers rejected atomically -----------------------------

class RespondToSpoofHandler
  def respond_to?(_name, _include_private = false)
    true
  end
end

class PrivateCallHandler
  def call(_arguments)
    { "content" => [] }
  end
  private :call
end

class ExplodingRespondToHandler
  def respond_to_missing?(_name, _include_private = false)
    raise "boom"
  end
end

class ZeroArityHandler
  def call
    { "content" => [] }
  end
end

class TwoArityHandler
  def call(_arguments, _context)
    { "content" => [] }
  end
end

class ThreeArityHandler
  def call(_a, _b, _c)
    { "content" => [] }
  end
end

class OptionalArgHandler
  def call(arguments = nil)
    arguments
  end
end

class VariadicArgHandler
  def call(*arguments)
    arguments
  end
end

class OneRequiredOptionalHandler
  def call(arguments, extra = nil)
    [arguments, extra]
  end
end

class KeywordOnlyHandler
  def call(**options)
    options
  end
end

class RequiredKeywordHandler
  def call(flag:)
    flag
  end
end

class PositionalRequiredKeywordHandler
  def call(arguments, flag:)
    [arguments, flag]
  end
end

class SplatRequiredKeywordHandler
  def call(*arguments, flag:)
    [arguments, flag]
  end
end

class PositionalOptionalKeywordHandler
  def call(arguments, flag: nil)
    [arguments, flag]
  end
end

class KeywordOnlyOptionalHandler
  def call(flag: nil)
    flag
  end
end

class ContextRequiredKeywordHandler
  def call(arguments, context, flag:)
    [arguments, context, flag]
  end
end

class ForwardingHandler
  def call(...)
    :forwarded
  end
end

assert_raises(Registry::InvalidHandlerError, "nil handler rejected") do
  registry.register(minimal_tool("newtool"), nil)
end
assert_raises(Registry::InvalidHandlerError, "object without call rejected") do
  registry.register(minimal_tool("newtool"), Object.new)
end
assert_raises(Registry::InvalidHandlerError, "private call rejected") do
  registry.register(minimal_tool("newtool"), PrivateCallHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "respond_to spoof without call rejected") do
  registry.register(minimal_tool("newtool"), RespondToSpoofHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "exploding respond_to_missing rejected") do
  registry.register(minimal_tool("newtool"), ExplodingRespondToHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "zero-arity call rejected") do
  registry.register(minimal_tool("newtool"), ZeroArityHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "three-required-arity call rejected") do
  registry.register(minimal_tool("newtool"), ThreeArityHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "keyword-only **options call rejected") do
  registry.register(minimal_tool("newtool"), KeywordOnlyHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "required-keyword call rejected") do
  registry.register(minimal_tool("newtool"), RequiredKeywordHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "positional plus required-keyword call rejected") do
  registry.register(minimal_tool("newtool"), PositionalRequiredKeywordHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "splat plus required-keyword call rejected") do
  registry.register(minimal_tool("newtool"), SplatRequiredKeywordHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "keyword-only optional-keyword call rejected") do
  registry.register(minimal_tool("newtool"), KeywordOnlyOptionalHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "context-aware required-keyword call rejected") do
  registry.register(minimal_tool("newtool"), ContextRequiredKeywordHandler.new)
end
assert_equal(before, state_of(registry), "invalid handlers leave registry unchanged")

# Optional/variadic call signatures that still accept call(arguments) are
# valid fixed-interface handlers.
arity_registry = Registry.new
arity_registry.register(minimal_tool("optional"), OptionalArgHandler.new)
arity_registry.register(minimal_tool("variadic"), VariadicArgHandler.new)
arity_registry.register(minimal_tool("one_optional"), OneRequiredOptionalHandler.new)
arity_registry.register(minimal_tool("optional_keyword"), PositionalOptionalKeywordHandler.new)
arity_registry.register(minimal_tool("context_aware"), TwoArityHandler.new)
arity_registry.register(minimal_tool("forwarding"), ForwardingHandler.new)
assert_equal(["optional", "variadic", "one_optional", "optional_keyword", "context_aware", "forwarding"],
             arity_registry.names,
             "legacy one-positional and exact two-required context-aware signatures are accepted")
assert_equal(false, arity_registry.context_aware_handler?(arity_registry.handler_for("forwarding")),
             "argument forwarding remains legacy")
assert_equal(false, arity_registry.context_aware_handler?(arity_registry.handler_for("one_optional")),
             "optional second positional remains legacy")
assert_equal(true, arity_registry.context_aware_handler?(arity_registry.handler_for("context_aware")),
             "exact two-required signature is context-aware")

# --- Duplicate names rejected; stable order preserved -----------------

e = assert_raises(Registry::DuplicateNameError, "duplicate tool name rejected") do
  registry.register(minimal_tool("alpha"), NoopTool.new)
end
assert(e.message.include?("alpha"), "duplicate error names the tool")
assert_equal(before, state_of(registry), "duplicate leaves order and metadata unchanged")

# --- Metadata ownership and isolation at every depth ------------------

iso = Registry.new
caller_meta = { "owner" => "team".dup, "labels" => ["alpha".dup], "nested" => { "flag" => true } }
caller_schema = {
  "type" => "object",
  "properties" => { "text" => { "type" => "string".dup, "title" => "Text".dup } },
  "required" => ["text".dup]
}
caller_annotations = { "title" => "Echo".dup, "readOnlyHint" => true }
caller_icons = [{ "src" => "https://example.com/i.png".dup, "sizes" => ["48x48".dup] }]
caller_decl = {
  "name" => "echo".dup,
  "description" => "desc".dup,
  "inputSchema" => caller_schema,
  "annotations" => caller_annotations,
  "icons" => caller_icons,
  "_meta" => caller_meta
}
expected = {
  "name" => "echo",
  "description" => "desc",
  "inputSchema" => {
    "type" => "object",
    "properties" => { "text" => { "type" => "string", "title" => "Text" } },
    "required" => ["text"]
  },
  "annotations" => { "title" => "Echo", "readOnlyHint" => true },
  "icons" => [{ "src" => "https://example.com/i.png", "sizes" => ["48x48"] }],
  "_meta" => { "owner" => "team", "labels" => ["alpha"], "nested" => { "flag" => true } }
}
iso.register(caller_decl, NoopTool.new)

# Caller mutates every level of the original declaration after register.
caller_decl["name"] << "-pwned"
caller_decl["description"] << "-pwned"
caller_schema["type"] = "array"
caller_schema["properties"]["text"]["type"] = "integer"
caller_schema["properties"]["text"]["title"] << "-pwned"
caller_schema["required"] << "extra"
caller_annotations["title"] << "-pwned"
caller_icons[0]["src"] << "-pwned"
caller_icons[0]["sizes"] << "96x96"
caller_meta["owner"] << "-pwned"
caller_meta["labels"] << "beta"
caller_meta["nested"]["flag"] = false

assert_equal(["echo"], iso.names, "caller mutation cannot rename the tool")
assert_equal(nil, iso.lookup("echo-pwned"), "mutated caller name is not a lookup key")
assert_equal(expected, iso.lookup("echo").to_h,
             "stored metadata is isolated from caller mutation at every depth")
assert_equal(expected, iso.list_result.to_h["tools"][0],
             "list metadata is isolated from caller mutation at every depth")

# Returned lookup/list metadata is immutable at every depth.
assert(iso.list.frozen?, "list array is frozen")
assert(iso.names.frozen?, "names array is frozen")
assert(iso.lookup("echo").frozen?, "lookup ToolMetadata is frozen")
assert_raises(FrozenError, "stored inputSchema root cannot be mutated") do
  iso.lookup("echo").input_schema["type"] = "array"
end
assert_raises(FrozenError, "stored nested inputSchema property cannot be mutated") do
  iso.lookup("echo").input_schema["properties"]["text"]["type"] = "integer"
end
assert_raises(FrozenError, "stored nested _meta cannot be mutated") do
  iso.lookup("echo").meta["nested"]["flag"] = false
end
assert_raises(FrozenError, "stored nested _meta array cannot be mutated") do
  iso.lookup("echo").meta["labels"] << "x"
end
assert_raises(FrozenError, "stored annotation string cannot be mutated") do
  iso.lookup("echo").annotations.title << "x"
end
returned = iso.list_result.to_h
assert_raises(FrozenError, "returned tool metadata nested schema cannot be mutated") do
  returned["tools"][0]["inputSchema"]["properties"]["text"]["type"] = "integer"
end
assert_raises(FrozenError, "returned tool metadata nested _meta cannot be mutated") do
  returned["tools"][0]["_meta"]["nested"]["flag"] = false
end
assert_raises(FrozenError, "returned tool metadata annotation cannot be mutated") do
  returned["tools"][0]["annotations"]["title"] << "x"
end
returned["tools"] = []
assert_equal(1, iso.list_result.to_h["tools"].length,
             "mutating a returned to_h copy cannot change the registry")

# --- Empty registry and seal semantics --------------------------------

empty = Registry.new
assert_equal([], empty.names, "empty names")
assert_equal([], empty.list, "empty list")
assert_equal({ "tools" => [] }, empty.list_result.to_h, "empty list result is tools:[]")
assert_equal(Payload::ListToolsResult,
             Payload.validate_list_tools_result(empty.list_result.to_h).class,
             "empty list result validates as M1 ListToolsResult")
assert_equal(false, empty.list_result.to_h.key?("nextCursor"),
             "empty list result has no nextCursor")
assert_equal(nil, empty.lookup("anything"), "empty lookup miss")
assert_equal(nil, empty.handler_for("anything"), "empty handler lookup miss")
assert_equal(nil, empty.seal, "seal returns nil")
assert_equal(true, empty.sealed?, "empty registry seals")
assert_equal(nil, empty.seal, "repeated seal is harmless")
assert_equal(true, empty.sealed?, "repeated seal keeps sealed")
assert_raises(Registry::SealedError, "post-seal registration rejected") do
  empty.register(minimal_tool("late"), NoopTool.new)
end
assert_equal([], empty.names, "post-seal rejection leaves empty registry unchanged")

# Seal on populated registry blocks mutation and preserves lookup/list.
iso_before = state_of(iso)
assert_equal(nil, iso.seal, "populated registry seals")
assert_equal(true, iso.sealed?, "populated registry sealed")
assert_equal(nil, iso.seal, "repeated populated seal harmless")
assert_raises(Registry::SealedError, "post-seal registration raises sealed error") do
  iso.register(minimal_tool("late"), NoopTool.new)
end
assert_equal(iso_before["names"], iso.names, "post-seal rejection leaves names unchanged")
assert_equal(iso_before["list"], iso.list_result.to_h,
             "post-seal rejection leaves list unchanged")
assert_equal(nil, iso.lookup("late"), "post-seal rejected tool is not found")
assert_equal(nil, iso.handler_for("late"), "post-seal rejected handler is not found")
assert_equal("echo", iso.lookup("echo").name, "lookup still works after seal")
assert(iso.handler_for("echo").equal?(iso.handler_for("echo")),
       "handler lookup is stable after seal")

# Lookup guards untrusted key types and keeps exact-name semantics.
assert_equal(nil, iso.lookup(""), "empty lookup name misses")
assert_equal(nil, iso.lookup("ECHO"), "lookup is exact-case")
assert_equal(nil, iso.lookup(42), "non-string lookup misses")
assert_equal(nil, iso.lookup(nil), "nil lookup misses")
assert_equal(nil, iso.handler_for(42), "non-string handler lookup misses")

# --- Limits: 256 tools and 1 MiB compact list result ------------------

many = Registry.new
i = 0
while i < Registry::MAX_TOOLS
  many.register(minimal_tool("tool#{i}"), NoopTool.new)
  i += 1
end
assert_equal(Registry::MAX_TOOLS, many.size, "256 tools accepted")
assert_equal("tool0", many.names[0], "first tool order preserved")
assert_equal("tool255", many.names[255], "last tool order preserved")
many_before = state_of(many)
assert_raises(Registry::LimitExceededError, "257th tool rejected") do
  many.register(minimal_tool("tool256"), NoopTool.new)
end
assert_equal(many_before, state_of(many), "tool-count limit rejection is atomic")
assert_equal(nil, many.lookup("tool256"), "rejected 257th tool is not registered")
many.seal
assert_equal(Registry::MAX_TOOLS, many.size, "256-tool registry seals")

# Exact 1 MiB compact serialized tools/list result is admitted; one byte
# over is rejected atomically.
base_tool = Payload.build_tool(name: "big", input_schema: { "type" => "object" },
                               description: "")
base_bytes = Codec.encode(Payload.build_list_tools_result(tools: [base_tool]).to_h).bytesize
fill = Registry::MAX_LIST_BYTES - base_bytes
assert(fill > 0, "1 MiB list bound leaves room for the description")
exact = Registry.new
exact.register(
  { "name" => "big", "description" => "a" * fill, "inputSchema" => { "type" => "object" } },
  NoopTool.new
)
exact_json = Codec.encode(exact.list_result.to_h)
assert_equal(Registry::MAX_LIST_BYTES, exact_json.bytesize,
             "exact 1 MiB tools/list result admitted")
exact_before = state_of(exact)
assert_raises(Registry::LimitExceededError, "list result over 1 MiB rejected") do
  exact.register(minimal_tool("second"), NoopTool.new)
end
assert_equal(exact_before, state_of(exact), "byte-limit rejection is atomic")
assert_equal(nil, exact.lookup("second"), "rejected over-limit tool not registered")

over = Registry.new
assert_raises(Registry::LimitExceededError, "single tool over 1 MiB list rejected") do
  over.register(
    { "name" => "big", "description" => "a" * (fill + 1), "inputSchema" => { "type" => "object" } },
    NoopTool.new
  )
end
assert_equal([], over.names, "over-limit first registration leaves registry empty")
assert_equal({ "tools" => [] }, over.list_result.to_h,
             "over-limit first registration leaves list empty")

# --- M1 ownership boundary: no wire dispatch in the registry ----------

assert_equal(false, registry.respond_to?(:handle_text), "registry has no wire handler")
assert_equal(false, registry.respond_to?(:handle_value), "registry has no wire value handler")
assert_equal(false, registry.respond_to?(:invoke), "registry has no dispatch invoke")
assert_equal(false, registry.respond_to?(:call), "registry has no call dispatch")

puts "tool_registry: PASS"
