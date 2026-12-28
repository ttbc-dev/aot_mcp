# frozen_string_literal: true

# Minimal reproducer for the first post-#19976 refusal in regexp_parser
# (regexp_parser/syntax/version_lookup.rb:64): a reachable bare const_set
# call with a name known only at run time is refused at compile time.
# Expected on CRuby 4.0.10: prints "true", exit 0.
# Changing the call to self.const_set compiles and raises NotImplementedError
# at run time, as docs/limitations.md describes.
module M
  def self.set_name(name)
    const_set(name, Object)
  end
end

M.set_name("X")
puts M.const_defined?(:X)
