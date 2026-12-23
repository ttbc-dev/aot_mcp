#!/usr/bin/env ruby
# frozen_string_literal: true

# Harness-side relay between a real MCP client (pinned ruby-sdk) and the
# isolated extracted candidate binary (M3-E, issue #64). The relay is
# observer tooling: it runs under the harness CRuby, and spawns the target
# process with an EXACT env hash (PATH=<empty dir>, HOME/TMPDIR=<throwaway>,
# unsetenv_others: true) from an outside-checkout cwd. It relays stdin /
# stdout to the client unchanged, tees the target's raw stdout/stderr to
# capture files, and records the target's real exit status so pure-stdout
# and clean-exit checks run against the actual target process, not the
# client's interpretation.
#
#   clean_runtime_relay.rb --binary PATH --stdout-capture FILE \
#     --stderr-capture FILE --status-file FILE --empty-path DIR \
#     --home DIR --tmpdir DIR --cwd DIR

require "json"
require "fileutils"

def usage
  warn "usage: clean_runtime_relay.rb --binary PATH --stdout-capture FILE " \
       "--stderr-capture FILE --status-file FILE --empty-path DIR " \
       "--home DIR --tmpdir DIR --cwd DIR"
  exit 2
end

opts = {}
argv = ARGV.dup
while !argv.empty?
  flag = argv.shift
  case flag
  when "--binary", "--stdout-capture", "--stderr-capture", "--status-file",
       "--empty-path", "--home", "--tmpdir", "--cwd"
    value = argv.shift
    usage if value.nil? || value.empty?
    opts[flag] = value
  else
    usage
  end
end
required = %w[--binary --stdout-capture --stderr-capture --status-file
              --empty-path --home --tmpdir --cwd]
usage unless required.all? { |k| opts.key?(k) }

binary = opts["--binary"]
cwd = opts["--cwd"]
unless File.executable?(binary)
  warn "clean-runtime-relay: FAIL - binary missing or not executable: #{binary}"
  exit 2
end
unless File.directory?(cwd)
  warn "clean-runtime-relay: FAIL - cwd missing: #{cwd}"
  exit 2
end

env = {
  "PATH" => opts["--empty-path"],
  "HOME" => opts["--home"],
  "TMPDIR" => opts["--tmpdir"]
}

stdout_capture = opts["--stdout-capture"]
stderr_capture = opts["--stderr-capture"]
status_file = opts["--status-file"]
FileUtils.mkdir_p(File.dirname(stdout_capture))
FileUtils.mkdir_p(File.dirname(stderr_capture))
FileUtils.mkdir_p(File.dirname(status_file))
File.write(stdout_capture, "")
File.write(stderr_capture, "")

out_r, out_w = IO.pipe
err_r, err_w = IO.pipe
child_pid = nil
begin
  child_pid = Process.spawn(env, binary,
                            in: $stdin, out: out_w, err: err_w,
                            chdir: cwd, unsetenv_others: true, close_others: true)
  out_w.close
  err_w.close

  trap("TERM") do
    begin
      Process.kill("TERM", child_pid) if child_pid
    rescue Errno::ESRCH
    end
  end
  trap("INT") do
    begin
      Process.kill("INT", child_pid) if child_pid
    rescue Errno::ESRCH
    end
  end

  stdout_thread = Thread.new do
    File.open(stdout_capture, "wb") do |cap|
      loop do
        begin
          chunk = out_r.readpartial(65_536)
        rescue EOFError, IOError
          break
        end
        cap.write(chunk)
        cap.flush
        begin
          $stdout.write(chunk)
          $stdout.flush
        rescue Errno::EPIPE, IOError
          # Client closed early; keep capturing for the verdict.
        end
      end
    end
  end

  stderr_thread = Thread.new do
    File.open(stderr_capture, "wb") do |cap|
      loop do
        begin
          chunk = err_r.readpartial(65_536)
        rescue EOFError, IOError
          break
        end
        cap.write(chunk)
        cap.flush
      end
    end
  end

  _pid, status = Process.wait2(child_pid)
  stdout_thread.join
  stderr_thread.join
  File.write(status_file, JSON.generate({
    "exitstatus" => status.exitstatus,
    "termsig" => status.termsig,
    "signaled" => status.signaled?,
    "success" => status.success?
  }) + "\n")
  exit(status.exitstatus || 1)
ensure
  begin
    Process.kill("KILL", child_pid) if child_pid
  rescue Errno::ESRCH, Errno::EPERM
  end
  [out_r, out_w, err_r, err_w].each { |io| io.close if io && !io.closed? }
end
