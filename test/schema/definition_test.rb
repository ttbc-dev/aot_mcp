# frozen_string_literal: true

# Product contract test for RubyMCP::Schema::Definition (M1-E,
# issue #27). Re-derives the declaration-subset cases the M1-A contract
# pinned — docs/protocol-core.md §8, pc-sch-* — as assertions against
# the product declaration boundary. Every expectation is an authored
# literal; case labels cite the pc-* ids.
#
# Outcome classes: Accepted (carries a deep-frozen, module-owned copy),
# Invalid (malformed — path + reason), Unsupported (valid-but-outside-
# subset — path + reason). The two failure classes are asserted
# separately: silently treating an unsupported declaration as invalid —
# or accepting it — are both contract violations.

require "json"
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

# --- Acceptance: minimal, nested, every supported keyword (positive) ---

assert_equal(Accepted, declare({}).class, "empty schema object accepted")
assert_equal(Accepted, declare({ "type" => "object" }).class,
             "minimal object schema accepted (pc-sch-root basis)")
assert_equal(Accepted, declare({ "type" => "array", "items" => { "type" => "string" } }).class,
             "array + single-schema items accepted")
assert_equal(Accepted, declare({ "type" => ["string", "null"] }).class,
             "type union accepted")
assert_equal(Accepted, declare({ "enum" => [1, "two", nil, true, { "k" => [1] }] }).class,
             "enum of JSON values accepted")
assert_equal(Accepted, declare({ "const" => { "fixed" => [1.5, nil] } }).class,
             "const accepted")
assert_equal(Accepted, declare({ "type" => "integer", "minimum" => 0, "maximum" => 10 }).class,
             "minimum/maximum accepted")
assert_equal(Accepted, declare({ "type" => "number", "minimum" => 1.5, "maximum" => 2.5e3 }).class,
             "float bounds accepted")
assert_equal(Accepted, declare({ "type" => "string", "minLength" => 1, "maxLength" => 64 }).class,
             "minLength/maxLength accepted")
assert_equal(Accepted, declare({ "type" => "string", "minLength" => 1.0, "maxLength" => 64.0 }).class,
             "integral-float counts accepted (JSON Schema integer semantics)")
assert_equal(Accepted, declare({ "type" => "array", "minItems" => 0.0, "maxItems" => 2.0 }).class,
             "integral-float minItems/maxItems accepted")
assert_equal(Accepted, declare({ "type" => "array", "minItems" => 0, "maxItems" => 3 }).class,
             "minItems/maxItems accepted")
assert_equal(Accepted, declare({ "type" => "object", "additionalProperties" => false }).class,
             "additionalProperties:false accepted (pc-sch-boolean)")
assert_equal(Accepted, declare({ "type" => "object", "additionalProperties" => true }).class,
             "additionalProperties:true accepted")
assert_equal(Accepted, declare({ "type" => "object",
                                 "additionalProperties" => { "type" => "integer" } }).class,
             "additionalProperties as subschema accepted")
assert_equal(Accepted, declare({ "properties" => { "x" => true, "y" => false } }).class,
             "boolean schemas in properties positions accepted")
assert_equal(Accepted, declare({ "items" => false }).class,
             "boolean schema in items position accepted")
assert_equal(Accepted, declare({ "items" => true }).class,
             "unrestricted items:true accepted")
assert_equal(Accepted, declare({ "title" => "T", "description" => "D", "default" => 3 }).class,
             "tolerated annotations accepted")

