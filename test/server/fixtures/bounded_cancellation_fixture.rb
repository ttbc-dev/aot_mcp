# frozen_string_literal: true

# Library-backed bounded execution fixture for issue #118 real-client
# evidence (pinned ruby-sdk cancellation harness; not part of the public
# example server). Composes the actual AotMCP::Server in :bounded mode
# with one context-aware tool that cooperatively observes cancellation and
# appends harness-visible marker lines to a path supplied in the fixture
# environment. The server suppresses the terminal reply when cancellation
# is observed; the marker proves the server-side handler observed it.

require_relative "../../../lib/aot_mcp"

class BoundedCancelFixtureTool
  METADATA = {
    "name" => "slow_cancel",
    "description" => "Wait cooperatively for cancellation",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "label" => { "type" => "string" } }
    }
  }.freeze

  def call(arguments, context)
    marker = ENV["AOT_MCP_CANCEL_MARKER"]
    append_marker(marker, "started")
    until context.cancelled?
      sleep 0.002
    end
    append_marker(marker, "observed")
    {
      "content" => [
        { "type" => "text", "text" => "slow-cancel:#{arguments["label"]}" }
      ]
    }
  end

  private

  def append_marker(path, line)
    return if path.nil? || path.empty?

    File.open(path, "a") do |file|
      file.puts(line)
    end
    nil
  rescue StandardError
    nil
  end
end

server = AotMCP::Server.new(
  server_info: { "name" => "aot_mcp-cancel-fixture", "version" => "0.1.0" },
  instructions: "Issue #118 bounded cancellation fixture",
  execution: :bounded
)
server.register(BoundedCancelFixtureTool::METADATA, BoundedCancelFixtureTool.new)
server.seal
exit(server.serve_stdio)
