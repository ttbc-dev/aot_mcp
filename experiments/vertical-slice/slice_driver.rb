# frozen_string_literal: true

# M0-E slice driver (issue #6): spawns the vertical-slice MCP server and
# exercises the protocol battery. Observer harness — CRuby only (Open3 +
# IO.select); it never runs under Spinel. The runtime under test is the
# spawned server: CRuby-interpreted mcp_slice_server.rb or the
# pinned-Spinel binary.
#
#   ruby slice_driver.rb --runtime cruby  --server SRC  --out DIR
#   ruby slice_driver.rb --runtime native --bin PATH    --out DIR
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

  def write_json(msg)
    write(JSON.generate(msg) + "\n")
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
  # exits on its own; KILL is only a last resort.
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

# --- Frame predicates ---------------------------------------------------------

def result_frame?(frame, id)
  frame.is_a?(Hash) && frame["jsonrpc"] == "2.0" && frame["id"] == id &&
    frame.key?("result") && !frame.key?("error")
end

def error_frame?(frame, id, code)
  frame.is_a?(Hash) && frame["jsonrpc"] == "2.0" && frame["id"] == id &&
    frame["error"].is_a?(Hash) && frame["error"]["code"] == code &&
    frame["error"]["message"].is_a?(String)
end

def error_code(frame)
  frame.is_a?(Hash) && frame["error"].is_a?(Hash) ? frame["error"]["code"] : nil
end

# Canonical request helpers (JSON.generate so wire shapes stay exact).
def req(id, method, params = :absent)
  m = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  m["params"] = params unless params == :absent
  m
end

INIT_PARAMS = { "protocolVersion" => "2025-11-25",
                "capabilities" => {},
                "clientInfo" => { "name" => "m0e-driver", "version" => "0.0.0" } }.freeze

def init_req(id = 1)
  req(id, "initialize", INIT_PARAMS)
end

def handshake(s, c)
  s.write_json(init_req)
  f = s.read_json_line
  c.check(result_frame?(f, 1), "initialize result frame")
  f.is_a?(Hash) && f["result"].is_a?(Hash)
end

