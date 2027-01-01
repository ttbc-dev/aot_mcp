# frozen_string_literal: true

# Product contract test for the M2-G output bound enforcement (issue
# #46): a validated reply whose serialized form exceeds the transport's
# 8,388,608-byte output bound is replaced before writing with sanitized
# -32603 carrying the original ID, the oversized value is never written,
# and the session continues on the next frame. Runs on CRuby and the
# pinned native runtime.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"
require_relative "../../examples/stdio_server/tools/echo_tool"

Server = AotMCP::Server
MAX_OUTPUT_BYTES = AotMCP::Transport::Stdio::MAX_OUTPUT_BYTES

class MemoryInput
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

class MemoryOutput
  attr_reader :writes

  def initialize
    @writes = []
  end

  def write(data)
    @writes << String.new(data)
    data.bytesize
  end

  def flush
    nil
  end
end

class HugeResultHandler
  def call(_arguments)
    {
      "content" => [{ "type" => "text", "text" => "ok" }],
      "_meta" => { "pad" => "x" * (MAX_OUTPUT_BYTES + 100) }
    }
  end
end

def frame(hash)
  JSON.generate(hash) + "\n"
end

server = Server.new(server_info: { "name" => "bound-server", "version" => "1.0.0" })
server.register(EchoTool::METADATA, HugeResultHandler.new)
server.seal

input = frame(
  "jsonrpc" => "2.0",
  "id" => 1,
  "method" => "initialize",
  "params" => {
    "protocolVersion" => "2025-11-25",
    "capabilities" => {},
    "clientInfo" => { "name" => "bound-test", "version" => "1.0" }
  }
) +
        frame("jsonrpc" => "2.0", "id" => "id\"with\ncontrol", "method" => "ping") +
        frame(
          "jsonrpc" => "2.0",
          "id" => 2,
          "method" => "tools/call",
          "params" => { "name" => "echo", "arguments" => { "text" => "go" } }
        ) +
        frame("jsonrpc" => "2.0", "id" => 3, "method" => "ping")

output = MemoryOutput.new
status = server.serve_stdio(input: MemoryInput.new(input), output: output)
assert_equal(0, status, "output bound session EOF status")
assert_equal(4, output.writes.length, "output bound reply count")

replies = output.writes.map { |write| JSON.parse(write) }

assert_equal("2025-11-25", replies[0]["result"]["protocolVersion"], "initialize result")

escaped_id = "id\"with\ncontrol"
assert_equal(escaped_id, replies[1]["id"], "escaped string id echoed exact")
assert_equal({}, replies[1]["result"], "escaped id ping result")

huge_reply = replies[2]
assert_equal("2.0", huge_reply["jsonrpc"], "replaced reply jsonrpc")
assert_equal(2, huge_reply["id"], "replaced reply keeps original id")
assert_equal(false, huge_reply.key?("result"), "replaced reply has no result member")
assert_equal(-32_603, huge_reply["error"]["code"], "replaced reply is sanitized -32603")
assert_equal("Internal error", huge_reply["error"]["message"], "replaced reply pinned message")
assert_equal(false, huge_reply["error"].key?("data"), "replaced reply has no error data")
assert(output.writes[2].bytesize <= MAX_OUTPUT_BYTES + 1, "replaced reply fits output bound")
assert_equal(false, output.writes[2].include?("xxxxxxxx"), "oversized value never serialized to wire")

assert_equal(3, replies[3]["id"], "session continues after replaced reply")
assert_equal({}, replies[3]["result"], "ping after replaced reply")

# --- Contract boundary coverage ---------------------------------------
# docs/server-contract.md: "Verify worst-case escaped IDs and size
# boundaries." The bound applies to the serialized reply excluding the
# transport's LF and is inclusive: exactly 8,388,608 bytes is written
# verbatim, one byte more is replaced.

PAD_METADATA = {
  "name" => "pad",
  "description" => "Return a valid result padded by _meta to the requested byte size",
  "inputSchema" => {
    "type" => "object",
    "properties" => { "bytes" => { "type" => "integer" } },
    "required" => ["bytes"],
    "additionalProperties" => false
  }
}.freeze

class PadHandler
  def call(arguments)
    {
      "content" => [{ "type" => "text", "text" => "ok" }],
      "_meta" => { "pad" => "x" * arguments["bytes"] }
    }
  end
end

