# frozen_string_literal: true

# M4-B public consumer API contract test (issue #68).
#
# Exercises only the documented v0.x public surface frozen by
# docs/api-reference.md and ADR 0006: AotMCP::Server, ToolRegistry
# errors/views, the fixed call(arguments) handler contract, the
# metadata/CallToolResult representations, public outcome classes and
# the supported lower-level building blocks. It deliberately avoids
# private methods, internal adapters and helper shapes so the same file
# proves ordinary CRuby consumption and pinned whole-program native
# compilation of a documented-API-only consumer.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"
require_relative "../support/public_api_tools/greet_tool"
require_relative "../support/public_api_tools/report_tool"
require_relative "../support/public_api_tools/fault_tool"
require_relative "../support/public_api_tools/payload_result_tool"

Server = AotMCP::Server
Registry = AotMCP::ToolRegistry
Dispatch = AotMCP::ToolDispatch
Stdio = AotMCP::Transport::Stdio
Lifecycle = AotMCP::Session::Lifecycle
Tracker = AotMCP::Session::RequestTracker
Codec = AotMCP::Protocol::JSONCodec
Envelope = AotMCP::Protocol::Envelope
Payload = AotMCP::Protocol::Payload
Boundary = AotMCP::Protocol::Boundary
Definition = AotMCP::Schema::Definition
Validator = AotMCP::Schema::Validator

SERVER_INFO = { "name" => "public-api-test", "version" => AotMCP::VERSION }.freeze
INSTRUCTIONS = "Public API contract test server".freeze

class ApiMemoryInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @bytes.force_encoding(Encoding::BINARY)
    @offset = 0
  end

  def readpartial(max_bytes)
    if @offset >= @bytes.bytesize
      raise EOFError, "end of input"
    end
    remaining = @bytes.bytesize - @offset
    size = remaining < max_bytes ? remaining : max_bytes
    chunk = @bytes.slice(@offset, size)
    @offset += size
    chunk
  end
end

class ApiFailingInput
  def readpartial(_max_bytes)
    raise IOError, "read failed"
  end
end

class ApiMemoryOutput
  attr_reader :writes, :write_attempts, :flushes
  attr_accessor :fail_on_write, :fail_on_flush

  def initialize
    @writes = []
    @write_attempts = 0
    @flushes = 0
    @fail_on_write = nil
    @fail_on_flush = nil
  end

  def write(data)
    @write_attempts += 1
    if @fail_on_write == @write_attempts
      raise IOError, "write failed"
    end
    @writes << String.new(data)
    data.bytesize
  end

  def flush
    @flushes += 1
    if @fail_on_flush == @flushes
      raise IOError, "flush failed"
    end
    nil
  end
end

class ApiBoundaryHandler < Boundary::Handler
  def invoke(name, arguments)
    if name == "echo"
      {
        "content" => [
          { "type" => "text", "text" => "api:#{arguments["text"]}" }
        ]
      }
    else
      raise Boundary::HandlerContractError, "missing fixture handler"
    end
  end
end

def api_frame(hash)
  JSON.generate(hash) + "\n"
end

def api_init_frame(id)
  api_frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => "2099-01-01",
      "capabilities" => {},
      "clientInfo" => { "name" => "public-api-test", "version" => "1.0" }
    }
  )
end

def api_ping_frame(id, params = :absent)
  hash = { "jsonrpc" => "2.0", "id" => id, "method" => "ping" }
  hash["params"] = params unless params == :absent
  api_frame(hash)
end

def api_list_frame(id, params = :absent)
  hash = { "jsonrpc" => "2.0", "id" => id, "method" => "tools/list" }
  hash["params"] = params unless params == :absent
  api_frame(hash)
end

def api_call_frame(id, name, arguments = :absent, extra = nil)
  params = { "name" => name }
  params["arguments"] = arguments unless arguments == :absent
  params["_meta"] = extra unless extra.nil?
  api_frame("jsonrpc" => "2.0", "id" => id, "method" => "tools/call", "params" => params)
