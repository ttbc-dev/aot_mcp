# frozen_string_literal: true

# Product contract test for AotMCP::Protocol::Payload (M1-G, issue
# #29). Re-derives the pinned MCP 2025-11-25 payload/result shapes —
# docs/protocol-core.md §6/§7 and the pc-* cases in scope for M1-G — as
# authored assertions against the product validators and builders.
# Every expectation is a literal derived from the pinned schema.ts
# (f440e1ea); none is generated from implementation output.
#
# Outcomes: typed payload objects or tagged failures InvalidParams
# (wire payload -> -32602), InvalidResult (server/handler output ->
# -32603), Unsupported (valid JSON outside the supported subset) and
# UnsupportedMethod (no payload contract -> -32601). Schema-invalid
# arguments are not evaluated here (M1-F/M1-H compose that boundary).

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp/protocol/json_codec"
require_relative "../../lib/aot_mcp/protocol/payload"

Payload = AotMCP::Protocol::Payload
InvalidParams = AotMCP::Protocol::Payload::InvalidParams
InvalidResult = AotMCP::Protocol::Payload::InvalidResult
Unsupported = AotMCP::Protocol::Payload::Unsupported
UnsupportedMethod = AotMCP::Protocol::Payload::UnsupportedMethod
MethodContract = AotMCP::Protocol::Payload::MethodContract
Codec = AotMCP::Protocol::JSONCodec

def round_trip(hash, label)
  encoded = Codec.encode(hash)
  decoded = Codec.decode(encoded)
  assert_equal(hash, decoded, label)
  encoded
end

def assert_failure(outcome, klass, path, label)
  assert_equal(klass, outcome.class, "#{label}: failure class")
  assert_equal(path, outcome.path, "#{label}: failure path")
  assert(outcome.reason.is_a?(String) && !outcome.reason.empty?,
         "#{label}: failure carries a reason")
  outcome
end

# --- Outcome classes are distinct and carry deterministic path/reason ---

o = Payload.validate_initialize_params("not an object")
assert_failure(o, InvalidParams, "$", "non-object params is InvalidParams")

o = Payload.validate_initialize_result({})
assert_failure(o, InvalidResult, "$.protocolVersion",
               "missing initialize result member is InvalidResult")

o = Payload.contract_for("resources/list")
assert_equal(UnsupportedMethod, o.class, "unknown method is UnsupportedMethod")
assert_equal("resources/list", o.method_name, "UnsupportedMethod carries the method name")

assert_equal(false, InvalidParams == InvalidResult, "failure classes stay distinct")
assert_equal(false, InvalidResult == Unsupported, "failure classes stay distinct")

# --- initialize request params (pc-init-*, D-6) -----------------------

init = {
  "protocolVersion" => "2025-11-25",
  "capabilities" => {
    "roots" => { "listChanged" => true },
    "sampling" => { "context" => {}, "tools" => {} },
    "elicitation" => { "form" => {}, "url" => {} },
    "experimental" => { "x-org/feature" => { "enabled" => true } },
    "customCapability" => { "anything" => [1, 2, 3] }
  },
  "clientInfo" => {
    "name" => "ExampleClient",
    "title" => "Example Client",
    "version" => "1.0.0",
    "description" => "An example client",
    "websiteUrl" => "https://example.com",
    "icons" => [
      { "src" => "https://example.com/icon.png", "mimeType" => "image/png",
        "sizes" => ["48x48"], "theme" => "light" }
    ]
  },
  "x-extension" => { "ignored" => true }
}
p1 = Payload.validate_initialize_params(init)
assert_equal(Payload::InitializeParams, p1.class, "pc-init-valid: full params accepted")
assert_equal("2025-11-25", p1.protocol_version, "protocolVersion preserved")
assert_equal("ExampleClient", p1.client_info.name, "clientInfo.name parsed")
assert_equal("1.0.0", p1.client_info.version, "clientInfo.version parsed")
assert_equal("ExampleClient", p1.client_info.to_h["name"], "implementation to_h")
assert_equal("Example Client", p1.client_info.to_h["title"], "implementation title to_h")
assert_equal(["48x48"], p1.client_info.icons[0].to_h["sizes"], "icon sizes to_h")
assert_equal("light", p1.client_info.icons[0].to_h["theme"], "icon theme to_h")
assert_equal(nil, p1.meta, "absent _meta stays nil")
assert_equal(true, p1.capabilities.key?("customCapability"),
             "unknown client capability tolerated and preserved")
assert_equal(true, p1.capabilities.frozen?, "capabilities top-level copy frozen")

# pc-init-missing-fields: capabilities/clientInfo required (D-6)
o = Payload.validate_initialize_params({ "protocolVersion" => "2025-11-25" })
assert_failure(o, InvalidParams, "$.capabilities", "pc-init-missing-fields: capabilities required")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => {},
    "clientInfo" => { "name" => "c" } }
)
assert_failure(o, InvalidParams, "$.clientInfo.version", "clientInfo.version required")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => {} }
)
assert_failure(o, InvalidParams, "$.clientInfo", "clientInfo required")

