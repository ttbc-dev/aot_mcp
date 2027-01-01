# frozen_string_literal: true

# Product contract test for issue #119 (v0.2.0-H): the opt-in MCP
# 2025-11-25 logging utility per ADR 0012. Covers capability on/off,
# logging/setLevel admission/validation before and after initialize,
# per-connection level state/reset, RFC 5424 filtering boundaries,
# exact notifications/message shape and ordering, invalid/oversize data,
# fatal writer behavior, handler errors, stdout purity and recovery.
# Plain-Ruby assertions; runs on CRuby and compiles/runs under pinned
# Spinel.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Server = AotMCP::Server
Registry = AotMCP::ToolRegistry
Dispatch = AotMCP::ToolDispatch
Envelope = AotMCP::Protocol::Envelope
Payload = AotMCP::Protocol::Payload
Stdio = AotMCP::Transport::Stdio
MAX_OUTPUT_BYTES = Stdio::MAX_OUTPUT_BYTES

SERVER_INFO = { "name" => "logging-test", "version" => "0.1.0" }.freeze

class LoggingMemoryInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @bytes.force_encoding(Encoding::BINARY)
    @offset = 0
  end

  def readpartial(max_bytes)
    if @offset >= @bytes.bytesize
      raise EOFError, "end of input"
    end
    remaining = @bytes.bytesize - @offset
    size = remaining < max_bytes ? remaining : max_bytes
    chunk = @bytes.slice(@offset, size)
    @offset += size
    chunk
  end
end

class LoggingMemoryOutput
  attr_reader :writes, :write_attempts, :flushes
  attr_accessor :fail_on_write, :fail_on_flush

  def initialize
    @writes = []
    @write_attempts = 0
    @flushes = 0
    @fail_on_write = nil
    @fail_on_flush = nil
  end

  def write(data)
    @write_attempts += 1
    if @fail_on_write == @write_attempts
      raise IOError, "write failed"
    end
    @writes << String.new(data)
    data.bytesize
  end

  def flush
    @flushes += 1
    if @fail_on_flush == @flushes
      raise IOError, "flush failed"
    end
    nil
  end
end

class LoggingStringSpoof < String
end

class LoggingGateInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @bytes.force_encoding(Encoding::BINARY)
    @offset = 0
    @eof_gate = Queue.new
  end

  def release_eof
    @eof_gate << true
    nil
  end

  def readpartial(max_bytes)
    if @offset >= @bytes.bytesize
      @eof_gate.pop
      raise EOFError, "end of input"
    end
    remaining = @bytes.bytesize - @offset
    size = remaining < max_bytes ? remaining : max_bytes
    chunk = @bytes.slice(@offset, size)
    @offset += size
    chunk
  end
end

class LoggingSignalOutput < LoggingMemoryOutput
  def initialize
    super
    @signal_mutex = Mutex.new
    @signal_cv = ConditionVariable.new
  end

  def write(data)
    @signal_mutex.synchronize do
      result = super
      @signal_cv.broadcast
      result
    end
  end

  def wait_writes(count, timeout = 5.0)
    @signal_mutex.synchronize do
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
      while @writes.length < count
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise "logging output wait timeout (have #{@writes.length}, want #{count})" if remaining <= 0.0
        @signal_cv.wait(@signal_mutex, remaining)
      end
    end
    nil
  end
end

class LoggingStringSpoof < String
end

class LoggingHashSpoof < Hash
end

class LoggingArraySpoof < Array
end

class ScriptedLoggingHandler
  attr_reader :calls, :contexts, :returns, :errors, :rescued,
              :thread_results, :deferred_results

  def initialize
    @calls = 0
    @contexts = []
    @returns = []
    @errors = []
    @rescued = []
    @thread_results = []
    @deferred_results = []
    @deferred_gate = nil
    @deferred_worker = nil
  end

  def call(arguments, context)
    @calls += 1
    @contexts << context
    ops = arguments["ops"]
    if ops.is_a?(Array)
      ops.each { |op| run_op(op, context) }
    end
    mode = arguments["result"]
    if mode == "invalid"
      { "content" => "not-an-array" }
    elsif mode == "raise"
      raise RuntimeError, "SECRET-LOGGING-ERROR-555"
    else
      label = arguments["label"].nil? ? "ok" : arguments["label"]
      { "content" => [{ "type" => "text", "text" => "logged:#{label}" }] }
    end
  end

  def release_deferred
    @deferred_gate << true
    @deferred_worker.join
    nil
  end

  private

  def run_op(op, context)
    name = op["op"]
    if name == "log"
      logger = op.key?("logger") ? op["logger"] : nil
      @returns << context.log(op["level"], op["data"], logger: logger)
    elsif name == "try_log"
      logger = op.key?("logger") ? op["logger"] : nil
      begin
        value = context.log(op["level"], op["data"], logger: logger)
        @returns << value
        @errors << :none
      rescue ArgumentError
        @errors << :argument_error
      end
    elsif name == "emit_all"
      levels = Payload::LOGGING_LEVELS
      i = 0
      while i < levels.length
        @returns << context.log(levels[i], "data:#{levels[i]}")
        i += 1
      end
    elsif name == "try_log_len"
      begin
        value = context.log(op["level"], "x" * op["len"])
        @returns << value
        @errors << :none
      rescue ArgumentError
        @errors << :argument_error
      end
    elsif name == "log_depth" || name == "try_log_depth"
      deep = "leaf"
      i = 0
      while i < op["depth"]
        deep = [deep]
        i += 1
      end
      if name == "try_log_depth"
        begin
          @returns << context.log("info", deep)
        rescue ArgumentError
          @errors << :argument_error
        end
      else
        @returns << context.log("info", deep)
      end
    elsif name == "log_count" || name == "try_log_count"
      data = Array.new(op["count"], nil)
      if name == "try_log_count"
        begin
          @returns << context.log("info", data)
        rescue ArgumentError
          @errors << :argument_error
        end
      else
        @returns << context.log("info", data)
      end
    elsif name == "log_invalid"
      begin
        call_invalid(op, context)
        @errors << :none
      rescue ArgumentError
        @errors << :argument_error
      end
    elsif name == "uncaught_invalid"
      context.log("info", Float::NAN)
    elsif name == "rescue_write"
      begin
        context.log("error", "fatal-rescued")
        @rescued << :none
      rescue Stdio::WriteFailure
        @rescued << :write_failure
      end
    elsif name == "ownership"
      data = { "message" => "owned".dup, "items" => ["one".dup] }
      mutable_logger = "own.logger".dup
      @returns << context.log("warning", data, logger: mutable_logger)
      data["message"].replace("mutated")
      data["items"][0].replace("mutated")
      mutable_logger.replace("mutated")
    elsif name == "threaded"
      gate = Queue.new
      worker = Thread.new do
        gate.pop
        @thread_results << context.log("warning", "worker-data", logger: "thread.log")
      end
      gate << true
      worker.join
      @thread_results << context.log("error", "main-data", logger: "main.log")
    elsif name == "deferred"
      gate = Queue.new
      @deferred_gate = gate
      @deferred_worker = Thread.new do
        gate.pop
        @deferred_results << context.log("emergency", "late-data")
      end
    end
  end

  def call_invalid(op, context)
    kind = op["kind"]
    if kind == "level_unknown"
      context.log("fatal", "x")
    elsif kind == "level_int"
      context.log(1, "x")
    elsif kind == "level_spoof"
      context.log(LoggingStringSpoof.new("info"), "x")
    elsif kind == "logger_int"
      context.log("info", "x", logger: 1)
    elsif kind == "logger_spoof"
      context.log("info", "x", logger: LoggingStringSpoof.new("x"))
    elsif kind == "data_nan"
      context.log("info", Float::NAN)
    elsif kind == "data_inf"
      context.log("info", Float::INFINITY)
    elsif kind == "data_symbol"
      context.log("info", :sym)
    elsif kind == "data_string_spoof"
      context.log("info", LoggingStringSpoof.new("x"))
    elsif kind == "data_hash_spoof"
      context.log("info", LoggingHashSpoof.new)
    elsif kind == "data_array_spoof"
      context.log("info", LoggingArraySpoof.new)
    elsif kind == "data_cycle"
      cycle = []
      cycle << cycle
      context.log("info", cycle)
    elsif kind == "data_depth"
      deep = "leaf"
      i = 0
      while i < 101
        deep = [deep]
        i += 1
      end
      context.log("info", deep)
    else
      raise RuntimeError, "unknown invalid kind"
    end
  end