end

def api_replies(output, label)
  out = []
  i = 0
  while i < output.writes.length
    write = output.writes[i]
    assert(write.bytesize > 1, "#{label}: write #{i} nonempty")
    assert_equal("\n", write.slice(write.bytesize - 1, 1), "#{label}: write #{i} ends with LF")
    assert_equal(write.bytesize - 1, write.index("\n"), "#{label}: write #{i} has one trailing LF")
    out << JSON.parse(write)
    i += 1
  end
  out
end

def api_result(reply, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(id, reply["id"], "#{label}: exact id")
  assert_equal(false, reply.key?("error"), "#{label}: no error member")
  assert_equal(true, reply.key?("result"), "#{label}: result member")
  reply["result"]
end

def api_error(reply, code, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(code, reply["error"]["code"], "#{label}: error code")
  assert_equal(false, reply.key?("result"), "#{label}: no result member")
  assert_equal(false, reply["error"].key?("data"), "#{label}: no error data")
  if id == :omitted
    assert_equal(false, reply.key?("id"), "#{label}: id member omitted")
  else
    assert_equal(id, reply["id"], "#{label}: exact id")
  end
  reply["error"]
end

def api_declaration(name)
  {
    "name" => name,
    "description" => "Mutable declaration fixture",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    },
    "annotations" => { "title" => "Mutable tool", "readOnlyHint" => true }
  }
end

class ApiPlainHandler
  def call(arguments)
    { "content" => [{ "type" => "text", "text" => "plain:#{arguments["text"]}" }] }
  end
end

class ApiPrivateHandler
  def call(_arguments)
    { "content" => [] }
  end
  private :call
end

class ApiWrongArityHandler
  def call(_first, _second, _third)
    { "content" => [] }
  end
end

class ApiContextHandler
  def call(arguments, context)
    {
      "content" => [
        { "type" => "text", "text" => "context:#{context.request_id}:#{arguments["text"]}" }
      ]
    }
  end
end

class ApiKeywordHandler
  def call(flag:)
    flag
  end
end

# --- documented constants and error classes ----------------------------

assert_equal(String, AotMCP::VERSION.class, "VERSION is a String")
assert(AotMCP::VERSION.match?(/\A\d+\.\d+\.\d+\z/), "VERSION is x.y.z")
assert_equal(256, Registry::MAX_TOOLS, "ToolRegistry::MAX_TOOLS is documented")
assert_equal(1_048_576, Registry::MAX_LIST_BYTES, "ToolRegistry::MAX_LIST_BYTES is documented")
assert_equal(1_048_576, Stdio::MAX_FRAME_BYTES, "Transport::Stdio::MAX_FRAME_BYTES is documented")
assert_equal(8_388_608, Stdio::MAX_OUTPUT_BYTES, "Transport::Stdio::MAX_OUTPUT_BYTES is documented")
assert_equal("2025-11-25", Payload::PROTOCOL_VERSION, "Payload::PROTOCOL_VERSION is documented")

# --- ToolRegistry public surface --------------------------------------

registry = Registry.new
assert_equal(false, registry.sealed?, "new registry is unsealed")
assert_equal([], registry.names, "new registry has no names")
assert_equal(0, registry.size, "new registry size is zero")
assert_equal([], registry.list, "new registry list is empty")
assert_equal({ "tools" => [] }, registry.list_result.to_h,
             "empty registry list_result is the single-page empty tools/list result")
assert_equal(nil, registry.lookup("missing"), "lookup miss is nil")

mutable_declaration = api_declaration("mutable")
plain = ApiPlainHandler.new
assert_equal(nil, registry.register(mutable_declaration, plain),
             "valid declaration and plain call(arguments) handler register")
mutable_declaration["inputSchema"]["properties"]["text"]["type"] = "integer"
mutable_declaration["annotations"]["readOnlyHint"] = false

metadata = registry.lookup("mutable")
assert_equal(true, metadata.equal?(registry.list[0]),
             "lookup returns the canonical list entry")
assert_equal("string", metadata.input_schema["properties"]["text"]["type"],
             "caller mutation after registration cannot change owned schema")
assert_equal(true, metadata.to_h["annotations"]["readOnlyHint"],
             "caller mutation after registration cannot change owned annotations")
assert_equal(true, registry.list.frozen?, "registry list is frozen")
assert_equal(true, metadata.frozen?, "registry metadata is frozen")
assert_equal(true, metadata.input_schema.frozen?, "owned schema is frozen")
assert_equal(["mutable"], registry.names, "names reflect canonical registration order")
assert_equal(1, registry.size, "size counts registered tools")

assert_raises(Registry::DuplicateNameError, "duplicate tool name rejected") do
  registry.register(api_declaration("mutable"), ApiPlainHandler.new)
end
assert_raises(Registry::InvalidDeclarationError, "invalid declaration rejected") do
  registry.register({ "name" => "bad", "inputSchema" => { "type" => "string" } },
                    ApiPlainHandler.new)
end
assert_raises(Registry::UnsupportedDeclarationError, "unsupported declaration rejected") do
  registry.register(
    {
      "name" => "unsupported",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "text" => { "type" => "string", "pattern" => "^a$" } }
      }
    },
    ApiPlainHandler.new
  )
