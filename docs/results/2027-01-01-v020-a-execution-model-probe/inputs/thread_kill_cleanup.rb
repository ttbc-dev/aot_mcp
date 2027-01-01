# frozen_string_literal: true
q = Queue.new
t = Thread.new do
  begin
    loop { sleep 0.01 }
  ensure
    q << "ensured"
  end
end
sleep 0.03
t.kill
t.join
puts "ensured=#{q.pop == 'ensured'} dead=#{!t.alive?}"
