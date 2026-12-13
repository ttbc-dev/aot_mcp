# Minimal repro for the recorded "yielded-block unwind + ensure
# misdelivery" Spinel divergence (devflow spike native-io-slice results).
# An exception unwinding out of a *yielded* block through a method frame
# with a pending `ensure` is misdelivered: the ensure runs and the
# process exits 0 silently instead of reporting the raise.
#
# CRuby: prints "ensure ran" (stdout), reports `boom (RuntimeError)`
# (stderr), exits nonzero.
def with_ensure
  begin
    yield
  ensure
    puts "ensure ran"
  end
end

with_ensure do
  raise "boom"
end

puts "after with_ensure"
