# frozen_string_literal: true

# Compat probe: `Class.new(parent) { … }` with an instance method defined in
# the block — the `Tool#define` shape. Blocker item 10.
k = Class.new(String) do
  def greet
    "g:" + self
  end
end
puts k.new("x").greet
