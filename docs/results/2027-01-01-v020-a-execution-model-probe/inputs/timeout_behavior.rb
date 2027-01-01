# frozen_string_literal: true
require "timeout"
raised = false
t0 = Process.clock_gettime(Process::CLOCK_MONOTONIC)
begin
  Timeout.timeout(0.05) { sleep 1.0 }
rescue Timeout::Error
  raised = true
end
elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - t0
completed = Timeout.timeout(0.5) { :ok }
puts "raised=#{raised} completed=#{completed == :ok} bounded=#{elapsed < 0.9}"
