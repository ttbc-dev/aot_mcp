# frozen_string_literal: true

# Compat probe: `&block` captured by a nested proc. Blocker item 4.
def compat_wrap(&block)
  holder = proc { block.call }
  holder.call
end
compat_wrap { puts "block-ok" }
