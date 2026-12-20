# frozen_string_literal: true

require_relative "protocol/json_codec"
require_relative "protocol/envelope"
require_relative "protocol/payload"

module RubyMCP
  # Protocol core layer (M1): pure functions over parsed JSON values —
  # the value codec, message classification/validation, and schema
  # machinery defined by docs/protocol-core.md. No transport, framing,
  # or session state lives here (M2 owns those).
  module Protocol
  end
end
