# frozen_string_literal: true

# Autoload fixture: defines the namespaced constant compat_autoload_namespaced
# asks for, matching the SDK's `module MCP; autoload :X, "mcp/x"; end` shape.
module Holder
  class FooA
    def self.hi
      "ns-autoload-hi"
    end
  end
end