end

def logging_metadata(name = "logs")
  {
    "name" => name,
    "description" => "Scripted logging test tool",
    "inputSchema" => { "type" => "object" }
  }.freeze
end

def l_frame(hash)
  JSON.generate(hash) + "\n"
end

def l_request(id, method, params = :absent)
  frame = { "jsonrpc" => "2.0", "id" => id, "method" => method }
  frame["params"] = params unless params == :absent
  l_frame(frame)
end

def l_notification(method, params = :absent)
  frame = { "jsonrpc" => "2.0", "method" => method }
  frame["params"] = params unless params == :absent
  l_frame(frame)
end

def l_init(id = 1)
  l_request(id, "initialize", {
    "protocolVersion" => "2025-11-25",
    "capabilities" => {},
    "clientInfo" => { "name" => "logging-test", "version" => "1.0" }
  })
end

def l_set_level(id, params)
  l_request(id, "logging/setLevel", params)
end

def l_set_level_value(id, level)
  l_set_level(id, { "level" => level })
end

def l_call(id, arguments = {})
  l_request(id, "tools/call", { "name" => "logs", "arguments" => arguments })
end

def l_serve(server, input)
  output = LoggingMemoryOutput.new
  status = server.serve_stdio(input: LoggingMemoryInput.new(input), output: output)
  [status, output]
end

def l_clean_output!(output, label)
  i = 0
  while i < output.writes.length
    write = output.writes[i]
    assert(write.bytesize > 1, "#{label}: write #{i} nonempty")
    assert_equal("\n", write.slice(write.bytesize - 1, 1), "#{label}: write #{i} LF")
    assert_equal(write.bytesize - 1, write.index("\n"), "#{label}: write #{i} one LF")
    i += 1
  end
end

def l_decoded(output, label)
  l_clean_output!(output, label)
  out = []
  i = 0
  while i < output.writes.length
    out << JSON.parse(output.writes[i])
    i += 1
  end
  out
end

