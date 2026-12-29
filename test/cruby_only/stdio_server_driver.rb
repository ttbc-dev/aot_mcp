#!/usr/bin/env ruby
# frozen_string_literal: true

# Deadline-asserted external pipe driver for the M2-G product stdio
# server entry point (issue #46). CRuby-only observer (Open3 + IO.select)
# that spawns examples/stdio_server.rb under CRuby or the compiled pinned
# native binary and drives real stdin/stdout pipes. Every reply, silence
# and exit wait is deadline-bounded; every stdout line must be one
# complete JSON-RPC message (no contamination, no partial trailing line).

require "json"
require "open3"
require "optparse"
require "rbconfig"
require_relative "../../lib/ruby_mcp/version"

REPLY_TIMEOUT = 10.0
WRITE_TIMEOUT = 10.0
SILENCE_WINDOW = 1.0
EXIT_TIMEOUT = 10.0
MAX_FRAME_BYTES = 1_048_576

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
  # can never hang the observer past WRITE_TIMEOUT. An undelivered frame
  # raises instead of returning a status: a case must never keep running
  # against input the child never received, where silence- and
  # EOF-expecting checks would pass vacuously. The case runner's
  # rescue StandardError converts the raise into a check failure.
  def write(data)
    payload = data.b
    deadline = now + @write_timeout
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

def send_frame(session, hash)
  session.write(JSON.generate(hash) + "\n")
end

def request(session, id, method, params = :absent)
  hash = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  hash["params"] = params unless params == :absent
  send_frame(session, hash)
end

def notification(session, method, params = :absent)
  hash = { "jsonrpc" => "2.0", "method" => method }
  hash["params"] = params unless params == :absent
  send_frame(session, hash)
end

def initialize_frame(session, id)
  request(session, id, "initialize",
          { "protocolVersion" => "2025-11-25",
            "capabilities" => {},
            "clientInfo" => { "name" => "server-driver", "version" => "1.0" } })
end

def result_reply?(frame, id)
  frame.is_a?(Hash) && frame["jsonrpc"] == "2.0" && frame["id"] == id &&
    frame["result"].is_a?(Hash) && !frame.key?("error")
end

