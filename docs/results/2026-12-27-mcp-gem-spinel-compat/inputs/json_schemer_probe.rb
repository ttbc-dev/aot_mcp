# frozen_string_literal: true

# Minimal unmodified json_schemer 2.5.0 probe: requires the gem and validates
# two small schemas against valid and invalid values. Deterministic output for
# line-for-line CRuby 4.0.10 vs Spinel comparison. Pass the gem lib directories
# with -I (excluding the external bigdecimal gem so Spinel uses its bundled
# package).
require "json_schemer"

puts "json_schemer=#{JSONSchemer::VERSION}"

object_schema = {
  "type" => "object",
  "properties" => { "a" => { "type" => "integer" } },
  "required" => ["a"],
  "additionalProperties" => false
}
object_schemer = JSONSchemer.schema(object_schema)
puts "object_valid=#{object_schemer.valid?({ "a" => 1 })}"
puts "object_invalid_type=#{object_schemer.valid?({ "a" => "x" })}"
puts "object_invalid_missing=#{object_schemer.valid?({})}"

array_schema = {
  "type" => "array",
  "items" => { "type" => "string", "minLength" => 2 }
}
array_schemer = JSONSchemer.schema(array_schema)
puts "array_valid=#{array_schemer.valid?(["ab", "cd"])}"
puts "array_invalid_short=#{array_schemer.valid?(["a"])}"
puts "array_invalid_type=#{array_schemer.valid?(["ab", 2])}"

puts "json_schemer_probe: DONE"
