# frozen_string_literal: true

require_relative "schema/definition"
require_relative "schema/validator"

module RubyMCP
  # Schema declaration boundary (M1-E) and bounded instance validation
  # (M1-F) for the JSON Schema 2020-12 subset pinned by
  # docs/protocol-core.md §8. Registration, dispatch and protocol error
  # mapping are M1-G/M1-H/M2 responsibilities; no transport or session
  # state lives here.
  module Schema
  end
end
