# frozen_string_literal: true

# Independently authored consumer tool for the M4-B public API contract
# test (issue #68). Returns a documented Payload::CallToolResult object
# instead of a plain CallToolResult-shaped Hash.
class PublicPayloadResultTool
  METADATA = {
    "name" => "payload_result",
    "description" => "Return a Payload::CallToolResult object",
    "inputSchema" => {
      "type" => "object",
      "properties" => {},
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => {
        "ok" => { "type" => "boolean" }
      },
      "required" => ["ok"],
      "additionalProperties" => false
    }
  }.freeze

  def call(_arguments)
    RubyMCP::Protocol::Payload.build_call_tool_result(
      content: [{ "type" => "text", "text" => "payload:ok" }],
      structured_content: { "ok" => true }
    )
  end
end
