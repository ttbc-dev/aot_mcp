# frozen_string_literal: true

# Compat probe: `Module#const_get` name→constant resolution (regexp_parser
# bootstrap cluster). Blocker item 8 family.
module CompatN
  class K; end
end
puts CompatN.const_get("K")