end
assert_raises(Registry::InvalidHandlerError, "nil handler rejected") do
  registry.register(api_declaration("nil-handler"), nil)
end
assert_raises(Registry::InvalidHandlerError, "handler without public call rejected") do
  registry.register(api_declaration("private-handler"), ApiPrivateHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "three-positional-argument handler rejected") do
  registry.register(api_declaration("wrong-arity"), ApiWrongArityHandler.new)
end
assert_raises(Registry::InvalidHandlerError, "required-keyword handler rejected") do
  registry.register(api_declaration("keyword-only"), ApiKeywordHandler.new)
end
assert_equal(["mutable"], registry.names,
             "failed registrations leave registry names unchanged")
assert_equal(1, registry.size, "failed registrations leave registry size unchanged")

context_registry = Registry.new
assert_equal(nil, context_registry.register(api_declaration("contextual"), ApiContextHandler.new),
             "exact two-positional context-aware handler registers additively")
assert_equal(["contextual"], context_registry.names,
             "context-aware handler registration is additive")

assert_equal(nil, registry.seal, "first seal returns nil")
assert_equal(nil, registry.seal, "repeated seal is harmless")
assert_equal(true, registry.sealed?, "sealed? is true after seal")
assert_raises(Registry::SealedError, "post-seal registration rejected") do
  registry.register(api_declaration("after-seal"), ApiPlainHandler.new)
end
assert_equal(["mutable"], registry.names, "post-seal rejection leaves registry unchanged")

# --- Server startup, registration and seal ----------------------------

assert_raises(ArgumentError, "Server rejects invalid server_info eagerly") do
  Server.new(server_info: { "name" => "missing-version" })
end
assert_raises(ArgumentError, "Server rejects non-string instructions eagerly") do
  Server.new(server_info: SERVER_INFO, instructions: 5)
end

greet = PublicGreetTool.new
report = PublicReportTool.new
fault = PublicFaultTool.new
payload_tool = PublicPayloadResultTool.new

server = Server.new(server_info: SERVER_INFO, instructions: INSTRUCTIONS)
assert_equal(false, server.sealed?, "new server is unsealed")
assert_raises(ArgumentError, "serve_stdio requires a sealed registry") do
  server.serve_stdio(input: ApiMemoryInput.new(""), output: ApiMemoryOutput.new)
end

server.register(PublicGreetTool::METADATA, greet)
server.register(PublicReportTool::METADATA, report)
server.register(PublicFaultTool::METADATA, fault)
server.register(PublicPayloadResultTool::METADATA, payload_tool)

assert_raises(Registry::DuplicateNameError, "Server duplicate registration rejected") do
  server.register(PublicGreetTool::METADATA, PublicGreetTool.new)