o = Payload.validate_initialize_params(
  { "protocolVersion" => 5, "capabilities" => {}, "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.protocolVersion", "protocolVersion must be a string")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => [],
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.capabilities", "capabilities must be an object")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "roots" => { "listChanged" => "yes" } },
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.capabilities.roots.listChanged",
               "known client capability subfield type-checked")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "sampling" => { "context" => [] } },
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.capabilities.sampling.context",
               "sampling.context must be an object")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "elicitation" => { "form" => 1 } },
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.capabilities.elicitation.form",
               "elicitation.form must be an object")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "experimental" => { "x" => "not-an-object" } },
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.capabilities.experimental.x",
               "experimental capability values must be objects")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tasks" => { "requests" => { "sampling" => { "createMessage" => 5 } } } },
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.capabilities.tasks.requests.sampling.createMessage",
               "tasks.requests.sampling.createMessage must be an object")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => {},
    "clientInfo" => { "name" => 5, "version" => "1" } }
)
assert_failure(o, InvalidParams, "$.clientInfo.name", "clientInfo.name must be a string")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => {},
    "clientInfo" => { "name" => "c", "version" => "1", "icons" => [{ "mimeType" => "image/png" }] } }
)
assert_failure(o, InvalidParams, "$.clientInfo.icons[0].src", "icon src required")

o = Payload.validate_initialize_params(
  { "protocolVersion" => "2025-11-25", "capabilities" => {},
    "clientInfo" => { "name" => "c", "version" => "1",
                      "icons" => [{ "src" => "data:image/png;base64,AA", "theme" => "sepia" }] } }
)
assert_failure(o, InvalidParams, "$.clientInfo.icons[0].theme", "icon theme enum enforced")

# params absent / wrong type
assert_failure(Payload.validate_initialize_params(nil), InvalidParams, "$",
               "absent initialize params invalid")
assert_failure(Payload.validate_initialize_params([]), InvalidParams, "$",
               "array initialize params invalid")

# _meta typing (pc-params-progress-token, D-14: progressToken is a
# string or integer; unknown keys tolerated)
init_base = { "protocolVersion" => "2025-11-25", "capabilities" => {},
              "clientInfo" => { "name" => "c", "version" => "1" } }

p_meta = Payload.validate_initialize_params(
  init_base.merge("_meta" => { "progressToken" => 7, "x-extra" => { "any" => "value" } })
)
assert_equal(7, p_meta.meta["progressToken"], "progressToken integer accepted")
assert_equal({ "any" => "value" }, p_meta.meta["x-extra"], "_meta unknown keys passed through")

p_meta2 = Payload.validate_initialize_params(
  init_base.merge("_meta" => { "progressToken" => "tok" })
)
assert_equal("tok", p_meta2.meta["progressToken"], "progressToken string accepted")

valid_progress_tokens = ["", "tok", 0, -3, 9_007_199_254_740_993,
                         123_456_789_012_345_678_901_234_567_890]
valid_progress_tokens.each do |token|
  o = Payload.validate_initialize_params(
    init_base.merge("_meta" => { "progressToken" => token })
  )
  assert_equal(Payload::InitializeParams, o.class,
               "initialize progressToken #{token.inspect} accepted")
  assert_equal(token, o.meta["progressToken"],
               "initialize progressToken #{token.inspect} preserved")

  o = Payload.validate_ping_params({ "_meta" => { "progressToken" => token } })
  assert_equal(Payload::PingParams, o.class,
               "ping progressToken #{token.inspect} accepted")
  assert_equal(token, o.meta["progressToken"],
               "ping progressToken #{token.inspect} preserved")

  o = Payload.validate_list_tools_params({ "_meta" => { "progressToken" => token } })
  assert_equal(Payload::ListToolsParams, o.class,
               "tools/list progressToken #{token.inspect} accepted")
  assert_equal(token, o.meta["progressToken"],
               "tools/list progressToken #{token.inspect} preserved")

  o = Payload.validate_call_tool_params(
    { "name" => "echo", "_meta" => { "progressToken" => token } }
  )
  assert_equal(Payload::CallToolParams, o.class,
               "tools/call progressToken #{token.inspect} accepted")
  assert_equal(token, o.meta["progressToken"],
               "tools/call progressToken #{token.inspect} preserved")
end

