# frozen_string_literal: true

# Product contract test for the v0.2.0-H 2025-11-25 logging payload
# validator/builder surface (issue #119 / ADR 0012): LOGGING_LEVELS,
# DEFAULT_LOGGING_LEVEL, SetLevelParams, LoggingMessageParams,
# validate_set_level_params, validate_logging_message_params,
# build_logging_message_params, logging InitializeResult capabilities and
# logging/setLevel method contract. Plain-Ruby assertions; runs on CRuby
# and compiles/runs under the pinned Spinel.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Payload = AotMCP::Protocol::Payload
SetLevelParams = AotMCP::Protocol::Payload::SetLevelParams
LoggingMessageParams = AotMCP::Protocol::Payload::LoggingMessageParams

class LoggingPayloadStringSub < String
end

class LoggingPayloadHashSub < Hash
end

class LoggingPayloadArraySub < Array
end

class LoggingPayloadNumberSpoof
  def ==(_other)
    true
  end

  def to_f
    1.0
  end
end

def logging_params_invalid(label, value, path = nil)
  outcome = Payload.validate_logging_message_params(value)
  assert_equal(Payload::InvalidParams, outcome.class, "#{label}: InvalidParams")
  unless path.nil?
    assert_equal(path, outcome.path, "#{label}: diagnostic path")
  end
  outcome
end

def set_level_invalid(label, value, path = nil)
  outcome = Payload.validate_set_level_params(value)
  assert_equal(Payload::InvalidParams, outcome.class, "#{label}: InvalidParams")
  unless path.nil?
    assert_equal(path, outcome.path, "#{label}: diagnostic path")
  end
  outcome
end

def logging_build_invalid(label, **kwargs)
  outcome = Payload.build_logging_message_params(**kwargs)
  assert_equal(Payload::InvalidResult, outcome.class, "#{label}: InvalidResult")
  outcome
end

# --- constants --------------------------------------------------------

expected_levels = %w[debug info notice warning error critical alert emergency]
assert_equal(expected_levels, Payload::LOGGING_LEVELS, "RFC 5424 levels exact order")
assert_equal(true, Payload::LOGGING_LEVELS.frozen?, "LOGGING_LEVELS frozen")
assert_equal(true, Payload::LOGGING_LEVELS.all? { |level| level.frozen? },
             "LOGGING_LEVELS entries frozen")
assert_equal("info", Payload::DEFAULT_LOGGING_LEVEL, "default logging level info")
assert_equal(true, Payload::DEFAULT_LOGGING_LEVEL.frozen?, "default level frozen")

# --- SetLevelParams valid shapes --------------------------------------

expected_levels.each do |level|
  mutable = level.dup
  meta = { "trace" => "x" }
  outcome = Payload.validate_set_level_params(
    "level" => mutable, "_meta" => meta
  )
  assert_equal(SetLevelParams, outcome.class, "setLevel valid #{level}")
  assert_equal(true, outcome.frozen?, "SetLevelParams frozen #{level}")
  assert_equal(level, outcome.level, "level preserved #{level}")
  assert_equal({ "trace" => "x" }, outcome.meta, "meta shallow copy #{level}")
  mutable.replace("changed")
  meta["trace"] = "changed"
  assert_equal(level, outcome.level, "level owns a frozen copy #{level}")
  assert_equal(true, outcome.level.frozen?, "level copy frozen #{level}")
  assert_equal("x", outcome.meta["trace"], "meta top-level copy #{level}")
  assert_equal(["level", "_meta"], outcome.to_h.keys, "canonical setLevel key order")
  assert_equal({ "level" => level, "_meta" => { "trace" => "x" } }, outcome.to_h,
               "setLevel to_h shape")
end

minimal = Payload.validate_set_level_params("level" => "warning")
assert_equal(SetLevelParams, minimal.class, "minimal setLevel valid")
assert_equal(nil, minimal.meta, "omitted _meta nil")
assert_equal(["level"], minimal.to_h.keys, "omitted _meta absent from to_h")
assert_equal({ "level" => "warning" }, minimal.to_h, "minimal setLevel to_h")
assert_equal(true, Payload::SetLevelParams.equal?(minimal.class),
             "SetLevelParams class identity")

