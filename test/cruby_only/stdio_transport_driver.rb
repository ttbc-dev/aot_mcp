#!/usr/bin/env ruby
# frozen_string_literal: true

# Deadline-asserted external pipe driver for the M2-F stdio transport
# (issue #45). CRuby-only observer (Open3 + IO.select + threads) that
# spawns the standalone fixture under CRuby or the pinned native binary
# and drives real stdin/stdout pipes. Every reply/silence/exit wait is
# deadline-bounded; extra, missing, partial or non-JSON stdout output
# fails the case.

require "json"
require "open3"
require "optparse"
require "rbconfig"

REPLY_TIMEOUT = 10.0
WRITE_TIMEOUT = 10.0
SILENCE_WINDOW = 1.0
EXIT_TIMEOUT = 10.0
MAX_FRAME_BYTES = 1_048_576
READ_CHUNK_BYTES = 4_096
SPLIT_DELAY = 0.05

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

class Session
  # Raised when the write deadline expires with bytes still
  # undelivered. Deliberately outside the Errno::EPIPE/IOError rescue
  # below so the deadline path logs a single write_timeout event and is
  # not re-tagged as write_failed.
  class WriteTimeout < StandardError; end

  attr_reader :stderr_lines

  def initialize(cmd, log, write_timeout: WRITE_TIMEOUT)
    @log = log
    @write_timeout = write_timeout
    @stdin, @stdout, @stderr, @wait_thr = Open3.popen3(*cmd)
    @buf = +""
    @eof = false
    @stderr_lines = []
    @stderr_thread = Thread.new do
      begin
        while (line = @stderr.gets)
          @stderr_lines << line.chomp
        end
      rescue IOError, SystemCallError
        nil
      end
    end
  end

  def log_event(hash)
    @log.puts(JSON.generate(hash))
  end

  # Deadline-bounded nonblocking write loop: a child that stops reading
  # can never hang the observer past WRITE_TIMEOUT; partial writes are
  # continued until the whole payload is sent or the deadline expires.
  # Callers that split one logical transfer over several write calls pass
  # a shared absolute deadline so the aggregate stays bounded too.
  # An undelivered frame raises instead of returning a status: a case
  # must never keep running against input the child never received,
  # where silence- and EOF-expecting checks would pass vacuously. The
  # case runner's rescue StandardError converts the raise into a check
  # failure.
  def write(data, deadline: nil)
    payload = data.b
    deadline ||= now + @write_timeout
    offset = 0
    while offset < payload.bytesize
      begin
        written = @stdin.write_nonblock(payload.byteslice(offset, payload.bytesize - offset))
        offset += written
      rescue IO::WaitWritable
        remaining = deadline - now
        if remaining <= 0 || IO.select(nil, [@stdin], nil, remaining).nil?
          log_event({ "event" => "write_timeout", "bytes_remaining" => payload.bytesize - offset })
          raise WriteTimeout, "stdin write deadline expired (#{payload.bytesize - offset} bytes undelivered)"
        end
      end
    end
    log_event({ "event" => "write", "bytes" => data.bytesize })
    true
  rescue Errno::EPIPE, IOError => e
    log_event({ "event" => "write_failed", "error" => e.class.to_s })
    raise
  end

  def close_stdin
    @stdin.close unless @stdin.closed?
    log_event({ "event" => "close_stdin" })
  rescue Errno::EPIPE, IOError
    nil
  end

  # Next complete stdout line, or nil on deadline/EOF. Only LF-delimited
  # lines count; callers that assert clean EOF also check buffered_bytes
  # so a partial trailing line cannot be mistaken for silence.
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
    log_event({ "event" => "read", "line" => line })
    line
  end

  def read_json_line(timeout = REPLY_TIMEOUT)
    line = read_line(timeout)
    return nil if line.nil?
    begin
      value = JSON.parse(line)
    rescue JSON::ParserError
      return nil
    end
    value.is_a?(Hash) ? value : nil
  end

  def buffered_bytes
    @buf.bytesize
  end

  # :quiet (no stdout bytes within seconds), :data, or :eof.
  # Already-buffered bytes count as :data immediately: extra stdout that
  # arrived in the same read chunk as the previous expected reply cannot
  # be mistaken for silence.
  def probe_quiet(seconds = SILENCE_WINDOW)
    return :data unless @buf.empty?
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
    return nil if @wait_thr.join(timeout).nil?
    @wait_thr.value
  end

  def close_stdout_reader
    @stdout.close unless @stdout.closed?
    @eof = true
  end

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
    @log.puts(JSON.generate({ "event" => "check", "label" => label, "ok" => cond ? true : false }))
  end
end

