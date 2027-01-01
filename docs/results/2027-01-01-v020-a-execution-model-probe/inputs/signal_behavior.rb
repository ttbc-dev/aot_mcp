# frozen_string_literal: true
received = false
previous = Signal.trap("USR1") { received = true }
Process.kill("USR1", Process.pid)
i = 0
while !received && i < 200
  sleep 0.005
  i += 1
end
Signal.trap("USR1", previous)
puts "received=#{received} waited=#{i < 200}"
