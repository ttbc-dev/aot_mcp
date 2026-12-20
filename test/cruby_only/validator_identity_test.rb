# frozen_string_literal: true

# CRuby-only regression for the identity-keyed Hash rejection branch in
# RubyMCP::Schema::Validator (M1-F, issue #28). The pinned Spinel
# refuses to compile Hash#compare_by_identity (identity-keyed hashing
# is unsupported), so this test lives outside the product gate and is
# executed manually on CRuby only. Excluded from both runners by
# test/cruby_only/ and never compiled natively.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/schema"

Validator = RubyMCP::Schema::Validator
Invalid = RubyMCP::Schema::Validator::Invalid

def identity_rejection(instance, label)
  outcome = Validator.validate({ "type" => "object" }, instance)
  assert_equal(Invalid, outcome.class, "#{label}: Invalid")
  assert_equal(1, outcome.errors.length, "#{label}: one error")
  assert_equal("$", outcome.errors[0].instance_path, "#{label}: instance_path")
  assert_equal("$", outcome.errors[0].schema_path, "#{label}: schema_path")
  assert_equal(nil, outcome.errors[0].keyword, "#{label}: keyword nil")
  assert_equal("instance object must be a regular String-keyed Hash",
               outcome.errors[0].reason, "#{label}: reason")
end

# Duplicate string-equal keys (distinct String objects) under
# compare_by_identity: rejected before any copy/lookup could collapse them.
duplicate_keys = {}
duplicate_keys.compare_by_identity
first_key = "x".dup
second_key = "x".dup
duplicate_keys[first_key] = 1
duplicate_keys[second_key] = 2
identity_rejection(duplicate_keys, "identity hash with duplicate string keys")

# A unique-key identity hash is still outside the regular JSON-object
# domain and is rejected consistently (lookups must not silently use
# identity semantics).
unique_keys = {}
unique_keys.compare_by_identity
unique_keys["a".dup] = 1
unique_keys["b".dup] = 2
identity_rejection(unique_keys, "identity hash with unique string keys")

# Plain Hash input remains accepted.
assert_equal(RubyMCP::Schema::Validator::Valid,
             Validator.validate({ "type" => "object" }, { "a" => 1 }).class,
             "regular Hash still accepted")

puts "validator_identity: PASS"