def request(id, extra = "")
  "{\"jsonrpc\":\"2.0\",\"id\":#{id},\"method\":\"probe/ping\"#{extra}}"
end

def reply_ok?(frame, id)
  frame.is_a?(Hash) && frame["jsonrpc"] == "2.0" && frame["id"] == id &&
    frame["result"].is_a?(Hash) && frame["result"]["ok"] == true && !frame.key?("error")
end

def error_frame?(frame, code, id_present, id_value = nil)
  return false unless frame.is_a?(Hash)
  return false unless frame["jsonrpc"] == "2.0"
  return false unless frame["error"].is_a?(Hash) && frame["error"]["code"] == code
  return false unless frame["error"]["message"].is_a?(String) && !frame["error"]["message"].empty?
  return false if frame.key?("result")
  if id_present
    frame.key?("id") && frame["id"] == id_value
  else
    !frame.key?("id")
  end
end

def quiet_ok?(session, check, label)
  check.check(session.probe_quiet == :quiet, label)
end

def clean_eof?(session, check, label)
  line = session.read_line(0.2)
  check.check(line.nil? && session.buffered_bytes == 0, label)
end

CASES = {
  "interactive_flush" => lambda do |s, c|
    s.write(request(1) + "\n")
    frame = s.read_json_line
    c.check(reply_ok?(frame, 1), "reply arrives within deadline while stdin open")
    quiet_ok?(s, c, "no extra output after reply")
  end,

  "pipelined_flush" => lambda do |s, c|
    s.write(request(1) + "\n" + request(2) + "\n")
    f1 = s.read_json_line
    f2 = s.read_json_line
    c.check(reply_ok?(f1, 1) && reply_ok?(f2, 2), "two ordered replies in one write")
    quiet_ok?(s, c, "no extra output after pipelined replies")
  end,

  "split_utf8" => lambda do |s, c|
    raw = '{"jsonrpc":"2.0","id":3,"method":"probe/utf8","params":{"s":"日本語"}}'.b
    multibyte = raw.index("日".b)
    s.write(raw.slice(0, multibyte + 1))
    sleep(SPLIT_DELAY)
    s.write(raw.slice(multibyte + 1, 1))
    sleep(SPLIT_DELAY)
    s.write(raw.slice(multibyte + 2, raw.bytesize - multibyte - 2))
    sleep(SPLIT_DELAY)
    s.write("\n")
    frame = s.read_json_line
    c.check(reply_ok?(frame, 3), "frame split inside multibyte UTF-8 reassembled")
    quiet_ok?(s, c, "no extra output after split UTF-8 reply")
  end,

  "partial_silence" => lambda do |s, c|
    s.write(request(4))
    quiet_ok?(s, c, "no reply before frame terminator")
    s.write("\n")
    frame = s.read_json_line
    c.check(reply_ok?(frame, 4), "reply after terminator")
    quiet_ok?(s, c, "no extra output after terminator reply")
  end,

  "blank_lines" => lambda do |s, c|
    s.write("\n\n")
    s.write(request(5) + "\n")
    frame = s.read_json_line
    c.check(reply_ok?(frame, 5), "blank lines ignored; frame served")
    quiet_ok?(s, c, "no output for blank lines")
  end,

  "blank_only_eof" => lambda do |s, c|
    s.write("\n\n\n")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "blank-only input exits 0")
    clean_eof?(s, c, "blank-only input emits no stdout or partial line")
  end,

  "crlf_recovery" => lambda do |s, c|
    s.write(request(6) + "\r\n")
    err = s.read_json_line
    c.check(error_frame?(err, -32_700, false), "CRLF line -> -32700 with omitted id")
    s.write(request(7) + "\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 7), "valid frame served after CRLF error")
    quiet_ok?(s, c, "no extra output after CRLF recovery")
  end,

  "invalid_utf8_recovery" => lambda do |s, c|
    bad = '{"jsonrpc":"2.0","id":8,"method":"x","params":{"s":"'.b + "\xFF".b +
          '"}}'.b
    s.write(bad + "\n")
    err = s.read_json_line
    c.check(error_frame?(err, -32_700, false), "invalid UTF-8 -> -32700 with omitted id")
    s.write(request(9) + "\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 9), "valid frame served after invalid UTF-8")
    quiet_ok?(s, c, "no extra output after invalid UTF-8 recovery")
  end,

  "invalid_json_recovery" => lambda do |s, c|
    s.write("not json\n")
    err = s.read_json_line
    c.check(error_frame?(err, -32_700, false), "invalid JSON -> -32700 with omitted id")
    s.write(request(10) + "\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 10), "valid frame served after invalid JSON")
    quiet_ok?(s, c, "no extra output after invalid JSON recovery")
  end,

  "envelope_error_id" => lambda do |s, c|
    s.write('{"jsonrpc":"2.0","id":11,"method":5}' + "\n")
    err = s.read_json_line
    c.check(error_frame?(err, -32_600, true, 11), "-32600 echoes readable valid id")
    s.write('{"jsonrpc":"2.0","id":12,"method":"x","params":[]}' + "\n")
    err_params = s.read_json_line
    c.check(error_frame?(err_params, -32_602, true, 12), "-32602 echoes readable valid id")
    s.write('{"jsonrpc":"2.0","id":null,"method":"x"}' + "\n")
    err2 = s.read_json_line
    c.check(error_frame?(err2, -32_600, false), "invalid id omitted, never null")
    s.write(request(13) + "\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 13), "valid frame served after envelope errors")
    quiet_ok?(s, c, "no extra output after envelope error recovery")
  end,

  "silent_notification_and_response" => lambda do |s, c|
    s.write('{"jsonrpc":"2.0","method":"notifications/initialized"}' + "\n")
    s.write('{"jsonrpc":"2.0","id":1,"result":{}}' + "\n")
    quiet_ok?(s, c, "notification and response-shaped frames are silent")
    s.write(request(13) + "\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 13), "valid frame served after silent frames")
    quiet_ok?(s, c, "no extra output after silent-frames recovery")
  end,

  "exact_limit_frame" => lambda do |s, c|
    base = request(14)
    padded = base + (" " * (MAX_FRAME_BYTES - base.bytesize))
    s.write(padded)
    s.write("\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 14), "exact 1 MiB frame admitted through codec/envelope")
    s.write(request(15) + "\n")
    next_ok = s.read_json_line
    c.check(reply_ok?(next_ok, 15), "frame after exact 1 MiB frame served")
    quiet_ok?(s, c, "no extra output after exact-limit frames")
  end,

  "oversize_with_lf_recovery" => lambda do |s, c|
    line = "a" * (MAX_FRAME_BYTES + 1)
    s.write(line)
    s.write("\n")
    err = s.read_json_line
    c.check(error_frame?(err, -32_600, false), "overlimit complete line -> one -32600 omitted id")
    s.write(request(16) + "\n")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 16), "valid frame served after overlimit line")
    quiet_ok?(s, c, "no extra output after overlimit-line recovery")
  end,

  "oversize_without_lf_recovery" => lambda do |s, c|
    prefix = "b" * READ_CHUNK_BYTES
    sent = 0
    # One shared deadline for the whole chunked transfer: a child that
    # stalls mid-frame fails the case in bounded time instead of
    # spending a fresh WRITE_TIMEOUT on every 4 KiB chunk.
    deadline = now + WRITE_TIMEOUT
    while sent < MAX_FRAME_BYTES + 1
      size = [prefix.bytesize, MAX_FRAME_BYTES + 1 - sent].min
      break unless s.write(prefix.slice(0, size), deadline: deadline)
      sent += size
    end
    c.check(sent == MAX_FRAME_BYTES + 1, "oversize bytes sent within shared write deadline")
    err = s.read_json_line
    c.check(error_frame?(err, -32_600, false), "overlimit without LF -> -32600 before terminator")
    c.check(s.write("\n", deadline: deadline), "resync LF write delivered")
    c.check(s.write(request(17) + "\n", deadline: deadline), "resync frame write delivered")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 17), "valid frame served after discard/resync")
    quiet_ok?(s, c, "no duplicate oversize outcome")
  end,

  "long_discard_recovery" => lambda do |s, c|
    prefix = "c" * READ_CHUNK_BYTES
    sent = 0
    deadline = now + WRITE_TIMEOUT
    while sent < MAX_FRAME_BYTES + 1
      size = [prefix.bytesize, MAX_FRAME_BYTES + 1 - sent].min
      break unless s.write(prefix.slice(0, size), deadline: deadline)
      sent += size
    end
    c.check(sent == MAX_FRAME_BYTES + 1, "oversize bytes sent within shared write deadline")
    err = s.read_json_line
    c.check(error_frame?(err, -32_600, false), "oversize crossing emits one error")
    # Discard 2 MiB without LF, then resync and serve a valid frame —
    # again under one shared deadline for the whole transfer.
    discarded = 0
    discard_deadline = now + WRITE_TIMEOUT
    while discarded < 2 * 1024 * 1024
      break unless s.write(prefix, deadline: discard_deadline)
      discarded += prefix.bytesize
    end
    c.check(discarded == 2 * 1024 * 1024, "2 MiB discard sent within shared write deadline")
    c.check(s.write("\n", deadline: discard_deadline), "resync LF write delivered")
    c.check(s.write(request(18) + "\n", deadline: discard_deadline), "resync frame write delivered")
    ok = s.read_json_line
    c.check(reply_ok?(ok, 18), "2 MiB discard resynchronizes and serves next frame")
    quiet_ok?(s, c, "no duplicate oversize after long discard")
  end,

  "unterminated_tail_eof" => lambda do |s, c|
    s.write('{"jsonrpc":"2.0","id":19')
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "unterminated tail EOF exits 0")
    clean_eof?(s, c, "unterminated tail emits no stdout or partial line")
  end,

  "eof_clean" => lambda do |s, c|
    s.write(request(20) + "\n")
    frame = s.read_json_line
    c.check(reply_ok?(frame, 20), "reply before EOF")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "clean EOF exit 0")
    clean_eof?(s, c, "no EOF summary, extra stdout or partial line")
  end,

  "broken_pipe" => lambda do |s, c|
    s.close_stdout_reader
    s.write(request(21) + "\n")
    status = s.wait_exit
    c.check(status && status.exitstatus != 0, "broken pipe terminates with failure status")
  end,

  "clean_stdout_mixed" => lambda do |s, c|
    s.write(request(22) + "\n")
    f1 = s.read_json_line
    s.write("not json\n")
    f2 = s.read_json_line
    s.write(request(23) + "\n")
    f3 = s.read_json_line
    c.check(reply_ok?(f1, 22), "mixed session valid reply 1")
    c.check(error_frame?(f2, -32_700, false), "mixed session parse error")
    c.check(reply_ok?(f3, 23), "mixed session valid reply 2")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "mixed session clean exit 0")
    clean_eof?(s, c, "no extra stdout lines or partial trailing line")
  end
}.freeze

