# frozen_string_literal: true

# Product contract test for issue #118 (v0.2.0-G): cooperative
# cancellation, handler deadline and interleaved input handling for the
# opt-in :bounded execution mode plus additive :sync deadline/cancellation
# context semantics from ADR 0012. Authored from the 2025-11-25
# cancellation/ping/progress/stdio contract and ADR 0012; runs on CRuby
# and compiles/runs under the pinned Spinel on both native targets.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/aot_mcp"

Server = AotMCP::Server
Envelope = AotMCP::Protocol::Envelope
Boundary = AotMCP::Protocol::Boundary
Tracker = AotMCP::Session::RequestTracker
BoundedTracker = AotMCP::Session::BoundedRequestTracker
MAX_OUTPUT_BYTES = AotMCP::Transport::Stdio::MAX_OUTPUT_BYTES

SERVER_INFO = { "name" => "bounded-test", "version" => "0.1.0" }.freeze

def bt_now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

class BoundedRecordingOutput
  attr_reader :write_attempts, :writes, :flushes
  attr_accessor :fail_on_write, :fail_on_flush, :short_write

  def initialize
    @mutex = Mutex.new
    @cv = ConditionVariable.new
    @writes = []
    @write_attempts = 0
    @flushes = 0
    @fail_on_write = nil
    @fail_on_flush = nil
    @short_write = false
    @gate_attempt = nil
    @gate_open = true
    @gate_engaged = false
    @gate_mutex = Mutex.new
    @gate_cv = ConditionVariable.new
  end

  def gate_on_write(attempt)
    @gate_mutex.synchronize do
      @gate_attempt = attempt
      @gate_open = false
      @gate_engaged = false
    end
    nil
  end

  def release_gate
    @gate_mutex.synchronize do
      @gate_open = true
      @gate_cv.broadcast
    end
    nil
  end

  def wait_gate_engaged(timeout = 5.0)
    deadline = bt_now + timeout
    @gate_mutex.synchronize do
      while !@gate_engaged
        remaining = deadline - bt_now
        raise "bounded output gate timeout" if remaining <= 0.0
        @gate_cv.wait(@gate_mutex, remaining)
      end
    end
    nil
  end

  def write(data)
    attempt = nil
    fail = false
    short = false
    @mutex.synchronize do
      @write_attempts += 1
      attempt = @write_attempts
      fail = !@fail_on_write.nil? && @fail_on_write == attempt
      short = @short_write
    end
    @gate_mutex.synchronize do
      if !@gate_attempt.nil? && @gate_attempt == attempt
        @gate_engaged = true
        @gate_cv.broadcast
        while !@gate_open
          @gate_cv.wait(@gate_mutex)
        end
      end
    end
    raise IOError, "injected bounded write failure" if fail
    return data.bytesize - 1 if short

    @mutex.synchronize do
      @writes << String.new(data)
      @cv.broadcast
    end
    data.bytesize
  end

  def flush
    fail = false
    @mutex.synchronize do
      @flushes += 1
      fail = !@fail_on_flush.nil? && @fail_on_flush == @flushes
    end
    raise IOError, "injected bounded flush failure" if fail
    nil
  end

  def wait_writes(count, timeout = 5.0)
    deadline = bt_now + timeout
    result = nil
    @mutex.synchronize do
      while @writes.length < count
        remaining = deadline - bt_now
        raise "bounded output write timeout (have #{@writes.length}, want #{count})" if remaining <= 0.0
        @cv.wait(@mutex, remaining)
      end
      result = @writes.dup
    end
    result
  end

  def snapshot
    result = nil
    @mutex.synchronize do
      result = @writes.dup
    end
    result
  end
end

class ScriptedBoundedHandler
  attr_reader :started, :finished, :release_queue, :contexts, :calls,
              :progress_returns, :rescued

  def initialize
    @started = Queue.new
    @finished = Queue.new
    @release_queue = Queue.new
    @contexts = []
    @calls = 0
    @progress_returns = []
    @rescued = []
  end

  def release
    @release_queue << true
    nil
  end

  def call(arguments, context)
    @calls += 1
    @contexts << context
    mode = arguments["mode"]
    if mode == "wait_cancel"
      @started << context
      until context.cancelled?
        sleep 0.001
      end
      @finished << context.cancelled?
      { "content" => [{ "type" => "text", "text" => "cancelled-return" }] }
    elsif mode == "wait_cancel_raise"
      @started << context
      until context.cancelled?
        sleep 0.001
      end
      raise RuntimeError, "SECRET-CANCELLED-RAISE"
    elsif mode == "wait_cancel_and_deadline"
      @started << context
      until context.cancelled? && context.deadline_exceeded?
        sleep 0.001
      end
      @finished << [context.cancelled?, context.deadline_exceeded?]
      { "content" => [{ "type" => "text", "text" => "cancelled-and-deadline" }] }
    elsif mode == "progress_then_wait_cancel"
      @started << context
      @progress_returns << context.progress(1, total: 3, message: "before")
      until context.cancelled?
        sleep 0.001
      end
      @finished << context.cancelled?
      { "content" => [{ "type" => "text", "text" => "cancelled-after-progress" }] }
    elsif mode == "wait_release"
      @started << context
      @release_queue.pop
      @finished << context.cancelled?
      text = "released:#{arguments["label"]}:cancelled=#{context.cancelled?}"
      { "content" => [{ "type" => "text", "text" => text }] }
    elsif mode == "release_then_progress"
      @started << context
      @release_queue.pop
      @finished << context.cancelled?
      accepted = context.progress(5, total: 10, message: "after-release")
      @progress_returns << accepted
      { "content" => [{ "type" => "text", "text" => "released-progress" }] }
    elsif mode == "deadline_wait"
      @started << context
      until context.deadline_exceeded?
        sleep 0.001
      end
      @finished << context.deadline_exceeded?
      { "content" => [{ "type" => "text", "text" => "deadline-wait-result" }] }
    elsif mode == "deadline_wait_raise"
      @started << context
      until context.deadline_exceeded?
        sleep 0.001
      end
      raise RuntimeError, "SECRET-DEADLINE-RAISE"
    elsif mode == "progress_fail_rescue"
      @started << context
      begin
        accepted = context.progress(1, total: 2)
        @progress_returns << accepted
      rescue AotMCP::Transport::Stdio::WriteFailure
        @rescued << :write_failure
      end
      @finished << context.cancelled?
      { "content" => [{ "type" => "text", "text" => "rescued-progress-failure" }] }
    elsif mode == "record_context"
      @started << context
      @finished << {
        "request_id" => context.request_id,
        "progress_token" => context.progress_token,
        "cancelled" => context.cancelled?,
        "deadline_at" => context.deadline_at,
        "deadline_exceeded" => context.deadline_exceeded?
      }
      { "content" => [{ "type" => "text", "text" => "recorded:#{arguments["label"]}" }] }
    elsif mode == "oversize"
      @started << context
      @finished << true
      { "content" => [{ "type" => "text", "text" => "z" * (MAX_OUTPUT_BYTES + 100) }] }
    else
      @started << context
      @finished << context.cancelled?
      { "content" => [{ "type" => "text", "text" => "default:#{arguments["label"]}" }] }
    end
  end
end

class SimpleNoDeadlineHandler
  attr_reader :contexts

  def initialize
    @contexts = []
  end

  def call(arguments, context)
    @contexts << context
    { "content" => [{ "type" => "text", "text" => "nodeadline:#{arguments["label"]}" }] }
  end
end

class TinyDeadlineProbeHandler
  attr_reader :calls, :contexts

  def initialize
    @calls = 0
    @contexts = []
  end

  def call(arguments, context)
    @calls += 1
    @contexts << context
    { "content" => [{ "type" => "text", "text" => "invoked" }] }
  end
end

class PlainLineInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @bytes.force_encoding(Encoding::BINARY)
    @offset = 0
  end

  def readpartial(max_bytes)
    raise EOFError, "end of input" if @offset >= @bytes.bytesize
    remaining = @bytes.bytesize - @offset
    size = remaining < max_bytes ? remaining : max_bytes
    chunk = @bytes.slice(@offset, size)
    @offset += size
    chunk
  end
end

class FailingAfterBytesInput
  def initialize(bytes)
    @bytes = String.new(bytes)
    @bytes.force_encoding(Encoding::BINARY)
    @offset = 0
  end

  def readpartial(max_bytes)
    if @offset < @bytes.bytesize
      remaining = @bytes.bytesize - @offset
      size = remaining < max_bytes ? remaining : max_bytes
      chunk = @bytes.slice(@offset, size)
      @offset += size
      return chunk
    end
    raise IOError, "injected bounded read failure"
  end
end

class FakeContextWriter
  attr_reader :messages

  def initialize
    @messages = []
  end

  def write_message(message)
    @messages << String.new(message)
    nil
  end
end

class BoundedAdmissionProbeServer < Server
  public :bounded_handle_request, :bounded_serve_call
end

class GateTransport
  attr_reader :writes

  def initialize
    @mutex = Mutex.new
    @cv = ConditionVariable.new
    @writes = []
    @entered = 0
    @release = false
  end

  def write_message(message)
    @mutex.synchronize do
      @writes << String.new(message)
      @entered += 1
      @cv.broadcast
      while !@release
        @cv.wait(@mutex)
      end
    end
    nil
  end

  def wait_entered(count, timeout = 5.0)
    deadline = bt_now + timeout
    @mutex.synchronize do
      while @entered < count
        remaining = deadline - bt_now
        raise "gate transport timeout" if remaining <= 0.0
        @cv.wait(@mutex, remaining)
      end
    end
    nil
  end

  def release_all
    @mutex.synchronize do
      @release = true
      @cv.broadcast
    end
    nil
  end
end

class EchoBoundedWriterTransport
  attr_reader :writes

  def initialize
    @writes = []
  end

  def write_message(message)
    @writes << String.new(message)
    nil
  end
end

def bt_metadata(name)
  {
    "name" => name,
    "description" => "Bounded execution test tool",
    "inputSchema" => {
      "type" => "object",
      "required" => ["mode"],
      "properties" => {
        "mode" => { "type" => "string" },
        "label" => { "type" => "string" }
      }
    }
  }.freeze
end

def bt_frame(hash)
  JSON.generate(hash) + "\n"
end

def bt_init(id = 1)
  bt_frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "bounded-test", "version" => "1.0" }
    }
  )
end

