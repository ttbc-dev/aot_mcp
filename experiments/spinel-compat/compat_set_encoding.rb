# frozen_string_literal: true

# Compat probe: `IO#set_encoding` on stdio. Blocker item 3.
$stdout.set_encoding("UTF-8")
puts "enc-ok"
