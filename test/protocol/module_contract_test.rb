# frozen_string_literal: true

# Scaffold product-contract test (M1-B, issue #24): proves the product
# gate exercises lib/ruby_mcp end-to-end on both runtimes. This is a
# scaffold contract — the normative protocol case table lands with the
# M1-A contract doc (docs/protocol-core.md); entries here assert only
# what the product already provides and stay honest about how thin
# that is.
#
# Entry-point convention (tools/test_discovery.rb): load the shared
# assertions and the product module explicitly, run assertions, then
# print "<name>: PASS" — the runner requires both the sentinel and a
# zero exit status.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"

assert_equal(Module, RubyMCP.class, "RubyMCP is a module")
assert_equal(String, RubyMCP::VERSION.class, "VERSION is a String")
assert(RubyMCP::VERSION.match?(/\A\d+\.\d+\.\d+\z/), "VERSION is x.y.z")

# A JSON-RPC-shaped frame survives the wire format both sides of the
# gate must agree on. The comparison is parsed-object equality — never
# an inspect rendering (ADR 0004 / D01).
frame = { "jsonrpc" => "2.0", "id" => 1, "method" => "ping" }
assert_equal(frame, JSON.parse(JSON.generate(frame)), "JSON-RPC frame round-trips")
assert_raises(JSON::ParserError, "malformed JSON is rejected") { JSON.parse("{") }

puts "module_contract: PASS"