def bt_initialized
  bt_frame("jsonrpc" => "2.0", "method" => "notifications/initialized")
end

def bt_ping(id, params = :absent)
  hash = { "jsonrpc" => "2.0", "id" => id, "method" => "ping" }
  hash["params"] = params unless params == :absent
  bt_frame(hash)
end

def bt_call(id, name, arguments, token = :absent)
  params = { "name" => name, "arguments" => arguments }
  params["_meta"] = { "progressToken" => token } unless token == :absent
  bt_frame("jsonrpc" => "2.0", "id" => id, "method" => "tools/call", "params" => params)
end

def bt_cancel(request_id, reason = nil)
  params = { "requestId" => request_id }
  params["reason"] = reason unless reason.nil?
  bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled", "params" => params)
end

def bt_server(handler, name = "tool", execution: :bounded, handler_deadline: nil)
  server = Server.new(
    server_info: SERVER_INFO,
    execution: execution,
    handler_deadline: handler_deadline
  )
  server.register(bt_metadata(name), handler)
  server.seal
  server
end

def bt_open(server, output)
  input_r, input_w = IO.pipe
  done = Queue.new
  thread = Thread.new do
    status = server.serve_stdio(input: input_r, output: output)
    input_r.close
    done << status
  end
  [thread, done, input_w]
end

def bt_wait(thread, done, input_w, expected_status, close_input: true, timeout: 5.0)
  if close_input
    begin
      input_w.close
    rescue IOError
      nil
    end
  end
  ready = thread.join(timeout)
  raise "bounded server thread did not finish within #{timeout}s" if ready.nil?
  status = done.pop
  begin
    input_w.close
  rescue IOError
    nil
  end
  assert_equal(expected_status, status, "bounded serve_stdio status")
  status
end

def bt_clean_lines(writes, label)
  i = 0
  while i < writes.length
    write = writes[i]
    assert(write.bytesize > 1, "#{label}: write #{i} nonempty")
    assert_equal("\n", write.slice(write.bytesize - 1, 1), "#{label}: write #{i} trailing LF")
    assert_equal(write.bytesize - 1, write.index("\n"), "#{label}: write #{i} single LF")
    i += 1
  end
  nil
end

def bt_parsed(writes, label)
  bt_clean_lines(writes, label)
  out = []
  i = 0
  while i < writes.length
    out << JSON.parse(writes[i])
    i += 1
  end
  out
end

def bt_reply_for(parsed, id, label)
  matches = []
  parsed.each do |msg|
    if msg.key?("id") && msg["id"] == id && (msg.key?("result") || msg.key?("error"))
      matches << msg
    end
  end
  assert_equal(1, matches.length, "#{label}: exactly one terminal reply for id")
  matches[0]
end

def bt_assert_deadline_result(reply, id, label)
  assert_equal(id, reply["id"], "#{label}: exact id")
  assert_equal(false, reply.key?("error"), "#{label}: result channel")
  assert_equal(true, reply["result"]["isError"], "#{label}: isError true")
  assert_equal([{ "type" => "text", "text" => Boundary::DEADLINE_ERROR_TEXT }],
               reply["result"]["content"], "#{label}: fixed deadline content")
  assert_equal(false, reply["result"].key?("structuredContent"), "#{label}: no structuredContent")
  assert_equal(false, reply["result"].key?("_meta"), "#{label}: no _meta")
  assert_equal(false, reply["result"].key?("data"), "#{label}: no data")
  reply
end

def bt_assert_error(reply, code, id, label)
  assert_equal(code, reply["error"]["code"], "#{label}: error code")
  assert_equal(id, reply["id"], "#{label}: exact id")
  assert_equal(false, reply["error"].key?("data"), "#{label}: no error data")
  assert_equal(false, reply.key?("result"), "#{label}: no result member")
  reply
end

def bt_result_text(reply)
  reply["result"]["content"][0]["text"]
end

# --- configuration validation and v0.1.x :sync default regression -----

assert_raises(ArgumentError, "execution string rejected eagerly") do
  Server.new(server_info: SERVER_INFO, execution: "bounded")
end
assert_raises(ArgumentError, "unknown execution symbol rejected eagerly") do
  Server.new(server_info: SERVER_INFO, execution: :other)
end
assert_raises(ArgumentError, "nil execution rejected eagerly") do
  Server.new(server_info: SERVER_INFO, execution: nil)
end
[0, -1, 0.0, -0.25, Float::NAN, Float::INFINITY, -Float::INFINITY, 10**309, 10**400, "0.1", true, false, [], {}].each do |bad|
  assert_raises(ArgumentError, "invalid handler_deadline rejected eagerly") do
    Server.new(server_info: SERVER_INFO, handler_deadline: bad)
  end
end
assert_equal(false, Server.new(server_info: SERVER_INFO, handler_deadline: 2).sealed?, "valid integer deadline accepted")
assert_equal(false, Server.new(server_info: SERVER_INFO, handler_deadline: 0.25).sealed?, "valid float deadline accepted")
assert_equal(false, Server.new(server_info: SERVER_INFO).sealed?, "default :sync server constructed")

assert_equal(1, Server::MAX_HANDLER_SLOTS, "one handler slot bound")
assert_equal(2, Server::MAX_ACTIVE_REQUESTS, "two active request bound")
assert_equal(64, Server::MAX_OUTBOUND_QUEUE, "outbound queue bound 64")
assert_equal(2, BoundedTracker::MAX_ACTIVE_REQUESTS, "bounded tracker active bound")

# :sync default regression: cancellation and ping queued behind a blocked
# handler are not observed until the handler returns; cancellation is then
# stale/silent and the call reply stands (v0.1.x timing limit preserved).
sync_handler = ScriptedBoundedHandler.new
sync_server = bt_server(sync_handler, "tool", execution: :sync, handler_deadline: 3600)
sync_output = BoundedRecordingOutput.new
sync_thread, sync_done, sync_in = bt_open(sync_server, sync_output)
sync_in.write(bt_init(1) + bt_initialized)
sync_in.write(bt_call(2, "tool", { "mode" => "wait_release", "label" => "sync" }))
sync_ctx = sync_handler.started.pop
assert_equal(true, sync_ctx.deadline_at.is_a?(Float), "sync configured deadline_at is Float")
assert_equal(false, sync_ctx.deadline_exceeded?, "sync configured deadline not yet exceeded")
assert_equal(false, sync_ctx.cancelled?, "sync handler cancellation not observed while running")
sync_in.write(bt_ping(3) + bt_cancel(2))
assert_equal(1, sync_output.snapshot.length, "sync ping stays unread behind blocked handler")
sync_handler.release
bt_wait(sync_thread, sync_done, sync_in, 0)
sync_writes = sync_output.snapshot
assert_equal(3, sync_writes.length, "sync delayed ping after handler reply; cancellation stale silent")
sync_parsed = bt_parsed(sync_writes, "sync regression")
bt_reply_for(sync_parsed, 1, "sync init")
call_reply = bt_reply_for(sync_parsed, 2, "sync call reply stands")
assert_equal("released:sync:cancelled=false", bt_result_text(call_reply), "sync handler saw no cancellation")
bt_reply_for(sync_parsed, 3, "sync delayed ping")
assert_equal(false, sync_ctx.cancelled?, "sync retained context cancelled? false")
assert_equal(false, sync_handler.finished.pop, "sync finished cancelled false")
assert_equal(false, sync_ctx.progress(1), "sync retained context progress inert")

# --- :sync cooperative deadline contract ------------------------------

sync_tiny_handler = TinyDeadlineProbeHandler.new
sync_tiny_server = bt_server(sync_tiny_handler, "tool", execution: :sync, handler_deadline: 0.000001)
sync_tiny_output = BoundedRecordingOutput.new
sync_tiny_r, sync_tiny_w = IO.pipe
sync_tiny_done = Queue.new
sync_tiny_thread = Thread.new do
  status = sync_tiny_server.serve_stdio(input: sync_tiny_r, output: sync_tiny_output)
  sync_tiny_r.close
  sync_tiny_done << status
end
task_hash = {
  "jsonrpc" => "2.0", "id" => 5, "method" => "tools/call",
  "params" => { "name" => "tool", "arguments" => { "mode" => "x" }, "task" => { "ttl" => 1 } }
}
invalid_params_hash = {
  "jsonrpc" => "2.0", "id" => 6, "method" => "tools/call",
  "params" => { "name" => 5, "arguments" => { "mode" => "x" } }
}
bad_token_hash = {
  "jsonrpc" => "2.0", "id" => 7, "method" => "tools/call",
  "params" => {
    "name" => "tool", "arguments" => { "mode" => "x" },
    "_meta" => { "progressToken" => 1.5 }
  }
}
sync_tiny_w.write(
  bt_init(1) +
    bt_call(2, "tool", { "mode" => "x" }) +
    bt_call(3, "missing", { "mode" => "x" }) +
    bt_call(4, "tool", {}) +
    bt_frame(task_hash) +
    bt_frame(invalid_params_hash) +
    bt_frame(bad_token_hash) +
    bt_init(8) +
    bt_ping(9)
)
bt_wait(sync_tiny_thread, sync_tiny_done, sync_tiny_w, 0)
sync_tiny_parsed = bt_parsed(sync_tiny_output.snapshot, "sync tiny deadline")
assert_equal(0, sync_tiny_handler.calls, "pre-invoke expired deadline never invokes handler")
bt_assert_deadline_result(bt_reply_for(sync_tiny_parsed, 2, "sync pre-invoke deadline"), 2, "sync pre-invoke deadline")
bt_assert_error(bt_reply_for(sync_tiny_parsed, 3, "sync unknown tool"), -32_602, 3, "unknown tool channel")
schema_reply = bt_reply_for(sync_tiny_parsed, 4, "sync schema invalid")
assert_equal(true, schema_reply["result"]["isError"], "schema invalid in-band isError")
assert(bt_result_text(schema_reply).start_with?("Invalid arguments for tool tool:"),
       "schema invalid pinned argument text")
assert_equal(false, bt_result_text(schema_reply) == Boundary::DEADLINE_ERROR_TEXT,
             "schema invalid not replaced by deadline")
