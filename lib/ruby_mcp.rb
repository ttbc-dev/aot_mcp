# frozen_string_literal: true

require_relative "ruby_mcp/version"
require_relative "ruby_mcp/protocol"
require_relative "ruby_mcp/schema"
require_relative "ruby_mcp/session"
require_relative "ruby_mcp/session/lifecycle"
require_relative "ruby_mcp/tool_registry"
require_relative "ruby_mcp/tool_dispatch"
require_relative "ruby_mcp/transport"
require_relative "ruby_mcp/server"

# ruby-mcp: an MCP library for Ruby, designed with simplicity, explicit
# behavior, and native compilation compatibility in mind.
#
# The M1 protocol core lives under RubyMCP::Protocol (see
# docs/protocol-core.md); the public API is not frozen until M4.
module RubyMCP
end
