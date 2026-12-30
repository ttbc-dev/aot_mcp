# frozen_string_literal: true
r, w = IO.pipe
events = Queue.new
reader = Thread.new do
  loop do
    ready = IO.select([r], nil, nil, 0.05)
    next if ready.nil?
    chunk = r.readpartial(64)
    events << chunk
    break
  end
end
cancel_seen = false
w.write("cancel\n")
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
puts "cancel_seen=#{cancel_seen}"
