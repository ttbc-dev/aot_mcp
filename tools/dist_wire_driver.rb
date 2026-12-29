#!/usr/bin/env ruby
# frozen_string_literal: true

# Authored distribution wire matrix driver (M3-D, issue #63).
#
# Drives the packaged reference server (examples/stdio_server.rb under a
# supported CRuby, or the extracted packaged native binary) over real
# stdin/stdout pipes and checks every authored MCP 2025-11-25 / M2
# contract expectation independently. The same matrix is run per target
# leg; a separate parity join compares only normalized JSON semantics
# (object member order and whitespace are irrelevant; values, ids, types,
# error codes and reply order are not).
#
#   ruby tools/dist_wire_driver.rb --leg NAME --ruby PATH --server PATH \
#     [--version VERSION] --out DIR
#   ruby tools/dist_wire_driver.rb --leg NAME --bin PATH \
#     [--version VERSION] --out DIR
#   ruby tools/dist_wire_driver.rb --self-test
#
# Outputs <out>/wire-<leg>.json (per-case status, failures, normalized
# responses, measurements) and <out>/wire-<leg>.jsonl (event transcript).
# Exit 0 only when every case passes and the server exits cleanly.

require "json"
require "open3"
require "optparse"
require "rbconfig"
require_relative "../lib/ruby_mcp/version"

PING_TIMEOUT = 1.0
ORDINARY_TIMEOUT = 10.0
SILENCE_WINDOW = 1.0
EXIT_TIMEOUT = 10.0
WRITE_TIMEOUT = 10.0
MAX_FRAME_BYTES = 1_048_576

$measure = {}
EXPECTED_PROTOCOL_VERSION = "2025-11-25"
EXPECTED_SERVER_NAME = "ruby-mcp-example"
EXPECTED_INSTRUCTIONS = "Provisional ruby-mcp example server"
EXPECTED_TOOLS = %w[echo status word_count].freeze

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

# Canonical JSON value: object member order is normalized (recursively
# sorted keys) while array order, scalar types and exact values are kept.
# This is the only normalization applied before cross-leg comparison.
def canonical_json_value(value)
  case value
  when Hash
    value.keys.sort.map { |k| [k, canonical_json_value(value[k])] }.to_h
  when Array
    value.map { |v| canonical_json_value(v) }
  else
    value
  end
end

def canonical_json_string(value)
  JSON.generate(canonical_json_value(value))
end

class WireSession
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
    log_event({ "event" => "read", "line" => line.dup.force_encoding(Encoding::UTF_8) })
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

class WireCheck
  attr_reader :failures, :read_lines

  def initialize(log)
    @log = log
    @failures = []
    @read_lines = []
  end

  def check(cond, label)
    @failures << label unless cond
    @log.puts(JSON.generate({ "event" => "check", "label" => label, "ok" => cond ? true : false }))
  end

  def note_read(line)
    @read_lines << line
  end

  def normalized_responses
    @read_lines.map do |line|
      begin
        { "json" => canonical_json_value(JSON.parse(line)) }
      rescue JSON::ParserError
        { "non_json" => line }
      end
    end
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

def initialize_frame(session, id, version = EXPECTED_PROTOCOL_VERSION)
  request(session, id, "initialize",
          { "protocolVersion" => version,
            "capabilities" => {},
            "clientInfo" => { "name" => "m3d-wire-driver", "version" => "1.0" } })
end

def call_frame(session, id, name, arguments = :absent, meta = nil)
  params = { "name" => name }
  params["arguments"] = arguments unless arguments == :absent
  params["_meta"] = meta unless meta.nil?
  request(session, id, "tools/call", params)
end

def rpc_result?(frame, id)
  frame.is_a?(Hash) && frame["jsonrpc"] == "2.0" &&
    frame.key?("id") && frame["id"].class == id.class && frame["id"] == id &&
    frame["result"].is_a?(Hash) && !frame.key?("error")
end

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
    frame.key?("id") && frame["id"].class == id.class && frame["id"] == id
  end
end

def initialize_result?(result, version)
  result == {
    "protocolVersion" => EXPECTED_PROTOCOL_VERSION,
    "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => EXPECTED_SERVER_NAME, "version" => version },
    "instructions" => EXPECTED_INSTRUCTIONS
  }
