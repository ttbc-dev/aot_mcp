# frozen_string_literal: true

# Product contract test for RubyMCP::Protocol::JSONCodec (M1-C,
# issue #25). Re-derives the M0-B parity evidence
# (probes/json_parity_probe.rb, docs/results/2026-12-14-json-messages.md)
# as assertions against the product codec — the probes remain historical
# evidence; this entry exercises lib/ directly.
#
# Codec boundary per docs/protocol-core.md: the codec accepts any JSON
# value — scalar, null, array, object — and rejects malformed input,
# invalid UTF-8, over-bound depth, non-finite numbers, and values with
# no JSON representation (cycles, unsupported types, non-String keys).
# Envelope rejection (object-only messages, -32600) is M1-D's layer;
# scalar/array decode succeeding here is correct codec behavior.
#
# Comparisons are semantic (parsed-object equality) — never inspect
# output — except where the contract pins exact bytes (key order).
# Exception assertions target the codec's own failure type,
# RubyMCP::Protocol::CodecError — a distinct, stable signal that no
# JSON::* or runtime exception can stand in for.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/protocol/json_codec"

Codec = RubyMCP::Protocol::JSONCodec
CodecError = RubyMCP::Protocol::CodecError

# --- Decode: scalars and structure ------------------------------------

assert_equal(42, Codec.decode("42"), "top-level integer")
assert_equal("s", Codec.decode('"s"'), "top-level string")
assert_equal(true, Codec.decode("true"), "top-level true")
assert_equal(false, Codec.decode("false"), "top-level false")
assert_equal(nil, Codec.decode("null"), "top-level null")
assert_equal([1, 2], Codec.decode("[1,2]"), "top-level array")

nested = Codec.decode('{"a":{"b":{"c":[1,{"d":"deep"}]}}}')
assert_equal("deep", nested["a"]["b"]["c"][1]["d"], "nested object member")
assert_equal(Hash, nested["a"].class, "object decodes to Hash")
nested.keys.each do |k|
  assert_equal(String, k.class, "object keys stay Strings (never symbolized)")
end

# --- Decode: unicode and escaping --------------------------------------

assert_equal("Aé東", Codec.decode('"\\u0041\\u00e9\\u6771"'), "unicode escapes")
pair = Codec.decode('"\\ud834\\udd1e"')
assert_equal("𝄞", pair, "surrogate pair decodes to one codepoint")
assert_equal(4, pair.bytesize, "surrogate pair byte length")
assert_equal("a\nb\tc\\d\"e", Codec.decode('"a\\nb\\tc\\\\d\\"e"'), "escape sequences")
assert_equal("\u0000\u001f", Codec.decode('"\\u0000\\u001f"'), "control escapes")
assert_equal("a/b", Codec.decode('"a\\/b"'), "escaped slash")
utf8 = Codec.decode('"日本語héllo€𝄞"')
assert_equal("日本語héllo€𝄞", utf8, "raw UTF-8 content")
assert_equal(Encoding::UTF_8, utf8.encoding, "decoded strings are UTF-8 tagged")

# --- Decode: numbers ----------------------------------------------------

assert_equal(9_223_372_036_854_775_807, Codec.decode("9223372036854775807"), "i64 max")
assert_equal(9_223_372_036_854_775_808, Codec.decode("9223372036854775808"), "i64 max+1")
assert_equal(-9_223_372_036_854_775_809, Codec.decode("-9223372036854775809"), "i64 min-1")
assert_equal(18_446_744_073_709_551_616, Codec.decode("18446744073709551616"), "2^64")
assert_equal(9_007_199_254_740_993, Codec.decode("9007199254740993"), "2^53+1 exact")
assert_equal(123_456_789_012_345_678_901_234_567_890,
             Codec.decode("123456789012345678901234567890"), "bignum exact")
assert_equal(1.5, Codec.decode("1.5"), "float")
assert_equal(0.1, Codec.decode("0.1"), "float precision")
assert_equal(1.5e-10, Codec.decode("1.5e-10"), "exponent float")
assert_equal(1.7976931348623157e308, Codec.decode("1.7976931348623157e308"), "float max")
assert_equal(5e-324, Codec.decode("5e-324"), "subnormal")
assert_equal(0.0, Codec.decode("1e-324"), "underflow to +0.0")
neg_zero = Codec.decode("-0.0")
assert(neg_zero.zero? && (1.0 / neg_zero) < 0, "negative zero sign preserved")
assert_equal(Integer, Codec.decode("5").class, "integer type")
assert_equal(Float, Codec.decode("5.0").class, "float type")
assert_equal(Float, Codec.decode("5e2").class, "exponent type")

