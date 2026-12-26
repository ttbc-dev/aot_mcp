# frozen_string_literal: true

# Independently authored consumer tool for the public quickstart example.
# Shows bounded string/integer input validation through the declaration.
class RepeatTool
  METADATA = {
    "name" => "repeat",
    "description" => "Repeat text a bounded number of times",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "text" => { "type" => "string", "minLength" => 1 },
        "count" => { "type" => "integer", "minimum" => 1, "maximum" => 10 }
      },
      "required" => ["text", "count"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    text = arguments["text"]
    count = arguments["count"]
    result = ""
    index = 0
    while index < count
      result += text
      index += 1
    end
    { "content" => [{ "type" => "text", "text" => "repeat:#{result}" }] }
  end
end
