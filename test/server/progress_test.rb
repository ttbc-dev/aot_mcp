# frozen_string_literal: true

# Product contract test for issue #117 (v0.2.0-F): additive
# context-aware handler signatures, AotMCP::HandlerContext request/token
# foundation and outbound notifications/progress through the single
# synchronous writer. Authored from ADR 0012 and the 2025-11-25 progress
# contract; runs on CRuby and compiles/runs under the pinned Spinel.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Server = AotMCP::Server
Registry = AotMCP::ToolRegistry
Dispatch = AotMCP::ToolDispatch
Tracker = AotMCP::Session::RequestTracker
Envelope = AotMCP::Protocol::Envelope
Payload = AotMCP::Protocol::Payload
Stdio = AotMCP::Transport::Stdio
MAX_OUTPUT_BYTES = Stdio::MAX_OUTPUT_BYTES

SERVER_INFO = { "name" => "progress-test", "version" => "0.1.0" }.freeze

class ProgressMemoryInput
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

class ProgressMemoryOutput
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

class ProgressStringSpoof < String
end

class LegacyProgressHandler
  attr_reader :calls

  def call(arguments)
    @calls = (@calls || 0) + 1
    {
      "content" => [{ "type" => "text", "text" => "legacy:#{arguments["label"]}" }]
    }
  end
end

class LegacyOptionalProgressHandler
  attr_reader :seen

  def initialize
    @seen = []
  end

  def call(arguments, context = nil)
    @seen << [arguments, context]
    { "content" => [{ "type" => "text", "text" => "optional-legacy" }] }
  end
end

class ContextProgressHandler
  attr_reader :records, :arguments_seen

  def initialize
    @records = []
    @arguments_seen = []
  end

  def call(arguments, context)
    @arguments_seen << arguments
    @records << {
      "request_id" => context.request_id,
      "progress_token" => context.progress_token,
      "context" => context,
      "return" => context.progress(arguments["value"])
    }
    {
      "content" => [{ "type" => "text", "text" => "context:#{arguments["label"]}" }]
    }
  end
end

class ScriptedProgressHandler
  attr_reader :returns, :errors, :contexts, :calls, :rescued

  def initialize
    @returns = []
    @errors = []
    @contexts = []
    @calls = 0
    @rescued = []
  end

  def call(arguments, context)
    @calls += 1
    @contexts << context
    ops = arguments["ops"]
    if ops.is_a?(Array)
      ops.each do |op|
        run_op(op, context)
      end
    end
    mode = arguments["result"]
    if mode == "invalid"
      { "content" => "not-an-array" }
    elsif mode == "raise"
      raise RuntimeError, "SECRET-PROGRESS-ERROR"
    else
      label = arguments["label"].nil? ? "ok" : arguments["label"]
      { "content" => [{ "type" => "text", "text" => "progress:#{label}" }] }
    end
  end

  private

  def run_op(op, context)
    name = op["op"]
    if name == "progress"
      @returns << call_progress(op, context)
    elsif name == "try_progress"
      begin
        @returns << call_progress(op, context)
        @errors << :none
      rescue ArgumentError
        @errors << :argument_error
      end
    elsif name == "old_progress"
      prior = @contexts.length > 1 ? @contexts[0] : nil
      @returns << prior.progress(op["value"])
    elsif name == "invalid"
      begin
        call_invalid(op, context)
        @errors << :none
      rescue ArgumentError
        @errors << :argument_error
      end
    elsif name == "rescue_progress"
      begin
        context.progress(op["value"])
        @rescued << :none
      rescue AotMCP::Transport::Stdio::WriteFailure
        @rescued << :write_failure
      end
    end
  end

  def call_progress(op, context)
    value = op["value"]
    total = op.key?("total") ? op["total"] : nil
    message = nil
    if op.key?("message_len")
      message = "x" * op["message_len"]
      message = op["message_prefix"] + message if op.key?("message_prefix")
    elsif op.key?("message")
      message = op["message"]
    end
    context.progress(value, total: total, message: message)
  end

  def call_invalid(op, context)
    kind = op["kind"]
    if kind == "nan"
      context.progress(Float::NAN)
    elsif kind == "inf"
      context.progress(Float::INFINITY)
    elsif kind == "neg_inf"
      context.progress(-Float::INFINITY)
    elsif kind == "string"
      context.progress("1")
    elsif kind == "nil"
      context.progress(nil)
    elsif kind == "boolean"
      context.progress(true)
    elsif kind == "array"
      context.progress([1])
    elsif kind == "object"
      context.progress({ "value" => 1 })
    elsif kind == "total_lt"
      context.progress(5, total: 4)
    elsif kind == "total_nan"
      context.progress(1, total: Float::NAN)
    elsif kind == "total_inf"
      context.progress(1, total: Float::INFINITY)
    elsif kind == "total_string"
      context.progress(1, total: "10")
    elsif kind == "total_boolean"
      context.progress(1, total: true)
    elsif kind == "message_int"
      context.progress(1, message: 7)
    elsif kind == "message_boolean"
      context.progress(1, message: false)
    elsif kind == "message_spoof"
      context.progress(1, message: ProgressStringSpoof.new("x"))
    elsif kind == "decrease"
      context.progress(op["value"])
    else
      raise RuntimeError, "unknown invalid kind"
    end
  end
end

