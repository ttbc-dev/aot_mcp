#!/usr/bin/env ruby
# frozen_string_literal: true

# Authored spec-derived wire driver for the M2-H gate (issue #47).
# CRuby-only deadline-asserted observer that spawns the library-backed
# wire fixture (test/server/fixtures/wire_fixture.rb — the product
# AotMCP::Server composition) under CRuby or the compiled pinned
# Spinel binary and drives real stdin/stdout pipes.
#
# Deadlines per docs/server-contract.md (M2-A): idle ping reply 1 s,
# silence window 1 s, ordinary reply/write/exit 10 s. Every expectation
# is authored from the pinned 2025-11-25 spec and the M2 contracts; the
# verifier itself is negative-controlled by --self-test (each predicate
# must reject a mutated frame, a missing reply and an unexpected reply).

require "json"
require "open3"
require "optparse"
require "rbconfig"

PING_TIMEOUT = 1.0
ORDINARY_TIMEOUT = 10.0
SILENCE_WINDOW = 1.0
EXIT_TIMEOUT = 10.0
WRITE_TIMEOUT = 10.0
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
  # can never hang the observer past WRITE_TIMEOUT; partial writes are
  # continued until the whole payload is sent or the deadline expires.
  # An undelivered frame raises instead of returning a status: a case
  # must never keep running against input the child never received,
  # where silence- and EOF-expecting checks would pass vacuously. The
  # case runner's rescue StandardError converts the raise into a check
  # failure.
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

  def read_line(timeout = ORDINARY_TIMEOUT)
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

  def read_json_line(timeout = ORDINARY_TIMEOUT)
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

$measure = {}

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
            "clientInfo" => { "name" => "wire-driver", "version" => "1.0" } })
end

def call_frame(session, id, name, arguments = :absent, meta = nil)
  params = { "name" => name }
  params["arguments"] = arguments unless arguments == :absent
  params["_meta"] = meta unless meta.nil?
  request(session, id, "tools/call", params)
end

# --- authored expectation predicates (negative-controlled by --self-test)

def rpc_result?(frame, id)
  frame.is_a?(Hash) && frame["jsonrpc"] == "2.0" && frame["id"] == id &&
    frame["result"].is_a?(Hash) && !frame.key?("error")
end

# Note on omitted IDs: -32700/-32600 replies for frames whose id could
# not be read carry NO id member — never "id": null. This is the pinned
# M1 contract policy pc-rsp-unreadable-id (docs/protocol-core.md section
# 5 and decision D-1), an explicit recorded divergence from the JSON-RPC
# 2.0 null convention; the driver asserts the contract, not the
# implementation.
def rpc_error?(frame, code, id, message = nil)
  return false unless frame.is_a?(Hash)
  return false unless frame["jsonrpc"] == "2.0"
  return false unless frame["error"].is_a?(Hash) && frame["error"]["code"] == code
  return false unless frame["error"]["message"].is_a?(String) && !frame["error"]["message"].empty?
  return false if !message.nil? && frame["error"]["message"] != message
  return false if frame.key?("result")
  if id == :omitted
    !frame.key?("id")
  else
    frame.key?("id") && frame["id"] == id
  end
end

def initialize_result?(result)
  result.is_a?(Hash) &&
    result["protocolVersion"] == "2025-11-25" &&
    result["capabilities"] == { "tools" => {} } &&
    result["serverInfo"] == { "name" => "aot_mcp-wire-fixture", "version" => "0.1.0" } &&
    result["instructions"] == "M2-H wire fixture"
end

def logging_initialize_result?(result)
  result.is_a?(Hash) &&
    result["protocolVersion"] == "2025-11-25" &&
    result["capabilities"] == { "tools" => {}, "logging" => {} } &&
    result["serverInfo"] == { "name" => "aot_mcp-logging-fixture", "version" => "0.1.0" } &&
    result["instructions"] == "Issue #119 logging fixture"
end

def tools_list_result?(result, names)
  return false unless result.is_a?(Hash)
  tools = result["tools"]
  return false unless tools.is_a?(Array) && tools.map { |tool| tool["name"] } == names
  return false if result.key?("nextCursor")
  tools.all? do |tool|
    tool["inputSchema"].is_a?(Hash) && tool["inputSchema"]["type"] == "object" &&
      !tool.key?("handler")
  end
end

def text_result?(result, text)
  result.is_a?(Hash) &&
    result["content"] == [{ "type" => "text", "text" => text }] &&
    !result.key?("isError")
end