bt_assert_error(bt_reply_for(sync_tiny_parsed, 5, "sync task"), -32_602, 5, "task-augmented channel")
bt_assert_error(bt_reply_for(sync_tiny_parsed, 6, "sync invalid params"), -32_602, 6, "invalid params channel")
bt_assert_error(bt_reply_for(sync_tiny_parsed, 7, "sync bad token"), -32_602, 7, "bad token channel")
dup_init = bt_reply_for(sync_tiny_parsed, 8, "duplicate init with deadline")
assert_equal(-32_600, dup_init["error"]["code"], "duplicate initialize channel pinned")
assert_equal("Server already initialized", dup_init["error"]["message"], "duplicate initialize message pinned")
ping_reply = bt_reply_for(sync_tiny_parsed, 9, "sync ping with deadline")
assert_equal({}, ping_reply["result"], "ping result unaffected by deadline")

# Sync post-invoke expiry replaces both normal result and handler error.
sync_post_handler = ScriptedBoundedHandler.new
sync_post_server = bt_server(sync_post_handler, "tool", execution: :sync, handler_deadline: 0.01)
sync_post_output = BoundedRecordingOutput.new
sync_post_r, sync_post_w = IO.pipe
sync_post_done = Queue.new
sync_post_thread = Thread.new do
  status = sync_post_server.serve_stdio(input: sync_post_r, output: sync_post_output)
  sync_post_r.close
  sync_post_done << status
end
sync_post_w.write(
  bt_init(1) +
    bt_call(2, "tool", { "mode" => "deadline_wait", "label" => "normal" }) +
    bt_call(3, "tool", { "mode" => "deadline_wait_raise", "label" => "raise" }) +
    bt_ping(5)
)
bt_wait(sync_post_thread, sync_post_done, sync_post_w, 0)
sync_post_parsed = bt_parsed(sync_post_output.snapshot, "sync post-deadline")
bt_assert_deadline_result(bt_reply_for(sync_post_parsed, 2, "sync post deadline result"), 2, "sync post deadline normal")
bt_assert_deadline_result(bt_reply_for(sync_post_parsed, 3, "sync post deadline raise"), 3, "sync post deadline raise")
bt_reply_for(sync_post_parsed, 5, "sync ping after deadline outcomes")
assert_equal(false, sync_post_output.snapshot.join.include?("SECRET-DEADLINE-RAISE"),
             "handler error internals never reach wire")
ctx_before = sync_post_handler.contexts[0]
assert_equal(true, ctx_before.deadline_at.is_a?(Float), "configured deadline_at is Float")
assert_equal(2, sync_post_handler.calls, "two sync handler invocations")

# Sync context with deadline: query/record values and retained deadline.
sync_query_handler = SimpleNoDeadlineHandler.new
sync_query_server = bt_server(sync_query_handler, "tool", execution: :sync, handler_deadline: 3600)
sync_query_output = BoundedRecordingOutput.new
before = bt_now
status = sync_query_server.serve_stdio(
  input: PlainLineInput.new(bt_init(1) + bt_call(2, "tool", { "mode" => "x", "label" => "q" })),
  output: sync_query_output
)
assert_equal(0, status, "sync query session status")
query_parsed = bt_parsed(sync_query_output.snapshot, "sync query")
assert_equal("nodeadline:q", bt_result_text(bt_reply_for(query_parsed, 2, "sync query")),
             "sync query result")
query_ctx = sync_query_handler.contexts[0]
assert_equal(true, query_ctx.deadline_at.is_a?(Float), "deadline_at Float when configured")
assert(query_ctx.deadline_at >= before + 3600, "deadline_at fixed from monotonic start + seconds")
assert_equal(false, query_ctx.deadline_exceeded?, "configured deadline not expired immediately")
assert_equal(2, query_ctx.request_id, "query context request id")
assert_equal(nil, query_ctx.progress_token, "query context token nil")
assert_equal(false, query_ctx.cancelled?, "normal completion cancelled? false")

# No-deadline context retains nil deadline_at and false query.
nodeadline_handler = SimpleNoDeadlineHandler.new
nodeadline_server = bt_server(nodeadline_handler, "tool", execution: :sync, handler_deadline: nil)
nodeadline_output = BoundedRecordingOutput.new
nodeadline_status = nodeadline_server.serve_stdio(
  input: PlainLineInput.new(bt_init(1) + bt_call(2, "tool", { "mode" => "x", "label" => "n" })),
  output: nodeadline_output
)
assert_equal(0, nodeadline_status, "no-deadline session status")
nd_ctx = nodeadline_handler.contexts[0]
assert_equal(nil, nd_ctx.deadline_at, "no-deadline context deadline_at nil")
assert_equal(false, nd_ctx.deadline_exceeded?, "no-deadline query false")
assert_equal(false, nd_ctx.cancelled?, "no-deadline cancelled? false")

# --- direct HandlerContext terminal selection/race determinism --------

normal_json = "{\"normal\":true}"
deadline_json = "{\"deadline\":true}"
past = bt_now - 0.01
direct_writer = FakeContextWriter.new
ctx = AotMCP::HandlerContext.new(
  request_id: 1, progress_token: nil, writer: direct_writer, deadline_at: past
)
ctx.mark_handler_execution!
outcome = ctx.commit_terminal_sync(normal_json, deadline_json)
assert_equal(:written, outcome, "direct expired terminal writes deadline")
assert_equal([deadline_json], direct_writer.messages, "direct expired terminal selects deadline outcome")
assert_equal(true, ctx.deadline_exceeded?, "direct expired retained context query true")
assert_equal(past, ctx.deadline_at, "direct expired retained deadline immutable")
assert_equal(false, ctx.request_cancellation, "cancellation after commit is stale")
assert_equal(false, ctx.cancelled?, "cancellation after commit leaves retained cancelled false")

direct_writer2 = FakeContextWriter.new
ctx2 = AotMCP::HandlerContext.new(
  request_id: "c2", progress_token: "tok", writer: direct_writer2, deadline_at: past
)
# No handler-execution mark: pre-handler outcome must not be replaced.
outcome2 = ctx2.commit_terminal_sync(normal_json, deadline_json)
assert_equal(:written, outcome2, "pre-handler terminal writes normal")
assert_equal([normal_json], direct_writer2.messages, "pre-handler outcome not replaced by deadline")

direct_writer3 = FakeContextWriter.new
ctx3 = AotMCP::HandlerContext.new(
  request_id: 3, progress_token: nil, writer: direct_writer3, deadline_at: past
)
ctx3.mark_handler_execution!
assert_equal(true, ctx3.request_cancellation, "direct cancellation before commit sets flag")
assert_equal(true, ctx3.cancelled?, "direct cancelled? true before commit")
outcome3 = ctx3.commit_terminal_sync(normal_json, deadline_json)
assert_equal(:suppressed, outcome3, "cancellation before commit suppresses deadline too")
assert_equal(0, direct_writer3.messages.length, "suppressed cancellation writes zero bytes")
assert_equal(false, ctx3.request_cancellation, "duplicate cancellation after suppression false")

direct_writer4 = FakeContextWriter.new
ctx4 = AotMCP::HandlerContext.new(
  request_id: 4, progress_token: nil, writer: direct_writer4, deadline_at: nil
)
outcome4 = ctx4.commit_terminal_sync(normal_json, deadline_json)
assert_equal(:written, outcome4, "no-deadline direct normal write")
assert_equal([normal_json], direct_writer4.messages, "no-deadline direct normal envelope")
assert_equal(false, ctx4.deadline_exceeded?, "direct no-deadline query false")

# Result committed before expiry stands: direct future deadline with
# reached handler execution still commits the normal envelope, and the
# retained context keeps its immutable future deadline/query without write.
future_deadline = bt_now + 3600.0
future_writer = FakeContextWriter.new
future_ctx = AotMCP::HandlerContext.new(
  request_id: 41, progress_token: nil, writer: future_writer, deadline_at: future_deadline
)
future_ctx.mark_handler_execution!
assert_equal(false, future_ctx.deadline_exceeded?, "future deadline not expired")
assert_equal(:written, future_ctx.commit_terminal_sync(normal_json, deadline_json),
             "normal result committed before expiry")
assert_equal([normal_json], future_writer.messages, "normal envelope selected before expiry")
assert_equal(future_deadline, future_ctx.deadline_at, "future deadline retained immutable")
assert_equal(false, future_ctx.deadline_exceeded?, "retained future deadline query false")
assert_equal(1, future_writer.messages.length, "retained deadline query writes nothing")

# Direct HandlerContext deadline construction rejects Integer values whose
# Float conversion is non-finite.
assert_raises(ArgumentError, "direct deadline outside Float range rejected") do
  AotMCP::HandlerContext.new(
    request_id: 5, progress_token: nil, writer: FakeContextWriter.new,
    deadline_at: 10**400
  )
end

# Progress output-bound validation runs before active-token/inactive/
# detached short-circuit: over-bound arguments raise ArgumentError with
# zero writes on an active no-token context, a closed token context and a
# detached context, while valid no-token/detached calls still return false.
overbound_message = "x" * (MAX_OUTPUT_BYTES + 1)
active_no_token_writer = FakeContextWriter.new
active_no_token = AotMCP::HandlerContext.new(
  request_id: 5, progress_token: nil, writer: active_no_token_writer,
  deadline_at: nil, bounded: false
)
assert_equal(false, active_no_token.progress(1), "active no-token valid progress false")
assert_raises(ArgumentError, "active no-token over-bound progress raises") do
  active_no_token.progress(1, message: overbound_message)
end
assert_equal(0, active_no_token_writer.messages.length, "active no-token over-bound writes nothing")
closed_token = AotMCP::HandlerContext.new(
  request_id: 6, progress_token: "closed-tok", writer: FakeContextWriter.new,
  deadline_at: nil, bounded: false
)
assert_equal(:written, closed_token.commit_terminal_sync(normal_json, deadline_json),
             "closed token context commits before over-bound check")
assert_raises(ArgumentError, "inactive/closed token context over-bound progress raises") do
  closed_token.progress(1, message: overbound_message)
end
detached_no_token = AotMCP::HandlerContext.new(
  request_id: nil, progress_token: nil, writer: nil
)
assert_equal(false, detached_no_token.progress(1), "detached no-token valid progress false")
assert_raises(ArgumentError, "detached no-token over-bound progress raises") do
  detached_no_token.progress(1, message: overbound_message)
end

# --- direct bounded request-tracker bounds/accounting -----------------

