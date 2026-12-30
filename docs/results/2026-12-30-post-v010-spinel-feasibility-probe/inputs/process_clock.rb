# frozen_string_literal: true
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
sleep 0.01
t1 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
puts "elapsed_positive=#{t1 > t0}"