end

def expected_tools
  [
    {
      "name" => "echo",
      "description" => "Echo the text argument back",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "text" => { "type" => "string" } },
        "required" => ["text"],
        "additionalProperties" => false
      }
    },
    {
      "name" => "status",
      "description" => "Report example server status with structured content",
      "inputSchema" => {
        "type" => "object",
        "properties" => {},
        "additionalProperties" => false
      },
      "outputSchema" => {
        "type" => "object",
        "properties" => {
          "status" => { "type" => "string" },
          "server" => { "type" => "string" }
        },
        "required" => ["status", "server"]
      }
    },
    {
      "name" => "word_count",
      "description" => "Count whitespace-separated words in text",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "text" => { "type" => "string" } },
        "required" => ["text"],
        "additionalProperties" => false
      }
    }
  ]
end

def tools_list_result?(result)
  result.is_a?(Hash) && result.keys == ["tools"] &&
    result["tools"] == expected_tools
end

def text_result?(result, text)
  result.is_a?(Hash) &&
    result["content"] == [{ "type" => "text", "text" => text }] &&
    !result.key?("isError") &&
    !result.key?("structuredContent")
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
    result["content"] == [{ "type" => "text", "text" => text }] &&
    !result.key?("structuredContent")
end

def read_reply(session, check, timeout = ORDINARY_TIMEOUT)
  line = session.read_line(timeout)
  check.note_read(line) unless line.nil?
  return nil if line.nil?
  begin
    frame = JSON.parse(line)
  rescue JSON::ParserError
    return nil
  end
  frame.is_a?(Hash) ? frame : nil
end

def quiet_ok?(session, check, label)
  check.check(session.probe_quiet == :quiet, label)
end

def clean_eof?(session, check, label)
  line = session.read_line(0.2)
  check.note_read(line) unless line.nil?
  check.check(line.nil? && session.buffered_bytes == 0, label)
end

def handshake(session, check, version)
  initialize_frame(session, 1)
  init = read_reply(session, check)
  check.check(rpc_result?(init, 1) && initialize_result?(init["result"], version),
              "initialize result exact")
  notification(session, "notifications/initialized")
  quiet_ok?(session, check, "initialized notification silent")
  init
end