end
assert_raises(Registry::InvalidDeclarationError, "Server invalid declaration rejected") do
  server.register({ "name" => "bad", "inputSchema" => { "type" => "string" } },
                  ApiPlainHandler.new)
end
assert_raises(Registry::UnsupportedDeclarationError, "Server unsupported declaration rejected") do
  server.register(
    {
      "name" => "unsupported",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "text" => { "type" => "string", "pattern" => "^a$" } }
      }
    },
    ApiPlainHandler.new
  )
end
assert_raises(Registry::InvalidHandlerError, "Server invalid handler rejected") do
  server.register(api_declaration("bad-handler"), ApiPrivateHandler.new)
end

server.seal
server.seal
assert_equal(true, server.sealed?, "Server seal is idempotent")
assert_raises(Registry::SealedError, "Server post-seal registration rejected") do
  server.register(api_declaration("late"), ApiPlainHandler.new)
end

# --- documented consumer session over Server#serve_stdio --------------

session_input = api_init_frame("init-1") +
                api_frame("jsonrpc" => "2.0", "method" => "notifications/initialized") +
                api_ping_frame(1) +
                api_list_frame("list-1", { "cursor" => "ignored" }) +
                api_call_frame(2, "greet", { "name" => "Ada" }) +
                api_call_frame(3, "greet", {}) +
                api_call_frame(4, "report", { "numbers" => [1, 2, 3] }) +
                api_call_frame(5, "report", { "numbers" => ["x"] }) +
                api_call_frame(6, "fault", { "mode" => "mismatch" }) +
                api_call_frame(7, "fault", { "mode" => "missing_structured" }) +
                api_call_frame(8, "fault", { "mode" => "malformed" }) +
                api_call_frame(9, "fault", { "mode" => "non_text" }) +
                api_call_frame(10, "fault", { "mode" => "raise" }) +
                api_call_frame(11, "fault", { "mode" => "explicit_error" }) +
                api_call_frame(12, "fault", { "mode" => "ok" }) +
                api_call_frame(13, "payload_result", {}) +
                api_call_frame(14, "missing", {}) +
                api_frame("jsonrpc" => "2.0", "id" => 15, "method" => "tools/call",
                          "params" => { "name" => "greet",
                                        "arguments" => { "name" => "Task" },
                                        "task" => { "ttl" => 10 } }) +
                api_frame("jsonrpc" => "2.0", "id" => 16, "method" => "unknown/method") +
                api_init_frame(17) +
                api_frame("jsonrpc" => "2.0", "id" => nil, "method" => "ping") +
                "not json\n" +
                api_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled",
                          "params" => { "requestId" => 1 }) +
                api_frame("jsonrpc" => "2.0", "id" => 99, "result" => {}) +
                api_ping_frame(18)

session_output = ApiMemoryOutput.new
status = server.serve_stdio(input: ApiMemoryInput.new(session_input), output: session_output)
assert_equal(0, status, "clean EOF serve_stdio returns 0")
replies = api_replies(session_output, "public API session")
assert_equal(22, replies.length, "expected reply count (notifications/response silent)")

init_result = api_result(replies[0], "init-1", "initialize")
assert_equal("2025-11-25", init_result["protocolVersion"], "initialize negotiates 2025-11-25")
assert_equal({ "tools" => {} }, init_result["capabilities"], "initialize capabilities")
assert_equal(SERVER_INFO, init_result["serverInfo"], "initialize reports server_info")
assert_equal(INSTRUCTIONS, init_result["instructions"], "initialize reports instructions")

assert_equal({}, api_result(replies[1], 1, "ping"), "ping returns empty result")

list_result = api_result(replies[2], "list-1", "tools/list")
assert_equal(["greet", "report", "fault", "payload_result"],
             list_result["tools"].map { |tool| tool["name"] },
             "tools/list returns registered tools in insertion order")
assert_equal(false, list_result.key?("nextCursor"), "tools/list has no nextCursor")
list_tools = list_result["tools"]
assert_equal("Greet one person by name", list_tools[0]["description"],
             "tools/list returns canonical metadata")
