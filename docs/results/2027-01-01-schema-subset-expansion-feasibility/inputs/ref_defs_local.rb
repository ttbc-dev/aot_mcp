# frozen_string_literal: true
# Isolated probe: local-only $ref/$defs JSON Pointer traversal, cycle
# depth guard, and rejection of external/file/relative references.
# Pure Ruby hash traversal; no network or file access exists here.

def decode_token(token)
  token.gsub("~1", "/").gsub("~0", "~")
end

def resolve_pointer(root, frag, depth)
  return "error:depth" if depth > 16
  return "ok:root" if frag == ""
  return "error:invalid_pointer" unless frag.start_with?("/")

  node = root
  frag[1..-1].split("/").each do |raw|
    token = decode_token(raw)
    return "error:missing_target" unless node.is_a?(Hash)
    return "error:missing_target" unless node.key?(token)

    node = node[token]
  end
  if node.is_a?(Hash) && node.key?("type") && node["type"].is_a?(String)
    return "ok:type=#{node["type"]}"
  end
  "ok:resolved"
end

def resolve_ref(root, ref, depth)
  return "error:depth" if depth > 16
  return "error:non_string_ref" unless ref.is_a?(String)
  return "error:external_ref" unless ref.start_with?("#")

  resolve_pointer(root, ref[1..-1], depth)
end

def follow_cycle(node, depth)
  return "error:depth" if depth > 4
  return "error:missing_node" unless node.is_a?(Hash)
  properties = node["properties"]
  return "error:missing_properties" unless properties.is_a?(Hash)

  ref_node = properties["next"]
  return "error:missing_ref_node" unless ref_node.is_a?(Hash)
  ref = ref_node["$ref"]
  return "error:missing_ref" unless ref.is_a?(String)
  return "error:external_ref" unless ref == "#/$defs/node"

  follow_cycle(node, depth + 1)
end

defs = Hash.new
defs["name"] = { "type" => "string" }
defs["a/b"] = { "type" => "integer" }
defs["tilde~key"] = { "type" => "boolean" }
defs["node"] = {
  "type" => "object",
  "properties" => { "next" => { "$ref" => "#/$defs/node" } }
}
root = Hash.new
root["$defs"] = defs
root["$ref"] = "#/$defs/name"

puts "local_ref=#{resolve_ref(root, "#/$defs/name", 0)}"
puts "slash_escape=#{resolve_ref(root, "#/$defs/a~1b", 0)}"
puts "tilde_escape=#{resolve_ref(root, "#/$defs/tilde~0key", 0)}"
puts "root_ref=#{resolve_ref(root, "#", 0)}"
puts "missing_ref=#{resolve_ref(root, "#/$defs/absent", 0)}"
puts "external_ref=#{resolve_ref(root, "https://example.invalid/s.json#/$defs/x", 0)}"
puts "file_ref=#{resolve_ref(root, "file:///tmp/s.json#/$defs/x", 0)}"
puts "relative_ref=#{resolve_ref(root, "other.json#/$defs/x", 0)}"
puts "cycle_depth=#{follow_cycle(defs["node"], 0)}"