invalid_progress_tokens = [1.5, 1.0, nil, true, false, [], {}, { "nested" => 1 }]
invalid_progress_tokens.each do |token|
  o = Payload.validate_initialize_params(
    init_base.merge("_meta" => { "progressToken" => token })
  )
  assert_failure(o, InvalidParams, "$._meta.progressToken",
                 "initialize rejects progressToken #{token.inspect}")
  assert_equal("progressToken must be a string or integer", o.reason,
               "initialize progressToken #{token.inspect} reason")

  o = Payload.validate_ping_params({ "_meta" => { "progressToken" => token } })
  assert_failure(o, InvalidParams, "$._meta.progressToken",
                 "ping rejects progressToken #{token.inspect}")
  assert_equal("progressToken must be a string or integer", o.reason,
               "ping progressToken #{token.inspect} reason")

  o = Payload.validate_list_tools_params({ "_meta" => { "progressToken" => token } })
  assert_failure(o, InvalidParams, "$._meta.progressToken",
                 "tools/list rejects progressToken #{token.inspect}")
  assert_equal("progressToken must be a string or integer", o.reason,
               "tools/list progressToken #{token.inspect} reason")

  o = Payload.validate_call_tool_params(
    { "name" => "echo", "_meta" => { "progressToken" => token } }
  )
  assert_failure(o, InvalidParams, "$._meta.progressToken",
                 "tools/call rejects progressToken #{token.inspect}")
  assert_equal("progressToken must be a string or integer", o.reason,
               "tools/call progressToken #{token.inspect} reason")
end

o = Payload.validate_initialize_params(init_base.merge("_meta" => []))
assert_failure(o, InvalidParams, "$._meta", "_meta must be an object")

# pc-init-version-negotiate: params accept any version string; the
# result builder always answers the single supported revision (D-12).
p_old = Payload.validate_initialize_params(
  { "protocolVersion" => "1999-01-01", "capabilities" => {},
    "clientInfo" => { "name" => "c", "version" => "1" } }
)
assert_equal("1999-01-01", p_old.protocol_version, "request version preserved, not negotiated")

# --- initialize result (pc-init-valid, D-12, no unsupported caps) -----

res = Payload.build_initialize_result(server_info: { "name" => "srv", "version" => "1.0" })
assert_equal(Payload::InitializeResult, res.class, "initialize result built")
assert_equal("2025-11-25", res.protocol_version, "result protocolVersion pinned")
assert_equal({ "tools" => {} }, res.capabilities, "result capabilities exactly tools")
expected_result = {
  "protocolVersion" => "2025-11-25",
  "capabilities" => { "tools" => {} },
  "serverInfo" => { "name" => "srv", "version" => "1.0" }
}
assert_equal(expected_result, res.to_h, "minimal InitializeResult to_h")
assert_equal(false, res.to_h.key?("instructions"), "absent instructions omitted from to_h")
round_trip(res.to_h, "InitializeResult to_h round-trips through the codec")

res_full = Payload.build_initialize_result(
  server_info: { "name" => "srv", "title" => "Server", "version" => "2.0",
                 "description" => "d", "websiteUrl" => "https://example.com" },
  instructions: "Call tools carefully",
  meta: { "x-build" => "1" }
)
assert_equal("Call tools carefully", res_full.instructions, "instructions preserved")
assert_equal("1", res_full.to_h["_meta"]["x-build"], "_meta preserved")
assert_equal("Server", res_full.to_h["serverInfo"]["title"], "serverInfo fields preserved")
round_trip(res_full.to_h, "full InitializeResult to_h round-trips")

# builder accepts a validated Implementation object
impl = p1.client_info
res_from_impl = Payload.build_initialize_result(server_info: impl)
assert_equal("ExampleClient", res_from_impl.server_info.name,
             "builder accepts a validated Implementation")

o = Payload.build_initialize_result(server_info: { "name" => "srv" })
assert_failure(o, InvalidResult, "$.serverInfo.version", "builder rejects incomplete serverInfo")

o = Payload.build_initialize_result(server_info: { "name" => "srv", "version" => "1" },
                                    instructions: 5)
assert_failure(o, InvalidResult, "$.instructions", "builder rejects non-string instructions")

# pc-init-version-negotiate result: always 2025-11-25
o = Payload.validate_initialize_result(
  { "protocolVersion" => "2024-11-05", "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_failure(o, Unsupported, "$.protocolVersion",
               "result with an unsupported protocol version is Unsupported")

o = Payload.validate_initialize_result(
  { "protocolVersion" => 20251125, "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_failure(o, InvalidResult, "$.protocolVersion", "non-string protocolVersion invalid")

o = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {}, "logging" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_equal(Payload::InitializeResult, o.class,
             "empty opt-in logging capability accepted")
assert_equal({ "tools" => {}, "logging" => {} }, o.capabilities,
             "logging capability advertised alongside tools")

o = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {}, "logging" => { "level" => "debug" } },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_failure(o, Unsupported, "$.capabilities.logging.level",
               "logging capability sub-member rejected explicitly")

o = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "tools" => { "listChanged" => true } },
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_failure(o, Unsupported, "$.capabilities.tools.listChanged",
               "tools capability member outside supported surface rejected")

o = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25", "capabilities" => {},
    "serverInfo" => { "name" => "srv", "version" => "1" } }
)
assert_failure(o, InvalidResult, "$.capabilities.tools",
               "capabilities without tools is invalid")

o = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "tools" => {} } }
)
assert_failure(o, InvalidResult, "$.serverInfo", "serverInfo required")

validated = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" },
    "x-extra" => { "tolerated" => true } }
)
assert_equal(Payload::InitializeResult, validated.class,
             "unknown top-level result members tolerated (Result index signature)")
