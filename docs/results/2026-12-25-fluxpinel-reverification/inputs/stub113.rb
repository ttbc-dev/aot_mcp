require "psych"
module Psych
  class TreeBuilder
    def initialize; end
    def start_sequence(*); end
    def end_sequence; end
    def start_mapping(*); end
    def end_mapping; end
  end unless defined?(Psych::TreeBuilder)
end
load ENV.fetch("MCP_SDK_STDIO_SERVER")
