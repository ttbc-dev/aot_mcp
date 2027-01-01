# frozen_string_literal: true

# Library-backed opt-in logging fixture for issue #119 real-client and
# wire evidence (pinned ruby-sdk and authored wire driver; not part of
# the public example server). Composes the actual AotMCP::Server with
# logging: true and three tools exercising outbound notifications/message
# and handler failure recovery.

require_relative "../../../lib/aot_mcp"

class WireLogMessagesTool
  METADATA = {
    "name" => "log_messages",
    "description" => "Emit error and info log notifications before replying",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments, context)
    context.log("error", { "code" => 42, "note" => "hello" }, logger: "wire.logger")
    context.log("info", "plain")
    { "content" => [{ "type" => "text", "text" => "logged:log_messages" }] }
  end
end

class WireLogFailTool
  METADATA = {
    "name" => "log_fail",
    "description" => "Emit a critical log then raise a secret-bearing failure",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments, context)
    context.log("critical", ["a", 1])
    raise RuntimeError, "SECRET-WIRE-LOGGING-78654"
  end
end

class WireLogInvalidTool
  METADATA = {
    "name" => "log_invalid",
    "description" => "Attempt an invalid non-finite log data emission",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments, context)
    context.log("info", Float::NAN)
    { "content" => [{ "type" => "text", "text" => "unreachable" }] }
  end
end

server = AotMCP::Server.new(
  server_info: { "name" => "aot_mcp-logging-fixture", "version" => "0.1.0" },
  instructions: "Issue #119 logging fixture",
  logging: true
)
server.register(WireLogMessagesTool::METADATA, WireLogMessagesTool.new)
server.register(WireLogFailTool::METADATA, WireLogFailTool.new)
server.register(WireLogInvalidTool::METADATA, WireLogInvalidTool.new)
server.seal
exit(server.serve_stdio)