class ThreadedProgressHandler
  attr_reader :thread_results, :errors_seen, :contexts

  def initialize
    @thread_results = []
    @errors_seen = []
    @contexts = []
    @record_mutex = Mutex.new
  end

  def call(arguments, context)
    @contexts << context
    mode = arguments["mode"]
    if mode == "threaded_increasing"
      gate = Queue.new
      worker = Thread.new do
        gate.pop
        value = context.progress(1, total: 2, message: "thread")
        @record_mutex.synchronize { @thread_results << value }
      end
      gate << true
      worker.join
      main_value = context.progress(2, total: 2, message: "main")
      @record_mutex.synchronize { @thread_results << main_value }
    elsif mode == "contended_equal"
      gate = Queue.new
      workers = []
      i = 0
      while i < 2
        workers << Thread.new do
          gate.pop
          begin
            value = context.progress(10, total: 20)
            @record_mutex.synchronize { @thread_results << value }
          rescue ArgumentError
            @record_mutex.synchronize { @errors_seen << :argument_error }
          end
        end
        i += 1
      end
      gate << true
      gate << true
      workers.each { |worker| worker.join }
    elsif mode == "deferred_after_return"
      gate = Queue.new
      worker = Thread.new do
        gate.pop
        value = context.progress(5, total: 5, message: "deferred")
        @record_mutex.synchronize { @thread_results << value }
      end
      @deferred_gate = gate
      @deferred_worker = worker
    end
    { "content" => [{ "type" => "text", "text" => "threaded:#{mode}" }] }
  end

  def release_deferred
    @deferred_gate << true
    @deferred_worker.join
    nil
  end
end

def progress_metadata(name = "progress")
  {
    "name" => name,
    "description" => "Scripted progress test tool",
    "inputSchema" => { "type" => "object" }
  }.freeze
end

def progress_handler_metadata(name)
  {
    "name" => name,
    "description" => "Progress handler fixture",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "label" => { "type" => "string" } }
    }
  }.freeze
end

def p_frame(hash)
  JSON.generate(hash) + "\n"
end

def p_init(id = 1)
  p_frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "progress-test", "version" => "1.0" }
    }
  )
end

def p_call(id, name, arguments, token = :absent)
  params = { "name" => name, "arguments" => arguments }
  params["_meta"] = { "progressToken" => token } unless token == :absent
  p_frame("jsonrpc" => "2.0", "id" => id, "method" => "tools/call", "params" => params)
end

def p_serve(server, input)
  output = ProgressMemoryOutput.new
  status = server.serve_stdio(input: ProgressMemoryInput.new(input), output: output)
  [status, output]
end

def p_clean_output!(output, label)
  i = 0
  while i < output.writes.length
    write = output.writes[i]
    assert(write.bytesize > 1, "#{label}: write #{i} nonempty")
    assert_equal("\n", write.slice(write.bytesize - 1, 1), "#{label}: write #{i} LF")
    assert_equal(write.bytesize - 1, write.index("\n"), "#{label}: write #{i} one LF")
    i += 1
  end
end

def p_decoded(output, label)
  p_clean_output!(output, label)
  out = []
  i = 0
  while i < output.writes.length
    out << JSON.parse(output.writes[i])
    i += 1
  end
  out
end

def p_result(reply, id, label)
  assert_equal("2.0", reply["jsonrpc"], "#{label}: jsonrpc")
  assert_equal(id, reply["id"], "#{label}: exact id")
  assert_equal(false, reply.key?("error"), "#{label}: no error")
  assert_equal(true, reply.key?("result"), "#{label}: result")
  reply["result"]
end

def p_notification(line)
  parsed = JSON.parse(line)
  assert_equal("2.0", parsed["jsonrpc"], "notification jsonrpc")
  assert_equal(false, parsed.key?("id"), "notification has no id")
  assert_equal("notifications/progress", parsed["method"], "progress method")
  parsed
end

def server_with(name, handler)
  server = Server.new(server_info: SERVER_INFO)
  server.register(progress_metadata(name), handler)
  server.seal
  server
end

# --- handler signature compatibility and context invocation ----------

legacy = LegacyProgressHandler.new
optional_legacy = LegacyOptionalProgressHandler.new
context_handler = ContextProgressHandler.new
compat_server = Server.new(server_info: SERVER_INFO)
compat_server.register(progress_metadata("legacy"), legacy)
compat_server.register(progress_metadata("optional_legacy"), optional_legacy)
compat_server.register(progress_metadata("contextual"), context_handler)
compat_server.seal

large_token = 123_456_789_012_345_678_901_234_567_890

compat_input = p_init(1) +
               p_call(2, "legacy", { "label" => "a" }) +
               p_call(3, "optional_legacy", { "label" => "b" }) +
               p_call("id-string", "contextual", { "label" => "c", "value" => 1 }, "tok") +
               p_call(0, "contextual", { "label" => "d", "value" => 1 }, 0) +
               p_call(-3, "contextual", { "label" => "e", "value" => 1 }, -7) +
               p_call(4, "contextual", { "label" => "f", "value" => 1 }, large_token) +
               p_call(5, "contextual", { "label" => "g", "value" => 1 }, "") +
               p_call(6, "contextual", { "label" => "h", "value" => 1 })

status, output = p_serve(compat_server, compat_input)
assert_equal(0, status, "compat: clean EOF status")
p_clean_output!(output, "compat")
assert_equal(14, output.writes.length,
             "compat: init + 8 replies + 5 token progress notifications; no-token call silent")

