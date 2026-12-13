# frozen_string_literal: true

# Compat probe: `extend self` + external `Mod.method` call. Blocker item 2.
module CompatExtendSelf
  extend self

  def one
    1
  end
end
puts CompatExtendSelf.one
