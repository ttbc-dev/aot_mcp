# frozen_string_literal: true
q = Queue.new
error_class = nil
t = Thread.new do
  begin
    raise "boom"
  ensure
    q << "cleaned"
  end
end
begin
  t.join
rescue StandardError => e
  error_class = e.class.name
end
puts "cleaned=#{q.pop == 'cleaned'} reraised=#{error_class == 'RuntimeError'} dead=#{!t.alive?}"
