# frozen_string_literal: true

require_relative "transport/stdio"

module RubyMCP
  # Transport layer (M2): bounded byte framing and wire I/O, separate from
  # protocol core and session/registry/dispatch state.
  module Transport
  end
end