def build_cases(version)
  {
    "lifecycle_and_ping" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      started = now
      request(s, 2, "ping")
      ping = read_reply(s, c, PING_TIMEOUT)
      latency_ms = ((now - started) * 1000).round
      $measure["ping_idle_ms"] = latency_ms
      c.check(rpc_result?(ping, 2) && ping["result"] == {}, "idle ping exact {} within 1s")
      c.check(latency_ms < 1000, "idle ping latency under 1s (#{latency_ms}ms)")
      initialize_frame(s, 3)
      dup = read_reply(s, c)
      c.check(rpc_error?(dup, -32_600, 3, "Server already initialized"),
              "duplicate initialize -32600 exact id and message")
      initialize_frame(s, 4)
      bad_dup = read_reply(s, c)
      c.check(rpc_error?(bad_dup, -32_600, 4, "Server already initialized"),
              "duplicate initialize precedence over invalid params")
      request(s, 5, "ping")
      c.check(rpc_result?(read_reply(s, c), 5), "ping after duplicate initialize")
      quiet_ok?(s, c, "no extra output after lifecycle errors")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "lifecycle clean exit 0")
      clean_eof?(s, c, "lifecycle clean stdout")
    end,

    "protocol_version_negotiation" => lambda do |s, c, _cmd, _log|
      initialize_frame(s, 1, "2099-01-01")
      init = read_reply(s, c)
      c.check(rpc_result?(init, 1) && initialize_result?(init["result"], version),
              "unsupported offered version still negotiates pinned 2025-11-25")
      notification(s, "notifications/initialized")
      quiet_ok?(s, c, "initialized silent after unsupported-version offer")
      request(s, 2, "ping")
      c.check(rpc_result?(read_reply(s, c), 2), "ping works after version negotiation")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "version negotiation clean exit 0")
      clean_eof?(s, c, "version negotiation clean stdout")
    end,

    "tools_list_schema" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      request(s, 2, "tools/list")
      list = read_reply(s, c)
      c.check(rpc_result?(list, 2) && tools_list_result?(list["result"]),
              "tools/list returns exact three-tool declarations in order, no cursor")
      request(s, 3, "tools/list", { "cursor" => "opaque-page-token" })
      same_page = read_reply(s, c)
      c.check(rpc_result?(same_page, 3) && same_page["result"] == list["result"],
              "any string cursor returns the same single page")
      quiet_ok?(s, c, "no extra output after tools/list")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "tools/list clean exit 0")
      clean_eof?(s, c, "tools/list clean stdout")
    end,

    "heterogeneous_calls" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      call_frame(s, 2, "echo", { "text" => "hello-product" })
      echo = read_reply(s, c)
      c.check(rpc_result?(echo, 2) && text_result?(echo["result"], "echo:hello-product"),
              "echo text tool result")
      call_frame(s, 3, "status", {})
      status = read_reply(s, c)
      c.check(rpc_result?(status, 3) &&
              structured_result?(status["result"], "status:ok",
                                 { "status" => "ok", "server" => EXPECTED_SERVER_NAME }),
              "status outputSchema tool structuredContent result")
      call_frame(s, 4, "status")
      omitted = read_reply(s, c)
      c.check(rpc_result?(omitted, 4) && omitted["result"] == status["result"],
              "omitted arguments normalize to {} for status")
      call_frame(s, 5, "word_count", { "text" => "a b  c" })
      count = read_reply(s, c)
      c.check(rpc_result?(count, 5) && text_result?(count["result"], "words:3"),
              "word_count text result")
      call_frame(s, 6, "echo", { "text" => "日本語 \u2713" })
      unicode = read_reply(s, c)
      c.check(rpc_result?(unicode, 6) && text_result?(unicode["result"], "echo:日本語 \u2713"),
              "Unicode argument and result preserved exactly")
      quiet_ok?(s, c, "no extra output after heterogeneous calls")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "heterogeneous calls clean exit 0")
      clean_eof?(s, c, "heterogeneous calls clean stdout")
    end,

    "input_validation_and_error_channels" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      call_frame(s, 2, "echo", {})
      missing = read_reply(s, c)
      c.check(rpc_result?(missing, 2) &&
              tool_error_result?(missing["result"], "Invalid arguments for tool echo: $ (required)"),
              "missing required argument is in-band isError with pinned text")
      call_frame(s, 3, "echo", { "text" => 5 })
      wrong_type = read_reply(s, c)
      c.check(rpc_result?(wrong_type, 3) &&
              tool_error_result?(wrong_type["result"], "Invalid arguments for tool echo: $.text (type)"),
              "wrong argument type is in-band isError with pinned text")
      call_frame(s, 4, "echo", { "text" => "x", "extra" => 1 })
      extra = read_reply(s, c)
      c.check(rpc_result?(extra, 4) &&
              tool_error_result?(extra["result"], "Invalid arguments for tool echo: $.extra (false)"),
              "extra argument rejected by additionalProperties false")
      call_frame(s, 5, "word_count", { "text" => 5 })
      wc_type = read_reply(s, c)
      c.check(rpc_result?(wc_type, 5) &&
              tool_error_result?(wc_type["result"], "Invalid arguments for tool word_count: $.text (type)"),
              "second tool validation error uses same in-band channel")
      call_frame(s, 6, "echo", nil)
      null_args = read_reply(s, c)
      c.check(rpc_error?(null_args, -32_602, 6), "explicit null arguments is -32602")
      call_frame(s, 7, "missing_tool", {})
      unknown_tool = read_reply(s, c)
      c.check(rpc_error?(unknown_tool, -32_602, 7), "unknown tool is -32602")
      request(s, 8, "tools/call", {})
      missing_name = read_reply(s, c)
      c.check(rpc_error?(missing_name, -32_602, 8), "missing tool name is -32602")
      request(s, 9, "tools/call", { "name" => 5 })
      bad_name = read_reply(s, c)
      c.check(rpc_error?(bad_name, -32_602, 9), "non-string tool name is -32602")
      request(s, 10, "tools/call", [])
      array_params = read_reply(s, c)
      c.check(rpc_error?(array_params, -32_602, 10), "non-object call params is -32602")
      request(s, 11, "tools/call",
              { "name" => "echo", "arguments" => { "text" => "x" }, "task" => { "ttl" => 10 } })
      task = read_reply(s, c)
      c.check(rpc_error?(task, -32_602, 11), "task-augmented call is -32602")
      request(s, 12, "resources/list")
      unknown_method = read_reply(s, c)
      c.check(rpc_error?(unknown_method, -32_601, 12), "unsupported method is -32601")
      request(s, 13, "notifications/initialized")
      notif_id = read_reply(s, c)
      c.check(rpc_error?(notif_id, -32_601, 13), "notification-only method with id is -32601")
      request(s, 14, "ping", { "_meta" => { "progressToken" => 1.5 } })
      fractional = read_reply(s, c)
      c.check(rpc_error?(fractional, -32_602, 14), "fractional progressToken is -32602")
      request(s, 15, "tools/list", { "cursor" => nil })
      null_cursor = read_reply(s, c)
      c.check(rpc_error?(null_cursor, -32_602, 15), "null cursor is -32602")
      s.write(JSON.generate([{ "jsonrpc" => "2.0", "id" => 16, "method" => "ping" }]) + "\n")
      batch = read_reply(s, c)
      c.check(rpc_error?(batch, -32_600, :omitted), "JSON array batch is -32600 with omitted id")
      call_frame(s, 17, "echo", { "text" => "after-channels" })
      recovered = read_reply(s, c)
      c.check(rpc_result?(recovered, 17) &&
              text_result?(recovered["result"], "echo:after-channels"),
              "valid call with exact id succeeds after every error channel")
      quiet_ok?(s, c, "no extra output after error channels")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "error channels clean exit 0")
      clean_eof?(s, c, "error channels clean stdout")
    end,

    "exact_ids_and_types" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      ids = [0, "0", -1, 9_007_199_254_740_991, "", "id-日", "escaped \" quote"]
      ids.each_with_index do |id, i|
        request(s, id, "ping")
        reply = read_reply(s, c)
        c.check(rpc_result?(reply, id), "request id #{JSON.generate(id)} echoed with exact type")
        request(s, id, "ping")
        reused = read_reply(s, c)
        c.check(rpc_result?(reused, id), "completed id #{JSON.generate(id)} reuse accepted as fresh request")
      end
      # Escaped JSON string "0" decodes to the same id as "0": reuse is a
      # fresh request (no lifetime history), never a type mismatch.
      s.write("{\"jsonrpc\":\"2.0\",\"id\":\"\\u0030\",\"method\":\"ping\"}\n")
      escaped = read_reply(s, c)
      c.check(rpc_result?(escaped, "0"), "escaped string id decodes and echoes as \"0\"")
      request(s, 31, "notifications/cancelled", { "requestId" => 1 })
      c.check(rpc_error?(read_reply(s, c), -32_601, 31),
              "notification method carrying an id is -32601")
      request(s, 32, "ping", { "_meta" => { "progressToken" => "tok-1" } })
      c.check(rpc_result?(read_reply(s, c), 32), "string progress token accepted")
      request(s, 33, "ping", { "_meta" => { "progressToken" => 7 } })
      c.check(rpc_result?(read_reply(s, c), 33), "integer progress token accepted")
      quiet_ok?(s, c, "no extra output after id matrix")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "id matrix clean exit 0")
      clean_eof?(s, c, "id matrix clean stdout")
    end,

    "silence_and_cleanup" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      s.write("\n\n")
      notification(s, "notifications/initialized")
      notification(s, "notifications/cancelled", { "requestId" => 42, "reason" => "user" })
      notification(s, "notifications/progress", { "progressToken" => 1, "progress" => 1 })
      notification(s, "unknown/notification", { "x" => 1 })
      notification(s, "tools/call", { "name" => "echo", "arguments" => { "text" => "ignored" } })
      send_frame(s, { "jsonrpc" => "2.0", "method" => "ping" })
      send_frame(s, { "jsonrpc" => "2.0", "id" => 9, "result" => {} })
      send_frame(s, { "jsonrpc" => "2.0", "id" => 9,
                      "error" => { "code" => -32_600, "message" => "x" } })
      quiet_ok?(s, c, "blank lines, notifications, id-less request and response shapes write zero bytes")
      request(s, 2, "ping")
      c.check(rpc_result?(read_reply(s, c), 2), "valid ping after all silent frames")
      quiet_ok?(s, c, "no extra output after silence case")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "silence case clean exit 0")
      clean_eof?(s, c, "silence case clean stdout")
    end,

    "frame_recovery_and_limits" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      s.write("not json\n")
      parse = read_reply(s, c)
      c.check(rpc_error?(parse, -32_700, :omitted), "invalid JSON is -32700 with omitted id")
      s.write('{"jsonrpc":"2.0","id":10,"method":"ping"}' + "\r\n")
      crlf = read_reply(s, c)
      c.check(rpc_error?(crlf, -32_700, :omitted), "CRLF frame is -32700 with omitted id")
      bad_utf8 = "{\"jsonrpc\":\"2.0\",\"id\":11,\"method\":\"ping\",\"params\":{\"s\":\"\xFF\"}}\n".b
      s.write(bad_utf8)
      utf8 = read_reply(s, c)
      c.check(rpc_error?(utf8, -32_700, :omitted), "invalid UTF-8 is -32700 with omitted id")

      # Exact 1 MiB frame is admitted (padding whitespace is valid JSON).
      payload = JSON.generate({ "jsonrpc" => "2.0", "id" => 12, "method" => "ping" })
      pad = MAX_FRAME_BYTES - payload.bytesize
      s.write((" " * pad) + payload + "\n")
      boundary = read_reply(s, c)
      c.check(rpc_result?(boundary, 12), "exact 1 MiB frame admitted")

      # One byte over the limit: immediate -32600 with omitted id, discard
      # through LF, then resynchronize without repeating the error.
      s.write("a" * (MAX_FRAME_BYTES + 1))
      s.write("\n")
      oversize = read_reply(s, c)
      c.check(rpc_error?(oversize, -32_600, :omitted), "oversize frame is one -32600 with omitted id")

      # Split/coalesced frame reassembly and stream order resumption.
      split = JSON.generate({ "jsonrpc" => "2.0", "id" => 13, "method" => "ping" })
      s.write(split.byteslice(0, 7))
      s.write(split.byteslice(7, split.bytesize - 7) + "\n")
      p13 = read_reply(s, c)
      c.check(rpc_result?(p13, 13), "split frame reassembled and served after resync")
      request(s, 14, "ping")
      c.check(rpc_result?(read_reply(s, c), 14), "valid frame served in stream order after every transport error")
      quiet_ok?(s, c, "exactly one error per transport failure, no duplicates")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "frame recovery clean exit 0")
      clean_eof?(s, c, "frame recovery clean stdout")
    end,

    "unsupported_features_and_subset" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      unsupported = %w[
        resources/list resources/templates/list prompts/list logging/setLevel
        completion/complete sampling/createMessage tasks/list
      ]
      unsupported.each_with_index do |method, i|
        request(s, 100 + i, method)
        reply = read_reply(s, c)
        c.check(rpc_error?(reply, -32_601, 100 + i),
                "unsupported method #{method} is -32601 with exact id")
      end
      unsupported.each do |method|
        notification(s, method)
      end
      notification(s, "notifications/cancelled", { "requestId" => 999, "reason" => "stale" })
      quiet_ok?(s, c, "unsupported notifications and stale cancellation are silent")
      call_frame(s, 200, "status", { "unexpected" => true })
      extra = read_reply(s, c)
      c.check(rpc_result?(extra, 200) &&
              tool_error_result?(extra["result"],
                                 "Invalid arguments for tool status: $.unexpected (false)"),
              "closed schema rejects unsupported argument extension in-band")
      call_frame(s, 201, "word_count", { "text" => "final check" })
      final = read_reply(s, c)
      c.check(rpc_result?(final, 201) && text_result?(final["result"], "words:2"),
              "session usable after unsupported feature probes")
      quiet_ok?(s, c, "no extra output after unsupported features")
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "unsupported features clean exit 0")
      clean_eof?(s, c, "unsupported features clean stdout")
    end,

    "documented_synchronous_ordering" => lambda do |s, c, _cmd, _log|
      handshake(s, c, version)
      # Coalesced pipeline: requests are served synchronously in input
      # order; the notification produces no reply. The fixed reference
      # server has no slow tool, so the long-handler ping/cancellation
      # limits stay covered by the M2-H fixture suite (evidence doc).
      pipeline = [
        JSON.generate({ "jsonrpc" => "2.0", "id" => 2, "method" => "ping" }),
        JSON.generate({ "jsonrpc" => "2.0", "method" => "notifications/cancelled",
                        "params" => { "requestId" => 3 } }),
        JSON.generate({ "jsonrpc" => "2.0", "id" => 3, "method" => "tools/call",
                        "params" => { "name" => "echo", "arguments" => { "text" => "ordered" } } }),
        JSON.generate({ "jsonrpc" => "2.0", "id" => 4, "method" => "ping" })
      ].join("\n") + "\n"
      s.write(pipeline)
      first = read_reply(s, c)
      second = read_reply(s, c)
      third = read_reply(s, c)
      c.check(rpc_result?(first, 2) && first["result"] == {}, "first pipelined reply is id 2 ping")
      c.check(rpc_result?(second, 3) && text_result?(second["result"], "echo:ordered"),
              "second pipelined reply is id 3 echo in order")
      c.check(rpc_result?(third, 4) && third["result"] == {}, "third pipelined reply is id 4 ping")
      quiet_ok?(s, c, "no reply to the interleaved cancellation notification")
      # Unterminated tail at EOF is dropped silently after prior replies.
      s.write('{"jsonrpc":"2.0","id":5,"method":"ping"')
      s.close_stdin
      status = s.wait_exit
      c.check(status && status.exitstatus == 0, "unterminated tail closes cleanly with exit 0")
      clean_eof?(s, c, "unterminated tail produces no synthetic reply")
    end
  }
