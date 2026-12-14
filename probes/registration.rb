# frozen_string_literal: true

# Probe: static tool registration and dispatch without metaprogramming
# (M0-D, issue #5). Tool handlers are instances of explicitly declared
# classes sharing a fixed `call(arguments)` signature; the registry is a
# plain Array + linear lookup, sealed before serving. This is the shape
# H4 claims compiles and behaves identically on CRuby and Spinel:
#
#   register  name + description + JSON Schema object + handler instance;
#             a duplicate name raises DuplicateToolError (unique-name
#             policy: reject, never shadow or overwrite)
#   seal      registry immutable afterwards — late register raises, and
#             stored metadata stays unreachable from mutation because
#             lookup/list return detached deep copies
#   dispatch  handler.call(arguments) with whatever parsed-JSON value the
#             caller passed; the registry pins the envelope only —
#             {"result" => handler_return} verbatim — CallToolResult
#             shape validation is M1 scope, not the dispatcher's
#   errors    handler raise -> mapped isError result (in-band);
#             unknown tool -> protocol-level error object (-32602)
#
# Schema and wire-shape notes (MCP 2025-11-25): Tool.inputSchema.type is
# fixed to "object" and tools/call params.arguments is always an object,
# so every registered schema below is object-typed and every happy-path
# call_* cell passes an object matching its tool's declared schema. The
# err_* cells additionally pass non-object arguments (scalar/null/array)
# that a conformant request can never produce — deliberate dispatch-
# strength cases proving the dispatch layer is shape-agnostic and that
# handler self-validation maps to isError. Schema validation itself is
# M1 scope: once it lands, inputs violating a declared inputSchema are
# rejected with -32602 before dispatch; this probe pins the convention
# that whatever reaches the handler and raises maps in-band to isError.
#
# Deterministic output; compared against probes/registration.out by
# tools/check.rb (CRuby) and `make native-probes` (Spinel). Structured
# output goes through JSON.generate only — never Hash#inspect (D01) — and
# rescued-exception output prints only program-supplied literal messages.
# The consumer-extension property is demonstrated by
# probes/support/shout_tool.rb: it contains only a class.

require "json"
require_relative "support/shout_tool"

# Registry metadata is plain JSON data; storing and returning detached
# copies keeps registered entries unreachable from caller- or
# reader-side mutation.
def deep_copy(value)
  JSON.parse(JSON.generate(value))
end

class RegistrySealedError < StandardError
end

class DuplicateToolError < StandardError
end

class Registry
  def initialize
    @tools = []
    @sealed = false
  end

  def register(name, description, input_schema, handler)
    raise RegistrySealedError, "registry is sealed" if @sealed
    unless find_tool(name).nil?
      raise DuplicateToolError, "duplicate tool name: #{name}"
    end

    @tools << {"name" => name, "description" => description,
               "schema" => deep_copy(input_schema), "handler" => handler}
    nil
  end

  def seal!
    @sealed = true
    nil
  end

  def sealed?
    @sealed
  end

  def names
    @tools.map { |t| t["name"] }
  end

  def find_tool(name)
    @tools.each { |t| return t if t["name"] == name }
    nil
  end

  def lookup(name)
    tool = find_tool(name)
    return nil if tool.nil?

    {"name" => tool["name"], "description" => tool["description"],
     "schema" => deep_copy(tool["schema"]), "handler" => tool["handler"]}
  end

  def list
    @tools.map do |t|
      {"name" => t["name"], "description" => t["description"],
       "inputSchema" => deep_copy(t["schema"])}
    end
  end

  def call(name, arguments)
    tool = find_tool(name)
    if tool.nil?
      return {"error" => {"code" => -32_602,
                          "message" => "unknown tool: #{name}"}}
    end

    begin
      {"result" => tool["handler"].call(arguments)}
    rescue StandardError => e
      {"result" => {"isError" => true,
                    "content" => [{"type" => "text", "text" => e.message}]}}
    end
  end
end

class EchoTool
  def call(arguments)
    raise ArgumentError, "echo expects an object" unless arguments.is_a?(Hash)
    raise ArgumentError, "echo expects string text" unless arguments["text"].is_a?(String)

    {"content" => [{"type" => "text", "text" => "echo:#{arguments["text"]}"}]}
  end
end

