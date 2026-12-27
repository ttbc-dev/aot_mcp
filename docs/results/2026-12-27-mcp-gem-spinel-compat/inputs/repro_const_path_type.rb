module M
  class A
    class Type; end
  end
  class B
    class Type; end
  end
end
class Foo
  def self.token_class
    M.const_get("A")
  end
  def self.construct_defaults
    { type: token_class::Type }
  end
end
puts Foo.construct_defaults[:type]
