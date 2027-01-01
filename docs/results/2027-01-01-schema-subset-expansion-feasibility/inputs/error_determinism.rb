# frozen_string_literal: true
# Isolated probe: deterministic error ordering independent of schema
# member insertion order, deterministic dotted paths, and sanitized
# failures that do not echo the rejected instance value.

def collect(schema, value, prefix, out)
  if schema.key?("type")
    expected = schema["type"]
    actual = nil
    if value.nil?
      actual = "null"
    elsif value == true || value == false
      actual = "boolean"
    elsif value.is_a?(String)
      actual = "string"
    elsif value.is_a?(Integer)
      actual = "integer"
    elsif value.is_a?(Hash)
      actual = "object"
    end
    out << "#{prefix}.type" unless actual == expected
  end
  if schema.key?("minimum")
    if value.is_a?(Integer) && value < schema["minimum"]
      out << "#{prefix}.minimum"
    end
  end
  if schema.key?("minLength")
    if value.is_a?(String) && value.length < schema["minLength"]
      out << "#{prefix}.minLength"
    end
  end
  if schema.key?("required")
    if value.is_a?(Hash)
      schema["required"].each do |name|
        out << "#{prefix}.required:#{name}" unless value.key?(name)
      end
    end
  end
  if schema.key?("properties")
    if value.is_a?(Hash)
      schema["properties"].each do |name, sub|
        if value.key?(name)
          collect(sub, value[name], "#{prefix}.properties.#{name}", out)
        end
      end
    end
  end
end

def result(schema, value)
  out = []
  collect(schema, value, "$", out)
  out.empty? ? "ok" : out.join(",")
end

schema_a = Hash.new
schema_a["required"] = ["x"]
schema_a["minLength"] = 3
schema_a["type"] = "string"
schema_a["minimum"] = 5
schema_a["properties"] = { "a" => { "type" => "integer", "minimum" => 10 } }

schema_b = Hash.new
schema_b["properties"] = { "a" => { "minimum" => 10, "type" => "integer" } }
schema_b["minimum"] = 5
schema_b["type"] = "string"
schema_b["minLength"] = 3
schema_b["required"] = ["x"]

a1 = result(schema_a, 1)
b1 = result(schema_b, 1)
puts "order_a=#{a1}"
puts "order_b=#{b1}"
puts "order_stable=#{a1 == b1}"

# A nested scalar emits two errors under one deterministic member path.
nested_schema = { "properties" => { "a" => { "type" => "string", "minimum" => 5 } } }
puts "nested_paths=#{result(nested_schema, { "a" => 1 })}"

secret = "SECRET-TOKEN-123"
secret_out = result({ "type" => "integer" }, secret)
puts "sanitized=#{!secret_out.include?("SECRET")}"
puts "secret_path=#{secret_out}"

puts "repeat_stable=#{a1 == result(schema_a, 1)}"
