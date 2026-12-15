# frozen_string_literal: true

# M0-C probe driver (issue #4): spawns the probe server and exercises the
# stdio framing matrix. Observer harness — CRuby only (Open3, IO.select);
# it never runs under Spinel. The runtime under test is the spawned server:
# CRuby-interpreted stdio_probe_server.rb or the pinned-Spinel binary.
#
#   ruby stdio_driver.rb --runtime cruby  --server SRC  --out DIR
#   ruby stdio_driver.rb --runtime native --bin PATH    --out DIR
#
# Every wait is deadline-bounded: a wedged server fails the case instead of
# hanging. Per-case transcripts land in DIR as JSONL; a summary JSON is the
# per-runtime status record quoted by docs/results/.
#
# Exit status follows the experiments convention: 0 even when cases FAIL
# (a recorded divergence is a deliverable); 2 only when the harness itself
# cannot evaluate (missing binary, spawn failure).

require "json"
require "open3"
require "optparse"
require "rbconfig"

REPLY_TIMEOUT = 10.0
SILENCE_WINDOW = 1.0
EXIT_TIMEOUT = 10.0
SPLIT_DELAY = 0.1
VALID_FRAME = '{"jsonrpc":"2.0","id":1,"method":"probe/ping","params":{}}'
UTF8_FRAME = '{"jsonrpc":"2.0","id":2,"method":"probe/utf8","params":{"s":"日本語"}}'
MAX_FRAME_BYTES = 1_048_576 # mirrors server policy
OVER_LIMIT_BYTES = MAX_FRAME_BYTES + 1

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

class Session
  attr_reader :stderr_lines

  def initialize(cmd, log)
    @log = log
    @stdin, @stdout, @stderr, @wait_thr = Open3.popen3(*cmd)
    @buf = +""
    @eof = false
    @stderr_lines = []
    @stderr_thread = Thread.new do
      begin
        while (l = @stderr.gets)
          @stderr_lines << l.chomp
        end
      rescue IOError, SystemCallError
        nil
      end
    end
  end

  def write(data)
    @stdin.write(data)
    @stdin.flush
    @log.puts(JSON.generate({ "event" => "write", "bytes" => data.bytesize }))
  rescue Errno::EPIPE, IOError => e
    @log.puts(JSON.generate({ "event" => "write_failed", "error" => e.class.to_s }))
  end

  def close_stdin
    @stdin.close
    @log.puts(JSON.generate({ "event" => "close_stdin" }))
  rescue Errno::EPIPE, IOError
    nil
  end

  # Next complete stdout line, or nil on deadline/EOF.
  def read_line(timeout = REPLY_TIMEOUT)
    deadline = now + timeout
    until (i = @buf.index("\n"))
      return nil if @eof
      remaining = deadline - now
      return nil if remaining <= 0
      if IO.select([@stdout], nil, nil, remaining)
        begin
          @buf << @stdout.readpartial(65_536)
        rescue EOFError, Errno::EIO
          @eof = true
        end
      else
        return nil
      end
    end
    line = @buf.slice(0, i)
    @buf = @buf.slice(i + 1, @buf.bytesize - i - 1) || +""
    @log.puts(JSON.generate({ "event" => "read", "line" => line }))
    line
  end

  def read_json_line(timeout = REPLY_TIMEOUT)
    line = read_line(timeout)
    return nil unless line
    begin
      JSON.parse(line)
    rescue JSON::ParserError
      nil
    end
  end

  # :quiet (no stdout bytes within `seconds`), :data, or :eof.
  def probe_quiet(seconds = SILENCE_WINDOW)
    deadline = now + seconds
    loop do
      remaining = deadline - now
      return :quiet if remaining <= 0
      next unless IO.select([@stdout], nil, nil, remaining)
      begin
        @buf << @stdout.readpartial(65_536)
        return :data
      rescue EOFError, Errno::EIO
        @eof = true
        return :eof
      end
    end
  end

  def wait_exit(timeout = EXIT_TIMEOUT)
    @wait_thr.join(timeout)&.value
  end

  # Reap the spawned server: closing stdin ends its read loop (EOF), then it
  # exits on its own; KILL is only a last resort. Reaping here also lets the
  # stderr drain thread finish promptly instead of waiting out join timeouts.
  def finish
    begin
      @stdin.close unless @stdin.closed?
    rescue IOError, SystemCallError
      nil
    end
    unless @wait_thr.join(EXIT_TIMEOUT)
      begin
        Process.kill("KILL", @wait_thr[:pid])
      rescue Errno::ESRCH, Errno::EPERM
        nil
      end
      @wait_thr.join(2)
    end
    @stderr_thread.join(2)
  rescue IOError, SystemCallError
    nil
  end
