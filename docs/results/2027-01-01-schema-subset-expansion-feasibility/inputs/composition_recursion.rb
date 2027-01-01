# frozen_string_literal: true
# Isolated probe: bounded prototype evaluator for allOf/anyOf/oneOf/not
# with depth and work budgets. Output codes are fixed strings for
# deterministic cross-runtime comparison.

def value_type(value)
  return "null" if value.nil?
  return "boolean" if value == true || value == false
  return "string" if value.is_a?(String)
  return "integer" if value.is_a?(Integer)
  return "object" if value.is_a?(Hash)

  "other"
end

def eval_schema(schema, value, depth, budget)
  return "error:depth" if depth > 8
  budget[0] -= 1
  return "error:work" if budget[0] < 0
  return "error:false_schema" if schema == false
  return "ok" if schema == true
  return "error:schema_not_object" unless schema.is_a?(Hash)

  if schema.key?("const")
    return "error:const" unless schema["const"] == value
  end
  if schema.key?("type")
    return "error:type" unless schema["type"] == value_type(value)
  end
  if schema.key?("not")
    result = eval_schema(schema["not"], value, depth + 1, budget)
    return result if result == "error:work" || result == "error:depth"
    return "error:not" if result == "ok"
  end
  if schema.key?("allOf")
    list = schema["allOf"]
    i = 0
    while i < list.length
      result = eval_schema(list[i], value, depth + 1, budget)
      return result unless result == "ok"
      i += 1
    end
  end
  if schema.key?("anyOf")
    list = schema["anyOf"]
    matched = false
    i = 0
    while i < list.length
      result = eval_schema(list[i], value, depth + 1, budget)
      return result if result == "error:work" || result == "error:depth"
      matched = true if result == "ok"
      i += 1
    end
    return "error:anyOf" unless matched
  end
  if schema.key?("oneOf")
    list = schema["oneOf"]
    matches = 0
    i = 0
    while i < list.length
      result = eval_schema(list[i], value, depth + 1, budget)
      return result if result == "error:work" || result == "error:depth"
      matches += 1 if result == "ok"
      i += 1
    end
    return "error:oneOf_zero" if matches == 0
    return "error:oneOf_multiple" if matches > 1
  end
  "ok"
end

nested = {
  "allOf" => [
    { "type" => "object" },
    { "anyOf" => [
      { "const" => { "x" => 1 } },
      { "not" => { "type" => "string" } }
    ] }
  ],
  "oneOf" => [
    { "type" => "object", "const" => { "x" => 1 } },
    { "type" => "object", "const" => { "x" => 2 } }
  ]
}
puts "nested=#{eval_schema(nested, { "x" => 1 }, 0, [100])}"
puts "allof_fail=#{eval_schema({ "allOf" => [{ "type" => "string" }, { "type" => "integer" }] }, 1, 0, [100])}"
puts "anyof_fail=#{eval_schema({ "anyOf" => [{ "type" => "string" }, { "type" => "boolean" }] }, 1, 0, [100])}"
puts "oneof_zero=#{eval_schema({ "oneOf" => [{ "const" => 1 }, { "const" => 2 }] }, 3, 0, [100])}"
puts "oneof_multiple=#{eval_schema({ "oneOf" => [{ "type" => "integer" }, { "const" => 1 }] }, 1, 0, [100])}"
puts "not_fail=#{eval_schema({ "not" => { "type" => "integer" } }, 1, 0, [100])}"
puts "not_pass=#{eval_schema({ "not" => { "type" => "integer" } }, "a", 0, [100])}"
puts "true_schema=#{eval_schema(true, 1, 0, [100])}"
puts "false_schema=#{eval_schema(false, 1, 0, [100])}"
puts "work_bound=#{eval_schema({ "allOf" => [{ "type" => "integer" }, { "type" => "integer" }] }, 1, 0, [2])}"

deep = { "type" => "integer" }
10.times { deep = { "allOf" => [deep] } }
puts "depth_bound=#{eval_schema(deep, 1, 0, [1000])}"