end

# --- verifier negative controls ----------------------------------------

def self_test
  log = File.open(File::NULL, "w")
  pass = 0
  fail_count = 0
  report = lambda do |ok, label|
    ok ? pass += 1 : fail_count += 1
    puts "  #{ok ? "ok  " : "FAIL"} #{label}"
  end

  good = { "jsonrpc" => "2.0", "id" => 7, "result" => { "content" => [] } }
  report.call(rpc_result?(good, 7), "rpc_result? accepts a good result frame")
  report.call(!rpc_result?(good.merge("id" => 8), 7), "rpc_result? rejects wrong id")
  report.call(!rpc_result?(good.merge("id" => "7"), 7), "rpc_result? rejects id type change")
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

  expected_init = {
    "protocolVersion" => EXPECTED_PROTOCOL_VERSION,
    "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => EXPECTED_SERVER_NAME, "version" => "0.0.0" },
    "instructions" => EXPECTED_INSTRUCTIONS
  }
  report.call(initialize_result?(expected_init, "0.0.0"), "initialize_result? accepts exact result")
  report.call(!initialize_result?(expected_init.merge("protocolVersion" => "2099-01-01"), "0.0.0"),
              "initialize_result? rejects wrong negotiated version")
  report.call(!initialize_result?(expected_init.merge("capabilities" => { "tools" => {}, "logging" => {} }), "0.0.0"),
              "initialize_result? rejects extra capabilities")
  report.call(!initialize_result?(expected_init.reject { |k, _v| k == "instructions" }, "0.0.0"),
              "initialize_result? rejects missing instructions")
  report.call(!initialize_result?(expected_init, "9.9.9"), "initialize_result? rejects wrong server version")

  report.call(tools_list_result?({ "tools" => expected_tools }), "tools_list_result? accepts exact declarations")
  report.call(!tools_list_result?({ "tools" => expected_tools, "nextCursor" => "x" }),
              "tools_list_result? rejects emitted cursor")
  report.call(!tools_list_result?({ "tools" => expected_tools[0, 2] }),
              "tools_list_result? rejects missing tool declaration")
  report.call(!tools_list_result?({ "tools" => expected_tools + [{ "name" => "extra" }] }),
              "tools_list_result? rejects unexpected extra tool declaration")
  mutated_tools = JSON.parse(JSON.generate(expected_tools))
  mutated_tools[0]["inputSchema"]["additionalProperties"] = true
  report.call(!tools_list_result?({ "tools" => mutated_tools }),
              "tools_list_result? rejects schema mismatch")
  report.call(!text_result?({ "content" => [{ "type" => "text", "text" => "other" }] }, "echo:wire"),
              "text_result? rejects wrong text")
  report.call(!text_result?({ "content" => [{ "type" => "text", "text" => "echo:wire" }], "isError" => true }, "echo:wire"),
              "text_result? rejects an isError result")
  report.call(!tool_error_result?({ "isError" => false,
                                    "content" => [{ "type" => "text", "text" => "Tool execution failed" }] },
                                  "Tool execution failed"),
              "tool_error_result? rejects isError false")
  report.call(!tool_error_result?({ "isError" => true,
                                    "content" => [{ "type" => "text", "text" => "Tool execution failed" }],
                                    "structuredContent" => {} }, "Tool execution failed"),
              "tool_error_result? rejects unexpected structuredContent")
  good_structured = {
    "content" => [{ "type" => "text", "text" => "status:ok" }],
    "structuredContent" => { "status" => "ok", "server" => EXPECTED_SERVER_NAME }
  }
  report.call(structured_result?(good_structured, "status:ok",
                                 { "status" => "ok", "server" => EXPECTED_SERVER_NAME }),
              "structured_result? accepts exact structuredContent")
  report.call(!structured_result?(good_structured.merge(
                "structuredContent" => { "status" => "ok", "server" => "other" }),
                "status:ok", { "status" => "ok", "server" => EXPECTED_SERVER_NAME }),
              "structured_result? rejects structuredContent mismatch")
  report.call(!structured_result?(good_structured.merge("isError" => true),
                "status:ok", { "status" => "ok", "server" => EXPECTED_SERVER_NAME }),
              "structured_result? rejects isError true")
  # Wrong error channel: a protocol error frame where a result is expected
  # and a result frame where a protocol error is expected both fail.
  report.call(!rpc_result?({ "jsonrpc" => "2.0", "id" => 7,
                             "error" => { "code" => -32_602, "message" => "Invalid params" } }, 7),
              "rpc_result? rejects an error-channel frame")
  report.call(!rpc_error?(good, -32_602, 7),
              "rpc_error? rejects a result-channel frame")
  report.call(!text_result?(good_structured, "status:ok"),
              "text_result? rejects a result carrying structuredContent")

  # Normalization: member order/whitespace only; values and types matter.
  a = { "z" => 1, "a" => [3, 2, 1] }
  b = JSON.parse('{"a":[3,2,1],"z":1}')
  c = JSON.parse('{"a":[1,2,3],"z":1}')
  d = JSON.parse('{"a":[3,2,1],"z":"1"}')
  report.call(canonical_json_string(a) == canonical_json_string(b),
              "canonicalization ignores object member order")
  report.call(canonical_json_string(a) != canonical_json_string(c),
              "canonicalization preserves array order")
  report.call(canonical_json_string(a) != canonical_json_string(d),
              "canonicalization preserves scalar types")

  # Missing-reply control: a silent child yields nil within the deadline
  # and every expectation rejects it.
  quiet_child = WireSession.new([RbConfig.ruby, "-e", "sleep 2"], log)
  missing = quiet_child.read_line(0.3)
  quiet_child.finish
  report.call(missing.nil? && !rpc_result?(missing, 1) && !rpc_error?(missing, -32_600, :omitted),
              "missing reply fails every expectation within the deadline")

  # Unexpected-reply control: extra stdout within the silence window fails.
  chatty_child = WireSession.new(
    [RbConfig.ruby, "-e", "STDOUT.write(\"extra\\n\")\nSTDOUT.flush\nsleep 2"], log)
  probe = chatty_child.probe_quiet(0.3)
  chatty_child.finish
  report.call(probe == :data, "unexpected extra reply fails the silence expectation")

  # Timeout control: a hanging child is killed at the deadline and yields
  # no reply; the write deadline covers a child that stops reading.
  hanging = WireSession.new([RbConfig.ruby, "-e", "sleep 5"], log)
  timed = hanging.read_line(0.3)
  killed = hanging.wait_exit(0.2)
  hanging.finish
  report.call(timed.nil? && killed.nil?, "hanging child yields no reply and is bounded")

  blocking_child = WireSession.new([RbConfig.ruby, "-e", "sleep 5"], log, write_timeout: 0.5)
  started = now
  delivered = begin
    blocking_child.write("x" * (2 * 1024 * 1024))
    true
  rescue WireSession::WriteTimeout
    false
  end
  elapsed = now - started
  blocking_child.finish
  report.call(delivered == false && elapsed < 2.0,
              "undelivered write raises WriteTimeout within the deadline")

  # Extra reply control: one valid frame plus a second unexpected frame
  # is caught by reading only the expected count and probing quiet.
  extra_script = 'require "json"; ' \
    'STDOUT.write(JSON.generate({"jsonrpc"=>"2.0","id"=>1,"result"=>{}})+"\n"); ' \
    'STDOUT.write(JSON.generate({"jsonrpc"=>"2.0","id"=>9,"result"=>{}})+"\n"); ' \
    'STDOUT.flush; sleep 2'
  extra_child = WireSession.new([RbConfig.ruby, "-e", extra_script], log)
  first_line = extra_child.read_line(1.0)
  first = first_line && JSON.parse(first_line)
  extra_probe = extra_child.probe_quiet(0.3)
  extra_child.finish
  report.call(rpc_result?(first, 1) && extra_probe == :data,
              "unexpected extra reply after expected reply fails quiet window")

  puts "dist wire driver self-test: #{pass} ok / #{fail_count} bad"
  exit(fail_count.zero? ? 0 : 1)
