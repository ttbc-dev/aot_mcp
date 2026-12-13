# frozen_string_literal: true

# Compat probe: multi-class rescue clause dispatch. Finding S07.
begin
  raise Errno::ENOENT, "nope"
rescue Errno::ENOENT, ArgumentError => e
  puts e.respond_to?(:exit_code) ? "has-exit" : "rescued:#{e.class}"
end
