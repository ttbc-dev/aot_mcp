# frozen_string_literal: true

# Independently authored consumer handler for the M2-D registry test
# (issue #43). Only a class with the fixed call(arguments) interface and
# its declaration metadata; no library, registry or dispatch code.
class EchoTool
  METADATA = {
    "name" => "echo",
    "description" => "Echo the text argument back",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    { "content" => [{ "type" => "text", "text" => "echo:#{arguments["text"]}" }] }
  end
end