# --- SetLevelParams invalid shapes ------------------------------------

set_level_invalid("nil params", nil, "$")
set_level_invalid("array params", [], "$")
set_level_invalid("string params", "info", "$")
set_level_invalid("missing level", {}, "$.level")
[
  ["nil level", nil],
  ["integer level", 1],
  ["float level", 1.0],
  ["boolean level", true],
  ["array level", []],
  ["object level", {}],
  ["string subclass level", LoggingPayloadStringSub.new("info")]
].each do |label, level|
  set_level_invalid("invalid level #{label}", { "level" => level }, "$.level")
end
[
  ["warn alias", "warn"],
  ["uppercase", "INFO"],
  ["empty", ""],
  ["unknown", "fatal"],
  ["whitespace", " info"]
].each do |label, level|
  set_level_invalid("unknown level #{label}", { "level" => level }, "$.level")
end
set_level_invalid("extra member", { "level" => "info", "extra" => true }, "$.extra")
set_level_invalid("extra member alongside meta",
                  { "level" => "info", "_meta" => {}, "other" => 1 }, "$.other")
set_level_invalid("non-object _meta", { "level" => "info", "_meta" => [] }, "$._meta")
set_level_invalid("non-string object key", { "level" => "info", 1 => "x" }, "$")

# --- LoggingMessageParams valid shapes --------------------------------

valid_data = [
  ["nil", nil],
  ["true", true],
  ["false", false],
  ["integer", 42],
  ["negative integer", -7],
  ["zero", 0],
  ["float", 1.5],
  ["empty string", ""],
  ["string", "log data"],
  ["empty array", []],
  ["array", [1, "two", nil, { "nested" => [true, 2.5] }]],
  ["empty object", {}],
  ["object", { "message" => "hello", "code" => 7, "items" => [1, 2] }]
]
valid_data.each do |label, data|
  mutable = data.is_a?(String) ? data.dup : data
  outcome = Payload.validate_logging_message_params(
    "level" => "info", "logger" => "app.logger", "data" => mutable,
    "_meta" => { "trace" => "t" }
  )
  assert_equal(LoggingMessageParams, outcome.class, "valid data #{label}")
  assert_equal(true, outcome.frozen?, "LoggingMessageParams frozen #{label}")
  assert_equal("info", outcome.level, "level preserved #{label}")
  assert_equal("app.logger", outcome.logger, "logger preserved #{label}")
  assert_equal(data, outcome.data, "data preserved #{label}")
  assert_equal(["level", "logger", "data", "_meta"], outcome.to_h.keys,
               "canonical logging message key order #{label}")
  if data.is_a?(String)
    mutable.replace("changed")
    assert_equal(data, outcome.data, "data string owned copy #{label}")
    assert_equal(true, outcome.data.frozen?, "data string frozen #{label}")
  end
end

nullable = Payload.validate_logging_message_params(
  "level" => "debug", "data" => {}
)
assert_equal(LoggingMessageParams, nullable.class, "optional logger/meta omitted")
assert_equal(nil, nullable.logger, "omitted logger nil")
assert_equal(nil, nullable.meta, "omitted meta nil")
assert_equal(["level", "data"], nullable.to_h.keys, "omitted optional members absent")
assert_equal({ "level" => "debug", "data" => {} }, nullable.to_h, "minimal message to_h")

empty_logger = Payload.validate_logging_message_params(
  "level" => "emergency", "logger" => "", "data" => nil
)
assert_equal(LoggingMessageParams, empty_logger.class, "empty logger and nil data valid")
assert_equal("", empty_logger.logger, "empty logger preserved")
assert_equal(nil, empty_logger.data, "nil data preserved")
assert_equal({ "level" => "emergency", "logger" => "", "data" => nil },
             empty_logger.to_h, "null data emitted explicitly in to_h")

nested_mutable = { "message" => "hello".dup, "details" => ["a".dup, { "flag" => true }] }
owned = Payload.validate_logging_message_params(
  "level" => "notice", "logger" => "owner", "data" => nested_mutable
)
nested_mutable["message"].replace("changed")
nested_mutable["details"][0].replace("changed")
nested_mutable["details"][1]["flag"] = false
assert_equal({ "message" => "hello", "details" => ["a", { "flag" => true }] },
             owned.data, "nested data owned deep copy")
