# frozen_string_literal: true

# Independently authored consumer handler for the M2-D registry test
# (issue #43): a third class added without touching library internals.
class ShoutTool
  METADATA = {
    "name" => "shout",
    "description" => "Upcase a string and add a bang",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    },
    "annotations" => { "readOnlyHint" => true }
  }.freeze

  def call(arguments)
    { "content" => [{ "type" => "text", "text" => "shout:#{arguments["text"].upcase}!" }] }
  end
end
