# frozen_string_literal: true

# Compat probe: statement-position String append of a boxed integer is a
# codepoint append, not numeric stringification. Finding S02.
def compat_utf8_char(codepoint)
  text = +""
  text << codepoint
  text
end

values = [97, "x"]
puts compat_utf8_char(values[ARGV.length]).inspect
