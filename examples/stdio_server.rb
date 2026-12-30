# frozen_string_literal: true

# Minimal documented consumer entry point for the M2-G product stdio
# server (issue #46). Same source on stock CRuby and compiled by the
# pinned Spinel (docs/pins/toolchain.json); public API is provisional
# until M4. Launch commands are in README.md and
# docs/server-composition.md.
#
#   ruby examples/stdio_server.rb
#
# stdout carries only MCP messages; exit status is the server's result
# (0 clean EOF, 1 fatal I/O/write failure).

require_relative "../lib/aot_mcp"
require_relative "stdio_server/tools/echo_tool"
require_relative "stdio_server/tools/status_tool"
require_relative "stdio_server/tools/word_count_tool"

server = AotMCP::Server.new(
  server_info: { "name" => "aot_mcp-example", "version" => AotMCP::VERSION },
  instructions: "Provisional aot_mcp example server"
)
server.register(EchoTool::METADATA, EchoTool.new)
server.register(StatusTool::METADATA, StatusTool.new)
server.register(WordCountTool::METADATA, WordCountTool.new)
server.seal
exit(server.serve_stdio)