assert_equal(true, owned.data.frozen?, "owned data hash frozen")
assert_equal(true, owned.data["message"].frozen?, "owned data nested string frozen")
assert_equal(true, owned.data["details"].frozen?, "owned data nested array frozen")
assert_equal(true, owned.data["details"][1].frozen?, "owned data nested hash frozen")

# --- LoggingMessageParams invalid shapes ------------------------------

logging_params_invalid("nil params", nil, "$")
logging_params_invalid("array params", [], "$")
logging_params_invalid("missing level", { "data" => 1 }, "$.level")
[
  ["unknown level", "fatal"],
  ["non-string level", 1],
  ["string subclass level", LoggingPayloadStringSub.new("info")]
].each do |label, level|
  logging_params_invalid("invalid level #{label}", { "level" => level, "data" => 1 }, "$.level")
end
[
  ["integer logger", 1],
  ["boolean logger", true],
  ["array logger", []],
  ["object logger", {}],
  ["string subclass logger", LoggingPayloadStringSub.new("x")]
].each do |label, logger_value|
  logging_params_invalid("invalid logger #{label}",
                         { "level" => "info", "logger" => logger_value, "data" => 1 },
                         "$.logger")
end
logging_params_invalid("missing data", { "level" => "info" }, "$.data")
[
  ["string subclass data", LoggingPayloadStringSub.new("x")],
  ["hash subclass data", LoggingPayloadHashSub.new],
  ["array subclass data", LoggingPayloadArraySub.new],
  ["symbol data", :sym],
  ["NaN data", Float::NAN],
  ["Infinity data", Float::INFINITY],
  ["-Infinity data", -Float::INFINITY],
  ["number spoof data", LoggingPayloadNumberSpoof.new],
  ["nested non-finite data", { "values" => [1, Float::NAN] }],
  ["nested subclass data", [LoggingPayloadStringSub.new("x")]],
  ["nested symbol data", { "a" => :b }],
  ["non-string object key in data", { 1 => "x" }],
  ["non-encodable key in data", { String.new("\xFF").force_encoding(Encoding::BINARY) => 1 }]
].each do |label, data|
  logging_params_invalid("invalid data #{label}",
                         { "level" => "info", "data" => data }, "$.data")
end
cyclic_array = []
cyclic_array << cyclic_array
logging_params_invalid("cyclic array data",
                       { "level" => "info", "data" => cyclic_array }, "$.data")
cyclic_hash = {}
cyclic_hash["self"] = cyclic_hash
logging_params_invalid("cyclic object data",
                       { "level" => "info", "data" => cyclic_hash }, "$.data")

deep_ok_data = "leaf"
i = 0
while i < 98
  deep_ok_data = [deep_ok_data]
  i += 1
end
deep_ok = Payload.validate_logging_message_params(
  "level" => "info", "data" => deep_ok_data
)
assert_equal(LoggingMessageParams, deep_ok.class,
             "data at effective envelope depth 98 accepted (100 with envelope containers)")
deep_bad_data = [deep_ok_data]
deep_bad = Payload.validate_logging_message_params(
  "level" => "info", "data" => deep_bad_data
)
assert_equal(Payload::InvalidParams, deep_bad.class, "data at effective depth 99 rejected")
assert_equal("$.data", deep_bad.path, "depth rejection path")
assert(deep_bad.reason.include?("deeper than 98"), "depth rejection reason")

count_ok_data = Array.new(999_993, nil) # array root + 999,993 values = 999,994 data values
count_ok = Payload.validate_logging_message_params(
  "level" => "info", "data" => count_ok_data
)
assert_equal(LoggingMessageParams, count_ok.class,
             "data at effective value count 999,994 accepted")
assert_equal(999_994, count_ok.data.length + 1, "accepted value count boundary data length")
over_count_data = Array.new(999_994, nil) # 999,995 data values exceeds effective limit
over_count = Payload.validate_logging_message_params(
  "level" => "info", "data" => over_count_data
)
assert_equal(Payload::InvalidParams, over_count.class,
             "data above effective value count rejected")
