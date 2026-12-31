# frozen_string_literal: true

# Standalone behavioral probe for unmodified regexp_parser 2.14.0.
# Exercises require, parse, scan, lex, expression/traversal methods, and
# MatchLength (including the Regexp#match? guard).
require "regexp_parser"

puts "regexp_parser_version=#{Regexp::Parser::VERSION}"

pattern = '(?<word>[a-z]+)-\d{2,4}(?:!|$)'
root = Regexp::Parser.parse(pattern)
puts "root_class=#{root.class.name}"
puts "root_to_s=#{root.to_s}"
puts "root_to_s_base=#{root.to_s(:base)}"
puts "root_to_s_original=#{root.to_s(:original)}"
puts "root_terminal=#{root.terminal?}"
puts "root_children=#{root.expressions.length}"
puts "root_to_re=#{root.to_re.source}"

root.each_expression do |exp|
  puts [
    "expr",
    exp.nesting_level,
    exp.type,
    exp.token,
    exp.text,
    exp.starts_at,
    exp.ends_at,
    exp.base_length,
    exp.full_length,
    exp.terminal?,
    exp.quantified?,
    exp.optional?,
    exp.capturing?,
    exp.strfregexp("%o %i %q %t %T")
  ].join("|")
end

root.traverse do |event, exp, index|
  puts ["event", event, index, exp.type, exp.token, exp.text].join("|")
end

puts "match_root=#{root == Regexp::Parser.parse(pattern)}"
puts "match_diff=#{root == Regexp::Parser.parse('abc')}"
first = root.expressions[0]
puts "type_query=#{first.type?(:group)}"
puts "is_query=#{first.is?(:named, :group)}"
puts "one_of_query=#{first.one_of?(:group => :*)}"
puts "find_root=#{first.find_root.equal?(root)}"

quant_exp = root.expressions.reverse.find { |exp| exp.quantified? }
puts "quant=#{quant_exp.text} min=#{quant_exp.quantifier.min} max=#{quant_exp.quantifier.max} text=#{quant_exp.quantifier.text}"

Regexp::Scanner.scan(pattern).each do |tok|
  puts ["scan", tok[0], tok[1], tok[2], tok[3], tok[4]].join("|")
end

Regexp::Lexer.lex(pattern).each do |tok|
  puts [
    "lex", tok.type, tok.token, tok.text, tok.ts, tok.te,
    tok.level, tok.set_level, tok.conditional_level, tok.length
  ].join("|")
end

literal = Regexp::Parser.parse("abc")
ml = literal.match_length
puts "literal_match_length=#{ml.min},#{ml.max},#{ml.fixed?},#{ml.include?(3)},#{ml.include?(2)}"
puts "literal_match_length_to_re=#{ml.to_re.source}"

options_root = Regexp::Parser.parse(/ab+c/i)
puts "options_to_s=#{options_root.to_s} ignore_case=#{options_root.options[:i]}"

begin
  Regexp::Parser.parse("(")
  puts "parse_error=none"
rescue Regexp::Parser::Error => e
  puts "parse_error=#{e.class.name}"
end

puts "regexp_parser_probe: DONE"
