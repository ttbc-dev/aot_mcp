# frozen_string_literal: true

# Compat probe: `String#unicode_normalize` (needed by simpleidn IDNA).
# Blocker item 9 / finding S08.
puts "é".unicode_normalize(:nfc).length