assert_equal("$.data", over_count.path, "value count rejection path")
assert(over_count.reason.include?("value count"), "value count rejection reason")

combined_meta_over = Payload.validate_logging_message_params(
  "level" => "info", "data" => count_ok_data, "_meta" => {}
)
assert_equal(Payload::InvalidParams, combined_meta_over.class,
             "data plus _meta values exceeding shared envelope budget rejected")
assert_equal("$._meta", combined_meta_over.path,
             "combined data+meta value budget rejection path")
assert(combined_meta_over.reason.include?("value count"),
       "combined data+meta value budget reason")

meta_mutable = { "trace" => "meta".dup, "nested" => ["value".dup] }
meta_owned = Payload.validate_logging_message_params(
  "level" => "info", "data" => 1, "_meta" => meta_mutable
)
meta_mutable["trace"].replace("changed")
meta_mutable["nested"][0].replace("changed")
assert_equal({ "trace" => "meta", "nested" => ["value"] }, meta_owned.meta,
             "logging _meta is a deep owned copy")
assert_equal(true, meta_owned.meta.frozen?, "logging _meta frozen")
assert_equal(true, meta_owned.meta["nested"][0].frozen?, "logging _meta nested frozen")
deep_meta = "leaf"
i = 0
while i < 99
  deep_meta = [deep_meta]
  i += 1
end
meta_depth_bad = Payload.validate_logging_message_params(
  "level" => "info", "data" => 1, "_meta" => { "deep" => deep_meta }
)
assert_equal(Payload::InvalidParams, meta_depth_bad.class,
             "over-depth _meta rejected under shared codec headroom")
assert_equal("$._meta", meta_depth_bad.path, "_meta depth rejection path")

logging_params_invalid("extra member",
                       { "level" => "info", "data" => 1, "extra" => true }, "$.extra")
logging_params_invalid("non-object _meta",
                       { "level" => "info", "data" => 1, "_meta" => [] }, "$._meta")

# --- builder returns validated value or InvalidResult -----------------

built = Payload.build_logging_message_params(
  level: "error", data: { "code" => 500 }, logger: "builder.log", meta: { "trace" => "b" }
)
assert_equal(LoggingMessageParams, built.class, "builder valid value")
assert_equal(true, built.frozen?, "builder value frozen")
assert_equal(["level", "logger", "data", "_meta"], built.to_h.keys,
             "builder canonical member order")
assert_equal({ "level" => "error", "logger" => "builder.log",
               "data" => { "code" => 500 }, "_meta" => { "trace" => "b" } },
             built.to_h, "builder to_h shape")

builder_level = "info".dup
builder_logger = "log".dup
builder_data = { "nested" => ["value".dup] }
built_owned = Payload.build_logging_message_params(
  level: builder_level, data: builder_data, logger: builder_logger
)
builder_level.replace("changed")
builder_logger.replace("changed")
builder_data["nested"][0].replace("changed")
assert_equal("info", built_owned.level, "builder owns level copy")
assert_equal("log", built_owned.logger, "builder owns logger copy")
assert_equal({ "nested" => ["value"] }, built_owned.data, "builder owns data copy")
assert_equal(true, built_owned.data.frozen?, "builder data frozen")
assert_equal(true, built_owned.data["nested"][0].frozen?, "builder nested data frozen")

logging_build_invalid("nil level", level: nil, data: 1)
logging_build_invalid("unknown level", level: "fatal", data: 1)
logging_build_invalid("non-string level", level: 1, data: 1)
logging_build_invalid("string subclass level", level: LoggingPayloadStringSub.new("info"), data: 1)
logging_build_invalid("integer logger", level: "info", data: 1, logger: 1)
logging_build_invalid("logger subclass", level: "info", data: 1,
                      logger: LoggingPayloadStringSub.new("x"))
logging_build_invalid("string data subclass", level: "info", data: LoggingPayloadStringSub.new("x"))
logging_build_invalid("NaN data", level: "info", data: Float::NAN)
logging_build_invalid("symbol data", level: "info", data: :sym)
logging_build_invalid("meta array", level: "info", data: 1, meta: [])
logging_build_invalid("meta symbol value", level: "info", data: 1, meta: { "s" => :sym })
logging_build_invalid("over-deep data", level: "info", data: deep_bad_data)