def l_result(reply, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(id, reply["id"], "#{label}: exact id")
  assert_equal(false, reply.key?("error"), "#{label}: no error")
  assert_equal(true, reply.key?("result"), "#{label}: result")
  reply["result"]
end

def l_error(reply, code, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(code, reply["error"]["code"], "#{label}: error code")
  assert_equal(false, reply.key?("result"), "#{label}: no result member")
  assert_equal(false, reply["error"].key?("data"), "#{label}: no error data")
  assert_equal(id, reply["id"], "#{label}: exact id")
  reply["error"]
end

def l_parse_notification(line, label)
  parsed = JSON.parse(line)
  assert_equal("2.0", parsed["jsonrpc"], "#{label}: notification jsonrpc")
  assert_equal(false, parsed.key?("id"), "#{label}: notification has no id")
  assert_equal("notifications/message", parsed["method"], "#{label}: message method")
  parsed
end

def l_server(handler, logging: true, execution: :sync, handler_deadline: nil)
  server = Server.new(
    server_info: SERVER_INFO, logging: logging,
    execution: execution, handler_deadline: handler_deadline
  )
  server.register(logging_metadata, handler)
  server.seal
  server
end

# --- Server option validation and capability on/off -------------------

assert_raises(ArgumentError, "Server logging string rejected eagerly") do
  Server.new(server_info: SERVER_INFO, logging: "yes")
end
assert_raises(ArgumentError, "Server logging nil rejected eagerly") do
  Server.new(server_info: SERVER_INFO, logging: nil)
end
assert_raises(ArgumentError, "Server logging integer rejected eagerly") do
  Server.new(server_info: SERVER_INFO, logging: 1)
end

disabled_handler = ScriptedLoggingHandler.new
disabled_server = l_server(disabled_handler, logging: false)
disabled_input =
  l_set_level_value("fresh-disabled", "debug") +
  l_init(1) +
  l_set_level_value("accepted-disabled", "debug") +
  l_notification("notifications/initialized") +
  l_set_level_value(0, "error") +
  l_call(2, { "ops" => [
    { "op" => "log", "level" => "emergency", "data" => "never" },
    { "op" => "log_invalid", "kind" => "data_nan" }
  ], "label" => "disabled" }) +
  l_request(3, "ping")

status, output = l_serve(disabled_server, disabled_input)
assert_equal(0, status, "disabled logging session EOF status")
l_clean_output!(output, "disabled logging")
disabled_replies = l_decoded(output, "disabled logging")
assert_equal(6, disabled_replies.length,
             "disabled logging writes only replies (no log notifications)")
assert_equal(-32_601, l_error(disabled_replies[0], -32_601, "fresh-disabled",
                              "disabled setLevel fresh")["code"],
             "disabled setLevel in fresh is -32601")
disabled_init = l_result(disabled_replies[1], 1, "disabled initialize")
assert_equal({ "tools" => {} }, disabled_init["capabilities"],
             "default capabilities exactly tools")
assert_equal(false, disabled_init["capabilities"].key?("logging"),
             "no logging capability when disabled")
assert_equal(-32_601, l_error(disabled_replies[2], -32_601, "accepted-disabled",
                              "disabled setLevel accepted")["code"],
             "disabled setLevel in initialize_accepted is -32601")
assert_equal(-32_601, l_error(disabled_replies[3], -32_601, 0,
                              "disabled setLevel ready")["code"],
             "disabled setLevel in ready is -32601 exact zero id")
assert_equal("logged:disabled",
             l_result(disabled_replies[4], 2, "disabled call result")["content"][0]["text"],
             "disabled handler call still succeeds")
assert_equal({}, l_result(disabled_replies[5], 3, "disabled ping result"),
             "disabled ping after call")
assert_equal(1, disabled_handler.calls, "disabled handler invoked once")
assert_equal([false], disabled_handler.returns, "valid log while disabled returns false")
assert_equal([:argument_error], disabled_handler.errors,
             "invalid log still raises even when logging disabled")

enabled_cap_handler = ScriptedLoggingHandler.new
enabled_cap_server = l_server(enabled_cap_handler, logging: true)
status, output = l_serve(enabled_cap_server, l_init(1) + l_notification("notifications/initialized") + l_request(2, "ping"))
assert_equal(0, status, "enabled capability session EOF status")
cap_replies = l_decoded(output, "enabled capability")
cap_init = l_result(cap_replies[0], 1, "enabled initialize")
assert_equal({ "tools" => {}, "logging" => {} }, cap_init["capabilities"],
             "enabled capabilities exact tools and logging")
assert_equal(["tools", "logging"], cap_init["capabilities"].keys,
             "capabilities canonical order tools then logging")
assert(output.writes[0].include?('"capabilities":{"tools":{},"logging":{}}'),
       "initialize wire emits exact capability map order")

# --- setLevel before/after initialize and all 8 levels accepted -------

levels = Payload::LOGGING_LEVELS
state_handler = ScriptedLoggingHandler.new
state_server = l_server(state_handler, logging: true)
state_input =
  l_set_level_value("fresh-level", "debug") +
  l_init(1) +
  l_call(2, { "ops" => [{ "op" => "log", "level" => "debug", "data" => "fresh-debug" }],
              "label" => "fresh" }) +
  l_set_level_value("accepted-level", "warning") +
  l_notification("notifications/initialized") +
  l_set_level_value("ready-level", "error") +
  l_call(3, { "ops" => [
    { "op" => "log", "level" => "warning", "data" => "suppressed" },
    { "op" => "log", "level" => "error", "data" => "shown" }
  ], "label" => "ready" })

status, output = l_serve(state_server, state_input)
assert_equal(0, status, "setLevel lifecycle states session EOF status")
l_clean_output!(output, "setLevel states")
state_lines = output.writes
# Sequence: fresh-level result(0), init(1), fresh debug log(2), fresh call reply(3),
# accepted-level result(4), ready-level result(5), error log(6), ready call reply(7)
assert_equal(8, state_lines.length, "setLevel state ordering write count")
assert_equal({}, l_result(JSON.parse(state_lines[0]), "fresh-level", "fresh setLevel") ,
             "fresh setLevel result empty object")
assert(state_lines[2].include?('"level":"debug"') && state_lines[2].include?('"data":"fresh-debug"'),
       "setLevel debug before initialize affects subsequent request")
assert_equal("logged:fresh", l_result(JSON.parse(state_lines[3]), 2, "fresh call")["content"][0]["text"],
             "fresh call after setLevel")
assert_equal({}, l_result(JSON.parse(state_lines[4]), "accepted-level", "accepted setLevel"),
             "initialize_accepted setLevel result empty object")
assert_equal({}, l_result(JSON.parse(state_lines[5]), "ready-level", "ready setLevel"),
             "ready setLevel result empty object")
assert_equal("error", l_parse_notification(state_lines[6], "ready error log")["params"]["level"],
             "ready setLevel error threshold applies")
assert_equal(["error", "shown"],
             [l_parse_notification(state_lines[6], "ready error log")["params"]["level"],
              l_parse_notification(state_lines[6], "ready error log")["params"]["data"]],
             "warning suppressed, error emitted at error threshold")
assert_equal("logged:ready", l_result(JSON.parse(state_lines[7]), 3, "ready call")["content"][0]["text"],
             "ready call after setLevel")

all_levels_handler = ScriptedLoggingHandler.new
all_levels_server = l_server(all_levels_handler, logging: true)
all_levels_input = l_init(1)
i = 0
while i < levels.length
  all_levels_input += l_set_level_value(10 + i, levels[i])
  i += 1
end
all_levels_input += l_call(2, { "ops" => [], "label" => "levels" })
status, output = l_serve(all_levels_server, all_levels_input)
assert_equal(0, status, "all levels session EOF status")
l_clean_output!(output, "all levels")
all_level_lines = l_decoded(output, "all levels")
assert_equal(1 + levels.length + 1, all_level_lines.length, "all levels reply count")
i = 0
while i < levels.length
  assert_equal({}, l_result(all_level_lines[1 + i], 10 + i, "setLevel #{levels[i]}"),
               "all 8 levels accepted #{levels[i]}")
  i += 1
end
assert_equal("logged:levels",
             l_result(all_level_lines[levels.length + 1], 2, "levels call")["content"][0]["text"],
             "call after all 8 accepted levels")

# --- invalid setLevel params -32602 exact ID no state change ----------

invalid_handler = ScriptedLoggingHandler.new
invalid_server = l_server(invalid_handler, logging: true)
invalid_cases = [
  ["missing params", :absent, "absent-set"],
  ["null params", nil, 5],
  ["array params", [], "array-params"],
  ["string params", "info", "string-params"],
  ["empty params", {}, 0],
  ["missing level with meta", { "_meta" => {} }, -7],
  ["null level", { "level" => nil }, "null-level"],
  ["integer level", { "level" => 1 }, 1_000_000_000_000],
  ["float level", { "level" => 1.5 }, -9_007_199_254_740_993],
  ["boolean level", { "level" => true }, "bool-level"],
  ["array level", { "level" => [] }, "array-level"],
  ["object level", { "level" => {} }, "object-level"],
  ["unknown level warn", { "level" => "warn" }, "unknown-warn"],
  ["unknown level INFO", { "level" => "INFO" }, "unknown-upper"],
  ["unknown level empty", { "level" => "" }, "unknown-empty"],
  ["extra member", { "level" => "info", "extra" => true }, "extra-member"],
  ["extra member with meta", { "level" => "info", "_meta" => {}, "other" => 1 }, "extra-meta"],
  ["non-object meta", { "level" => "info", "_meta" => [] }, "bad-meta"]
]
invalid_input =
  l_init(1) +
  l_set_level_value(9, "debug")
invalid_cases.each do |entry|
  label = entry[0]
  params = entry[1]
  id = entry[2]
  if params == :absent
    invalid_input += l_request(id, "logging/setLevel")
  else
    invalid_input += l_request(id, "logging/setLevel", params)
  end
end
invalid_input += l_call(2, { "ops" => [
  { "op" => "log", "level" => "debug", "data" => "still-debug" }
], "label" => "after-invalid" })
status, output = l_serve(invalid_server, invalid_input)
assert_equal(0, status, "invalid setLevel session EOF status")
l_clean_output!(output, "invalid setLevel")
lines = output.writes
assert_equal(1 + 1 + invalid_cases.length + 2, lines.length,
             "invalid setLevel writes: init + debug setLevel + errors + log + reply")
invalid_init = l_result(JSON.parse(lines[0]), 1, "invalid matrix init")
assert_equal({ "tools" => {}, "logging" => {} }, invalid_init["capabilities"],
             "invalid matrix init capabilities")
assert_equal({}, l_result(JSON.parse(lines[1]), 9, "debug threshold set"), "debug setLevel result")
idx = 0
while idx < invalid_cases.length
  entry = invalid_cases[idx]
  l_error(JSON.parse(lines[2 + idx]), -32_602, entry[2], "invalid setLevel #{entry[0]}")
  idx += 1
end
log_line = lines[2 + invalid_cases.length]
parsed_log = l_parse_notification(log_line, "log after invalid setLevel")
assert_equal("debug", parsed_log["params"]["level"], "debug level unchanged by invalid setLevel")
assert_equal("still-debug", parsed_log["params"]["data"], "debug log data after invalid setLevel")
last_reply = JSON.parse(lines[3 + invalid_cases.length])
assert_equal("logged:after-invalid",
             l_result(last_reply, 2, "call after invalid setLevel")["content"][0]["text"],
             "call after invalid setLevel replies")
assert_equal(1, invalid_handler.calls, "invalid setLevel never invokes handler")

# --- filtering boundaries for every level -----------------------------

filter_handler = ScriptedLoggingHandler.new
filter_server = l_server(filter_handler, logging: true)
filter_input = l_init(1) +
               l_call(2, { "ops" => [{ "op" => "emit_all" }], "label" => "default" })
filter_input += l_set_level_value(20, "emergency")
filter_input += l_call(21, { "ops" => [{ "op" => "emit_all" }], "label" => "emergency" })
i = 0
while i < levels.length
  filter_input += l_set_level_value(30 + i, levels[i])
  filter_input += l_call(40 + i, { "ops" => [{ "op" => "emit_all" }], "label" => levels[i] })
  i += 1
end
status, output = l_serve(filter_server, filter_input)
assert_equal(0, status, "filtering session EOF status")
l_clean_output!(output, "filtering")
filter_writes = output.writes
cursor = 0
assert_equal({ "tools" => {}, "logging" => {} },
             l_result(JSON.parse(filter_writes[cursor]), 1, "filter init")["capabilities"],
             "filter init capabilities logging")
cursor += 1
# Default threshold info emits info..emergency (7 notifications), then reply.
default_levels = []
while cursor < filter_writes.length
  frame = JSON.parse(filter_writes[cursor])
  if frame.key?("method")
    default_levels << frame["params"]["level"]
    cursor += 1
  else
    assert_equal(2, frame["id"], "default emit_all reply id")
    cursor += 1
    break
  end
end
expected_default = levels[1, 7]
assert_equal(expected_default, default_levels,
             "default info threshold emits info through emergency (7 levels)")
# Emergency threshold: consume its setLevel reply, then emergency only + reply.
assert_equal(20, JSON.parse(filter_writes[cursor])["id"], "emergency setLevel reply id")
assert_equal({}, JSON.parse(filter_writes[cursor])["result"], "emergency setLevel result")
cursor += 1
emergency_levels = []
while cursor < filter_writes.length
  frame = JSON.parse(filter_writes[cursor])
  if frame.key?("method")
    emergency_levels << frame["params"]["level"]
    cursor += 1
  else
    assert_equal(21, frame["id"], "emergency emit_all reply id")
    cursor += 1
    break
  end
end
assert_equal(["emergency"], emergency_levels, "emergency threshold emits only emergency")
# Each threshold level emits itself and all higher severities.
i = 0
while i < levels.length
  threshold = levels[i]
  expected = levels[i, levels.length - i]
  observed = []
  loop do
    frame = JSON.parse(filter_writes[cursor])
    if frame.key?("id")
      assert_equal(30 + i, frame["id"], "threshold setLevel reply id #{threshold}")
      assert_equal({}, frame["result"], "threshold setLevel result #{threshold}")
      cursor += 1
      break
    end
    cursor += 1
  end
  loop do
    frame = JSON.parse(filter_writes[cursor])
    if frame.key?("method")
      observed << frame["params"]["level"]
      cursor += 1
    else
      assert_equal(40 + i, frame["id"], "threshold emit reply id #{threshold}")
      cursor += 1
      break
    end
  end
  assert_equal(expected, observed,
               "filtering boundary threshold #{threshold} emits at or above threshold")
  i += 1
end
assert_equal(filter_writes.length, cursor, "filtering stream fully consumed")
assert_equal(10, filter_handler.calls, "filter handler called default + emergency + 8 thresholds")

# --- exact notification shape, logger/data and ownership --------------

shape_handler = ScriptedLoggingHandler.new
shape_server = l_server(shape_handler, logging: true)
shape_input =
  l_init(1) +
  l_set_level_value(2, "debug") +
  l_call(3, { "ops" => [
    { "op" => "log", "level" => "info",
      "data" => { "z" => 1, "a" => [1, "two", nil, true, false, 1.5] },
      "logger" => "app.logger" },
    { "op" => "log", "level" => "warning", "data" => nil },
    { "op" => "log", "level" => "notice", "data" => "", "logger" => "" },
    { "op" => "log", "level" => "emergency", "data" => {} }
  ], "label" => "shape" }) +
  l_call(4, { "ops" => [{ "op" => "ownership" }], "label" => "ownership" })
status, output = l_serve(shape_server, shape_input)
assert_equal(0, status, "shape session EOF status")
l_clean_output!(output, "shape")
assert_equal(9, output.writes.length,
             "shape writes: init + setLevel + 4 notifications + reply + ownership notification + reply")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"logger\":\"app.logger\",\"data\":{\"z\":1,\"a\":[1,\"two\",null,true,false,1.5]}}}\n",
             output.writes[2], "exact notifications/message member order and JSON data")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"warning\",\"data\":null}}\n",
             output.writes[3], "exact JSON null data and omitted logger")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"notice\",\"logger\":\"\",\"data\":\"\"}}\n",
             output.writes[4], "exact empty string logger and data")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"emergency\",\"data\":{}}}\n",
             output.writes[5], "exact empty object data")
