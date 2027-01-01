# frozen_string_literal: true
m = Mutex.new
cv = ConditionVariable.new
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
result = nil
m.synchronize do
  result = cv.wait(m, 0.05)
end
elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
puts "timed_out=#{result.nil?} elapsed_ge_20ms=#{elapsed >= 0.02} elapsed_lt_2s=#{elapsed < 2.0}"