assert_equal(false, list_tools[0].key?("handler"), "tools/list never exposes handlers")

greet_reply = api_result(replies[3], 2, "greet call")
assert_equal([{ "type" => "text", "text" => "hello, Ada" }],
             greet_reply["content"], "greet returned text content")
assert_equal(false, greet_reply.key?("isError"), "greet omits isError")

invalid_args = api_result(replies[4], 3, "schema-invalid arguments")
assert_equal(true, invalid_args["isError"], "schema-invalid arguments map in-band")
assert_equal([{ "type" => "text",
                "text" => "Invalid arguments for tool greet: $ (required)" }],
             invalid_args["content"], "schema-invalid arguments use fixed text")

report_reply = api_result(replies[5], 4, "report call")
assert_equal("count:3", report_reply["content"][0]["text"], "report text content")
assert_equal({ "count" => 3, "total" => 6 }, report_reply["structuredContent"],
             "conforming outputSchema structuredContent accepted")

report_invalid = api_result(replies[6], 5, "report schema-invalid arguments")
assert_equal(true, report_invalid["isError"], "report invalid arguments map in-band")
assert_equal(1, report.arguments_seen.length,
             "schema-invalid report call never invoked the handler")

api_error(replies[7], -32_603, 6, "outputSchema mismatch")
api_error(replies[8], -32_603, 7, "missing structuredContent with outputSchema")
api_error(replies[9], -32_603, 8, "malformed result content")
api_error(replies[10], -32_603, 9, "unsupported non-text content")

raise_reply = api_result(replies[11], 10, "handler raise maps in-band")
assert_equal(true, raise_reply["isError"], "handler raise isError true")
assert_equal([{ "type" => "text", "text" => "Tool execution failed" }],
             raise_reply["content"], "handler raise uses sanitized fixed text")
raw_session_output = session_output.writes.join
assert_equal(false, raw_session_output.include?("SECRET-CONSUMER-DETAIL"),
             "handler exception text never reaches the wire")

explicit_error = api_result(replies[12], 11, "explicit tool error result")
assert_equal(true, explicit_error["isError"], "explicit isError preserved")
assert_equal("tool reported error", explicit_error["content"][0]["text"],
             "explicit error result content")
assert_equal(false, explicit_error.key?("structuredContent"),
             "explicit error result is exempt from outputSchema")

fault_ok = api_result(replies[13], 12, "fault ok result")
assert_equal({ "ok" => true }, fault_ok["structuredContent"],
             "valid structured output accepted")

payload_reply = api_result(replies[14], 13, "Payload::CallToolResult return")
assert_equal("payload:ok", payload_reply["content"][0]["text"],
             "handler may return Payload::CallToolResult")
assert_equal({ "ok" => true }, payload_reply["structuredContent"],
             "Payload::CallToolResult structuredContent serialized")

api_error(replies[15], -32_602, 14, "unknown tool name")
api_error(replies[16], -32_602, 15, "task-augmented call rejected")
api_error(replies[17], -32_601, 16, "unknown method")
dup_init = api_error(replies[18], -32_600, 17, "duplicate initialize")
assert_equal("Server already initialized", dup_init["message"],
             "duplicate initialize message is documented")
api_error(replies[19], -32_600, :omitted, "null id envelope error")
api_error(replies[20], -32_700, :omitted, "malformed JSON parse error")
assert_equal({}, api_result(replies[21], 18, "final ping"), "session recovers after errors")

assert_equal(true, greet.arguments_seen[0].frozen?, "handler arguments are frozen")
assert_equal(true, report.arguments_seen[0].frozen?, "report handler arguments are frozen")
assert_equal(true, report.arguments_seen[0]["numbers"].frozen?,
             "nested handler arguments are frozen")
assert_equal(7, fault.calls,
             "fault handler invoked for each schema-valid call including invalid outputs")

# --- explicit startup/shutdown and injected stream behavior -----------

status = server.serve_stdio(input: ApiMemoryInput.new(""), output: ApiMemoryOutput.new)
assert_equal(0, status, "empty EOF returns 0")

