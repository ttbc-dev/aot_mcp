# frozen_string_literal: true

# M4-E public documentation example test (issue #71).
#
# Exercises the independently authored multi-tool quickstart example's
# tool classes through the documented v0.x public API only
# (docs/api-reference.md): RubyMCP::Server, static registration,
# schema-validated dispatch, structured content and in-band argument
# errors. The same source is compiled and run under pinned Spinel by the
# native product-test gate.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"
require_relative "../../examples/quickstart/tools/add_tool"
require_relative "../../examples/quickstart/tools/repeat_tool"

class QuickstartMemoryInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @bytes.force_encoding(Encoding::BINARY)
    @offset = 0
  end

  def readpartial(max_bytes)
    raise EOFError, "end of input" if @offset >= @bytes.bytesize

    remaining = @bytes.bytesize - @offset
    size = remaining < max_bytes ? remaining : max_bytes
    chunk = @bytes.slice(@offset, size)
    @offset += size
    chunk
  end
end

class QuickstartMemoryOutput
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

def quickstart_frame(hash)
  JSON.generate(hash) + "\n"
end

server = RubyMCP::Server.new(
  server_info: { "name" => "ruby-mcp-quickstart", "version" => RubyMCP::VERSION },
  instructions: "Independent multi-tool quickstart example"
)
server.register(AddTool::METADATA, AddTool.new)
server.register(RepeatTool::METADATA, RepeatTool.new)
server.seal

session = [
  quickstart_frame(
    "jsonrpc" => "2.0", "id" => 1, "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "quickstart-test", "version" => "1.0" }
    }
  ),
  quickstart_frame("jsonrpc" => "2.0", "method" => "notifications/initialized"),
  quickstart_frame("jsonrpc" => "2.0", "id" => 2, "method" => "tools/list"),
  quickstart_frame(
    "jsonrpc" => "2.0", "id" => 3, "method" => "tools/call",
    "params" => { "name" => "add", "arguments" => { "a" => 2, "b" => 3 } }
  ),
  quickstart_frame(
    "jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
    "params" => { "name" => "repeat", "arguments" => { "text" => "ab", "count" => 3 } }
  ),
  quickstart_frame(
    "jsonrpc" => "2.0", "id" => 5, "method" => "tools/call",
    "params" => { "name" => "add", "arguments" => { "a" => "not-a-number", "b" => 2 } }
  )
].join

output = QuickstartMemoryOutput.new
status = server.serve_stdio(input: QuickstartMemoryInput.new(session), output: output)
assert_equal(0, status, "quickstart server exits 0 on clean EOF")
assert_equal(5, output.writes.length, "quickstart writes one reply per request")

replies = output.writes.map { |write| JSON.parse(write) }
assert_equal(1, replies[0]["id"], "initialize reply id")
assert_equal("2025-11-25", replies[0].dig("result", "protocolVersion"), "initialize protocol version")
assert_equal(
  { "name" => "ruby-mcp-quickstart", "version" => RubyMCP::VERSION },
  replies[0].dig("result", "serverInfo"),
  "initialize serverInfo uses RubyMCP::VERSION"
)
assert_equal(
  ["add", "repeat"],
  replies[1].dig("result", "tools").map { |tool| tool["name"] },
  "tools/list returns both statically registered quickstart tools"
)
assert_equal(
  "sum:5",
  replies[2].dig("result", "content", 0, "text"),
  "add returns text content"
)
assert_equal(
  { "sum" => 5 },
  replies[2].dig("result", "structuredContent"),
  "add returns schema-validated structuredContent"
)
assert_equal(
  "repeat:ababab",
  replies[3].dig("result", "content", 0, "text"),
  "repeat returns bounded repeated text"
)
assert_equal(true, replies[4].dig("result", "isError"), "invalid add arguments map in-band")
assert(
  replies[4].dig("result", "content", 0, "text").include?("Invalid arguments for tool add"),
  "invalid add arguments name the tool and schema path"
)

puts "quickstart_example: PASS"
