# frozen_string_literal: true
# Isolated probe: bounded declaration/evaluation negative controls.
# Over-bound depth/count/pattern shapes and non-local references are
# rejected before any expensive regexp/network/recursion work; failures
# carry fixed sanitized codes.

MAX_DEPTH = 64
MAX_SUBSCHEMAS = 100
MAX_PATTERN_LENGTH = 512

def walk_schema(schema, depth, budget)
  return "error:depth" if depth > MAX_DEPTH
  budget[0] += 1
  return "error:count" if budget[0] > MAX_SUBSCHEMAS
  return "ok" unless schema.is_a?(Hash)

  schema.each_key do |keyword|
    if keyword == "pattern"
      pattern = schema[keyword]
      return "error:pattern_shape" unless pattern.is_a?(String)
      return "error:pattern_too_long" if pattern.length > MAX_PATTERN_LENGTH
      # Minimal non-ECMA construct gate before any Regexp compilation.
      return "error:unsupported_pattern" if pattern.include?("\\A") || pattern.include?("(?#")
    elsif keyword == "properties"
      props = schema[keyword]
      return "error:properties_shape" unless props.is_a?(Hash)
      props.each do |_name, sub|
        outcome = walk_schema(sub, depth + 1, budget)
        return outcome unless outcome == "ok"
      end
    elsif keyword == "$ref"
      ref = schema[keyword]
      return "error:ref_shape" unless ref.is_a?(String)
      return "error:external_ref" unless ref.start_with?("#")
    end
  end
  "ok"
end

deep = { "type" => "string" }
65.times { deep = { "properties" => { "x" => deep } } }
puts "deep_schema=#{walk_schema(deep, 0, [0])}"

wide = Hash.new
props = Hash.new
i = 0
while i < 101
  props["k#{i}"] = { "type" => "string" }
  i += 1
end
wide["properties"] = props
puts "wide_schema=#{walk_schema(wide, 0, [0])}"

long_pattern = String.new
i = 0
while i < 600
  long_pattern = long_pattern + "a"
  i += 1
end
puts "long_pattern=#{walk_schema({ "pattern" => long_pattern }, 0, [0])}"
puts "non_ecma_pattern=#{walk_schema({ "pattern" => "\\Afoo\\z" }, 0, [0])}"
puts "invalid_pattern_shape=#{walk_schema({ "pattern" => 7 }, 0, [0])}"
puts "external_ref=#{walk_schema({ "$ref" => "http://example.invalid/s" }, 0, [0])}"
puts "local_ref=#{walk_schema({ "$ref" => "#/$defs/x" }, 0, [0])}"
