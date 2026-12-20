# frozen_string_literal: true

# Product contract test for RubyMCP::Schema::Validator (M1-F, issue
# #28). Re-derives the instance-validation cases pinned by
# docs/protocol-core.md §8 (pc-inst-types, pc-inst-bounds,
# pc-inst-values) as authored plain-Ruby assertions against the M1-E
# accepted declaration subset. Every expectation below is authored
# from the JSON Schema 2020-12 contract — never generated from product
# output or an external oracle.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp/schema"

Def = RubyMCP::Schema::Definition
Val = RubyMCP::Schema::Validator
Valid = RubyMCP::Schema::Validator::Valid
Invalid = RubyMCP::Schema::Validator::Invalid
InvalidDefinition = RubyMCP::Schema::Validator::InvalidDefinition
BudgetExceeded = RubyMCP::Schema::Validator::BudgetExceeded

def validate_instance(schema, instance)
  Val.validate(schema, instance)
end

def assert_valid(schema, instance, label)
  outcome = validate_instance(schema, instance)
  assert_equal(Valid, outcome.class, "#{label}: expected Valid")
  outcome
end

def assert_invalid(schema, instance, label)
  outcome = validate_instance(schema, instance)
  assert_equal(Invalid, outcome.class, "#{label}: expected Invalid")
  outcome
end

def assert_one_error(outcome, ipath, spath, keyword, reason, label)
  assert_equal(1, outcome.errors.length, "#{label}: one error")
  error = outcome.errors[0]
  assert_equal(ipath, error.instance_path, "#{label}: instance_path")
  assert_equal(spath, error.schema_path, "#{label}: schema_path")
  assert_equal(keyword, error.keyword, "#{label}: keyword")
  assert_equal(reason, error.reason, "#{label}: reason")
end

def make_array(count, value)
  out = []
  index = 0
  while index < count
    out << value
    index += 1
  end
  out
end

def make_nested_arrays(depth, leaf)
  value = leaf
  index = 0
  while index < depth
    value = [value]
    index += 1
  end
  value
end

def make_nested_schema(depth, leaf)
  schema = leaf
  index = 0
  while index < depth
    schema = { "properties" => { "x" => schema } }
    index += 1
  end
  schema
end

def make_nested_objects(depth, leaf)
  value = leaf
  index = 0
  while index < depth
    value = { "x" => value }
    index += 1
  end
  value
end

# --- Type semantics (pc-inst-types) -------------------------------------

assert_valid({ "type" => "object" }, {}, "object type")
assert_valid({ "type" => "array" }, [], "array type")
assert_valid({ "type" => "string" }, "", "string type")
assert_valid({ "type" => "integer" }, 1, "integer type integer")
assert_valid({ "type" => "integer" }, -3, "integer type negative")
assert_valid({ "type" => "integer" }, 1.0, "pc-inst-types: 1.0 is an integral number")
assert_valid({ "type" => "integer" }, 2.0, "integer type 2.0")
assert_valid({ "type" => "number" }, 1, "number type integer")
assert_valid({ "type" => "number" }, 1.5, "number type fraction")
assert_valid({ "type" => "number" }, -0.0, "number type negative zero")
assert_valid({ "type" => "boolean" }, true, "boolean type true")
assert_valid({ "type" => "boolean" }, false, "boolean type false")
assert_valid({ "type" => "null" }, nil, "null type")
assert_valid({ "type" => ["string", "null"] }, "x", "union string")
assert_valid({ "type" => ["string", "null"] }, nil, "union null")
assert_valid({ "type" => ["integer", "boolean"] }, 1.0, "union integer 1.0")
assert_valid({ "type" => ["integer", "boolean"] }, false, "union boolean")

outcome = assert_invalid({ "type" => "object" }, [], "object rejects array")
assert_one_error(outcome, "$", "$.type", "type", "expected type object, got array", "object/array type")
assert_invalid({ "type" => "array" }, {}, "array rejects object")
outcome = assert_invalid({ "type" => "string" }, 1, "string rejects number")
assert_one_error(outcome, "$", "$.type", "type", "expected type string, got number", "string/number type")
outcome = assert_invalid({ "type" => "integer" }, 1.5, "integer rejects fraction")
assert_one_error(outcome, "$", "$.type", "type", "expected type integer, got number", "fraction integer")
outcome = assert_invalid({ "type" => "integer" }, true, "integer rejects boolean")
assert_one_error(outcome, "$", "$.type", "type", "expected type integer, got boolean", "bool integer")
outcome = assert_invalid({ "type" => "number" }, true, "number rejects boolean")
assert_one_error(outcome, "$", "$.type", "type", "expected type number, got boolean", "bool number")
outcome = assert_invalid({ "type" => "number" }, "1", "number rejects string (no coercion)")
assert_one_error(outcome, "$", "$.type", "type", "expected type number, got string", "string number")
outcome = assert_invalid({ "type" => "integer" }, "1", "integer rejects string (no coercion)")
assert_one_error(outcome, "$", "$.type", "type", "expected type integer, got string", "string integer")
assert_invalid({ "type" => "boolean" }, 1, "boolean rejects number")
assert_invalid({ "type" => "boolean" }, "true", "boolean rejects string")
assert_invalid({ "type" => "null" }, false, "null rejects boolean")
outcome = assert_invalid({ "type" => ["string", "null"] }, 1, "union rejects number")
assert_one_error(outcome, "$", "$.type", "type",
                 "expected type string or null, got number", "union reason")
