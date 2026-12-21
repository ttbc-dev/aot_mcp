# frozen_string_literal: true

# Product contract test for the M2-G output bound enforcement (issue
# #46): a validated reply whose serialized form exceeds the transport's
# 8,388,608-byte output bound is replaced before writing with sanitized
# -32603 carrying the original ID, the oversized value is never written,
# and the session continues on the next frame. Runs on CRuby and the
# pinned native runtime.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"
require_relative "../../examples/stdio_server/tools/echo_tool"

Server = RubyMCP::Server
MAX_OUTPUT_BYTES = RubyMCP::Transport::Stdio::MAX_OUTPUT_BYTES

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
    { "content" => [{ "type" => "text", "text" => "x" * (MAX_OUTPUT_BYTES + 100) }] }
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

puts "output_bound: PASS"
