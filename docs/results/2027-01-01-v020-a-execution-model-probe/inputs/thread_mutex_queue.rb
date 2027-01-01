# frozen_string_literal: true
q = Queue.new
m = Mutex.new
counter = 0
threads = []
4.times do |i|
  threads << Thread.new do
    100.times do
      m.synchronize { counter += 1 }
    end
    q << i
  end
end
threads.each { |t| t.join }
items = []
while !q.empty?
  items << q.pop
end
puts "joined=#{threads.all? { |t| !t.alive? }} counter=#{counter} items=#{items.length} unique=#{items.sort == [0, 1, 2, 3]}"