assert_invalid({ "type" => ["integer", "boolean"] }, "1", "union rejects string")
# Bounds apply only to numbers — boolean is not numeric.
assert_valid({ "minimum" => 5 }, true, "minimum ignores boolean (not numeric)")
assert_valid({ "minimum" => 5 }, "x", "minimum ignores string")

# --- Object semantics ---------------------------------------------------

required_schema = { "type" => "object", "required" => ["a"] }
assert_valid(required_schema, { "a" => 1 }, "required present")
assert_valid(required_schema, { "a" => nil }, "required present-null is not absent")
outcome = assert_invalid(required_schema, {}, "required absent rejected")
assert_one_error(outcome, "$", "$.required", "required",
                 'missing required property "a"', "required absent error")

required_two = { "type" => "object", "required" => ["a", "b"] }
outcome = assert_invalid(required_two, { "a" => 1 }, "second required missing")
assert_one_error(outcome, "$", "$.required", "required",
                 'missing required property "b"', "second required error")

properties_schema = {
  "type" => "object",
  "properties" => {
    "a" => { "type" => "integer" },
    "b" => { "type" => "string" }
  }
}
assert_valid(properties_schema, { "a" => 1, "b" => "x" }, "properties valid")
assert_valid(properties_schema, { "c" => true }, "properties absent keys are not required")
outcome = assert_invalid(properties_schema, { "a" => 1.5 }, "property type invalid")
assert_one_error(outcome, "$.a", "$.properties.a.type", "type",
                 "expected type integer, got number", "property type error")
assert_invalid(properties_schema, { "a" => nil }, "property present-null fails type")

nested_object_schema = {
  "type" => "object",
  "properties" => {
    "owner" => {
      "type" => "object",
      "required" => ["name"],
      "properties" => { "name" => { "type" => "string" } },
      "additionalProperties" => false
    }
  },
  "additionalProperties" => false
}
assert_valid(nested_object_schema, { "owner" => { "name" => "n" } }, "nested object valid")
outcome = assert_invalid(nested_object_schema, { "owner" => {} }, "nested missing key")
assert_one_error(outcome, "$.owner", "$.properties.owner.required", "required",
                 'missing required property "name"', "nested missing error")
outcome = assert_invalid(nested_object_schema, { "owner" => { "name" => "n", "extra" => 1 } },
                         "nested extra key")
assert_one_error(outcome, "$.owner.extra", "$.properties.owner.additionalProperties", "false",
                 "false schema rejects every instance", "nested extra error")
outcome = assert_invalid(nested_object_schema, { "owner" => { "name" => "n" }, "extra" => true },
                         "top extra key")
assert_one_error(outcome, "$.extra", "$.additionalProperties", "false",
                 "false schema rejects every instance", "top extra error")

assert_valid({ "type" => "object", "properties" => { "a" => { "type" => "string" } },
               "additionalProperties" => true },
             { "a" => "x", "b" => 5 }, "additionalProperties true")
ap_false = { "type" => "object", "properties" => { "a" => { "type" => "string" } },
             "additionalProperties" => false }
assert_valid(ap_false, { "a" => "x" }, "additionalProperties false allows declared")
outcome = assert_invalid(ap_false, { "a" => "x", "b" => 1 }, "additionalProperties false rejects extra")
assert_one_error(outcome, "$.b", "$.additionalProperties", "false",
                 "false schema rejects every instance", "additionalProperties false error")
outcome = assert_invalid(ap_false, { "a" => nil }, "declared key still validated when close")
assert_one_error(outcome, "$.a", "$.properties.a.type", "type",
                 "expected type string, got null", "declared key type error")

ap_schema = {
  "type" => "object",
  "properties" => { "a" => { "type" => "string" } },
  "additionalProperties" => { "type" => "integer", "minimum" => 0 }
}
assert_valid(ap_schema, { "a" => "x", "b" => 2 }, "additionalProperties subschema valid")
outcome = assert_invalid(ap_schema, { "b" => -1 }, "additionalProperties subschema minimum")
assert_one_error(outcome, "$.b", "$.additionalProperties.minimum", "minimum",
                 "instance is less than minimum", "additionalProperties minimum error")
outcome = assert_invalid(ap_schema, { "b" => "no" }, "additionalProperties subschema type")
assert_one_error(outcome, "$.b", "$.additionalProperties.type", "type",
                 "expected type integer, got string", "additionalProperties type error")
assert_valid({ "type" => "object", "additionalProperties" => { "type" => "boolean" } },
             { "x" => true, "y" => false }, "additionalProperties without properties")

assert_valid({ "type" => "object", "properties" => { "x" => false } }, {},
             "boolean false property absent is valid")
outcome = assert_invalid({ "type" => "object", "properties" => { "x" => false } },
                         { "x" => 1 }, "boolean false property rejects present")
assert_one_error(outcome, "$.x", "$.properties.x", "false",
                 "false schema rejects every instance", "boolean false property error")
assert_valid({ "type" => "object", "properties" => { "x" => true } },
             { "x" => { "any" => [1, nil] } }, "boolean true property accepts any JSON")
assert_valid({ "type" => "object" }, {}, "empty object valid")

# --- Array/value semantics (pc-inst-values) -----------------------------

