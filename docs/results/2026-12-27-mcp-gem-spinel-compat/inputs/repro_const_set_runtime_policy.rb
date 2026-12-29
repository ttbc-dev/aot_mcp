# frozen_string_literal: true

# Probes the announced limited runtime-name const_set policy:
# const_set under a runtime name should be readable by const_get,
# const_defined?, and constants (written M::X may fail explicitly).
module M
end
name = "Dyn"
M.const_set(name, 123)
puts "const_get=#{M.const_get(name)}"
puts "const_defined=#{M.const_defined?(name)}"
puts "constants=#{M.constants.include?(name.to_sym)}"