second_output = ApiMemoryOutput.new
second_status = server.serve_stdio(
  input: ApiMemoryInput.new(api_init_frame(1) + api_ping_frame(2)),
  output: second_output
)
assert_equal(0, second_status, "second connection returns 0")
second_replies = api_replies(second_output, "second connection")
assert_equal(2, second_replies.length, "second connection reply count")
api_result(second_replies[0], 1, "fresh lifecycle on second connection")
api_result(second_replies[1], 2, "ping on second connection")

unterminated_output = ApiMemoryOutput.new
unterminated_status = server.serve_stdio(
  input: ApiMemoryInput.new("{\"jsonrpc\":\"2.0\",\"id\":1"),
  output: unterminated_output
)
assert_equal(0, unterminated_status, "unterminated tail EOF returns 0")
assert_equal(0, unterminated_output.writes.length, "unterminated tail writes nothing")

read_failure_output = ApiMemoryOutput.new
read_failure_status = server.serve_stdio(
  input: ApiFailingInput.new, output: read_failure_output
)
assert_equal(1, read_failure_status, "fatal read failure returns 1")
assert_equal(0, read_failure_output.writes.length, "fatal read failure writes nothing")

write_failure_output = ApiMemoryOutput.new
write_failure_output.fail_on_write = 1
write_failure_status = server.serve_stdio(
  input: ApiMemoryInput.new(api_ping_frame(1)),
  output: write_failure_output
)
assert_equal(1, write_failure_status, "write failure returns 1")
assert_equal(1, write_failure_output.write_attempts, "write failure is not retried")
assert_equal(0, write_failure_output.writes.length, "write failure writes no message")

flush_failure_output = ApiMemoryOutput.new
flush_failure_output.fail_on_flush = 1
flush_failure_status = server.serve_stdio(
  input: ApiMemoryInput.new(api_ping_frame(1)),
  output: flush_failure_output
)
assert_equal(1, flush_failure_status, "flush failure returns 1")
assert_equal(1, flush_failure_output.flushes, "flush failure is not retried")

# --- supported lower-level building blocks -----------------------------

# Protocol::JSONCodec
encoded = Codec.encode({ "ok" => [1, true, nil] })
assert_equal({ "ok" => [1, true, nil] }, Codec.decode(encoded), "JSONCodec round-trip")
assert_raises(AotMCP::Protocol::CodecError, "JSONCodec decode rejects malformed JSON") do
  Codec.decode("{")
end

# Protocol::Envelope
classified_request = Envelope.classify(
  { "jsonrpc" => "2.0", "id" => 1, "method" => "ping" }
)
assert_equal(Envelope::Request, classified_request.class, "Envelope classifies request")
assert_equal(1, classified_request.id, "classified request id")
assert_equal("ping", classified_request.method_name, "classified request method")
invalid_classified = Envelope.process("not json")
assert_equal(Envelope::Invalid, invalid_classified.class, "Envelope classifies parse error")
assert_equal(-32_700, invalid_classified.code, "parse error code")
assert_equal(false, invalid_classified.reply.key?("id"), "parse error reply omits id")
built_result = Envelope.result_envelope(7, {})
assert_equal({ "jsonrpc" => "2.0", "id" => 7, "result" => {} }, built_result,
             "Envelope.result_envelope shape")
built_error = Envelope.error_envelope(-32_600, id: "bad")
assert_equal(-32_600, built_error["error"]["code"], "Envelope.error_envelope code")
assert_equal("bad", built_error["id"], "Envelope.error_envelope echoes readable id")
assert_equal(built_error, Codec.decode(Envelope.reply_json(built_error)),
             "Envelope.reply_json serializes an envelope")

# Protocol::Payload
contract = Payload.contract_for("ping")
assert_equal(Payload::MethodContract, contract.class, "Payload.contract_for ping")
assert_equal(true, contract.request?, "ping contract is a request")
assert_equal(Payload::UnsupportedMethod, Payload.contract_for("unknown/method").class,
             "unknown method has no payload contract")
