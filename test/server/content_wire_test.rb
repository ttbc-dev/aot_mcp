# frozen_string_literal: true

# Product boundary/wire contract test for v0.2.0-E content blocks (issue
# #116; ADR 0012). Exercises the real AotMCP::Server composition and
# Boundary seam: exact -32603 sanitized error channel for invalid,
# unsupported and over-bound handler content results, no partial
# serialization, output-bound replacement with the original request id,
# recovery after failures, outputSchema/structuredContent/isError
# semantics unchanged, tools-only capabilities and handler-result
# isolation for the new content block types.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Server = AotMCP::Server
Boundary = AotMCP::Protocol::Boundary
Payload = AotMCP::Protocol::Payload
Codec = AotMCP::Protocol::JSONCodec
MAX_OUTPUT_BYTES = AotMCP::Transport::Stdio::MAX_OUTPUT_BYTES

class ContentMemoryInput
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

class ContentMemoryOutput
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

def content_frame(hash)
  JSON.generate(hash) + "\n"
end

def content_call(id, mode)
  content_frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "tools/call",
    "params" => { "name" => "content", "arguments" => { "mode" => mode } }
  )
end

def structured_call(id, mode)
  content_frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "tools/call",
    "params" => { "name" => "structured", "arguments" => { "mode" => mode } }
  )
end

def content_ping(id)
  content_frame("jsonrpc" => "2.0", "id" => id, "method" => "ping")
end

def expected_mixed_content
  [
    { "type" => "text", "text" => "mixed text",
      "annotations" => { "audience" => ["user"], "priority" => 0.5 } },
    { "type" => "image", "data" => "Zg==", "mimeType" => "image/png",
      "_meta" => { "trace" => "img" } },
    { "type" => "audio", "data" => "Zm9v", "mimeType" => "audio/wav" },
    { "type" => "resource_link", "name" => "guide", "uri" => "file:///docs/guide.md",
      "mimeType" => "text/markdown", "size" => 7,
      "icons" => [{ "src" => "https://example.com/icon.png", "theme" => "dark" }] },
    { "type" => "resource",
      "resource" => { "uri" => "file:///docs/note.txt", "mimeType" => "text/plain",
                      "text" => "embedded text" },
      "annotations" => { "audience" => ["assistant"], "priority" => 1 } },
    { "type" => "resource",
      "resource" => { "uri" => "file:///docs/blob.bin", "blob" => "AAAA" } }
  ]
end

CONTENT_DECLARATION = {
  "name" => "content",
  "description" => "Return authored content block results",
  "inputSchema" => {
    "type" => "object",
    "properties" => { "mode" => { "type" => "string" } },
    "required" => ["mode"],
    "additionalProperties" => false
  }
}.freeze

STRUCTURED_CONTENT_DECLARATION = {
  "name" => "structured",
  "description" => "Return content blocks plus structuredContent",
  "inputSchema" => {
    "type" => "object",
    "properties" => { "mode" => { "type" => "string" } },
    "required" => ["mode"],
    "additionalProperties" => false
  },
  "outputSchema" => {
    "type" => "object",
    "properties" => { "ok" => { "type" => "boolean" } },
    "required" => ["ok"],
    "additionalProperties" => false
  }
}.freeze

class ContentWireHandler
  def call(arguments)
    mode = arguments["mode"]
    if mode == "mixed" || mode == "structured_ok"
      result = { "content" => expected_mixed_content }
      result["structuredContent"] = { "ok" => true } if mode == "structured_ok"
      result
    elsif mode == "structured_mismatch"
      { "content" => expected_mixed_content, "structuredContent" => { "ok" => "yes" } }
    elsif mode == "structured_missing"
      { "content" => expected_mixed_content }
    elsif mode == "error_exempt"
      { "content" => expected_mixed_content, "isError" => true }
    elsif mode == "invalid_shape"
      { "content" => [{ "type" => "image", "data" => "not-base64!", "mimeType" => "image/png" }] }
    elsif mode == "unsupported_member"
      { "content" => [{ "type" => "text", "text" => "bad", "futureMember" => true }] }
    elsif mode == "unknown_type"
      { "content" => [{ "type" => "video", "data" => "AAAA" }] }
    elsif mode == "over_blocks"
      blocks = []
      i = 0
      while i <= Payload::MAX_CONTENT_BLOCKS
        blocks << { "type" => "text", "text" => "" }
        i += 1
      end
      { "content" => blocks }
    elsif mode == "over_block"
      { "content" => [{ "type" => "text", "text" => "y" * Payload::MAX_CONTENT_BLOCK_BYTES }] }
    elsif mode == "over_total"
      empty_block_bytes = Codec.encode({ "type" => "text", "text" => "" }).bytesize
      text_length = Payload::MAX_CONTENT_BLOCK_BYTES - empty_block_bytes
      pad = "x" * text_length
      {
        "content" => [
          { "type" => "text", "text" => pad },
          { "type" => "text", "text" => pad },
          { "type" => "text", "text" => pad },
          { "type" => "text", "text" => pad }
        ]
      }
    elsif mode == "huge_meta"
      {
        "content" => expected_mixed_content,
        "_meta" => { "pad" => "z" * (MAX_OUTPUT_BYTES + 100) }
      }
    else
      { "content" => [] }
    end
  end
