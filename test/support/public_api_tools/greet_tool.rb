# frozen_string_literal: true

# Independently authored consumer tool for the M4-B public API contract
# test (issue #68). Uses only the documented handler shape: a class with
# a single public call(arguments) method and a metadata declaration.
class PublicGreetTool
  METADATA = {
    "name" => "greet",
    "description" => "Greet one person by name",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "name" => { "type" => "string", "minLength" => 1 }
      },
      "required" => ["name"],
      "additionalProperties" => false
    }
  }.freeze

  attr_reader :arguments_seen

  def initialize
    @arguments_seen = []
  end

  def call(arguments)
    @arguments_seen << arguments
    {
      "content" => [{ "type" => "text", "text" => "hello, #{arguments["name"]}" }]
    }
  end
end