assert_equal("logged:shape",
             l_result(JSON.parse(output.writes[6]), 3, "shape call")["content"][0]["text"],
             "shape call reply follows log notifications")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"warning\",\"logger\":\"own.logger\",\"data\":{\"message\":\"owned\",\"items\":[\"one\"]}}}\n",
             output.writes[7], "mutable handler data/logggers not changed by post-emission mutation")
assert_equal([true, true, true, true, true], shape_handler.returns,
             "all accepted log calls return true")
assert_equal("logged:ownership",
             l_result(JSON.parse(output.writes[8]), 4, "ownership call")["content"][0]["text"],
             "ownership call reply")

# --- invalid and over-bound log data raise before write ---------------

sample_params = Payload.build_logging_message_params(level: "info", data: "")
sample_json = Envelope.reply_json({
  "jsonrpc" => "2.0", "method" => "notifications/message",
  "params" => sample_params.to_h
})
bound_data_len = MAX_OUTPUT_BYTES - sample_json.bytesize
over_data_len = bound_data_len + 1

invalid_log_handler = ScriptedLoggingHandler.new
invalid_log_server = l_server(invalid_log_handler, logging: true)
invalid_ops = %w[
  level_unknown level_int level_spoof logger_int logger_spoof
  data_nan data_inf data_symbol data_string_spoof data_hash_spoof
  data_array_spoof data_cycle data_depth
]
invalid_input = l_init(1) + l_set_level_value(2, "debug") +
                l_call(3, { "ops" => [
                  { "op" => "log", "level" => "info", "data" => "before" }
                ], "label" => "start" })
