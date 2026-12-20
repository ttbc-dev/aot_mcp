# frozen_string_literal: true

# Product contract test for class-object spoofing against the M1-F
# validator declaration gate (issue #28). Kept in its own entry point
# because the pinned Spinel compiler's whole-program inference loses
# Class#== for the outcome classes when a class with a singleton ==
# override shares a large test file; as a separate entry it compiles
# and runs on both CRuby and the pinned native compiler.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/schema"

Val = RubyMCP::Schema::Validator
Invalid = RubyMCP::Schema::Validator::Invalid
InvalidDefinition = RubyMCP::Schema::Validator::InvalidDefinition

# A user-controlled class object with singleton ==/equal? must not be
# able to impersonate Definition::Accepted (or any expected class) —
# identity comparison uses built-in class receivers' Object#equal?.
class AcceptedSpoof
  def self.==(_other)
    true
  end

  def self.equal?(_other)
    true
  end
end

outcome = Val.validate(AcceptedSpoof.new, {})
assert_equal(InvalidDefinition, outcome.class,
             "class ==/equal? spoof cannot impersonate Accepted")
assert_equal("invalid", outcome.kind, "class spoof reports malformed declaration")
assert_equal("$", outcome.path, "class spoof declaration path")

# A String subclass whose class object spoofs ==/equal? stays outside
# the JSON instance domain.
class SpoofClassString < String
  def self.==(_other)
    true
  end

  def self.equal?(_other)
    true
  end
end
outcome = Val.validate({}, SpoofClassString.new("x"))
assert_equal(Invalid, outcome.class, "class-spoofed String subclass is rejected")
assert_equal(1, outcome.errors.length, "class-spoofed String subclass one error")
assert_equal(nil, outcome.errors[0].keyword, "class-spoofed String subclass keyword nil")
assert_equal("instance contains a value outside the supported JSON domain",
             outcome.errors[0].reason, "class-spoofed String subclass reason")

puts "validator_spoof: PASS"
