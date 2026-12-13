# frozen_string_literal: true

# Compat probe: stored/forwarded block + begin/ensure cleanup. Finding I02.
def compat_run(&blk)
  begin
    blk.call
  ensure
    puts "cleanup"
  end
end
compat_run { puts "body" }