items_schema = { "type" => "array", "items" => { "type" => "integer" } }
assert_valid(items_schema, [], "empty array valid")
assert_valid(items_schema, [1, 2.0, -3], "array items integers incl 2.0")
outcome = assert_invalid(items_schema, [1, "two"], "mixed array invalid element")
assert_one_error(outcome, "$[1]", "$.items.type", "type",
                 "expected type integer, got string", "mixed array error")
outcome = assert_invalid(items_schema, [1, true], "array bool is not integer")
assert_one_error(outcome, "$[1]", "$.items.type", "type",
                 "expected type integer, got boolean", "array bool error")
assert_valid({ "type" => "array", "items" => true }, [1, "x", nil, [], {}],
             "items true accepts mixed values")
assert_valid({ "type" => "array", "items" => false }, [], "items false accepts empty array")
outcome = assert_invalid({ "type" => "array", "items" => false }, [1], "items false rejects element")
assert_one_error(outcome, "$[0]", "$.items", "false",
                 "false schema rejects every instance", "items false error")

counts_schema = { "type" => "array", "minItems" => 1, "maxItems" => 2 }
assert_valid(counts_schema, [1], "minItems boundary")
assert_valid(counts_schema, [1, 2], "maxItems boundary")
outcome = assert_invalid(counts_schema, [], "below minItems")
assert_one_error(outcome, "$", "$.minItems", "minItems",
                 "array has fewer items than minItems", "minItems error")
outcome = assert_invalid(counts_schema, [1, 2, 3], "above maxItems")
assert_one_error(outcome, "$", "$.maxItems", "maxItems",
                 "array has more items than maxItems", "maxItems error")
assert_valid({ "type" => "array", "minItems" => 0, "maxItems" => 1.0 }, [1],
             "integral-float counts compare numerically")

enum_schema = {
  "enum" => [1, "two", nil, true, { "k" => [1, 2] }, [1, 2], 1.5]
}
assert_valid(enum_schema, 1, "enum integer")
assert_valid(enum_schema, 1.0, "enum number equality 1.0 == 1")
assert_valid(enum_schema, 1.5, "enum float")
assert_valid(enum_schema, "two", "enum string")
assert_valid(enum_schema, nil, "enum null")
assert_valid(enum_schema, true, "enum boolean")
assert_valid(enum_schema, { "k" => [1, 2] }, "enum nested object/array")
assert_valid(enum_schema, { "k" => [1.0, 2.0] }, "enum nested numeric equality")
assert_valid(enum_schema, [1, 2], "enum array")
assert_valid({ "enum" => [{ "a" => 1, "b" => 2 }] }, { "b" => 2, "a" => 1 },
             "enum object key order is not significant")
assert_valid({ "enum" => [[1, { "x" => 2 }]] }, [1.0, { "x" => 2.0 }],
             "enum nested JSON equality")
assert_invalid(enum_schema, { "k" => [2, 1] }, "enum nested array order matters")
assert_invalid(enum_schema, [2, 1], "enum array order matters")
assert_invalid({ "enum" => [1] }, true, "pc-inst-values: boolean is not number 1")
assert_invalid({ "enum" => [1] }, false, "boolean false is not number 1")
assert_invalid({ "enum" => [0] }, false, "boolean false is not number 0")
assert_invalid({ "enum" => [true] }, 1, "number 1 is not boolean true")
assert_invalid({ "enum" => [true] }, "true", "string true is not boolean")
assert_invalid({ "enum" => ["1"] }, 1, "number 1 is not string 1")
assert_invalid({ "enum" => [1] }, 1.5, "fraction does not equal 1")
outcome = assert_invalid({ "enum" => [1, "two"] }, 3, "enum mismatch error")
assert_one_error(outcome, "$", "$.enum", "enum",
                 "instance does not equal any enum value", "enum error")

const_schema = { "const" => { "fixed" => [1.5, nil] } }
assert_valid(const_schema, { "fixed" => [1.5, nil] }, "const nested valid")
assert_invalid(const_schema, { "fixed" => [1.5, false] }, "const nested invalid")
assert_valid({ "const" => 1 }, 1.0, "const number equality")
assert_valid({ "const" => nil }, nil, "const null")
assert_invalid({ "const" => 1 }, true, "const bool not number")
assert_invalid({ "const" => true }, 1, "const number not bool")
outcome = assert_invalid({ "const" => "fixed" }, "other", "const mismatch error")
assert_one_error(outcome, "$", "$.const", "const",
                 "instance does not equal the const value", "const error")

number_bounds = { "type" => "number", "minimum" => 0, "maximum" => 10 }
assert_valid(number_bounds, 0, "minimum inclusive")
assert_valid(number_bounds, 10, "maximum inclusive")
assert_valid(number_bounds, 5.5, "within numeric bounds")
outcome = assert_invalid(number_bounds, -0.01, "below minimum")
assert_one_error(outcome, "$", "$.minimum", "minimum",
                 "instance is less than minimum", "minimum error")
outcome = assert_invalid(number_bounds, 10.01, "above maximum")
assert_one_error(outcome, "$", "$.maximum", "maximum",
                 "instance is greater than maximum", "maximum error")
