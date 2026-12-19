# frozen_string_literal: true

# CRuby-only regression coverage for declaration-domain anti-spoofing
# paths that cannot be expressed under Spinel (M1-E, issue #27):
#
# - singleton method definitions on plain instances — Spinel rejects
#   per-object method tables at compile time, so `def h.each` cannot
#   appear in a natively compiled test file;
# - a compare_by_identity hash carrying string-equal-but-distinct keys —
#   under Spinel an identity-keyed hash may only be a receiver, never a
#   value, so it cannot be passed to declare.
#
# Both behaviors are documented as live boundary behavior in
# docs/results/2026-12-19-m1-e-schema-declaration.md. This entry is
# excluded from the product gate by convention (tools/test_discovery.rb,
# issue #24): it is never compiled natively and reports as explicitly
# excluded. Run it by hand:
#
#   ruby -I lib test/cruby_only/declaration_domain_spoofing_test.rb
#
# It prints "declaration_domain_spoofing: PASS" only after every
# assertion holds — the same sentinel contract as product entries.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/protocol/json_codec"
require_relative "../../lib/ruby_mcp/schema/definition"

Def = RubyMCP::Schema::Definition
Accepted = RubyMCP::Schema::Definition::Accepted
Invalid = RubyMCP::Schema::Definition::Invalid
Unsupported = RubyMCP::Schema::Definition::Unsupported

def declare(value)
  Def.declare(value)
end

# A singleton `each` on a plain Hash cannot hide members: the copy pass
# iterates with the bound Hash#each, so a hidden $ref still surfaces as
# Unsupported at its own path.
h = { "$ref" => "#/defs" }
def h.each; end
o = declare(h)
assert_equal(Unsupported, o.class, "singleton each cannot hide a $ref member")
assert_equal("$.$ref", o.path, "hidden $ref still reports its own path")

# Singleton `encoding`/`valid_encoding?` on a plain String cannot forge
# a rejection or poison the copy: the domain gate binds the real
# String methods, so the member is read as its true value.
# .dup: the literal is frozen under frozen_string_literal and a frozen
# object cannot take a singleton method definition.
s = "object".dup
def s.encoding
  raise "do not call me"
end
def s.valid_encoding?
  false
end
o = declare({ "type" => s })
assert_equal(Accepted, o.class, "singleton encoding override is inert")

# A compare_by_identity hash can store two keys with equal string
# content; an ordinary-hash copy would collapse them and silently drop
# a member. The copy pass counts yielded pairs and rejects the shrink
# as outside the JSON domain — a decoded JSON object never carries
# equal-content duplicate keys.
cbi = {}.compare_by_identity
cbi["a".dup] = { "type" => "string" }
cbi["a".dup] = { "type" => "integer" }
o = declare({ "type" => "object", "properties" => cbi })
assert_equal(Invalid, o.class,
             "compare_by_identity duplicate keys are rejected, not collapsed")

puts "declaration_domain_spoofing: PASS"
