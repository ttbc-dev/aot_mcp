# frozen_string_literal: true

# Compat probe: interpolated `require_relative` (regexp_parser's `Dir[]` +
# dynamic require bootstrap shape). Blocker item 8 family.
name = "holder_foo"
require_relative "fixtures/#{name}"
puts Holder::FooA.hi