assert_equal(nil, validated.instructions, "absent instructions stay nil")

o = Payload.validate_initialize_result(
  { "protocolVersion" => "2025-11-25", "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => "srv", "version" => "1" }, "_meta" => 5 }
)
assert_failure(o, InvalidResult, "$._meta", "result _meta must be an object")

# --- notifications/initialized ----------------------------------------

n = Payload.validate_initialized_params(nil)
assert_equal(Payload::InitializedParams, n.class, "absent initialized params valid")
assert_equal({}, n.to_h, "absent initialized params to_h is empty")

n = Payload.validate_initialized_params({ "_meta" => { "k" => 1 } })
assert_equal({ "k" => 1 }, n.to_h["_meta"], "initialized _meta preserved")
assert_equal({ "_meta" => { "k" => 1 } }, n.to_h, "initialized params to_h")

n = Payload.validate_initialized_params({ "x-extra" => true })
assert_equal(Payload::InitializedParams, n.class, "unknown initialized params member tolerated")

assert_failure(Payload.validate_initialized_params({ "_meta" => "x" }),
               InvalidParams, "$._meta", "initialized _meta must be an object")
assert_failure(Payload.validate_initialized_params("x"),
               InvalidParams, "$", "initialized params must be an object")

# --- notifications/cancelled ------------------------------------------

c = Payload.validate_cancelled_params({ "requestId" => 9, "reason" => "timeout" })
assert_equal(Payload::CancelledParams, c.class, "cancelled params accepted")
assert_equal(9, c.request_id, "cancelled requestId integer")
assert_equal("timeout", c.reason, "cancelled reason string")
assert_equal({ "requestId" => 9, "reason" => "timeout" }, c.to_h, "cancelled to_h")

c = Payload.validate_cancelled_params({ "requestId" => "req-1" })
assert_equal("req-1", c.request_id, "cancelled requestId string")
assert_equal({}, Payload.validate_cancelled_params({}).to_h,
             "empty cancelled params accepted (both members optional)")

assert_failure(Payload.validate_cancelled_params(nil), InvalidParams, "$",
               "cancelled params required by CancelledNotification")
assert_failure(Payload.validate_cancelled_params({ "requestId" => 1.5 }),
               InvalidParams, "$.requestId", "cancelled requestId float invalid (RequestId rule)")
assert_failure(Payload.validate_cancelled_params({ "requestId" => nil }),
               InvalidParams, "$.requestId", "cancelled requestId null invalid")
assert_failure(Payload.validate_cancelled_params({ "reason" => 5 }),
               InvalidParams, "$.reason", "cancelled reason must be a string")
c = Payload.validate_cancelled_params({ "x-extra" => 1 })
assert_equal(Payload::CancelledParams, c.class, "unknown cancelled params member tolerated")

# --- ping params and EmptyResult (pc-req-ping) ------------------------

pp = Payload.validate_ping_params(nil)
assert_equal(Payload::PingParams, pp.class, "absent ping params valid")
pp = Payload.validate_ping_params({ "_meta" => { "progressToken" => "p1" } })
assert_equal("p1", pp.meta["progressToken"], "ping progressToken accepted")
pp = Payload.validate_ping_params({ "x-extra" => 1 })
assert_equal(Payload::PingParams, pp.class, "unknown ping params member tolerated")
assert_failure(Payload.validate_ping_params({ "_meta" => { "progressToken" => [] } }),
               InvalidParams, "$._meta.progressToken", "ping progressToken typed")
assert_failure(Payload.validate_ping_params([]), InvalidParams, "$",
               "ping params must be an object")

empty = Payload.build_empty_result
assert_equal(Payload::EmptyResult, empty.class, "empty result built")
assert_equal({}, empty.to_h, "pc-req-ping: EmptyResult to_h is {}")
round_trip(empty.to_h, "EmptyResult round-trips")

empty_meta = Payload.build_empty_result(meta: { "x" => 1 })
assert_equal({ "_meta" => { "x" => 1 } }, empty_meta.to_h, "empty result optional _meta")

v = Payload.validate_empty_result({ "x-extra" => true })
assert_equal(Payload::EmptyResult, v.class, "unknown EmptyResult member tolerated")
assert_failure(Payload.validate_empty_result(nil), InvalidResult, "$",
               "empty result must be an object")
assert_failure(Payload.validate_empty_result({ "_meta" => 1 }),
               InvalidResult, "$._meta", "empty result _meta must be an object")

# --- tools/list params and result -------------------------------------

lp = Payload.validate_list_tools_params(nil)
assert_equal(Payload::ListToolsParams, lp.class, "absent tools/list params valid")
assert_equal(nil, lp.cursor, "absent cursor stays nil")
lp = Payload.validate_list_tools_params({ "cursor" => "abc", "_meta" => { "progressToken" => 1 } })
assert_equal("abc", lp.cursor, "cursor string accepted")
assert_equal(1, lp.meta["progressToken"], "tools/list progressToken accepted")
lp = Payload.validate_list_tools_params({ "x-extra" => 1 })
assert_equal(Payload::ListToolsParams, lp.class, "unknown tools/list params member tolerated")

assert_failure(Payload.validate_list_tools_params({ "cursor" => nil }),
               InvalidParams, "$.cursor", "cursor null invalid")
assert_failure(Payload.validate_list_tools_params({ "cursor" => 5 }),
               InvalidParams, "$.cursor", "cursor non-string invalid")
assert_failure(Payload.validate_list_tools_params({ "_meta" => { "progressToken" => {} } }),
               InvalidParams, "$._meta.progressToken", "tools/list progressToken typed")

minimal_tool = { "name" => "echo",
                 "inputSchema" => { "type" => "object", "properties" => { "text" => { "type" => "string" } } } }
lres = Payload.build_list_tools_result(tools: [minimal_tool])
assert_equal(Payload::ListToolsResult, lres.class, "tools/list result built")
assert_equal([minimal_tool], lres.to_h["tools"], "tools/list result to_h tools")
assert_equal(false, lres.to_h.key?("nextCursor"), "M1 builder never emits nextCursor")
round_trip(lres.to_h, "tools/list result round-trips")

built_tool = Payload.validate_tool(minimal_tool)
lres2 = Payload.build_list_tools_result(tools: [built_tool], meta: { "x" => 1 })
assert_equal("echo", lres2.tools[0].name, "builder accepts ToolMetadata objects")
assert_equal({ "x" => 1 }, lres2.to_h["_meta"], "tools/list result _meta preserved")

v = Payload.validate_list_tools_result(
  { "tools" => [], "nextCursor" => "c1", "x-extra" => 1 }
)
assert_equal(Payload::ListToolsResult, v.class, "tools/list result accepts optional nextCursor")
assert_equal("c1", v.next_cursor, "nextCursor parsed")
assert_equal("c1", v.to_h["nextCursor"], "nextCursor emitted when validated")

assert_failure(Payload.validate_list_tools_result({}),
               InvalidResult, "$.tools", "tools/list result tools required")
assert_failure(Payload.validate_list_tools_result({ "tools" => {} }),
               InvalidResult, "$.tools", "tools/list result tools must be an array")
assert_failure(Payload.validate_list_tools_result({ "tools" => [], "nextCursor" => 5 }),
               InvalidResult, "$.nextCursor", "nextCursor must be a string")
assert_failure(Payload.validate_list_tools_result({ "tools" => [{ "name" => 5, "inputSchema" => { "type" => "object" } }] }),
               InvalidResult, "$.tools[0].name", "invalid nested tool reports indexed path")
assert_failure(Payload.validate_list_tools_result({ "tools" => [{ "name" => "t", "inputSchema" => { "type" => "object" }, "futureFeature" => 1 }] }),
               Unsupported, "$.tools[0].futureFeature", "unsupported nested tool member propagates")
assert_failure(Payload.build_list_tools_result(tools: "x"),
               InvalidResult, "$.tools", "builder rejects non-array tools")

# --- tools/call params (pc-call-malformed, D-11) ----------------------

assert_failure(Payload.validate_call_tool_params({ "name" => 5, "arguments" => {} }),
               InvalidParams, "$.name", "pc-call-malformed: non-string name")
assert_failure(Payload.validate_call_tool_params(nil),
               InvalidParams, "$", "tools/call params required")
assert_failure(Payload.validate_call_tool_params([]),
               InvalidParams, "$", "tools/call params must be an object")
assert_failure(Payload.validate_call_tool_params({}),
               InvalidParams, "$.name", "tools/call name required")

empty_name = Payload.validate_call_tool_params({ "name" => "" })
assert_equal("", empty_name.name, "empty tool name is well-formed params (lookup is M1-H)")

# missing vs explicit-null arguments (INV-004)
absent = Payload.validate_call_tool_params({ "name" => "echo" })
assert_equal(Payload::CallToolParams, absent.class, "tools/call without arguments valid")
assert_equal(false, absent.arguments_present?, "absent arguments_present? is false")
assert_equal(nil, absent.arguments, "absent arguments preserved as nil")
assert_equal({}, absent.invocation_arguments, "absent arguments normalize to {} at invocation")
scratch = absent.invocation_arguments
scratch["mutated"] = true
assert_equal({}, absent.invocation_arguments, "invocation_arguments returns a fresh {}")

present = Payload.validate_call_tool_params({ "name" => "echo", "arguments" => { "text" => "hi" } })
assert_equal(true, present.arguments_present?, "present arguments_present? is true")
assert_equal({ "text" => "hi" }, present.arguments, "present arguments preserved")
assert_equal({ "text" => "hi" }, present.invocation_arguments, "present arguments pass through")

present_empty = Payload.validate_call_tool_params({ "name" => "echo", "arguments" => {} })
assert_equal(true, present_empty.arguments_present?, "explicit {} arguments is present")
assert_equal({}, present_empty.arguments, "explicit {} arguments preserved")

assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "arguments" => nil }),
               InvalidParams, "$.arguments", "explicit null arguments rejected")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "arguments" => [] }),
               InvalidParams, "$.arguments", "array arguments rejected")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "arguments" => "x" }),
               InvalidParams, "$.arguments", "string arguments rejected")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "arguments" => { 1 => "x" } }),
               InvalidParams, "$.arguments", "non-string argument key rejected")