tool_metadata = Payload.validate_tool(PublicGreetTool::METADATA)
assert_equal(Payload::ToolMetadata, tool_metadata.class, "Payload.validate_tool metadata")
assert_equal(Payload::InvalidResult,
             Payload.validate_tool({ "name" => "bad", "inputSchema" => { "type" => "string" } }).class,
             "Payload.validate_tool invalid declaration")
call_result = Payload.build_call_tool_result(
  content: [{ "type" => "text", "text" => "ok" }],
  structured_content: { "ok" => true }
)
assert_equal(Payload::CallToolResult, call_result.class, "Payload.build_call_tool_result")
assert_equal({ "ok" => true }, call_result.to_h["structuredContent"],
             "Payload CallToolResult to_h")

# Schema::Definition / Schema::Validator
accepted = Definition.declare_tool_root(PublicGreetTool::METADATA["inputSchema"])
assert_equal(Definition::Accepted, accepted.class, "Schema::Definition accepts tool root")
assert_equal(Definition::Invalid,
             Definition.declare_tool_root({ "type" => "string" }).class,
             "Schema::Definition rejects non-object tool root")
assert_equal(Definition::Unsupported,
             Definition.declare_tool_root(
               { "type" => "object", "patternProperties" => {} }
             ).class,
             "Schema::Definition rejects unsupported keyword")
valid = Validator.validate_tool(accepted, { "name" => "Ada" })
assert_equal(Validator::Valid, valid.class, "Schema::Validator accepts valid instance")
invalid = Validator.validate_tool(accepted, { "name" => 5 })
assert_equal(Validator::Invalid, invalid.class, "Schema::Validator rejects invalid instance")
assert(invalid.errors.length >= 1, "Schema::Validator returns bounded errors")

# Protocol::Boundary
surface = Boundary::Surface.new(
  server_info: SERVER_INFO,
  tools: [
    {
      "name" => "echo",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "text" => { "type" => "string" } },
        "required" => ["text"]
      }
    }
  ],
  handler: ApiBoundaryHandler.new
)
boundary_list = Boundary.handle_classified(
  Envelope.classify({ "jsonrpc" => "2.0", "id" => 1, "method" => "tools/list" }),
  surface
)
assert_equal(Boundary::Reply, boundary_list.class, "Boundary returns Reply")
assert_equal(false, boundary_list.error?, "Boundary tools/list reply is not error")
boundary_list_wire = Codec.decode(boundary_list.json)
assert_equal(["echo"], boundary_list_wire["result"]["tools"].map { |tool| tool["name"] },
             "Boundary tools/list wire tools")
boundary_silence = Boundary.handle_classified(
  Envelope.classify({ "jsonrpc" => "2.0", "method" => "notifications/initialized" }),
  surface
)
assert_equal(Boundary::Silence, boundary_silence.class, "Boundary returns Silence")
assert_equal(Boundary::SILENCE_NOTIFICATION, boundary_silence.reason,
             "Boundary Silence reason")
assert_raises(Boundary::HandlerContractError, "Boundary::Handler default invoke fails closed") do
  Boundary::Handler.new.invoke("echo", {})
end
assert_raises(ArgumentError, "Boundary::Surface rejects non-Handler") do
  Boundary::Surface.new(server_info: SERVER_INFO, tools: [], handler: Object.new)
end

# ToolDispatch
dispatch_registry = Registry.new
dispatch_registry.register(PublicGreetTool::METADATA, PublicGreetTool.new)
assert_raises(ArgumentError, "ToolDispatch requires a sealed registry") do
  Dispatch.new(registry: dispatch_registry, server_info: SERVER_INFO)
end
dispatch_registry.seal
dispatch = Dispatch.new(registry: dispatch_registry, server_info: SERVER_INFO)
dispatch_reply = dispatch.handle_classified(
  Envelope.classify({ "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" })
)
assert_equal(Boundary::Reply, dispatch_reply.class, "ToolDispatch returns Boundary::Reply")
dispatch_wire = Codec.decode(dispatch_reply.json)
assert_equal(["greet"], dispatch_wire["result"]["tools"].map { |tool| tool["name"] },
             "ToolDispatch serves the sealed registry list")

