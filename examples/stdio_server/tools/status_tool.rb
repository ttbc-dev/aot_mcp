# frozen_string_literal: true

# Example consumer tool for the M2-G product stdio server (issue #46).
# Declares an outputSchema and returns structured content, demonstrating
# the optional structured-result channel through the library boundary.
class StatusTool
  METADATA = {
    "name" => "status",
    "description" => "Report example server status with structured content",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => {
        "status" => { "type" => "string" },
        "server" => { "type" => "string" }
      },
      "required" => ["status", "server"]
    }
  }.freeze

  def call(_arguments)
    {
      "content" => [{ "type" => "text", "text" => "status:ok" }],
      "structuredContent" => { "status" => "ok", "server" => "ruby-mcp-example" }
    }
  end
end