def structured_result?(result, text, structured)
  result.is_a?(Hash) &&
    result["content"] == [{ "type" => "text", "text" => text }] &&
    result["structuredContent"] == structured &&
    !result.key?("isError")
end

def tool_error_result?(result, text)
  result.is_a?(Hash) &&
    result["isError"] == true &&
    result["content"] == [{ "type" => "text", "text" => text }]
end

def expected_content_blocks
  [
    { "type" => "text", "text" => "mixed:text",
      "annotations" => { "audience" => ["user"], "priority" => 0.5,
                         "lastModified" => "2025-01-12T15:00:58Z" },
      "_meta" => { "trace" => "t1" } },
    { "type" => "image", "data" => "Zg==", "mimeType" => "image/png",
      "annotations" => { "audience" => ["user"] } },
    { "type" => "audio", "data" => "Zm9v", "mimeType" => "audio/wav",
      "_meta" => { "source" => "mic" } },
    { "type" => "resource_link", "name" => "guide", "title" => "Guide",
      "description" => "User guide", "uri" => "file:///docs/guide.md",
      "mimeType" => "text/markdown", "size" => 123,
      "icons" => [{ "src" => "https://example.com/icon.png",
                    "mimeType" => "image/png",
                    "sizes" => ["48x48"], "theme" => "light" }],
      "_meta" => { "ref" => 1 } },
    { "type" => "resource",
      "resource" => { "uri" => "file:///docs/note.txt",
                      "mimeType" => "text/plain", "text" => "embedded text" },
      "annotations" => { "audience" => ["assistant"], "priority" => 1 },
      "_meta" => { "embedded" => true } },
    { "type" => "resource",
      "resource" => { "uri" => "file:///docs/blob.bin", "blob" => "AAAA" } }
  ]
end

def content_blocks_result?(result)
  result.is_a?(Hash) &&
    result["content"] == expected_content_blocks &&
    !result.key?("isError") &&
    !result.key?("structuredContent")
end

def quiet_ok?(session, check, label)
  check.check(session.probe_quiet == :quiet, label)
end

def clean_eof?(session, check, label)
  line = session.read_line(0.2)
  check.check(line.nil? && session.buffered_bytes == 0, label)
end

def handshake(session, check, label)
  initialize_frame(session, 1)
  init = session.read_json_line(ORDINARY_TIMEOUT)
  check.check(rpc_result?(init, 1) && initialize_result?(init["result"]),
              "#{label}: initialize result exact")
  notification(session, "notifications/initialized")
  quiet_ok?(session, check, "#{label}: initialized notification silent")
  init
end

