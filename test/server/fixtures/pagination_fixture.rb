# frozen_string_literal: true

# Pagination wire/server fixture for issue #115 real-client evidence.
# Exposes seven static tools in insertion order with server page_size 2
# so the pinned ruby-sdk exercises multi-page tools/list iteration over
# stdio. Library-backed: compiled/run on CRuby and pinned Spinel.

require_relative "../../../lib/aot_mcp"

class PaginationFixtureTool
  def initialize(name)
    @name = name
  end

  def call(arguments)
    value = arguments["value"]
    value = "none" if value.nil?
    { "content" => [{ "type" => "text", "text" => "#{@name}:#{value}" }] }
  end
end

names = %w[alpha beta gamma delta epsilon zeta eta]
server = AotMCP::Server.new(
  server_info: { "name" => "aot_mcp-pagination-fixture", "version" => "0.1.0" },
  page_size: 2
)
i = 0
while i < names.length
  name = names[i]
  server.register(
    {
      "name" => name,
      "description" => "Pagination fixture tool #{name}",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "value" => { "type" => "string" } },
        "additionalProperties" => false
      }
    },
    PaginationFixtureTool.new(name)
  )
  i += 1
end
server.seal
exit(server.serve_stdio)
