# frozen_string_literal: true

# Reduced reproducer for the first post-#19976 compile refusal reached while
# compiling the unmodified mcp gem: require "regexp_parser" alone.
# Uses the same dependency gem installed in /tmp/mcp-gemhome110 (regexp_parser
# 2.14.0); pass its lib directory with -I.
require "regexp_parser"

puts Regexp::Parser::VERSION
