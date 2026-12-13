# frozen_string_literal: true

# Compat probe: `Module#const_missing` hook dispatch. Recorded-unsupported
# construct; a native divergence here is expected evidence, not a
# regression in this repository.
module CompatM2
  def self.const_missing(name)
    "missing:#{name}"
  end
end
puts CompatM2::Nope