CASES = {
  "handshake_and_duplicate_init" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "handshake")
    initialize_frame(s, 2)
    dup = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(dup, -32_600, 2, "Server already initialized"),
            "duplicate initialize -32600 exact id and message")
    initialize_frame(s, 3)
    bad = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(bad, -32_600, 3, "Server already initialized"),
            "duplicate initialize precedence over invalid params")
    request(s, 4, "ping")
    ping = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(ping, 4) && ping["result"] == {}, "ping after duplicate initialize")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "handshake case clean exit 0")
    clean_eof?(s, c, "handshake case clean stdout")
  end,

  "ping_idle_latency" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "ping idle")
    started = now
    request(s, 2, "ping")
    frame = s.read_json_line(PING_TIMEOUT)
    latency = now - started
    $measure["ping_idle_ms"] = (latency * 1000).round
    c.check(!frame.nil? && rpc_result?(frame, 2) && frame["result"] == {},
            "idle ping replies within the 1s deadline")
    c.check(latency < 1.0, "idle ping latency under 1s (measured #{$measure['ping_idle_ms']}ms)")
    quiet_ok?(s, c, "no extra output after idle ping")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "ping idle clean exit 0")
  end,

  "listing_and_calls" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "listing")
    request(s, 2, "tools/list")
    list = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(list, 2) &&
            tools_list_result?(list["result"],
                               ["echo", "counting", "structured", "slow", "raising", "bad_result",
                                "content_blocks", "progress", "progress_fail"]),
            "tools/list nine tools in insertion order, no nextCursor, no handlers")
    call_frame(s, 3, "echo", { "text" => "wire" })
    echo = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(echo, 3) && text_result?(echo["result"], "echo:wire"), "echo call result")
    call_frame(s, 4, "structured")
    structured = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(structured, 4) &&
            structured_result?(structured["result"], "structured:ok",
                               { "status" => "ok", "server" => "wire-fixture" }),
            "structured call result with exact structuredContent")
    call_frame(s, 5, "counting")
    count = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(count, 5) && text_result?(count["result"], "calls:1"),
            "counting call with omitted arguments")
    call_frame(s, 6, "counting")
    count2 = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(count2, 6) && text_result?(count2["result"], "calls:2"),
            "counting second invocation")
    quiet_ok?(s, c, "no extra output after calls")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "listing case clean exit 0")
    clean_eof?(s, c, "listing case clean stdout")
  end,

  "validated_inputs_and_error_channels" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "error channels")
    call_frame(s, 2, "echo", {})
    schema = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(schema, 2) &&
            tool_error_result?(schema["result"], "Invalid arguments for tool echo: $ (required)"),
            "schema-invalid arguments in-band isError with pinned text")
    call_frame(s, 3, "missing_tool")
    unknown = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(unknown, -32_602, 3), "unknown tool -32602 exact id")
    request(s, 4, "tools/call", { "name" => "echo", "arguments" => nil })
    malformed = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(malformed, -32_602, 4), "explicit null arguments -32602")
    request(s, 5, "tools/call",
            { "name" => "echo", "arguments" => { "text" => "x" }, "task" => { "ttl" => 10 } })
    task = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(task, -32_602, 5), "task-augmented call -32602")
    request(s, 6, "unknown/method")
    method = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(method, -32_601, 6), "unknown method -32601")
    request(s, 7, "notifications/initialized")
    notify_id = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(notify_id, -32_601, 7), "notification-only method with id -32601")
    request(s, 8, "ping", { "_meta" => { "progressToken" => 1.5 } })
    token = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(token, -32_602, 8), "fractional progressToken -32602")
    request(s, 9, "tools/list", { "cursor" => nil })
    cursor = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(cursor, -32_602, 9), "null cursor -32602")
    call_frame(s, 10, "echo", { "text" => "after-errors" })
    ok = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(ok, 10) && text_result?(ok["result"], "echo:after-errors"),
            "successful request with exact id after every error channel")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "error channels clean exit 0")
    clean_eof?(s, c, "error channels clean stdout")
  end,

  "invocation_negative_controls" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "invocation controls")
    call_frame(s, 2, "counting", { "x" => 1 })
    schema = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(schema, 2) &&
            tool_error_result?(schema["result"], "Invalid arguments for tool counting: $.x (false)"),
            "schema-invalid counting call is in-band, handler not invoked")
    call_frame(s, 3, "countingX")
    unknown = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(unknown, -32_602, 3), "unknown tool never invokes handler")
    request(s, 4, "tools/call",
            { "name" => "counting", "arguments" => { "x" => 1 }, "task" => {} })
    task = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(task, -32_602, 4), "task-augmented call never invokes handler")
    notification(s, "tools/call", { "name" => "counting" })
    send_frame(s, { "jsonrpc" => "2.0", "id" => 9, "result" => {} })
    quiet_ok?(s, c, "notification naming tools/call and response-shaped frame are silent")
    request(s, 5, "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), 5), "ping consumes id 5")
    call_frame(s, 5, "counting")
    reused = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(reused, 5) && text_result?(reused["result"], "calls:1"),
            "reused completed id 5 accepted as fresh request and invokes handler")
    call_frame(s, 6, "counting")
    first = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(first, 6) && text_result?(first["result"], "calls:2"),
            "next real invocation is call 2")
    call_frame(s, 7, "counting")
    second = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(second, 7) && text_result?(second["result"], "calls:3"),
            "third real invocation is call 3")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "invocation controls clean exit 0")
    clean_eof?(s, c, "invocation controls clean stdout")
  end,

  "handler_failure_isolation" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "handler failure")
    call_frame(s, 2, "raising")
    raised = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(raised, 2) &&
            tool_error_result?(raised["result"], "Tool execution failed"),
            "handler raise is in-band with fixed sanitized text")
    wire = JSON.generate(raised)
    c.check(!wire.include?("SECRET-WIRE-98765") && !wire.include?("RuntimeError"),
            "exception text and class never reach the wire")
    c.check(!s.stderr_lines.join.include?("SECRET-WIRE-98765"),
            "exception text never reaches stderr")
    call_frame(s, 3, "echo", { "text" => "recovered" })
    ok = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(ok, 3) && text_result?(ok["result"], "echo:recovered"),
            "session recovers after handler failure")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "handler failure clean exit 0")
    clean_eof?(s, c, "handler failure clean stdout")
  end,

  "bad_result_sanitized" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "bad result")
    call_frame(s, 2, "bad_result")
    bad = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(bad, -32_603, 2, "Internal error"),
            "invalid content handler result is sanitized -32603 with exact id")
    c.check(!JSON.generate(bad).include?("not-base64"), "invalid result value never serialized")
    request(s, 3, "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), 3), "session recovers after bad result")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "bad result clean exit 0")
    clean_eof?(s, c, "bad result clean stdout")
  end,

  "mixed_content_blocks" => lambda do |s, c, _cmd, _log|
    init = handshake(s, c, "content blocks")
    c.check(init.is_a?(Hash) && init.dig("result", "capabilities") == { "tools" => {} },
            "content blocks do not add a resources capability")
    request(s, 2, "resources/list")
    c.check(rpc_error?(s.read_json_line(ORDINARY_TIMEOUT), -32_601, 2),
            "no resources/list endpoint is advertised or served")
    call_frame(s, 3, "content_blocks")
    mixed = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(mixed, 3) && content_blocks_result?(mixed["result"]),
            "all five content block types serialize exactly as validated")
    call_frame(s, 4, "echo", { "text" => "after-content" })
    after = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(after, 4) && text_result?(after["result"], "echo:after-content"),
            "text result remains unchanged after mixed content result")
    quiet_ok?(s, c, "no extra output after content block calls")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "content blocks clean exit 0")
    clean_eof?(s, c, "content blocks clean stdout")
  end,

  "progress_notifications" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "progress")
    call_frame(s, 2, "progress", { "steps" => [1, 2] },
               { "progressToken" => "tok-wire" })
    first = s.read_line(ORDINARY_TIMEOUT)
    c.check(first == '{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":"tok-wire","progress":1,"total":2,"message":"step 1"}}',
            "exact first progress notification bytes (no id, canonical order, token echo)")
    second = s.read_line(ORDINARY_TIMEOUT)
    c.check(second == '{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":"tok-wire","progress":2,"total":2,"message":"step 2"}}',
            "exact second progress notification bytes")
    reply = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(reply, 2) && text_result?(reply["result"], "progress:2"),
            "final reply follows ordered progress notifications")

    call_frame(s, 3, "progress", { "steps" => [0.5] }, { "progressToken" => 0 })
    zero_line = s.read_line(ORDINARY_TIMEOUT)
    c.check(zero_line == '{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":0,"progress":0.5,"total":1,"message":"step 1"}}',
            "exact integer zero token progress notification")
    zero_reply = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(zero_reply, 3) && text_result?(zero_reply["result"], "progress:1"),
            "integer token call reply")

    call_frame(s, 4, "progress", { "steps" => [1] })
    no_token_reply = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(no_token_reply, 4) && text_result?(no_token_reply["result"], "progress:1"),
            "no-token progress call replies normally")
    quiet_ok?(s, c, "no-token progress emits no notification")

    call_frame(s, 5, "progress_fail", {}, { "progressToken" => "fail-tok" })
    fail_progress = s.read_line(ORDINARY_TIMEOUT)
    c.check(fail_progress == '{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":"fail-tok","progress":1}}',
            "progress before handler raise exact notification bytes")
    fail_reply = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(fail_reply, 5) &&
            tool_error_result?(fail_reply["result"], "Tool execution failed"),
            "handler raise after progress maps to sanitized in-band error")
    c.check(!JSON.generate(fail_reply).include?("SECRET-WIRE-PROGRESS-98765") &&
            !s.stderr_lines.join.include?("SECRET-WIRE-PROGRESS-98765"),
            "progress handler exception text never reaches wire or stderr")

    call_frame(s, 6, "progress", { "steps" => [1] }, { "progressToken" => "tok-wire" })
    reuse_line = s.read_line(ORDINARY_TIMEOUT)
    c.check(reuse_line == '{"jsonrpc":"2.0","method":"notifications/progress","params":{"progressToken":"tok-wire","progress":1,"total":1,"message":"step 1"}}',
            "token reuse starts fresh sequence and same writer order")
    reuse_reply = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(reuse_reply, 6) && text_result?(reuse_reply["result"], "progress:1"),
            "reply after token reuse")

    request(s, 7, "notifications/progress", { "progressToken" => 1, "progress" => 1 })
    id_bearing = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(id_bearing, -32_601, 7), "id-bearing notifications/progress -32601")
    notification(s, "notifications/progress", { "progressToken" => 1, "progress" => 2 })
    quiet_ok?(s, c, "inbound progress notifications remain silent")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "progress case clean exit 0")
    clean_eof?(s, c, "progress case clean stdout")
  end,

  "logging_notifications" => lambda do |s, c, _cmd, log|
    handshake(s, c, "logging disabled")
    request(s, 2, "logging/setLevel", { "level" => "debug" })
    disabled = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(disabled, -32_601, 2),
            "default disabled fixture logging/setLevel -32601 exact id")
    quiet_ok?(s, c, "disabled fixture emits no logging notification")

    extra = Session.new($logging_cmd, log)
    begin
      initialize_frame(extra, 1)
      init = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_result?(init, 1) && logging_initialize_result?(init["result"]),
              "logging fixture initialize advertises tools+logging capability exact")
      notification(extra, "notifications/initialized")
      request(extra, 2, "logging/setLevel", { "level" => "debug" })
      set = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_result?(set, 2) && set["result"] == {},
              "logging fixture debug setLevel result {} exact id")

      call_frame(extra, 3, "log_messages", {})
      error_line = extra.read_line(ORDINARY_TIMEOUT)
      c.check(error_line == '{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"error","logger":"wire.logger","data":{"code":42,"note":"hello"}}}',
              "exact error log notification bytes (no id, canonical member order)")
      info_line = extra.read_line(ORDINARY_TIMEOUT)
      c.check(info_line == '{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info","data":"plain"}}',
              "exact info log notification bytes before reply")
      msg_reply = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_result?(msg_reply, 3) && text_result?(msg_reply["result"], "logged:log_messages"),
              "log_messages reply follows ordered notifications/message")

      call_frame(extra, 4, "log_fail", {})
      fail_line = extra.read_line(ORDINARY_TIMEOUT)
      c.check(fail_line == '{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"critical","data":["a",1]}}',
              "exact critical log notification before handler raise")
      fail_reply = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_result?(fail_reply, 4) &&
              tool_error_result?(fail_reply["result"], "Tool execution failed"),
              "log_fail reply is sanitized in-band tool error")
      c.check(!JSON.generate(fail_reply).include?("SECRET-WIRE-LOGGING-78654") &&
              !extra.stderr_lines.join.include?("SECRET-WIRE-LOGGING-78654"),
              "logging handler exception text never reaches wire or stderr")

      call_frame(extra, 5, "log_invalid", {})
      invalid_reply = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_result?(invalid_reply, 5) &&
              tool_error_result?(invalid_reply["result"], "Tool execution failed"),
              "invalid log emission maps in-band without writing a notification")

      call_frame(extra, 6, "log_messages", {})
      recovery_error = extra.read_line(ORDINARY_TIMEOUT)
      recovery_info = extra.read_line(ORDINARY_TIMEOUT)
      recovery_reply = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(recovery_error == error_line && recovery_info == info_line,
              "session recovers after invalid log and handler failure")
      c.check(rpc_result?(recovery_reply, 6) &&
              text_result?(recovery_reply["result"], "logged:log_messages"),
              "recovery reply follows notifications")

      request(extra, 7, "logging/setLevel", { "level" => "warning" })
      set_warn = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_result?(set_warn, 7) && set_warn["result"] == {},
              "warning setLevel result {} exact id")
      call_frame(extra, 8, "log_messages", {})
      filtered_line = extra.read_line(ORDINARY_TIMEOUT)
      filtered_reply_line = extra.read_line(ORDINARY_TIMEOUT)
      c.check(filtered_line == error_line,
              "threshold warning emits error log only")
      c.check(filtered_reply_line == '{"jsonrpc":"2.0","id":8,"result":{"content":[{"type":"text","text":"logged:log_messages"}]}}',
              "below-threshold info log suppressed; terminator reply follows")

      notification(extra, "notifications/message", { "level" => "info", "data" => "inbound" })
      quiet_ok?(extra, c, "inbound notifications/message remains silent")
      request(extra, 9, "notifications/message", { "level" => "info", "data" => "x" })
      id_bearing = extra.read_json_line(ORDINARY_TIMEOUT)
      c.check(rpc_error?(id_bearing, -32_601, 9),
              "id-bearing notifications/message is -32601 exact id")
      extra.close_stdin
      status = extra.wait_exit
      c.check(status && status.exitstatus == 0, "logging fixture clean exit 0")
      clean_eof?(extra, c, "logging fixture clean stdout")
    ensure
      extra.finish
    end

    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "disabled fixture clean exit 0")
    clean_eof?(s, c, "disabled fixture clean stdout")
  end,

  "silence_frames" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "silence")
    s.write("\n\n")
    notification(s, "notifications/cancelled", { "requestId" => 42 })
    notification(s, "notifications/progress", { "progressToken" => 1, "progress" => 1 })
    notification(s, "unknown/notification", { "x" => 1 })
    notification(s, "tools/call", { "name" => "counting" })
    send_frame(s, { "jsonrpc" => "2.0", "id" => 9, "result" => {} })
    send_frame(s, { "jsonrpc" => "2.0", "id" => 9, "error" => { "code" => -32_600, "message" => "x" } })
    quiet_ok?(s, c, "blank lines, notifications and response-shaped frames write zero bytes")
    request(s, 2, "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), 2), "valid request after silent frames")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "silence case clean exit 0")
    clean_eof?(s, c, "silence case clean stdout")
  end,

  "frame_recovery" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "frame recovery")
    s.write("not json\n")
    parse = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(parse, -32_700, :omitted), "invalid JSON -32700 omitted id")
    s.write('{"jsonrpc":"2.0","id":10,"method":"ping"}' + "\r\n")
    crlf = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(crlf, -32_700, :omitted), "CRLF frame -32700 omitted id")
    bad_utf8 = "{\"jsonrpc\":\"2.0\",\"id\":11,\"method\":\"ping\",\"params\":{\"s\":\"\xFF\"}}\n".b
    s.write(bad_utf8)
    utf8 = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(utf8, -32_700, :omitted), "invalid UTF-8 -32700 omitted id")
    s.write("a" * (MAX_FRAME_BYTES + 1))
    s.write("\n")
    oversize = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_error?(oversize, -32_600, :omitted), "oversize frame -32600 omitted id")
    request(s, 2, "ping")
    ping = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(ping, 2) && ping["result"] == {},
            "valid frame served in stream order after every transport error")
    quiet_ok?(s, c, "exactly one error per transport failure, no duplicates")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "frame recovery clean exit 0")
    clean_eof?(s, c, "frame recovery clean stdout")
  end,

  # Issue #79: completed-ID reuse is a sender obligation the server no
  # longer detects; the case name is kept for the recorded case list,
  # while the authored expectation is fresh-request handling.
  "duplicate_ids_and_types" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "completed-ID reuse")
    request(s, 2, "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), 2), "id 2 first use accepted")
    request(s, 2, "ping")
    reused = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(reused, 2), "reused id 2 accepted as fresh request with exact id")
    request(s, 3, "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), 3), "new integer id accepted")
    request(s, "3", "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), "3"), "string id \"3\" distinct from integer 3")
    request(s, "3", "ping")
    reused_str = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(reused_str, "3"), "reused string id accepted as fresh request")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "completed-ID reuse clean exit 0")
  end,

  "cancellation_race" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "cancellation race")
    started = now
    call_frame(s, 2, "slow")
    notification(s, "notifications/cancelled", { "requestId" => 2, "reason" => "user" })
    reply = s.read_json_line(ORDINARY_TIMEOUT)
    latency = now - started
    $measure["slow_reply_ms"] = (latency * 1000).round
    c.check(rpc_result?(reply, 2) && text_result?(reply["result"], "slow:done"),
            "non-cancellable slow work still completes and replies")
    c.check(latency >= 1.4, "slow reply reflects full synchronous work (>=1.4s, measured #{$measure['slow_reply_ms']}ms)")
    quiet_ok?(s, c, "cancellation notification produces no output and no duplicate reply")
    call_frame(s, 3, "counting")
    after = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(after, 3) && text_result?(after["result"], "calls:1"),
            "session fully usable after the cancellation race")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "cancellation race clean exit 0")
    clean_eof?(s, c, "cancellation race clean stdout")
  end,

  "ping_during_long_work" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "ping during work")
    started = now
    call_frame(s, 2, "slow")
    request(s, 3, "ping")
    slow_reply = s.read_json_line(ORDINARY_TIMEOUT)
    c.check(rpc_result?(slow_reply, 2) && text_result?(slow_reply["result"], "slow:done"),
            "in-flight slow work replies first (synchronous single-writer order)")
    ping_reply = s.read_json_line(ORDINARY_TIMEOUT)
    ping_latency = now - started
    $measure["ping_during_work_ms"] = (ping_latency * 1000).round
    c.check(rpc_result?(ping_reply, 3) && ping_reply["result"] == {},
            "ping queued behind work is answered after the tool reply")
    c.check(ping_latency >= 1.4,
            "ping during long work is delayed by the handler (measured #{$measure['ping_during_work_ms']}ms) — the documented synchronous-model limit")
    c.check(ping_latency < 10.0, "delayed ping still answers within the 10s ordinary deadline")
    quiet_ok?(s, c, "no extra output after delayed ping")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "ping during work clean exit 0")
  end,

  "clean_shutdown" => lambda do |s, c, _cmd, _log|
    handshake(s, c, "clean shutdown")
    request(s, 2, "ping")
    c.check(rpc_result?(s.read_json_line(ORDINARY_TIMEOUT), 2), "reply before shutdown")
    s.close_stdin
    status = s.wait_exit
    c.check(status && status.exitstatus == 0, "clean EOF exits 0")
    clean_eof?(s, c, "no EOF summary, extra stdout or partial trailing line")
    c.check(!s.stderr_lines.join.include?("SECRET-WIRE-98765"),
            "stderr never carries handler exception text")
  end
}.freeze

