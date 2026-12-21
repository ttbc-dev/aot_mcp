# frozen_string_literal: true

# Product contract test for the M2-G product stdio server composition
# (issue #46). Exercises the real RubyMCP::Server serving loop with the
# example consumer tools (echo/status/word_count, third tool in its own
# file) over in-memory streams on CRuby and the pinned native runtime:
# lifecycle commit ordering, routing of invalid/notification/response/
# request frames, request accounting and limits, invocation counts,
# session isolation and termination semantics. No real pipes here — the
# external pipe driver covers the consumer entry point.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"
require_relative "../../examples/stdio_server/tools/echo_tool"
require_relative "../../examples/stdio_server/tools/status_tool"
require_relative "../../examples/stdio_server/tools/word_count_tool"

Server = RubyMCP::Server
Registry = RubyMCP::ToolRegistry
Envelope = RubyMCP::Protocol::Envelope
Tracker = RubyMCP::Session::RequestTracker
MAX_OUTPUT_BYTES = RubyMCP::Transport::Stdio::MAX_OUTPUT_BYTES

SERVER_INFO = { "name" => "ruby-mcp-example", "version" => "0.1.0" }.freeze
INSTRUCTIONS = "Provisional ruby-mcp example server".freeze

class MemoryInput
  attr_reader :offset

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

class FailingInput
  def readpartial(_max_bytes)
    raise IOError, "read failed"
  end
end

class MemoryOutput
  attr_reader :writes, :flushes, :write_attempts
  attr_accessor :fail_on_write, :fail_on_flush, :short_write

  def initialize
    @writes = []
    @flushes = 0
    @write_attempts = 0
    @fail_on_write = nil
    @fail_on_flush = nil
    @short_write = false
  end

  def write(data)
    @write_attempts += 1
    if @fail_on_write == @write_attempts
      raise IOError, "write failed"
    end
    if @short_write
      return data.bytesize - 1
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

class CountingHandler
  attr_reader :calls

  def initialize(result)
    @calls = []
    @result = result
  end

  def call(arguments)
    @calls << arguments
    if @result == :raise
      raise RuntimeError, "SECRET-TOKEN-12345"
    end
    @result
  end
end

# Makes the private serve_admitted and handle_request seams callable so
# a probe dispatch can observe tracker state at dispatch entry — the one
# accounting property the wire level cannot show (no frame interleaves a
# synchronous request).
class ActiveOrderServer < Server
  public :serve_admitted, :handle_request
end

# Records tracker.active? at the moment the boundary is entered, then
# delegates to the real ToolDispatch so replies stay the boundary's own.
class ActiveProbeDispatch
  attr_reader :active_seen

  def initialize(inner, tracker)
    @inner = inner
    @tracker = tracker
    @active_seen = []
  end

  def handle_classified(request)
    @active_seen << @tracker.active?
    @inner.handle_classified(request)
  end
end

def frame(hash)
  JSON.generate(hash) + "\n"
end

def init_frame(id, version = "2025-11-25")
  frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => version,
      "capabilities" => {},
      "clientInfo" => { "name" => "server-test", "version" => "1.0" }
    }
  )
end

def ping_frame(id, params = :absent)
  hash = { "jsonrpc" => "2.0", "id" => id, "method" => "ping" }
  hash["params"] = params unless params == :absent
  frame(hash)
end

def call_frame(id, name, arguments = :absent, extra = nil)
  params = { "name" => name }
  params["arguments"] = arguments unless arguments == :absent
  params["_meta"] = extra unless extra.nil?
  frame("jsonrpc" => "2.0", "id" => id, "method" => "tools/call", "params" => params)
end

def example_server
  server = Server.new(server_info: SERVER_INFO, instructions: INSTRUCTIONS)
  server.register(EchoTool::METADATA, EchoTool.new)
  server.register(StatusTool::METADATA, StatusTool.new)
  server.register(WordCountTool::METADATA, WordCountTool.new)
  server.seal
  server
end

def serve_bytes(server, input, output = MemoryOutput.new)
  status = server.serve_stdio(input: MemoryInput.new(input), output: output)
  [status, output]
