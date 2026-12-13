# frozen_string_literal: true

# Compat probe: `Ractor` presence and `Regexp::NOENCODING` constant —
# regexp_parser references both (Ractor refs are `defined?`-guarded).
puts defined?(Ractor).inspect
puts Regexp::NOENCODING
