# frozen_string_literal: true

# Compat probe: Hash#inspect hash-rocket spacing — recorded by M0-B
# (issue #3) as divergence D01 on the previous pin (355f03cb) and
# re-verified on the current pin (22e95820). CRuby renders `{"k"=>1}`;
# the pinned Spinel renders `{"k" => 1}` for the same hash. This is a
# display-layer divergence only: JSON.generate wire output is identical
# on both runtimes (probes/messages_probe.rb passes). Workaround:
# ruby-mcp must never emit Hash#inspect where byte-identical output is
# required — serialize through JSON.generate instead.

puts({"k" => 1}.inspect)
puts({"outer" => {"inner" => 2}}.inspect)