# Each case returns its failures (empty = PASS). A fresh server per case.
CASES = {
  "handshake" => lambda do |s, c|
    s.write_json(init_req)
    f = s.read_json_line
    c.check(result_frame?(f, 1) && f["result"]["protocolVersion"] == "2025-11-25",
            "initialize echoes protocolVersion 2025-11-25")
    c.check(result_frame?(f, 1) && f["result"]["capabilities"] == { "tools" => {} },
            "capabilities advertise tools only (nothing unimplemented)")
    c.check(result_frame?(f, 1) &&
            f["result"]["serverInfo"].is_a?(Hash) &&
            f["result"]["serverInfo"]["name"].is_a?(String) &&
            f["result"]["serverInfo"]["version"].is_a?(String),
            "serverInfo carries name+version")
    s.write_json({ "jsonrpc" => "2.0", "method" => "notifications/initialized" })
    c.check(s.probe_quiet == :quiet, "notifications/initialized is silent")
    s.write_json(req(2, "tools/list"))
    c.check(result_frame?(s.read_json_line, 2), "server serves after initialized")
  end,

  "initialize_bad_params" => lambda do |s, c|
    s.write_json(req(1, "initialize"))
    c.check(error_frame?(s.read_json_line, 1, -32_602), "no params -> -32602")
    s.write_json(req(2, "initialize", {}))
    c.check(error_frame?(s.read_json_line, 2, -32_602), "empty params -> -32602")
    s.write_json(req(3, "initialize", { "protocolVersion" => 5 }))
    c.check(error_frame?(s.read_json_line, 3, -32_602), "non-string protocolVersion -> -32602")
    s.write_json(req(4, "initialize", "x"))
    c.check(error_frame?(s.read_json_line, 4, -32_602), "scalar params -> -32602")
    s.write_json(init_req(5))
    c.check(result_frame?(s.read_json_line, 5), "valid initialize still accepted")
  end,

  "initialize_twice" => lambda do |s, c|
    s.write_json(init_req(1))
    c.check(result_frame?(s.read_json_line, 1), "first initialize ok")
    s.write_json(init_req(2))
    c.check(error_frame?(s.read_json_line, 2, -32_600),
            "duplicate initialize -> -32600 id echoed")
  end,

  # Single-version negotiation: any string protocolVersion is accepted,
  # and the response always carries the server's 2025-11-25 — the spec's
  # "answer with a supported version" branch, pinned so a regression to
  # echoing the client's version cannot pass silently.
  "version_negotiation" => lambda do |s, c|
    s.write_json(req(1, "initialize",
                     INIT_PARAMS.merge("protocolVersion" => "1999-01-01")))
    f = s.read_json_line
    c.check(result_frame?(f, 1) && f["result"]["protocolVersion"] == "2025-11-25",
            "unsupported client version -> server answers 2025-11-25")
    s.write_json(req(2, "tools/list"))
    c.check(result_frame?(s.read_json_line, 2),
            "session usable after negotiating an unsupported version")
  end,

  "tools_list" => lambda do |s, c|
    handshake(s, c)
    s.write_json(req(2, "tools/list"))
    f = s.read_json_line
    c.check(result_frame?(f, 2) && f["result"]["tools"].is_a?(Array),
            "tools/list returns a tools array")
    tools = f.is_a?(Hash) && f["result"].is_a?(Hash) ? f["result"]["tools"] : []
    c.check(tools.size == 1 && tools[0]["name"] == "echo",
            "exactly one echo tool")
    c.check(tools.size == 1 && tools[0]["inputSchema"].is_a?(Hash) &&
            tools[0]["inputSchema"]["type"] == "object",
            "inputSchema is an object-typed JSON Schema")
    c.check(!f["result"].key?("nextCursor"), "no nextCursor for a single page")
  end,

  "tools_call" => lambda do |s, c|
    handshake(s, c)
    s.write_json(req(2, "tools/call",
                     { "name" => "echo", "arguments" => { "text" => "hi" } }))
    f = s.read_json_line
    c.check(result_frame?(f, 2) && f["result"]["isError"] == false &&
            f["result"]["content"] == [{ "type" => "text", "text" => "echo:hi" }],
            "echo returns echo:hi content")
    s.write_json(req(3, "tools/call",
                     { "name" => "echo", "arguments" => { "text" => "日本語" } }))
    f = s.read_json_line
    c.check(result_frame?(f, 3) &&
            f["result"]["content"] == [{ "type" => "text", "text" => "echo:日本語" }],
            "echo round-trips UTF-8")
  end,

  "tools_call_handler_error" => lambda do |s, c|
    handshake(s, c)
    s.write_json(req(2, "tools/call",
                     { "name" => "echo", "arguments" => { "text" => 5 } }))
    f = s.read_json_line
    c.check(result_frame?(f, 2) && f["result"]["isError"] == true &&
            f["result"]["content"].is_a?(Array) &&
            f["result"]["content"][0]["type"] == "text",
            "wrong-typed arg -> in-band isError result (not a protocol error)")
    s.write_json(req(3, "tools/call", { "name" => "echo" }))
    f = s.read_json_line
    c.check(result_frame?(f, 3) && f["result"]["isError"] == true,
            "absent arguments -> {} -> isError result")
  end,

  "unknown_method" => lambda do |s, c|
    handshake(s, c)
    s.write_json(req(2, "ping"))
    c.check(error_frame?(s.read_json_line, 2, -32_601), "ping -> -32601")
    s.write_json(req(3, "resources/list"))
    c.check(error_frame?(s.read_json_line, 3, -32_601),
            "unadvertised family -> -32601")
    s.write_json(req("n-1", "notifications/initialized"))
    c.check(error_frame?(s.read_json_line, "n-1", -32_601),
            "notification method as a request -> -32601")
  end,

  "unknown_tool" => lambda do |s, c|
    handshake(s, c)
    s.write_json(req(2, "tools/call",
                     { "name" => "nope", "arguments" => {} }))
    c.check(error_frame?(s.read_json_line, 2, -32_602),
            "unregistered tool name -> -32602 id echoed")
    s.write_json(req(3, "tools/call",
                     { "name" => "", "arguments" => {} }))
    c.check(error_frame?(s.read_json_line, 3, -32_602), "empty name -> -32602")
  end,

  "invalid_params" => lambda do |s, c|
    handshake(s, c)
    s.write_json(req(2, "tools/call"))
    c.check(error_frame?(s.read_json_line, 2, -32_602), "missing params -> -32602")
    s.write_json(req(3, "tools/call", { "arguments" => {} }))
    c.check(error_frame?(s.read_json_line, 3, -32_602), "missing name -> -32602")
    s.write_json(req(4, "tools/call", { "name" => 7 }))
    c.check(error_frame?(s.read_json_line, 4, -32_602), "non-string name -> -32602")
    s.write_json(req(5, "tools/call", "echo"))
    c.check(error_frame?(s.read_json_line, 5, -32_602), "scalar params -> -32602")
  end,

  "malformed_json" => lambda do |s, c|
    s.write("{not json}\n")
    c.check(error_frame?(s.read_json_line, nil, -32_700),
            "non-JSON line -> -32700 null id")
    s.write('{"jsonrpc":"2.0","id":1,"method":"initialize"' + "\n")
    c.check(error_frame?(s.read_json_line, nil, -32_700),
            "truncated JSON -> -32700")
    s.write("{\"bad\":\"\xff\xfe\"}\n".b)
    c.check(error_frame?(s.read_json_line, nil, -32_700),
            "invalid UTF-8 -> -32700")
    # A valid request terminated CRLF: the trailing CR is frame payload
    # (strict LF framing), so the frame is unparseable -> -32700.
    s.write(JSON.generate(req(9, "tools/list")) + "\r\n")
    c.check(error_frame?(s.read_json_line, nil, -32_700),
            "CRLF-terminated frame -> -32700")
    s.write_json(init_req(8))
    c.check(result_frame?(s.read_json_line, 8), "server still serves after malformed input")
  end,

  "invalid_request" => lambda do |s, c|
    s.write("42\n")
    c.check(error_frame?(s.read_json_line, nil, -32_600), "scalar message -> -32600 null id")
    s.write('[]' + "\n")
    c.check(error_frame?(s.read_json_line, nil, -32_600),
            "array frame (batch is not a 2025-11-25 stdio message) -> -32600")
    s.write('{"id":1,"method":"m"}' + "\n")
    c.check(error_frame?(s.read_json_line, 1, -32_600),
            "missing jsonrpc -> -32600, readable id echoed")
    s.write('{"jsonrpc":"1.0","id":2,"method":"m"}' + "\n")
    c.check(error_frame?(s.read_json_line, 2, -32_600), "wrong jsonrpc -> -32600")
    s.write('{"jsonrpc":"2.0","id":1.5,"method":"m"}' + "\n")
    c.check(error_frame?(s.read_json_line, nil, -32_600),
            "float id -> -32600 null id")
    s.write('{"jsonrpc":"2.0","id":null,"method":"m"}' + "\n")
    c.check(error_frame?(s.read_json_line, nil, -32_600),
            "null id -> -32600 null id")
    s.write('{"jsonrpc":"2.0","id":9}' + "\n")
    c.check(error_frame?(s.read_json_line, 9, -32_600),
            "no method/result/error keys -> -32600")
    s.write_json(init_req(10))
    c.check(result_frame?(s.read_json_line, 10), "server still serves after invalid requests")
  end,

  "notification_silence" => lambda do |s, c|
    s.write_json({ "jsonrpc" => "2.0", "method" => "notifications/initialized" })
    s.write_json({ "jsonrpc" => "2.0", "method" => "notifications/cancelled",
                   "params" => { "requestId" => 99, "reason" => "x" } })
    s.write_json({ "jsonrpc" => "2.0", "method" => "notifications/unknown" })
    c.check(s.probe_quiet == :quiet, "all notifications silent")
    s.write_json(init_req(1))
    c.check(result_frame?(s.read_json_line, 1), "server still serves after notifications")
  end,

  # Decision documented in the results doc: the spec's pre-initialize
  # constraint is a SHOULD NOT on the client with no defined server error,
  # so requests before initialize are served (ruby-sdk parity).
  "pre_init_serving" => lambda do |s, c|
    s.write_json(req(1, "tools/list"))
    f = s.read_json_line
    c.check(result_frame?(f, 1) && f["result"]["tools"].is_a?(Array),
            "tools/list before initialize is still answered (no gating)")
  end,

  "client_response_ignored" => lambda do |s, c|
    s.write_json({ "jsonrpc" => "2.0", "id" => 7, "result" => {} })
    c.check(s.probe_quiet == :quiet, "a client-sent response gets no reply")
    s.write_json(init_req(1))
    c.check(result_frame?(s.read_json_line, 1), "server still serves")
  end,

  "id_echo" => lambda do |s, c|
    [
      ["str-abc-123", "string id echoed"],
      [9_007_199_254_740_993, "2^53+1 id echoed"],
      [0, "zero id echoed"],
      [-42, "negative id echoed"],
      ["", "empty-string id echoed"]
    ].each do |id, label|
      s.write_json(req(id, "tools/list"))
      c.check(result_frame?(s.read_json_line, id), label)
    end
  end,

  "pipelined" => lambda do |s, c|
    s.write_json(init_req(1))
    s.write_json(req(2, "tools/list"))
    s.write_json(req(3, "tools/call",
                     { "name" => "echo", "arguments" => { "text" => "x" } }))
    c.check(result_frame?(s.read_json_line, 1), "reply 1")
    c.check(result_frame?(s.read_json_line, 2), "reply 2")
    c.check(result_frame?(s.read_json_line, 3), "reply 3 in order")
  end,

  # Byte-exact reassembly across write boundaries: the split lands inside
  # 日's 3-byte UTF-8 sequence, so no single write carries a whole
  # character. The server accumulates bytes until the LF, so the frame
  # must still parse and echo correctly (M0-C split_frame precedent).
  "split_frame" => lambda do |s, c|
    raw = JSON.generate(req(1, "tools/call",
                            { "name" => "echo",
                              "arguments" => { "text" => "split-日本語" } })).b
    cut = raw.index("日".b) + 1
    s.write(raw.slice(0, cut))
    sleep(SPLIT_DELAY)
    s.write(raw.slice(cut, raw.bytesize - cut))
    sleep(SPLIT_DELAY)
    s.write("\n")
    f = s.read_json_line
    c.check(result_frame?(f, 1) &&
            f["result"]["content"] ==
              [{ "type" => "text", "text" => "echo:split-日本語" }],
            "frame split mid-UTF-8 reassembled into one reply")
  end,

  # The size check is strictly `>`: a complete frame of exactly
  # MAX_FRAME_BYTES is accepted and served (a >= regression would
  # silently reject it — M0-C limit_boundary precedent). The request is
  # padded via the echo text so the reply also proves normal service.
  "limit_boundary" => lambda do |s, c|
    base = JSON.generate(req(1, "tools/call",
                             { "name" => "echo", "arguments" => { "text" => "" } }))
    text = "x" * (MAX_FRAME_BYTES - base.bytesize)
    s.write(JSON.generate(req(1, "tools/call",
                              { "name" => "echo",
                                "arguments" => { "text" => text } })) + "\n")
    f = s.read_json_line
    c.check(result_frame?(f, 1) &&
            f["result"]["content"] ==
              [{ "type" => "text", "text" => "echo:#{text}" }],
            "frame at exactly MAX_FRAME_BYTES accepted and served")
  end,

  "oversize_frame" => lambda do |s, c|
    s.write("x" * OVER_LIMIT_BYTES + "\n")
    f = s.read_json_line
    c.check(error_code(f) == -32_600 && f["id"].nil?,
            "oversize complete line -> -32600 null id")
    s.write_json(init_req(1))
    c.check(result_frame?(s.read_json_line, 1), "server still serves after oversize")
    # Unterminated oversize: limit enforced while accumulating.
    s.write("x" * OVER_LIMIT_BYTES)
    f = s.read_json_line
    c.check(error_code(f) == -32_600,
            "unterminated oversize rejected while accumulating")
    s.write("\n")
    s.write_json(req(2, "tools/list"))
    c.check(result_frame?(s.read_json_line, 2), "resynced after discard")
  end,

  "partial_no_reply" => lambda do |s, c|
    s.write(JSON.generate(init_req(1)))
    c.check(s.probe_quiet == :quiet, "no reply before frame terminator")
    s.write("\n")
    c.check(result_frame?(s.read_json_line, 1), "reply after terminator")
  end,

  "unterminated_tail" => lambda do |s, c|
    s.write_json(init_req(1))
    c.check(result_frame?(s.read_json_line, 1), "complete frame answered")
    s.write('{"jsonrpc":"2.0","id":2,"method":"tools/')
    s.close_stdin
    c.check(s.probe_quiet(2.0) == :eof, "tail discarded at EOF, no reply, stream closes")
    st = s.wait_exit
    c.check(st && st.exitstatus == 0, "clean exit 0 on EOF with tail")
  end,

  "eof_shutdown" => lambda do |s, c|
    s.write_json(init_req(1))
    c.check(result_frame?(s.read_json_line, 1), "reply before EOF")
    s.close_stdin
    st = s.wait_exit
    c.check(st && st.exitstatus == 0, "exit 0 within #{EXIT_TIMEOUT}s")
    c.check(s.stderr_lines.any? { |l| l.include?("eof") }, "eof logged on stderr")
  end,

  "clean_stdout" => lambda do |s, c|
    s.write("not-a-frame\n")
    s.write("{\"bad\":\"\xff\xfe\"}\n".b)
    s.write("\n")
    s.write_json(init_req(1))
    s.write_json(req(2, "tools/call", { "name" => "echo", "arguments" => { "text" => "x" } }))
    s.write_json(req(3, "no/such"))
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
    c.check(lines.size == 5,
            "5 frames: 2 parse errors + initialize + call + method-not-found")
    c.check(s.stderr_lines.any? { |l| l.include?("mcp-slice-server ready") },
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
    warn "usage: slice_driver.rb --runtime cruby|native (--server SRC | --bin PATH) --out DIR"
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
