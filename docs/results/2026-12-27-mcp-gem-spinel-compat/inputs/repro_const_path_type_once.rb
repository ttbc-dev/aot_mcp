# Verifies #19976 single evaluation of a call parent in an ambiguous constant path.
# Expected (CRuby 4.0.10 and Spinel default / --int-overflow=promote):
#   M::A::Type
#   calls=1

module M
  class A
    class Type; end
  end
  class B
    class Type; end
  end
end

class Foo
  @calls = 0

  def self.token_class
    @calls += 1
    M.const_get("A")
  end

  def self.construct_defaults
    { type: token_class::Type }
  end

  def self.calls
    @calls
  end
end

value = Foo.construct_defaults[:type]
puts value
puts "calls=#{Foo.calls}"