integer_bounds = { "type" => "integer", "minimum" => -2, "maximum" => 2 }
assert_valid(integer_bounds, -2, "integer minimum boundary")
assert_valid(integer_bounds, 2, "integer maximum boundary")
assert_valid(integer_bounds, 1.0, "integer bound accepts integral float")
assert_invalid(integer_bounds, -3, "integer below minimum")
assert_invalid(integer_bounds, 3, "integer above maximum")
assert_invalid(integer_bounds, 1.5, "integer bound rejects fraction")
assert_valid({ "minimum" => 1 }, "x", "minimum ignored for string")
assert_valid({ "minimum" => 1 }, true, "minimum ignored for boolean")
assert_invalid({ "minimum" => 1 }, 0, "minimum applies to number")

length_schema = { "type" => "string", "minLength" => 1, "maxLength" => 3 }
assert_valid(length_schema, "a", "minLength boundary")
assert_valid(length_schema, "abc", "maxLength boundary")
assert_invalid(length_schema, "", "below minLength")
assert_valid(length_schema, "😀", "pc-inst-values: astral char is 1 code point")
assert_valid(length_schema, "😀😀", "two astral chars")
assert_valid(length_schema, "a😀", "ascii plus astral is 2 code points")
assert_invalid(length_schema, "😀😀😀😀", "four astral chars exceed maxLength")
outcome = assert_invalid(length_schema, "", "minLength error")
assert_one_error(outcome, "$", "$.minLength", "minLength",
                 "string is shorter than minLength", "minLength error")
outcome = assert_invalid(length_schema, "abcd", "maxLength error")
assert_one_error(outcome, "$", "$.maxLength", "maxLength",
                 "string is longer than maxLength", "maxLength error")
assert_valid({ "type" => "string", "minLength" => 0 }, "", "minLength 0 accepts empty")
assert_valid({ "type" => "string", "minLength" => 1.0 }, "a",
             "integral-float minLength")
assert_invalid({ "type" => "string", "minLength" => 1.0 }, "", "integral-float minLength rejects")
assert_valid({ "type" => "string", "minLength" => 2 }, "e\u0301",
             "combining sequence is 2 code points")
assert_invalid({ "type" => "string", "minLength" => 2 }, "é",
               "precomposed e-acute is 1 code point")

assert_valid({}, nil, "empty schema accepts null")
assert_valid({}, true, "empty schema accepts boolean")
assert_valid({}, 1.5, "empty schema accepts number")
assert_valid({}, "x", "empty schema accepts string")
assert_valid({}, [], "empty schema accepts array")
assert_valid({}, {}, "empty schema accepts object")

# --- Declaration gate (INV-001) -----------------------------------------

outcome = validate_instance({ "$ref" => "#/x" }, {})
assert_equal(InvalidDefinition, outcome.class, "pk-inst: $ref declaration rejected")
assert_equal("unsupported", outcome.kind, "$ref unsupported kind")
assert_equal("$.$ref", outcome.path, "$ref path")
assert(outcome.reason.include?("unsupported schema keyword"), "$ref reason")

outcome = validate_instance(
  { "type" => "object", "properties" => { "x" => { "pattern" => "^a" } } }, {}
)
assert_equal(InvalidDefinition, outcome.class, "nested unsupported declaration rejected")
assert_equal("unsupported", outcome.kind, "nested pattern unsupported kind")
assert_equal("$.properties.x.pattern", outcome.path, "nested pattern path")

outcome = validate_instance({ "type" => "object", "required" => "a" }, {})
assert_equal(InvalidDefinition, outcome.class, "malformed declaration rejected")
assert_equal("invalid", outcome.kind, "malformed kind")
assert_equal("$.required", outcome.path, "malformed path")
assert_equal("required must be an array", outcome.reason, "malformed reason")

outcome = validate_instance({ "$schema" => "http://json-schema.org/draft-07/schema#" }, {})
assert_equal(InvalidDefinition, outcome.class, "other dialect declaration rejected")
assert_equal("unsupported", outcome.kind, "dialect kind")
assert_equal("$.$schema", outcome.path, "dialect path")
assert(outcome.reason.include?("unsupported JSON Schema dialect"), "dialect reason")

outcome = validate_instance(true, {})
assert_equal(InvalidDefinition, outcome.class, "boolean root declaration rejected")
assert_equal("unsupported", outcome.kind, "boolean root kind")

cycle_schema = { "type" => "object" }
cycle_schema["properties"] = { "self" => cycle_schema }
outcome = validate_instance(cycle_schema, {})
assert_equal(InvalidDefinition, outcome.class, "cyclic declaration rejected")
assert_equal("invalid", outcome.kind, "cyclic declaration kind")

accepted = Def.declare({ "type" => "object",
                         "properties" => { "a" => { "type" => "integer" } } })
assert_equal(Def::Accepted, accepted.class, "M1-E accepted fixture")
assert_equal(Valid, Val.validate(accepted, { "a" => 1 }).class, "accepted schema Valid")
assert_equal(Invalid, Val.validate(accepted, { "a" => "x" }).class, "accepted schema Invalid")
outcome = Val.validate(accepted.schema, { "a" => 1 })
assert_equal(Valid, outcome.class, "raw schema copy still goes through declaration gate")
outcome = validate_instance({ "type" => "object", "patternProperties" => {} }, {})
assert_equal(InvalidDefinition, outcome.class, "unsupported keyword cannot pass evaluation")
assert_equal("unsupported", outcome.kind, "unsupported keyword kind")

