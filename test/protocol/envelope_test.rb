# frozen_string_literal: true

# Product contract test for RubyMCP::Protocol::Envelope (M1-D,
# issue #26). Re-derives the envelope cases the M1-A contract pinned —
# docs/protocol-core.md §§1–5, D-1..D-4, D-10, D-13 — as assertions
# against the product classifier and builders. Case labels cite the
# pc-* ids in docs/protocol-core/cases.jsonl; every expectation is an
# authored literal, never generated from implementation output.
#
# Outcomes are the four tagged classes Request / Notification /
# InboundResponse / Invalid. Silence is expressed by class: only
# Invalid carries #reply, and InboundResponse covers every
# response-shaped frame — well-formed or malformed — so no reply loop
# can form (D-2). Wire-shape assertions decode through the product
# codec and compare members; exact id bytes are asserted via
# reply_json round-trips.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/protocol/json_codec"
require_relative "../../lib/ruby_mcp/protocol/envelope"

Env = RubyMCP::Protocol::Envelope
Request = RubyMCP::Protocol::Envelope::Request
Notification = RubyMCP::Protocol::Envelope::Notification
InboundResponse = RubyMCP::Protocol::Envelope::InboundResponse
Invalid = RubyMCP::Protocol::Envelope::Invalid
Codec = RubyMCP::Protocol::JSONCodec

def cls(value)
  Env.classify(value)
end

# --- pc-cls-request / pc-cls-notification -----------------------------

r = cls({ "jsonrpc" => "2.0", "id" => 1, "method" => "tools/list" })
assert_equal(Request, r.class, "pc-cls-request: id-bearing call is a request")
assert_equal(1, r.id, "request id")
assert_equal("tools/list", r.method_name, "request method name")
assert_equal(nil, r.params, "absent params stay absent")

n = cls({ "jsonrpc" => "2.0", "method" => "notifications/initialized" })
assert_equal(Notification, n.class, "pc-cls-notification: id-less call is a notification")
assert_equal("notifications/initialized", n.method_name, "notification method name")
assert_equal(nil, n.params, "notification params absent")

# --- pc-sil-notify / pc-sil-notify-request-method ----------------------
# Silence is a class: id-less frames are Notifications and carry no
# reply, whatever the method names (D-3 — whether the handler runs is
# M1-H's decision, not this layer's).

n = cls({ "jsonrpc" => "2.0", "method" => "notifications/cancelled",
          "params" => { "requestId" => 9 } })
assert_equal(Notification, n.class, "pc-sil-notify: known notification is silent")
refute(n.respond_to?(:reply), "pc-sil-notify: notifications carry no reply")
assert_equal({ "requestId" => 9 }, n.params, "pc-sil-notify: params carried")

n = cls({ "jsonrpc" => "2.0", "method" => "tools/call",
          "params" => { "name" => "echo", "arguments" => {} } })
assert_equal(Notification, n.class,
             "pc-sil-notify-request-method: id-less request method is a notification")
refute(n.respond_to?(:reply), "pc-sil-notify-request-method: no reply")

# --- pc-cls-response / pc-rsp-inbound ---------------------------------
# Inbound responses are never answered (D-2); classification is the
# silence mechanism.

rsp = cls({ "jsonrpc" => "2.0", "id" => 7, "result" => { "tools" => [] } })
assert_equal(InboundResponse, rsp.class, "pc-cls-response: result frame is response-shaped")
assert(rsp.well_formed?, "well-formed result response")
assert_equal(7, rsp.id, "inbound response id")

err_rsp = cls({ "jsonrpc" => "2.0", "id" => 9,
                "error" => { "code" => -32_601, "message" => "Method not found" } })
assert_equal(InboundResponse, err_rsp.class, "pc-rsp-inbound: error frame is response-shaped")
assert(err_rsp.well_formed?, "well-formed error response")

# Malformed response-shaped data drops the same way — no -32600 loop.
[
  { "jsonrpc" => "2.0", "id" => 9, "result" => {}, "error" => { "code" => 1, "message" => "x" } },
  { "jsonrpc" => "9.9", "id" => 9, "result" => {} },
  { "id" => 9, "result" => 42 },
  { "jsonrpc" => "2.0", "result" => {} },
  { "jsonrpc" => "2.0", "id" => 9, "error" => "nope" },
  { "jsonrpc" => "2.0", "id" => 9, "error" => { "code" => "x", "message" => "y" } },
  { "jsonrpc" => "2.0", "id" => 9, "error" => { "code" => -32_601 } },
  { "jsonrpc" => "2.0", "id" => { "bad" => "id" }, "result" => {} }
].each_with_index do |frame, i|
  o = cls(frame)
  assert_equal(InboundResponse, o.class, "malformed response shape #{i} is response-shaped")
  refute(o.well_formed?, "malformed response shape #{i} is not well-formed")