bt_tracker = BoundedTracker.new
req_control = Envelope::Request.new(id: "ctl", method_name: "ping", params: nil)
req_handler = Envelope::Request.new(id: 7, method_name: "tools/call", params: nil)
req_third = Envelope::Request.new(id: 8, method_name: "tools/list", params: nil)
assert_equal(Tracker::Recorded, bt_tracker.record(req_control).class, "bounded track control record")
assert_equal(Tracker::Started, bt_tracker.start(req_control).class, "bounded track control start")
assert_equal(Tracker::Rejected, bt_tracker.record(req_control).class, "bounded track duplicate active rejected")
assert_equal(Tracker::Recorded, bt_tracker.record(req_handler).class, "bounded track handler record")
dup_pending = bt_tracker.record(Envelope::Request.new(id: 7, method_name: "tools/call", params: nil))
assert_equal(Tracker::Rejected, dup_pending.class, "bounded track duplicate pending rejected")
assert_equal(-32_600, dup_pending.code, "bounded track duplicate pending -32600")
assert_equal(7, dup_pending.id, "bounded track duplicate pending exact id")
assert_equal(Tracker::Started, bt_tracker.start(req_handler, progress_token: "t").class,
             "bounded track second active handler start")
assert_equal(2, bt_tracker.active_count, "bounded tracker holds two active records")
bound_third = bt_tracker.record(req_third)
assert_equal(Tracker::Rejected, bound_third.class, "bounded active limit rejects distinct request")
assert_equal(-32_600, bound_third.code, "bounded active limit -32600")
assert_equal(8, bound_third.id, "bounded active limit exact id")
assert_equal(2, bt_tracker.active_count, "bounded active limit leaves existing active records")
assert_equal(false, bt_tracker.pending?, "bounded active limit leaves no pending state")
cancel_handler = Envelope::Notification.new(
  method_name: "notifications/cancelled", params: { "requestId" => 7 }
)
observed = bt_tracker.route_notification(cancel_handler)
assert_equal(Tracker::CancellationObserved, observed.class, "bounded tracker exact id cancellation")
assert_equal(7, observed.active.id, "bounded tracker cancellation carries active record")
dup_observed = bt_tracker.route_notification(cancel_handler)
assert_equal(Tracker::Ignored, dup_observed.class, "bounded tracker duplicate cancellation ignored")
mismatch = Envelope::Notification.new(
  method_name: "notifications/cancelled", params: { "requestId" => "7" }
)
assert_equal(Tracker::Ignored, bt_tracker.route_notification(mismatch).class,
             "bounded tracker string/integer mismatch ignored")
assert_equal(true, bt_tracker.finish("ctl").active.id == "ctl", "bounded finish control releases once")
assert_equal(Tracker::NotActive, bt_tracker.finish("ctl").class, "bounded second finish no-op")
initialize_req = Envelope::Request.new(id: "i", method_name: "initialize", params: nil)
assert_equal(Tracker::Recorded, bt_tracker.record(initialize_req).class, "bounded track init")
assert_equal(Tracker::Started, bt_tracker.start(initialize_req).class, "bounded start init")
init_cancel = Envelope::Notification.new(
  method_name: "notifications/cancelled", params: { "requestId" => "i" }
)
assert_equal(Tracker::Ignored, bt_tracker.route_notification(init_cancel).class,
             "bounded tracker initialize cancellation ignored")
assert_equal(Tracker::Released, bt_tracker.finish(7).class, "bounded finish handler releases")
assert_equal(Tracker::Released, bt_tracker.finish("i").class, "bounded finish init releases")
bt_tracker.close
assert_equal(false, bt_tracker.active?, "bounded tracker close clears active")
assert_equal(false, bt_tracker.pending?, "bounded tracker close clears pending")
assert_equal(true, bt_tracker.closed?, "bounded tracker close terminal")

# Bounded progress-token uniqueness among simultaneously active requests.
token_tracker = BoundedTracker.new
token_handler_req = Envelope::Request.new(id: "h1", method_name: "tools/call", params: nil)
assert_equal(Tracker::Recorded, token_tracker.record(token_handler_req).class, "token tracker handler record")
assert_equal(Tracker::Started, token_tracker.start(token_handler_req, progress_token: "0").class,
             "token tracker handler start with token")
token_control_req = Envelope::Request.new(id: "c1", method_name: "ping", params: nil)
assert_equal(Tracker::Recorded, token_tracker.record(token_control_req).class, "token tracker control record")
collision = token_tracker.start(token_control_req, progress_token: "0")
assert_equal(Tracker::Rejected, collision.class, "bounded token collision rejected")
assert_equal(-32_602, collision.code, "token collision -32602")
assert_equal("c1", collision.id, "token collision exact id")
assert_equal("0", token_tracker.active_records[0].progress_token,
             "token collision preserves active handler token")
assert_equal(false, token_tracker.pending?, "token collision consumes pending id")
token_control_req2 = Envelope::Request.new(id: "c2", method_name: "ping", params: nil)
assert_equal(Tracker::Recorded, token_tracker.record(token_control_req2).class,
             "token tracker distinct type control record")
control_zero = token_tracker.start(token_control_req2, progress_token: 0)
assert_equal(Tracker::Started, control_zero.class, "string vs integer token distinct concurrently")
assert_equal(0, control_zero.active.progress_token, "control token exact integer zero")
assert_equal(Tracker::Released, token_tracker.finish("c2").class, "token tracker finish zero control")
assert_equal(Tracker::Released, token_tracker.finish("h1").class, "token tracker finish handler")
token_reuse_req = Envelope::Request.new(id: "h2", method_name: "tools/call", params: nil)
assert_equal(Tracker::Recorded, token_tracker.record(token_reuse_req).class, "token reuse record")
assert_equal(Tracker::Started, token_tracker.start(token_reuse_req, progress_token: "0").class,
             "token reuse after completion permitted")
token_tracker.close

# --- deterministic closing/fatal admission regression guard ----------

# Shadow verdict finding: a buffered tools/call frame handled after the
# connection was marked closing/write_failed must not admit active work or
# enqueue a handler job (INV-EXEC-09 admits no new work).
admission_probe = BoundedAdmissionProbeServer.new(
  server_info: SERVER_INFO, execution: :bounded
)
def bt_empty_bounded_state(dispatch = nil)
  Server::BoundedState.new(
    lifecycle: AotMCP::Session::Lifecycle.new(server_info: SERVER_INFO),
    dispatch: dispatch,
    tracker: BoundedTracker.new,
    transport: nil,
    writer: nil,
    stop_flag: Server::StopFlag.new,
    state_mutex: Mutex.new,
    active_contexts: {},
    job_queue: Queue.new
  )
end

top_state = bt_empty_bounded_state
top_request = Envelope::Request.new(id: "closed-top", method_name: "tools/call", params: nil)
top_state.closing = true
assert_equal(1, admission_probe.bounded_handle_request(top_state, top_request),
             "closing connection rejects buffered request before admission")
assert_equal(false, top_state.tracker.pending?, "closing buffered request occupies no pending slot")
assert_equal(0, top_state.tracker.active_count, "closing buffered request starts no active work")
assert_equal(true, top_state.job_queue.empty?, "closing buffered request enqueues no job")
assert_equal(0, top_state.active_contexts.length, "closing buffered request stores no context")

call_state = bt_empty_bounded_state
call_request = Envelope::Request.new(id: "closed-call", method_name: "tools/call", params: nil)
assert_equal(Tracker::Recorded, call_state.tracker.record(call_request).class,
             "closing serve_call fixture records pending id")
call_state.closing = true
assert_equal(1, admission_probe.bounded_serve_call(call_state, call_request),
             "closing connection rejects tools/call before start/enqueue")
assert_equal(false, call_state.tracker.pending?, "closing serve_call consumes pending id")
assert_equal(0, call_state.tracker.active_count, "closing serve_call starts no active record")
assert_equal(true, call_state.job_queue.empty?, "closing serve_call enqueues no handler job")
assert_equal(0, call_state.active_contexts.length, "closing serve_call stores no context")
assert_equal(false, call_state.handler_active, "closing serve_call does not mark handler active")

failed_state = bt_empty_bounded_state
failed_request = Envelope::Request.new(id: "failed-call", method_name: "tools/call", params: nil)
assert_equal(Tracker::Recorded, failed_state.tracker.record(failed_request).class,
             "fatal write serve_call fixture records pending id")
failed_state.write_failed = true
assert_equal(1, admission_probe.bounded_serve_call(failed_state, failed_request),
             "write-failed connection rejects tools/call before start/enqueue")
assert_equal(false, failed_state.tracker.pending?, "write-failed serve_call consumes pending id")
assert_equal(0, failed_state.tracker.active_count, "write-failed serve_call starts no active record")
assert_equal(true, failed_state.job_queue.empty?, "write-failed serve_call enqueues no job")

# --- bounded writer queue bound, backpressure and drain ordering -------

gate_transport = GateTransport.new
writer = Server::BoundedWriter.new(transport: gate_transport, limit: 2)
writer.start
assert_equal(:enqueued, writer.try_commit("m1"), "writer enqueue m1")
gate_transport.wait_entered(1)
assert_equal(:enqueued, writer.try_commit("m2"), "writer enqueue m2")
assert_equal(:enqueued, writer.try_commit("m3"), "writer enqueue m3 fills bounded queue")
assert_equal(:full, writer.try_commit("m4"), "writer full queue returns backpressure")
producer_started = Queue.new
producer_done = Queue.new
producer = Thread.new do
  producer_started << true
  result = writer.commit_blocking("m4")
  producer_done << result
end
producer_started.pop
assert_equal(true, producer_done.empty?, "blocked producer waits while queue full")
gate_transport.release_all
assert_equal(:enqueued, producer_done.pop, "blocked producer resumes when space frees")
producer.join
writer.finish_drain
writer.join
assert_equal(["m1", "m2", "m3", "m4"], gate_transport.writes,
             "bounded writer preserves FIFO order and complete entries")

drain_transport = EchoBoundedWriterTransport.new
drain_writer = Server::BoundedWriter.new(transport: drain_transport, limit: 4)
drain_writer.start
assert_equal(:enqueued, drain_writer.try_commit("d1"), "drain writer enqueue d1")
assert_equal(:enqueued, drain_writer.try_commit("d2"), "drain writer enqueue d2")
drain_writer.finish_drain
drain_writer.join
assert_equal(["d1", "d2"], drain_transport.writes, "finish_drain drains committed queue in order")

# --- bounded basic session, interleaved control and second-call reject --

