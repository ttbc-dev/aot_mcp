# frozen_string_literal: true

# Independently authored consumer handler for the M2-D registry test
# (issue #43). Declares an optional outputSchema and returns structured
# content; it knows nothing about the registry.
class SumTool
  METADATA = {
    "name" => "sum",
    "description" => "Sum a JSON array of numbers",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "numbers" => { "type" => "array", "items" => { "type" => "number" } }
      },
      "required" => ["numbers"],
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => { "total" => { "type" => "number" } },
      "required" => ["total"]
    }
  }.freeze

  def call(arguments)
    total = 0
    arguments["numbers"].each { |number| total += number }
    {
      "content" => [{ "type" => "text", "text" => "sum:#{total}" }],
      "structuredContent" => { "total" => total }
    }
  end
end
