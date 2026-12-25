require "psych"
module Psych
  class TreeBuilder
    def initialize; end
    def start_sequence(*); end
    def end_sequence; end
    def start_mapping(*); end
    def end_mapping; end
  end unless defined?(Psych::TreeBuilder)
end
require "mcp"
class ExampleTool < MCP::Tool
  description "adds two numbers"
  input_schema(properties: { a: { type: "number" }, b: { type: "number" } }, required: ["a", "b"])
  class << self
    def call(a:, b:)
      MCP::Tool::Response.new([{ type: "text", text: "sum=#{a + b}" }])
    end
  end
end
server = MCP::Server.new(name: "example_server", version: "1.0.0", tools: [ExampleTool])
transport = MCP::Server::Transports::StdioTransport.new(server)
transport.open