# --- verifier negative controls ----------------------------------------

def self_test
  log = File.open(File::NULL, "w")
  pass = 0
  fail_count = 0
  report = lambda do |ok, label|
    pass += 1 if ok
    fail_count += 1 unless ok
    puts "  #{ok ? "ok  " : "FAIL"} #{label}"
  end

  good = { "jsonrpc" => "2.0", "id" => 7, "result" => { "content" => [] } }
  report.call(rpc_result?(good, 7), "rpc_result? accepts a good result frame")
  report.call(!rpc_result?(good.merge("id" => 8), 7), "rpc_result? rejects wrong id")
  report.call(!rpc_result?(good.merge("error" => { "code" => 1, "message" => "x" }), 7),
              "rpc_result? rejects result+error")
  report.call(!rpc_result?(good.merge("result" => nil), 7), "rpc_result? rejects invalid result")
  report.call(!rpc_result?(good.merge("jsonrpc" => "1.0"), 7), "rpc_result? rejects wrong version")
  report.call(!rpc_result?(nil, 7), "rpc_result? rejects a missing reply (nil)")

  good_err = { "jsonrpc" => "2.0", "id" => 7,
               "error" => { "code" => -32_602, "message" => "Invalid params" } }
  report.call(rpc_error?(good_err, -32_602, 7, "Invalid params"), "rpc_error? accepts a good error frame")
  report.call(!rpc_error?(good_err, -32_601, 7), "rpc_error? rejects wrong code")
  report.call(!rpc_error?(good_err, -32_602, 8), "rpc_error? rejects wrong id")
  report.call(!rpc_error?(good_err, -32_602, :omitted), "rpc_error? rejects present id when omitted expected")
  report.call(!rpc_error?({ "jsonrpc" => "2.0", "error" => { "code" => -32_602 } }, -32_602, :omitted),
              "rpc_error? rejects malformed error object")
  report.call(!rpc_error?(good_err.merge("result" => {}), -32_602, 7), "rpc_error? rejects result+error")
  report.call(!rpc_error?(good_err.merge("id" => nil), -32_602, :omitted),
              "rpc_error? rejects null id member")

  good_init = { "protocolVersion" => "2025-11-25", "capabilities" => { "tools" => {} },
                "serverInfo" => { "name" => "aot_mcp-wire-fixture", "version" => "0.1.0" },
                "instructions" => "M2-H wire fixture" }
  report.call(initialize_result?(good_init), "initialize_result? accepts the exact result")
  report.call(!initialize_result?(good_init.merge("protocolVersion" => "2099-01-01")),
              "initialize_result? rejects wrong negotiated version")
  report.call(!initialize_result?(good_init.merge("capabilities" => { "tools" => {}, "logging" => {} })),
              "initialize_result? rejects extra capabilities")
  report.call(!initialize_result?(good_init.reject { |k, _v| k == "instructions" }),
              "initialize_result? rejects missing instructions")

  good_logging_init = { "protocolVersion" => "2025-11-25",
                        "capabilities" => { "tools" => {}, "logging" => {} },
                        "serverInfo" => { "name" => "aot_mcp-logging-fixture", "version" => "0.1.0" },
                        "instructions" => "Issue #119 logging fixture" }
  report.call(logging_initialize_result?(good_logging_init),
              "logging_initialize_result? accepts exact logging capability")
  report.call(!logging_initialize_result?(good_logging_init.merge(
    "capabilities" => { "tools" => {} }
  )), "logging_initialize_result? rejects missing logging capability")
  report.call(!logging_initialize_result?(good_logging_init.merge(
    "capabilities" => { "tools" => {}, "logging" => { "listChanged" => true } }
  )), "logging_initialize_result? rejects logging sub-members")

  report.call(!tools_list_result?({ "tools" => [{ "name" => "echo" }] }, ["echo"]),
              "tools_list_result? rejects a tool without an object inputSchema")
  report.call(!tools_list_result?({ "tools" => [], "nextCursor" => "x" }, []),
              "tools_list_result? rejects an emitted cursor")
  report.call(!text_result?({ "content" => [{ "type" => "text", "text" => "other" }] }, "echo:wire"),
              "text_result? rejects wrong text")
  report.call(!text_result?({ "content" => [{ "type" => "text", "text" => "echo:wire" }],
                              "isError" => true }, "echo:wire"),
              "text_result? rejects an isError result")
  report.call(!tool_error_result?({ "isError" => false,
                                    "content" => [{ "type" => "text", "text" => "Tool execution failed" }] },
                                  "Tool execution failed"),
              "tool_error_result? rejects isError false")
  good_content = { "content" => expected_content_blocks }
  report.call(content_blocks_result?(good_content),
              "content_blocks_result? accepts all five exact content types")
  bad_content = JSON.parse(JSON.generate(good_content))
  bad_content["content"][1]["data"] = "tampered"
  report.call(!content_blocks_result?(bad_content),
              "content_blocks_result? rejects mutated content value")

  # Missing-reply control: a live child that prints nothing must produce a
  # nil read within its deadline, and every predicate must reject nil.
  quiet_child = Session.new([RbConfig.ruby, "-e", "sleep 2"], log)
  missing = quiet_child.read_line(0.3)
  quiet_child.finish
  report.call(missing.nil? && !rpc_result?(missing, 1) && !rpc_error?(missing, -32_600, :omitted),
              "missing reply fails every expectation within the deadline")

  # Unexpected-reply control: extra stdout within the silence window must
  # fail the quiet expectation.
  chatty_child = Session.new([RbConfig.ruby, "-e", "STDOUT.write(\"extra\\n\")\nSTDOUT.flush\nsleep 2"], log)
  probe = chatty_child.probe_quiet(0.3)
  chatty_child.finish
  report.call(probe == :data, "unexpected extra reply fails the silence expectation")

  # Write-deadline control: a child that holds stdin open but never reads
  # must turn an undelivered frame into a WriteTimeout raise (the case
  # runner converts it into a check failure) within the bounded wait,
  # never a dropped write the case can walk past.
  blocking_child = Session.new([RbConfig.ruby, "-e", "sleep 5"], log, write_timeout: 0.5)
  started = now
  delivered = begin
    blocking_child.write("x" * (2 * 1024 * 1024))
    true
  rescue Session::WriteTimeout
    false
  end
  elapsed = now - started
  blocking_child.finish
  report.call(delivered == false && elapsed < 2.0,
              "undelivered write raises WriteTimeout within the deadline")

  puts "wire driver self-test: #{pass} ok / #{fail_count} bad"
  exit(fail_count.zero? ? 0 : 1)