basic_handler = ScriptedBoundedHandler.new
basic_server = bt_server(basic_handler, "tool", execution: :bounded)
basic_output = BoundedRecordingOutput.new
basic_thread, basic_done, basic_in = bt_open(basic_server, basic_output)
basic_in.write(bt_init(1))
bt_parsed(basic_output.wait_writes(1), "basic init")
basic_in.write(bt_initialized)
basic_in.write(bt_call(2, "tool", { "mode" => "wait_release", "label" => "a" }))
blocked_ctx = basic_handler.started.pop
assert_equal(nil, blocked_ctx.deadline_at, "bounded no-deadline context deadline_at nil")
basic_in.write(bt_ping(3))
ping_parsed = bt_parsed(basic_output.wait_writes(2), "bounded prompt ping")
ping_reply = bt_reply_for(ping_parsed, 3, "bounded ping during work")
assert_equal({}, ping_reply["result"], "bounded ping empty result")
assert_equal(false, blocked_ctx.cancelled?, "bounded ping does not cancel active work")
basic_in.write(bt_frame("jsonrpc" => "2.0", "id" => 4, "method" => "tools/list"))
list_parsed = bt_parsed(basic_output.wait_writes(3), "bounded tools/list during work")
list_reply = bt_reply_for(list_parsed, 4, "bounded tools/list during work")
assert_equal(["tool"], list_reply["result"]["tools"].map { |t| t["name"] },
             "tools/list control reply during handler work")
assert_equal(false, blocked_ctx.cancelled?, "tools/list control does not cancel handler")
# Second tools/call while handler slot active -> -32600 exact ID, no handler.
basic_in.write(bt_call(5, "tool", { "mode" => "x", "label" => "second" }))
second_parsed = bt_parsed(basic_output.wait_writes(4), "bounded second call rejected")
bt_assert_error(bt_reply_for(second_parsed, 5, "second tools/call"), -32_600, 5,
                "second active tools/call rejected")
assert_equal(1, basic_handler.calls, "second tools/call never invokes handler")
# Duplicate active ID while handler active -> -32600 exact ID unchanged.
basic_in.write(bt_call(2, "tool", { "mode" => "x", "label" => "duplicate" }))
dup_parsed = bt_parsed(basic_output.wait_writes(5), "bounded duplicate active id")
bt_assert_error(bt_reply_for(dup_parsed, 2, "duplicate active id"), -32_600, 2,
                "duplicate active id rejected unchanged")
assert_equal(1, basic_handler.calls, "duplicate active ID no handler invocation")
assert_equal(false, blocked_ctx.cancelled?, "rejected requests leave active work unchanged")
basic_handler.release
released_writes = basic_output.wait_writes(6)
bt_parsed(released_writes, "bounded released call")
released_reply = JSON.parse(released_writes[5])
assert_equal(2, released_reply["id"], "bounded original call reply exact id")
assert_equal(false, released_reply.key?("error"), "bounded original call reply result channel")
assert_equal("released:a:cancelled=false", bt_result_text(released_reply),
             "original handler completes after control/second-call rejections")
assert_equal(false, basic_handler.finished.pop, "original handler cancelled false")
basic_in.write(bt_ping(6))
final_parsed = bt_parsed(basic_output.wait_writes(7), "bounded recovery ping")
bt_reply_for(final_parsed, 6, "bounded recovery ping")
bt_wait(basic_thread, basic_done, basic_in, 0)
assert_equal(7, basic_output.snapshot.length, "bounded basic session write count exact")

# initialize/initialized/ping interleaved while pre-init handler work runs.
preinit_handler = ScriptedBoundedHandler.new
preinit_server = bt_server(preinit_handler, "tool", execution: :bounded)
preinit_output = BoundedRecordingOutput.new
preinit_thread, preinit_done, preinit_in = bt_open(preinit_server, preinit_output)
preinit_in.write(bt_call(1, "tool", { "mode" => "wait_release", "label" => "early" }))
preinit_ctx = preinit_handler.started.pop
preinit_in.write(bt_init(2))
init_parsed = bt_parsed(preinit_output.wait_writes(1), "bounded preinit initialize")
init_reply = bt_reply_for(init_parsed, 2, "initialize while handler active")
assert_equal("2025-11-25", init_reply["result"]["protocolVersion"], "initialize negotiated version")
preinit_in.write(bt_initialized)
preinit_in.write(bt_ping(3))
ping2_parsed = bt_parsed(preinit_output.wait_writes(2), "bounded preinit ping")
bt_reply_for(ping2_parsed, 3, "ping after initialize while handler active")
preinit_handler.release
call2_parsed = bt_parsed(preinit_output.wait_writes(3), "bounded preinit call reply")
assert_equal("released:early:cancelled=false",
             bt_result_text(bt_reply_for(call2_parsed, 1, "preinit call reply")),
             "pre-init handler reply intact")
assert_equal(false, preinit_ctx.cancelled?, "interleaved initialize/ping leaves handler uncancelled")
assert_equal(false, preinit_handler.finished.pop, "preinit handler finished false")
bt_wait(preinit_thread, preinit_done, preinit_in, 0)

# Bounded wire token collision: ping control carrying the active handler
# token is rejected -32602 with exact ID; active handler token unchanged;
# same-type control token still gets prompt ping; after completion reuse ok.
token_wire_handler = ScriptedBoundedHandler.new
token_wire_server = bt_server(token_wire_handler, "tool", execution: :bounded)
token_wire_output = BoundedRecordingOutput.new
tw_thread, tw_done, tw_in = bt_open(token_wire_server, token_wire_output)
tw_in.write(bt_init(1))
bt_parsed(token_wire_output.wait_writes(1), "token wire init")
tw_in.write(bt_call(2, "tool", { "mode" => "wait_release", "label" => "tok" }, "shared"))
tw_ctx = token_wire_handler.started.pop
tw_in.write(bt_ping(3, { "_meta" => { "progressToken" => "shared" } }))
tw_collision = bt_parsed(token_wire_output.wait_writes(2), "wire token collision rejected")
bt_assert_error(bt_reply_for(tw_collision, 3, "colliding ping"), -32_602, 3,
                "bounded ping token collision -32602")
assert_equal(false, tw_ctx.cancelled?, "token collision leaves active handler untouched")
tw_in.write(bt_ping(4))
tw_ok = bt_parsed(token_wire_output.wait_writes(3), "wire token collision ping ok")
assert_equal({}, bt_reply_for(tw_ok, 4, "non-token ping after collision")["result"],
             "normal ping control reply after token collision")
token_wire_handler.release
tw_released = bt_parsed(token_wire_output.wait_writes(4), "wire token collision handler release")
assert_equal("released:tok:cancelled=false",
             bt_result_text(bt_reply_for(tw_released, 2, "handler reply after token collision")),
             "active handler completes after token collision")
assert_equal(false, token_wire_handler.finished.pop, "token collision handler finished false")
bt_wait(tw_thread, tw_done, tw_in, 0)

# --- bounded cancellation suite ---------------------------------------

# Exact integer ID cancellation during work: suppressed reply, state
# released, handler observes cancelled true; recovery and same-ID reuse.
cancel_int_handler = ScriptedBoundedHandler.new
cancel_int_server = bt_server(cancel_int_handler, "tool", execution: :bounded)
cancel_int_output = BoundedRecordingOutput.new
ci_thread, ci_done, ci_in = bt_open(cancel_int_server, cancel_int_output)
ci_in.write(bt_init(1))
bt_parsed(cancel_int_output.wait_writes(1), "cancel int init")
ci_in.write(bt_call(7, "tool", { "mode" => "wait_cancel" }))
ci_ctx = cancel_int_handler.started.pop
assert_equal(false, ci_ctx.cancelled?, "cancel int handler initially not cancelled")
ci_in.write(bt_cancel(7, "user"))
ci_in.write(bt_ping(8))
ci_parsed = bt_parsed(cancel_int_output.wait_writes(2), "cancel int suppressed")
assert_equal(2, ci_parsed.length, "cancelled call suppressed: init + ping only")
bt_reply_for(ci_parsed, 8, "ping after cancellation")
assert_equal(true, cancel_int_handler.finished.pop, "handler observed cancellation for integer id")
assert_equal(true, ci_ctx.cancelled?, "retained context cancelled? true after suppression")
assert_equal(false, ci_ctx.progress(2), "retained cancelled context progress false")
assert_equal(2, cancel_int_output.snapshot.length, "no output after cancelled completion")
assert_equal(7, ci_ctx.request_id, "cancelled context exact integer id")
assert_equal(false, ci_ctx.deadline_exceeded?, "cancelled context no-deadline query false")
bt_wait(ci_thread, ci_done, ci_in, 0)

# String ID cancellation + handler raise: terminal handler error also suppressed.
cancel_raise_handler = ScriptedBoundedHandler.new
cancel_raise_server = bt_server(cancel_raise_handler, "tool", execution: :bounded)
cancel_raise_output = BoundedRecordingOutput.new
cr_thread, cr_done, cr_in = bt_open(cancel_raise_server, cancel_raise_output)
cr_in.write(bt_init(1))
bt_parsed(cancel_raise_output.wait_writes(1), "cancel raise init")
cr_in.write(bt_call("raise-id", "tool", { "mode" => "wait_cancel_raise" }))
cr_ctx = cancel_raise_handler.started.pop
cr_in.write(bt_cancel("raise-id"))
cr_in.write(bt_ping(2))
cr_parsed = bt_parsed(cancel_raise_output.wait_writes(2), "cancel raise suppressed")
bt_reply_for(cr_parsed, 2, "ping after cancelled raise")
assert_equal(false, cancel_raise_output.snapshot.join.include?("SECRET-CANCELLED-RAISE"),
             "cancelled handler raise internals never on wire")
assert_equal(2, cr_parsed.length, "cancelled handler raise suppresses terminal reply")
assert_equal(true, cr_ctx.cancelled?, "cancelled raise context final true")
assert_equal("raise-id", cr_ctx.request_id, "cancelled context exact string id")
bt_wait(cr_thread, cr_done, cr_in, 0)

# Cancellation after completion is stale: reply stands, no state change.
stale_handler = ScriptedBoundedHandler.new
stale_server = bt_server(stale_handler, "tool", execution: :bounded)
stale_output = BoundedRecordingOutput.new
st_thread, st_done, st_in = bt_open(stale_server, stale_output)
st_in.write(bt_init(1))
bt_parsed(stale_output.wait_writes(1), "stale cancel init")
st_in.write(bt_call(9, "tool", { "mode" => "record_context", "label" => "done" }))
st_parsed = bt_parsed(stale_output.wait_writes(2), "stale cancel call reply")
assert_equal("recorded:done", bt_result_text(bt_reply_for(st_parsed, 9, "completed call")),
             "completed call reply stands")
