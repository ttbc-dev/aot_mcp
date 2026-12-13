# frozen_string_literal: true

# Compat probe: multiple assignment over `Process.waitpid2(pid, WNOHANG)`.
# Finding I01. The nonblocking call on a still-running child returns nil
# deterministically; the second call reaps.
pid = Process.spawn("sleep 0.5")
_pid2, status = Process.waitpid2(pid, Process::WNOHANG)
puts status.inspect
Process.waitpid2(pid)
puts "reaped"
