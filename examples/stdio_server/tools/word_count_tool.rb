# frozen_string_literal: true

# Third example consumer tool (M2-G, issue #46), added from its own file
# to show that a new tool needs only a class plus one registration line in
# the consumer entry point — no edits to protocol, transport or registry
# code.
class WordCountTool
  METADATA = {
    "name" => "word_count",
    "description" => "Count whitespace-separated words in text",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    words = arguments["text"].split(" ")
    { "content" => [{ "type" => "text", "text" => "words:#{words.length}" }] }
  end
end