end

server = Server.new(server_info: { "name" => "content-wire", "version" => "1.0.0" })
server.register(CONTENT_DECLARATION, ContentWireHandler.new)
server.register(STRUCTURED_CONTENT_DECLARATION, ContentWireHandler.new)
server.seal

session_input =
  content_frame(
    "jsonrpc" => "2.0",
    "id" => 1,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "content-wire-test", "version" => "1.0" }
    }
  ) +
  content_frame("jsonrpc" => "2.0", "method" => "notifications/initialized") +
  content_call("mixed-id", "mixed") +
  content_call(2, "invalid_shape") +
  content_call(3, "unsupported_member") +
  content_call(4, "unknown_type") +
  content_call(5, "over_blocks") +
  content_call(6, "over_block") +
  content_call(7, "over_total") +
  content_ping(8) +
  structured_call(9, "structured_ok") +
  structured_call(10, "structured_mismatch") +
  structured_call(11, "structured_missing") +
  structured_call(12, "error_exempt") +
  content_call("bound-id", "huge_meta") +
  content_ping(13) +
  content_frame("jsonrpc" => "2.0", "id" => 14, "method" => "resources/list") +
  content_ping(15)

output = ContentMemoryOutput.new
status = server.serve_stdio(input: ContentMemoryInput.new(session_input), output: output)
assert_equal(0, status, "content wire session clean EOF status")
assert_equal(17, output.writes.length, "content wire reply count")

# Every write is one complete envelope plus exactly one LF; no partial
# or concatenated serialization.
output.writes.each_with_index do |write, index|
  assert(write.bytesize > 1, "write #{index} nonempty")
  assert_equal("\n", write.slice(write.bytesize - 1, 1), "write #{index} ends with LF")
  assert_equal(write.bytesize - 1, write.index("\n"), "write #{index} has one trailing LF")
end

replies = []
output.writes.each { |write| replies << JSON.parse(write) }

init = replies[0]
assert_equal(1, init["id"], "initialize exact id")
assert_equal({ "tools" => {} }, init["result"]["capabilities"],
             "content blocks do not add a resources capability")
assert_equal("content-wire", init["result"]["serverInfo"]["name"], "initialize server info")

mixed = replies[1]
assert_equal("mixed-id", mixed["id"], "mixed content exact string id")
assert_equal(expected_mixed_content, mixed["result"]["content"],
             "mixed content serialized exactly as validated")
assert_equal(false, mixed["result"].key?("isError"), "mixed result omits isError")
assert_equal(false, mixed.key?("error"), "mixed result has no error member")