def self_test
  log = File.open(File::NULL, "w")
  # A child that holds stdin open but never reads: the observer's write
  # loop must hit its deadline and raise rather than hang.
  session = Session.new([RbConfig.ruby, "-e", "sleep 5"], log, write_timeout: 0.5)
  started = now
  delivered = begin
    session.write("x" * (2 * 1024 * 1024))
    true
  rescue Session::WriteTimeout
    false
  end
  elapsed = now - started
  session.finish
  ok = delivered == false && elapsed < 2.0
  puts(ok ? "driver self-test: PASS" : "driver self-test: FAIL (delivered=#{delivered.inspect}, elapsed=#{elapsed})")
  exit(ok ? 0 : 1)
end

def main
  options = {}
  OptionParser.new do |opts|
    opts.on("--runtime NAME") { |v| options[:runtime] = v }
    opts.on("--server PATH") { |v| options[:server] = v }
    opts.on("--bin PATH") { |v| options[:bin] = v }
    opts.on("--out DIR") { |v| options[:out] = v }
    opts.on("--self-test") { self_test }
  end.parse!

  runtime = options[:runtime] || "cruby"
  cmd =
    if options[:bin]
      [options[:bin]]
    elsif options[:server]
      [RbConfig.ruby, options[:server]]
    else
      abort "usage: driver --runtime cruby --server FILE | --runtime native --bin PATH [--out DIR]"
    end

  if options[:out]
    require "fileutils"
    FileUtils.mkdir_p(options[:out])
    summary_path = File.join(options[:out], "summary-#{runtime}.json")
    transcript_path = File.join(options[:out], "transcript-#{runtime}.jsonl")
    log = File.open(transcript_path, "w")
  else
    summary_path = nil
    log = File.open(File::NULL, "w")
  end

  results = {}
  begin
    CASES.each do |name, body|
      log.puts(JSON.generate({ "event" => "case_start", "case" => name }))
      session = Session.new(cmd, log)
      check = Check.new(log)
      begin
        body.call(session, check)
      rescue StandardError => e
        check.check(false, "case raised #{e.class}: #{e.message}")
      ensure
        session.finish
      end
      results[name] = check.failures.empty? ? "PASS" : "FAIL"
      puts "#{name}: #{results[name]}#{check.failures.empty? ? "" : " (#{check.failures.join("; ")})"}"
      log.puts(JSON.generate({ "event" => "case_end", "case" => name,
                               "result" => results[name],
                               "failures" => check.failures }))
    end
  ensure
    log.close
  end

  failures = results.count { |_name, status| status != "PASS" }
  summary = {
    "runtime" => runtime,
    "command" => cmd,
    "cases" => results,
    "pass" => results.length - failures,
    "fail" => failures
  }
  File.write(summary_path, JSON.generate(summary) + "\n") if summary_path
  puts "transport driver (#{runtime}): #{results.length - failures} PASS / #{failures} FAIL"
  exit(failures.zero? ? 0 : 1)
rescue Errno::ENOENT => e
  warn "driver harness error: #{e.message}"
  exit 2
end

main