# --- Decode: null vs absent, duplicate-key policy -----------------------

obj = Codec.decode('{"params":null}')
assert(obj.key?("params"), "explicit null member is present")
assert_equal(nil, obj["params"], "explicit null member value")
refute(obj.key?("missing"), "absent member stays absent")

# Documented policy: last occurrence wins; no strict duplicate detection
# is promised (M0-B parse_dup_keys). Ruby 4.1 ships json 3.x whose parser
# rejects duplicate keys by default, so the codec explicitly requests
# allow_duplicate_key: true to keep the contract identical across CRuby
# 3.4/4.0/4.1 and pinned Spinel.
assert_equal(2, Codec.decode('{"a":1,"a":2}')["a"], "duplicate key: last wins")
dup_nested = Codec.decode('{"a":1,"\u0061":2,"nested":{"b":1,"b":2}}')
assert_equal(2, dup_nested["a"], "duplicate decoded/escaped key: last wins")
assert_equal(2, dup_nested["nested"]["b"], "nested duplicate key: last wins")

# --- Decode: malformed input -> CodecError --------------------------------

[
  "{", "{not json", '{"a":1,}', "[1,]", "01", "+1", ".5",
  '{"a" 1}', '"abc', '{"a":1} x', "NaN", "Infinity", "-Infinity",
  "", "   ", "\xEF\xBB\xBF{}"
].each do |bad|
  assert_raises(CodecError, "malformed input #{bad.inspect}") { Codec.decode(bad) }
end

# Invalid UTF-8 bytes and non-String input are codec failures too —
# never a crash or a silently retagged parse.
["\xFF", "\"a\xFFb\"", "\"\xE6\x97\""].each do |bad|
  assert_raises(CodecError, "invalid UTF-8 input") { Codec.decode(bad) }
end
[nil, 42, ["x"], { "k" => 1 }].each do |bad|
  assert_raises(CodecError, "non-String input") { Codec.decode(bad) }
end

# --- Decode: depth bound (pc-json-depth, M0-probed 100 boundary) ---------

assert_equal([1], Codec.decode("[" * 99 + "1" + "]" * 99).flatten, "depth 99 decodes")
assert_equal([1], Codec.decode("[" * 100 + "1" + "]" * 100).flatten, "depth 100 decodes")
assert_raises(CodecError, "depth 101 rejected") { Codec.decode("[" * 101 + "1" + "]" * 101) }
assert_raises(CodecError, "depth 120 rejected") { Codec.decode("[" * 120 + "]" * 120) }

# --- Decode: non-finite numbers (stdlib overflow yields Infinity) --------

["1e309", "-1e309", "[1e999]", '{"x":1e999}'].each do |bad|
  assert_raises(CodecError, "non-finite parsed value #{bad}") { Codec.decode(bad) }
end

# A CodecError is the codec's own failure surface — stdlib classes must
# never leak through the boundary.
leak = assert_raises(CodecError, "failure class is the codec's own") { Codec.decode("{") }
refute(leak.class == JSON::ParserError, "ParserError is wrapped, not leaked")

# --- Decode: traversal bound (same per-value counting as encode) ------

# The root container counts as one value: MAX_VALUE_COUNT - 1 elements
# sit at the bound, MAX_VALUE_COUNT elements exceed it.
at_bound_dec = Codec.decode("[" + "null," * (Codec::MAX_VALUE_COUNT - 2) + "null]")
assert_equal(Codec::MAX_VALUE_COUNT - 1, at_bound_dec.length,
             "value count at bound decodes")
assert_raises(CodecError, "decode value count over bound rejected") do
  Codec.decode("[" + "null," * (Codec::MAX_VALUE_COUNT - 1) + "null]")
end

# --- Encode: generation --------------------------------------------------

assert_equal("42", Codec.encode(42), "encode integer")
assert_equal('"s"', Codec.encode("s"), "encode string")
assert_equal("null", Codec.encode(nil), "encode null")
assert_equal("true", Codec.encode(true), "encode true")
assert_equal("[1,\"a\",null,true]", Codec.encode([1, "a", nil, true]), "encode array")
assert_equal('{"z":1,"a":2,"m":3}', Codec.encode({"z" => 1, "a" => 2, "m" => 3}),
             "hash insertion order preserved")