end

# --- pc-cls-both: response members invalidate a call-shaped frame -----

[
  { "jsonrpc" => "2.0", "id" => 7, "method" => "ping", "result" => {},
    "error" => { "code" => -32_000, "message" => "x" } },
  { "jsonrpc" => "2.0", "id" => 7, "method" => "ping", "result" => {} },
  { "jsonrpc" => "2.0", "id" => 7, "method" => "ping",
    "error" => { "code" => -32_000, "message" => "x" } }
].each_with_index do |frame, i|
  o = cls(frame)
  assert_equal(Invalid, o.class, "pc-cls-both #{i}: method+response member is invalid")
  assert_equal(-32_600, o.code, "pc-cls-both #{i}: -32600")
  assert_equal(7, o.reply["id"], "pc-cls-both #{i}: valid id echoed")
end

# --- pc-cls-nonobject / pc-cls-array ----------------------------------

["42", 42, "s", true, nil].each do |scalar|
  o = cls(scalar)
  assert_equal(Invalid, o.class, "pc-cls-nonobject: scalar frame invalid")
  assert_equal(-32_600, o.code, "pc-cls-nonobject: -32600")
  refute(o.reply.key?("id"), "pc-cls-nonobject: no id member")
end

batch = cls([{ "jsonrpc" => "2.0", "id" => 1, "method" => "ping" },
             { "jsonrpc" => "2.0", "method" => "notifications/initialized" }])
assert_equal(Invalid, batch.class, "pc-cls-array: batch is invalid")
assert_equal(-32_600, batch.code, "pc-cls-array: -32600")
refute(batch.reply.key?("id"), "pc-cls-array: no id member")

# --- pc-cls-version ----------------------------------------------------

o = cls({ "jsonrpc" => "1.0", "id" => 1, "method" => "ping" })
assert_equal(Invalid, o.class, "pc-cls-version: wrong version invalid")
assert_equal(-32_600, o.code, "pc-cls-version: -32600")
assert_equal(1, o.reply["id"], "pc-cls-version: readable id echoed")

o = cls({ "id" => 1, "method" => "ping" })
assert_equal(Invalid, o.class, "missing jsonrpc member invalid")
assert_equal(-32_600, o.code, "missing jsonrpc: -32600")
assert_equal(1, o.reply["id"], "missing jsonrpc: id echoed")

# A response-shaped frame with a bad/absent jsonrpc stays silent (D-2).
o = cls({ "jsonrpc" => "9.9", "id" => 9, "result" => {} })
assert_equal(InboundResponse, o.class, "response shape beats version check")
o = cls({ "id" => 9, "result" => {} })
assert_equal(InboundResponse, o.class, "no jsonrpc on response shape stays response")

# --- pc-cls-method-type ------------------------------------------------

[
  { "jsonrpc" => "2.0", "id" => 1, "method" => 42 },
  { "jsonrpc" => "2.0", "id" => 1, "method" => nil },
  { "jsonrpc" => "2.0", "id" => 1, "method" => ["ping"] },
  { "jsonrpc" => "2.0", "id" => 1 },
  { "jsonrpc" => "2.0", "id" => 1, "x" => true },
  {}
].each_with_index do |frame, i|
  o = cls(frame)
  assert_equal(Invalid, o.class, "pc-cls-method-type #{i}: invalid")
  assert_equal(-32_600, o.code, "pc-cls-method-type #{i}: -32600")
end
assert_equal(1, cls({ "jsonrpc" => "2.0", "id" => 1, "method" => 42 }).reply["id"],
             "pc-cls-method-type: readable id echoed")
refute(cls({}).reply.key?("id"), "pc-err-invalid: no id member on empty frame")

# --- pc-cls-rpc-prefix ---------------------------------------------------

