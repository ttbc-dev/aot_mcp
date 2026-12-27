# frozen_string_literal: true

# Exercises the unmodified mcp gem's frontmatter parser through its public
# MCP::Skill.from_directory entry point. Deterministic output for line-for-line
# CRuby 4.0.10 vs Spinel comparison. Usage: frontmatter_public_probe.rb ROOT

require "mcp/skill"

ROOT = ARGV.fetch(0)
CASE_DIR = File.join(ROOT, "pdf")
MANIFEST = File.join(CASE_DIR, "SKILL.md")
Dir.mkdir(ROOT) unless File.directory?(ROOT)
Dir.mkdir(CASE_DIR) unless File.directory?(CASE_DIR)
MAX_BLOCK_BYTES = 64 * 1024

# Deterministic JSON-like rendering without Hash#inspect's cross-runtime
# spacing difference and without requiring the bundled json package.
def render(value)
  case value
  when nil then "null"
  when true then "true"
  when false then "false"
  when Integer then value.to_s
  when Float then value.to_s
  when String then value.inspect
  when Array then "[#{value.map { |member| render(member) }.join(",")}]"
  when Hash then "{#{value.map { |key, member| "#{key.inspect}:#{render(member)}" }.join(",")}}"
  else "?#{value.class}"
  end
end

def show(label, bytes, manifest)
  File.binwrite(manifest, bytes)
  skill = MCP::Skill.from_directory(File.dirname(File.dirname(manifest))).find { |s| s.uri == "skill://pdf/SKILL.md" }
  puts "#{label}: ok #{render(skill.frontmatter)}"
rescue Exception => e
  if e.is_a?(ArgumentError) && e.message.include?("cannot be read (parse)")
    puts "#{label}: refused parse"
  elsif e.is_a?(ArgumentError)
    puts "#{label}: rejected other"
  else
    puts "#{label}: error #{e.class}"
  end
end

def show_summary(label, bytes, manifest)
  File.binwrite(manifest, bytes)
  skill = MCP::Skill.from_directory(File.dirname(File.dirname(manifest))).find { |s| s.uri == "skill://pdf/SKILL.md" }
  frontmatter = skill.frontmatter
  puts "#{label}: ok keys=#{frontmatter.keys.size} blob_bytes=#{frontmatter["blob"].bytesize}"
rescue Exception => e
  if e.is_a?(ArgumentError) && e.message.include?("cannot be read (parse)")
    puts "#{label}: refused parse"
  elsif e.is_a?(ArgumentError)
    puts "#{label}: rejected other"
  else
    puts "#{label}: error #{e.class}"
  end
end

def case_bytes(label, bytes, manifest)
  show(label, bytes, manifest)
end

# Valid scalar, mapping, and sequence frontmatter as a SKILL.md manifest.
case_bytes("valid_scalar", "---\nname: pdf\ndescription: probe\ncount: 3\nenabled: true\nratio: 1.5\n---\n", MANIFEST)
case_bytes("valid_mapping", "---\nname: pdf\ndescription: probe\nnested:\n  x: 1\n  y: ~\n---\n", MANIFEST)
case_bytes("valid_sequence", "---\nname: pdf\ndescription: probe\ntags:\n  - a\n  - b\nflow: [1, 2]\n---\n", MANIFEST)
case_bytes("valid_crlf", "---\r\nname: pdf\r\ndescription: probe\r\n---", MANIFEST)
case_bytes("valid_bom", "\xEF\xBB\xBF---\nname: pdf\ndescription: probe\n---\n".b, MANIFEST)

# Malformed YAML and extraction failures.
case_bytes("malformed_unclosed_flow", "---\nname: pdf\ndescription: probe\nbad: [unclosed\n---\n", MANIFEST)
case_bytes("malformed_bad_delimiter", "--- \nname: pdf\ndescription: probe\n---\n", MANIFEST)
case_bytes("malformed_unclosed_frontmatter", "---\nname: pdf\ndescription: probe\n", MANIFEST)
case_bytes("malformed_empty_block", "---\n---\n", MANIFEST)
case_bytes("malformed_top_level_sequence", "---\n- a\n---\n", MANIFEST)
case_bytes("malformed_invalid_utf8", "---\nname: \xFF\n---\n".b, MANIFEST)