assert_equal(1, legacy.calls, "legacy handler invoked with one argument")
assert_equal(1, optional_legacy.seen.length, "optional signature remains legacy")
assert_equal(nil, optional_legacy.seen[0][1],
             "optional second positional signature invoked with one argument (default nil)")
assert_equal(false, context_handler.arguments_seen[0].key?("progressToken"),
             "context arguments remain the call arguments")
assert_equal(true, context_handler.arguments_seen[0].frozen?, "context arguments frozen")

assert_equal(6, context_handler.records.length, "context handler invoked for each valid call")
expected = [
  ["id-string", "tok", "c", true],
  [0, 0, "d", true],
  [-3, -7, "e", true],
  [4, large_token, "f", true],
  [5, "", "g", true],
  [6, nil, "h", false]
]
i = 0
while i < expected.length
  row = context_handler.records[i]
  id = expected[i][0]
  token = expected[i][1]
  label = expected[i][2]
  assert_equal(id, row["request_id"], "request_id exact #{label}")
  assert_equal(token, row["progress_token"], "progress_token exact #{label}")
  if id.is_a?(String)
    assert_equal(true, row["request_id"].frozen?, "string request_id frozen #{label}")
  end
  if token.is_a?(String)
    assert_equal(true, row["progress_token"].frozen?, "string token frozen #{label}")
  end
  assert_equal(expected[i][3], row["return"], "progress return #{label}")
  assert_equal(true, row["context"].class == AotMCP::HandlerContext, "context class #{label}")
  assert_equal(true, row["context"].respond_to?(:cancelled?), "cancelled? available (#118)")
  assert_equal(false, row["context"].cancelled?, "sync context cancelled? false during/after work")
  assert_equal(true, row["context"].respond_to?(:deadline_at), "deadline_at available (#118)")
  assert_equal(nil, row["context"].deadline_at, "unconfigured deadline_at nil")
  assert_equal(true, row["context"].respond_to?(:deadline_exceeded?), "deadline_exceeded? available (#118)")
  assert_equal(false, row["context"].deadline_exceeded?, "no-deadline deadline_exceeded? false")
  assert_equal(false, row["context"].respond_to?(:log), "log deferred to #119")
  i += 1
end

# Exact authored notification bytes: canonical key order, no id, exact
# token type/value echo, complete envelope + LF before each reply.
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":1}}\n",
             output.writes[3], "string token exact progress wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":0,\"progress\":1}}\n",
             output.writes[5], "integer zero token exact progress wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":-7,\"progress\":1}}\n",
             output.writes[7], "negative token exact progress wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":#{large_token},\"progress\":1}}\n",
             output.writes[9], "large integer token exact progress wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"\",\"progress\":1}}\n",
             output.writes[11], "empty string token exact progress wire")

compat_replies = p_decoded(output, "compat")
assert_equal("2025-11-25", p_result(compat_replies[0], 1, "compat init")["protocolVersion"], "init version")
assert_equal({ "tools" => {} }, compat_replies[0]["result"]["capabilities"],
             "compat capabilities unchanged (tools only)")
assert_equal("legacy:a", p_result(compat_replies[1], 2, "legacy call")["content"][0]["text"], "legacy result")
assert_equal("optional-legacy", p_result(compat_replies[2], 3, "optional legacy call")["content"][0]["text"],
             "optional legacy result")
p_result(compat_replies[4], "id-string", "context string id")
p_result(compat_replies[6], 0, "context integer zero id")
p_result(compat_replies[8], -3, "context negative id")
p_result(compat_replies[10], 4, "context large token id")
p_result(compat_replies[12], 5, "context empty token id")
assert_equal("context:h", p_result(compat_replies[13], 6, "context no token")["content"][0]["text"],
             "context no-token result")

# --- progress validation, monotonicity and inactive behavior ----------

scripted = ScriptedProgressHandler.new
scripted_server = server_with("progress", scripted)

main_ops = [
  { "op" => "progress", "value" => 5 },
  { "op" => "try_progress", "value" => 4 },
  { "op" => "try_progress", "value" => 5 },
  { "op" => "progress", "value" => 5.5, "total" => 10 },
  { "op" => "progress", "value" => 6, "total" => 6, "message" => "mid" },
  { "op" => "progress", "value" => 7, "total" => 10, "message" => "" },
  { "op" => "progress", "value" => 8, "total" => 10, "message" => "done" },
  { "op" => "invalid", "kind" => "nan" },
  { "op" => "invalid", "kind" => "inf" },
  { "op" => "invalid", "kind" => "neg_inf" },
  { "op" => "invalid", "kind" => "string" },
  { "op" => "invalid", "kind" => "nil" },
  { "op" => "invalid", "kind" => "boolean" },
  { "op" => "invalid", "kind" => "array" },
  { "op" => "invalid", "kind" => "object" },
  { "op" => "invalid", "kind" => "total_lt" },
  { "op" => "invalid", "kind" => "total_nan" },
  { "op" => "invalid", "kind" => "total_inf" },
  { "op" => "invalid", "kind" => "total_string" },
  { "op" => "invalid", "kind" => "total_boolean" },
  { "op" => "invalid", "kind" => "message_int" },
  { "op" => "invalid", "kind" => "message_boolean" },
  { "op" => "invalid", "kind" => "message_spoof" },
  { "op" => "try_progress", "value" => 8 },
  { "op" => "progress", "value" => 9 }
]