[
  { "jsonrpc" => "2.0", "id" => 1, "method" => "rpc.discover" },
  { "jsonrpc" => "2.0", "method" => "rpc.internal" },
  { "jsonrpc" => "2.0", "id" => "x", "method" => "rpc." }
].each_with_index do |frame, i|
  o = cls(frame)
  assert_equal(Invalid, o.class, "pc-cls-rpc-prefix #{i}: reserved prefix invalid")
  assert_equal(-32_600, o.code, "pc-cls-rpc-prefix #{i}: -32600")
end
assert_equal(1, cls({ "jsonrpc" => "2.0", "id" => 1, "method" => "rpc.discover" }).reply["id"],
             "pc-cls-rpc-prefix: id echoed")
refute(cls({ "jsonrpc" => "2.0", "method" => "rpc.x" }).reply.key?("id"),
       "pc-cls-rpc-prefix: id-less invalid carries no id")

# --- pc-cls-id-float / pc-cls-id-null / id type matrix -------------------

[
  { "jsonrpc" => "2.0", "id" => 1.5, "method" => "ping" },
  { "jsonrpc" => "2.0", "id" => 1.0, "method" => "ping" },
  { "jsonrpc" => "2.0", "id" => nil, "method" => "ping" },
  { "jsonrpc" => "2.0", "id" => true, "method" => "ping" },
  { "jsonrpc" => "2.0", "id" => [1], "method" => "ping" },
  { "jsonrpc" => "2.0", "id" => { "bad" => "id" }, "method" => "ping" }
].each_with_index do |frame, i|
  o = cls(frame)
  assert_equal(Invalid, o.class, "pc-cls-id-#{i}: invalid id type rejected")
  assert_equal(-32_600, o.code, "pc-cls-id-#{i}: -32600")
  refute(o.reply.key?("id"), "pc-cls-id-#{i}: invalid id is never echoed (D-1)")
end

# --- pc-id-echo / pc-id-format / pc-id-magnitude ------------------------

[0, -3, "", "req-0", "日本語-ok", 9_007_199_254_740_993,
 123_456_789_012_345_678_901_234_567_890].each do |id|
  wire = Env.reply_json(Env.result_envelope(id, {}))
  back = Codec.decode(wire)
  assert_equal(id, back["id"], "pc-id-echo: #{id.inspect} echoed verbatim")
end
assert_equal('{"jsonrpc":"2.0","id":9007199254740993,"result":{}}',
             Env.reply_json(Env.result_envelope(9_007_199_254_740_993, {})),
             "pc-id-magnitude: 2^53+1 id is byte-exact on the wire")

r = cls({ "jsonrpc" => "2.0", "id" => "日本語-ok", "method" => "ping" })
assert_equal(Request, r.class, "pc-id-format: arbitrary string id is a request")
assert_equal("日本語-ok", r.id, "string id preserved")

# --- pc-params-object / pc-params-meta -----------------------------------

[-> { cls({ "jsonrpc" => "2.0", "id" => 2, "method" => "tools/call", "params" => [1, 2] }) },
 -> { cls({ "jsonrpc" => "2.0", "id" => 2, "method" => "tools/call", "params" => "x" }) },
 -> { cls({ "jsonrpc" => "2.0", "id" => 2, "method" => "tools/call", "params" => 42 }) },
 -> { cls({ "jsonrpc" => "2.0", "id" => 2, "method" => "tools/call", "params" => true }) }
].each_with_index do |mk, i|
  o = mk.call
  assert_equal(Invalid, o.class, "pc-params-object #{i}: non-object params invalid")
  assert_equal(-32_602, o.code, "pc-params-object #{i}: -32602")
  assert_equal(2, o.reply["id"], "pc-params-object #{i}: id echoed")
end

# params:null is treated as absent.
r = cls({ "jsonrpc" => "2.0", "id" => 2, "method" => "tools/call", "params" => nil })
assert_equal(Request, r.class, "pc-params-object: params null is absent")
assert_equal(nil, r.params, "params null normalizes to absent")

# A no-id frame with non-object params is an invalid message (-32600
# family — it was never a well-formed notification).
o = cls({ "jsonrpc" => "2.0", "method" => "notifications/initialized", "params" => [1] })
assert_equal(Invalid, o.class, "notification-shaped bad params is invalid")
assert_equal(-32_600, o.code, "notification-shaped bad params: -32600")
refute(o.reply.key?("id"), "notification-shaped bad params: no id member")

# _meta passes through uninterpreted (pc-params-meta).
r = cls({ "jsonrpc" => "2.0", "id" => 3, "method" => "tools/list",
          "params" => { "_meta" => { "progressToken" => "t1" } } })
