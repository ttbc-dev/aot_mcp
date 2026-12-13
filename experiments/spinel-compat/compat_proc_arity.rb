# frozen_string_literal: true

# Compat probe: `Proc#arity` (probe-verified supported in the spike;
# kept as a regression sentinel for the parameters-reflection family).
puts proc { |a, b| }.arity
