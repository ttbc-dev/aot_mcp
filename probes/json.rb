# frozen_string_literal: true

# Probe: JSON parse/generate behavior that an MCP message layer depends on.
# Deterministic output; compared against probes/json.out by tools/check.rb
# (CRuby) and by `make native-probes` (Spinel). Keep this program free of
# metaprogramming so it compiles under whole-program analysis.

require "json"

def show(label, value)
  puts "#{label}: #{value}"
end

parsed = JSON.parse('{"method":"tools/call","id":7,"params":{"name":"echo","args":{"n":1,"f":1.5,"b":true,"x":null,"s":"héllo","list":[1,"two",{"k":"v"}]}}}')
show "method", parsed["method"]
show "id", parsed["id"].inspect
show "nested", parsed["params"]["args"]["list"][2]["k"]
show "unicode", parsed["params"]["args"]["s"]
show "null_present", parsed["params"]["args"].key?("x")
show "null_value", parsed["params"]["args"]["x"].inspect
show "absent_present", parsed["params"]["args"].key?("missing")
show "absent_value", parsed["params"]["args"]["missing"].inspect
show "float", parsed["params"]["args"]["f"].inspect

# A request id may be a string or an integer; both must round-trip exactly.
show "gen_str_id", JSON.generate({"jsonrpc" => "2.0", "id" => "req-01", "result" => {}})
show "gen_int_id", JSON.generate({"jsonrpc" => "2.0", "id" => 42, "result" => nil})

# Escaping and UTF-8 on the generate side.
show "gen_escape", JSON.generate({"t" => "a\"b\nc\th"})
show "gen_utf8", JSON.generate({"t" => "日本語"})

begin
  JSON.parse("{not json")
  show "malformed", "no error"
rescue JSON::ParserError => e
  show "malformed", e.class
end