def error_reply?(frame, code, id_present, id_value = nil, message = nil)
  return false unless frame.is_a?(Hash)
  return false unless frame["jsonrpc"] == "2.0"
  return false unless frame["error"].is_a?(Hash) && frame["error"]["code"] == code
  return false unless frame["error"]["message"].is_a?(String) && !frame["error"]["message"].empty?
  return false if !message.nil? && frame["error"]["message"] != message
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
  "clean_session" => lambda do |s, c, _cmd, _log|
    initialize_frame(s, 1)
    init = s.read_json_line
    c.check(result_reply?(init, 1), "initialize result within deadline")
    c.check(init.is_a?(Hash) && init["result"]["protocolVersion"] == "2025-11-25",
            "initialize protocolVersion 2025-11-25")
    c.check(init.is_a?(Hash) && init["result"]["capabilities"] == { "tools" => {} },
            "initialize capabilities exactly tools")
    c.check(init.is_a?(Hash) &&
            init["result"]["serverInfo"] == { "name" => "ruby-mcp-example", "version" => RubyMCP::VERSION },
            "initialize serverInfo")
    c.check(init.is_a?(Hash) && init["result"]["instructions"] == "Provisional ruby-mcp example server",
            "initialize instructions")
    quiet_ok?(s, c, "no extra output after initialize")

    notification(s, "notifications/initialized")
    quiet_ok?(s, c, "initialized notification silent")

    request(s, 2, "ping")
    ping = s.read_json_line
    c.check(result_reply?(ping, 2) && ping["result"] == {}, "ping empty result")
    quiet_ok?(s, c, "no extra output after ping")

    request(s, 3, "tools/list")
    list = s.read_json_line
    names = result_reply?(list, 3) ? list["result"]["tools"].map { |tool| tool["name"] } : nil
    c.check(names == ["echo", "status", "word_count"], "tools/list three tools in order")
    c.check(result_reply?(list, 3) && !list["result"].key?("nextCursor"), "tools/list no nextCursor")
    c.check(result_reply?(list, 3) &&
            list["result"]["tools"][1]["outputSchema"].is_a?(Hash),
            "status tool advertises outputSchema")
    quiet_ok?(s, c, "no extra output after tools/list")

    request(s, 4, "tools/call", { "name" => "echo", "arguments" => { "text" => "hello" } })
    echo = s.read_json_line
    c.check(result_reply?(echo, 4) &&
            echo["result"]["content"] == [{ "type" => "text", "text" => "echo:hello" }],
            "echo tool result")
    quiet_ok?(s, c, "no extra output after echo call")

    request(s, 5, "tools/call", { "name" => "status" })
    status = s.read_json_line
    c.check(result_reply?(status, 5) &&
            status["result"]["structuredContent"] == { "status" => "ok", "server" => "ruby-mcp-example" },
            "status structured content")
    quiet_ok?(s, c, "no extra output after status call")

    request(s, 6, "tools/call", { "name" => "word_count", "arguments" => { "text" => "one two  three" } })
    count = s.read_json_line
    c.check(result_reply?(count, 6) &&
            count["result"]["content"] == [{ "type" => "text", "text" => "words:3" }],
            "third tool word_count result")
    quiet_ok?(s, c, "no extra output after word_count call")

    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "clean EOF exits 0")
    clean_eof?(s, c, "clean EOF emits no extra stdout or partial line")
  end,

  "preinit_serving" => lambda do |s, c, _cmd, _log|
    request(s, 1, "tools/list")
    list = s.read_json_line
    c.check(result_reply?(list, 1), "pre-init tools/list served")
    request(s, 2, "tools/call", { "name" => "echo", "arguments" => { "text" => "early" } })
    call = s.read_json_line
    c.check(result_reply?(call, 2) && call["result"]["content"][0]["text"] == "echo:early",
            "pre-init tools/call served")
    initialize_frame(s, 3)
    init = s.read_json_line
    c.check(result_reply?(init, 3), "initialize works after pre-init serving")
    notification(s, "notifications/initialized")
    request(s, 4, "ping")
    ping = s.read_json_line
    c.check(result_reply?(ping, 4) && ping["result"] == {}, "ping after handshake")
    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "pre-init session clean exit 0")
    clean_eof?(s, c, "pre-init session clean stdout")
  end,

  "errors_and_recovery" => lambda do |s, c, _cmd, _log|
    initialize_frame(s, 1)
    c.check(result_reply?(s.read_json_line, 1), "initialize before error matrix")
    initialize_frame(s, 2)
    dup = s.read_json_line
    c.check(error_reply?(dup, -32_600, true, 2, "Server already initialized"),
            "duplicate initialize -32600 with exact id and message")
    request(s, 3, "unknown/method")
    unknown = s.read_json_line
    c.check(error_reply?(unknown, -32_601, true, 3), "unknown method -32601")
    request(s, 4, "tools/call", { "name" => "missing" })
    missing = s.read_json_line
    c.check(error_reply?(missing, -32_602, true, 4), "unknown tool -32602")
    request(s, 5, "tools/call", { "name" => "echo", "arguments" => {} })
    schema = s.read_json_line
    c.check(result_reply?(schema, 5) && schema["result"]["isError"] == true &&
            schema["result"]["content"][0]["text"] == "Invalid arguments for tool echo: $ (required)",
            "schema-invalid arguments in-band isError")
    request(s, 6, "tools/call", { "name" => "echo", "arguments" => { "text" => "recovered" } })
    ok = s.read_json_line
    c.check(result_reply?(ok, 6) && ok["result"]["content"][0]["text"] == "echo:recovered",
            "successful request after errors")
    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "error matrix clean exit 0")
    clean_eof?(s, c, "error matrix clean stdout")
  end,

  "silent_frames" => lambda do |s, c, _cmd, _log|
    initialize_frame(s, 1)
    c.check(result_reply?(s.read_json_line, 1), "initialize before silent frames")
    s.write("\n\n")
    notification(s, "notifications/initialized")
    notification(s, "notifications/cancelled", { "requestId" => 1 })
    notification(s, "unknown/notification", { "x" => 1 })
    notification(s, "tools/call", { "name" => "echo", "arguments" => { "text" => "nope" } })
    send_frame(s, { "jsonrpc" => "2.0", "id" => 7, "result" => {} })
    quiet_ok?(s, c, "notifications and response-shaped frames are silent")
    request(s, 2, "ping")
    ping = s.read_json_line
    c.check(result_reply?(ping, 2) && ping["result"] == {}, "valid request after silent frames")
    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "silent frames clean exit 0")
    clean_eof?(s, c, "silent frames clean stdout")
  end,

  # Issue #79: completed-ID reuse is a sender obligation the server no
  # longer detects; the case name is kept for the recorded case list,
  # while the authored expectation is fresh-request handling.
  "duplicate_ids" => lambda do |s, c, _cmd, _log|
    initialize_frame(s, 1)
    c.check(result_reply?(s.read_json_line, 1), "initialize before completed-ID reuse")
    request(s, 1, "ping")
    c.check(result_reply?(s.read_json_line, 1),
            "reused completed id accepted as fresh request with exact id")
    request(s, 2, "ping")
    c.check(result_reply?(s.read_json_line, 2), "new integer id accepted")
    request(s, "2", "ping")
    c.check(result_reply?(s.read_json_line, "2"), "string id distinct from integer id")
    request(s, 2, "ping")
    c.check(result_reply?(s.read_json_line, 2),
            "reused integer id accepted as fresh request after string id")
    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "completed-ID reuse clean exit 0")
    clean_eof?(s, c, "completed-ID reuse clean stdout")
  end,

  "invalid_frames_and_recovery" => lambda do |s, c, _cmd, _log|
    s.write("not json\n")
    parse_err = s.read_json_line
    c.check(error_reply?(parse_err, -32_700, false), "invalid JSON -> -32700 omitted id")
    s.write('{"jsonrpc":"2.0","id":13,"method":"ping"}' + "\r\n")
    crlf_err = s.read_json_line
    c.check(error_reply?(crlf_err, -32_700, false), "CRLF -> -32700 omitted id")
    bad_utf8 = "{\"jsonrpc\":\"2.0\",\"id\":15,\"method\":\"ping\",\"params\":{\"s\":\"\xFF\"}}\n".b
    s.write(bad_utf8)
    utf8_err = s.read_json_line
    c.check(error_reply?(utf8_err, -32_700, false), "invalid UTF-8 -> -32700 omitted id")
    s.write("a" * (MAX_FRAME_BYTES + 1))
    s.write("\n")
    oversize = s.read_json_line
    c.check(error_reply?(oversize, -32_600, false), "oversize frame -> -32600 omitted id")
    request(s, 1, "ping")
    ping = s.read_json_line
    c.check(result_reply?(ping, 1) && ping["result"] == {}, "valid frame served after transport errors")
    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "transport errors clean exit 0")
    clean_eof?(s, c, "transport errors clean stdout")
  end,

  "session_isolation" => lambda do |s, c, cmd, log|
    initialize_frame(s, 1)
    c.check(result_reply?(s.read_json_line, 1), "first connection initialize")
    notification(s, "notifications/initialized")
    request(s, 2, "ping")
    c.check(result_reply?(s.read_json_line, 2), "first connection ping")
    s.close_stdin
    first_status = s.wait_exit
    c.check(first_status && first_status.exitstatus == 0, "first connection clean exit 0")
    clean_eof?(s, c, "first connection clean stdout")

    second = Session.new(cmd, log)
    begin
      notification(second, "notifications/initialized")
      request(second, 1, "ping")
      reused = second.read_json_line
      c.check(result_reply?(reused, 1), "second connection accepts id reused from first")
      initialize_frame(second, 2)
      init = second.read_json_line
      c.check(result_reply?(init, 2), "second connection fresh lifecycle accepts initialize")
      initialize_frame(second, 3)
      dup = second.read_json_line
      c.check(error_reply?(dup, -32_600, true, 3, "Server already initialized"),
              "second connection duplicate initialize rejected")
      second.close_stdin
      second_status = second.wait_exit
      c.check(second_status && second_status.exitstatus == 0, "second connection clean exit 0")
      clean_eof?(second, c, "second connection clean stdout")
    ensure
      second.finish
    end
  end,

  "unterminated_tail_eof" => lambda do |s, c, _cmd, _log|
    s.write('{"jsonrpc":"2.0","id":1')
    s.close_stdin
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus == 0, "unterminated tail EOF exits 0")
    clean_eof?(s, c, "unterminated tail emits no stdout or partial line")
  end,

  "broken_pipe" => lambda do |s, c, _cmd, _log|
    s.close_stdout_reader
    initialize_frame(s, 1)
    exit_status = s.wait_exit
    c.check(exit_status && exit_status.exitstatus != 0,
            "broken pipe terminates with failure status")
  end
}.freeze

def self_test
  log = File.open(File::NULL, "w")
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
  puts(ok ? "server driver self-test: PASS" : "server driver self-test: FAIL (delivered=#{delivered.inspect}, elapsed=#{elapsed})")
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
        body.call(session, check, cmd, log)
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
  puts "server driver (#{runtime}): #{results.length - failures} PASS / #{failures} FAIL"
  exit(failures.zero? ? 0 : 1)
rescue Errno::ENOENT => e
  warn "driver harness error: #{e.message}"
  exit 2
end

main
