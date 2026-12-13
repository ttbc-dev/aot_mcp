# frozen_string_literal: true

# Compat probe: a Struct field named `members` must resolve to the stored
# field value, not member metadata. Finding S04.
CompatRec = Struct.new(:members, :other)
r = CompatRec.new([1, 2], "x")
puts r.members.inspect