invalid_ops.each_with_index do |kind, index|
  invalid_input += l_call(100 + index,
                          { "ops" => [{ "op" => "log_invalid", "kind" => kind }],
                            "label" => kind })
end
invalid_input += l_call(4, { "ops" => [
  { "op" => "log", "level" => "info", "data" => "after-invalid" },
  { "op" => "log_invalid", "kind" => "level_unknown" },
  { "op" => "log", "level" => "info", "data" => "after-rescued" }
], "label" => "mid" })
invalid_input += l_call(5, { "ops" => [
  { "op" => "uncaught_invalid" }
], "label" => "uncaught" })
invalid_input += l_call(6, { "ops" => [
  { "op" => "try_log_len", "level" => "info", "len" => over_data_len },
  { "op" => "log", "level" => "info", "data" => "after-over" },
  { "op" => "try_log_len", "level" => "info", "len" => bound_data_len },
  { "op" => "log", "level" => "info", "data" => "after-exact" }
], "label" => "bound" })
status, output = l_serve(invalid_log_server, invalid_input)
assert_equal(0, status, "invalid log data session EOF status")
l_clean_output!(output, "invalid log data")
expected_argument_errors = invalid_ops.length + 1 + 1
argument_errors = 0
none_outcomes = 0
invalid_log_handler.errors.each do |entry|
  argument_errors += 1 if entry == :argument_error
  none_outcomes += 1 if entry == :none
end
assert_equal(expected_argument_errors, argument_errors,
             "all invalid/over-bound log operations raised ArgumentError")
assert_equal(1, none_outcomes, "exact-bound log operation succeeded")
lines = output.writes
assert_equal(25, lines.length, "invalid log stream write count")
index = 0
assert_equal(1, l_result(JSON.parse(lines[index]), 1, "invalid log init")["protocolVersion"] == "2025-11-25" ? 1 : 0,
             "invalid log init present")
index += 1
assert_equal({}, l_result(JSON.parse(lines[index]), 2, "invalid log setLevel"), "invalid log setLevel result")
index += 1
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"before\"}}\n",
             lines[index], "log before invalid operations")
index += 1
assert_equal("logged:start", l_result(JSON.parse(lines[index]), 3, "start call")["content"][0]["text"],
             "start call reply")
