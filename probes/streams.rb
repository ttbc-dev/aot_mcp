# frozen_string_literal: true

# Probe: whole-input stdio behavior — read newline-delimited frames from
# stdin, write a reply line per frame, flush before exit, clean stdout.
# Interactive flush/partial-input behavior is M0-C scope; this seed only
# pins the batch-mode path shared by both runtimes.
#
# Input comes from probes/streams.in (piped by the check harness).

count = 0
malformed = 0

while (line = $stdin.gets)
  line = line.chomp
  next if line.empty?

  count += 1
  if line.start_with?("{") && line.end_with?("}")
    $stdout.puts "frame#{count}:#{line.length}B"
  else
    malformed += 1
    $stdout.puts "malformed#{count}"
  end
end

$stdout.flush
puts "total:#{count} malformed:#{malformed} eof:true"
