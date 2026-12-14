# frozen_string_literal: true

# Probe: static tool registration and dispatch without metaprogramming
# (M0-D, issue #5). Tool handlers are instances of explicitly declared
# classes sharing a fixed `call(arguments)` signature; the registry is a
# plain Array + linear lookup, sealed before serving. This is the shape
# H4 claims compiles and behaves identically on CRuby and Spinel:
#
#   register  name + description + JSON Schema object + handler instance
#   seal      registry immutable afterwards — late register raises
#   dispatch  handler.call(arguments) with whatever parsed-JSON value the
#             caller passed (object / array / scalar / null)
#   errors    handler raise -> mapped isError result (in-band);
#             unknown tool -> protocol-level error object (-32602)
#
# Deterministic output; compared against probes/registration.out by
# tools/check.rb (CRuby) and `make native-probes` (Spinel). Structured
# output goes through JSON.generate only — never Hash#inspect (D01) — and
# rescued-exception output prints only program-supplied literal messages.
# The consumer-extension property is demonstrated by
# probes/support/shout_tool.rb: it contains only a class.

require "json"
require_relative "support/shout_tool"

class RegistrySealedError < StandardError
end

class Registry
  def initialize
    @tools = []
    @sealed = false
  end

  def register(name, description, input_schema, handler)
    raise RegistrySealedError, "registry is sealed" if @sealed

    @tools << {"name" => name, "description" => description,
               "schema" => input_schema, "handler" => handler}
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

  def lookup(name)
    @tools.each { |t| return t if t["name"] == name }
    nil
  end

  def list
    @tools.map do |t|
      {"name" => t["name"], "description" => t["description"],
       "inputSchema" => t["schema"]}
    end
  end

  def call(name, arguments)
    tool = lookup(name)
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
    raise ArgumentError, "sum expects an array" unless arguments.is_a?(Array)

    total = 0
    arguments.each do |el|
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
                  {"type" => "array", "items" => {"type" => "number"}},
                  SumTool.new)
show "names_after_two", registry.names.join(",")

# Consumer extension point: the third tool costs exactly one new class
# (probes/support/shout_tool.rb) plus this register call. The Registry,
# dispatch path, and built-in tools above are untouched.
registry.register("shout", "Upcase a string and add a bang",
                  {"type" => "string"}, ShoutTool.new)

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

# --- Dispatch: heterogeneous parsed-JSON argument shapes ------------------

call_wire registry, "call_echo", "echo", '{"text":"hi"}'
call_wire registry, "call_echo_extra", "echo", '{"text":"hi","unused":true}'
call_wire registry, "call_sum", "sum", '[1,2,3]'
call_wire registry, "call_sum_empty", "sum", '[]'
call_wire registry, "call_sum_float", "sum", '[1.5,2.5]'
call_wire registry, "call_shout", "shout", '"yo"'

# --- Error paths ----------------------------------------------------------

call_wire registry, "err_echo_scalar", "echo", '42'
call_wire registry, "err_echo_null", "echo", 'null'
call_wire registry, "err_echo_int_text", "echo", '{"text":5}'
call_wire registry, "err_sum_object", "sum", '{"a":1}'
call_wire registry, "err_sum_mixed", "sum", '[1,"x",3]'
call_wire registry, "err_shout_null", "shout", 'null'
call_wire registry, "err_shout_long", "shout", '"this string is definitely too long"'
call_wire registry, "err_unknown", "nope", '{}'
call_wire registry, "err_unknown_empty", "", '[]'
