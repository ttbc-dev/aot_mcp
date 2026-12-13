# frozen_string_literal: true

# Compat probe: `define_singleton_method`. Blocker item 10.
class CompatSingleton
end
CompatSingleton.define_singleton_method(:hi) { "hi" }
puts CompatSingleton.hi