index += 1
invalid_ops.each_with_index do |kind, offset|
  reply = JSON.parse(lines[index])
  assert_equal(100 + offset, reply["id"], "invalid op reply id #{kind}")
  assert_equal("logged:#{kind}", reply["result"]["content"][0]["text"],
               "invalid op #{kind} returns normal finite result without notification")
  index += 1
end
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"after-invalid\"}}\n",
             lines[index], "log after rescuing invalid emission")
index += 1
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"after-rescued\"}}\n",
             lines[index], "log after rescued invalid emission continues")
index += 1
assert_equal("logged:mid", l_result(JSON.parse(lines[index]), 4, "mid call")["content"][0]["text"],
             "mid call reply")
index += 1
uncaught_reply = JSON.parse(lines[index])
assert_equal(5, uncaught_reply["id"], "uncaught invalid log reply id")
assert_equal(true, uncaught_reply["result"]["isError"], "uncaught invalid log maps in-band isError")
assert_equal([{ "type" => "text", "text" => "Tool execution failed" }],
             uncaught_reply["result"]["content"], "uncaught invalid log sanitized D-7 text")
assert_equal(false, lines[index].include?("Float"), "exception internals never on wire")
index += 1
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"after-over\"}}\n",
             lines[index], "after over-bound rejection valid log emitted")
index += 1
bound_line = lines[index]
assert_equal(MAX_OUTPUT_BYTES + 1, bound_line.bytesize,
             "exact-bound log notification serialized to max output plus LF")
assert(bound_line.start_with?('{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info","data":"'),
       "exact-bound log prefix canonical")
assert(bound_line.end_with?("\"}}\n"), "exact-bound log suffix")
assert_equal(bound_line.bytesize - 1, bound_line.index("\n"), "exact-bound log one LF")
assert_equal(false, bound_line.include?("\"id\""), "exact-bound log has no id")
index += 1
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"after-exact\"}}\n",
             lines[index], "valid log after exact-bound emission")
index += 1
assert_equal("logged:bound", l_result(JSON.parse(lines[index]), 6, "bound call")["content"][0]["text"],
             "bound call reply after exact-bound log")
index += 1
assert_equal(lines.length, index, "invalid log stream fully consumed")

# --- effective codec depth/value boundaries through Server/Context ---

boundary_handler = ScriptedLoggingHandler.new
boundary_server = l_server(boundary_handler, logging: true)
boundary_input = l_init(1) + l_set_level_value(2, "debug") +
                 l_call(3, { "ops" => [
                   { "op" => "log_depth", "depth" => 98 },
                   { "op" => "try_log_depth", "depth" => 99 },
                   { "op" => "log_count", "count" => 999_993 },
                   { "op" => "try_log_count", "count" => 999_994 }
                 ], "label" => "boundary" })
status, output = l_serve(boundary_server, boundary_input)
assert_equal(0, status, "effective codec boundary session EOF status")
l_clean_output!(output, "effective codec boundary")
assert_equal([true, true], boundary_handler.returns,
             "accepted depth-98 and value-count-boundary log calls return true")
assert_equal([:argument_error, :argument_error], boundary_handler.errors,
             "over-depth-99 and over-value-count log calls raise ArgumentError before write")
assert_equal(5, output.writes.length,
             "boundary writes: init + setLevel + depth-98 log + count-boundary log + reply")
depth_data = "leaf"
i = 0
while i < 98
  depth_data = [depth_data]
  i += 1
end
expected_depth_line = '{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info","data":' + JSON.generate(depth_data) + "}}\n"
assert_equal(expected_depth_line, output.writes[2],
             "depth-98 data with envelope containers fits codec and emits exact notification")
count_line = output.writes[3]
assert(count_line.start_with?('{"jsonrpc":"2.0","method":"notifications/message","params":{"level":"info","data":[null,'),
       "value-count boundary notification prefix")
assert(count_line.end_with?("null]}}\n"), "value-count boundary notification suffix")
assert_equal(count_line.bytesize - 1, count_line.index("\n"), "value-count boundary one LF")
assert_equal(false, count_line.include?('"id"'), "value-count boundary no id")
assert(count_line.bytesize < MAX_OUTPUT_BYTES, "value-count boundary line fits output bound")
assert_equal("logged:boundary",
             l_result(JSON.parse(output.writes[4]), 3, "boundary call")["content"][0]["text"],
             "boundary call reply follows accepted logs")
assert_equal(false, output.writes.join.include?("logging notification cannot be encoded"),
             "accepted boundary data never fails envelope encoding")

# --- ordering, handler error path, inbound notification silence ------

ordering_handler = ScriptedLoggingHandler.new
ordering_server = l_server(ordering_handler, logging: true)
ordering_input =
  l_init(1) +
  l_set_level_value(2, "debug") +
  l_notification("notifications/message", { "level" => "info", "data" => "inbound" }) +
  l_notification("notifications/message", { "level" => "bogus", "data" => [] }) +
  l_call(3, { "ops" => [
    { "op" => "log", "level" => "info", "data" => "first" },
    { "op" => "log", "level" => "warning", "data" => "second", "logger" => "l" }
  ], "result" => "raise" }) +
  l_call(4, { "ops" => [{ "op" => "log", "level" => "error", "data" => "before-bad" }],
              "result" => "invalid" }) +
  l_call(5, { "ops" => [{ "op" => "log", "level" => "info", "data" => "recover" }],
              "label" => "recover" }) +
  l_request("inbound-id", "notifications/message", { "level" => "info", "data" => "x" }) +
  l_request(6, "notifications/progress", { "progressToken" => "p", "progress" => 1 })
status, output = l_serve(ordering_server, ordering_input)
assert_equal(0, status, "ordering session EOF status")
l_clean_output!(output, "ordering")
assert_equal(11, output.writes.length,
             "ordering writes: init + setLevel + 2 logs + raise + log + invalid + log + recovery + 2 id-bearing -32601")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"first\"}}\n",
             output.writes[2], "first log before handler raise")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"warning\",\"logger\":\"l\",\"data\":\"second\"}}\n",
             output.writes[3], "second log before handler raise")