# Safety rules: documents/directives/tags/aliases/merge keys/duplicates/keys.
case_bytes("second_document", "---\nname: pdf\ndescription: probe\n...\n---\nname: b\n---\n", MANIFEST)
case_bytes("document_end_marker", "---\nname: pdf\ndescription: probe\n...\n---\n", MANIFEST)
case_bytes("yaml_directive", "---\n%YAML 1.2\n---\nname: pdf\ndescription: probe\n---\n", MANIFEST)
case_bytes("tagged_value", "---\nname: pdf\ndescription: probe\ncount: !!int \"010\"\n---\n", MANIFEST)
case_bytes("tagged_key", "---\n!!str name: pdf\ndescription: probe\n---\n", MANIFEST)
case_bytes("alias_input", "---\nname: pdf\ndescription: probe\nbase: &b\n  x: 1\nother: *b\n---\n", MANIFEST)
case_bytes("merge_key", "---\n<<: {x: 1}\nname: pdf\ndescription: probe\n---\n", MANIFEST)
case_bytes("duplicate_key", "---\nname: pdf\nname: x\ndescription: probe\n---\n", MANIFEST)
case_bytes("integer_key", "---\nname: pdf\ndescription: probe\n1: a\n---\n", MANIFEST)
case_bytes("boolean_key", "---\nname: pdf\ndescription: probe\ntrue: a\n---\n", MANIFEST)
case_bytes("quoted_integer_key", "---\nname: pdf\ndescription: probe\n\"1\": a\n---\n", MANIFEST)
case_bytes("foreign_break_nel", "---\nname: pdf\u0085evil: injected\ndescription: probe\n---\n", MANIFEST)

# Documented frontmatter limits: 64 KiB block, 64-level nesting.
prefix = "name: pdf\ndescription: probe\nblob: \""
suffix = "\"\n"
filler = MAX_BLOCK_BYTES - prefix.bytesize - suffix.bytesize
show_summary("block_at_64kib", "---\n#{prefix}#{"x" * filler}#{suffix}---\n", MANIFEST)
show_summary("block_over_64kib", "---\n#{prefix}#{"x" * (filler + 1)}#{suffix}---\n", MANIFEST)

nested = ->(levels, leaf) { "---\nname: pdf\ndescription: probe\nx: #{"[" * levels}#{leaf}#{"]" * levels}\n---\n" }
case_bytes("nesting_62_scalar", nested.call(62, "0"), MANIFEST)
case_bytes("nesting_63_scalar", nested.call(63, "0"), MANIFEST)
case_bytes("nesting_63_empty", nested.call(63, ""), MANIFEST)
case_bytes("nesting_64_empty", nested.call(64, ""), MANIFEST)
case_bytes("nesting_30000", nested.call(30_000, "0"), MANIFEST)

# Plain scalar YAML 1.1 vs 1.2 divergence; non-finite; JSON safe integer range.
%w[yes 010 1:20 2001-01-01].each do |scalar|
  case_bytes("divergent_#{scalar}", "---\nname: pdf\ndescription: probe\nvalue: #{scalar}\n---\n", MANIFEST)
  case_bytes("quoted_#{scalar}", "---\nname: pdf\ndescription: probe\nvalue: \"#{scalar}\"\n---\n", MANIFEST)
end
case_bytes("accepted_true", "---\nname: pdf\ndescription: probe\nvalue: True\n---\n", MANIFEST)
case_bytes("accepted_null", "---\nname: pdf\ndescription: probe\nvalue: ~\n---\n", MANIFEST)
case_bytes("nonfinite_inf", "---\nname: pdf\ndescription: probe\nvalue: .inf\n---\n", MANIFEST)
case_bytes("nonfinite_nan", "---\nname: pdf\ndescription: probe\nvalue: .nan\n---\n", MANIFEST)
case_bytes("integer_max_safe", "---\nname: pdf\ndescription: probe\nvalue: 9007199254740991\n---\n", MANIFEST)
case_bytes("integer_over_safe", "---\nname: pdf\ndescription: probe\nvalue: 9007199254740992\n---\n", MANIFEST)
case_bytes("integer_over_safe_negative", "---\nname: pdf\ndescription: probe\nvalue: -9007199254740992\n---\n", MANIFEST)

puts "frontmatter_public_probe: DONE"
