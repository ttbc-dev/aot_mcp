# frozen_string_literal: true

require_relative "aot_mcp/version"
require_relative "aot_mcp/protocol"
require_relative "aot_mcp/schema"
require_relative "aot_mcp/session"
require_relative "aot_mcp/session/lifecycle"
require_relative "aot_mcp/tool_registry"
require_relative "aot_mcp/handler_context"
require_relative "aot_mcp/tool_dispatch"
require_relative "aot_mcp/transport"
require_relative "aot_mcp/server"

# aot_mcp: an MCP library for Ruby, designed with simplicity, explicit
# behavior, and native compilation compatibility in mind.
#
# The M1 protocol core lives under AotMCP::Protocol (see
# docs/protocol-core.md); the public API is not frozen until M4.
module AotMCP
end
