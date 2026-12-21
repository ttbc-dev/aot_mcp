# frozen_string_literal: true

require_relative "session/request_tracker"

module RubyMCP
  # Session layer (M2): per-connection protocol state that sits between
  # the M1 transport-independent protocol core and the serving loop.
  # Request accounting lives here; lifecycle, registry, dispatch,
  # transport and composition are separate M2 modules.
  module Session
  end
end
