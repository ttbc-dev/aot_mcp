# frozen_string_literal: true

# Compat probe: top-level `autoload` resolves and runs its file at first
# constant reference. Blocker item 1 (recorded: autoload never resolves).
autoload :FooTop, File.expand_path("fixtures/foo_top", __dir__)
puts FooTop.hi