stale_ctx = stale_handler.contexts[0]
assert_equal(false, stale_handler.finished.pop["cancelled"], "completed context cancelled? false")
st_in.write(bt_cancel(9))
st_in.write(bt_ping(10))
stale_after = bt_parsed(stale_output.wait_writes(3), "stale cancel ignored")
bt_reply_for(stale_after, 10, "ping after stale cancellation")
assert_equal(3, stale_after.length, "stale cancellation produces no reply/state")
assert_equal(false, stale_ctx.cancelled?, "normal completion never flips cancelled true")
assert_equal(false, stale_handler.contexts[0].progress(1), "completed retained context inert")
bt_wait(st_thread, st_done, st_in, 0)

# Cancellation with progress: committed progress stands, terminal reply suppressed.
cancel_progress_handler = ScriptedBoundedHandler.new
cancel_progress_server = bt_server(cancel_progress_handler, "tool", execution: :bounded)
cancel_progress_output = BoundedRecordingOutput.new
cp_thread, cp_done, cp_in = bt_open(cancel_progress_server, cancel_progress_output)
cp_in.write(bt_init(1))
bt_parsed(cancel_progress_output.wait_writes(1), "cancel progress init")
cp_in.write(bt_call(11, "tool",
                    { "mode" => "progress_then_wait_cancel", "label" => "p" }, "tok-cp"))
cp_ctx = cancel_progress_handler.started.pop
cp_progress_parsed = bt_parsed(cancel_progress_output.wait_writes(2), "cancel progress notification")
progress_msg = cp_progress_parsed[1]
assert_equal("notifications/progress", progress_msg["method"], "progress method before cancellation")
assert_equal(false, progress_msg.key?("id"), "progress notification has no id")
assert_equal({ "progressToken" => "tok-cp", "progress" => 1, "total" => 3, "message" => "before" },
             progress_msg["params"], "progress params canonical before cancellation")
cp_in.write(bt_cancel(11))
cp_in.write(bt_ping(12))
cp_after = bt_parsed(cancel_progress_output.wait_writes(3), "cancel progress suppressed")
bt_reply_for(cp_after, 12, "ping after progress+cancel")
assert_equal(3, cp_after.length, "progress+cancel suppressed terminal reply")
assert_equal([true], cancel_progress_handler.progress_returns, "progress accepted before cancellation")
assert_equal(true, cancel_progress_handler.finished.pop, "progress handler observed cancellation")
assert_equal(true, cp_ctx.cancelled?, "progress context final cancelled true")
bt_wait(cp_thread, cp_done, cp_in, 0)

# Duplicate cancellation silent/no state, cancellation+deadline precedence.
dup_cancel_handler = ScriptedBoundedHandler.new
dup_cancel_server = bt_server(
  dup_cancel_handler, "tool", execution: :bounded, handler_deadline: 0.01
)
dup_cancel_output = BoundedRecordingOutput.new
dc_thread, dc_done, dc_in = bt_open(dup_cancel_server, dup_cancel_output)
dc_in.write(bt_init(1))
bt_parsed(dup_cancel_output.wait_writes(1), "dup cancel init")
dc_in.write(bt_call(30, "tool", { "mode" => "wait_cancel_and_deadline" }))
dc_ctx = dup_cancel_handler.started.pop
dc_in.write(bt_cancel(30))
dc_in.write(bt_cancel(30))
dc_in.write(bt_cancel(30, "duplicate-reason"))
dc_state = dup_cancel_handler.finished.pop
assert_equal(true, dc_state[0], "duplicate cancellation marks once true")
assert_equal(true, dc_state[1], "deadline also expired before terminal commit")
dc_in.write(bt_ping(31))
dc_after = bt_parsed(dup_cancel_output.wait_writes(2), "dup cancel suppressed")
bt_reply_for(dc_after, 31, "ping after duplicate cancel")
assert_equal(2, dc_after.length, "duplicate cancellation + deadline: cancellation suppresses")
assert_equal(false, dc_after.any? { |m| m["id"] == 30 }, "cancelled+expired request emits no reply")
assert_equal(true, dc_ctx.cancelled?, "cancelled+expired context cancelled true")
bt_wait(dc_thread, dc_done, dc_in, 0)

# Malformed/unknown/type-mismatch/initialize-id cancellations are silent and
# state-preserving while an active handler completes normally.
malformed_handler = ScriptedBoundedHandler.new
malformed_server = bt_server(malformed_handler, "tool", execution: :bounded)
malformed_output = BoundedRecordingOutput.new
mal_thread, mal_done, mal_in = bt_open(malformed_server, malformed_output)
mal_in.write(bt_init(1))
bt_parsed(malformed_output.wait_writes(1), "malformed init")
mal_in.write(bt_call("active-1", "tool", { "mode" => "wait_release", "label" => "m" }))
mal_ctx = malformed_handler.started.pop
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled"))
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled", "params" => {}))
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled",
                      "params" => { "requestId" => true }))
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled",
                      "params" => { "requestId" => [1] }))
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled",
                      "params" => { "requestId" => 1.5 }))
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled",
                      "params" => { "requestId" => 1 }))
mal_in.write(bt_cancel(999, "unknown"))
mal_in.write(bt_cancel("other-id", "unknown"))
mal_in.write(bt_frame("jsonrpc" => "2.0", "method" => "notifications/cancelled",
                      "params" => { "requestId" => "active-1", "reason" => 5 }))
mal_in.write(bt_cancel(1))
mal_in.write(bt_ping(20))
# ping 20 barrier after all malformed cancellations: reader processes in
# order and writes the ping while the handler remains blocked.
bt_parsed(malformed_output.wait_writes(2), "malformed cancellation barrier ping")
assert_equal(false, mal_ctx.cancelled?, "malformed/mismatched/initialize cancellations keep state")
malformed_handler.release
mal_call_parsed = bt_parsed(malformed_output.wait_writes(3), "malformed release call")
call_after_mal = bt_reply_for(mal_call_parsed, "active-1", "call after malformed cancels")
assert_equal("released:m:cancelled=false", bt_result_text(call_after_mal),
             "handler completed normally after malformed cancellations")
assert_equal(false, malformed_handler.finished.pop, "malformed cancellation finished false")
mal_in.write(bt_ping(21))
mal_ping_parsed = bt_parsed(malformed_output.wait_writes(4), "malformed final ping")
bt_reply_for(mal_ping_parsed, 21, "ping 21 after malformed cancels")
bt_wait(mal_thread, mal_done, mal_in, 0)

# Exact type-sensitive string/integer mismatch while active never cancels;
# exact matches suppress.
type_handler = ScriptedBoundedHandler.new
type_server = bt_server(type_handler, "tool", execution: :bounded)
type_output = BoundedRecordingOutput.new
ty_thread, ty_done, ty_in = bt_open(type_server, type_output)
ty_in.write(bt_init(1))
bt_parsed(type_output.wait_writes(1), "type match init")
ty_in.write(bt_call("42", "tool", { "mode" => "wait_release", "label" => "str" }))
str_ctx = type_handler.started.pop
ty_in.write(bt_cancel(42))
ty_in.write(bt_ping(2))
bt_parsed(type_output.wait_writes(2), "type mismatch barrier")
assert_equal(false, str_ctx.cancelled?, "string active not cancelled by integer id")
type_handler.release
type_parsed = bt_parsed(type_output.wait_writes(3), "string call after mismatch")
assert_equal("released:str:cancelled=false",
             bt_result_text(bt_reply_for(type_parsed, "42", "string active reply")),
             "string active completes after integer cancellation")
assert_equal(false, type_handler.finished.pop, "string active finished false")
ty_in.write(bt_call(42, "tool", { "mode" => "wait_release", "label" => "int" }))
int_ctx = type_handler.started.pop
ty_in.write(bt_cancel("42"))
ty_in.write(bt_ping(3))
bt_parsed(type_output.wait_writes(4), "type mismatch barrier 2")
assert_equal(false, int_ctx.cancelled?, "integer active not cancelled by string id")
type_handler.release
type_parsed2 = bt_parsed(type_output.wait_writes(5), "integer call after mismatch")
assert_equal("released:int:cancelled=false",
             bt_result_text(bt_reply_for(type_parsed2, 42, "integer active reply")),
             "integer active completes after string cancellation")
assert_equal(false, type_handler.finished.pop, "integer active finished false")
ty_in.write(bt_call("42", "tool", { "mode" => "wait_cancel" }))
match_ctx = type_handler.started.pop
ty_in.write(bt_cancel("42"))
ty_in.write(bt_ping(4))
match_parsed = bt_parsed(type_output.wait_writes(6), "string exact match suppressed")
bt_reply_for(match_parsed, 4, "ping after string exact cancellation")
assert_equal(true, match_ctx.cancelled?, "exact string id cancellation matches active")
assert_equal(true, type_handler.finished.pop, "string exact cancelled finished true")
assert_equal(6, match_parsed.length, "string exact cancellation adds no terminal reply")
assert_equal(4, match_parsed[5]["id"], "final write is ping barrier reply, not cancelled call")
bt_wait(ty_thread, ty_done, ty_in, 0)

# Stale cancellation of an initialize request ID after initialize reply is
# silent and does not affect lifecycle state.
init_cancel_server = bt_server(SimpleNoDeadlineHandler.new, "tool", execution: :bounded)
init_cancel_output = BoundedRecordingOutput.new
ic_thread, ic_done, ic_in = bt_open(init_cancel_server, init_cancel_output)
ic_in.write(bt_init(5))
bt_parsed(init_cancel_output.wait_writes(1), "init cancel init")
ic_in.write(bt_cancel(5))
ic_in.write(bt_init(6))
ic_parsed = bt_parsed(init_cancel_output.wait_writes(2), "init cancel duplicate init")
dup = bt_reply_for(ic_parsed, 6, "duplicate initialize after initialize cancellation")
assert_equal(-32_600, dup["error"]["code"], "initialize cancellation does not mutate lifecycle")
assert_equal("Server already initialized", dup["error"]["message"], "duplicate init message")
bt_wait(ic_thread, ic_done, ic_in, 0)

# --- bounded deadline contract ----------------------------------------