# A realistic multi-field tool input declaration (acceptance criteria).
tool_schema = {
  "type" => "object",
  "title" => "search issues",
  "required" => ["query"],
  "properties" => {
    "query" => { "type" => "string", "minLength" => 1, "maxLength" => 256 },
    "limit" => { "type" => "integer", "minimum" => 1, "maximum" => 100, "default" => 20 },
    "labels" => { "type" => "array", "items" => { "type" => "string" },
                  "minItems" => 0, "maxItems" => 10 },
    "state" => { "enum" => ["open", "closed"] },
    "sort" => { "type" => ["string", "null"], "const" => nil },
    "owner" => { "type" => "object",
                 "properties" => { "name" => { "type" => "string" } },
                 "required" => ["name"],
                 "additionalProperties" => false }
  },
  "additionalProperties" => false
}
out = declare(tool_schema)
assert_equal(Accepted, out.class, "realistic multi-field tool schema accepted")
assert_equal(Accepted, Def.declare_tool_root(tool_schema).class,
             "realistic tool schema passes the tool root gate")

# --- Dialect (pc-sch-default / pc-sch-canonical / pc-sch-other-dialect) -

assert_equal(Accepted,
             declare({ "$schema" => "https://json-schema.org/draft/2020-12/schema",
                       "type" => "object" }).class,
             "pc-sch-canonical: canonical 2020-12 URI accepted")
assert_equal(Accepted,
             declare({ "$schema" => "https://json-schema.org/draft/2020-12/schema#" }).class,
             "canonical URI with trailing fragment accepted")

o = declare({ "$schema" => "http://json-schema.org/draft-07/schema#", "type" => "object" })
assert_equal(Unsupported, o.class, "pc-sch-other-dialect: draft-07 unsupported")
assert_equal("$.$schema", o.path, "dialect failure path")
assert_equal('unsupported JSON Schema dialect "http://json-schema.org/draft-07/schema#"',
             o.reason, "dialect failure reason")

o = declare({ "properties" => { "x" => { "$schema" => "http://json-schema.org/draft-07/schema#" } } })
assert_equal(Unsupported, o.class, "nested $schema is unsupported")
assert_equal("$.properties.x.$schema", o.path, "nested $schema path")
# Shape is checked before position: a non-string nested $schema is
# malformed, not valid-but-unsupported.
o = declare({ "properties" => { "x" => { "$schema" => 7 } } })
assert_equal(Invalid, o.class, "non-string nested $schema is malformed")
assert_equal("$.properties.x.$schema", o.path, "nested non-string $schema path")

o = declare({ "$schema" => 7 })
assert_equal(Invalid, o.class, "non-string $schema is malformed")

# --- Root rules (pc-sch-root) -------------------------------------------

o = Def.declare_tool_root({ "type" => "array", "items" => { "type" => "string" } })
assert_equal(Invalid, o.class, "pc-sch-root: non-object root type rejected at tool boundary")
assert_equal("$", o.path, "tool root failure at $")

o = Def.declare_tool_root({ "type" => ["object", "null"] })
assert_equal(Invalid, o.class, "tool root must be exactly type:\"object\"")

o = Def.declare_tool_root({ "properties" => {} })
assert_equal(Invalid, o.class, "tool root requires a type member")

o = declare(nil)
assert_equal(Invalid, o.class, "null root is not a schema")
o = declare("string")
assert_equal(Invalid, o.class, "scalar root is not a schema")
o = declare([1, 2])
assert_equal(Invalid, o.class, "array root is not a schema")
o = declare(42)
assert_equal(Invalid, o.class, "numeric root is not a schema")

o = declare(true)
assert_equal(Unsupported, o.class, "boolean root is valid-but-unsupported")
assert_equal("$", o.path, "boolean root path")

# --- Keyword value shapes: each supported keyword in a bad shape -------

