# frozen_string_literal: true

# Compat probe: dispatch on a frozen literal pulled through a
# symbol-keyed Hash. Finding S03.
h = { k: "s" }
v = h[:k]
puts v.empty?
puts v.length
puts v.match?(/s/)
