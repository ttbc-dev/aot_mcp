# frozen_string_literal: true

require_relative "schema/definition"

module RubyMCP
  # Schema declaration boundary (M1): the bounded JSON Schema 2020-12
  # subset declarations are validated against before registration —
  # see docs/protocol-core.md §8. Evaluation is M1-F; registration is
  # M2. No transport or session state lives here.
  module Schema
  end
end
