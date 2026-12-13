# Ported verbatim from shimpeiws/spike-spinel-devflow-r01-verify
# docs/results/2026-11-30-r01-set-select-investigation/repro/set_select_dispatch_ordered_pass.rb
# (repo pinned per docs/results/2026-12-13-toolchain-candidate.md). Order
# control: EMPTY moved lexically before initialize — passes on b3719ce6 too.
require "set"
class G
  EMPTY = Struct.new(:depends_on, :in_cycle, keyword_init: true)
           .new(depends_on: Set.new, in_cycle: false)
  def initialize(members, deps)
    member_set = members.to_set
    @cyclic = member_set.select { |n| info_for(deps, n).in_cycle }.to_set
    orderable = member_set - @cyclic
    p topological_order(orderable)
  end
  private
  def info_for(deps, n)
    deps[n] || EMPTY
  end
  def topological_order(nodes)
    heap = nodes.select { |n| n > 0 }.to_a
    heap
  end
end
G.new([1,2,3], {})