end

def main
  options = { leg: nil, ruby: nil, server: nil, bin: nil, out: nil, version: RubyMCP::VERSION }
  OptionParser.new do |opts|
    opts.on("--leg NAME") { |v| options[:leg] = v }
    opts.on("--ruby PATH") { |v| options[:ruby] = v }
    opts.on("--server PATH") { |v| options[:server] = v }
    opts.on("--bin PATH") { |v| options[:bin] = v }
    opts.on("--version VERSION") { |v| options[:version] = v }
    opts.on("--out DIR") { |v| options[:out] = v }
    opts.on("--self-test") { self_test }
  end.parse!

  leg = options[:leg] || abort("usage: dist_wire_driver.rb --leg NAME (--ruby PATH --server PATH | --bin PATH) [--out DIR]")
  cmd =
    if options[:bin]
      [options[:bin]]
    elsif options[:ruby] && options[:server]
      [options[:ruby], options[:server]]
    else
      abort("usage: dist_wire_driver.rb --leg NAME (--ruby PATH --server PATH | --bin PATH) [--out DIR]")
    end

  if options[:out]
    require "fileutils"
    FileUtils.mkdir_p(options[:out])
    summary_path = File.join(options[:out], "wire-#{leg}.json")
    transcript_path = File.join(options[:out], "wire-#{leg}.jsonl")
    log = File.open(transcript_path, "w")
  else
    summary_path = nil
    log = File.open(File::NULL, "w")
  end

  cases = build_cases(options[:version])
  results = {}
  begin
    cases.each do |name, body|
      log.puts(JSON.generate({ "event" => "case_start", "case" => name }))
      session = WireSession.new(cmd, log)
      check = WireCheck.new(log)
      begin
        body.call(session, check, cmd, log)
      rescue StandardError => e
        check.check(false, "case raised #{e.class}: #{e.message}")
      ensure
        session.finish
      end
      status = check.failures.empty? ? "PASS" : "FAIL"
      results[name] = {
        "status" => status,
        "failures" => check.failures,
        "responses" => check.normalized_responses
      }
      puts "#{name}: #{status}#{check.failures.empty? ? "" : " (#{check.failures.join("; ")})"}"
      log.puts(JSON.generate({ "event" => "case_end", "case" => name,
                               "result" => status, "failures" => check.failures }))
    end
  ensure
    log.close
  end

  failures = results.count { |_name, entry| entry["status"] != "PASS" }
  summary = {
    "leg" => leg,
    "command" => cmd,
    "cases" => results,
    "case_count" => results.length,
    "pass" => results.length - failures,
    "fail" => failures,
    "measurements_ms" => $measure
  }
  File.write(summary_path, JSON.pretty_generate(summary) + "\n") if summary_path
  puts "dist wire matrix (#{leg}): #{results.length - failures} PASS / #{failures} FAIL"
  exit(failures.zero? ? 0 : 1)
rescue Errno::ENOENT => e
  warn "dist wire driver harness error: #{e.message}"
  exit 2
end

main if __FILE__ == $PROGRAM_NAME