end

def assert_clean_lines(output, label)
  i = 0
  while i < output.writes.length
    write = output.writes[i]
    assert(write.bytesize > 1, "#{label}: write #{i} nonempty")
    assert_equal("\n", write.slice(write.bytesize - 1, 1), "#{label}: write #{i} ends with LF")
    assert_equal(write.bytesize - 1, write.index("\n"), "#{label}: write #{i} has exactly one trailing LF")
    i += 1
  end
end

def decoded(output, label)
  assert_clean_lines(output, label)
  out = []
  i = 0
  while i < output.writes.length
    out << JSON.parse(output.writes[i])
    i += 1
  end
  out
end

def assert_result(reply, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(id, reply["id"], "#{label}: exact id")
  assert_equal(false, reply.key?("error"), "#{label}: no error member")
  assert_equal(true, reply.key?("result"), "#{label}: result member")
  reply["result"]
end

def assert_error(reply, code, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(code, reply["error"]["code"], "#{label}: error code")
  assert_equal(false, reply.key?("result"), "#{label}: no result member")
  if id == :omitted
    assert_equal(false, reply.key?("id"), "#{label}: id member omitted")
  else
    assert_equal(id, reply["id"], "#{label}: exact id")
  end
  assert_equal(false, reply["error"].key?("data"), "#{label}: no error data")
  reply["error"]
end

# --- startup validation and consumer API -------------------------------

assert_raises(ArgumentError, "missing server_info name rejected eagerly") do
  Server.new(server_info: { "version" => "1.0" })
end
assert_raises(ArgumentError, "non-string instructions rejected eagerly") do
  Server.new(server_info: SERVER_INFO, instructions: 5)
end
assert_raises(ArgumentError, "oversized instructions rejected eagerly") do
  Server.new(server_info: SERVER_INFO, instructions: "x" * 1_048_600)
end

unsealed = Server.new(server_info: SERVER_INFO)
unsealed.register(EchoTool::METADATA, EchoTool.new)
assert_raises(ArgumentError, "serve_stdio requires a sealed registry") do
  unsealed.serve_stdio(input: MemoryInput.new(""), output: MemoryOutput.new)
end
assert_raises(Registry::DuplicateNameError, "duplicate tool registration rejected") do
  unsealed.register(EchoTool::METADATA, EchoTool.new)
end
assert_raises(Registry::InvalidDeclarationError, "invalid declaration rejected") do
  unsealed.register({ "name" => "bad", "inputSchema" => { "type" => "string" } }, EchoTool.new)
end
unsealed.seal
unsealed.seal
assert_equal(true, unsealed.sealed?, "seal is idempotent")
assert_raises(Registry::SealedError, "post-seal registration rejected") do
  unsealed.register(WordCountTool::METADATA, WordCountTool.new)
end

# Empty sealed server lists an empty tool page.
empty = Server.new(server_info: SERVER_INFO)
empty.seal
status, output = serve_bytes(
  empty,
  frame("jsonrpc" => "2.0", "id" => 1, "method" => "tools/list")
)
assert_equal(0, status, "empty server clean EOF status")
replies = decoded(output, "empty server")
assert_equal(1, replies.length, "empty server one reply")
list_result = assert_result(replies[0], 1, "empty tools/list")
assert_equal([], list_result["tools"], "empty tools/list returns empty page")
assert_equal(false, list_result.key?("nextCursor"), "empty tools/list never emits nextCursor")

# --- clean session with three consumer tools ---------------------------

clean_input = init_frame(1) +
              frame("jsonrpc" => "2.0", "method" => "notifications/initialized") +
              ping_frame(2) +
              frame("jsonrpc" => "2.0", "id" => 3, "method" => "tools/list") +
              call_frame(4, "echo", { "text" => "hello" }) +
              call_frame(5, "status") +
              call_frame(6, "word_count", { "text" => "one two  three" })

status, output = serve_bytes(example_server, clean_input)
assert_equal(0, status, "clean session EOF status 0")
replies = decoded(output, "clean session")
assert_equal(6, replies.length, "clean session reply count (notification silent)")

init_result = assert_result(replies[0], 1, "initialize")
assert_equal("2025-11-25", init_result["protocolVersion"], "initialize protocol version")
assert_equal({ "tools" => {} }, init_result["capabilities"], "initialize capabilities")
assert_equal(SERVER_INFO, init_result["serverInfo"], "initialize serverInfo")
assert_equal(INSTRUCTIONS, init_result["instructions"], "initialize instructions")

ping_result = assert_result(replies[1], 2, "ping")
assert_equal({}, ping_result, "ping returns empty result")

list_result = assert_result(replies[2], 3, "tools/list")
names = list_result["tools"].map { |tool| tool["name"] }
assert_equal(["echo", "status", "word_count"], names, "tools/list insertion order with three tools")
assert_equal(false, list_result.key?("nextCursor"), "tools/list has no nextCursor")
status_tool = list_result["tools"][1]
assert_equal(true, status_tool["outputSchema"].is_a?(Hash), "status tool advertises outputSchema")
assert_equal(false, status_tool.key?("handler"), "tools/list never exposes handlers")

echo_result = assert_result(replies[3], 4, "tools/call echo")
assert_equal([{ "type" => "text", "text" => "echo:hello" }], echo_result["content"], "echo content")
assert_equal(false, echo_result.key?("isError"), "echo no isError")

status_result = assert_result(replies[4], 5, "tools/call status")
assert_equal([{ "type" => "text", "text" => "status:ok" }], status_result["content"], "status content")
assert_equal({ "status" => "ok", "server" => "ruby-mcp-example" },
             status_result["structuredContent"], "status structured content")

count_result = assert_result(replies[5], 6, "tools/call word_count")
assert_equal([{ "type" => "text", "text" => "words:3" }], count_result["content"],
             "third consumer tool result")

# --- pre-initialize serving and lifecycle admission --------------------

preinit_input = frame("jsonrpc" => "2.0", "id" => 1, "method" => "tools/list") +
                call_frame(2, "echo", { "text" => "early" }) +
                init_frame(3, "2099-01-01") +
                frame("jsonrpc" => "2.0", "method" => "notifications/initialized") +
                init_frame(4) +
                frame("jsonrpc" => "2.0", "id" => 5, "method" => "initialize",
                      "params" => { "protocolVersion" => 5 })

status, output = serve_bytes(example_server, preinit_input)
assert_equal(0, status, "pre-init session EOF status")
replies = decoded(output, "pre-init")
assert_equal(5, replies.length, "pre-init reply count")
assert_result(replies[0], 1, "pre-init tools/list served")
early = assert_result(replies[1], 2, "pre-init tools/call served")
assert_equal("echo:early", early["content"][0]["text"], "pre-init call result")
offered = assert_result(replies[2], 3, "initialize with unsupported offered version")
assert_equal("2025-11-25", offered["protocolVersion"], "version negotiation answers pinned revision")
dup_err = assert_error(replies[3], -32_600, 4, "duplicate initialize")
assert_equal("Server already initialized", dup_err["message"], "duplicate initialize message")
assert_error(replies[4], -32_600, 5, "duplicate initialize precedence over invalid params")

# Fresh invalid initialize params -> -32602, then valid initialize works.
fresh_input = frame("jsonrpc" => "2.0", "id" => 1, "method" => "initialize",
                    "params" => { "protocolVersion" => 5 }) +
              init_frame(2) +
              frame("jsonrpc" => "2.0", "id" => 3, "method" => "ping")
status, output = serve_bytes(example_server, fresh_input)
assert_equal(0, status, "invalid fresh initialize EOF status")
replies = decoded(output, "fresh initialize")
assert_error(replies[0], -32_602, 1, "fresh invalid initialize params")
assert_result(replies[1], 2, "fresh initialize after invalid attempt")
assert_result(replies[2], 3, "ping after initialize")

# --- error matrix and recovery -----------------------------------------

error_input = "not json\n" +
              frame("jsonrpc" => "2.0", "id" => nil, "method" => "ping") +
              frame("jsonrpc" => "2.0", "id" => "p1", "method" => "ping", "params" => []) +
              init_frame(1) +
              init_frame(2) +
              frame("jsonrpc" => "2.0", "id" => 3, "method" => "unknown/method") +
              frame("jsonrpc" => "2.0", "id" => 4, "method" => "notifications/initialized") +
              ping_frame(5, { "_meta" => { "progressToken" => 1.5 } }) +
              frame("jsonrpc" => "2.0", "id" => 6, "method" => "tools/list", "params" => { "cursor" => "anything" }) +
              frame("jsonrpc" => "2.0", "id" => 7, "method" => "tools/list", "params" => { "cursor" => nil }) +
              frame("jsonrpc" => "2.0", "id" => 8, "method" => "tools/call",
                    "params" => { "name" => "missing", "arguments" => {} }) +
              frame("jsonrpc" => "2.0", "id" => 9, "method" => "tools/call",
                    "params" => { "name" => "echo", "arguments" => nil }) +
              frame("jsonrpc" => "2.0", "id" => 10, "method" => "tools/call",
                    "params" => { "name" => "echo", "arguments" => { "text" => "x" }, "task" => { "ttl" => 100 } }) +
              call_frame(11, "echo", {}) +
              call_frame(12, "echo", { "text" => "ok" })

status, output = serve_bytes(example_server, error_input)
assert_equal(0, status, "error matrix EOF status")
replies = decoded(output, "error matrix")
assert_equal(15, replies.length, "error matrix reply count")

assert_error(replies[0], -32_700, :omitted, "invalid JSON parse error")
assert_error(replies[1], -32_600, :omitted, "null id envelope error omitted")
assert_error(replies[2], -32_602, "p1", "params array envelope error echoes id")
assert_result(replies[3], 1, "initialize in error matrix")
assert_error(replies[4], -32_600, 2, "duplicate initialize in error matrix")
assert_error(replies[5], -32_601, 3, "unknown method")
assert_error(replies[6], -32_601, 4, "notification-only method with id")
assert_error(replies[7], -32_602, 5, "invalid progressToken rejected")
list_ok = assert_result(replies[8], 6, "tools/list tolerates string cursor")
assert_equal(3, list_ok["tools"].length, "cursor returns full page")
assert_error(replies[9], -32_602, 7, "null cursor rejected")
assert_error(replies[10], -32_602, 8, "unknown tool rejected")
assert_error(replies[11], -32_602, 9, "explicit null arguments rejected")
assert_error(replies[12], -32_602, 10, "task-augmented call rejected")
invalid_args = assert_result(replies[13], 11, "schema-invalid arguments in-band")
assert_equal(true, invalid_args["isError"], "schema-invalid isError true")
assert_equal("Invalid arguments for tool echo: $ (required)",
             invalid_args["content"][0]["text"], "schema-invalid fixed text")
ok_call = assert_result(replies[14], 12, "recovery call after errors")
assert_equal("echo:ok", ok_call["content"][0]["text"], "recovery call result")

crlf_tail = ping_frame(14) +
            "{\"jsonrpc\":\"2.0\",\"id\":15,\"method\":\"ping\",\"params\":{\"s\":\"\xFF\"}}\n" +
            ping_frame(16)
status, output = serve_bytes(example_server, crlf_tail)
assert_equal(0, status, "encoding recovery EOF status")
replies = decoded(output, "encoding recovery")
assert_equal(3, replies.length, "encoding recovery reply count")
assert_result(replies[0], 14, "ping after CRLF error")
assert_error(replies[1], -32_700, :omitted, "invalid UTF-8 parse error")
assert_result(replies[2], 16, "ping after invalid UTF-8 error")

# --- invocation counts and no handler on invalid calls -----------------

counting = CountingHandler.new({ "content" => [{ "type" => "text", "text" => "counted" }] })
count_server = Server.new(server_info: SERVER_INFO)
count_server.register(EchoTool::METADATA, counting)
count_server.seal

count_input = init_frame(1) +
              call_frame(2, "echo", {}) +
              frame("jsonrpc" => "2.0", "id" => 3, "method" => "tools/call",
                    "params" => { "name" => "missing" }) +
              frame("jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
                    "params" => { "name" => "echo", "arguments" => nil }) +
              frame("jsonrpc" => "2.0", "id" => 5, "method" => "tools/call",
                    "params" => { "name" => "echo", "arguments" => { "text" => "x" }, "task" => {} }) +
              frame("jsonrpc" => "2.0", "method" => "tools/call",
                    "params" => { "name" => "echo", "arguments" => { "text" => "n" } }) +
              frame("jsonrpc" => "2.0", "id" => 9, "result" => {})

status, output = serve_bytes(count_server, count_input)
assert_equal(0, status, "invalid invocation session status")
replies = decoded(output, "invalid invocation counts")
assert_equal(5, replies.length, "invalid/notification/response frames produce expected replies")
assert_equal(0, counting.calls.length, "no handler invocation for invalid calls or silent frames")

status, output = serve_bytes(count_server, call_frame(6, "echo", { "text" => "valid" }))
assert_equal(0, status, "valid invocation session status")
replies = decoded(output, "valid invocation count")
assert_equal(1, replies.length, "valid call reply count")
valid_result = assert_result(replies[0], 6, "valid counted call")
assert_equal("counted", valid_result["content"][0]["text"], "counted call result")
assert_equal(1, counting.calls.length, "exactly one handler invocation for valid call")
owned = counting.calls[0]
assert_equal(true, owned.frozen?, "handler arguments deeply frozen")
assert_equal(true, owned["text"].frozen?, "handler nested argument frozen")

# Duplicate/seen ID rejection happens before dispatch (no handler call).
dup_input = init_frame(1) +
            call_frame(2, "echo", { "text" => "first" }) +
            call_frame(2, "echo", { "text" => "second" }) +
            ping_frame(0) +
            ping_frame("0") +
            ping_frame(0)
status, output = serve_bytes(count_server, dup_input)
assert_equal(0, status, "duplicate id session status")
replies = decoded(output, "duplicate ids")
assert_equal(6, replies.length, "duplicate id reply count")
assert_result(replies[1], 2, "first call id 2")
dup = assert_error(replies[2], -32_600, 2, "duplicate id rejected")
assert_equal("Invalid Request", dup["message"], "duplicate id pinned message")
assert_result(replies[3], 0, "integer id 0 accepted")
assert_result(replies[4], "0", "string id \"0\" distinct from integer 0")
assert_error(replies[5], -32_600, 0, "repeated integer id rejected")
assert_equal(2, counting.calls.length, "duplicate ID never invoked handler (only the two valid calls)")

# --- progress token admission across the admitted surface ------------

token_server = Server.new(server_info: SERVER_INFO)
token_handler = CountingHandler.new({ "content" => [{ "type" => "text", "text" => "token-ok" }] })
token_server.register(EchoTool::METADATA, token_handler)
token_server.seal

token_input = frame(
  "jsonrpc" => "2.0",
  "id" => 1,
  "method" => "initialize",
  "params" => {
    "protocolVersion" => "2025-11-25",
    "capabilities" => {},
    "clientInfo" => { "name" => "token-test", "version" => "1.0" },
    "_meta" => { "progressToken" => "init-token" }
  }
) +
              frame("jsonrpc" => "2.0", "id" => 2, "method" => "ping",
                    "params" => { "_meta" => { "progressToken" => 0 } }) +
              frame("jsonrpc" => "2.0", "id" => 3, "method" => "tools/list",
                    "params" => { "_meta" => { "progressToken" => "list-token" } }) +
              call_frame(4, "echo", { "text" => "a" }, { "progressToken" => "call-token" }) +
              call_frame(5, "echo", { "text" => "b" }, { "progressToken" => "call-token" }) +
              call_frame(6, "echo", { "text" => "c" }, { "progressToken" => 1.5 }) +
              frame("jsonrpc" => "2.0", "id" => 7, "method" => "tools/call",
                    "params" => { "name" => "echo", "arguments" => { "text" => "d" },
                                  "_meta" => { "progressToken" => nil } }) +
              call_frame(8, "echo", { "text" => "e" })

status, output = serve_bytes(token_server, token_input)
assert_equal(0, status, "progress token session status")
replies = decoded(output, "progress tokens")
assert_equal(8, replies.length, "progress token reply count")
assert_result(replies[0], 1, "initialize accepts valid progress token")
assert_result(replies[1], 2, "ping accepts integer zero progress token")
token_list = assert_result(replies[2], 3, "tools/list accepts progress token")
assert_equal(1, token_list["tools"].length, "tools/list result with token")
assert_result(replies[3], 4, "tools/call accepts string progress token")
assert_result(replies[4], 5, "progress token reuse after completion permitted")
assert_error(replies[5], -32_602, 6, "fractional progress token rejected")
assert_error(replies[6], -32_602, 7, "null progress token rejected")
assert_result(replies[7], 8, "valid call after token rejections")
assert_equal(3, token_handler.calls.length, "invalid token never invokes handler")

# --- request history limit closes after final flush --------------------

limit_frames = +""
id = 0
while id < 4097
  limit_frames << ping_frame(id)
  id += 1
end
limit_frames << ping_frame(99_999)

status, output = serve_bytes(example_server, limit_frames)
assert_equal(0, status, "history limit close is clean status 0")
replies = decoded(output, "history limit")
assert_equal(4097, replies.length, "history limit stops after final error")
assert_result(replies[0], 0, "first recorded ping")
assert_result(replies[4095], 4095, "4096th recorded ping")
final_err = assert_error(replies[4096], -32_600, 4096, "history limit final error")
assert_equal("Invalid Request", final_err["message"], "history limit pinned message")

# --- session isolation across connections ------------------------------

shared = example_server
status, output = serve_bytes(
  shared,
  init_frame(1) +
    frame("jsonrpc" => "2.0", "method" => "notifications/initialized") +
    ping_frame(2)
)
assert_equal(0, status, "first connection status")
first = decoded(output, "first connection")
assert_equal(2, first.length, "first connection reply count")

second_input = frame("jsonrpc" => "2.0", "method" => "notifications/initialized") +
               ping_frame(1) +
               init_frame(2) +
               init_frame(3)
status, output = serve_bytes(shared, second_input)
assert_equal(0, status, "second connection status")
second = decoded(output, "second connection")
assert_equal(3, second.length, "second connection reply count")
assert_result(second[0], 1, "same id accepted on new connection")
assert_result(second[1], 2, "fresh lifecycle accepts initialize on new connection")
assert_error(second[2], -32_600, 3, "duplicate initialize on new connection")

# --- transport errors and termination ----------------------------------

status, output = serve_bytes(example_server, "")
assert_equal(0, status, "empty EOF status 0")
assert_equal(0, output.writes.length, "empty EOF writes nothing")

status, output = serve_bytes(example_server, "\n\n" + ping_frame(1) + "\n")
assert_equal(0, status, "blank lines status")
replies = decoded(output, "blank lines")
assert_equal(1, replies.length, "blank lines produce no reply")
assert_result(replies[0], 1, "ping after blank lines")

status, output = serve_bytes(example_server, "{\"jsonrpc\":\"2.0\",\"id\":1")
assert_equal(0, status, "unterminated tail EOF status 0")
assert_equal(0, output.writes.length, "unterminated tail emits nothing")

status, output = serve_bytes(example_server, "a" * 1_048_577 + "\n" + ping_frame(1))
assert_equal(0, status, "oversize recovery status")
replies = decoded(output, "oversize recovery")
assert_equal(2, replies.length, "oversize emits one error then recovers")
assert_error(replies[0], -32_600, :omitted, "oversize frame error")
assert_result(replies[1], 1, "ping after oversize frame")

# Read failure: failure status, no writes.
read_fail_output = MemoryOutput.new
read_fail_status = example_server.serve_stdio(
  input: FailingInput.new, output: read_fail_output
)
assert_equal(1, read_fail_status, "read failure returns 1")
assert_equal(0, read_fail_output.writes.length, "read failure writes nothing")

# Write failure on the initialize reply: failure status, no retry, and
# the later ping frame is never answered.
write_fail_output = MemoryOutput.new
write_fail_output.fail_on_write = 1
write_fail_status = example_server.serve_stdio(
  input: MemoryInput.new(init_frame(1) + ping_frame(2)),
  output: write_fail_output
)
assert_equal(1, write_fail_status, "write failure returns 1")
assert_equal(1, write_fail_output.write_attempts, "write failure is not retried")
assert_equal(0, write_fail_output.writes.length, "write failure records no message")
assert_equal(0, write_fail_output.flushes, "write failure never flushes")

# Flush failure after the initialize write: failure status, no second reply.
flush_fail_output = MemoryOutput.new
flush_fail_output.fail_on_flush = 1
flush_fail_status = example_server.serve_stdio(
  input: MemoryInput.new(init_frame(1) + ping_frame(2)),
  output: flush_fail_output
)
assert_equal(1, flush_fail_status, "flush failure returns 1")
assert_equal(1, flush_fail_output.write_attempts, "flush failure writes once")
assert_equal(1, flush_fail_output.writes.length, "flush failure records the single write")
assert_equal(1, flush_fail_output.flushes, "flush failure attempted once")

# Short write: transport rejects the partial write and the loop stops.
short_output = MemoryOutput.new
short_output.short_write = true
short_status = example_server.serve_stdio(
  input: MemoryInput.new(init_frame(1) + ping_frame(2)),
  output: short_output
)
assert_equal(1, short_status, "short write returns 1")
assert_equal(1, short_output.write_attempts, "short write is not retried")
assert_equal(0, short_output.writes.length, "short write records no message")

# --- pre-dispatch rejection carries no active record ------------------

# tools/list and tools/call requests rejected on the M1 params outcome
# alone (invalid or unsupported params, task-augmented call) are
# answered -32602 before dispatch and without an active record — the
# same ordering the lifecycle applies to initialize/ping — and their
# recorded pending IDs are consumed, never left startable.
order_server = ActiveOrderServer.new(server_info: SERVER_INFO, instructions: INSTRUCTIONS)
order_server.register(EchoTool::METADATA, EchoTool.new)
order_server.seal
order_lifecycle = RubyMCP::Session::Lifecycle.new(
  server_info: SERVER_INFO, instructions: INSTRUCTIONS
)
order_tracker = RubyMCP::Session::RequestTracker.new
order_dispatch = ActiveProbeDispatch.new(
  RubyMCP::ToolDispatch.new(
    registry: order_server.registry,
    server_info: SERVER_INFO,
    instructions: INSTRUCTIONS
  ),
  order_tracker
)
order_output = MemoryOutput.new
order_transport = RubyMCP::Transport::Stdio.new(input: MemoryInput.new(""), output: order_output)

pre_rejected = [
  ["fractional progressToken",
   { "jsonrpc" => "2.0", "id" => 1, "method" => "tools/call",
     "params" => { "name" => "echo", "arguments" => { "text" => "x" },
                   "_meta" => { "progressToken" => 1.5 } } }],
  ["null progressToken",
   { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/call",
     "params" => { "name" => "echo", "arguments" => { "text" => "x" },
                   "_meta" => { "progressToken" => nil } } }],
  ["explicit null arguments",
   { "jsonrpc" => "2.0", "id" => 3, "method" => "tools/call",
     "params" => { "name" => "echo", "arguments" => nil } }],
  ["task-augmented call",
   { "jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
     "params" => { "name" => "echo", "arguments" => { "text" => "x" },
                   "task" => { "ttl" => 100 } } }],
  ["invalid tools/list params",
   { "jsonrpc" => "2.0", "id" => 5, "method" => "tools/list",
     "params" => { "cursor" => nil } }]
]

pre_rejected.each do |label, hash|
  request = Envelope.process(JSON.generate(hash))
  assert_equal(Envelope::Request, request.class, "#{label}: still a classified request")
  order_tracker.record(request)
  result = order_server.serve_admitted(
    order_transport, order_lifecycle, order_tracker, order_dispatch, request
  )
  assert_equal(nil, result, "#{label}: serve_admitted keeps the loop open")
  assert_equal(false, order_tracker.active?, "#{label}: no active record after rejection")
  assert_equal(Tracker::Rejected, order_tracker.start(request).class,
               "#{label}: rejection consumed the pending id")
end

# Rejections decided only inside dispatch — an unregistered tool name
# (-32602) and schema-invalid arguments (in-band isError) — still run
# under the one active record; the pending ID is consumed by start.
dispatched_rejected = [
  ["unregistered tool name",
   { "jsonrpc" => "2.0", "id" => 6, "method" => "tools/call",
     "params" => { "name" => "missing", "arguments" => {} } }],
  ["schema-invalid arguments",
   { "jsonrpc" => "2.0", "id" => 7, "method" => "tools/call",
     "params" => { "name" => "echo", "arguments" => {} } }]
]

dispatched_rejected.each do |label, hash|
  request = Envelope.process(JSON.generate(hash))
  order_tracker.record(request)
  result = order_server.serve_admitted(
    order_transport, order_lifecycle, order_tracker, order_dispatch, request
  )
  assert_equal(nil, result, "#{label}: serve_admitted keeps the loop open")
  assert_equal(false, order_tracker.active?, "#{label}: active record released after reply")
  assert_equal(Tracker::Rejected, order_tracker.start(request).class,
               "#{label}: start consumed the pending id")
end

# A lifecycle rejection (duplicate initialize) is likewise answered
# without an active record; discard consumes its pending ID.
init_hash = {
  "jsonrpc" => "2.0", "id" => 8, "method" => "initialize",
  "params" => {
    "protocolVersion" => "2025-11-25",
    "capabilities" => {},
    "clientInfo" => { "name" => "server-test", "version" => "1.0" }
  }
}
init_first = Envelope.process(JSON.generate(init_hash))
order_server.handle_request(
  order_transport, order_lifecycle, order_tracker, order_dispatch, init_first
)
assert_equal(false, order_tracker.active?, "initialize released after commit")

dup_init = Envelope.process(JSON.generate(init_hash.merge("id" => 9)))
order_server.handle_request(
  order_transport, order_lifecycle, order_tracker, order_dispatch, dup_init
)
assert_equal(false, order_tracker.active?, "lifecycle rejection starts no active work")
assert_equal(Tracker::Rejected, order_tracker.start(dup_init).class,
             "lifecycle rejection consumed the pending id")

# A dispatchable call still runs under the one active record.
request = Envelope.process(
  JSON.generate(
    "jsonrpc" => "2.0", "id" => 10, "method" => "tools/call",
    "params" => { "name" => "echo", "arguments" => { "text" => "ok" } }
  )
)
order_tracker.record(request)
order_server.serve_admitted(order_transport, order_lifecycle, order_tracker, order_dispatch, request)

assert_equal([false, false, false, false, false, true, true, true],
             order_dispatch.active_seen,
             "params rejections dispatch without an active record; " \
             "dispatch-internal rejections and the valid call run under one")
assert_equal(false, order_tracker.active?, "active record released after the valid call")

order_replies = decoded(order_output, "pre-dispatch rejection")
assert_equal(10, order_replies.length, "rejection replies plus init and the valid call reply")
assert_error(order_replies[0], -32_602, 1, "fractional progressToken -32602")
assert_error(order_replies[1], -32_602, 2, "null progressToken -32602")
assert_error(order_replies[2], -32_602, 3, "null arguments -32602")
assert_error(order_replies[3], -32_602, 4, "task-augmented -32602")
assert_error(order_replies[4], -32_602, 5, "invalid tools/list params -32602")
assert_error(order_replies[5], -32_602, 6, "unregistered tool name -32602")
schema_err = assert_result(order_replies[6], 7, "schema-invalid in-band result")
assert_equal(true, schema_err["isError"], "schema-invalid arguments isError true")
assert_result(order_replies[7], 8, "initialize result in probe session")
assert_error(order_replies[8], -32_600, 9, "duplicate initialize -32600")
order_result = assert_result(order_replies[9], 10, "valid call after rejections")
assert_equal("echo:ok", order_result["content"][0]["text"], "valid call result")

puts "server: PASS"