# Transport::Stdio
transport_input = ApiMemoryInput.new("{\"jsonrpc\":\"2.0\",\"id\":1}\n")
transport_output = ApiMemoryOutput.new
transport = Stdio.new(input: transport_input, output: transport_output)
frame_outcome = transport.read_outcome
assert_equal(Stdio::Frame, frame_outcome.class, "Transport::Stdio reads a Frame")
assert_equal("{\"jsonrpc\":\"2.0\",\"id\":1}", frame_outcome.text, "Frame carries text")
assert_equal(Stdio::EndOfInput, transport.read_outcome.class, "Transport::Stdio reports EOF")
transport.write_message("{\"jsonrpc\":\"2.0\"}")
assert_equal("{\"jsonrpc\":\"2.0\"}\n", transport_output.writes[0],
             "Transport::Stdio writes one message plus LF")
assert_equal(1, transport_output.flushes, "Transport::Stdio flushes after write")
assert_raises(Stdio::InvalidOutput, "Transport::Stdio rejects empty output") do
  transport.write_message("")
end

# Session::Lifecycle
lifecycle = Lifecycle.new(server_info: SERVER_INFO, instructions: INSTRUCTIONS)
assert_equal(:fresh, lifecycle.state, "Lifecycle starts fresh")
ping_outcome = lifecycle.admit_request(classified_request)
assert_equal(Lifecycle::Result, ping_outcome.class, "Lifecycle admits ping in fresh")
assert_equal({}, ping_outcome.result.to_h, "Lifecycle ping result is empty object")
init_request = Envelope.classify(
  {
    "jsonrpc" => "2.0",
    "id" => 1,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "client", "version" => "1.0" }
    }
  }
)
pending = lifecycle.admit_request(init_request)
assert_equal(Lifecycle::InitializePending, pending.class, "Lifecycle returns pending initialize")
assert_equal(true, lifecycle.commit_initialize(pending), "Lifecycle commits initialize")
assert_equal(:initialize_accepted, lifecycle.state, "Lifecycle enters initialize_accepted")
assert_equal(false, lifecycle.ready?, "Lifecycle not ready before notification")
lifecycle.route_notification(
  Envelope.classify({ "jsonrpc" => "2.0", "method" => "notifications/initialized" })
)
assert_equal(:ready, lifecycle.state, "Lifecycle enters ready")
assert_equal(nil, lifecycle.close, "Lifecycle close returns nil")
assert_equal(true, lifecycle.closed?, "Lifecycle is closed after close")
assert_equal(Lifecycle::Closed, lifecycle.admit_request(classified_request).class,
             "closed Lifecycle admits nothing")
assert_raises(ArgumentError, "Lifecycle rejects non-Request admission input") do
  lifecycle.admit_request("not a request")
end

# Session::RequestTracker
tracker = Tracker.new
assert_equal(false, tracker.active?, "new tracker has no active request")
assert_equal(false, tracker.pending?, "new tracker has no pending request")
recorded = tracker.record(classified_request)
assert_equal(Tracker::Recorded, recorded.class, "tracker records classified request")
assert_equal(true, tracker.pending?, "tracker holds one pending id")
started = tracker.start(classified_request)
assert_equal(Tracker::Started, started.class, "tracker starts admitted request")
assert_equal(true, tracker.active?, "tracker holds active request")
finished = tracker.finish(1)
assert_equal(Tracker::Released, finished.class, "tracker releases active request")
assert_equal(false, tracker.active?, "tracker clears active request")
assert_equal(nil, tracker.close, "tracker close returns nil")
assert_equal(true, tracker.closed?, "tracker is closed after close")
assert_equal(Tracker::Closed, tracker.record(classified_request).class,
             "closed tracker records nothing")

puts "public_api: PASS"