scripted_input = p_init(1) +
                 p_call(2, "progress", { "ops" => main_ops, "label" => "main" }, "tok") +
                 p_call(3, "progress",
                        { "ops" => [
                          { "op" => "progress", "value" => 1 },
                          { "op" => "try_progress", "value" => 2 },
                          { "op" => "invalid", "kind" => "nan" },
                          { "op" => "try_progress", "value" => 3 }
                        ], "label" => "no-token" }) +
                 p_call(7, "progress",
                        { "ops" => [
                          { "op" => "progress", "value" => -5 },
                          { "op" => "progress", "value" => -1 }
                        ], "label" => "negative-start" }, "neg-start")

status, output = p_serve(scripted_server, scripted_input)
assert_equal(0, status, "validation session clean EOF status")
p_clean_output!(output, "validation")
assert_equal(12, output.writes.length, "validation writes: init + 8 progress + 3 replies")
assert_equal(11, scripted.returns.length, "eleven progress return values recorded")
assert_equal([true, true, true, true, true, true, false, false, false, true, true],
             scripted.returns,
             "accepted progress true; no-token valid progress false; negative-start true")
assert_equal(3, scripted.contexts.length, "three scripted handler invocations")

# Errors: two non-increasing attempts + 16 invalid argument shapes + one
# post-invalid non-increasing attempt = 19 ArgumentError outcomes; the
# no-token invalid shape still raises ArgumentError before the token
# short-circuit. Two no-token try_progress successes record :none.
assert_equal(22, scripted.errors.length, "twenty ArgumentError + two :none outcomes")
argument_errors = 0
none_outcomes = 0
scripted.errors.each do |entry|
  if entry == :argument_error
    argument_errors += 1
  elsif entry == :none
    none_outcomes += 1
  end
end
assert_equal(20, argument_errors, "twenty invalid emissions raised ArgumentError")
assert_equal(2, none_outcomes, "two no-token try_progress calls succeeded as false")

assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":5}}\n",
             output.writes[1], "first accepted value unconstrained wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":5.5,\"total\":10}}\n",
             output.writes[2], "optional total wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":6,\"total\":6,\"message\":\"mid\"}}\n",
             output.writes[3], "total equal value and message wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":7,\"total\":10,\"message\":\"\"}}\n",
             output.writes[4], "empty message preserved wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":8,\"total\":10,\"message\":\"done\"}}\n",
             output.writes[5], "all optional members wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"tok\",\"progress\":9}}\n",
             output.writes[6], "accepted value after rejected invalids wire")
p_result(JSON.parse(output.writes[7]), 2, "main scripted reply")
assert_equal("progress:no-token", p_result(JSON.parse(output.writes[8]), 3, "no-token reply")["content"][0]["text"],
             "no-token reply content")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"neg-start\",\"progress\":-5}}\n",
             output.writes[9], "first accepted negative value unconstrained wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"neg-start\",\"progress\":-1}}\n",
             output.writes[10], "increasing negative progress wire")
p_result(JSON.parse(output.writes[11]), 7, "negative-start reply")

# The no-token call's valid progress calls returned false and the
# negative-start call accepted two values; verify per-context returns.
main_ctx = scripted.contexts[0]
no_token_ctx = scripted.contexts[1]
assert_equal("tok", main_ctx.progress_token, "main context token")
assert_equal(nil, no_token_ctx.progress_token, "no-token context token nil")
assert_equal(2, main_ctx.request_id, "main context request id")
assert_equal(3, no_token_ctx.request_id, "no-token context request id")
# Retained closed contexts validate first, then return false/write nothing.
writes_before = output.writes.length
assert_equal(false, main_ctx.progress(10), "closed context returns false")
assert_equal(writes_before, output.writes.length, "closed context writes nothing")
assert_raises(ArgumentError, "closed context still rejects invalid arguments") do
  main_ctx.progress(Float::NAN)
end
assert_equal(false, no_token_ctx.progress(4), "closed no-token context returns false")
assert_equal(writes_before, output.writes.length, "closed no-token context writes nothing")

# --- ordering, handler raise, invalid result, retained cleanup -------

ordering_handler = ScriptedProgressHandler.new
ordering_server = server_with("progress", ordering_handler)
ordering_input = p_frame(
  "jsonrpc" => "2.0", "method" => "notifications/progress",
  "params" => { "progressToken" => "inbound", "progress" => 1 }
) +
                 p_init(1) +
                 p_call(2, "progress",
                        { "ops" => [
                          { "op" => "progress", "value" => 1, "message" => "first" },
                          { "op" => "progress", "value" => 2, "total" => 3, "message" => "second" }
                        ], "result" => "raise" }, "raise-tok") +
                 p_call(3, "progress",
                        { "ops" => [{ "op" => "progress", "value" => 1 }],
                          "result" => "invalid" }, "invalid-tok") +
                 p_call(4, "progress", { "ops" => [], "label" => "after" }, "after-tok") +
                 p_frame("jsonrpc" => "2.0", "id" => "np", "method" => "notifications/progress",
                         "params" => { "progressToken" => "x", "progress" => 1 }) +
                 p_frame("jsonrpc" => "2.0", "method" => "notifications/progress",
                         "params" => { "progressToken" => "x", "progress" => 2 })

status, output = p_serve(ordering_server, ordering_input)
assert_equal(0, status, "ordering session clean EOF status")
p_clean_output!(output, "ordering")
assert_equal(8, output.writes.length,
             "ordering writes: init + 2 progress + error result + 1 progress + -32603 + reply + -32601")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"raise-tok\",\"progress\":1,\"message\":\"first\"}}\n",
             output.writes[1], "first progress before raise")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"raise-tok\",\"progress\":2,\"total\":3,\"message\":\"second\"}}\n",
             output.writes[2], "second progress before raise reply")