end

def main
  options = {}
  OptionParser.new do |opts|
    opts.on("--runtime NAME") { |v| options[:runtime] = v }
    opts.on("--server PATH") { |v| options[:server] = v }
    opts.on("--bin PATH") { |v| options[:bin] = v }
    opts.on("--logging-server PATH") { |v| options[:logging_server] = v }
    opts.on("--logging-bin PATH") { |v| options[:logging_bin] = v }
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
      abort "usage: wire_driver --runtime cruby --server FILE | --runtime native --bin PATH [--out DIR]"
    end
  $logging_cmd =
    if options[:bin]
      unless options[:logging_bin]
        abort "usage: wire_driver --runtime native requires --logging-bin PATH"
      end
      [options[:logging_bin]]
    elsif options[:logging_server]
      [RbConfig.ruby, options[:logging_server]]
    elsif options[:server]
      [RbConfig.ruby, File.join(File.dirname(options[:server]), "logging_fixture.rb")]
    else
      abort "usage: wire_driver logging fixture path unavailable"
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
    "fail" => failures,
    "measurements_ms" => $measure
  }
  File.write(summary_path, JSON.generate(summary) + "\n") if summary_path
  puts "wire driver (#{runtime}): #{results.length - failures} PASS / #{failures} FAIL"
  exit(failures.zero? ? 0 : 1)
rescue Errno::ENOENT => e
  warn "driver harness error: #{e.message}"
  exit 2
end

main