assert_equal(Request, r.class, "pc-params-meta: request")
assert_equal({ "_meta" => { "progressToken" => "t1" } }, r.params, "_meta passed through")

# --- pc-cls-extension -----------------------------------------------------

r = cls({ "jsonrpc" => "2.0", "id" => 1, "method" => "ping", "x-custom" => true })
assert_equal(Request, r.class, "pc-cls-extension: unknown members tolerated")

# --- process: decode + classify ------------------------------------------

o = Env.process("{not json")
assert_equal(Invalid, o.class, "pc-err-parse: malformed JSON is invalid")
assert_equal(-32_700, o.code, "pc-err-parse: -32700")
refute(o.reply.key?("id"), "pc-err-parse: no id member (D-1)")

o = Env.process('{"jsonrpc":"2.0","id":1,"method":"ping"}')
assert_equal(Request, o.class, "process decodes and classifies")
o = Env.process("[1,2]")
assert_equal(Invalid, o.class, "process: array frame invalid")
o = Env.process('{"jsonrpc":"2.0","id":9,"error":{"code":-32601,"message":"m"}}')
assert_equal(InboundResponse, o.class, "process: response shape")
o = Env.process('{"jsonrpc":"1.0","method":"notifications/initialized"}')
assert_equal(Invalid, o.class, "pc-sil-notify-invalid: failed envelope is invalid")
assert_equal(-32_600, o.code, "pc-sil-notify-invalid: -32600")
refute(o.reply.key?("id"), "pc-sil-notify-invalid: no id member")

# --- Error envelope builders (§4/§5, pc-rsp-shape) -----------------------

pe = Env.parse_error
assert_equal({ "jsonrpc" => "2.0", "error" => { "code" => -32_700, "message" => "Parse error" } },
             pe, "parse error envelope shape")
refute(pe.key?("id"), "parse error has no id member")

iv = Env.invalid_request
refute(iv.key?("id"), "id-less invalid_request omits the member")
iv2 = Env.invalid_request(id: "req-1")
assert_equal("req-1", iv2["id"], "invalid_request echoes id")

mnf = Env.method_not_found(4)
assert_equal({ "jsonrpc" => "2.0", "id" => 4,
               "error" => { "code" => -32_601, "message" => "Method not found" } },
             mnf, "method_not_found shape")

ip = Env.invalid_params(8)
assert_equal(-32_602, ip["error"]["code"], "invalid_params code")
assert_equal("Invalid params", ip["error"]["message"], "invalid_params message")
ipd = Env.invalid_params(8, data: { "field" => "params" })
assert_equal({ "field" => "params" }, ipd["error"]["data"], "optional data carried")

ie = Env.internal_error(9)
assert_equal(-32_603, ie["error"]["code"], "internal_error code")
assert_equal("Internal error", ie["error"]["message"],
             "internal_error message is fixed, never exception text")

res = Env.result_envelope(7, {})
assert_equal({ "jsonrpc" => "2.0", "id" => 7, "result" => {} }, res,
             "pc-rsp-shape: result envelope has exactly result")

# Every built envelope is valid outbound JSON and never carries both
# result and error.
[Env.parse_error, Env.invalid_request, Env.invalid_request(id: 1),
 Env.method_not_found("x"), Env.invalid_params(2, data: { "a" => [1, { "b" => nil }] }),
 Env.internal_error(9), Env.result_envelope("s", { "k" => "v" })].each_with_index do |env, i|
  wire = Env.reply_json(env)
  back = Codec.decode(wire)
  refute(back.key?("result") && back.key?("error"), "envelope #{i}: never both result+error")
  assert_equal("2.0", back["jsonrpc"], "envelope #{i}: jsonrpc 2.0")
  if back.key?("id")
    assert(back["id"].is_a?(String) || back["id"].is_a?(Integer),
           "envelope #{i}: id is string/integer, never null")
  end
end

# Builder argument validation — programmer errors, not wire errors.
assert_raises(ArgumentError, "result id must be string/integer") do
  Env.result_envelope(1.5, {})
end
assert_raises(ArgumentError, "result must be an object") do
  Env.result_envelope(1, [1, 2])
end
assert_raises(ArgumentError, "result must be an object, not nil") do
  Env.result_envelope(1, nil)
end
assert_raises(ArgumentError, "error code must be an integer") do
  Env.error_envelope("x")