bad_shapes = [
  [{ "type" => "date" }, "$.type", "unknown type name"],
  [{ "type" => 5 }, "$.type", "non-string type"],
  [{ "type" => ["string", "string"] }, "$.type", "duplicate union entries"],
  [{ "type" => ["string", 5] }, "$.type", "non-string union entry"],
  [{ "properties" => [] }, "$.properties", "non-object properties"],
  [{ "properties" => { "x" => 5 } }, "$.properties.x", "non-schema subschema"],
  [{ "required" => "a" }, "$.required", "non-array required"],
  [{ "required" => ["a", "a"] }, "$.required", "duplicate required entries"],
  [{ "required" => [1] }, "$.required", "non-string required entry"],
  [{ "additionalProperties" => "yes" }, "$.additionalProperties", "bad additionalProperties"],
  [{ "items" => 5 }, "$.items", "non-schema items"],
  [{ "enum" => "x" }, "$.enum", "non-array enum"],
  [{ "minimum" => "0" }, "$.minimum", "non-numeric minimum"],
  [{ "maximum" => [1] }, "$.maximum", "non-numeric maximum"],
  [{ "minLength" => -1 }, "$.minLength", "negative minLength"],
  [{ "minLength" => -1.0 }, "$.minLength", "negative integral-float minLength"],
  [{ "minLength" => 1.5 }, "$.minLength", "non-integer minLength"],
  [{ "minLength" => Float::INFINITY }, "$", "infinite minLength (domain)"],
  [{ "minLength" => Float::NAN }, "$", "NaN minLength (domain)"],
  [{ "maxLength" => "x" }, "$.maxLength", "non-integer maxLength"],
  [{ "minItems" => -2 }, "$.minItems", "negative minItems"],
  [{ "maxItems" => true }, "$.maxItems", "non-integer maxItems"],
  [{ "title" => 5 }, "$.title", "non-string title"],
  [{ "description" => nil }, "$.description", "non-string description"],
  [{ "properties" => { "a" => { "properties" => { "b" => "x" } } } },
   "$.properties.a.properties.b", "deep malformed subschema path"]
]
bad_shapes.each_with_index do |(schema, path, label), i|
  o = declare(schema)
  assert_equal(Invalid, o.class, "bad shape #{i}: #{label} is malformed")
  assert_equal(path, o.path, "bad shape #{i}: deterministic path")
  assert(o.reason.is_a?(String) && !o.reason.empty?, "bad shape #{i}: reason present")
end

# --- Unsupported keywords (pc-sch-unsupported) — the full inventory ---

unsupported_keywords = %w[
  $ref $dynamicRef pattern format allOf oneOf anyOf not
  dependentRequired patternProperties prefixItems contains
  propertyNames minProperties maxProperties multipleOf uniqueItems
  if then else $id $anchor $dynamicAnchor $defs $vocabulary
  $comment readOnly writeOnly examples deprecated
  contentEncoding contentMediaType contentSchema
]
unsupported_keywords.each do |kw|
  o = declare({ kw => (kw == "if" || kw == "then" || kw == "else" ? {} : nil) })
  assert_equal(Unsupported, o.class, "keyword #{kw} is rejected as unsupported")
  assert_equal("$.#{kw}", o.path, "keyword #{kw} path")
  assert(o.reason.include?(kw), "keyword #{kw} named in reason")

  nested = declare({ "properties" => { "x" => { kw => nil } } })
  assert_equal(Unsupported, nested.class, "nested keyword #{kw} is rejected as unsupported")
  assert_equal("$.properties.x.#{kw}", nested.path, "nested keyword #{kw} path")
end

# items array (tuple) form is explicitly unsupported, not malformed.
o = declare({ "type" => "array", "items" => [{ "type" => "string" }] })
assert_equal(Unsupported, o.class, "items tuple form unsupported")
assert_equal("$.items", o.path, "items tuple path")

# Spec-valid but vacuous keyword values are Unsupported, not malformed:
# 2020-12 allows required:[] ("elements, if any") and words enum
# non-emptiness as SHOULD — the subset declines both. type:[] differs:
# the meta-schema pins minItems:1 on type's array form, so an empty
# type union is a malformed keyword shape (Invalid), never vacuous.
o = declare({ "type" => "object", "required" => [] })
assert_equal(Unsupported, o.class, "empty required is valid-but-vacuous → unsupported")
assert_equal("$.required", o.path, "empty required path")
o = declare({ "type" => "string", "enum" => [] })
assert_equal(Unsupported, o.class, "empty enum is valid-but-vacuous → unsupported")
assert_equal("$.enum", o.path, "empty enum path")
o = declare({ "type" => [] })
assert_equal(Invalid, o.class, "empty type union is a malformed keyword shape")
assert_equal("$.type", o.path, "empty type union path")