raise_reply = JSON.parse(output.writes[3])
assert_equal(2, raise_reply["id"], "handler raise reply id")
assert_equal(true, raise_reply["result"]["isError"], "handler raise is in-band isError")
assert_equal([{ "type" => "text", "text" => "Tool execution failed" }],
             raise_reply["result"]["content"], "handler raise sanitized text")
assert_equal(false, output.writes.join.include?("SECRET-PROGRESS-ERROR"),
             "handler exception text never reaches wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"invalid-tok\",\"progress\":1}}\n",
             output.writes[4], "progress before invalid result")
invalid_reply = JSON.parse(output.writes[5])
assert_equal(3, invalid_reply["id"], "invalid result reply id")
assert_equal(-32_603, invalid_reply["error"]["code"], "invalid result sanitized -32603")
assert_equal(false, invalid_reply.key?("result"), "invalid result has no result")
assert_equal(false, output.writes[5].include?("not-an-array"), "invalid result never serialized")
assert_equal("progress:after", p_result(JSON.parse(output.writes[6]), 4, "recovery call")["content"][0]["text"],
             "session recovers after handler raise and invalid result")
notify_error = JSON.parse(output.writes[7])
assert_equal(-32_601, notify_error["error"]["code"], "id-bearing notifications/progress is -32601")
assert_equal("np", notify_error["id"], "id-bearing progress echoes id")

assert_equal(3, ordering_handler.contexts.length, "three handlers invoked; inbound notifications no re-entry")
ordering_handler.contexts.each_with_index do |ctx, index|
  before = output.writes.length
  assert_equal(false, ctx.progress(index + 10), "retained context inert #{index}")
  assert_equal(before, output.writes.length, "retained context writes nothing #{index}")
end

# --- handler-thread progress serialization and retained closure ----

threaded_handler = ThreadedProgressHandler.new
threaded_server = server_with("progress", threaded_handler)
threaded_input = p_init(1) +
                 p_call(2, "progress", { "mode" => "threaded_increasing" }, "thread-tok") +
                 p_call(3, "progress", { "mode" => "contended_equal" }, "contended-tok") +
                 p_call(4, "progress", { "mode" => "deferred_after_return" }, "deferred-tok")

status, output = p_serve(threaded_server, threaded_input)
assert_equal(0, status, "threaded session clean EOF status")
p_clean_output!(output, "threaded")
assert_equal(7, output.writes.length,
             "threaded writes: init + 2 ordered thread/main notifications + 1 contended notification + 3 replies")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"thread-tok\",\"progress\":1,\"total\":2,\"message\":\"thread\"}}\n",
             output.writes[1], "handler-created thread progress serialized before main thread progress")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"thread-tok\",\"progress\":2,\"total\":2,\"message\":\"main\"}}\n",
             output.writes[2], "main thread progress serialized after worker")
p_result(JSON.parse(output.writes[3]), 2, "threaded increasing reply")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"contended-tok\",\"progress\":10,\"total\":20}}\n",
             output.writes[4], "contended equal progress serialized to exactly one notification")
p_result(JSON.parse(output.writes[5]), 3, "contended equal reply")
p_result(JSON.parse(output.writes[6]), 4, "deferred handler reply before worker release")
assert_equal(1, threaded_handler.errors_seen.length,
             "one contended equal progress raised ArgumentError under serialization")
assert_equal(:argument_error, threaded_handler.errors_seen[0], "contended loser error type")

# Release the handler-created worker only after the handler call returned
# and the connection finished: the retained context is already inert, so
# the worker returns false and writes nothing after the terminal reply.
threaded_handler.release_deferred
assert_equal([true, true, true, false], threaded_handler.thread_results,
             "thread/main/main accepted true; deferred retained-context call false")
assert_equal(7, output.writes.length, "no notification written after terminal reply/close")
assert_equal("threaded:deferred_after_return",
             p_result(JSON.parse(output.writes[6]), 4, "deferred reply content")["content"][0]["text"],
             "deferred mode reply remains intact")
assert_equal(false, threaded_handler.contexts[2].progress(6, total: 10),
             "retained context after call return stays inert")

# --- token reuse, type distinction and collision disposition ----------

reuse_handler = ScriptedProgressHandler.new
reuse_server = server_with("progress", reuse_handler)
reuse_input = p_init(1) +
              p_call(2, "progress",
                     { "ops" => [{ "op" => "progress", "value" => 10 }], "label" => "r1" }, "reuse") +
              p_call(3, "progress",
                     { "ops" => [
                       { "op" => "old_progress", "value" => 0 },
                       { "op" => "progress", "value" => 1 }
                     ], "label" => "r2" }, "reuse") +
              p_call(4, "progress",
                     { "ops" => [{ "op" => "progress", "value" => 5 }], "label" => "s0" }, "0") +
              p_call(5, "progress",
                     { "ops" => [{ "op" => "progress", "value" => 5 }], "label" => "i0" }, 0) +
              p_call("bad-token", "progress", { "ops" => [] }, 1.5)

status, output = p_serve(reuse_server, reuse_input)
assert_equal(0, status, "reuse session clean EOF status")
p_clean_output!(output, "reuse")
assert_equal(10, output.writes.length,
             "reuse writes: init + four progress calls (2 writes each) + invalid token error")
