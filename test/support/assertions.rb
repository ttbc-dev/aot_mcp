# frozen_string_literal: true

# Shared plain-Ruby assertions for product test entry points
# (issue #24). No test framework — the framework must never become a
# product dependency. Loaded by every test/**/*_test.rb via
# require_relative; this file must stay compilable under Spinel
# (AGENTS.md): literal-class rescue operands only, no metaprogramming,
# no reflection-driven helpers.

# Raise unless +condition+ is truthy.
def assert(condition, label)
  raise "assertion failed: #{label}" unless condition
end

# Raise if +condition+ is truthy.
def refute(condition, label)
  raise "assertion failed: #{label} (expected falsey, got #{condition.inspect})" if condition
end

# Raise unless +actual+ == +expected+.
def assert_equal(expected, actual, label)
  return if expected == actual

  raise "assertion failed: #{label} (expected #{expected.inspect}, got #{actual.inspect})"
end

# Raise unless the block raises exactly +expected_class+. The rescue
# operand is the literal Exception class — a variable rescue operand
# and is_a?/=== against a variable class operand are unreliable under
# the pinned Spinel (AGENTS.md); the type check below is an ordinary
# class == comparison instead. Returns the rescued exception so a test
# can assert on the message.
def assert_raises(expected_class, label)
  begin
    yield
  rescue Exception => e
    unless e.class == expected_class
      raise "assertion failed: #{label} (raised #{e.class}: #{e.message}; expected #{expected_class})"
    end
    return e
  end
  raise "assertion failed: #{label} (nothing raised; expected #{expected_class})"
end
