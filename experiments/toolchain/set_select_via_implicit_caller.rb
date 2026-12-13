# Ported verbatim from shimpeiws/spike-spinel-devflow-r01-verify
# docs/results/2026-11-30-r01-set-select-investigation/repro/set_select_via_implicit_caller.rb
# (repo pinned per docs/results/2026-12-13-toolchain-candidate.md). R01 minimal
# form: implicit caller (initialize) before Struct.new, callee after.
# An Enumerable method mixed into a package class resolves when it is called
# in a method whose only live caller is an implicit one (initialize), with a
# Struct.new statement between the caller's and the callee's defs: the body's
# window opens before the receiver's class is live, but the call still meets
# the version the include makes.
require "set"

class G
  def initialize(members)
    m(members.to_set)
  end

  EMPTY = Struct.new(:x)

  def m(nodes)
    p nodes.select { |n| n > 0 }
  end
end

G.new([1, 2, 3])