nil_data_built = Payload.build_logging_message_params(level: "debug", data: nil)
assert_equal(LoggingMessageParams, nil_data_built.class, "builder accepts JSON null data")
assert_equal({ "level" => "debug", "data" => nil }, nil_data_built.to_h,
             "builder JSON null data emitted")

# --- InitializeResult logging capability ------------------------------

res_default = Payload.build_initialize_result(server_info: { "name" => "srv", "version" => "1" })
assert_equal(Payload::InitializeResult, res_default.class, "default initialize result built")
assert_equal({ "tools" => {} }, res_default.capabilities, "default capabilities tools only")
assert_equal(false, res_default.to_h["capabilities"].key?("logging"),
             "default result has no logging capability")

res_logging = Payload.build_initialize_result(
  server_info: { "name" => "srv", "version" => "1" },
  instructions: "Log carefully", meta: { "x" => "1" }, logging: true
)
assert_equal(Payload::InitializeResult, res_logging.class, "logging initialize result built")
assert_equal({ "tools" => {}, "logging" => {} }, res_logging.capabilities,
             "logging capabilities exact order and shape")
assert_equal({ "tools" => {}, "logging" => {} }, res_logging.to_h["capabilities"],
             "logging capabilities to_h")
round_trip = JSON.parse(JSON.generate(res_logging.to_h))
assert_equal(res_logging.to_h, round_trip, "logging initialize result round-trips as JSON")
assert_equal(["tools", "logging"], res_logging.to_h["capabilities"].keys,
             "capabilities key order tools then logging")

[
  ["string", "true"],
  ["nil", nil],
  ["integer", 1],
  ["float", 0.0]
].each do |label, bad_logging|
  outcome = Payload.build_initialize_result(
    server_info: { "name" => "srv", "version" => "1" }, logging: bad_logging
  )
  assert_equal(Payload::InvalidResult, outcome.class, "builder rejects logging #{label}")
  assert_equal("$.capabilities.logging", outcome.path, "builder logging error path #{label}")
end

validated_logging = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {}, "logging" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal(Payload::InitializeResult, validated_logging.class,
             "validated logging result class")
assert_equal({ "tools" => {}, "logging" => {} }, validated_logging.capabilities,
             "validated logging capabilities")
assert_equal(true, validated_logging.capabilities.frozen?, "validated capabilities frozen")

validated_tools_only = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal({ "tools" => {} }, validated_tools_only.capabilities,
             "validated tools-only capabilities unchanged")

logging_submember = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {}, "logging" => { "listChanged" => true } },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal(Payload::Unsupported, logging_submember.class,
             "logging capability sub-member Unsupported")
assert_equal("$.capabilities.logging.listChanged", logging_submember.path,
             "logging sub-member path")

logging_non_object = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {}, "logging" => [] },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal(Payload::InvalidResult, logging_non_object.class,
             "non-object logging capability InvalidResult")
assert_equal("$.capabilities.logging", logging_non_object.path,
             "non-object logging capability path")

other_capability = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {}, "logging" => {}, "resources" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal(Payload::Unsupported, other_capability.class,
             "other server capability still Unsupported")
assert_equal("$.capabilities.resources", other_capability.path,
             "other capability path")

logging_only = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "logging" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal(Payload::InvalidResult, logging_only.class,
             "logging without tools invalid")
assert_equal("$.capabilities.tools", logging_only.path, "missing tools path")

# --- method contract lookup -------------------------------------------

contract = Payload.contract_for("logging/setLevel")
assert_equal(Payload::MethodContract, contract.class, "logging/setLevel is a known contract")
assert_equal("logging/setLevel", contract.method_name, "logging/setLevel method name")
assert_equal(:request, contract.kind, "logging/setLevel is a request method")
assert_equal(true, contract.request?, "logging/setLevel request? true")
assert_equal(false, contract.notification?, "logging/setLevel notification? false")

assert_equal(Payload::UnsupportedMethod, Payload.contract_for("notifications/message").class,
             "notifications/message not added as server request method")