# No unchecked Accepted bypass: even an Accepted constructed directly
# outside Definition is revalidated through the M1-E gate.
forged_unsupported = Def::Accepted.new({ "type" => "object", "pattern" => "^a" })
outcome = Val.validate(forged_unsupported, {})
assert_equal(InvalidDefinition, outcome.class, "forged Accepted with unsupported keyword rejected")
assert_equal("unsupported", outcome.kind, "forged Accepted unsupported kind")
assert_equal("$.pattern", outcome.path, "forged Accepted unsupported path")
forged_malformed = Def::Accepted.new({ "type" => "object", "required" => "a" })
outcome = Val.validate(forged_malformed, {})
assert_equal(InvalidDefinition, outcome.class, "forged Accepted malformed declaration rejected")
assert_equal("invalid", outcome.kind, "forged Accepted malformed kind")
forged_nonobject_tool = Def::Accepted.new({ "type" => "array" })
outcome = Val.validate_tool(forged_nonobject_tool, [])
assert_equal(InvalidDefinition, outcome.class, "forged Accepted non-object tool root rejected")
assert_equal("invalid", outcome.kind, "forged Accepted tool root kind")

# Tool root boundary: declarations must pass Definition.declare_tool_root.
outcome = Val.validate_tool({ "type" => "array" }, [])
assert_equal(InvalidDefinition, outcome.class, "validate_tool rejects non-object root")
assert_equal("invalid", outcome.kind, "tool root kind")
assert_equal("$", outcome.path, "tool root path")
outcome = Val.validate_tool(Def.declare({ "type" => "array" }), [])
assert_equal(InvalidDefinition, outcome.class, "validate_tool rejects Accepted non-object root")
tool_accepted = Def.declare_tool_root({ "type" => "object",
                                        "properties" => { "a" => { "type" => "string" } } })
assert_equal(Valid, Val.validate_tool(tool_accepted, { "a" => "x" }).class,
             "validate_tool accepted Valid")
assert_equal(Invalid, Val.validate_tool(tool_accepted, { "a" => 1 }).class,
             "validate_tool accepted Invalid")
assert_equal(Valid, Val.validate_tool(tool_accepted.schema, { "a" => "x" }).class,
             "validate_tool raw hashes go through tool-root declaration gate")

# --- Bounds and precedence (pc-inst-bounds) -----------------------------

assert_equal(64, Val::MAX_EVALUATION_DEPTH, "documented evaluation depth limit")
assert_equal(100, Val::MAX_INSTANCE_DEPTH, "documented instance depth limit")
assert_equal(5_000, Val::MAX_WORK, "documented work limit")
assert_equal(100, Val::MAX_ERRORS, "documented error limit")

work_schema = { "type" => "array", "items" => true }
# Work = admission (N + 1) + root evaluation (1) + items loop (N)
#        + per-element boolean-schema evaluation (N) = 3N + 2.
assert_valid(work_schema, make_array(1666, 1), "work at limit 5000 accepted")
outcome = validate_instance(work_schema, make_array(1667, 1))
assert_equal(BudgetExceeded, outcome.class, "work one-over rejected")
assert_equal("work", outcome.unit, "work unit")
assert_equal(5_000, outcome.limit, "work limit carried")
assert_equal("evaluation work exceeds 5000 units", outcome.reason, "work reason")
outcome_again = validate_instance(work_schema, make_array(1667, 1))
assert_equal(outcome.path, outcome_again.path, "work failure path deterministic")
assert_equal(outcome.reason, outcome_again.reason, "work failure reason deterministic")

error_schema = { "type" => "array", "items" => { "type" => "string" } }
outcome = validate_instance(error_schema, make_array(100, 1))
assert_equal(Invalid, outcome.class, "exactly 100 errors is Invalid")
assert_equal(100, outcome.errors.length, "100 errors recorded")
assert_equal("$[0]", outcome.errors[0].instance_path, "first error path")
assert_equal("$.items.type", outcome.errors[0].schema_path, "first error schema path")
assert_equal("type", outcome.errors[0].keyword, "first error keyword")
assert_equal("$[99]", outcome.errors[99].instance_path, "last error path")
outcome = validate_instance(error_schema, make_array(101, 1))
assert_equal(BudgetExceeded, outcome.class, "error 101 fails closed")
assert_equal("errors", outcome.unit, "error unit")
assert_equal(100, outcome.limit, "error limit carried")
assert_equal("validation error count exceeds 100", outcome.reason, "error bound reason")

depth_instance_100 = make_nested_arrays(100, nil)
assert_valid({ "type" => "array", "items" => true }, depth_instance_100,
             "instance depth 100 accepted")
depth_instance_101 = make_nested_arrays(101, nil)
outcome = validate_instance({ "type" => "array", "items" => true }, depth_instance_101)
assert_equal(BudgetExceeded, outcome.class, "instance depth 101 rejected")
assert_equal("instance-depth", outcome.unit, "instance depth unit")
assert_equal(100, outcome.limit, "instance depth limit carried")
assert_equal("instance nesting exceeds 100 containers", outcome.reason,
             "instance depth reason")

deep_schema_64 = make_nested_schema(64, { "type" => "string" })
assert_equal(Def::Accepted, Def.declare(deep_schema_64).class, "declaration depth 64 accepted")
assert_valid(deep_schema_64, make_nested_objects(64, "ok"),
             "nested evaluation depth 64 accepted")