assert_equal("18446744073709551616", Codec.encode(18_446_744_073_709_551_616), "encode 2^64")
assert_equal("123456789012345678901234567890",
             Codec.encode(123_456_789_012_345_678_901_234_567_890), "encode bignum")
assert_equal("1.5", Codec.encode(1.5), "encode float")
assert_equal("-0.0", Codec.encode(-0.0), "encode negative zero")
assert_equal(Encoding::UTF_8, Codec.encode({"t" => "日本語"}).encoding,
             "output is UTF-8 tagged")
assert_equal("日", Codec.decode(Codec.encode("日")), "UTF-8 encode/decode")

# --- Encode: rejections — never silent stringification -------------------

[
  { :sym => 1 }, { 1 => "x" }, { nil => 1 }, { [1] => 2 },
  :symbol, Rational(1, 2), Object.new, Float::NAN, Float::INFINITY,
  -Float::INFINITY
].each do |bad|
  assert_raises(CodecError, "unsupported value #{bad.class}") { Codec.encode(bad) }
end

# Invalid/unsupported-tagged strings are rejected, on values and keys.
assert_raises(CodecError, "binary-tagged string value") do
  Codec.encode("\xE6\x97\xA5".dup.force_encoding(Encoding::BINARY))
end
assert_raises(CodecError, "invalid UTF-8 bytes in value") do
  Codec.encode("\xFF")
end
assert_raises(CodecError, "invalid UTF-8 bytes in key") do
  Codec.encode({ "\xFF" => 1 })
end

# Cycles are rejected before generation — no unbounded recursion.
cyc_arr = []
cyc_arr << cyc_arr
assert_raises(CodecError, "cyclic array") { Codec.encode(cyc_arr) }
cyc_hash = {}
cyc_hash["self"] = cyc_hash
assert_raises(CodecError, "cyclic hash") { Codec.encode(cyc_hash) }

# Shared (non-cyclic) structure is not a cycle — it encodes as repeated
# content, which is valid JSON.
shared = { "k" => 1 }
assert_equal('{"a":{"k":1},"b":{"k":1}}',
             Codec.encode({"a" => shared, "b" => shared}), "shared subtree is not a cycle")

# --- Encode: depth and traversal bounds ---------------------------------

deep_ok = 1
100.times { deep_ok = [deep_ok] }
assert_equal("[" * 100 + "1" + "]" * 100, Codec.encode(deep_ok), "depth 100 encodes")
deep_over = 1
101.times { deep_over = [deep_over] }
assert_raises(CodecError, "depth 101 encode rejected") { Codec.encode(deep_over) }

# Traversal bound is exact: the root container counts as one value, so
# MAX_VALUE_COUNT - 1 children fit and MAX_VALUE_COUNT children fail.
at_bound = Codec.encode(Array.new(Codec::MAX_VALUE_COUNT - 1))
assert_equal("[" + "null," * (Codec::MAX_VALUE_COUNT - 2) + "null]", at_bound,
             "value count at bound encodes")
assert_raises(CodecError, "value count over bound rejected") do
  Codec.encode(Array.new(Codec::MAX_VALUE_COUNT))
end

# --- Round-trip ----------------------------------------------------------

rt_in = {"jsonrpc" => "2.0", "id" => 9_007_199_254_740_993,
         "method" => "tools/call",
         "params" => {"n" => -0.0, "s" => "日本語", "x" => nil,
                      "list" => [1, "two", {"k" => [true, nil]}]}}
rt_out = Codec.decode(Codec.encode(rt_in))
assert_equal(rt_in, rt_out, "round-trip preserves value semantics")
assert_equal(Codec.encode(rt_in), Codec.encode(rt_out), "round-trip wire stable")
assert(rt_in["params"].key?("x"), "null member survives round-trip")

# --- Contract surface --------------------------------------------------

# The documented contract is decode/encode and the two bound constants;
# traversal helpers take mutable internal state and are not public API.
assert_raises(NoMethodError, "check_parsed is internal") { Codec.check_parsed(nil, [0]) }
assert_raises(NoMethodError, "check_encodable is internal") { Codec.check_encodable(nil, [], [0]) }
assert_raises(NoMethodError, "enter_container is internal") { Codec.enter_container([], []) }
assert_raises(NoMethodError, "encodable_string? is internal") { Codec.encodable_string?("x") }

puts "json_codec: PASS"