meta_ok = Payload.validate_call_tool_params(
  { "name" => "echo", "_meta" => { "progressToken" => "t1", "x-extra" => 1 }, "x-extra" => 2 }
)
assert_equal("t1", meta_ok.meta["progressToken"], "tools/call _meta preserved")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "_meta" => { "progressToken" => nil } }),
               InvalidParams, "$._meta.progressToken", "tools/call progressToken typed")

task_ok = Payload.validate_call_tool_params({ "name" => "echo", "task" => { "ttl" => 1000, "x-extra" => 1 } })
assert_equal(1000, task_ok.task["ttl"], "task metadata shape validated")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "task" => { "ttl" => "soon" } }),
               InvalidParams, "$.task.ttl", "task.ttl must be a finite number")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "task" => [] }),
               InvalidParams, "$.task", "task must be an object")

# --- CallToolResult ---------------------------------------------------

empty_content = Payload.validate_call_tool_result({ "content" => [] })
assert_equal(Payload::CallToolResult, empty_content.class, "empty content array accepted")
assert_equal({ "content" => [] }, empty_content.to_h, "empty content to_h")

one = Payload.validate_call_tool_result({ "content" => [{ "type" => "text", "text" => "ok" }] })
assert_equal("ok", one.content[0].text, "single text content parsed")
assert_equal({ "content" => [{ "type" => "text", "text" => "ok" }] }, one.to_h, "single text to_h")
round_trip(one.to_h, "CallToolResult round-trips")

