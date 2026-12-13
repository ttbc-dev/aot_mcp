# frozen_string_literal: true

# Minimal smoke test: the library loads, exposes a version, and the
# standard-library JSON layer round-trips a protocol-shaped object.
# Plain assertions only — the test framework must never become a product
# dependency, and this file must stay compilable under Spinel
# (`make native-smoke`).

require "json"
require_relative "../lib/ruby_mcp"

def assert(condition, label)
  raise "assertion failed: #{label}" unless condition
end

assert(RubyMCP::VERSION == "0.0.0", "version constant")

frame = { "jsonrpc" => "2.0", "id" => 1, "method" => "initialize",
          "params" => { "protocolVersion" => "2025-11-25" } }
decoded = JSON.parse(JSON.generate(frame))
assert(decoded == frame, "JSON round-trip equality")
assert(decoded["id"] == 1, "integer id preserved")

puts "smoke: PASS"
