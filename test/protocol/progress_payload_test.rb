# frozen_string_literal: true

# Product contract test for the v0.2.0 progress payload validator/builder
# (issue #117 / ADR 0012): ProgressParams, validate_progress_params and
# build_progress_params. Plain-Ruby assertions; runs on CRuby and the
# pinned Spinel.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Payload = AotMCP::Protocol::Payload
ProgressParams = AotMCP::Protocol::Payload::ProgressParams

class ProgressPayloadStringSub < String
end

def progress_invalid(label, value, path = nil)
  outcome = Payload.validate_progress_params(value)
  assert_equal(Payload::InvalidParams, outcome.class, "#{label}: InvalidParams")
  if !path.nil?
    assert_equal(path, outcome.path, "#{label}: diagnostic path")
  end
  outcome
end

def progress_build_invalid(label, **kwargs)
  outcome = Payload.build_progress_params(**kwargs)
  assert_equal(Payload::InvalidResult, outcome.class, "#{label}: InvalidResult")
  outcome
end

# --- valid shapes and canonical owned values --------------------------

token_values = ["tok", "", 0, -7, 123_456_789_012_345_678_901_234_567_890]
token_values.each do |token|
  mutable = token.is_a?(String) ? token.dup : token
  outcome = Payload.validate_progress_params(
    "progressToken" => mutable,
    "progress" => 1,
    "total" => 2,
    "message" => "half",
    "_meta" => { "trace" => "x" },
    "unknownMember" => true
  )
  assert_equal(ProgressParams, outcome.class, "valid token #{token.inspect}")
  assert_equal(true, outcome.frozen?, "ProgressParams frozen #{token.inspect}")
  assert_equal(token, outcome.progress_token, "token preserved #{token.inspect}")
  assert_equal(1, outcome.progress, "progress preserved #{token.inspect}")
  assert_equal(2, outcome.total, "total preserved #{token.inspect}")
  assert_equal("half", outcome.message, "message preserved #{token.inspect}")
  assert_equal({ "trace" => "x" }, outcome.meta, "meta shallow owned copy #{token.inspect}")
  if token.is_a?(String)
    mutable.replace("changed")
    assert_equal(token, outcome.progress_token, "token is an owned copy #{token.inspect}")
    assert_equal(true, outcome.progress_token.frozen?, "token frozen #{token.inspect}")
  end
  keys = outcome.to_h.keys
  assert_equal(["progressToken", "progress", "total", "message", "_meta"], keys,
               "canonical member key order #{token.inspect}")
end

nullable_fields = Payload.validate_progress_params(
  "progressToken" => "t",
  "progress" => -1.5
)
assert_equal(ProgressParams, nullable_fields.class, "optional members omitted")
assert_equal(nil, nullable_fields.total, "omitted total nil")
assert_equal(nil, nullable_fields.message, "omitted message nil")
assert_equal(nil, nullable_fields.meta, "omitted meta nil")
assert_equal(["progressToken", "progress"], nullable_fields.to_h.keys,
             "optional members absent from to_h")

zero_total = Payload.validate_progress_params(
  "progressToken" => 1, "progress" => 0, "total" => 0
)
assert_equal(ProgressParams, zero_total.class, "total equal progress accepted")
assert_equal(0, zero_total.total, "zero total preserved")

float_value = Payload.validate_progress_params(
  "progressToken" => "f", "progress" => 1.5, "total" => 10.5, "message" => ""
)
assert_equal(ProgressParams, float_value.class, "finite float progress and empty message accepted")
assert_equal(1.5, float_value.progress, "float progress preserved")
assert_equal("", float_value.message, "empty message preserved")

# --- invalid inbound shapes -> InvalidParams ---------------------------

progress_invalid("nil params", nil, "$")
progress_invalid("array params", [], "$")
progress_invalid("missing progressToken", { "progress" => 1 }, "$.progressToken")
[
  ["float token 1.0", 1.0],
  ["float token 1.5", 1.5],
  ["null token", nil],
  ["boolean token", true],
  ["array token", []],
  ["object token", {}],
  ["string subclass token", ProgressPayloadStringSub.new("tok")]
].each do |label, token|
  progress_invalid("token #{label}",
                   { "progressToken" => token, "progress" => 1 },
                   "$.progressToken")
end
progress_invalid("missing progress", { "progressToken" => "t" }, "$.progress")
[
  ["string progress", "1"],
  ["null progress", nil],
  ["boolean progress", false],
  ["array progress", [1]],
  ["object progress", { "value" => 1 }],
  ["NaN progress", Float::NAN],
  ["Infinity progress", Float::INFINITY],
  ["-Infinity progress", -Float::INFINITY]
].each do |label, progress|
  progress_invalid("invalid #{label}",
                   { "progressToken" => "t", "progress" => progress },
                   "$.progress")
end
[
  ["string total", "10"],
  ["boolean total", true],
  ["array total", [1]],
  ["NaN total", Float::NAN],
  ["Infinity total", Float::INFINITY]
].each do |label, total|
  progress_invalid("invalid #{label}",
                   { "progressToken" => "t", "progress" => 1, "total" => total },
                   "$.total")
end
progress_invalid("total below progress",
                 { "progressToken" => "t", "progress" => 5, "total" => 4 },
                 "$.total")
progress_invalid("float total below float progress",
                 { "progressToken" => "t", "progress" => 5.5, "total" => 5.4 },
                 "$.total")
[
  ["integer message", 1],
  ["boolean message", true],
  ["null message", nil],
  ["array message", []],
  ["object message", {}],
  ["string subclass message", ProgressPayloadStringSub.new("x")]
].each do |label, message|
  progress_invalid("invalid #{label}",
                   { "progressToken" => "t", "progress" => 1, "message" => message },
                   "$.message")
end
progress_invalid("invalid _meta",
                 { "progressToken" => "t", "progress" => 1, "_meta" => [] },
                 "$._meta")

# --- builder returns validated value or InvalidResult ----------------

built = Payload.build_progress_params(
  progress_token: "built",
  progress: 2,
  total: 4,
  message: "m",
  meta: { "trace" => "v" }
)
assert_equal(ProgressParams, built.class, "builder valid value")
assert_equal(true, built.frozen?, "builder value frozen")
assert_equal(["progressToken", "progress", "total", "message", "_meta"],
             built.to_h.keys, "builder canonical order")

built_token = "mut".dup
built_message = "msg".dup
built = Payload.build_progress_params(
  progress_token: built_token, progress: 1, message: built_message
)
built_token.replace("changed")
built_message.replace("changed")
assert_equal("mut", built.progress_token, "builder token owned copy")
assert_equal("msg", built.message, "builder message owned copy")

progress_build_invalid("nil token", progress_token: nil, progress: 1)
progress_build_invalid("nil progress", progress_token: "t", progress: nil)
progress_build_invalid("token float", progress_token: 1.5, progress: 1)
progress_build_invalid("progress string", progress_token: "t", progress: "1")
progress_build_invalid("progress NaN", progress_token: "t", progress: Float::NAN)
progress_build_invalid("total below", progress_token: "t", progress: 5, total: 4)
progress_build_invalid("total string", progress_token: "t", progress: 1, total: "2")
progress_build_invalid("message int", progress_token: "t", progress: 1, message: 2)
progress_build_invalid("message subclass", progress_token: "t", progress: 1,
                       message: ProgressPayloadStringSub.new("x"))
progress_build_invalid("meta array", progress_token: "t", progress: 1, meta: [])

puts "progress_payload: PASS"
