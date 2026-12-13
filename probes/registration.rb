# frozen_string_literal: true

# Probe: static tool registration and dispatch without metaprogramming.
# Tool handlers are instances of explicitly declared classes sharing a
# `call(arguments)` signature; the registry is a plain Array + lookup.
# This is the shape M0-D must prove compiles under Spinel.

class EchoTool
  def call(arguments)
    "echo:#{arguments["text"]}"
  end
end

class AddTool
  def call(arguments)
    "sum:#{arguments["a"] + arguments["b"]}"
  end
end

class Registry
  def initialize
    @tools = []
  end

  def register(name, description, input_schema, handler)
    @tools << {"name" => name, "description" => description,
               "schema" => input_schema, "handler" => handler}
  end

  def names
    @tools.map { |t| t["name"] }
  end

  def lookup(name)
    @tools.each { |t| return t if t["name"] == name }
    nil
  end

  def call(name, arguments)
    tool = lookup(name)
    return "unknown_tool:#{name}" if tool.nil?

    tool["handler"].call(arguments)
  end
end

registry = Registry.new
registry.register("echo", "Echo text", {"type" => "object"}, EchoTool.new)
registry.register("add", "Add numbers", {"type" => "object"}, AddTool.new)

puts "names: #{registry.names.join(",")}"
puts "echo: #{registry.call("echo", {"text" => "hi"})}"
puts "add: #{registry.call("add", {"a" => 2, "b" => 3})}"
puts "missing: #{registry.call("nope", {})}"