# Unsupported nests too — not just at the root.
o = declare({ "properties" => { "x" => { "type" => "string", "pattern" => "^a" } } })
assert_equal(Unsupported, o.class, "nested unsupported keyword")
assert_equal("$.properties.x.pattern", o.path, "nested unsupported path")

# --- Bounds (pc-sch-bounds) ----------------------------------------------

# depth: root at level 0; 64 nested levels accepted, 65 rejected.
deep_ok = { "type" => "string" }
64.times { deep_ok = { "properties" => { "x" => deep_ok } } }
assert_equal(Accepted, declare(deep_ok).class, "depth 64 accepted")
deep_over = { "type" => "string" }
65.times { deep_over = { "properties" => { "x" => deep_over } } }
o = declare(deep_over)
assert_equal(Invalid, o.class, "depth 65 rejected")
assert(o.reason.include?("64"), "depth bound names the limit")

# node count: a properties map of exactly MAX_SUBSCHEMAS - 1 subschemas
# plus the root sits at the bound.
wide = { "type" => "object", "properties" => {} }
(Def::MAX_SUBSCHEMAS - 1).times { |i| wide["properties"]["k#{i}"] = { "type" => "string" } }
assert_equal(Accepted, declare(wide).class, "subschema count at bound accepted")
wide["properties"]["over"] = { "type" => "string" }
o = declare(wide)
assert_equal(Invalid, o.class, "subschema count over bound rejected")

# --- Malformed input: cyclic and non-JSON data (pc-sch-malformed) -------

cyc = { "type" => "object" }
cyc["properties"] = { "self" => cyc }
o = declare(cyc)
assert_equal(Invalid, o.class, "cyclic declaration rejected")
assert_equal("$", o.path, "cycle caught at root boundary")

o = declare({ "type" => "object", :sym_key => true })
assert_equal(Invalid, o.class, "symbol key is not a JSON value")
o = declare({ "type" => "object", "properties" => { "x" => Object.new } })
assert_equal(Invalid, o.class, "non-JSON member rejected")
o = declare({ "type" => "object", "enum" => [Float::NAN] })
assert_equal(Invalid, o.class, "non-finite enum member rejected")
o = declare({ "type" => "object", "properties" =>
              { "k" => { "type" => "\xFF".dup.force_encoding(Encoding::BINARY) } } })
assert_equal(Invalid, o.class, "binary-tagged member string rejected")
o = declare({ "type" => "object", "properties" =>
              { "k" => { "title" => "\xFF".dup.force_encoding(Encoding::UTF_8) } } })
assert_equal(Invalid, o.class, "invalid-UTF-8 member string rejected")

# The JSON domain is the six EXACT classes: subclass instances are
# rejected before any of their own methods (each/map/valid_encoding?/==)
# can run, so domain validation and the defensive copy cannot be
# bypassed; identity (equal?) and instance_of? are the only checks run
# on the raw input.
class EqualitySpoof
  def ==(other)
    true
  end
end
o = declare(EqualitySpoof.new)
assert_equal(Invalid, o.class, "== spoof is not a boolean root schema")
assert_equal("$", o.path, "== spoof reports the malformed root")

class BoolSpoofString < String
  def ==(other)
    true
  end
  def valid_encoding?
    true
  end
end
o = declare({ "properties" => { "x" => BoolSpoofString.new("yes") } })
assert_equal(Invalid, o.class, "String subclass rejected in the domain pass")
assert_equal("$", o.path, "subclass member rejected at the domain boundary")

# A Hash subclass overriding each can hide members behind an empty
# iteration — it must not be accepted as an empty schema.
class EachHider < Hash
  def each
  end
