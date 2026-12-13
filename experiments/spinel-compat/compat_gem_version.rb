# frozen_string_literal: true

# Compat probe: `Gem::Version` comparison (regexp_parser version lookup).
# Blocker item 8 family.
puts Gem::Version.new("1.2.3") > Gem::Version.new("1.2.0")