tiny_bounded_handler = TinyDeadlineProbeHandler.new
tiny_bounded_server = bt_server(
  tiny_bounded_handler, "tool", execution: :bounded, handler_deadline: 0.000001
)
tiny_bounded_output = BoundedRecordingOutput.new
tb_thread, tb_done, tb_in = bt_open(tiny_bounded_server, tiny_bounded_output)
tb_in.write(bt_init(1))
bt_parsed(tiny_bounded_output.wait_writes(1), "bounded tiny init")
tb_in.write(bt_call(2, "tool", { "mode" => "x" }))
tiny_two = bt_parsed(tiny_bounded_output.wait_writes(2), "bounded tiny pre deadline")
bt_assert_deadline_result(bt_reply_for(tiny_two, 2, "bounded pre deadline"),
                         2, "bounded pre deadline")
tb_in.write(bt_call(3, "missing", { "mode" => "x" }))
tiny_three = bt_parsed(tiny_bounded_output.wait_writes(3), "bounded tiny unknown")
bt_assert_error(bt_reply_for(tiny_three, 3, "bounded unknown tool"),
                -32_602, 3, "bounded unknown tool channel")
tb_in.write(bt_call(4, "tool", {}))
tiny_four = bt_parsed(tiny_bounded_output.wait_writes(4), "bounded tiny schema")
schema_b = bt_reply_for(tiny_four, 4, "bounded schema invalid")
assert_equal(true, schema_b["result"]["isError"], "bounded schema invalid in-band")
assert(bt_result_text(schema_b).start_with?("Invalid arguments for tool tool:"),
       "bounded schema invalid pinned text")
assert_equal(false, bt_result_text(schema_b) == Boundary::DEADLINE_ERROR_TEXT,
             "bounded schema invalid not deadline")
tb_in.write(bt_frame(task_hash.merge("id" => 5)))
tiny_five = bt_parsed(tiny_bounded_output.wait_writes(5), "bounded tiny task")
bt_assert_error(bt_reply_for(tiny_five, 5, "bounded task"), -32_602, 5, "task channel")
tb_in.write(bt_frame(invalid_params_hash.merge("id" => 6)))
tiny_six = bt_parsed(tiny_bounded_output.wait_writes(6), "bounded tiny params")
bt_assert_error(bt_reply_for(tiny_six, 6, "bounded invalid params"), -32_602, 6, "params channel")
tb_in.write(bt_frame(bad_token_hash.merge("id" => 7)))
tiny_seven = bt_parsed(tiny_bounded_output.wait_writes(7), "bounded tiny token")
bt_assert_error(bt_reply_for(tiny_seven, 7, "bounded bad token"), -32_602, 7, "token channel")
tb_in.write(bt_init(8))
tiny_eight = bt_parsed(tiny_bounded_output.wait_writes(8), "bounded tiny dup init")
assert_equal(-32_600, bt_reply_for(tiny_eight, 8, "bounded dup init")["error"]["code"],
             "bounded duplicate initialize pinned")
tb_in.write(bt_ping(9))
tiny_nine = bt_parsed(tiny_bounded_output.wait_writes(9), "bounded tiny ping")
assert_equal({}, bt_reply_for(tiny_nine, 9, "bounded ping deadline")["result"],
             "bounded ping non-handler unaffected")
assert_equal(0, tiny_bounded_handler.calls, "bounded pre-invoke expired deadline skips handler")
bt_wait(tb_thread, tb_done, tb_in, 0)

# Bounded post-invoke expiry replaces result and handler error; fixed outcome.
post_handler = ScriptedBoundedHandler.new
post_server = bt_server(post_handler, "tool", execution: :bounded, handler_deadline: 0.01)
post_output = BoundedRecordingOutput.new
po_thread, po_done, po_in = bt_open(post_server, post_output)
po_in.write(bt_init(1))
bt_parsed(post_output.wait_writes(1), "bounded post init")
before_post = bt_now
po_in.write(bt_call(2, "tool", { "mode" => "deadline_wait" }))
post_ctx = post_handler.started.pop
assert_equal(true, post_ctx.deadline_at.is_a?(Float), "bounded configured deadline_at Float")
assert(post_ctx.deadline_at >= before_post + 0.01, "bounded deadline_at fixed at start")
assert_equal(true, post_handler.finished.pop, "bounded handler observed deadline_exceeded true")
post_two = bt_parsed(post_output.wait_writes(2), "bounded post deadline result")
bt_assert_deadline_result(bt_reply_for(post_two, 2, "bounded post deadline result"),
                         2, "bounded post deadline result")
po_in.write(bt_call(3, "tool", { "mode" => "deadline_wait_raise" }))
po_raise_ctx = post_handler.started.pop
post_parsed = bt_parsed(post_output.wait_writes(3), "bounded post deadline raise")
bt_assert_deadline_result(bt_reply_for(post_parsed, 3, "bounded post deadline raise"),
                         3, "bounded post deadline raise")
assert_equal(false, post_output.snapshot.join.include?("SECRET-DEADLINE-RAISE"),
             "bounded deadline replaced handler error internals")
assert_equal(true, po_raise_ctx.deadline_exceeded?, "expired context query true after completion")
po_in.write(bt_ping(4))
po_after = bt_parsed(post_output.wait_writes(4), "bounded deadline recovery ping")
bt_reply_for(po_after, 4, "ping after deadline outcomes")
bt_wait(po_thread, po_done, po_in, 0)

# Handler result committed before expiry stands; retained context computes
# deadline_exceeded? against retained deadline without write.
before_result_handler = ScriptedBoundedHandler.new
before_result_server = bt_server(
  before_result_handler, "tool", execution: :bounded, handler_deadline: 3600
)
before_result_output = BoundedRecordingOutput.new
br_thread, br_done, br_in = bt_open(before_result_server, before_result_output)
br_in.write(bt_init(1))
bt_parsed(before_result_output.wait_writes(1), "bounded before-result init")
br_in.write(bt_call(2, "tool", { "mode" => "record_context", "label" => "before" }))
br_parsed = bt_parsed(before_result_output.wait_writes(2), "bounded before-result reply")
assert_equal("recorded:before", bt_result_text(bt_reply_for(br_parsed, 2, "before deadline reply")),
             "result committed before expiry stands")
br_meta = before_result_handler.finished.pop
assert_equal(true, br_meta["deadline_at"].is_a?(Float), "recorded deadline float")
assert_equal(false, br_meta["deadline_exceeded"], "handler before deadline sees false")
br_ctx = before_result_handler.contexts[0]
assert_equal(br_meta["deadline_at"], br_ctx.deadline_at, "retained deadline_at immutable")
assert_equal(false, br_ctx.deadline_exceeded?, "retained future deadline query false")
assert_equal(2, before_result_output.snapshot.length, "retained deadline query writes nothing")
bt_wait(br_thread, br_done, br_in, 0)

# Deadline configuration from handler_deadline integer seconds.
int_deadline_handler = SimpleNoDeadlineHandler.new
int_deadline_server = bt_server(
  int_deadline_handler, "tool", execution: :bounded, handler_deadline: 3600
)
int_deadline_output = BoundedRecordingOutput.new
id_thread, id_done, id_in = bt_open(int_deadline_server, int_deadline_output)
id_in.write(bt_init(1) + bt_call(2, "tool", { "mode" => "x", "label" => "int" }))
id_parsed = bt_parsed(int_deadline_output.wait_writes(2), "integer deadline session")
assert_equal("nodeadline:int", bt_result_text(bt_reply_for(id_parsed, 2, "integer deadline reply")),
             "integer deadline normal result")
id_ctx = int_deadline_handler.contexts[0]
assert_equal(true, id_ctx.deadline_at.is_a?(Float), "integer seconds produce Float deadline_at")
assert_equal(false, id_ctx.deadline_exceeded?, "integer deadline not expired immediately")
bt_wait(id_thread, id_done, id_in, 0)

# --- bounded EOF, read failure and write failure paths ----------------

# Clean EOF during work: context cancelled true/inert, terminal suppressed,
# status 0, handler cooperatively joined, state released.
eof_handler = ScriptedBoundedHandler.new
eof_server = bt_server(eof_handler, "tool", execution: :bounded)
eof_output = BoundedRecordingOutput.new
eof_thread, eof_done, eof_in = bt_open(eof_server, eof_output)
eof_in.write(bt_init(1))
bt_parsed(eof_output.wait_writes(1), "eof init")
eof_in.write(bt_call(2, "tool", { "mode" => "wait_cancel" }))
eof_ctx = eof_handler.started.pop
eof_in.close
bt_wait(eof_thread, eof_done, eof_in, 0, close_input: false)
assert_equal(1, eof_output.snapshot.length, "clean EOF during work writes only committed init reply")
assert_equal(true, eof_handler.finished.pop, "EOF handler observed cancelled true")
assert_equal(true, eof_ctx.cancelled?, "EOF active context cancelled? true retained")
assert_equal(false, eof_ctx.progress(2), "EOF context inert; no post-close output")
assert_equal(1, eof_output.snapshot.length, "no output emitted after EOF close")

# EOF after normal completion does not flip cancelled? and keeps reply.
eof_done_handler = ScriptedBoundedHandler.new
eof_done_server = bt_server(eof_done_handler, "tool", execution: :bounded)
eof_done_output = BoundedRecordingOutput.new
ed_thread, ed_done, ed_in = bt_open(eof_done_server, eof_done_output)
ed_in.write(bt_init(1) + bt_call(2, "tool", { "mode" => "record_context", "label" => "done" }))
ed_parsed = bt_parsed(eof_done_output.wait_writes(2), "eof normal completion")
assert_equal("recorded:done", bt_result_text(bt_reply_for(ed_parsed, 2, "normal reply before EOF")),
             "normal reply stands before clean EOF")
ed_ctx = eof_done_handler.contexts[0]
assert_equal(false, ed_ctx.cancelled?, "normal completion not retroactively cancelled by later EOF")
assert_equal(false, eof_done_handler.finished.pop["cancelled"], "completed handler cancelled false")
bt_wait(ed_thread, ed_done, ed_in, 0)
assert_equal(false, ed_ctx.cancelled?, "retained context final cancelled false after connection EOF")
assert_equal(2, eof_done_output.snapshot.length, "no extra output on close")

