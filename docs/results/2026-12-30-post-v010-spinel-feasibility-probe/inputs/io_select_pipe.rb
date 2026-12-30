# frozen_string_literal: true
r, w = IO.pipe
w.write("hello\n")
w.close
ready = IO.select([r], nil, nil, 1.0)
line = r.gets
puts "ready=#{!ready.nil?} line=#{line.inspect}"
