# frozen_string_literal: true

# Compat probe: `rescue <variable>` class-matching (recorded unreliable).
class CompatMyErr < StandardError; end
k = CompatMyErr
begin
  raise CompatMyErr, "x"
rescue k => e
  puts "rescued-var:#{e.message}"
end