# Fatal read failure during work: status 1, active context cancelled and
# terminal reply suppressed, handler joined, committed init stands.
read_fail_handler = ScriptedBoundedHandler.new
read_fail_server = bt_server(read_fail_handler, "tool", execution: :bounded)
read_fail_output = BoundedRecordingOutput.new
rf_input = FailingAfterBytesInput.new(
  bt_init(1) + bt_call(2, "tool", { "mode" => "wait_cancel" })
)
read_fail_thread = Thread.new do
  read_fail_server.serve_stdio(input: rf_input, output: read_fail_output)
end
read_fail_thread.join(5.0)
assert_equal(false, read_fail_thread.alive?, "fatal read failure server thread finished")
read_fail_ctx = read_fail_handler.started.pop
assert_equal(true, read_fail_handler.finished.pop, "fatal read failure context cancelled true")
assert_equal(true, read_fail_ctx.cancelled?, "fatal read failure active context cancelled true")
assert_equal(1, read_fail_output.snapshot.length, "fatal read failure suppresses work terminal reply")
assert_equal(true, read_fail_handler.contexts[0].cancelled?, "read failure context retained cancelled true")
# Thread value not captured in queue; rerun through queue to assert status.
read_fail_server2 = bt_server(ScriptedBoundedHandler.new, "tool", execution: :bounded)
read_fail_output2 = BoundedRecordingOutput.new
rf_done = Queue.new
rf_thread = Thread.new do
  st = read_fail_server2.serve_stdio(
    input: FailingAfterBytesInput.new(
      bt_init(1) + bt_call(2, "tool", { "mode" => "wait_cancel" })
    ),
    output: read_fail_output2
  )
  rf_done << st
end
rf_thread.join(5.0)
assert_equal(false, rf_thread.alive?, "fatal read failure second thread finished")
assert_equal(1, rf_done.pop, "fatal read failure status 1")
assert_equal(1, read_fail_output2.snapshot.length, "fatal read failure second output count")

# Broken pipe/write failure during work (ping write fails): fatal status 1,
# active context cancelled/inert, blocked emitters wake, terminal reply
# suppressed, handler joined, no retry after failed write.
broken_handler = ScriptedBoundedHandler.new
broken_server = bt_server(broken_handler, "tool", execution: :bounded)
broken_output = BoundedRecordingOutput.new
broken_output.fail_on_write = 2
broken_thread, broken_done, broken_in = bt_open(broken_server, broken_output)
broken_in.write(bt_init(1))
bt_parsed(broken_output.wait_writes(1), "broken pipe init")
broken_in.write(bt_call(2, "tool", { "mode" => "wait_cancel" }))
broken_ctx = broken_handler.started.pop
broken_in.write(bt_ping(3))
# Keep input open: the stop flag must wake the reader without client EOF.
bt_wait(broken_thread, broken_done, broken_in, 1, close_input: false)
assert_equal(2, broken_output.write_attempts, "broken pipe ping write not retried")
assert_equal(1, broken_output.snapshot.length, "broken pipe writes only committed init")
assert_equal(true, broken_handler.finished.pop, "broken pipe handler observed cancellation")
assert_equal(true, broken_ctx.cancelled?, "write failure active context cancelled true")
assert_equal(false, broken_ctx.progress(2), "write failure context inert")
assert_equal(1, broken_output.snapshot.length, "no terminal reply after broken pipe")

# Fatal progress emission write failure, rescued by handler: still status 1,
# cancelled context, no terminal reply, no retry.
progress_fail_handler = ScriptedBoundedHandler.new
progress_fail_server = bt_server(progress_fail_handler, "tool", execution: :bounded)
progress_fail_output = BoundedRecordingOutput.new
progress_fail_output.fail_on_write = 2
pf_thread, pf_done, pf_in = bt_open(progress_fail_server, progress_fail_output)
pf_in.write(bt_init(1))
bt_parsed(progress_fail_output.wait_writes(1), "progress fail init")
pf_in.write(bt_call(2, "tool", { "mode" => "progress_fail_rescue" }, "pf-tok"))
pf_ctx = progress_fail_handler.started.pop
bt_wait(pf_thread, pf_done, pf_in, 1, close_input: false)
assert_equal([:write_failure], progress_fail_handler.rescued,
             "handler rescued bounded progress WriteFailure")
assert_equal(2, progress_fail_output.write_attempts, "failed progress write not retried")
assert_equal(1, progress_fail_output.snapshot.length, "failed progress leaves only init reply")
assert_equal(true, progress_fail_handler.finished.pop, "rescued fatal progress context cancelled true")
assert_equal(true, pf_ctx.cancelled?, "rescued fatal progress retained cancelled true")

# Progress flush failure is fatal too: no terminal reply after flush failure.
flush_fail_handler = ScriptedBoundedHandler.new
flush_fail_server = bt_server(flush_fail_handler, "tool", execution: :bounded)
flush_fail_output = BoundedRecordingOutput.new
flush_fail_output.fail_on_flush = 2
ff_thread, ff_done, ff_in = bt_open(flush_fail_server, flush_fail_output)
ff_in.write(bt_init(1))
bt_parsed(flush_fail_output.wait_writes(1), "flush fail init")
ff_in.write(bt_call(2, "tool", { "mode" => "progress_fail_rescue" }, "ff-tok"))
ff_ctx = flush_fail_handler.started.pop
bt_wait(ff_thread, ff_done, ff_in, 1, close_input: false)
assert_equal([:write_failure], flush_fail_handler.rescued,
             "handler rescued bounded progress flush failure")
assert_equal(true, ff_ctx.cancelled?, "flush failure active context cancelled true")
assert_equal(false, flush_fail_output.snapshot.join.include?("rescued-progress-failure"),
             "no terminal reply after progress flush failure")

# Terminal reply write failure: status 1, no retry, no terminal reply.
terminal_fail_handler = ScriptedBoundedHandler.new
terminal_fail_server = bt_server(terminal_fail_handler, "tool", execution: :bounded)
terminal_fail_output = BoundedRecordingOutput.new
terminal_fail_output.fail_on_write = 2
tf_thread, tf_done, tf_in = bt_open(terminal_fail_server, terminal_fail_output)
tf_in.write(bt_init(1))
bt_parsed(terminal_fail_output.wait_writes(1), "terminal fail init")
tf_in.write(bt_call(2, "tool", { "mode" => "default", "label" => "fail" }))
terminal_fail_handler.started.pop
bt_wait(tf_thread, tf_done, tf_in, 1, close_input: false)
assert_equal(2, terminal_fail_output.write_attempts, "terminal failure not retried")
assert_equal(1, terminal_fail_output.snapshot.length, "terminal failure not recorded")
assert_equal(false, terminal_fail_output.snapshot.join.include?("default:fail"),
             "failed terminal reply never reaches wire")
assert_equal(1, terminal_fail_handler.calls, "handler invoked once on terminal write failure")

# Short write on initialize reply: status 1, no commit/reply, no retry.
short_output = BoundedRecordingOutput.new
short_output.short_write = true
short_server = bt_server(TinyDeadlineProbeHandler.new, "tool", execution: :bounded)
short_thread, short_done, short_in = bt_open(short_server, short_output)
short_in.write(bt_init(1))
bt_wait(short_thread, short_done, short_in, 1, close_input: false)
assert_equal(1, short_output.write_attempts, "short write not retried")
assert_equal(0, short_output.snapshot.length, "short write records no reply")

# --- bounded output bound/oversize replacement and recovery -----------

oversize_handler = ScriptedBoundedHandler.new
oversize_server = bt_server(oversize_handler, "tool", execution: :bounded)
oversize_output = BoundedRecordingOutput.new
os_thread, os_done, os_in = bt_open(oversize_server, oversize_output)
os_in.write(bt_init(1))
bt_parsed(oversize_output.wait_writes(1), "oversize init")
os_in.write(bt_call(2, "tool", { "mode" => "oversize" }))
os_parsed = bt_parsed(oversize_output.wait_writes(2), "oversize replacement")
bt_assert_error(bt_reply_for(os_parsed, 2, "oversize reply"), -32_603, 2, "oversize -32603 original ID")
os_in.write(bt_ping(3))
os_after = bt_parsed(oversize_output.wait_writes(3), "oversize recovery")
bt_reply_for(os_after, 3, "recovery ping after oversize")
assert_equal(3, os_after.length, "oversize replacement emits one sanitized reply and recovers")
bt_wait(os_thread, os_done, os_in, 0)

# --- repeated bounded sessions/race stability and cleanup -------------

race_handler = ScriptedBoundedHandler.new
race_server = bt_server(race_handler, "tool", execution: :bounded)
i = 0
while i < 8
  race_output = BoundedRecordingOutput.new
  r_thread, r_done, r_in = bt_open(race_server, race_output)
  r_in.write(bt_init(1))
  bt_parsed(race_output.wait_writes(1), "race repeat init #{i}")
  r_in.write(bt_call(100 + i, "tool", { "mode" => "wait_cancel" }))
  r_ctx = race_handler.started.pop
  r_in.write(bt_cancel(100 + i))
  r_in.write(bt_ping(200 + i))
  r_parsed = bt_parsed(race_output.wait_writes(2), "race repeat cancelled #{i}")
  bt_reply_for(r_parsed, 200 + i, "race repeat ping #{i}")
  assert_equal(false, r_parsed.any? { |m| m["id"] == 100 + i }, "race repeat no cancelled reply #{i}")
  assert_equal(true, race_handler.finished.pop, "race repeat cancelled observed #{i}")
  assert_equal(true, r_ctx.cancelled?, "race repeat context cancelled #{i}")
  bt_wait(r_thread, r_done, r_in, 0)
  i += 1
end

# Same server reused across normal sequential connections with reused IDs
# and no retained completed-ID/state/thread leak.
reuse_server = bt_server(SimpleNoDeadlineHandler.new, "tool", execution: :bounded)
j = 0
while j < 5
  reuse_output = BoundedRecordingOutput.new
  ru_thread, ru_done, ru_in = bt_open(reuse_server, reuse_output)
  ru_in.write(bt_init(1) + bt_call(2, "tool", { "mode" => "x", "label" => "r#{j}" }))
  ru_parsed = bt_parsed(reuse_output.wait_writes(2), "reuse connection #{j}")
  assert_equal("nodeadline:r#{j}", bt_result_text(bt_reply_for(ru_parsed, 2, "reuse call #{j}")),
               "reused id fresh on new connection #{j}")
  bt_wait(ru_thread, ru_done, ru_in, 0)
  assert_equal(false, ru_thread.alive?, "reuse connection thread joined #{j}")
  j += 1
end

puts "bounded_execution: PASS"