raise_reply = JSON.parse(output.writes[4])
assert_equal(3, raise_reply["id"], "handler raise reply id")
assert_equal(true, raise_reply["result"]["isError"], "handler raise in-band isError")
assert_equal([{ "type" => "text", "text" => "Tool execution failed" }],
             raise_reply["result"]["content"], "handler raise sanitized text")
assert_equal(false, output.writes.join.include?("SECRET-LOGGING-ERROR-555"),
             "handler exception text never reaches wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"error\",\"data\":\"before-bad\"}}\n",
             output.writes[5], "log before invalid handler result")
invalid_reply = JSON.parse(output.writes[6])
assert_equal(4, invalid_reply["id"], "invalid result reply id")
assert_equal(-32_603, invalid_reply["error"]["code"], "invalid handler result -32603")
assert_equal(false, output.writes[6].include?("not-an-array"), "invalid result never serialized")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"recover\"}}\n",
             output.writes[7], "recovery log emitted after failures")
assert_equal("logged:recover",
             l_result(JSON.parse(output.writes[8]), 5, "recovery call")["content"][0]["text"],
             "session recovers after handler raise and invalid result")
assert_equal(3, ordering_handler.calls, "inbound notifications never invoke handler")
l_error(JSON.parse(output.writes[9]), -32_601, "inbound-id",
        "id-bearing notifications/message")
l_error(JSON.parse(output.writes[10]), -32_601, 6,
        "id-bearing notifications/progress")

# --- fatal writer behavior --------------------------------------------

fatal_input = l_init(1) + l_call(2, { "ops" => [
  { "op" => "log", "level" => "info", "data" => "fatal" }
], "label" => "fatal" })

fatal_handler = ScriptedLoggingHandler.new
fatal_server = l_server(fatal_handler, logging: true)
fatal_output = LoggingMemoryOutput.new
fatal_output.fail_on_write = 2
fatal_status = fatal_server.serve_stdio(
  input: LoggingMemoryInput.new(fatal_input), output: fatal_output
)
assert_equal(1, fatal_status, "unrescued log write failure returns status 1")
assert_equal(1, fatal_output.writes.length, "only initialize reply was written")
assert_equal(2, fatal_output.write_attempts, "failed log write not retried")
assert_equal(1, fatal_output.flushes, "no flush after failed log write")
assert_equal(false, fatal_output.writes.join.include?("fatal"),
             "failed log notification not recorded")
assert_equal(false, fatal_output.writes[0].include?("Tool execution failed"),
             "fatal log writer failure never mapped to in-band tool error")
retained_fatal = fatal_handler.contexts[0]
assert_equal(false, retained_fatal.log("info", "late"), "retained context inert after fatal write failure")
assert_raises(ArgumentError, "retained fatal context still validates") do
  retained_fatal.log("bogus", "x")
end

rescued_handler = ScriptedLoggingHandler.new
rescued_server = l_server(rescued_handler, logging: true)
rescued_input = l_init(1) + l_call(2, { "ops" => [{ "op" => "rescue_write" }], "label" => "rescued" })
rescued_output = LoggingMemoryOutput.new
rescued_output.fail_on_write = 2
rescued_status = rescued_server.serve_stdio(
  input: LoggingMemoryInput.new(rescued_input), output: rescued_output
)
assert_equal(1, rescued_status, "rescued log write failure still fatal status 1")
assert_equal(1, rescued_output.writes.length, "rescued fatal failure writes no terminal reply")
assert_equal(2, rescued_output.write_attempts, "rescued fatal failure no retry")
assert_equal([:write_failure], rescued_handler.rescued, "handler observed WriteFailure and rescued")

flush_handler = ScriptedLoggingHandler.new
flush_server = l_server(flush_handler, logging: true)
flush_output = LoggingMemoryOutput.new
flush_output.fail_on_flush = 2
flush_status = flush_server.serve_stdio(
  input: LoggingMemoryInput.new(fatal_input), output: flush_output
)
assert_equal(1, flush_status, "log flush failure returns status 1")
assert_equal(2, flush_output.writes.length, "log bytes written before flush failure")
assert_equal(2, flush_output.write_attempts, "flush failure writes once for log")
assert_equal(2, flush_output.flushes, "flush attempted once for log")
assert_equal(false, flush_output.writes[1].include?("logged:fatal"),
             "terminal reply never written after log flush failure")

terminal_handler = ScriptedLoggingHandler.new
terminal_server = l_server(terminal_handler, logging: true)
terminal_output = LoggingMemoryOutput.new
terminal_output.fail_on_write = 3
terminal_status = terminal_server.serve_stdio(
  input: LoggingMemoryInput.new(fatal_input), output: terminal_output
)
assert_equal(1, terminal_status, "terminal write failure after log returns status 1")
assert_equal(2, terminal_output.writes.length, "init + log written, terminal failed")
assert_equal(3, terminal_output.write_attempts, "terminal write not retried")
assert_equal(2, terminal_output.flushes, "no terminal flush after terminal write failure")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"info\",\"data\":\"fatal\"}}\n",
             terminal_output.writes[1], "log committed before terminal write failure stands")

# --- connection reset, retained context, handler-created threads ------

reset_handler = ScriptedLoggingHandler.new
reset_server = l_server(reset_handler, logging: true)
connection_one = l_init(1) +
                 l_set_level_value(2, "debug") +
                 l_call(3, { "ops" => [{ "op" => "log", "level" => "debug", "data" => "c1" }],
                             "label" => "c1" })
connection_two = l_init(1) +
                 l_call(2, { "ops" => [{ "op" => "log", "level" => "debug", "data" => "c2-debug" },
                                      { "op" => "log", "level" => "info", "data" => "c2-info" }],
                             "label" => "c2" })
connection_three = l_init(1) +
                   l_call(2, { "ops" => [{ "op" => "log", "level" => "warning", "data" => "c3-warning" },
                                        { "op" => "log", "level" => "info", "data" => "c3-info" }],
                               "label" => "c3" })
status1, output1 = l_serve(reset_server, connection_one)
assert_equal(0, status1, "connection one EOF status")
assert(output1.writes.any? { |line| line.include?('"level":"debug"') && line.include?('"data":"c1"') },
       "connection one debug log emitted after setLevel debug")
