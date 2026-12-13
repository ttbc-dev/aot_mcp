# frozen_string_literal: true

# Compat probe: `Set#select` — an ambient-b3719ce6 packaged-smoke
# regression (`NoMethodError`) is recorded in the devflow spike; this
# simple shape is the minimal parity check.
require "set"
s = Set.new([1, 2, 3]).select { |x| x > 1 }
puts s.class
puts s.inspect