assert_equal(4, reuse_handler.calls, "invalid token never invokes handler")
assert_equal([true, false, true, true, true], reuse_handler.returns,
             "old retained context false; reused token starts fresh monotonic sequence")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"reuse\",\"progress\":10}}\n",
             output.writes[1], "reuse first sequence value 10")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"reuse\",\"progress\":1}}\n",
             output.writes[3], "reuse fresh sequence accepts lower 1")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"0\",\"progress\":5}}\n",
             output.writes[5], "string 0 token distinct wire")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":0,\"progress\":5}}\n",
             output.writes[7], "integer 0 token distinct wire")
bad_token_reply = JSON.parse(output.writes[9])
assert_equal("bad-token", bad_token_reply["id"], "invalid token id echoed")
assert_equal(-32_602, bad_token_reply["error"]["code"], "invalid token -32602")
assert_equal(4, reuse_handler.contexts.length, "no context for invalid token")

# Direct tracker boundary: under the one-active-request model a second
# active request (even with the same token) is rejected -32600 and the
# first active record/token is preserved; token collision is therefore
# unreachable as a distinct -32602 path in sync mode (disposition
# carried to #118 without changing existing accounting behavior).
collision_tracker = Tracker.new
collision_a = Envelope::Request.new(id: "a", method_name: "tools/call", params: nil)
collision_b = Envelope::Request.new(id: "b", method_name: "tools/call", params: nil)
assert_equal(Tracker::Recorded, collision_tracker.record(collision_a).class, "collision record a")
assert_equal(Tracker::Started, collision_tracker.start(collision_a, progress_token: "same").class,
             "collision start a")
assert_equal(Tracker::Recorded, collision_tracker.record(collision_b).class, "collision record b pending")
collision_rejected = collision_tracker.start(collision_b, progress_token: "same")
assert_equal(Tracker::Rejected, collision_rejected.class, "collision second active rejected")
assert_equal(-32_600, collision_rejected.code, "collision second active -32600 single-active policy")
assert_equal("a", collision_tracker.active.id, "collision preserves first active id")
assert_equal("same", collision_tracker.active.progress_token, "collision preserves first active token")
assert_equal(false, collision_tracker.pending?, "collision rejected start consumes pending id")
collision_tracker.finish("a")
collision_tracker.close

# --- bounds, fatal writer failure and recovery -----------------------

sample_params = Payload.build_progress_params(
  progress_token: "bound-token", progress: 1, message: ""
)
assert_equal(Payload::ProgressParams, sample_params.class, "bound sample params valid")
sample_envelope = {
  "jsonrpc" => "2.0",
  "method" => "notifications/progress",
  "params" => sample_params.to_h
}
sample_json = AotMCP::Protocol::Envelope.reply_json(sample_envelope)
bound_overhead = sample_json.bytesize
bound_message_len = MAX_OUTPUT_BYTES - bound_overhead
over_message_len = bound_message_len + 1

bound_handler = ScriptedProgressHandler.new
bound_server = server_with("progress", bound_handler)
bound_input = p_init(1) +
              p_call(2, "progress",
                     { "ops" => [
                       { "op" => "progress", "value" => 1, "message" => "one" },
                       { "op" => "try_progress", "value" => 2, "message_len" => over_message_len },
                       { "op" => "progress", "value" => 2, "message" => "two" },
                       { "op" => "try_progress", "value" => 3, "message_len" => bound_message_len },
                       { "op" => "progress", "value" => 4, "message" => "small" }
                     ], "label" => "bound" }, "bound-token")

status, output = p_serve(bound_server, bound_input)
assert_equal(0, status, "bounds session clean EOF status")
p_clean_output!(output, "bounds")
assert_equal(6, output.writes.length, "bounds writes: init + 4 progress + reply")
assert_equal([true, true, true, true], bound_handler.returns,
             "over-bound rejected without advancing; exact and follow-ups accepted")
assert_equal([:argument_error, :none], bound_handler.errors,
             "over-bound emission raises ArgumentError before write")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"bound-token\",\"progress\":2,\"message\":\"two\"}}\n",
             output.writes[2], "rejected over-bound value 2 did not advance state")
bound_line = output.writes[3]
assert_equal(MAX_OUTPUT_BYTES + 1, bound_line.bytesize,
             "exact-bound progress notification serialized to bound plus LF")
assert(bound_line.start_with?("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"bound-token\",\"progress\":3,\"message\":\""),
       "exact-bound progress prefix canonical")
assert(bound_line.end_with?("\"}}\n"), "exact-bound progress suffix")
assert_equal(bound_line.bytesize - 1, bound_line.index("\n"), "exact-bound one trailing LF")
assert_equal(false, bound_line.include?("\"id\""), "exact-bound notification has no id")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"bound-token\",\"progress\":4,\"message\":\"small\"}}\n",
             output.writes[4], "follow-up progress after exact bound")
assert_equal("progress:bound", p_result(JSON.parse(output.writes[5]), 2, "bound reply")["content"][0]["text"],
             "bounds session reply")

# Output-bound validation applies before the closed/no-token/detached
# short-circuit: a shape-valid over-bound message still raises
# ArgumentError without writing or changing state.
assert_raises(ArgumentError, "closed context over-bound message raises") do
  bound_handler.contexts[0].progress(10, message: "x" * MAX_OUTPUT_BYTES)
