# frozen_string_literal: true

# Compat probe: `method_missing`/`respond_to_missing?` dispatch — relied on
# by SDK `server_context.rb` fallback.
class CompatMM
  def method_missing(name, *args)
    "mm:#{name}"
  end

  def respond_to_missing?(name, include_private = false)
    true
  end
end
puts CompatMM.new.whatever
puts CompatMM.new.respond_to?(:whatever)
