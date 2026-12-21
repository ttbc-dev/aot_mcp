# frozen_string_literal: true

# Library-backed wire fixture for the M2-H authored wire driver
# (issue #47). Composes the actual RubyMCP::Server product composition
# with fixture consumer tools that make wire-level properties externally
# observable: an invocation counter (returns "calls:N"), a structured
# tool (outputSchema), a slow tool (fixed 1.5 s work for the ping-gate
# measurement and the cancellation race), a raising tool (sanitization and
# stdout/stderr isolation) and an invalid-result tool (-32603 channel).
#
# The fixture is compiled and run natively by `make wire-test`; stdout
# carries only MCP messages, exit status is the server's result.

require_relative "../../../lib/ruby_mcp"

class WireEchoTool
  METADATA = {
    "name" => "echo",
    "description" => "Echo the text argument back",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    { "content" => [{ "type" => "text", "text" => "echo:#{arguments["text"]}" }] }
  end
end

class WireCountingTool
  METADATA = {
    "name" => "counting",
    "description" => "Return how many times this tool was invoked",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def initialize
    @count = 0
  end

  def call(_arguments)
    @count += 1
    { "content" => [{ "type" => "text", "text" => "calls:#{@count}" }] }
  end
end

class WireStructuredTool
  METADATA = {
    "name" => "structured",
    "description" => "Return a validated structured result",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => {
        "status" => { "type" => "string" },
        "server" => { "type" => "string" }
      },
      "required" => ["status", "server"]
    }
  }.freeze

  def call(_arguments)
    {
      "content" => [{ "type" => "text", "text" => "structured:ok" }],
      "structuredContent" => { "status" => "ok", "server" => "wire-fixture" }
    }
  end
end

class WireSlowTool
  METADATA = {
    "name" => "slow",
    "description" => "Hold the synchronous handler for 1.5 seconds",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments)
    sleep(1.5)
    { "content" => [{ "type" => "text", "text" => "slow:done" }] }
  end
end

class WireRaisingTool
  METADATA = {
    "name" => "raising",
    "description" => "Raise a RuntimeError carrying secret text",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments)
    raise RuntimeError, "SECRET-WIRE-98765"
  end
end

class WireBadResultTool
  METADATA = {
    "name" => "bad_result",
    "description" => "Return an unsupported content block",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments)
    { "content" => [{ "type" => "image", "data" => "Zm9v", "mimeType" => "text/plain" }] }
  end
end

server = RubyMCP::Server.new(
  server_info: { "name" => "ruby-mcp-wire-fixture", "version" => "0.1.0" },
  instructions: "M2-H wire fixture"
)
server.register(WireEchoTool::METADATA, WireEchoTool.new)
server.register(WireCountingTool::METADATA, WireCountingTool.new)
server.register(WireStructuredTool::METADATA, WireStructuredTool.new)
server.register(WireSlowTool::METADATA, WireSlowTool.new)
server.register(WireRaisingTool::METADATA, WireRaisingTool.new)
server.register(WireBadResultTool::METADATA, WireBadResultTool.new)
server.seal
exit(server.serve_stdio)