multi = Payload.validate_call_tool_result(
  { "content" => [{ "type" => "text", "text" => "a" }, { "type" => "text", "text" => "b" }] }
)
assert_equal(2, multi.content.length, "multiple text blocks accepted")
assert_equal(["a", "b"], multi.content.map { |b| b.text }, "multiple text block texts")

annotated = Payload.validate_call_tool_result(
  { "content" => [{ "type" => "text", "text" => "hi",
                    "annotations" => { "audience" => ["user", "assistant"], "priority" => 0.5,
                                       "lastModified" => "2025-01-12T15:00:58Z" },
                    "_meta" => { "x" => 1 } }] }
)
assert_equal(["user", "assistant"], annotated.content[0].annotations.to_h["audience"],
             "text annotations audience preserved")
assert_equal(0.5, annotated.content[0].annotations.to_h["priority"],
             "text annotations priority preserved")
assert_equal({ "x" => 1 }, annotated.content[0].to_h["_meta"], "text content _meta preserved")
round_trip(annotated.to_h, "annotated CallToolResult round-trips")

assert_failure(Payload.validate_call_tool_result({}),
               InvalidResult, "$.content", "content required")
assert_failure(Payload.validate_call_tool_result({ "content" => "x" }),
               InvalidResult, "$.content", "content must be an array")
assert_failure(Payload.validate_call_tool_result({ "content" => ["x"] }),
               InvalidResult, "$.content[0]", "content block must be an object")
assert_failure(Payload.validate_call_tool_result({ "content" => [{}] }),
               InvalidResult, "$.content[0].type", "content block type required")
assert_failure(Payload.validate_call_tool_result({ "content" => [{ "type" => 5 }] }),
               InvalidResult, "$.content[0].type", "content block type must be a string")
assert_failure(Payload.validate_call_tool_result({ "content" => [{ "type" => "video" }] }),
               InvalidResult, "$.content[0].type", "unknown content block type rejected")
assert_failure(Payload.validate_call_tool_result({ "content" => [{ "type" => "text" }] }),
               InvalidResult, "$.content[0].text", "text content requires text")
assert_failure(Payload.validate_call_tool_result({ "content" => [{ "type" => "text", "text" => 5 }] }),
               InvalidResult, "$.content[0].text", "text content text must be a string")

%w[image audio].each do |variant|
  o = Payload.validate_call_tool_result(
    { "content" => [{ "type" => variant }] }
  )
  assert_failure(o, InvalidResult, "$.content[0].data",
                 "#{variant} content requires data")
end
o = Payload.validate_call_tool_result(
  { "content" => [{ "type" => "resource_link" }] }
)
assert_failure(o, InvalidResult, "$.content[0].name", "resource_link requires name")
o = Payload.validate_call_tool_result(
  { "content" => [{ "type" => "resource" }] }
)
assert_failure(o, InvalidResult, "$.content[0].resource", "resource requires resource contents")

