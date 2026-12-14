# frozen_string_literal: true

# Probe: explicit protocol message structures and request-id shape rules
# (M0-B, issue #3). Message types are plain classes — static fields, no
# dynamic construction — exercising the MCP 2025-11-25 base-protocol
# shape on top of the JSON layer:
#
#   Request      jsonrpc "2.0", id (string|integer, non-null), method,
#                optional params
#   Notification jsonrpc "2.0", method, optional params — MUST NOT carry id
#   ResultResp   jsonrpc "2.0", same id (string|integer), result
#                (may be null)
#   ErrorResp    jsonrpc "2.0", id (string|integer; null allowed when
#                the request was unparseable), error {code: integer,
#                message, data?}
#
# Deterministic output; compared against probes/messages_probe.out by
# tools/check.rb (CRuby) and `make native-probes` (Spinel). No
# metaprogramming.

require "json"

ABSENT = Object.new

def show(label, value)
  puts "#{label}: #{value}"
end

class ErrorObject
  attr_reader :code, :message, :data

  def initialize(code, message, data = ABSENT)
    @code = code
    @message = message
    @data = data
  end

  def to_h
    h = {"code" => @code, "message" => @message}
    h["data"] = @data unless @data.equal?(ABSENT)
    h
  end
end

class Request
  attr_reader :id, :method_name, :params

  def initialize(id, method_name, params = ABSENT)
    @id = id
    @method_name = method_name
    @params = params
  end

  def to_h
    h = {"jsonrpc" => "2.0", "id" => @id, "method" => @method_name}
    h["params"] = @params unless @params.equal?(ABSENT)
    h
  end

  def wire
    JSON.generate(to_h)
  end
end

class Notification
  def initialize(method_name, params = ABSENT)
    @method_name = method_name
    @params = params
  end

  def to_h
    h = {"jsonrpc" => "2.0", "method" => @method_name}
    h["params"] = @params unless @params.equal?(ABSENT)
    h
  end

  def wire
    JSON.generate(to_h)
  end
end

class ResultResponse
  def initialize(id, result)
    @id = id
    @result = result
  end

  def to_h
    {"jsonrpc" => "2.0", "id" => @id, "result" => @result}
  end

  def wire
    JSON.generate(to_h)
  end
end

class ErrorResponse
  def initialize(id, error_object)
    @id = id
    @error_object = error_object
  end

  def to_h
    {"jsonrpc" => "2.0", "id" => @id, "error" => @error_object.to_h}
  end

  def wire
    JSON.generate(to_h)
  end
end

# Shape of the parsed "id" member — the field the 2025-11-25 rules hang
# on. Distinguishes present-null from absent; both are invalid for a
# request but mean different things.
def id_shape(msg)
  return "absent" unless msg.key?("id")

  v = msg["id"]
  if v.nil?
    "null"
  elsif v.is_a?(Integer)
    "integer"
  elsif v.is_a?(String)
    "string"
  elsif v.is_a?(Float)
    "float"
  elsif v.equal?(true) || v.equal?(false)
    "boolean"
  elsif v.is_a?(Array)
    "array"
  else
    "other"
  end
end

# Message classification per MCP 2025-11-25: requests carry a non-null
# string|integer id, notifications carry no id, responses carry result
# or error plus a valid id. Ordinary responses use the request's
# string|integer id; an error response to an unparseable request may
# carry null. Anything else is invalid.
def classify(msg)
  return "invalid:not-object" unless msg.is_a?(Hash)
  return "invalid:bad-jsonrpc" unless msg["jsonrpc"] == "2.0"

  if msg.key?("method")
    shape = id_shape(msg)
    if shape == "absent"
      "notification"
    elsif shape == "integer" || shape == "string"
      "request"
    else
      "invalid:bad-id"
    end
  elsif msg.key?("result") || msg.key?("error")
    shape = id_shape(msg)
    if shape == "integer" || shape == "string" ||
       (shape == "null" && msg.key?("error"))
      "response"
    else
      "invalid:bad-id"
    end
  else
    "invalid:unknown"
  end
end

def classify_wire(label, wire)
  show label, classify(JSON.parse(wire))
end

# --- Explicit structures → wire -----------------------------------------

show "wire_request_int", Request.new(7, "tools/call", {"name" => "x"}).wire
show "wire_request_str", Request.new("req-01", "ping").wire
show "wire_request_2pow53_p1_id", Request.new(9_007_199_254_740_993, "ping").wire
show "wire_notification", Notification.new("notifications/initialized").wire
show "wire_result", ResultResponse.new(7, {"ok" => true}).wire
show "wire_result_null", ResultResponse.new(7, nil).wire
show "wire_error", ErrorResponse.new(7, ErrorObject.new(-32_601, "Method not found")).wire
show "wire_error_data", ErrorResponse.new(7, ErrorObject.new(-32_602, "Invalid params", {"field" => "name"})).wire
show "wire_error_null_id", ErrorResponse.new(nil, ErrorObject.new(-32_700, "Parse error")).wire

# --- Id shape per parsed message ------------------------------------------

def shape_wire(label, wire)
  show label, id_shape(JSON.parse(wire))
end

