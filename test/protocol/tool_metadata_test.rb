# frozen_string_literal: true

# Product contract test for Tool metadata validation/building
# (M1-G, issue #29) — docs/protocol-core.md §6 Tool metadata row and
# §8 schema declaration boundary. Expectations are authored literals
# from the pinned MCP 2025-11-25 schema (f440e1ea); inputSchema and
# outputSchema are validated through M1-E Schema::Definition.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/protocol/json_codec"
require_relative "../../lib/ruby_mcp/protocol/payload"

Payload = RubyMCP::Protocol::Payload
InvalidResult = RubyMCP::Protocol::Payload::InvalidResult
Unsupported = RubyMCP::Protocol::Payload::Unsupported
Codec = RubyMCP::Protocol::JSONCodec

def assert_failure(outcome, klass, path, label)
  assert_equal(klass, outcome.class, "#{label}: failure class")
  assert_equal(path, outcome.path, "#{label}: failure path")
  assert(outcome.reason.is_a?(String) && !outcome.reason.empty?,
         "#{label}: failure carries a reason")
  outcome
end

minimal = { "name" => "echo", "inputSchema" => { "type" => "object" } }

# --- Minimal and full Tool metadata -----------------------------------

tool = Payload.validate_tool(minimal)
assert_equal(Payload::ToolMetadata, tool.class, "minimal tool accepted")
assert_equal("echo", tool.name, "tool name parsed")
assert_equal({ "type" => "object" }, tool.input_schema, "input schema accepted")
assert_equal(nil, tool.output_schema, "absent outputSchema stays nil")
assert_equal(nil, tool.annotations, "absent annotations stay nil")
assert_equal({ "name" => "echo", "inputSchema" => { "type" => "object" } }, tool.to_h,
             "minimal tool to_h omits absent optionals")
assert_equal(true, tool.frozen?, "ToolMetadata frozen")

full_input = {
  "type" => "object",
  "properties" => {
    "query" => { "type" => "string", "minLength" => 1, "maxLength" => 64 },
    "limit" => { "type" => "integer", "minimum" => 1, "maximum" => 10 }
  },
  "required" => ["query"],
  "additionalProperties" => false
}
full_output = {
  "type" => "object",
  "properties" => { "count" => { "type" => "integer", "minimum" => 0 } },
  "required" => ["count"]
}
full = {
  "name" => "admin.tools.list",
  "title" => "List admin tools",
  "description" => "Lists tools",
  "inputSchema" => full_input,
  "outputSchema" => full_output,
  "annotations" => {
    "title" => "Admin list",
    "readOnlyHint" => true,
    "destructiveHint" => false,
    "idempotentHint" => false,
    "openWorldHint" => false
  },
  "icons" => [
    { "src" => "https://example.com/icon.png", "mimeType" => "image/png",
      "sizes" => ["48x48", "96x96"], "theme" => "dark" }
  ],
  "execution" => { "taskSupport" => "forbidden" },
  "_meta" => { "x-owner" => "team" }
}
built = Payload.build_tool(
  name: full["name"], input_schema: full_input, description: full["description"],
  title: full["title"], output_schema: full_output, annotations: full["annotations"],
  icons: full["icons"], execution: full["execution"], meta: full["_meta"]
)
assert_equal(Payload::ToolMetadata, built.class, "full tool built")
assert_equal(full_input, built.to_h["inputSchema"], "full inputSchema preserved")
assert_equal(full_output, built.to_h["outputSchema"], "full outputSchema preserved")
assert_equal("List admin tools", built.to_h["title"], "title preserved")
assert_equal("Admin list", built.to_h["annotations"]["title"], "annotations.title preserved")
assert_equal(true, built.to_h["annotations"]["readOnlyHint"], "readOnlyHint preserved")
assert_equal(false, built.to_h["annotations"]["destructiveHint"], "explicit false hint preserved")
assert_equal(false, built.to_h["annotations"]["idempotentHint"], "idempotentHint preserved")
assert_equal(false, built.to_h["annotations"]["openWorldHint"], "openWorldHint preserved")
assert_equal(["48x48", "96x96"], built.to_h["icons"][0]["sizes"], "icon sizes preserved")
assert_equal("dark", built.to_h["icons"][0]["theme"], "icon theme preserved")
assert_equal({ "taskSupport" => "forbidden" }, built.to_h["execution"],
             "execution taskSupport forbidden preserved")
assert_equal({ "x-owner" => "team" }, built.to_h["_meta"], "tool _meta preserved")
assert_equal(full, built.to_h, "full tool to_h round-trips the authored shape")
assert_equal(full, Codec.decode(Codec.encode(built.to_h)),
             "full tool to_h round-trips through the codec")

