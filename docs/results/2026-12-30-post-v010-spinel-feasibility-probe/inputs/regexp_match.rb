# frozen_string_literal: true
re = Regexp.new("^[a-z]+$")
puts "match=#{re.match?("abc")} reject=#{re.match?("a1")}"
