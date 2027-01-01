# frozen_string_literal: true
queue = SizedQueue.new(4)
output_r, output_w = IO.pipe
producers = 2
per_producer = 50
max_queue = 0
writer = Thread.new do
  count = 0
  while count < producers * per_producer
    msg = queue.pop
    if queue.size > max_queue
      max_queue = queue.size
    end
    output_w.write(msg + "\n")
    count += 1
  end
  output_w.close
end
producer_threads = []
producers.times do |p|
  producer_threads << Thread.new do
    per_producer.times do |i|
      queue << "p#{p}-i#{i}"
    end
  end
end
producer_threads.each { |t| t.join }
writer.join
lines = []
while (line = output_r.gets)
  lines << line.strip
end
output_r.close
expected = {}
producers.times do |p|
  per_producer.times do |i|
    expected["p#{p}-i#{i}"] = true
  end
end
all_present = expected.keys.all? { |k| lines.include?(k) }
puts "messages=#{lines.length} unique=#{lines.uniq.length} all_present=#{all_present} bounded=#{max_queue <= 4} line_shape=#{lines.all? { |l| l.start_with?("p") }}"
