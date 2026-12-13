# frozen_string_literal: true

# Compat probe: namespaced `module Holder; autoload :FooA, ...; end` plus a
# ConstantPath read `Holder::FooA` — the SDK's exact autoload shape.
module Holder
  autoload :FooA, File.expand_path("fixtures/holder_foo", __dir__)
end
puts Holder::FooA.hi
puts Holder::FooA.new.class
