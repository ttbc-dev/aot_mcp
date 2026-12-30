# frozen_string_literal: true

# Bounded subprocess execution shared by the product-test runners
# (issue #24): spawn a command, capture stdout+stderr to a fresh log
# file, kill the child when it outlives the deadline, and report whether
# the deadline fired. A hung child is a recorded status — never an
# unbounded stall of the gate, and the kill reaches the child's whole
# process group, so spawned descendants cannot outlive the bound.
module BoundedRun
  Result = Struct.new(:status, :timed_out)

  # Spawn +argv+ (Array) with stdout+stderr written to +log+ (truncated
  # first, so a log is always this run's output). Returns a Result with
  # the child's Process::Status and whether the deadline fired. On
  # timeout the child's whole process group is SIGKILLed and the child
  # reaped before returning — the bound applies to the spawned process
  # tree, not just the leader: the child starts its own group
  # (pgroup: true), so kill(-pid) reaches every descendant, and a
  # post-wait sweep kills anything the leader orphaned before exiting.
  #
  # Boundary note: a child that exits naturally in the same instant the
  # deadline fires still reports its real exit status — callers should
  # classify TIMEOUT only when the deadline fired AND the wait ended
  # signaled, so a genuine failure at the boundary keeps its real label
  # and the race can only mislabel a child that died by signal anyway.
  # A descendant that detaches into its own session/group escapes the
  # sweep — a documented limit of POSIX process-group cleanup.
  def self.run(argv, log:, deadline:, chdir:, err_log: nil, env: {})
    File.open(log, "w") do |io|
      err_io = err_log ? File.open(err_log, "w") : io
      begin
        pid = Process.spawn(env, *argv, chdir: chdir, out: io, err: err_io, pgroup: true)
        timed_out = false
        watcher = Thread.new do
          sleep deadline
          timed_out = true
          begin
            Process.kill("KILL", -pid)
          rescue Errno::ESRCH, Errno::EPERM
          end
        end
        _, status = Process.wait2(pid)
        watcher.kill
        watcher.join
        begin
          Process.kill("KILL", -pid)
        rescue Errno::ESRCH, Errno::EPERM
        end
        Result.new(status, timed_out)
      ensure
        err_io.close if err_log && !err_io.closed?
      end
    end
  end

  # Resolve a deadline in seconds with the same contract as
  # SMOKE_DEADLINE: digit shape first (a digit string too long for the
  # platform integer is rejected, never silently truncated), leading
  # zeros normalize to decimal, and the value must sit in 1..max. An
  # invalid value raises ArgumentError — callers report it as a usage
  # error before any side effect, so a bad deadline can never disarm
  # the bound.
  def self.parse_deadline(raw, name, default:, max: 3600)
    return default if raw.nil?

    unless raw.match?(/\A\d{1,10}\z/)
      raise ArgumentError, "#{name} must be a positive integer of seconds: #{raw.inspect}"
    end
    value = raw.to_i
    unless value >= 1 && value <= max
      raise ArgumentError, "#{name} must be within 1..#{max} seconds: #{raw.inspect}"
    end
    value
  end
end
