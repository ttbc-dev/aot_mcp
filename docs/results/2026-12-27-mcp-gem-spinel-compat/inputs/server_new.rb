# frozen_string_literal: true

require "mcp"

server = MCP::Server.new(name: "probe", version: "1.0.0")
puts "server_name=#{server.name} server_version=#{server.version}"
