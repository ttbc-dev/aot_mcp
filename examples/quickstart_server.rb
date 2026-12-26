# frozen_string_literal: true

# Independent multi-tool example consumer (M4-E public documentation).
# Same source runs on CRuby and compiles with the pinned Spinel:
#
#   ruby examples/quickstart_server.rb < examples/quickstart/session.jsonl
#
# stdout carries only MCP messages; exit status is the server result
# (0 clean EOF, 1 fatal I/O/write failure).

require_relative "../lib/ruby_mcp"
require_relative "quickstart/tools/add_tool"
require_relative "quickstart/tools/repeat_tool"

server = RubyMCP::Server.new(
  server_info: { "name" => "ruby-mcp-quickstart", "version" => RubyMCP::VERSION },
  instructions: "Independent multi-tool quickstart example"
)
server.register(AddTool::METADATA, AddTool.new)
server.register(RepeatTool::METADATA, RepeatTool.new)
server.seal
exit(server.serve_stdio)