assert_failure(Payload.validate_call_tool_result(
                 { "content" => [{ "type" => "text", "text" => "x", "futureField" => 1 }] }
               ),
               Unsupported, "$.content[0].futureField", "unknown text content member rejected")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [{ "type" => "text", "text" => "x", "annotations" => { "audience" => ["system"] } }] }
               ),
               InvalidResult, "$.content[0].annotations.audience[0]",
               "annotation audience enum enforced")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [{ "type" => "text", "text" => "x", "annotations" => { "priority" => 1.5 } }] }
               ),
               InvalidResult, "$.content[0].annotations.priority",
               "annotation priority range enforced")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [{ "type" => "text", "text" => "x", "annotations" => { "priority" => "high" } }] }
               ),
               InvalidResult, "$.content[0].annotations.priority",
               "annotation priority must be a number")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [{ "type" => "text", "text" => "x", "annotations" => { "futureAnnotation" => true } }] }
               ),
               Unsupported, "$.content[0].annotations.futureAnnotation",
               "unknown annotation member rejected")

structured = Payload.validate_call_tool_result(
  { "content" => [{ "type" => "text", "text" => "{}" }],
    "structuredContent" => { "temperature" => 22.5 }, "isError" => false }
)
assert_equal({ "temperature" => 22.5 }, structured.to_h["structuredContent"],
             "structuredContent object preserved")
assert_equal(false, structured.to_h["isError"], "explicit isError false preserved")
round_trip(structured.to_h, "structured CallToolResult round-trips")

assert_failure(Payload.validate_call_tool_result(
                 { "content" => [], "structuredContent" => nil }
               ),
               InvalidResult, "$.structuredContent", "structuredContent null rejected")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [], "structuredContent" => [] }
               ),
               InvalidResult, "$.structuredContent", "structuredContent must be an object")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [], "isError" => nil }
               ),
               InvalidResult, "$.isError", "isError null rejected")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [], "isError" => "true" }
               ),
               InvalidResult, "$.isError", "isError must be a boolean")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [], "_meta" => 1 }
               ),
               InvalidResult, "$._meta", "CallToolResult _meta must be an object")

tolerant = Payload.validate_call_tool_result(
  { "content" => [], "x-extra" => { "tolerated" => true } }
)
assert_equal(Payload::CallToolResult, tolerant.class,
             "unknown top-level result members tolerated")

built_res = Payload.build_call_tool_result(
  content: [{ "type" => "text", "text" => "Invalid arguments" }], is_error: true
)
assert_equal(Payload::CallToolResult, built_res.class, "builder builds in-band error result")
assert_equal({ "content" => [{ "type" => "text", "text" => "Invalid arguments" }],
               "isError" => true }, built_res.to_h, "built error result to_h")

built_from_obj = Payload.build_call_tool_result(content: [one.content[0]])
assert_equal("ok", built_from_obj.to_h["content"][0]["text"],
             "builder accepts validated TextContent objects")

assert_failure(Payload.build_call_tool_result(content: [{ "type" => "image" }]),
               InvalidResult, "$.content[0].data", "builder rejects malformed image content")
assert_failure(Payload.build_call_tool_result(content: "x"),
               InvalidResult, "$.content", "builder rejects non-array content")

# --- method contract lookup (INV-011) ---------------------------------

{
  "initialize" => :request,
  "ping" => :request,
  "tools/list" => :request,
  "tools/call" => :request,
  "logging/setLevel" => :request,
  "notifications/initialized" => :notification,
  "notifications/cancelled" => :notification
}.each do |method_name, kind|
  contract = Payload.contract_for(method_name)
  assert_equal(MethodContract, contract.class, "contract_for(#{method_name}) is a contract")
  assert_equal(method_name, contract.method_name, "contract method_name")
  assert_equal(kind, contract.kind, "contract kind for #{method_name}")
  assert_equal(kind == :request, contract.request?, "request? for #{method_name}")
  assert_equal(kind == :notification, contract.notification?, "notification? for #{method_name}")
end

%w[resources/list prompts/list notifications/progress
   notifications/tools/list_changed server/discover].each do |method_name|
  outcome = Payload.contract_for(method_name)
  assert_equal(UnsupportedMethod, outcome.class, "#{method_name} is outside the M1 surface")
  assert_equal(method_name, outcome.method_name, "UnsupportedMethod keeps the name")
end
assert_equal(UnsupportedMethod, Payload.contract_for("").class, "empty method name unsupported")
assert_equal(UnsupportedMethod, Payload.contract_for(5).class, "non-string method name unsupported")

# --- domain admission (INV-009) ---------------------------------------

class PayloadEqualitySpoof
  def ==(_other)
    true
  end
end
assert_failure(Payload.validate_initialize_params(PayloadEqualitySpoof.new),
               InvalidParams, "$", "== spoof is not a params object")

class PayloadHashSubclass < Hash
end
assert_failure(Payload.validate_call_tool_params(PayloadHashSubclass.new),
               InvalidParams, "$", "Hash subclass is outside the JSON domain")

class PayloadHidingHash < Hash
  def key?(_key)
    true
  end

  def [](_key)
    "echo"
  end
end
assert_failure(Payload.validate_call_tool_params(PayloadHidingHash.new),
               InvalidParams, "$", "Hash subclass cannot spoof key?/[]")

class PayloadStringSubclass < String
end
assert_failure(Payload.validate_call_tool_params({ "name" => PayloadStringSubclass.new("echo") }),
               InvalidParams, "$.name", "String subclass rejected as a member value")
