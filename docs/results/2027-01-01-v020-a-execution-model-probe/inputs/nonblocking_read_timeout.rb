# frozen_string_literal: true
r, w = IO.pipe
first = r.read_nonblock(16, exception: false)
ready = IO.select([r], nil, nil, 0.05)
w.write("abc")
second = r.read_nonblock(16, exception: false)
w.write("def\n")
third = r.read_nonblock(16, exception: false)
w.close
eof = r.read_nonblock(16, exception: false)
puts "first_wait=#{first == :wait_readable} timeout_nil=#{ready.nil?} second=#{second} third=#{third.strip} eof_nil=#{eof.nil?}"
r.close