shape_wire "id_int", '{"jsonrpc":"2.0","id":7,"method":"m"}'
shape_wire "id_str", '{"jsonrpc":"2.0","id":"a-b-c","method":"m"}'
shape_wire "id_2pow53_p1", '{"jsonrpc":"2.0","id":9007199254740993,"method":"m"}'
shape_wire "id_null", '{"jsonrpc":"2.0","id":null,"method":"m"}'
shape_wire "id_absent", '{"jsonrpc":"2.0","method":"m"}'
shape_wire "id_float", '{"jsonrpc":"2.0","id":1.5,"method":"m"}'
shape_wire "id_bool", '{"jsonrpc":"2.0","id":true,"method":"m"}'
shape_wire "id_arr", '{"jsonrpc":"2.0","id":[],"method":"m"}'
shape_wire "id_obj", '{"jsonrpc":"2.0","id":{},"method":"m"}'
shape_wire "id_zero", '{"jsonrpc":"2.0","id":0,"method":"m"}'
shape_wire "id_neg", '{"jsonrpc":"2.0","id":-42,"method":"m"}'
shape_wire "id_empty_str", '{"jsonrpc":"2.0","id":"","method":"m"}'

# --- Classification --------------------------------------------------------

classify_wire "cls_request_int", '{"jsonrpc":"2.0","id":7,"method":"m"}'
classify_wire "cls_request_str", '{"jsonrpc":"2.0","id":"r1","method":"m"}'
classify_wire "cls_request_bigint", '{"jsonrpc":"2.0","id":18446744073709551616,"method":"m"}'
classify_wire "cls_id_null", '{"jsonrpc":"2.0","id":null,"method":"m"}'
classify_wire "cls_id_float", '{"jsonrpc":"2.0","id":1.5,"method":"m"}'
classify_wire "cls_id_bool", '{"jsonrpc":"2.0","id":true,"method":"m"}'
classify_wire "cls_id_arr", '{"jsonrpc":"2.0","id":[],"method":"m"}'
classify_wire "cls_id_obj", '{"jsonrpc":"2.0","id":{},"method":"m"}'
classify_wire "cls_notification", '{"jsonrpc":"2.0","method":"notifications/cancelled"}'
classify_wire "cls_response_result", '{"jsonrpc":"2.0","id":7,"result":{"ok":true}}'
classify_wire "cls_response_null_result", '{"jsonrpc":"2.0","id":7,"result":null}'
classify_wire "cls_response_error", '{"jsonrpc":"2.0","id":7,"error":{"code":-32600,"message":"Invalid Request"}}'
classify_wire "cls_response_str_id", '{"jsonrpc":"2.0","id":"r1","result":{"ok":true}}'
classify_wire "cls_result_absent_id", '{"jsonrpc":"2.0","result":{"ok":true}}'
classify_wire "cls_result_null_id", '{"jsonrpc":"2.0","id":null,"result":{"ok":true}}'
classify_wire "cls_result_float_id", '{"jsonrpc":"2.0","id":1.5,"result":{"ok":true}}'
classify_wire "cls_result_bool_id", '{"jsonrpc":"2.0","id":true,"result":{"ok":true}}'
classify_wire "cls_result_arr_id", '{"jsonrpc":"2.0","id":[],"result":{"ok":true}}'
classify_wire "cls_result_obj_id", '{"jsonrpc":"2.0","id":{},"result":{"ok":true}}'
classify_wire "cls_error_null_id", '{"jsonrpc":"2.0","id":null,"error":{"code":-32700,"message":"Parse error"}}'
classify_wire "cls_error_absent_id", '{"jsonrpc":"2.0","error":{"code":-32700,"message":"Parse error"}}'
classify_wire "cls_error_float_id", '{"jsonrpc":"2.0","id":1.5,"error":{"code":-32700,"message":"Parse error"}}'
classify_wire "cls_no_jsonrpc", '{"id":1,"method":"m"}'
classify_wire "cls_wrong_jsonrpc", '{"jsonrpc":"1.0","id":1,"method":"m"}'
classify_wire "cls_bare", '{"jsonrpc":"2.0"}'
classify_wire "cls_non_object", '42'

# --- params: null vs absent vs present --------------------------------------

p_absent = JSON.parse('{"jsonrpc":"2.0","id":1,"method":"m"}')
p_null = JSON.parse('{"jsonrpc":"2.0","id":1,"method":"m","params":null}')
p_empty = JSON.parse('{"jsonrpc":"2.0","id":1,"method":"m","params":{}}')
p_arr = JSON.parse('{"jsonrpc":"2.0","id":1,"method":"m","params":[1,2]}')
show "params_absent_present", p_absent.key?("params")
show "params_null_present", p_null.key?("params")
show "params_null_value", p_null["params"].inspect
show "params_empty_value", JSON.generate(p_empty["params"])
show "params_arr_class", p_arr["params"].class

# --- Error object fields -----------------------------------------------------

err = JSON.parse('{"code":-32603,"message":"Internal error","data":{"retry":false}}')
show "err_code_class", err["code"].class
show "err_data_value", err["data"]["retry"].inspect
# Byte parity goes through the wire form, never Hash#inspect — Spinel
# prints hash rockets as " => " where CRuby prints "=>" (recorded
# divergence D01, see compat_hash_inspect.rb).
show "err_data_wire", JSON.generate(err["data"])

# --- Round-trip: request in, response out -------------------------------------

rt_wire = Request.new(3, "tools/list").wire
rt_parsed = JSON.parse(rt_wire)
show "rt_request_wire", rt_wire
show "rt_request_class", classify(rt_parsed)
show "rt_request_rebuilt", Request.new(rt_parsed["id"], rt_parsed["method"]).wire == rt_wire
show "rt_response_wire", ResultResponse.new(rt_parsed["id"], {"tools" => []}).wire
