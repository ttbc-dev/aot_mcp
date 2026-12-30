# frozen_string_literal: true
r, w = IO.pipe
timeouts = Queue.new
events = Queue.new
state_mutex = Mutex.new
cancelled = false
reader = Thread.new do
  loop do
    ready = IO.select([r], nil, nil, 0.05)
    if ready.nil?
      timeouts << true
      next
    end
    chunk = r.readpartial(64)
    stop = state_mutex.synchronize { cancelled }
    events << chunk
    break if stop
  end
end
timeout_seen = timeouts.pop
state_mutex.synchronize { cancelled = true }
w.write("wake\n")
cancel_seen = false
10.times do
  begin
    events.pop(true)
    cancel_seen = true
    break
  rescue ThreadError
    sleep 0.01
  end
end
reader.join
puts "timeout_seen=#{timeout_seen} cancel_seen=#{cancel_seen}"