# The built tool validates identically when fed back.
revalidated = Payload.validate_tool(built.to_h)
assert_equal(Payload::ToolMetadata, revalidated.class, "built tool to_h re-validates")
assert_equal(built.to_h, revalidated.to_h, "re-validated tool to_h is stable")

# execution {} normalizes to the default (omitted)
exec_empty = Payload.validate_tool(
  { "name" => "echo", "inputSchema" => { "type" => "object" }, "execution" => {} }
)
assert_equal(nil, exec_empty.execution, "empty execution normalizes to absent default")
assert_equal(false, exec_empty.to_h.key?("execution"), "empty execution omitted from to_h")

# --- Tool name rules (POLICY: spec SHOULD enforced) -------------------

assert_equal(Payload::ToolMetadata, Payload.validate_tool({ "name" => "a", "inputSchema" => { "type" => "object" } }).class,
             "1-char tool name accepted")
max_name = "a" * 128
assert_equal(Payload::ToolMetadata, Payload.validate_tool({ "name" => max_name, "inputSchema" => { "type" => "object" } }).class,
             "128-char tool name accepted")
%w[getUser DATA_EXPORT_v2 admin.tools.list A-z_0.9].each do |name|
  assert_equal(Payload::ToolMetadata,
               Payload.validate_tool({ "name" => name, "inputSchema" => { "type" => "object" } }).class,
               "allowed tool name #{name} accepted")
end

over_name = "a" * 129
assert_failure(Payload.validate_tool({ "name" => over_name, "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "129-char tool name rejected")
assert_failure(Payload.validate_tool({ "name" => "", "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "empty tool name rejected")
assert_failure(Payload.validate_tool({ "name" => "has space", "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "space in tool name rejected")
assert_failure(Payload.validate_tool({ "name" => "bad/slash", "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "slash in tool name rejected")
assert_failure(Payload.validate_tool({ "name" => "caf\u00e9", "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "non-ASCII tool name rejected")
assert_failure(Payload.validate_tool({ "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "tool name required")
assert_failure(Payload.validate_tool({ "name" => 42, "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "tool name must be a string")

# --- inputSchema / outputSchema through M1-E (pc-sch-root etc.) -------

assert_failure(Payload.validate_tool({ "name" => "t" }),
               InvalidResult, "$.inputSchema", "inputSchema required")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => nil }),
               InvalidResult, "$.inputSchema", "null inputSchema rejected (MUST NOT be null)")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => "x" }),
               InvalidResult, "$.inputSchema", "non-object inputSchema rejected")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "array" } }),
               InvalidResult, "$.inputSchema", "tool schema root must be type object")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => ["object"] } }),
               InvalidResult, "$.inputSchema", "tool schema root union type rejected")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object", "required" => "q" } }),
               InvalidResult, "$.inputSchema.required", "malformed schema keyword reported at nested path")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object", "pattern" => "^x$" } }),
               Unsupported, "$.inputSchema.pattern", "unsupported schema keyword rejected explicitly")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object", "$schema" => "http://json-schema.org/draft-07/schema#" } }),
               Unsupported, "$.inputSchema.$schema", "unsupported schema dialect rejected")

assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" }, "outputSchema" => nil }),
               InvalidResult, "$.outputSchema", "null outputSchema rejected")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" }, "outputSchema" => { "type" => "array" } }),
               InvalidResult, "$.outputSchema", "outputSchema root must be type object")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" }, "outputSchema" => { "type" => "object", "allOf" => [] } }),
               Unsupported, "$.outputSchema.allOf", "unsupported outputSchema keyword rejected")

# --- annotations ------------------------------------------------------

assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "annotations" => { "readOnlyHint" => "yes" } }),
               InvalidResult, "$.annotations.readOnlyHint", "annotation boolean type-checked")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "annotations" => { "title" => 5 } }),
               InvalidResult, "$.annotations.title", "annotation title must be a string")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "annotations" => { "futureHint" => true } }),
               Unsupported, "$.annotations.futureHint", "unknown annotation member rejected explicitly")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "annotations" => "x" }),
               InvalidResult, "$.annotations", "annotations must be an object")

# --- icons ------------------------------------------------------------

assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "icons" => [{ "mimeType" => "image/png" }] }),
               InvalidResult, "$.icons[0].src", "icon src required")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "icons" => [{ "src" => "https://example.com/i.png", "sizes" => "48x48" }] }),
               InvalidResult, "$.icons[0].sizes", "icon sizes must be an array")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "icons" => [{ "src" => "https://example.com/i.png", "sizes" => [48] }] }),
               InvalidResult, "$.icons[0].sizes[0]", "icon size entries must be strings")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "icons" => [{ "src" => "https://example.com/i.png", "theme" => "sepia" }] }),
               InvalidResult, "$.icons[0].theme", "icon theme enum enforced")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" }, "icons" => {} }),
               InvalidResult, "$.icons", "icons must be an array")

# --- execution: task advertisement rejected explicitly ----------------

assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "execution" => { "taskSupport" => "optional" } }),
               Unsupported, "$.execution.taskSupport",
               "taskSupport optional advertises unsupported tasks")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "execution" => { "taskSupport" => "required" } }),
               Unsupported, "$.execution.taskSupport",
               "taskSupport required advertises unsupported tasks")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "execution" => { "taskSupport" => "sometimes" } }),
               InvalidResult, "$.execution.taskSupport",
               "unknown taskSupport enum value is malformed")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "execution" => { "taskSupport" => 5 } }),
               InvalidResult, "$.execution.taskSupport",
               "non-string taskSupport malformed")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "execution" => { "futureExecution" => true } }),
               Unsupported, "$.execution.futureExecution",
               "unknown execution member rejected explicitly")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "execution" => "x" }),
               InvalidResult, "$.execution", "execution must be an object")

# --- unknown Tool members / _meta / extension policy ------------------

assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "futureFeature" => { "enabled" => true } }),
               Unsupported, "$.futureFeature", "unknown tool member rejected explicitly")
assert_failure(Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                       "_meta" => [] }),
               InvalidResult, "$._meta", "tool _meta must be an object")
meta_tool = Payload.validate_tool({ "name" => "t", "inputSchema" => { "type" => "object" },
                                    "_meta" => { "x-note" => "kept" } })
assert_equal({ "x-note" => "kept" }, meta_tool.to_h["_meta"], "tool _meta values pass through")

# --- builders ---------------------------------------------------------

assert_failure(Payload.build_tool(input_schema: { "type" => "object" }),
               InvalidResult, "$.name", "build_tool requires a name")
assert_failure(Payload.build_tool(name: "t", input_schema: { "type" => "array" }),
               InvalidResult, "$.inputSchema", "build_tool validates the schema declaration")
assert_failure(Payload.build_tool(name: "t", input_schema: { "type" => "object", "ref" => "#/x" }),
               Unsupported, "$.inputSchema.ref", "build_tool rejects unsupported schema keyword")

built_min = Payload.build_tool(name: "t", input_schema: { "type" => "object" })
assert_equal({ "name" => "t", "inputSchema" => { "type" => "object" } }, built_min.to_h,
             "build_tool omits nil optionals")

# --- domain admission (INV-009) ---------------------------------------

class ToolStringSubclass < String
end
assert_failure(Payload.validate_tool({ "name" => ToolStringSubclass.new("echo"),
                                       "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "String subclass tool name rejected")
assert_failure(Payload.validate_tool({ ToolStringSubclass.new("name") => "echo",
                                       "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$", "String subclass tool key rejected")

class ToolHashSubclass < Hash
end
assert_failure(Payload.validate_tool(ToolHashSubclass.new),
               InvalidResult, "$", "Hash subclass tool rejected")

class ToolEqualitySpoof
  def ==(_other)
    true
  end
end
assert_failure(Payload.validate_tool(ToolEqualitySpoof.new),
               InvalidResult, "$", "== spoof tool rejected")

assert_failure(Payload.validate_tool({ name: "echo", "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$", "Symbol tool key rejected")

bad_name = "\xFF".dup.force_encoding(Encoding::UTF_8)
assert_failure(Payload.validate_tool({ "name" => bad_name, "inputSchema" => { "type" => "object" } }),
               InvalidResult, "$.name", "invalid-UTF-8 tool name rejected")

# --- input immutability ------------------------------------------------

raw_tool = { "name" => "echo", "inputSchema" => { "type" => "object", "properties" => { "x" => { "type" => "string" } } } }
accepted = Payload.validate_tool(raw_tool)
raw_tool["inputSchema"]["properties"]["x"]["type"] = "integer"
assert_equal({ "type" => "string" }, accepted.to_h["inputSchema"]["properties"]["x"],
             "accepted schema is an independent deep-frozen copy")
raw_tool["name"] = "changed"
assert_equal("echo", accepted.name, "accepted tool name is independent of caller mutation")

puts "tool_metadata: PASS"