assert_equal(Payload::UnsupportedMethod, Payload.contract_for("notifications/progress").class,
             "notifications/progress not added as server request method")

# --- Boundary Surface logging option and direct setLevel --------------

Boundary = AotMCP::Protocol::Boundary
Envelope = AotMCP::Protocol::Envelope

class LoggingBoundaryHandler < AotMCP::Protocol::Boundary::Handler
  def invoke(_name, _arguments)
    { "content" => [{ "type" => "text", "text" => "boundary" }] }
  end
end

boundary_info = { "name" => "boundary-log", "version" => "1" }

[
  ["nil", nil],
  ["string", "yes"],
  ["integer", 1]
].each do |label, bad|
  assert_raises(ArgumentError, "Surface rejects invalid logging #{label}") do
    Boundary::Surface.new(
      server_info: boundary_info, tools: [], handler: LoggingBoundaryHandler.new,
      logging: bad
    )
  end
end

default_surface = Boundary::Surface.new(
  server_info: boundary_info, tools: [], handler: LoggingBoundaryHandler.new
)
assert_equal(false, default_surface.logging, "Surface default logging false")

init_request = Envelope.classify(
  "jsonrpc" => "2.0", "id" => 1, "method" => "initialize",
  "params" => {
    "protocolVersion" => "2025-11-25", "capabilities" => {},
    "clientInfo" => { "name" => "c", "version" => "1" }
  }
)
default_init = JSON.parse(Boundary.handle_classified(init_request, default_surface).json)
assert_equal({ "tools" => {} }, default_init["result"]["capabilities"],
             "default Surface initialize capabilities tools only")

disabled_set = JSON.parse(
  Boundary.handle_classified(
    Envelope.classify(
      "jsonrpc" => "2.0", "id" => "d1", "method" => "logging/setLevel",
      "params" => { "level" => "debug" }
    ),
    default_surface
  ).json
)
assert_equal(-32_601, disabled_set["error"]["code"], "default Surface setLevel -32601")
assert_equal("d1", disabled_set["id"], "default Surface setLevel exact id")
assert_equal(false, disabled_set["error"].key?("data"), "default Surface setLevel no data")

logging_surface = Boundary::Surface.new(
  server_info: boundary_info, tools: [], handler: LoggingBoundaryHandler.new,
  logging: true
)
assert_equal(true, logging_surface.logging, "Surface logging true")
logging_init = JSON.parse(Boundary.handle_classified(init_request, logging_surface).json)
assert_equal({ "tools" => {}, "logging" => {} }, logging_init["result"]["capabilities"],
             "logging Surface initialize capabilities include logging")

valid_set = JSON.parse(
  Boundary.handle_classified(
    Envelope.classify(
      "jsonrpc" => "2.0", "id" => "s1", "method" => "logging/setLevel",
      "params" => { "level" => "warning", "_meta" => { "trace" => "x" } }
    ),
    logging_surface
  ).json
)
assert_equal({}, valid_set["result"], "logging Surface valid setLevel result {}")
assert_equal("s1", valid_set["id"], "logging Surface valid setLevel exact id")

invalid_set = JSON.parse(
  Boundary.handle_classified(
    Envelope.classify(
      "jsonrpc" => "2.0", "id" => "s2", "method" => "logging/setLevel",
      "params" => { "level" => "fatal" }
    ),
    logging_surface
  ).json
)
assert_equal(-32_602, invalid_set["error"]["code"], "logging Surface invalid setLevel -32602")
assert_equal("s2", invalid_set["id"], "logging Surface invalid setLevel exact id")
assert_equal(false, invalid_set["error"].key?("data"), "logging Surface invalid setLevel no data")

extra_set = JSON.parse(
  Boundary.handle_classified(
    Envelope.classify(
      "jsonrpc" => "2.0", "id" => "s3", "method" => "logging/setLevel",
      "params" => { "level" => "info", "extra" => true }
    ),
    logging_surface
  ).json
)
assert_equal(-32_602, extra_set["error"]["code"], "logging Surface extra setLevel member -32602")
assert_equal("s3", extra_set["id"], "logging Surface extra setLevel exact id")

puts "logging_payload: PASS"