status2, output2 = l_serve(reset_server, connection_two)
assert_equal(0, status2, "connection two EOF status")
assert_equal(false, output2.writes.any? { |line| line.include?('"data":"c2-debug"') },
             "new connection resets level to info (debug suppressed)")
assert(output2.writes.any? { |line| line.include?('"data":"c2-info"') },
       "new connection info log emitted at default info threshold")
status3, output3 = l_serve(reset_server, connection_three)
assert_equal(0, status3, "connection three EOF status")
assert(output3.writes.any? { |line| line.include?('"data":"c3-warning"') },
       "warning at default info threshold emitted on new connection")

# Retained context from connection one is inert and validates invalid.
retained_one = reset_handler.contexts[0]
assert_equal(false, retained_one.log("error", "after-close"),
             "retained context after close returns false")
assert_raises(ArgumentError, "retained context still validates invalid arguments") do
  retained_one.log("bogus", "data")
end

threaded_handler = ScriptedLoggingHandler.new
threaded_server = l_server(threaded_handler, logging: true)
threaded_input = l_init(1) + l_set_level_value(2, "debug") +
                 l_call(3, { "ops" => [{ "op" => "threaded" }], "label" => "threaded" }) +
                 l_call(4, { "ops" => [{ "op" => "deferred" }], "label" => "deferred" })
status, output = l_serve(threaded_server, threaded_input)
assert_equal(0, status, "threaded logging EOF status")
l_clean_output!(output, "threaded logging")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"warning\",\"logger\":\"thread.log\",\"data\":\"worker-data\"}}\n",
             output.writes[2], "worker thread log serialized before main thread log")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/message\",\"params\":{\"level\":\"error\",\"logger\":\"main.log\",\"data\":\"main-data\"}}\n",
             output.writes[3], "main thread log serialized after worker")
assert_equal([true, true], threaded_handler.thread_results,
             "threaded log returns recorded in serialized order")
assert_equal("logged:threaded",
             l_result(JSON.parse(output.writes[4]), 3, "threaded reply")["content"][0]["text"],
             "threaded reply follows worker/main logs")
assert_equal("logged:deferred",
             l_result(JSON.parse(output.writes[5]), 4, "deferred reply")["content"][0]["text"],
             "deferred call reply")
assert_equal(6, output.writes.length, "deferred call emits no notification before reply")
threaded_handler.release_deferred
assert_equal([false], threaded_handler.deferred_results,
             "deferred log after call return returns false")
assert_equal(6, output.writes.length,
             "no deferred log written after call return/reply")

# --- bounded execution mode logging integration (#118 + #119) --------

bounded_log_handler = ScriptedLoggingHandler.new
bounded_log_server = l_server(
  bounded_log_handler, logging: true, execution: :bounded
)
bounded_log_input = l_init(1) + l_set_level_value(2, "debug") +
                    l_call(3, {
                      "ops" => [{ "op" => "log", "level" => "info", "data" => "bounded-log" }],
                      "label" => "bounded"
                    })
bounded_gate_input = LoggingGateInput.new(bounded_log_input)
bounded_log_output = LoggingSignalOutput.new
bounded_log_thread = Thread.new do
  bounded_log_server.serve_stdio(input: bounded_gate_input, output: bounded_log_output)
end
bounded_log_output.wait_writes(4)
bounded_gate_input.release_eof
bounded_log_status = bounded_log_thread.value
assert_equal(0, bounded_log_status, "bounded logging EOF status")
assert_equal(4, bounded_log_output.writes.length, "bounded logging write count")
bounded_init = l_result(JSON.parse(bounded_log_output.writes[0]), 1, "bounded logging init")
assert_equal({ "tools" => {}, "logging" => {} }, bounded_init["capabilities"],
             "bounded logging capabilities")
assert_equal({}, l_result(JSON.parse(bounded_log_output.writes[1]), 2, "bounded setLevel"),
             "bounded setLevel result empty object")
bounded_log = l_parse_notification(bounded_log_output.writes[2], "bounded logging")
assert_equal("info", bounded_log["params"]["level"], "bounded log level")
assert_equal("bounded-log", bounded_log["params"]["data"], "bounded log data")
assert_equal("logged:bounded",
             l_result(JSON.parse(bounded_log_output.writes[3]), 3, "bounded logging call")["content"][0]["text"],
             "bounded logging reply follows log notification")
assert_equal([true], bounded_log_handler.returns, "bounded context.log returned true")
assert_equal(3, bounded_log_handler.contexts[0].request_id,
             "bounded context carries active request id")

# --- detached direct dispatch and Boundary Surface option ------------

class LoggingDetachedHandler
  attr_reader :returns, :contexts

  def initialize
    @returns = []
    @contexts = []
  end

  def call(_arguments, context)
    @contexts << context
    @returns << context.log("info", { "detached" => true })
    { "content" => [{ "type" => "text", "text" => "detached-ok" }] }
  end
end

detached_handler = LoggingDetachedHandler.new
detached_registry = Registry.new
detached_registry.register(logging_metadata, detached_handler)
detached_registry.seal
detached_dispatch = Dispatch.new(
  registry: detached_registry, server_info: SERVER_INFO, logging: true
)
assert_equal(true, detached_dispatch.surface.logging, "ToolDispatch logging option reaches Surface")
detached_request = Envelope.classify(
  "jsonrpc" => "2.0", "id" => "d1", "method" => "tools/call",
  "params" => { "name" => "logs", "arguments" => {} }
)
detached_outcome = detached_dispatch.handle_classified(detached_request)
assert_equal(AotMCP::Protocol::Boundary::Reply, detached_outcome.class, "detached direct reply")
assert_equal("detached-ok", JSON.parse(detached_outcome.json)["result"]["content"][0]["text"],
             "detached direct reply content")
assert_equal([false], detached_handler.returns, "detached context log returns false")
assert_equal(["d1"], detached_handler.contexts.map { |context| context.request_id },
             "detached context request id")

assert_raises(ArgumentError, "ToolDispatch invalid logging rejected") do
  Dispatch.new(registry: detached_registry, server_info: SERVER_INFO, logging: "yes")
end

puts "logging: PASS"
