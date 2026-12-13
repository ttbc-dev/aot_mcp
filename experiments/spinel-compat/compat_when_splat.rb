# frozen_string_literal: true

# Compat probe: `when *splat` against an untyped element. Finding S06.
COMPAT_TAGS = %w[a b].freeze
x = [1, 2]
puts case x
     when *COMPAT_TAGS then "tag"
     else "other:#{x.inspect}"
     end
