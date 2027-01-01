# frozen_string_literal: true
input_r, input_w = IO.pipe
stop_r, stop_w = IO.pipe
state = Mutex.new
cancelled = false
steps = 0
reader = Thread.new do
  loop do
    ready = IO.select([input_r, stop_r], nil, nil, 0.05)
    next if ready.nil?
    break if ready[0].include?(stop_r)
    line = input_r.gets
    break if line.nil?
    if line.start_with?("cancel")
      state.synchronize { cancelled = true }
      stop_w.write("x")
      break
    end
  end
end
worker = Thread.new do
  loop do
    stop = state.synchronize { cancelled }
    break if stop
    steps += 1
    sleep 0.005
  end
end
sleep 0.02
input_w.write("cancel:req-1\n")
reader.join
stop_w.close
worker.join
input_w.close
input_r.close
stop_r.close
puts "cancel_observed=#{cancelled} worker_stopped=#{!worker.alive?} reader_stopped=#{!reader.alive?} bounded_steps=#{steps < 1000}"
