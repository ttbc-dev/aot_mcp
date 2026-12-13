# frozen_string_literal: true

# Compat probe: nil receiver must raise NoMethodError on the
# heterogeneous-Hash → argument → gsub polymorphic path. Finding S01.
def compat_splitlines(value)
  value.gsub("\r\n", "\n").split("\n")
end

slots = { "s" => "a\r\nb", "n" => nil, "i" => 42 }
puts compat_splitlines(slots["s"]).inspect
begin
  puts compat_splitlines(slots["n"]).inspect
rescue NoMethodError
  puts "NoMethodError"
end