def assert_content_error(reply, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(id, reply["id"], "#{label}: exact original id")
  assert_equal(false, reply.key?("result"), "#{label}: error reply has no result")
  assert_equal(true, reply["error"].is_a?(Hash), "#{label}: error object present")
  assert_equal(-32_603, reply["error"]["code"], "#{label}: sanitized -32603")
  assert_equal("Internal error", reply["error"]["message"], "#{label}: pinned message")
  assert_equal(false, reply["error"].key?("data"), "#{label}: no diagnostic data")
end

assert_content_error(replies[2], 2, "invalid base64 content result")
assert_equal(false, output.writes[2].include?("not-base64!"),
             "invalid base64 value never serialized")
assert_output = output.writes[2]
assert(!assert_output.include?("\"result\""), "invalid base64 wire has no partial result")

assert_content_error(replies[3], 3, "unsupported content member result")
assert_equal(false, output.writes[3].include?("futureMember"),
             "unsupported member name never serialized")

assert_content_error(replies[4], 4, "unknown content type result")
assert_equal(false, output.writes[4].include?("video"),
             "unknown content payload never serialized")

assert_content_error(replies[5], 5, "over MAX_CONTENT_BLOCKS result")
assert_equal(false, output.writes[5].include?("\"result\""),
             "over-block-count wire has no partial result")

assert_content_error(replies[6], 6, "over MAX_CONTENT_BLOCK_BYTES result")
assert_equal(false, output.writes[6].include?("yyyyyyyy"),
             "over-block bytes never serialized")

assert_content_error(replies[7], 7, "over MAX_CONTENT_TOTAL_BYTES result")
assert_equal(false, output.writes[7].include?("xxxxxxxx"),
             "over-total content bytes never serialized")

assert_equal(8, replies[8]["id"], "ping after content validation failures exact id")
assert_equal({}, replies[8]["result"], "session recovers after invalid content results")

structured_ok = replies[9]
assert_equal(9, structured_ok["id"], "structured content exact id")
assert_equal(expected_mixed_content, structured_ok["result"]["content"],
             "structured result preserves mixed content blocks")
assert_equal({ "ok" => true }, structured_ok["result"]["structuredContent"],
             "structuredContent conforming outputSchema accepted with mixed content")

assert_content_error(replies[10], 10, "structuredContent outputSchema mismatch")
assert_content_error(replies[11], 11, "missing structuredContent with outputSchema")

error_exempt = replies[12]
assert_equal(12, error_exempt["id"], "isError mixed result exact id")
assert_equal(true, error_exempt["result"]["isError"], "explicit isError preserved")
assert_equal(expected_mixed_content, error_exempt["result"]["content"],
             "isError result preserves mixed content blocks")
assert_equal(false, error_exempt["result"].key?("structuredContent"),
             "isError result exempt from outputSchema/conforming structuredContent")

bound = replies[13]
assert_content_error(bound, "bound-id", "output-bound replacement")
assert(output.writes[13].bytesize <= MAX_OUTPUT_BYTES + 1,
       "output-bound replacement fits 8 MiB wire bound")
assert_equal(false, output.writes[13].include?("zzzzzzzz"),
             "over-bound reply value never partially serialized")

assert_equal(13, replies[14]["id"], "ping after output-bound replacement exact id")
assert_equal({}, replies[14]["result"], "session recovers after output-bound replacement")

assert_equal(14, replies[15]["id"], "resources/list exact id")
assert_equal(-32_601, replies[15]["error"]["code"], "resources/list remains -32601")
assert_equal(false, replies[15].key?("result"), "resources/list has no result")

assert_equal(15, replies[16]["id"], "post-content ping exact id")
assert_equal({}, replies[16]["result"], "post-content ping result")

# --- Boundary exact error channel and retained-result isolation --------

class RetainingContentHandler < Boundary::Handler
  attr_reader :retained

  def initialize
    @retained = nil
  end

  def invoke(_name, _arguments)
    @retained = {
      "content" => [
        { "type" => "image", "data" => "Zg==", "mimeType" => "image/png" },
        { "type" => "resource_link", "name" => "guide", "uri" => "file:///docs/guide.md",
          "icons" => [{ "src" => "https://example.com/icon.png" }] },
        { "type" => "resource",
          "resource" => { "uri" => "file:///docs/note.txt", "text" => "embedded text" } }
      ],
      "structuredContent" => { "ok" => true }
    }
    @retained
  end
end

retaining = RetainingContentHandler.new
retaining_surface = Boundary::Surface.new(
  server_info: { "name" => "content-wire", "version" => "1.0.0" },
  tools: [
    { "name" => "retain",
      "inputSchema" => { "type" => "object", "properties" => {} } }
  ],
  handler: retaining
)
out = Boundary.handle_value(
  { "jsonrpc" => "2.0", "id" => "retain-id", "method" => "tools/call",
    "params" => { "name" => "retain" } },
  retaining_surface
)
assert_equal(Boundary::Reply, out.class, "retained content result reply")
before_json = out.json
decoded = JSON.parse(before_json)
assert_equal("retain-id", decoded["id"], "Boundary content result exact id")
assert_equal("Zg==", decoded["result"]["content"][0]["data"], "Boundary image data")
assert_equal("embedded text", decoded["result"]["content"][2]["resource"]["text"],
             "Boundary embedded text")
assert_equal(true, out.envelope["result"]["content"][0].frozen?,
             "Boundary reply content block deep frozen")
retaining.retained["content"][0]["data"] = "tampered"
retaining.retained["content"][1]["uri"] = "file:///tampered"
retaining.retained["content"][2]["resource"]["text"] = "tampered"
retaining.retained["structuredContent"]["ok"] = false
assert_equal(before_json, out.json, "retained content mutation cannot change Reply#json")
decoded_after = JSON.parse(out.json)
assert_equal("Zg==", decoded_after["result"]["content"][0]["data"],
             "retained image data unchanged in reply")
assert_equal(true, decoded_after["result"]["structuredContent"]["ok"],
             "retained structuredContent unchanged in reply")

class InvalidBoundaryContentHandler < Boundary::Handler
  def invoke(_name, _arguments)
    { "content" => [{ "type" => "image", "data" => "not-base64!", "mimeType" => "image/png" }] }
  end
end
invalid_surface = Boundary::Surface.new(
  server_info: { "name" => "content-wire", "version" => "1.0.0" },
  tools: [
    { "name" => "invalid",
      "inputSchema" => { "type" => "object", "properties" => {} } }
  ],
  handler: InvalidBoundaryContentHandler.new
)
invalid_out = Boundary.handle_value(
  { "jsonrpc" => "2.0", "id" => "invalid-id", "method" => "tools/call",
    "params" => { "name" => "invalid" } },
  invalid_surface
)
invalid_decoded = JSON.parse(invalid_out.json)
assert_content_error(invalid_decoded, "invalid-id", "Boundary invalid content result")
assert_equal(false, invalid_out.json.include?("not-base64!"),
             "Boundary invalid content value never on the wire")

puts "content_wire: PASS"
