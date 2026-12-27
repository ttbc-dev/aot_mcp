# Minimal reproducer: a program requiring json that uses Method reflection
# triggers Spinel's refusal of `load` inside the bundled json package.
require "json"

class Handler
  def call(arguments)
    arguments
  end
end

method = Kernel.instance_method(:public_method).bind(Handler.new).call(:call)
puts method.arity
