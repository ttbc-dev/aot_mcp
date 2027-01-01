# frozen_string_literal: true
m = Mutex.new
cv = ConditionVariable.new
ready = false
observed = false
waiter = Thread.new do
  m.synchronize do
    while !ready
      cv.wait(m)
    end
    observed = true
  end
end
sleep 0.02
m.synchronize do
  ready = true
  cv.signal
end
waiter.join
puts "observed=#{observed} waiter_dead=#{!waiter.alive?}"
