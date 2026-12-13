# frozen_string_literal: true

# Compat probe: yielded-block + `ensure` unwinding (recorded misdelivery).
def compat_with_res
  yield
ensure
  puts "ensured"
end
compat_with_res { puts "yielded" }
