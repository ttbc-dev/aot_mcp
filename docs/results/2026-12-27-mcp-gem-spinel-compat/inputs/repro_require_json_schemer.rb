# frozen_string_literal: true

# Reduced reproducer for the AOT compile slowdown reached after #19976:
# json_schemer alone (transitively loads regexp_parser, hana, simpleidn,
# bigdecimal). Expect a compile that stays in analysis_fixpoint past the
# timeout budget. Pass the gem lib directories with -I.
require "json_schemer"

puts JSONSchemer.name
