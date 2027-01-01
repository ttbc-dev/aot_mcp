# frozen_string_literal: true
start = Process.clock_gettime(Process::CLOCK_MONOTONIC)
deadline = start + 0.02
non_monotonic = false
iterations = 0
loop do
  now = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  break if now >= deadline
  non_monotonic = true if now < start
  iterations += 1
  sleep 0.005 if iterations % 2 == 0
end
finished = Process.clock_gettime(Process::CLOCK_MONOTONIC)
puts "non_monotonic=#{non_monotonic} reached_deadline=#{finished >= deadline} elapsed_ge_zero=#{finished - start >= 0.0}"
