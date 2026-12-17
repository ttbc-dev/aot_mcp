# frozen_string_literal: true

# Bounded subprocess execution shared by the product-test runners
# (issue #24): spawn a command, capture stdout+stderr to a fresh log
# file, kill the child when it outlives the deadline, and report whether
# the deadline fired. A hung child is a recorded status — never an
# unbounded stall of the gate, and the kill reaches the spawned pid
# itself rather than a wrapper.
module BoundedRun
  Result = Struct.new(:status, :timed_out)

  # Spawn +argv+ (Array) with stdout+stderr written to +log+ (truncated
  # first, so a log is always this run's output). Returns a Result with
  # the child's Process::Status and whether the deadline fired. On
  # timeout the child is SIGKILLed and reaped before returning.
  #
  # Boundary note: a child that exits naturally in the same instant the
  # deadline fires still reports its real exit status — callers should
  # classify TIMEOUT only when the deadline fired AND the wait ended
  # signaled, so a genuine failure at the boundary keeps its real label
  # and the race can only mislabel a child that died by signal anyway.
  def self.run(argv, log:, deadline:, chdir:)
    File.open(log, "w") do |io|
      pid = Process.spawn(*argv, chdir: chdir, out: io, err: io)
      timed_out = false
      watcher = Thread.new do
        sleep deadline
        timed_out = true
        begin
          Process.kill("KILL", pid)
        rescue Errno::ESRCH, Errno::EPERM
        end
      end
      _, status = Process.wait2(pid)
      watcher.kill
      watcher.join
      Result.new(status, timed_out)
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
