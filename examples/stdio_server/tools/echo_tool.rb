# frozen_string_literal: true

# Example consumer tool for the M2-G product stdio server (issue #46).
# Independently implemented: only a class with the fixed call(arguments)
# interface and its declaration metadata; it knows nothing about the
# library, registry, dispatch or transport.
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
