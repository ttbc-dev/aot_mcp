# frozen_string_literal: true

require_relative "protocol/json_codec"
require_relative "protocol/envelope"
require_relative "protocol/payload"
require_relative "protocol/boundary"

module RubyMCP
  # Protocol core layer (M1): pure functions over parsed JSON values —
  # the value codec, message classification/validation, method payload
  # contracts, the schema machinery defined by docs/protocol-core.md,
  # and the transport-independent boundary that composes them
  # (docs/protocol-boundary.md). No transport, framing, or session
  # state lives here (M2 owns those).
  module Protocol
  end
end
