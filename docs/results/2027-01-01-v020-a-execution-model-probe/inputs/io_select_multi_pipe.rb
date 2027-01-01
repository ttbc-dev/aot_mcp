# frozen_string_literal: true
p1r, p1w = IO.pipe
p2r, p2w = IO.pipe
timeout = IO.select([p1r, p2r], nil, nil, 0.05)
p2w.write("second\n")
ready = IO.select([p1r, p2r], nil, nil, 1.0)
selected = ready[0]
line = selected[0].gets
puts "timeout_nil=#{timeout.nil?} selected_second=#{selected.length == 1 && selected[0] == p2r} line=#{line.strip} same_object=#{selected[0].equal?(p2r)}"
p1r.close
p1w.close
p2r.close
p2w.close
