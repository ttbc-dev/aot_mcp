#!/usr/bin/env ruby
# frozen_string_literal: true

# Deadline-bounded command runner for shell verifiers (M3-C, issue #62;
# shared BoundedRun mechanics from issue #24). Runs one external command
# with stdout/stderr captured to separate files, kills the whole process
# group when the deadline fires, and sweeps orphans after exit.
#
#   ruby tools/bounded_exec.rb --deadline SECONDS \
#     --stdout FILE --stderr FILE [--chdir DIR] -- COMMAND [ARG...]
#
# Exit status:
#   0        child exited 0
#   124      deadline fired (marker written to <stdout>.timeout)
#   128+sig  child died by signal
#   N        child exit status N
#
# The caller checks the timeout marker together with exit 124, mirroring
# the BoundedRun boundary rule: a child that exits naturally at the
# deadline keeps its real status.

require_relative "bounded_run"

def usage
  warn "usage: bounded_exec.rb --deadline SECONDS --stdout FILE --stderr FILE [--chdir DIR] -- COMMAND [ARG...]"
  exit 2
end

deadline_raw = nil
stdout_path = nil
stderr_path = nil
chdir_path = nil
argv = ARGV.dup
while !argv.empty?
  case argv.first
  when "--deadline"
    argv.shift
    usage if argv.empty?
    deadline_raw = argv.shift
  when "--stdout"
    argv.shift
    usage if argv.empty?
    stdout_path = argv.shift
  when "--stderr"
    argv.shift
    usage if argv.empty?
    stderr_path = argv.shift
  when "--chdir"
    argv.shift
    usage if argv.empty?
    chdir_path = argv.shift
  when "--"
    argv.shift
    break
  else
    usage
  end
end
usage if argv.empty? || stdout_path.nil? || stderr_path.nil? || deadline_raw.nil?

begin
  deadline = BoundedRun.parse_deadline(deadline_raw, "--deadline", default: 300)
rescue ArgumentError => e
  warn "bounded-exec: FAIL - #{e.message}"
  exit 2
end

marker = "#{stdout_path}.timeout"
File.delete(marker) if File.exist?(marker)

result = BoundedRun.run(argv, log: stdout_path, err_log: stderr_path,
                               deadline: deadline, chdir: chdir_path || Dir.pwd)

if result.timed_out && result.status.signaled?
  File.write(marker, "deadline #{deadline}s exceeded\n")
  exit 124
end

status = result.status
if status.success?
  exit 0
elsif status.signaled?
  exit(128 + status.termsig.to_i)
else
  exit(status.exitstatus || 1)
end
