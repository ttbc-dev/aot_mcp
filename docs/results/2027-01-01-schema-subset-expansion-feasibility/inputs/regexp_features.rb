# frozen_string_literal: true
# Isolated probe: Ruby Regexp feature shapes relevant to JSON Schema
# pattern/patternProperties (anchors, classes, unicode properties,
# lookaround, flags, unanchored search, invalid-pattern rejection).
# This records what the runtime's Ruby regexp engine accepts; it does
# not claim ECMA-262 equivalence (see result doc).

ascii = Regexp.new("^[a-z]+$")
puts "ascii=#{ascii.match?("abc")}:#{ascii.match?("a1")}"

anchors = Regexp.new("\\Afoo\\z")
puts "anchors=#{anchors.match?("foo")}:#{anchors.match?("xfooy")}"

caret = Regexp.new("^foo$")
puts "caret_newline=#{caret.match?("foo\n")}"

lookahead = Regexp.new("foo(?=bar)")
puts "lookahead=#{lookahead.match?("foobar")}:#{lookahead.match?("foobaz")}"

lookbehind = Regexp.new("(?<=foo)bar")
puts "lookbehind=#{lookbehind.match?("foobar")}:#{lookbehind.match?("bazbar")}"

unicode = Regexp.new("\\p{L}+")
puts "unicode=#{unicode.match?("é")}:#{unicode.match?("123")}"

# Numeric flag values: 1 = IGNORECASE, 4 = MULTILINE (dot matches newline).
dotall = Regexp.new("a.b", 4)
puts "dotall=#{dotall.match?("a\nb")}"

icase = Regexp.new("abc", 1)
puts "icase=#{icase.match?("ABC")}"

substring = Regexp.new("[0-9]+")
puts "substring=#{substring.match?("ab12cd")}"

named = Regexp.new("(?<word>[a-z]+)")
puts "named=#{named.match?("abc")}"

invalid_rejected = false
begin
  Regexp.new("(")
rescue StandardError
  invalid_rejected = true
end
puts "invalid_rejected=#{invalid_rejected}"
