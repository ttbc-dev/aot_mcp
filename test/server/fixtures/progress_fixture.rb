# frozen_string_literal: true

# Library-backed progress fixture for issue #117 real-client evidence
# (pinned ruby-sdk client harness; not part of the public example
# server). Composes the actual AotMCP::Server with one context-aware
# tool that emits strictly increasing progress notifications for the
# active request's token before returning.

require_relative "../../../lib/aot_mcp"

class ProgressClientTool
  METADATA = {
    "name" => "progress_steps",
    "description" => "Emit count progress steps for the active token",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "count" => { "type" => "integer", "minimum" => 0 } },
      "required" => ["count"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments, context)
    count = arguments["count"]
    i = 0
    while i < count
      context.progress(i + 1, total: count, message: "step #{i + 1}")
      i += 1
    end
    { "content" => [{ "type" => "text", "text" => "done:#{count}" }] }
  end
end

server = AotMCP::Server.new(
  server_info: { "name" => "aot_mcp-progress-fixture", "version" => "0.1.0" },
  instructions: "Issue #117 progress fixture"
)
server.register(ProgressClientTool::METADATA, ProgressClientTool.new)
server.seal
exit(server.serve_stdio)
