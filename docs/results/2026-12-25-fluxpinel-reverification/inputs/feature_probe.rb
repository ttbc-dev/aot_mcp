# frozen_string_literal: true

# Minimal Fluxpinel interpreter probes for the capabilities cited in the
# 2026-12-25 re-verification rationale. Run from the directory holding
# auto_target.rb with $LOAD_PATH including it.

$LOAD_PATH.unshift(__dir__)

def check(label)
  value = begin
    yield
  rescue Exception => e
    "#{e.class}: #{e.message}"
  end
  puts "#{label}: #{value.inspect}"
end

module AutoHost
  autoload :AutoTarget, "auto_target.rb"
end

check("eval") { eval("1+1") }
check("define_method") { Class.new { define_method(:x) { 42 } }.new.x }
check("method_missing") do
  Class.new do
    def method_missing(name, *_args)
      name == :foo ? 7 : super
    end
  end.new.foo
end
check("binding") { b = binding; eval("x = 5", b); eval("x", b) }
check("autoload") { AutoHost::AutoTarget::V }
require "psych"
check("psych.parse") { Psych.respond_to?(:parse) }
check("psych TreeBuilder") { defined?(Psych::TreeBuilder) }
check("psych Nodes") { defined?(Psych::Nodes) }
