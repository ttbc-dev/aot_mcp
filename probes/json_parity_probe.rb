# frozen_string_literal: true

# Probe: extended JSON parse/generate parity matrix (M0-B, issue #3) —
# the JSON semantics an MCP message layer depends on, one labeled line
# per matrix cell. Deterministic output; compared against
# probes/json_parity_probe.out by tools/check.rb (CRuby) and by
# `make native-probes` (Spinel). No metaprogramming.
#
# Only runtime-stable facts are printed: parsed values, value classes,
# and rescued exception class names. Exception message text is never
# printed — it legitimately differs between runtimes and is not a
# parity signal.

require "json"

def show(label, value)
  puts "#{label}: #{value}"
end

# Runs the parse/generate expression and prints the rescued exception
# class on failure; the class name is the parity signal. The normal-exit
# fallback must never receive a block returning a Hash — Hash#inspect
# would reintroduce divergence D01 on the byte-parity path.
def show_err(label)
  show label, yield.inspect
rescue StandardError => e
  show label, e.class
end

# --- Parse: structure and scalars -----------------------------------

p_deep = JSON.parse('{"a":{"b":{"c":[1,{"d":"deep"}]}}}')
show "parse_nested", p_deep["a"]["b"]["c"][1]["d"]

show "parse_top_int", JSON.parse("42").inspect
show "parse_top_str", JSON.parse('"s"').inspect
show "parse_top_bool", JSON.parse("true").inspect
show "parse_top_null", JSON.parse("null").inspect
show "parse_top_arr", JSON.parse("[1,2]").inspect

# --- Parse: unicode and escaping -------------------------------------

show "parse_escape_seq", JSON.parse('"a\\nb\\tc\\\\d\\"e"').inspect
show "parse_unicode_escape", JSON.parse('"\\u0041\\u00e9\\u6771"')

p_pair = JSON.parse('"\\ud834\\udd1e"')
show "parse_surrogate_pair", "#{p_pair} len=#{p_pair.length} bytes=#{p_pair.bytesize}"

show "parse_control_escapes", JSON.parse('"\\u0000\\u001f"').inspect
show "parse_slash", JSON.parse('"a\\/b"')

# --- Parse: numbers ---------------------------------------------------

show "parse_int_class", JSON.parse("5").class
show "parse_float_class", JSON.parse("5.0").class
show "parse_exp_class", JSON.parse("5e2").class
show "parse_i64_max", JSON.parse("9223372036854775807").inspect
show "parse_i64_max_p1", JSON.parse("9223372036854775808").inspect
show "parse_i64_min", JSON.parse("-9223372036854775808").inspect
show "parse_i64_min_m1", JSON.parse("-9223372036854775809").inspect
show "parse_2pow64", JSON.parse("18446744073709551616").inspect
show "parse_2pow53_p1", JSON.parse("9007199254740993").inspect
show "parse_bignum", JSON.parse("123456789012345678901234567890").inspect
show "parse_float", JSON.parse("1.5").inspect
show "parse_float_prec", JSON.parse("0.1").inspect
show "parse_neg_zero", JSON.parse("-0.0").inspect
show "parse_float_exp", JSON.parse("1.5e-10").inspect
show "parse_float_max", JSON.parse("1.7976931348623157e308").inspect
show "parse_subnormal", JSON.parse("5e-324").inspect
show "parse_underflow", JSON.parse("1e-324").inspect
show "parse_overflow", JSON.parse("1e309").inspect
show "parse_neg_overflow", JSON.parse("-1e309").inspect

# --- Parse: edge semantics ---------------------------------------------

# The probe keeps its authored last-wins expectation on every supported
# CRuby series: json 3.x (Ruby 4.1) made strict duplicate-key rejection
# the default, so request the documented last-wins behavior explicitly.
p_dup = JSON.parse('{"a":1,"a":2}', allow_duplicate_key: true)
show "parse_dup_keys", p_dup["a"].inspect

p_nested_null = JSON.parse('{"params":null}')
show "parse_null_present", p_nested_null.key?("params")
show "parse_null_value", p_nested_null["params"].inspect
show "parse_absent", p_nested_null.key?("missing")