deep_schema_65 = make_nested_schema(65, { "type" => "string" })
outcome = validate_instance(deep_schema_65, make_nested_objects(65, "ok"))
assert_equal(InvalidDefinition, outcome.class, "declaration depth 65 rejected before evaluation")
assert_equal("invalid", outcome.kind, "declaration depth kind")
assert(outcome.reason.include?("64"), "declaration depth reason names limit")

# Precedence: declaration failure wins over instance domain failure.
outcome = validate_instance({ "type" => "object", "$ref" => "#/x" }, Object.new)
assert_equal(InvalidDefinition, outcome.class, "declaration gate precedes instance admission")
# Instance-domain failure is reported before schema constraint evaluation.
outcome = validate_instance({ "type" => "string" }, :symbol)
assert_equal(Invalid, outcome.class, "domain failure is Invalid")
assert_equal(1, outcome.errors.length, "domain failure single error")
assert_equal(nil, outcome.errors[0].keyword, "domain error keyword nil")
assert_equal("$", outcome.errors[0].schema_path, "domain error schema path")
assert_equal("instance contains a value outside the supported JSON domain",
             outcome.errors[0].reason, "domain failure reason")

# --- Instance JSON domain (INV-007) -------------------------------------

class ValidatorStringSub < String
end

class ValidatorHashSub < Hash
end

class ValidatorArraySub < Array
end

class ValidatorSpoof
  def is_a?(_klass)
    true
  end
end

class ValidatorBare < BasicObject
end

domained = [
  [Object.new, "$", "instance contains a value outside the supported JSON domain",
   "non-JSON object"],
  [:symbol, "$", "instance contains a value outside the supported JSON domain",
   "symbol value"],
  [ValidatorStringSub.new("x"), "$",
   "instance contains a value outside the supported JSON domain",
   "String subclass"],
  [ValidatorHashSub.new, "$",
   "instance contains a value outside the supported JSON domain",
   "Hash subclass"],
  [ValidatorArraySub.new([1]), "$",
   "instance contains a value outside the supported JSON domain",
   "Array subclass"],
  [ValidatorSpoof.new, "$",
   "instance contains a value outside the supported JSON domain",
   "is_a? spoof"],
  [ValidatorBare.new, "$",
   "instance contains a value outside the supported JSON domain",
   "BasicObject descendant"],
  [{ :sym => 1 }, "$",
   "instance object keys must be valid UTF-8 Strings", "symbol key"],
  [{ 1 => "x" }, "$",
   "instance object keys must be valid UTF-8 Strings", "integer key"],
  [{ "a" => Float::NAN }, "$.a",
   "instance contains a non-finite number", "NaN value"],
  [[Float::INFINITY], "$[0]",
   "instance contains a non-finite number", "Infinity item"],
  [{ "a" => "\xFF".dup.force_encoding(Encoding::UTF_8) }, "$.a",
   "instance contains a string that is not valid UTF-8 JSON content",
   "invalid UTF-8 value"],
  [["\xFF".dup.force_encoding(Encoding::BINARY)], "$[0]",
   "instance contains a string that is not valid UTF-8 JSON content",
   "binary-tagged value"],
  [{ "\xFF".dup.force_encoding(Encoding::UTF_8) => 1 }, "$",
   "instance object keys must be valid UTF-8 Strings", "invalid UTF-8 key"]
]
domained.each do |instance, ipath, reason, label|
  outcome = validate_instance({}, instance)
  assert_equal(Invalid, outcome.class, "domain: #{label} rejected")
  assert_one_error(outcome, ipath, "$", nil, reason, "domain #{label}")
end

cyclic_hash = {}
cyclic_hash["self"] = cyclic_hash
outcome = validate_instance({}, cyclic_hash)
assert_equal(Invalid, outcome.class, "cyclic object rejected")
assert_one_error(outcome, "$.self", "$", nil,
                 "instance contains a cyclic structure", "cyclic object error")
cyclic_array = []
cyclic_array << cyclic_array
outcome = validate_instance({}, cyclic_array)
assert_equal(Invalid, outcome.class, "cyclic array rejected")
assert_one_error(outcome, "$[0]", "$", nil,
                 "instance contains a cyclic structure", "cyclic array error")

# --- Ownership / no mutation / no defaults ------------------------------

raw_schema = {
  "type" => "object",
  "properties" => {
    "limit" => { "type" => "integer", "minimum" => 1, "default" => 20 },
    "tags" => { "type" => "array", "items" => { "type" => "string" } }
  },
  "required" => ["limit"],
  "additionalProperties" => false
}
raw_schema_before = {
  "type" => "object",
  "properties" => {
    "limit" => { "type" => "integer", "minimum" => 1, "default" => 20 },
    "tags" => { "type" => "array", "items" => { "type" => "string" } }
  },
  "required" => ["limit"],
  "additionalProperties" => false
}
instance = { "limit" => 5, "tags" => ["a", "b"] }
instance_before = { "limit" => 5, "tags" => ["a", "b"] }
refute(raw_schema.frozen?, "raw schema caller-owned unfrozen")
outcome = validate_instance(raw_schema, instance)
assert_equal(Valid, outcome.class, "ownership fixture valid")
assert_equal(raw_schema_before, raw_schema, "schema not mutated")
assert_equal(instance_before, instance, "instance not mutated")
refute(raw_schema.frozen?, "schema caller object stays unfrozen")
refute(instance.frozen?, "instance caller object stays unfrozen")