end
assert_raises(ArgumentError, "error id must be string/integer") do
  Env.error_envelope(-32_600, id: 1.5)
end
assert_raises(ArgumentError, "explicit message must be a String") do
  Env.error_envelope(-32_000, 42)
end
assert_raises(ArgumentError, "unknown code needs an explicit message") do
  Env.error_envelope(-32_099)
end
assert_equal("custom", Env.error_envelope(-32_099, "custom")["error"]["message"],
             "explicit message for an unlisted code")

# data that cannot become JSON fails at build time, never mid-write.
assert_raises(RubyMCP::Protocol::CodecError, "unencodable data rejected") do
  Env.invalid_params(1, data: { "k" => Object.new })
end
# ...and so does an unencodable result value (same early-fail rule).
assert_raises(RubyMCP::Protocol::CodecError, "unencodable result rejected") do
  Env.result_envelope(1, { "k" => Float::NAN })
end

# Boundary: the guarantee is about the BUILT envelope — a result that
# passes the standalone check but overflows once wrapped (the envelope
# adds one container level, the error object adds another) fails at
# build, never inside reply_json.
deep = nil
100.times { deep = { "k" => deep } }
assert_raises(RubyMCP::Protocol::CodecError, "boundary-depth result fails at build") do
  Env.result_envelope(1, deep)
end
assert_raises(RubyMCP::Protocol::CodecError, "boundary-depth data fails at build") do
  Env.invalid_params(1, data: deep)
end
deep_ok = nil
99.times { deep_ok = { "k" => deep_ok } }
Env.reply_json(Env.result_envelope(1, deep_ok)) # envelope depth 100: encodable

# Same boundary on the value-count side: standalone fits the bound,
# the wrapped envelope does not.
wide = { "k" => Array.new(999_997) }
assert_raises(RubyMCP::Protocol::CodecError, "boundary-count result fails at build") do
  Env.result_envelope(1, wide)
end

# The eager check covers the built envelope, not the standalone value:
# a result/data at the wire depth bound fits alone but overflows under
# the envelope's extra levels, and must fail at build.
deep = 0
100.times { deep = { "x" => deep } }         # standalone depth 100 — at the bound
Codec.encode(deep)                          # standalone is within bounds
assert_raises(RubyMCP::Protocol::CodecError, "boundary-depth result rejected") do
  Env.result_envelope(1, deep)              # envelope adds levels → over bound
end
assert_raises(RubyMCP::Protocol::CodecError, "boundary-depth data rejected") do
  Env.invalid_params(1, data: deep)         # envelope+error add levels → over bound
end

# params is a frozen top-level copy — a consumer cannot mutate the
# decoded frame's members through the outcome.
src_params = { "_meta" => { "t" => 1 } }
r = Env.classify({ "jsonrpc" => "2.0", "id" => 1, "method" => "m",
                   "params" => src_params })
assert(r.params.frozen?, "request params copy is frozen")
assert_raises(FrozenError, "mutating request params fails") { r.params["x"] = 1 }
refute(src_params.frozen?, "caller frame params untouched")
n = Env.classify({ "jsonrpc" => "2.0", "method" => "m",
                   "params" => src_params })
assert(n.params.frozen?, "notification params copy is frozen")

# --- Invalid outcome carries its reply; silence is a class -------------

inv = cls({ "jsonrpc" => "2.0", "id" => { "bad" => "id" }, "method" => "ping" })
assert_equal(Invalid, inv.class, "pc-rsp-unreadable-id: invalid")
assert_equal(-32_600, inv.code, "pc-rsp-unreadable-id: -32600")
refute(inv.reply.key?("id"), "pc-rsp-unreadable-id: NO id member, never null")
assert_equal("Invalid Request", inv.reply["error"]["message"], "fixed message")
assert_equal(-32_600, inv.reply["error"]["code"], "reply code matches outcome")

# Only Invalid carries a canned reply — Request replies come from M1-H
# dispatch, Notification/InboundResponse are silence.
refute(Request.new(id: 1, method_name: "m", params: nil).respond_to?(:reply),
       "request outcome has no canned reply")
refute(Notification.new(method_name: "m", params: nil).respond_to?(:reply),
       "notification outcome has no reply")
refute(InboundResponse.new(well_formed: true, id: 1, result: {}, error: nil)
         .respond_to?(:reply),
       "inbound response has no reply")

puts "envelope: PASS"