end

class Check
  attr_reader :failures

  def initialize(log)
    @log = log
    @failures = []
  end

  def check(cond, label)
    @failures << label unless cond
    @log.puts(JSON.generate({ "event" => "check", "label" => label, "ok" => !!cond }))
  end
end

def valid_reply?(frame, seq)
  frame.is_a?(Hash) && frame["ok"] == true && frame["seq"] == seq
end

def error_reply?(frame, kind)
  frame.is_a?(Hash) && frame["ok"] == false && frame["error"] == kind
end

# Each case returns its failures (empty = PASS). A fresh server per case.
CASES = {
  "single_frame_flush" => lambda do |s, c|
    s.write(VALID_FRAME + "\n")
    f = s.read_json_line
    c.check(valid_reply?(f, 1), "reply within #{REPLY_TIMEOUT}s while stdin open")
  end,

  "pipelined_flush" => lambda do |s, c|
    s.write(VALID_FRAME + "\n")
    s.write(VALID_FRAME.sub('"id":1', '"id":2') + "\n")
    f1 = s.read_json_line
    f2 = s.read_json_line
    c.check(valid_reply?(f1, 1) && valid_reply?(f2, 2), "two ordered replies while stdin open")
  end,

  "batch_write" => lambda do |s, c|
    s.write(VALID_FRAME + "\n" + VALID_FRAME.sub('"id":1', '"id":2') + "\n")
    f1 = s.read_json_line
    f2 = s.read_json_line
    c.check(valid_reply?(f1, 1) && valid_reply?(f2, 2), "one write, two replies")
  end,

  "split_frame" => lambda do |s, c|
    raw = UTF8_FRAME.b
    # Split inside the multi-byte 日本語 sequence so no write boundary
    # aligns with a character boundary. 日本語 occupies bytes 61..69;
    # the boundary at 63 bisects 日 (bytes 61..63).
    parts = [raw.slice(0, 30), raw.slice(30, 33), raw.slice(63, raw.bytesize - 63)]
    parts.each { |p| s.write(p); sleep(SPLIT_DELAY) }
    s.write("\n")
    f = s.read_json_line
    c.check(valid_reply?(f, 1) && f["bytes"] == raw.bytesize,
            "frame split mid-UTF-8 reassembled into one reply")
  end,

  "partial_no_reply" => lambda do |s, c|
    s.write(VALID_FRAME)
    c.check(s.probe_quiet == :quiet, "no reply before frame terminator")
    s.write("\n")
    c.check(valid_reply?(s.read_json_line, 1), "reply after terminator")
  end,

  # Deliver the oversize line as a drained prefix plus one <= PIPE_BUF
  # tail carrying the LF. On both pinned runtimes the tail arrives in a
  # single read, so the limit is crossed on the complete-line branch and
  # the eof summary's discarded_frames stays 0. POSIX does not guarantee
  # an unsplit delivery — a runtime that splits the tail takes the
  # accumulate-then-discard branch instead and this case records FAIL,
  # a surfaced divergence rather than a silently different pass.
  "oversize_with_newline" => lambda do |s, c|
    s.write("x" * (OVER_LIMIT_BYTES - 256))
    sleep(SPLIT_DELAY)
    s.write("x" * 256 + "\n")
    f = s.read_json_line
    c.check(error_reply?(f, "frame_too_large"), "oversize complete line rejected")
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "server still serves after oversize")
    s.close_stdin
    f = s.read_json_line
    c.check(f.is_a?(Hash) && f["event"] == "eof" && f["discarded_frames"] == 0,
            "oversize line rejected on the complete-line branch (no discard resync)")
  end,

  "oversize_no_newline" => lambda do |s, c|
    s.write("x" * (OVER_LIMIT_BYTES / 2))
    s.write("x" * (OVER_LIMIT_BYTES - OVER_LIMIT_BYTES / 2))
    f = s.read_json_line
    c.check(error_reply?(f, "frame_too_large"),
            "limit enforced while accumulating (no newline)")
    s.write("\n")
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "resynced after discard")
    s.close_stdin
    f = s.read_json_line
    c.check(f.is_a?(Hash) && f["event"] == "eof" && f["discarded_frames"] == 1,
            "oversize tail counted once in eof summary")
  end,

  # Resync can also end at EOF: the over-limit bytes carry no LF at all,
  # so the discard runs until stdin closes. The eof summary must still
  # count the dropped frame once.
  "oversize_then_eof" => lambda do |s, c|
    s.write("x" * OVER_LIMIT_BYTES)
    f = s.read_json_line
    c.check(error_reply?(f, "frame_too_large"),
            "limit enforced while accumulating (EOF resync)")
    s.close_stdin
    f = s.read_json_line
    c.check(f.is_a?(Hash) && f["event"] == "eof" && f["discarded_frames"] == 1,
            "discard cut short by EOF still counts the dropped frame")
    st = s.wait_exit
    c.check(st && st.exitstatus == 0, "clean exit 0 after EOF discard")
  end,

  # The complete-line size check is strictly `>`: a frame of exactly
  # MAX_FRAME_BYTES is accepted, and a line one byte over that also ends
  # in CR is `frame_too_large` — the limit check precedes content rules.
  # The over-limit tail is <= PIPE_BUF, so it arrives unsplit and the
  # complete-line branch (not accumulate-then-discard) produces the
  # reply — same delivery assumption as oversize_with_newline.
  "limit_boundary" => lambda do |s, c|
    pad = MAX_FRAME_BYTES - 8 # {"a":"<pad>"}
    s.write('{"a":"' + "x" * pad + '"}' + "\n")
    f = s.read_json_line
    c.check(valid_reply?(f, 1) && f["bytes"] == MAX_FRAME_BYTES,
            "frame at exactly MAX_FRAME_BYTES accepted")
    s.write("x" * (OVER_LIMIT_BYTES - 256))
    sleep(SPLIT_DELAY)
    s.write("x" * 255 + "\r\n")
    f = s.read_json_line
    c.check(error_reply?(f, "frame_too_large"),
            "over-limit line ending in CR rejected on size, not content")
    s.close_stdin
    f = s.read_json_line
    c.check(f.is_a?(Hash) && f["event"] == "eof" && f["discarded_frames"] == 0,
            "over-limit CRLF line rejected on the complete-line branch")
  end,

  "malformed_line" => lambda do |s, c|
    s.write("not-a-frame\n")
    c.check(error_reply?(s.read_json_line, "malformed"), "non-JSON line rejected")
    s.write("{not json}\n")
    c.check(error_reply?(s.read_json_line, "malformed"), "brace-shaped non-JSON rejected")
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "valid frame after malformed input")
  end,

  "crlf_terminator" => lambda do |s, c|
    s.write(VALID_FRAME + "\r\n")
    c.check(error_reply?(s.read_json_line, "malformed"),
            "CRLF-terminated frame rejected (trailing CR is payload)")
    s.write("{\"bad\":\"\xff\xfe\"}\r\n".b)
    c.check(error_reply?(s.read_json_line, "malformed"),
            "trailing CR wins over invalid UTF-8 (byte-shape rule)")
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "valid frame after CRLF input")
  end,

  "invalid_utf8" => lambda do |s, c|
    s.write("{\"bad\":\"\xff\xfe\"}\n".b)
    c.check(error_reply?(s.read_json_line, "invalid_utf8"), "invalid UTF-8 rejected")
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "valid frame after invalid UTF-8")
  end,

  "blank_lines" => lambda do |s, c|
    s.write("\n\n\n")
    c.check(s.probe_quiet == :quiet, "blank lines ignored")
    s.write("\r\n")
    c.check(error_reply?(s.read_json_line, "malformed"),
            "CR-only line is malformed, not blank")
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "valid frame after blanks")
  end,

  "unterminated_tail" => lambda do |s, c|
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "complete frame answered")
    s.write('{"partial')
    s.close_stdin
    f = s.read_json_line
    c.check(f.is_a?(Hash) && f["event"] == "eof" && f["frames"] == 1,
            "eof summary; tail discarded, not delivered")
    st = s.wait_exit
    c.check(st && st.exitstatus == 0, "clean exit 0 on EOF")
  end,

  "eof_shutdown" => lambda do |s, c|
    s.write(VALID_FRAME + "\n")
    c.check(valid_reply?(s.read_json_line, 1), "reply before EOF")
    s.close_stdin
    f = s.read_json_line
    c.check(f.is_a?(Hash) && f["event"] == "eof", "eof summary frame")
    st = s.wait_exit
    c.check(st && st.exitstatus == 0, "exit 0 within #{EXIT_TIMEOUT}s")
  end,

  "clean_stdout" => lambda do |s, c|
    s.write("not-a-frame\n")
    s.write("{\"bad\":\"\xff\xfe\"}\n".b)
    s.write("\n")
    s.write(VALID_FRAME + "\n")
    s.write("x" * OVER_LIMIT_BYTES + "\n")
    s.close_stdin
    lines = []
    while (line = s.read_line)
      lines << line
    end
    st = s.wait_exit
    unparsed = lines.reject do |l|
      begin
        JSON.parse(l)
        true
      rescue JSON::ParserError
        false
      end
    end
    c.check(unparsed.empty?, "every stdout line parses as JSON (#{lines.size} lines)")
    c.check(s.stderr_lines.any? { |l| l.include?("stdio-probe-server ready") },
            "diagnostics present on stderr")
    c.check(st && st.exitstatus == 0, "clean exit")
  end
}.freeze

