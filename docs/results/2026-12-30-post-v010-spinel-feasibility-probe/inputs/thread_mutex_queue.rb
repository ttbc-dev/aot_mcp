# frozen_string_literal: true
q = Queue.new
m = Mutex.new
counter = 0
t = Thread.new do
  m.synchronize { counter += 1 }
  q << "worker"
end
t.join
puts "thread=#{q.pop} counter=#{counter}"
