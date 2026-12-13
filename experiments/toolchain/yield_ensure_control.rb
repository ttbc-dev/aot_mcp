# Control for the yield+ensure repros: same-frame begin/ensure with no
# yield boundary. The raise must propagate normally on every runtime —
# pins that the defect is specific to unwinding across a yield boundary,
# not to `ensure` itself.
#
# CRuby: prints "ensure ran" (stdout), reports `boom (RuntimeError)`
# (stderr), exits nonzero.
def same_frame
  begin
    raise "boom"
  ensure
    puts "ensure ran"
  end
end

same_frame

puts "after same_frame"
