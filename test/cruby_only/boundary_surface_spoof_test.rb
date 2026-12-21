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

puts "boundary_surface_spoof: PASS"