accepted_owned = Def.declare(raw_schema)
assert(accepted_owned.schema.frozen?, "accepted schema frozen")
assert(accepted_owned.schema["properties"].frozen?, "accepted nested frozen")
assert_raises(FrozenError, "accepted schema mutation fails") do
  accepted_owned.schema["properties"]["limit"]["maximum"] = 9
end
assert_equal(Valid, Val.validate(accepted_owned, instance).class,
             "accepted schema validates without mutation")

no_default_schema = { "type" => "object",
                      "properties" => { "limit" => { "type" => "integer", "default" => 20 } } }
no_default_instance = {}
assert_valid(no_default_schema, no_default_instance, "default annotation ignored")
assert_equal({}, no_default_instance, "no default applied to instance")
no_coerce_instance = "5"
outcome = validate_instance({ "type" => "integer" }, no_coerce_instance)
assert_equal(Invalid, outcome.class, "string is not coerced to integer")
assert_equal("5", no_coerce_instance, "instance value unchanged after rejection")

frozen_instance = { "limit" => 5 }.freeze
assert_valid(raw_schema, frozen_instance, "frozen instance validates read-only")

# --- Realistic dan-like synthetic shape fixture -------------------------

input_schema = {
  "type" => "object",
  "title" => "search issues",
  "required" => ["query"],
  "properties" => {
    "query" => { "type" => "string", "minLength" => 1, "maxLength" => 64 },
    "limit" => { "type" => "integer", "minimum" => 1, "maximum" => 100, "default" => 20 },
    "labels" => { "type" => "array", "items" => { "type" => "string", "minLength" => 1 },
                  "minItems" => 0, "maxItems" => 5 },
    "filters" => {
      "type" => "object",
      "required" => ["state"],
      "properties" => {
        "state" => { "enum" => ["open", "closed"] },
        "assignee" => { "type" => ["string", "null"] },
        "updated_after" => { "type" => "string", "maxLength" => 32 }
      },
      "additionalProperties" => false
    },
    "meta" => { "const" => { "source" => "synthetic" } }
  },
  "additionalProperties" => false
}
output_schema = {
  "type" => "object",
  "required" => ["results", "total"],
  "properties" => {
    "total" => { "type" => "integer", "minimum" => 0 },
    "results" => {
      "type" => "array",
      "minItems" => 0,
      "maxItems" => 3,
      "items" => {
        "type" => "object",
        "required" => ["id", "title", "tags"],
        "properties" => {
          "id" => { "type" => "integer" },
          "title" => { "type" => "string", "minLength" => 1 },
          "tags" => { "type" => "array", "items" => { "type" => "string" } },
          "score" => { "type" => ["number", "null"], "minimum" => 0, "maximum" => 1 },
          "state" => { "enum" => ["open", "closed"] }
        },
        "additionalProperties" => false
      }
    }
  },
  "additionalProperties" => false
}

input_accepted = Def.declare_tool_root(input_schema)
assert_equal(Def::Accepted, input_accepted.class, "realistic input schema accepted")
output_accepted = Def.declare_tool_root(output_schema)
assert_equal(Def::Accepted, output_accepted.class, "realistic output schema accepted")

valid_input = {
  "query" => "月次レポート 😀",
  "limit" => 25.0,
  "labels" => ["bug", "docs"],
  "filters" => { "state" => "open", "assignee" => nil },
  "meta" => { "source" => "synthetic" }
}
assert_equal(Valid, Val.validate_tool(input_accepted, valid_input).class,
             "realistic tool input valid")
assert_equal(Valid, Val.validate_tool(input_schema, valid_input).class,
             "realistic raw tool input valid")

outcome = Val.validate_tool(input_accepted, { "limit" => 25 })
assert_equal(Invalid, outcome.class, "realistic input missing required query")
assert_equal("$.required", outcome.errors[0].schema_path, "input missing query schema path")
assert_equal("required", outcome.errors[0].keyword, "input missing query keyword")

outcome = Val.validate_tool(input_accepted,
                            { "query" => "q", "filters" => { "state" => "pending" } })
assert_equal(Invalid, outcome.class, "realistic input bad enum")
assert_equal("$.filters.state", outcome.errors[0].instance_path, "input enum instance path")
assert_equal("$.properties.filters.properties.state.enum",
             outcome.errors[0].schema_path, "input enum schema path")
assert_equal("enum", outcome.errors[0].keyword, "input enum keyword")

outcome = Val.validate_tool(input_accepted,
                            { "query" => "q", "filters" => { "state" => "open", "extra" => 1 } })
assert_equal(Invalid, outcome.class, "realistic input nested extra key")
assert_equal("$.filters.extra", outcome.errors[0].instance_path, "input nested extra path")
assert_equal("$.properties.filters.additionalProperties",
             outcome.errors[0].schema_path, "input nested extra schema path")

outcome = Val.validate_tool(input_accepted,
                            { "query" => "q", "filters" => { "state" => "open", "assignee" => 5 } })
assert_equal(Invalid, outcome.class, "realistic input assignee number rejected")
assert_equal("$.properties.filters.properties.assignee.type",
             outcome.errors[0].schema_path, "input assignee schema path")
assert_equal("expected type string or null, got number",
             outcome.errors[0].reason, "input assignee reason")

