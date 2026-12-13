# Structured variant of the yielded-block unwind + ensure misdelivery
# divergence, mirroring the recorded trigger shape: a `with_env`-style
# helper (begin/ensure + yield) wrapping an `assert_raises`-style inner
# helper (begin/rescue + yield). The raise unwinds out of the inner
# yielded block while the outer frame's ensure is pending on the block's
# lexical home chain.
#
# CRuby: prints all four lines, exit 0.
def with_ensure
  begin
    yield
  ensure
    puts "ensure ran"
  end
end

def assert_raises
  begin
    yield
  rescue => error
    return error
  end
  nil
end

with_ensure do
  caught = assert_raises { raise "boom" }
  puts "caught: #{caught.class}: #{caught.message}"
  puts "after inner rescue"
end

puts "done"
