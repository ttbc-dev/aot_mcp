# Ported verbatim from shimpeiws/spike-spinel-devflow-r01-verify
# docs/results/2026-11-30-r01-set-select-investigation/repro/set_select_dispatch_include_fail.rb
# (repo pinned per docs/results/2026-12-13-toolchain-candidate.md). Second
# recorded failing variant of the R01 dispatch defect.
require "set"
class G
  def initialize(members, deps)
    member_set = members.to_set
    @cyclic = member_set.select { |n| info_for(deps, n).in_cycle }.to_set
    orderable = member_set - @cyclic
    p topological_order(orderable)
  end
  private
  EMPTY = Struct.new(:depends_on, :in_cycle, keyword_init: true)
           .new(depends_on: Set.new, in_cycle: false)
  def info_for(deps, n)
    deps[n] || EMPTY
  end
  def topological_order(nodes)
    x = nodes.include?(1)
    heap = nodes.select { |n| n > 0 }.to_a
    heap
  end
end
G.new([1,2,3], {})
