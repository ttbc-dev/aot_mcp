# frozen_string_literal: true

# M0-E vertical slice (issue #6): the smallest real MCP server over stdio.
#
# One source, two runtimes: interpreted by CRuby 3.3.6 and compiled by the
# pinned Spinel build (docs/pins/toolchain.json). Explicitly NOT the public
# API — this is a validation artifact under experiments/.
#
# Composes the verified M0-B/C/D shapes:
#   - framing: M0-C bounded LF-delimited stdio (same bounds policy values)
#   - messages: M0-B classification (id shape, jsonrpc, method/result keys)
#   - dispatch: M0-D registry conventions (unknown tool -> -32602,
#     handler raise -> in-band isError result)
#
# Protocol surface (MCP 2025-11-25 only):
#   initialize                  -> result {protocolVersion, capabilities,
#                                          serverInfo}; duplicate -> -32600
#   notifications/initialized   -> silence (notification)
#   tools/list                  -> result {tools: [echo]}
#   tools/call                  -> result (echo) | -32602 | isError result
#   other request method        -> -32601
#   notification (any method)   -> silence
#   unparseable frame           -> -32700 id null
#   invalid request shape       -> -32600
#
# Documented decisions (spec leaves these open; see the results doc):
#   - No pre-initialize request gating: the spec calls early client
#     requests SHOULD NOT (not MUST NOT) and defines no error; the
#     ruby-sdk server serves regardless. The slice does the same.
#   - Batch: 2025-11-25 stdio carries individual messages only, so a JSON
#     array frame is an Invalid Request (-32600).
#   - tools/list ignores params: one tool exists, no pagination.
#   - initialize validates params.is_a?(Hash) + protocolVersion String;
#     other fields are tolerated (clientInfo/capabilities unused).
#   - A client-sent response (result/error, no method) is protocol noise
#     for a server that sent no requests: logged to stderr, no reply.
#
# Error policy on the wire:
#   -32700 Parse error   — non-JSON frame, invalid UTF-8, CR-terminated
#                          frame (LF-only framing; the CR is payload),
#                          over-nested JSON; id null (unreadable).
#   -32600 Invalid Request — non-object message, JSON array frame
#                          (batching is not part of 2025-11-25 stdio),
#                          wrong/absent jsonrpc, bad id shape, message
#                          with neither method nor result/error,
#                          over-size frame, duplicate initialize; id is
#                          echoed when a valid string|integer id was
#                          readable, else null.
#   -32601 Method not found — unknown request method; id echoed.
#   -32602 Invalid params — initialize params not a Hash / missing or
#                          non-String protocolVersion; tools/call params
#                          not a Hash / missing or non-String name;
#                          unregistered tool name; id echoed.
#   isError result       — the echo handler raised (schema-violating
#                          arguments); in-band per MCP tool semantics,
#                          matching the M0-D dispatch convention.
#
# Spinel constraints honored: literal-class rescue operands, no
# Set/Struct dispatch window, no metaprogramming, binary accumulation
# with explicit force_encoding, JSON.generate for all wire bytes (D01 —
# never Hash#inspect), program-supplied literal exception messages only.

require "json"

MAX_FRAME_BYTES = 1_048_576
READ_CHUNK = 4_096
PROTOCOL_VERSION = "2025-11-25"
SERVER_NAME = "ruby-mcp-m0e-slice"
SERVER_VERSION = "0.0.0"

PARSE_ERROR = -32_700
INVALID_REQUEST = -32_600
METHOD_NOT_FOUND = -32_601
INVALID_PARAMS = -32_602

# --- Tool registry (M0-D shape) -------------------------------------------

def deep_copy(value)
  JSON.parse(JSON.generate(value))
end

# Registry mutation guards: the M0-D registry contract shape (seal-then-
# immutable registration, unique tool names — verified on both runtimes
# by the M0-D battery). In this slice registration is a load-time
# single-shot, so neither error is reachable over the wire; they are kept
# intentionally as the API-surface shape future consumer tools rely on.
class RegistrySealedError < StandardError
end

class DuplicateToolError < StandardError
end

