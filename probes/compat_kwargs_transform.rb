# frozen_string_literal: true

# Compat probe: `new(**h.transform_keys(&:to_sym))` — boxed-symbol
# keyword splat. Finding S05.
class CompatKw
  def initialize(a:, b: 0)
    @a = a
    @b = b
  end

  def sum = @a + @b
end
h = { "a" => 3, "b" => 4 }
puts CompatKw.new(**h.transform_keys(&:to_sym)).sum