end
assert_equal(6, output.writes.length, "closed over-bound context writes nothing")

notoken_bound_handler = ScriptedProgressHandler.new
notoken_bound_server = server_with("progress", notoken_bound_handler)
notoken_bound_input = p_init(1) +
                      p_call(2, "progress",
                             { "ops" => [{ "op" => "try_progress", "value" => 1,
                                                          "message_len" => MAX_OUTPUT_BYTES }],
                               "label" => "over-no-token" })
status, output = p_serve(notoken_bound_server, notoken_bound_input)
assert_equal(0, status, "no-token over-bound session clean EOF status")
p_clean_output!(output, "no-token over-bound")
assert_equal(2, output.writes.length, "no-token over-bound writes only init + reply")
assert_equal([:argument_error], notoken_bound_handler.errors,
             "no-token over-bound message raises ArgumentError")
assert_equal([], notoken_bound_handler.returns, "no-token over-bound writes no notification")
assert_equal("progress:over-no-token",
             p_result(JSON.parse(output.writes[1]), 2, "no-token over-bound reply")["content"][0]["text"],
             "no-token handler continues after caught over-bound error")

# Uncaught non-increasing ArgumentError maps to D-7 sanitized in-band
# error; the accepted progress stands and the session recovers.
strict_handler = ScriptedProgressHandler.new
strict_server = server_with("progress", strict_handler)
strict_input = p_init(1) +
               p_call(2, "progress",
                      { "ops" => [
                        { "op" => "progress", "value" => 5 },
                        { "op" => "progress", "value" => 5 }
                      ], "label" => "strict" }, "strict-tok") +
               p_call(3, "progress", { "ops" => [], "label" => "recover" })
status, output = p_serve(strict_server, strict_input)
assert_equal(0, status, "strict session clean EOF status")
p_clean_output!(output, "strict")
assert_equal(4, output.writes.length, "strict writes: init + progress + sanitized error + reply")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"strict-tok\",\"progress\":5}}\n",
             output.writes[1], "accepted progress before non-increasing raise")
strict_error = JSON.parse(output.writes[2])
assert_equal(2, strict_error["id"], "non-increasing error id")
assert_equal(true, strict_error["result"]["isError"], "non-increasing maps in-band isError")
assert_equal([{ "type" => "text", "text" => "Tool execution failed" }],
             strict_error["result"]["content"], "non-increasing sanitized text")
assert_equal("progress:recover", p_result(JSON.parse(output.writes[3]), 3, "strict recovery")["content"][0]["text"],
             "stream recovers after non-increasing ArgumentError")
assert_raises(ArgumentError, "retained strict context rejects invalid after close") do
  strict_handler.contexts[0].progress(Float::INFINITY)
end

# Fatal writer failure during progress: unrescued -> status 1, no
# terminal reply, no retry. Rescued by handler -> still fatal status 1.
fatal_handler = ScriptedProgressHandler.new
fatal_server = server_with("progress", fatal_handler)
fatal_input = p_init(1) +
              p_call(2, "progress",
                     { "ops" => [{ "op" => "progress", "value" => 1 }], "label" => "fatal" },
                     "fatal-tok")
fatal_output = ProgressMemoryOutput.new
fatal_output.fail_on_write = 2
fatal_status = fatal_server.serve_stdio(
  input: ProgressMemoryInput.new(fatal_input), output: fatal_output
)
assert_equal(1, fatal_status, "unrescued progress write failure returns status 1")
assert_equal(1, fatal_output.writes.length, "only initialize reply was written")
assert_equal(2, fatal_output.write_attempts, "failed progress write not retried")
assert_equal(1, fatal_output.flushes, "no flush after failed progress write")
assert_equal(false, fatal_output.writes.join.include?("fatal-tok"),
             "failed progress notification not recorded")
assert_equal(false, fatal_output.writes[0].include?("Tool execution failed"),
             "fatal writer failure never mapped to in-band tool error")
assert_equal(true, fatal_handler.contexts[0].cancelled?,
             "sync fatal progress emission marks context cancelled true")
assert_equal(false, fatal_handler.contexts[0].progress(2),
             "context inert after fatal progress write failure")

rescued_handler = ScriptedProgressHandler.new
rescued_server = server_with("progress", rescued_handler)
rescued_input = p_init(1) +
                p_call(2, "progress",
                       { "ops" => [{ "op" => "rescue_progress", "value" => 1 }],
                         "label" => "rescued" }, "rescued-tok")
rescued_output = ProgressMemoryOutput.new
rescued_output.fail_on_write = 2
rescued_status = rescued_server.serve_stdio(
  input: ProgressMemoryInput.new(rescued_input), output: rescued_output
)
assert_equal(1, rescued_status, "rescued progress write failure still fatal status 1")
assert_equal(1, rescued_output.writes.length, "rescued fatal failure writes no terminal reply")
assert_equal(2, rescued_output.write_attempts, "rescued fatal failure no retry")
assert_equal([:write_failure], rescued_handler.rescued, "handler observed WriteFailure and rescued")
assert_equal(true, rescued_handler.contexts[0].cancelled?,
             "sync rescued fatal progress emission still marks cancelled true")