# --- Parse: malformed input → rescued class -----------------------------

show_err("malformed_unclosed_obj") { JSON.parse("{") }
show_err("malformed_bad_token") { JSON.parse("{not json") }
show_err("malformed_trailing_comma_obj") { JSON.parse('{"a":1,}') }
show_err("malformed_trailing_comma_arr") { JSON.parse("[1,]") }
show_err("malformed_leading_zero") { JSON.parse("01") }
show_err("malformed_plus") { JSON.parse("+1") }
show_err("malformed_dot") { JSON.parse(".5") }
show_err("malformed_missing_colon") { JSON.parse('{"a" 1}') }
show_err("malformed_unterminated_str") { JSON.parse('"abc') }
show_err("malformed_trailing_garbage") { JSON.parse('{"a":1} x') }
show_err("malformed_bare_nan") { JSON.parse("NaN") }
show_err("malformed_bare_inf") { JSON.parse("Infinity") }
show_err("malformed_empty") { JSON.parse("") }
show_err("malformed_ws_only") { JSON.parse("   ") }

# Depth limit: the default max_nesting boundary is 100 — accepted at
# exactly 100, rejected at 101. Probing only far-off depths would leave
# a shifted boundary undetectable.
deep_ok = "[" * 99 + "1" + "]" * 99
deep_edge = "[" * 100 + "1" + "]" * 100
deep_over = "[" * 101 + "1" + "]" * 101
deep_no = "[" * 120 + "]" * 120
show "parse_nesting_99", JSON.parse(deep_ok).flatten.inspect
show "parse_nesting_100", JSON.parse(deep_edge).flatten.inspect
show_err("parse_nesting_101") { JSON.parse(deep_over) }
show_err("parse_nesting_120") { JSON.parse(deep_no) }

# A single literal-class rescue must cover the parse-failure surface an
# MCP layer guards with.
begin
  JSON.parse(deep_no)
rescue JSON::ParserError => e
  show "rescue_parsererror_nesting", e.class
end

# --- Generate ----------------------------------------------------------

show "gen_nested", JSON.generate({"a" => {"b" => [1, {"d" => "deep"}]}})
show "gen_key_order", JSON.generate({"z" => 1, "a" => 2, "m" => 3})
show "gen_escapes", JSON.generate("a\"b\\c\nd\te\rf\bg\fh")
show "gen_control", JSON.generate("a\u0000b\u001fc")
show "gen_del", JSON.generate("a\u007fb")
show "gen_utf8", JSON.generate({"t" => "日本語héllo€𝄞"})
show "gen_int", JSON.generate(42)
show "gen_2pow64", JSON.generate(18_446_744_073_709_551_616)
show "gen_bignum", JSON.generate(123_456_789_012_345_678_901_234_567_890)
show "gen_float", JSON.generate(1.5)
show "gen_float_int", JSON.generate(1.0)
show "gen_neg_zero", JSON.generate(-0.0)
show "gen_frac", JSON.generate(1.0 / 3)
show "gen_top_array", JSON.generate([1, "a", nil, true])
show "gen_top_string", JSON.generate("s")
show "gen_top_null", JSON.generate(nil)
show "gen_top_true", JSON.generate(true)
show "gen_sym_keys", JSON.generate({a: 1})

show_err("gen_infinity") { JSON.generate(1.0 / 0) }
show_err("gen_nan") { JSON.generate(0.0 / 0) }

# --- Round-trip ---------------------------------------------------------

rt_in = {"jsonrpc" => "2.0", "id" => 9_007_199_254_740_993,
         "method" => "tools/call",
         "params" => {"n" => -0.0, "s" => "日本語", "x" => nil,
                      "list" => [1, "two", {"k" => [true, nil]}]}}
rt_out = JSON.parse(JSON.generate(rt_in))
show "roundtrip_equal", rt_out == rt_in
show "roundtrip_wire", JSON.generate(rt_out) == JSON.generate(rt_in)
