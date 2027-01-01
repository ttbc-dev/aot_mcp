# frozen_string_literal: true
q = Queue.new
threads = []
8.times do |i|
  threads << Thread.new do
    500.times do |j|
      q << i * 1000 + j
    end
  end
end
threads.each { |t| t.join }
count = 0
while !q.empty?
  q.pop
  count += 1
end
cycle = []
4.times do
  cycle << Thread.new { sleep 0.001 }
end
cycle.each { |t| t.join }
dec = threads.all? { |t| !t.alive? }
dec = dec && cycle.all? { |t| !t.alive? }
puts "items=#{count} queue_empty=#{q.empty?} threads_dead=#{dec}"