# A tools/call reply for a content-valid result padded through _meta is
# serialized by M1 as
# {"jsonrpc":"2.0","id":<id>,"result":{"content":[{"type":"text","text":"ok"}],"_meta":{"pad":<pad>}}}.
# Measuring the envelope through the same reply_json the server uses
# lets pad lengths land on the byte edge rather than an approximation.
def call_reply_overhead(id)
  AotMCP::Protocol::Envelope.reply_json(
    "jsonrpc" => "2.0",
    "id" => id,
    "result" => {
      "content" => [{ "type" => "text", "text" => "ok" }],
      "_meta" => { "pad" => "" }
    }
  ).bytesize
end

def pad_frame(id, bytes)
  frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "tools/call",
    "params" => { "name" => "pad", "arguments" => { "bytes" => bytes } }
  )
end

bound_server = Server.new(server_info: { "name" => "bound-server", "version" => "1.0.0" })
bound_server.register(PAD_METADATA, PadHandler.new)
bound_server.seal

small_exact = MAX_OUTPUT_BYTES - call_reply_overhead(10)

# Worst-case escaped id: every decoded control char occupies six wire
# bytes (one \uXXXX escape) in both directions, so the largest admitted
# id is the one whose escaped frame nearly fills the 1 MiB input bound.
worst_case_base = JSON.generate(
  "jsonrpc" => "2.0", "id" => "", "method" => "tools/call",
  "params" => { "name" => "pad", "arguments" => { "bytes" => MAX_OUTPUT_BYTES } }
).bytesize
worst_case_chars = (AotMCP::Transport::Stdio::MAX_FRAME_BYTES - worst_case_base) / 6
worst_case_id = "\x01" * worst_case_chars
worst_case_id_next = "\x02" * worst_case_chars
worst_case_exact = MAX_OUTPUT_BYTES - call_reply_overhead(worst_case_id)

boundary_input =
  pad_frame(10, small_exact) +
  pad_frame(11, small_exact + 1) +
  pad_frame(worst_case_id, worst_case_exact) +
  pad_frame(worst_case_id_next, worst_case_exact + 1) +
  frame("jsonrpc" => "2.0", "id" => 12, "method" => "ping")

bound_output = MemoryOutput.new
status = bound_server.serve_stdio(input: MemoryInput.new(boundary_input), output: bound_output)
assert_equal(0, status, "boundary session EOF status")
assert_equal(5, bound_output.writes.length, "boundary reply count")

boundary = bound_output.writes.map { |write| JSON.parse(write) }

assert_equal(10, boundary[0]["id"], "exact-boundary reply id")
assert_equal(MAX_OUTPUT_BYTES + 1, bound_output.writes[0].bytesize,
             "reply serialized to exactly the bound is written verbatim plus LF")
assert_equal("ok", boundary[0]["result"]["content"][0]["text"],
             "exact-boundary valid content result is not replaced")
assert_equal(small_exact, boundary[0]["result"]["_meta"]["pad"].bytesize,
             "exact-boundary padding lands on the wire bound")
assert_equal(false, boundary[0].key?("error"), "exact-boundary reply has no error")

assert_equal(11, boundary[1]["id"], "boundary-plus-one reply keeps original id")
assert_equal(-32_603, boundary[1]["error"]["code"], "boundary-plus-one reply is sanitized -32603")
assert_equal(false, boundary[1].key?("result"), "boundary-plus-one reply has no result member")
assert(bound_output.writes[1].bytesize <= MAX_OUTPUT_BYTES + 1,
       "boundary-plus-one replacement fits output bound")
assert_equal(false, bound_output.writes[1].include?("xxxxxxxx"),
             "over-boundary value never serialized to wire")

assert_equal(MAX_OUTPUT_BYTES + 1, bound_output.writes[2].bytesize,
             "worst-case escaped id reply at exactly the bound is written verbatim")
assert(boundary[2]["id"] == worst_case_id, "worst-case escaped id echoed exact")
assert_equal("ok", boundary[2]["result"]["content"][0]["text"],
             "worst-case escaped id valid content result is not replaced")
assert_equal(worst_case_exact, boundary[2]["result"]["_meta"]["pad"].bytesize,
             "worst-case escaped id padding lands on the wire bound")

assert(boundary[3]["id"] == worst_case_id_next,
       "replaced reply echoes the worst-case escaped id exact")
assert_equal(-32_603, boundary[3]["error"]["code"],
             "escaped-id oversized reply is sanitized -32603")
assert_equal(false, boundary[3].key?("result"), "escaped-id replacement has no result member")
assert(bound_output.writes[3].bytesize <= MAX_OUTPUT_BYTES + 1,
       "escaped-id replacement reply fits output bound")

assert_equal(12, boundary[4]["id"], "session continues after boundary replies")
assert_equal({}, boundary[4]["result"], "ping after boundary replies")

puts "output_bound: PASS"
