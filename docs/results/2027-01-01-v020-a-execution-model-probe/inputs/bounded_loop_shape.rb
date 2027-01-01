# frozen_string_literal: true
input_r, input_w = IO.pipe
output_r, output_w = IO.pipe
out_q = SizedQueue.new(8)
state = Mutex.new
cancelled = false
eof = false
dispatch = Queue.new
worker_started = Queue.new
writer = Thread.new do
  loop do
    line = out_q.pop
    if line == :close
      output_w.close
      break
    end
    output_w.write(line + "\n")
  end
end
reader = Thread.new do
  while (line = input_r.gets)
    text = line.strip
    if text.start_with?("CALL ")
      dispatch << text[5, text.length - 5]
    elsif text.start_with?("PING ")
      out_q << "PONG " + text[5, text.length - 5]
    elsif text.start_with?("CANCEL ")
      state.synchronize { cancelled = true }
    end
  end
  state.synchronize { eof = true }
end
worker = Thread.new do
  req = dispatch.pop
  worker_started << true
  loop do
    stop = state.synchronize { cancelled }
    break if stop
    sleep 0.005
  end
  out_q << "CANCELLED " + req
end
input_w.write("CALL 1\n")
worker_started.pop
input_w.write("PING 2\n")
first_line = output_r.gets.strip
alive_during_ping = worker.alive?
input_w.write("CANCEL 1\n")
input_w.close
reader.join
worker.join
out_q << :close
writer.join
rest = []
while (line = output_r.gets)
  rest << line.strip
end
output_r.close
lines = [first_line] + rest
prompt_ping = first_line == "PONG 2" && alive_during_ping
cancelled_line = lines.include?("CANCELLED 1")
threads_dead = !reader.alive? && !worker.alive? && !writer.alive?
puts "ping_line=#{first_line} cancel_line=#{lines[1]} lines=#{lines.length} prompt_ping=#{prompt_ping} cancel_observed=#{cancelled_line} eof_seen=#{eof} threads_dead=#{threads_dead}"