class Registry
  def initialize
    @tools = []
    @sealed = false
  end

  def register(name, description, input_schema, handler)
    raise RegistrySealedError, "registry is sealed" if @sealed
    unless find_tool(name).nil?
      raise DuplicateToolError, "duplicate tool name: #{name}"
    end

    @tools << {"name" => name, "description" => description,
               "schema" => deep_copy(input_schema), "handler" => handler}
    nil
  end

  def seal!
    @sealed = true
    nil
  end

  def find_tool(name)
    @tools.each { |t| return t if t["name"] == name }
    nil
  end

  def list
    @tools.map do |t|
      {"name" => t["name"], "description" => t["description"],
       "inputSchema" => deep_copy(t["schema"])}
    end
  end

  # Dispatch-layer contract (M0-D): nil on unknown name (the protocol
  # layer owns the -32602), {"ok"=>result} on success, {"error"=>message}
  # when the handler raised.
  def call(name, arguments)
    tool = find_tool(name)
    return nil if tool.nil?

    begin
      {"ok" => true, "result" => tool["handler"].call(arguments)}
    rescue StandardError => e
      {"ok" => false, "error" => e.message}
    end
  end
end

class EchoTool
  def call(arguments)
    raise ArgumentError, "echo expects an object" unless arguments.is_a?(Hash)
    raise ArgumentError, "echo expects string text" unless arguments["text"].is_a?(String)

    {"content" => [{"type" => "text", "text" => "echo:#{arguments["text"]}"}],
     "isError" => false}
  end
end

REGISTRY = Registry.new
REGISTRY.register("echo", "Echo the text argument back",
                  {"type" => "object",
                   "properties" => {"text" => {"type" => "string"}},
                   "required" => ["text"], "additionalProperties" => false},
                  EchoTool.new)
REGISTRY.seal!

# --- Message classification (M0-B shape) -----------------------------------

# Shape of the parsed "id" member: distinguishes absent from present-null.
def id_shape(msg)
  return "absent" unless msg.key?("id")

  v = msg["id"]
  if v.nil?
    "null"
  elsif v.is_a?(Integer)
    "integer"
  elsif v.is_a?(String)
    "string"
  else
    "other"
  end
end

# --- Response emitters -----------------------------------------------------

def reply_frame(frame)
  $stdout.write(JSON.generate(frame))
  $stdout.write("\n")
  $stdout.flush
end

def error_response(id, code, message)
  reply_frame({"jsonrpc" => "2.0", "id" => id,
               "error" => {"code" => code, "message" => message}})
end

def result_response(id, result)
  reply_frame({"jsonrpc" => "2.0", "id" => id, "result" => result})
end

# id echo rule: a string|integer id is readable and echoed; anything else
# (absent, null, float, bool, array, object) is not a usable id -> null.
def readable_id(msg)
  shape = id_shape(msg)
  return msg["id"] if shape == "integer" || shape == "string"

  nil
end

# --- Request dispatch --------------------------------------------------------

$initialized = false

def handle_initialize(id, params)
  if $initialized
    error_response(id, INVALID_REQUEST, "Invalid Request: Server already initialized")
    return
  end
  unless params.is_a?(Hash)
    error_response(id, INVALID_PARAMS, "Invalid params: initialize params must be an object")
    return
  end
  unless params["protocolVersion"].is_a?(String)
    error_response(id, INVALID_PARAMS, "Invalid params: protocolVersion must be a string")
    return
  end

  $initialized = true
  # Version negotiation: the slice supports exactly 2025-11-25, so the
  # response always carries it — the spec mandates echoing the requested
  # version when supported and answering with a supported one otherwise.
  result_response(id,
                  {"protocolVersion" => PROTOCOL_VERSION,
                   "capabilities" => {"tools" => {}},
                   "serverInfo" => {"name" => SERVER_NAME, "version" => SERVER_VERSION}})
end

def handle_tools_list(id)
  result_response(id, {"tools" => REGISTRY.list})
end