outcome = Val.validate_tool(input_accepted, { "query" => "q", "extra" => true })
assert_equal(Invalid, outcome.class, "realistic input top extra key rejected")
assert_equal("$.extra", outcome.errors[0].instance_path, "input top extra path")
outcome = Val.validate_tool(input_accepted, { "query" => "q", "limit" => 101 })
assert_equal(Invalid, outcome.class, "realistic input limit above maximum")
assert_equal("$.properties.limit.maximum", outcome.errors[0].schema_path, "input limit schema path")
outcome = Val.validate_tool(input_accepted, { "query" => "q", "meta" => { "source" => "other" } })
assert_equal(Invalid, outcome.class, "realistic input const mismatch")
assert_equal("$.properties.meta.const", outcome.errors[0].schema_path, "input meta schema path")

valid_output = {
  "total" => 2,
  "results" => [
    { "id" => 1, "title" => "first", "tags" => ["bug"], "score" => 0.5, "state" => "open" },
    { "id" => 2, "title" => "second", "tags" => [], "score" => nil, "state" => "closed" }
  ]
}
assert_equal(Valid, Val.validate_tool(output_accepted, valid_output).class,
             "realistic structured output valid")
assert_equal(Valid, Val.validate_tool(output_schema, valid_output).class,
             "realistic raw structured output valid")

outcome = Val.validate_tool(output_accepted, { "results" => [] })
assert_equal(Invalid, outcome.class, "realistic output missing total")
assert_equal("$.required", outcome.errors[0].schema_path, "output missing total path")
outcome = Val.validate_tool(output_accepted,
                            { "total" => -1, "results" => [] })
assert_equal(Invalid, outcome.class, "realistic output negative total")
assert_equal("$.properties.total.minimum", outcome.errors[0].schema_path,
             "output total schema path")
outcome = Val.validate_tool(output_accepted,
                            { "total" => 1,
                              "results" => [{ "id" => 1, "title" => "t", "tags" => [1] }] })
assert_equal(Invalid, outcome.class, "realistic output nested tags invalid")
assert_equal("$.results[0].tags[0]", outcome.errors[0].instance_path,
             "output nested tags instance path")
assert_equal("$.properties.results.items.properties.tags.items.type",
             outcome.errors[0].schema_path, "output nested tags schema path")
outcome = Val.validate_tool(output_accepted,
                            { "total" => 1,
                              "results" => [{ "id" => 1, "title" => "t", "tags" => [],
                                              "extra" => true }] })
assert_equal(Invalid, outcome.class, "realistic output nested extra key")
assert_equal("$.results[0].extra", outcome.errors[0].instance_path,
             "output nested extra path")
outcome = Val.validate_tool(output_accepted,
                            { "total" => 1,
                              "results" => [{ "id" => 1, "title" => "t", "tags" => [],
                                              "score" => 1.5 }] })
assert_equal(Invalid, outcome.class, "realistic output score above maximum")
assert_equal("$.properties.results.items.properties.score.maximum",
             outcome.errors[0].schema_path, "output score schema path")

# --- Deterministic error paths and ordering -----------------------------

multi_schema = {
  "type" => "object",
  "properties" => {
    "n" => { "type" => "integer", "minimum" => 0, "maximum" => 10 }
  },
  "required" => ["n"],
  "additionalProperties" => false
}
outcome = validate_instance(multi_schema, { "n" => -2.5 })
assert_equal(Invalid, outcome.class, "multi-keyword failure Invalid")
assert_equal(2, outcome.errors.length, "two applicable keyword errors")
assert_equal("$.properties.n.type", outcome.errors[0].schema_path, "first keyword type")
assert_equal("type", outcome.errors[0].keyword, "first keyword name")
assert_equal("expected type integer, got number", outcome.errors[0].reason,
             "first keyword reason")
assert_equal("$.properties.n.minimum", outcome.errors[1].schema_path, "second keyword minimum")
assert_equal("minimum", outcome.errors[1].keyword, "second keyword name")
assert_equal("instance is less than minimum", outcome.errors[1].reason,
             "second keyword reason")
outcome_again = validate_instance(multi_schema, { "n" => -2.5 })
assert_equal(outcome.errors.length, outcome_again.errors.length, "error count deterministic")
assert_equal(outcome.errors[0].instance_path, outcome_again.errors[0].instance_path,
             "error instance path deterministic")
assert_equal(outcome.errors[0].schema_path, outcome_again.errors[0].schema_path,
             "error schema path deterministic")
assert_equal(outcome.errors[0].reason, outcome_again.errors[0].reason,
             "error reason deterministic")

outcome = validate_instance({ "type" => "object", "required" => ["a", "b"] }, {})
assert_equal(2, outcome.errors.length, "two missing required errors")
assert_equal('missing required property "a"', outcome.errors[0].reason, "required order a")
assert_equal('missing required property "b"', outcome.errors[1].reason, "required order b")

nested_array_schema = {
  "type" => "object",
  "properties" => {
    "items" => {
      "type" => "array",
      "items" => {
        "type" => "object",
        "required" => ["id"],
        "properties" => { "id" => { "type" => "integer" } }
      }
    }
  }
}
outcome = validate_instance(
  nested_array_schema,
  { "items" => [{ "id" => 1 }, { "id" => "bad" }] }
)
assert_equal(Invalid, outcome.class, "nested array object invalid")
assert_one_error(outcome, "$.items[1].id",
                 "$.properties.items.items.properties.id.type", "type",
                 "expected type integer, got string", "nested array path error")

puts "validator: PASS"