def main
  opts = { "runtime" => nil, "server" => nil, "bin" => nil, "out" => nil }
  OptionParser.new do |o|
    o.on("--runtime NAME") { |v| opts["runtime"] = v }
    o.on("--server PATH") { |v| opts["server"] = v }
    o.on("--bin PATH") { |v| opts["bin"] = v }
    o.on("--out DIR") { |v| opts["out"] = v }
  end.parse!

  runtime = opts["runtime"]
  unless %w[cruby native].include?(runtime) && opts["out"]
    warn "usage: stdio_driver.rb --runtime cruby|native (--server SRC | --bin PATH) --out DIR"
    exit 2
  end

  cmd =
    if runtime == "cruby"
      unless opts["server"] && File.exist?(opts["server"])
        warn "driver: --server source missing: #{opts['server']}"
        exit 2
      end
      [RbConfig.ruby, opts["server"]]
    else
      unless opts["bin"] && File.executable?(opts["bin"])
        warn "driver: --bin missing or not executable: #{opts['bin']}"
        exit 2
      end
      [opts["bin"]]
    end

  require "fileutils"
  FileUtils.mkdir_p(opts["out"])

  results = {}
  CASES.each do |name, body|
    path = File.join(opts["out"], "transcript-#{runtime}-#{name}.jsonl")
    File.open(path, "w") do |log|
      log.puts(JSON.generate({ "event" => "case", "name" => name, "runtime" => runtime,
                              "cmd" => cmd.join(" ") }))
      # A spawn failure means the harness cannot evaluate the runtime at
      # all — same cmd for every case — so it is the contract's exit 2,
      # not a per-case FAIL (which is reserved for runtime divergences).
      begin
        session = Session.new(cmd, log)
      rescue StandardError => e
        warn "driver: spawn failed for #{name}: #{e.class}: #{e.message}"
        exit 2
      end
      check = Check.new(log)
      begin
        body.call(session, check)
      rescue StandardError => e
        check.check(false, "harness exception #{e.class}: #{e.message}")
      ensure
        session.finish
      end
      results[name] = check.failures.empty? ? "PASS" : "FAIL"
      results[name] += " (#{check.failures.join('; ')})" unless check.failures.empty?
    end
    puts format("%-24s %s", name, results[name])
  end

  summary = { "runtime" => runtime, "cases" => results }
  summary_path = File.join(opts["out"], "summary-#{runtime}.json")
  File.write(summary_path, JSON.pretty_generate(summary) + "\n")
  # Display repo-relative when the out dir sits under the cwd — committed
  # run logs must not carry host-absolute worktree paths.
  display = summary_path
  prefix = Dir.pwd + "/"
  display = display.sub(prefix, "") if display.start_with?(prefix)
  puts "summary: #{display}"
end

main