class SumTool
  def call(arguments)
    raise ArgumentError, "sum expects an object" unless arguments.is_a?(Hash)
    unless arguments["numbers"].is_a?(Array)
      raise ArgumentError, "sum expects a numbers array"
    end

    total = 0
    arguments["numbers"].each do |el|
      raise ArgumentError, "sum elements must be numbers" unless el.is_a?(Integer) || el.is_a?(Float)

      total += el
    end
    {"content" => [{"type" => "text", "text" => "sum:#{total}"}]}
  end
end

def show(label, value)
  puts "#{label}: #{value}"
end

def call_wire(registry, label, name, arguments_json)
  show label, JSON.generate(registry.call(name, JSON.parse(arguments_json)))
end

# --- Registration phase ---------------------------------------------------

registry = Registry.new
show "sealed_initial", registry.sealed?

registry.register("echo", "Echo the text argument back",
                  {"type" => "object",
                   "properties" => {"text" => {"type" => "string"}},
                   "required" => ["text"], "additionalProperties" => false},
                  EchoTool.new)
registry.register("sum", "Sum a JSON array of numbers",
                  {"type" => "object",
                   "properties" => {"numbers" => {"type" => "array",
                                                 "items" => {"type" => "number"}}},
                   "required" => ["numbers"], "additionalProperties" => false},
                  SumTool.new)
show "names_after_two", registry.names.join(",")

# Consumer extension point: the third tool costs exactly one new class
# (probes/support/shout_tool.rb) plus this register call. The Registry,
# dispatch path, and built-in tools above are untouched.
registry.register("shout", "Upcase a string and add a bang",
                  {"type" => "object",
                   "properties" => {"text" => {"type" => "string"}},
                   "required" => ["text"], "additionalProperties" => false},
                  ShoutTool.new)

# MCP requires unique tool names in tools/list; the policy is reject.
begin
  registry.register("echo", "Duplicate of the echo tool", {}, EchoTool.new)
  show "register_duplicate", "no-error"
rescue DuplicateToolError => e
  show "register_duplicate", "#{e.class}:#{e.message}"
end
show "names_after_dup", registry.names.join(",")

registry.seal!
show "sealed_after", registry.sealed?
show "names_final", registry.names.join(",")
show "lookup_hit", !registry.lookup("echo").nil?
show "lookup_miss", registry.lookup("nope").nil?
show "list_wire", JSON.generate({"tools" => registry.list})

begin
  registry.register("late", "Registered after sealing", {}, SumTool.new)
  show "register_after_seal", "no-error"
rescue RegistrySealedError => e
  show "register_after_seal", "#{e.class}:#{e.message}"
end
show "names_unchanged", registry.names.join(",")

# Mutating a lookup or list result must not reach stored metadata: both
# return detached deep copies, so the sealed registry is unaffected.
leaked = registry.lookup("echo")
leaked["name"] = "pwned"
leaked["schema"]["type"] = "PWNED"
registry.list[1]["inputSchema"]["type"] = "PWNED"
show "metadata_isolated", JSON.generate(registry.list)

# --- Dispatch: object arguments matching each declared inputSchema -------

call_wire registry, "call_echo", "echo", '{"text":"hi"}'
call_wire registry, "call_echo_extra", "echo", '{"text":"hi","unused":true}'
call_wire registry, "call_sum", "sum", '{"numbers":[1,2,3]}'
call_wire registry, "call_sum_empty", "sum", '{"numbers":[]}'
call_wire registry, "call_sum_float", "sum", '{"numbers":[1.5,2.5]}'
call_wire registry, "call_shout", "shout", '{"text":"yo"}'

# --- Error paths ----------------------------------------------------------
# The err_* cells pass schema-violating and non-object arguments that a
# conformant tools/call can never carry; they pin dispatch strength plus
# the handler-self-validates -> isError convention, not the wire contract.

call_wire registry, "err_echo_scalar", "echo", '42'
call_wire registry, "err_echo_null", "echo", 'null'
call_wire registry, "err_echo_int_text", "echo", '{"text":5}'
call_wire registry, "err_sum_object", "sum", '{"a":1}'
call_wire registry, "err_sum_mixed", "sum", '{"numbers":[1,"x",3]}'
call_wire registry, "err_sum_array", "sum", '[1,2,3]'
call_wire registry, "err_shout_null", "shout", 'null'
call_wire registry, "err_shout_long", "shout", '{"text":"this string is definitely too long"}'
call_wire registry, "err_unknown", "nope", '{}'
call_wire registry, "err_unknown_empty", "", '[]'
