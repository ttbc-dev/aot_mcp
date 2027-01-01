# frozen_string_literal: true

# Independently authored consumer tool for the M4-B public API contract
# test (issue #68). Selects valid, invalid and error-returning result
# shapes so the test can assert the documented output-validation and
# error channels through public API calls only.
class PublicFaultTool
  METADATA = {
    "name" => "fault",
    "description" => "Exercise result validation and error channels",
    "inputSchema" => {
      "type" => "object",
      "properties" => {
        "mode" => { "type" => "string" }
      },
      "required" => ["mode"],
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

  attr_reader :calls

  def initialize
    @calls = 0
  end

  def call(arguments)
    @calls += 1
    mode = arguments["mode"]
    if mode == "ok"
      {
        "content" => [{ "type" => "text", "text" => "ok" }],
        "structuredContent" => { "ok" => true }
      }
    elsif mode == "mismatch"
      {
        "content" => [{ "type" => "text", "text" => "mismatch" }],
        "structuredContent" => { "ok" => "yes" }
      }
    elsif mode == "missing_structured"
      { "content" => [{ "type" => "text", "text" => "missing" }] }
    elsif mode == "malformed"
      { "content" => "not-an-array" }
    elsif mode == "non_text"
      {
        "content" => [
          { "type" => "image", "data" => "not-base64!", "mimeType" => "image/png" }
        ]
      }
    elsif mode == "raise"
      raise RuntimeError, "SECRET-CONSUMER-DETAIL"
    elsif mode == "explicit_error"
      {
        "content" => [{ "type" => "text", "text" => "tool reported error" }],
        "isError" => true
      }
    else
      {
        "content" => [{ "type" => "text", "text" => "unknown:#{mode}" }],
        "structuredContent" => { "ok" => false }
      }
    end
  end
end