def handle_tools_call(id, params)
  unless params.is_a?(Hash)
    error_response(id, INVALID_PARAMS, "Invalid params: tools/call params must be an object")
    return
  end
  name = params["name"]
  unless name.is_a?(String)
    error_response(id, INVALID_PARAMS, "Invalid params: tools/call name must be a string")
    return
  end
  arguments = params.key?("arguments") ? params["arguments"] : {}
  outcome = REGISTRY.call(name, arguments)
  if outcome.nil?
    error_response(id, INVALID_PARAMS, "Invalid params: unknown tool: #{name}")
  elsif outcome["ok"]
    result_response(id, outcome["result"])
  else
    # Handler raise -> in-band isError result (M0-D convention, matching
    # the official SDKs' tool-error semantics).
    result_response(id,
                    {"content" => [{"type" => "text", "text" => outcome["error"]}],
                     "isError" => true})
  end
end

def handle_request(id, method, params)
  if method == "initialize"
    handle_initialize(id, params)
  elsif method == "tools/list"
    handle_tools_list(id)
  elsif method == "tools/call"
    handle_tools_call(id, params)
  else
    error_response(id, METHOD_NOT_FOUND, "Method not found")
  end
end

def handle_notification(method)
  # notifications/initialized completes the 2025-11-25 handshake; every
  # notification is silent regardless — the receiver MUST NOT respond.
  $stderr.puts("notification: #{method}") if method != "notifications/initialized"
end

# --- Message handling --------------------------------------------------------

def handle_message(msg)
  unless msg.is_a?(Hash)
    error_response(nil, INVALID_REQUEST, "Invalid Request")
    return
  end
  unless msg["jsonrpc"] == "2.0"
    error_response(readable_id(msg), INVALID_REQUEST, "Invalid Request")
    return
  end

  if msg.key?("method")
    shape = id_shape(msg)
    if shape == "absent"
      handle_notification(msg["method"])
    elsif shape == "integer" || shape == "string"
      handle_request(msg["id"], msg["method"], msg["params"])
    else
      error_response(nil, INVALID_REQUEST, "Invalid Request")
    end
  elsif msg.key?("result") || msg.key?("error")
    # A client-sent response: the slice sent no requests, so this is
    # protocol noise. Responses cannot be answered — log and stay silent.
    $stderr.puts("ignored client response")
  else
    error_response(readable_id(msg), INVALID_REQUEST, "Invalid Request")
  end
end

def handle_line(line)
  return if line.empty?

  # Strict LF framing (M0-C policy): a trailing CR is frame payload, so a
  # CR-terminated frame is unparseable by contract.
  if line.end_with?("\r")
    error_response(nil, PARSE_ERROR, "Parse error")
    return
  end
  line.force_encoding(Encoding::UTF_8)
  unless line.valid_encoding?
    error_response(nil, PARSE_ERROR, "Parse error")
    return
  end
  begin
    msg = JSON.parse(line)
  rescue JSON::ParserError, JSON::NestingError
    error_response(nil, PARSE_ERROR, "Parse error")
    return
  end
  handle_message(msg)
end

# --- Serve loop (M0-C accumulation shape) ------------------------------------

$stderr.puts("mcp-slice-server ready")
$stderr.flush

buf = +"".b
discarding = false
begin
  loop do
    buf << $stdin.readpartial(READ_CHUNK)
    loop do
      nl = buf.index("\n")
      if discarding
        if nl
          buf = buf.slice(nl + 1, buf.bytesize - nl - 1) || +"".b
          discarding = false
        else
          buf.clear
          break
        end
      elsif nl
        line = buf.slice(0, nl)
        buf = buf.slice(nl + 1, buf.bytesize - nl - 1) || +"".b
        if line.bytesize > MAX_FRAME_BYTES
          error_response(nil, INVALID_REQUEST, "Invalid Request: frame too large")
        else
          handle_line(line)
        end
      elsif buf.bytesize > MAX_FRAME_BYTES
        error_response(nil, INVALID_REQUEST, "Invalid Request: frame too large")
        discarding = true
        buf.clear
      else
        break
      end
    end
  end
rescue EOFError
  # Clean shutdown (2025-11-25 stdio lifecycle): the unterminated tail is
  # discarded — stdout carries only valid MCP messages, so no summary
  # frame is emitted (unlike the M0-C probe).
  $stderr.puts("eof")
  $stderr.flush
end
