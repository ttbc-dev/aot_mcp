# frozen_string_literal: true

# Comparison for repro_const_set_implicit_receiver.rb: the same dynamic-name
# const_set with an explicit self receiver compiles and raises
# NotImplementedError at run time (the documented behavior).
module M
  def self.set_name(name)
    self.const_set(name, Object)
  end
end

M.set_name("X")
puts M.const_defined?(:X)
