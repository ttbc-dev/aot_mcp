# frozen_string_literal: true

# Independently authored consumer tool for the M4-B public API contract
# test (issue #68). Declares an outputSchema and returns conforming
# structuredContent alongside the text content block.
class PublicReportTool
  METADATA = {
    "name" => "report",
    "description" => "Summarize a list of numbers",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "numbers" => {
          "type" => "array",
          "items" => { "type" => "number" }
        }
      },
      "required" => ["numbers"],
      "additionalProperties" => false
    },
    "outputSchema" => {
      "type" => "object",
      "properties" => {
        "count" => { "type" => "integer", "minimum" => 0 },
        "total" => { "type" => "number" }
      },
      "required" => ["count", "total"],
      "additionalProperties" => false
    }
  }.freeze

  attr_reader :arguments_seen

  def initialize
    @arguments_seen = []
  end

  def call(arguments)
    @arguments_seen << arguments
    numbers = arguments["numbers"]
    total = 0
    numbers.each { |number| total += number }
    {
      "content" => [{ "type" => "text", "text" => "count:#{numbers.length}" }],
      "structuredContent" => { "count" => numbers.length, "total" => total }
    }
  end
end