# Flush failure during progress: bytes may have been written, but the
# failure is fatal with no retry and no terminal reply.
flush_handler = ScriptedProgressHandler.new
flush_server = server_with("progress", flush_handler)
flush_output = ProgressMemoryOutput.new
flush_output.fail_on_flush = 2
flush_status = flush_server.serve_stdio(
  input: ProgressMemoryInput.new(fatal_input), output: flush_output
)
assert_equal(1, flush_status, "progress flush failure returns status 1")
assert_equal(2, flush_output.writes.length, "progress bytes written before flush failure")
assert_equal(2, flush_output.write_attempts, "flush failure writes once for progress")
assert_equal(2, flush_output.flushes, "flush attempted once for progress")
assert_equal(false, flush_output.writes[1].include?("progress:fatal"),
             "terminal reply never written after flush failure")

# Terminal write failure after committed progress: status 1, no retry,
# no terminal reply; progress already committed stands.
terminal_handler = ScriptedProgressHandler.new
terminal_server = server_with("progress", terminal_handler)
terminal_output = ProgressMemoryOutput.new
terminal_output.fail_on_write = 3
terminal_status = terminal_server.serve_stdio(
  input: ProgressMemoryInput.new(fatal_input), output: terminal_output
)
assert_equal(1, terminal_status, "terminal write failure after progress returns status 1")
assert_equal(2, terminal_output.writes.length, "init + progress written, terminal failed")
assert_equal(3, terminal_output.write_attempts, "terminal write not retried")
assert_equal(2, terminal_output.flushes, "no terminal flush after terminal write failure")
assert_equal("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/progress\",\"params\":{\"progressToken\":\"fatal-tok\",\"progress\":1}}\n",
             terminal_output.writes[1], "progress committed before terminal write failure")

# --- detached direct dispatch context --------------------------------

detached_handler = ScriptedProgressHandler.new
detached_registry = Registry.new
detached_registry.register(progress_metadata("progress"), detached_handler)
detached_registry.seal
detached_dispatch = Dispatch.new(registry: detached_registry, server_info: SERVER_INFO)
detached_request = Envelope.classify(
  "jsonrpc" => "2.0", "id" => "d1", "method" => "tools/call",
  "params" => {
    "name" => "progress",
    "arguments" => {
      "ops" => [
        { "op" => "progress", "value" => 1 },
        { "op" => "invalid", "kind" => "nan" }
      ],
      "label" => "direct"
    },
    "_meta" => { "progressToken" => "detached-tok" }
  }
)
detached_outcome = detached_dispatch.handle_classified(detached_request)
assert_equal(AotMCP::Protocol::Boundary::Reply, detached_outcome.class, "detached direct reply")
detached_reply = JSON.parse(detached_outcome.json)
assert_equal("d1", detached_reply["id"], "detached reply id")
assert_equal("progress:direct", detached_reply["result"]["content"][0]["text"], "detached reply content")
assert_equal(1, detached_handler.contexts.length, "detached context passed once")
detached_ctx = detached_handler.contexts[0]
assert_equal("d1", detached_ctx.request_id, "detached request_id reflects request")
assert_equal(true, detached_ctx.request_id.frozen?, "detached request_id frozen copy")
assert_equal("detached-tok", detached_ctx.progress_token, "detached progress_token reflects request")
assert_equal(true, detached_ctx.progress_token.frozen?, "detached token frozen copy")
assert_equal([false], detached_handler.returns, "detached valid progress returns false")
assert_equal([:argument_error], detached_handler.errors, "detached invalid progress still raises")

# Detached no-request/legacy behavior remains valid; no writer exists.
detached_no_token_request = Envelope::classify(
  "jsonrpc" => "2.0", "id" => 9, "method" => "tools/call",
  "params" => { "name" => "progress", "arguments" => { "ops" => [], "label" => "notoken" } }
)
detached_outcome = detached_dispatch.handle_classified(detached_no_token_request)
assert_equal(AotMCP::Protocol::Boundary::Reply, detached_outcome.class, "detached no-token reply")
assert_equal(nil, detached_handler.contexts[1].progress_token, "detached no-token token nil")
assert_equal(9, detached_handler.contexts[1].request_id, "detached integer request id")

# Detached context without a token still validates the output bound
# before returning false (try_progress records an ArgumentError).
detached_over_handler = ScriptedProgressHandler.new
detached_over_registry = Registry.new
detached_over_registry.register(progress_metadata("progress"), detached_over_handler)
detached_over_registry.seal
detached_over_dispatch = Dispatch.new(registry: detached_over_registry, server_info: SERVER_INFO)
detached_over_request = Envelope::classify(
  "jsonrpc" => "2.0", "id" => "d-over", "method" => "tools/call",
  "params" => {
    "name" => "progress",
    "arguments" => {
      "ops" => [{ "op" => "try_progress", "value" => 1,
                  "message_len" => MAX_OUTPUT_BYTES }],
      "label" => "detached-over"
    }
  }
)
detached_over_outcome = detached_over_dispatch.handle_classified(detached_over_request)
assert_equal(AotMCP::Protocol::Boundary::Reply, detached_over_outcome.class,
             "detached over-bound direct reply")
detached_over_reply = JSON.parse(detached_over_outcome.json)
assert_equal("d-over", detached_over_reply["id"], "detached over-bound reply id")
assert_equal("progress:detached-over", detached_over_reply["result"]["content"][0]["text"],
             "detached over-bound handler continued after caught error")
assert_equal(nil, detached_over_handler.contexts[0].progress_token, "detached over-bound no token")
assert_equal([:argument_error], detached_over_handler.errors,
             "detached over-bound message raises ArgumentError")
assert_equal([], detached_over_handler.returns, "detached over-bound emits nothing")

puts "progress: PASS"

