# frozen_string_literal: true

# Independently authored consumer tool for the public quickstart example.
# Uses only the documented handler shape: a plain class with one public
# call(arguments) method and a declaration Hash.
class AddTool
  METADATA = {
    "name" => "add",
    "description" => "Add two numbers and return structured content",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "a" => { "type" => "number" },
        "b" => { "type" => "number" }
      },
      "required" => ["a", "b"],
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => {
        "sum" => { "type" => "number" }
      },
      "required" => ["sum"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    sum = arguments["a"] + arguments["b"]
    {
      "content" => [{ "type" => "text", "text" => "sum:#{sum}" }],
      "structuredContent" => { "sum" => sum }
    }
  end
end