end
hidden = EachHider.new
hidden["$ref"] = "https://example.invalid/evil"
o = declare(hidden)
assert_equal(Invalid, o.class, "Hash subclass cannot hide members behind each")

class MapHider < Array
end
o = declare({ "enum" => MapHider.new([1]) })
assert_equal(Invalid, o.class, "Array subclass is outside the JSON domain")

class SubbedKey < String
end
o = declare({ SubbedKey.new("title") => "T" })
assert_equal(Invalid, o.class, "String subclass key is outside the JSON domain")

# A spoofed is_a? cannot route a non-JSON object into a copy branch —
# every admission is gated on equal?/instance_of? (Invalid, not a
# NoMethodError crash).
class IsASpoof
  def is_a?(klass)
    true
  end
end
o = declare(IsASpoof.new)
assert_equal(Invalid, o.class, "is_a? spoof cannot smuggle a non-JSON object")
assert_equal("$", o.path, "is_a? spoof reports the malformed root")

# (Singleton defs on plain instances would spoof the same way under
# CRuby — bound base-class methods cover them too; Spinel rejects
# per-object method tables at compile time, so the coverage lives in
# test/cruby_only/declaration_domain_spoofing_test.rb.)
class InstanceOfSpoof < String
  def instance_of?(_klass)
    true
  end
end
o = declare({ "properties" => { "x" => InstanceOfSpoof.new("yes") } })
assert_equal(Invalid, o.class, "instance_of? spoof cannot smuggle a subclass")

class EqualSpoof
  def equal?(_other)
    true
  end
end
o = declare(EqualSpoof.new)
assert_equal(Invalid, o.class, "equal? spoof is not a boolean root schema")

class Bare < BasicObject
end
o = declare(Bare.new)
assert_equal(Invalid, o.class, "BasicObject descendant is not a JSON value")
assert_equal("$", o.path, "BasicObject descendant reports the malformed root")

# (A compare_by_identity hash carrying string-equal-but-distinct keys
# would collapse in the copy — the product check rejects the shrink as
# malformed. Under Spinel an identity-keyed hash may not be used as
# anything but a receiver, so the attack object cannot be passed to
# declare; the live check is covered under CRuby in
# test/cruby_only/declaration_domain_spoofing_test.rb.)

# The non-JSON refusal never calls the rejected value's class methods —
# a class whose to_s/inspect raise must still surface as Invalid.
class Screaming
  def self.to_s
    raise "do not call me"
  end
  def self.inspect
    raise "do not call me"
  end
end
o = declare({ "x" => Screaming.new })
assert_equal(Invalid, o.class, "class with raising to_s is still a clean refusal")
assert_equal("$", o.path, "raising-class member reports the root")

# --- Ownership: accepted copy is frozen, caller input untouched ----------

src = { "type" => "object", "properties" => { "x" => { "type" => "string" } } }
out = declare(src)
assert_equal(Accepted, out.class, "ownership fixture accepted")
refute(src.frozen?, "caller input is not frozen")
assert(out.schema.frozen?, "accepted schema is frozen")
assert(out.schema["properties"].frozen?, "nested members are frozen")
assert(out.schema["properties"]["x"].frozen?, "deep members are frozen")
assert_raises(FrozenError, "mutating the accepted copy fails") do
  out.schema["properties"]["y"] = {}
end
# The accepted copy does not alias the caller's structure.
src["properties"]["x"]["evil"] = true
refute(out.schema["properties"]["x"].key?("evil"), "post-hoc caller mutation cannot reach the copy")

# --- Failure classes stay distinct ---------------------------------------

o = declare({ "additionalProperties" => { "$ref" => "#/x" } })
assert_equal(Unsupported, o.class, "unsupported inside additionalProperties still unsupported")
assert_equal("$.additionalProperties.$ref", o.path, "unsupported path under additionalProperties")

puts "definition: PASS"
