# frozen_string_literal: true
before = GC.stat(:heap_live_slots)
q = Queue.new
threads = []
4.times do
  threads << Thread.new do
    250.times { q << "x" }
  end
end
threads.each { |t| t.join }
drained = 0
while !q.empty?
  q.pop
  drained += 1
end
GC.start
after = GC.stat(:heap_live_slots)
puts "drained=#{drained} queue_empty=#{q.empty?} heap_growth_bounded=#{after - before < 100_000}"