assert_failure(Payload.validate_call_tool_params({ PayloadStringSubclass.new("name") => "echo" }),
               InvalidParams, "$", "String subclass key rejected")

class PayloadArraySubclass < Array
end
assert_failure(Payload.validate_call_tool_result({ "content" => PayloadArraySubclass.new }),
               InvalidResult, "$.content", "Array subclass is outside the JSON domain")

class PayloadIsASpoof
  def is_a?(_klass)
    true
  end
end
assert_failure(Payload.validate_call_tool_params(PayloadIsASpoof.new),
               InvalidParams, "$", "is_a? spoof cannot smuggle a non-object")

class PayloadBare < BasicObject
end
assert_failure(Payload.validate_ping_params(PayloadBare.new),
               InvalidParams, "$", "BasicObject descendant rejected")

assert_failure(Payload.validate_call_tool_params({ name: "echo" }),
               InvalidParams, "$", "Symbol key is not a JSON object key")
assert_failure(Payload.validate_call_tool_params({ "name" => :echo }),
               InvalidParams, "$.name", "Symbol value is not a JSON string")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "task" => { "ttl" => Float::NAN } }),
               InvalidParams, "$.task.ttl", "non-finite number rejected")
assert_failure(Payload.validate_call_tool_params({ "name" => "echo", "task" => { "ttl" => true } }),
               InvalidParams, "$.task.ttl", "boolean is not numeric")
assert_failure(Payload.validate_call_tool_params(
                 { "name" => "echo", "arguments" => PayloadHashSubclass.new }
               ),
               InvalidParams, "$.arguments", "Hash subclass arguments rejected")

binary_name = "\xFF".dup.force_encoding(Encoding::BINARY)
assert_failure(Payload.validate_call_tool_params({ "name" => binary_name }),
               InvalidParams, "$.name", "binary-tagged string rejected")
bad_utf8 = "\xFF".dup.force_encoding(Encoding::UTF_8)
assert_failure(Payload.validate_call_tool_params({ "name" => bad_utf8 }),
               InvalidParams, "$.name", "invalid-UTF-8 string rejected")
assert_failure(Payload.validate_call_tool_result(
                 { "content" => [{ "type" => "text", "text" => "x",
                                   "annotations" => { "priority" => Float::INFINITY } }] }
               ),
               InvalidResult, "$.content[0].annotations.priority",
               "non-finite annotation priority rejected")

# --- frozen outcomes and unmutated caller input (INV-008) -------------

raw_params = {
  "protocolVersion" => "2025-11-25",
  "capabilities" => { "roots" => { "listChanged" => false } },
  "clientInfo" => { "name" => "c", "version" => "1" }
}
validated_params = Payload.validate_initialize_params(raw_params)
assert_equal(true, validated_params.frozen?, "InitializeParams frozen")
assert_equal(true, validated_params.client_info.frozen?, "Implementation frozen")
assert_equal(true, validated_params.capabilities.frozen?, "capabilities copy frozen")
assert_equal(false, raw_params.frozen?, "caller input stays unfrozen")
assert_equal(false, validated_params.capabilities.equal?(raw_params["capabilities"]),
             "capabilities is a top-level copy, not the caller's object")
raw_params["capabilities"] = { "replaced" => true }
assert_equal(true, validated_params.capabilities.key?("roots"),
             "caller top-level mutation cannot reach the validated payload")

raw_tool = { "name" => "echo",
             "inputSchema" => { "type" => "object", "properties" => { "x" => { "type" => "string" } } } }
validated_tool = Payload.validate_tool(raw_tool)
assert_equal(true, validated_tool.frozen?, "ToolMetadata frozen")
assert_equal(true, validated_tool.input_schema.frozen?, "accepted schema is deep-frozen")
assert_equal(false, raw_tool.frozen?, "tool input stays unfrozen")
assert_equal({ "type" => "object", "properties" => { "x" => { "type" => "string" } } },
             validated_tool.to_h["inputSchema"], "tool to_h keeps the accepted schema")

raw_result = { "content" => [{ "type" => "text", "text" => "x" }],
               "structuredContent" => { "n" => 1 } }
validated_result = Payload.validate_call_tool_result(raw_result)
assert_equal(true, validated_result.frozen?, "CallToolResult frozen")
assert_equal(true, validated_result.content.frozen?, "content array frozen")
assert_equal(true, validated_result.content[0].frozen?, "TextContent frozen")
assert_equal(true, validated_result.content[0].text.frozen?, "text string frozen")
assert_equal(true, validated_result.structured_content.frozen?, "structuredContent copy frozen")
raw_result["content"] = []
assert_equal(1, validated_result.content.length,
             "caller top-level mutation cannot reach the validated result")

all_keys_string = validated_tool.to_h.keys.all? { |k| k.is_a?(String) } &&
                  validated_result.to_h.keys.all? { |k| k.is_a?(String) }
assert_equal(true, all_keys_string, "to_h uses string keys only")

puts "payload: PASS"
