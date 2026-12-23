# frozen_string_literal: true

# Product wire regression test for issue #79: one uninterrupted
# initialized session with substantially more than 4,096 valid distinct
# requests and cumulative ID bytes above 4 MiB must complete with valid
# replies and a clean EOF, while the tracker keeps only bounded
# outstanding state (no session-lifetime completed-ID history, no
# cumulative count/byte cap, no forced close).
#
# The test drives the real RubyMCP::Server composition loop with a
# scripted wire byte stream and a validating output sink. It asserts
# exact outstanding-state bounds at every frame boundary and at handler
# dispatch entry, and proves no completed-ID set is retained by reusing
# early IDs inside the same connection. Process RSS for a long session
# is recorded separately in the results doc as an observation, not as a
# hard state bound.

require "json"
require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"
require_relative "../../examples/stdio_server/tools/echo_tool"

Server = RubyMCP::Server
Tracker = RubyMCP::Session::RequestTracker
Lifecycle = RubyMCP::Session::Lifecycle
StdioTransport = RubyMCP::Transport::Stdio
Dispatch = RubyMCP::ToolDispatch

SERVER_INFO = { "name" => "ruby-mcp-long-session", "version" => "0.1.0" }.freeze
INSTRUCTIONS = "Long-session regression fixture".freeze
VALID_TOTAL = 4_300
LARGE_ID_TOTAL = 1_100
LARGE_ID_PREFIX = "L" * 4_096
FORMER_HISTORY_BYTES = 4 * 1024 * 1024

# Exposes the private composition loop so the test can inject its own
# tracker and observe exact outstanding state; every other path is the
# real Server composition.
class LoopServer < Server
  public :run_loop
end

# Scripted wire input: yields one frame at a time (chunked to the
# transport's readpartial bound). At every frame boundary — the moment
# the transport asks for the next frame, i.e. after the previous frame
# was fully handled and its reply flushed — the tracker must hold no
# pending and no active state.
class ScriptedInput
  def initialize(frames, tracker)
    @frames = frames
    @tracker = tracker
    @index = 0
    @buffer = +""
    @buffer.force_encoding(Encoding::BINARY)
  end

  def readpartial(max_bytes)
    if @buffer.bytesize == 0
      if @index >= @frames.length
        assert_clear("before EOF")
        raise EOFError, "end of input"
      end
      assert_clear("before frame #{@index}")
      frame = @frames[@index]
      @index += 1
      @buffer = String.new(frame)
      @buffer.force_encoding(Encoding::BINARY)
    end
    size = @buffer.bytesize < max_bytes ? @buffer.bytesize : max_bytes
    chunk = @buffer.slice(0, size)
    @buffer = @buffer.slice(size, @buffer.bytesize - size) || +""
    chunk
  end

  private

  def assert_clear(label)
    unless @tracker.active? == false
      raise RuntimeError, "long session: active record leaked #{label}"
    end
    unless @tracker.pending? == false
      raise RuntimeError, "long session: pending id leaked #{label}"
    end
    unless @tracker.pending_id.nil?
      raise RuntimeError, "long session: pending_id retained #{label}"
    end
  end
end

# Validating output sink: checks every reply against the authored
# expected list (exact ID, result XOR error, pinned error channel) and
# keeps no accumulated output bytes.
class ValidatingOutput
  attr_reader :flushes, :reply_count

  def initialize(expected)
    @expected = expected
    @index = 0
    @flushes = 0
    @final_result = nil
  end

  def write(data)
    text = data.slice(0, data.bytesize - 1)
    reply = JSON.parse(text)
    if @index >= @expected.length
      raise RuntimeError, "long session: unexpected extra reply #{@index}"
    end
    expected = @expected[@index]
    kind = expected[0]
    if kind == :result
      id = expected[1]
      unless reply["jsonrpc"] == "2.0" && reply["id"] == id &&
             reply.key?("result") && !reply.key?("error")
        raise RuntimeError, "long session: result reply mismatch at #{@index} id #{id.inspect}"
      end
      @final_result = reply["result"] if id == "final-call"
    else
      code = expected[1]
      id = expected[2]
      unless reply["jsonrpc"] == "2.0" && reply["id"] == id &&
             reply.key?("error") && !reply.key?("result") &&
             reply["error"]["code"] == code && !reply["error"].key?("data")
        raise RuntimeError, "long session: error reply mismatch at #{@index} id #{id.inspect}"
      end
    end
    @index += 1
    data.bytesize
  end

  def flush
    @flushes = @flushes + 1
    nil
  end

  def reply_count
    @index
  end

  def final_result
    @final_result
  end
end

# Records tracker state at handler dispatch entry: the request must be
# the one active record and no pending ID may remain.
class ProbeHandler
  attr_reader :active_ids, :pending_seen, :active_seen

  def initialize(inner, tracker)
    @inner = inner
    @tracker = tracker
    @active_ids = []
    @pending_seen = []
    @active_seen = []
  end

  def call(arguments)
    @pending_seen << @tracker.pending?
    @active_seen << @tracker.active?
    @active_ids << (@tracker.active.nil? ? nil : @tracker.active.id)
    @inner.call(arguments)
  end
end

def frame(hash)
  JSON.generate(hash) + "\n"
end

def ping_frame(id)
  frame("jsonrpc" => "2.0", "id" => id, "method" => "ping")
end

def list_frame(id)
  frame("jsonrpc" => "2.0", "id" => id, "method" => "tools/list")
end

def call_frame(id, text)
  frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "tools/call",
    "params" => { "name" => "echo", "arguments" => { "text" => text } }
  )
end

def init_frame(id)
  frame(
    "jsonrpc" => "2.0",
    "id" => id,
    "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "long-session-test", "version" => "1.0" }
    }
  )
end

def id_for(index)
  if index < LARGE_ID_TOTAL
    return "#{LARGE_ID_PREFIX}-#{index}"
  end
  if index == 1_100
    return 9_007_199_254_740_993
  end
  if index == 1_101
    return -9_007_199_254_740_993
  end
  if index == 1_102
    return 123_456_789_012_345_678_901_234_567_890
  end
  if index == 1_103
    return ""
  end
  if index == 1_104
    return 0
  end
  if index == 1_105
    return "0"
  end
  if index % 2 == 0
    return 10_000 + index
  end
  "id-日本語-#{index}"
end

frames = []
expected = []
valid_ids = {}
valid_id_bytes = 0
tool_call_ids = []
reused_ids = []

frames << init_frame("init-1")
expected << [:result, "init-1"]
frames << frame("jsonrpc" => "2.0", "method" => "notifications/initialized")

i = 0
while i < VALID_TOTAL
  id = id_for(i)
  valid_ids[id] = true
  valid_id_bytes += id.is_a?(String) ? id.bytesize : id.to_s.bytesize

  if i % 5 == 0
    tool_call_ids << id
    frames << call_frame(id, "v#{i}")
  elsif i % 7 == 0
    frames << list_frame(id)
  else
    frames << ping_frame(id)
  end
  expected << [:result, id]

  if i % 250 == 0
    # Invalid classified requests: each is answered on the error channel
    # with its exact ID and must leave no retained state.
    frames << frame("jsonrpc" => "2.0", "id" => "unknown-#{i}", "method" => "unknown/method")
    expected << [:error, -32_601, "unknown-#{i}"]
    frames << frame("jsonrpc" => "2.0", "id" => "badparams-#{i}", "method" => "ping", "params" => [])
    expected << [:error, -32_602, "badparams-#{i}"]
    frames << frame(
      "jsonrpc" => "2.0",
      "id" => "dupinit-#{i}",
      "method" => "initialize",
      "params" => {
        "protocolVersion" => "2025-11-25",
        "capabilities" => {},
        "clientInfo" => { "name" => "long-session-test", "version" => "1.0" }
      }
    )
    expected << [:error, -32_600, "dupinit-#{i}"]
    frames << frame(
      "jsonrpc" => "2.0",
      "id" => "task-#{i}",
      "method" => "tools/call",
      "params" => {
        "name" => "echo",
        "arguments" => { "text" => "task" },
        "task" => { "ttl" => 10 }
      }
    )
    expected << [:error, -32_602, "task-#{i}"]
  end
  i += 1
end

assert_equal(VALID_TOTAL, valid_ids.length, "all valid request IDs are distinct")
assert_equal(true, VALID_TOTAL > 4_096, "session exceeds the former 4,096-request count cap")
assert_equal(true, valid_id_bytes > FORMER_HISTORY_BYTES,
             "cumulative valid ID bytes exceed the former 4 MiB history cap")

# Completed-ID reuse inside the same uninterrupted connection: the
# server keeps no completed-ID set, so these are fresh requests.
assert_equal(true, valid_ids[0], "reused integer 0 was used in the session")
assert_equal(true, valid_ids["#{LARGE_ID_PREFIX}-0"], "reused large string id was used in the session")
reused_ids << 0
frames << ping_frame(0)
expected << [:result, 0]
reused_ids << "#{LARGE_ID_PREFIX}-0"
frames << ping_frame("#{LARGE_ID_PREFIX}-0")
expected << [:result, "#{LARGE_ID_PREFIX}-0"]
# index 2006 is an even index >= 1106, so id_for(2006) is integer 12_006.
assert_equal(12_006, id_for(2_006), "reused integer id matches a generated id")
assert_equal(true, valid_ids[12_006], "reused integer id was used in the session")
reused_ids << 12_006
frames << ping_frame(12_006)
expected << [:result, 12_006]

# Final valid tool call with a fresh ID, then clean EOF.
frames << call_frame("final-call", "done")
expected << [:result, "final-call"]

server = LoopServer.new(server_info: SERVER_INFO, instructions: INSTRUCTIONS)
tracker = Tracker.new
probe = ProbeHandler.new(EchoTool.new, tracker)
server.register(EchoTool::METADATA, probe)
server.seal

lifecycle = Lifecycle.new(server_info: SERVER_INFO, instructions: INSTRUCTIONS)
dispatch = Dispatch.new(registry: server.registry, server_info: SERVER_INFO, instructions: INSTRUCTIONS)
input = ScriptedInput.new(frames, tracker)
output = ValidatingOutput.new(expected)
transport = StdioTransport.new(input: input, output: output)

status = server.run_loop(transport, lifecycle, tracker, dispatch)

assert_equal(0, status, "long session clean EOF status 0")
assert_equal(expected.length, output.reply_count, "every expected reply was written exactly once")
assert_equal(expected.length, output.flushes, "every reply was flushed exactly once")
assert_equal(true, tracker.closed?, "EOF closed the tracker")
assert_equal(false, tracker.active?, "no active record after clean EOF")
assert_equal(false, tracker.pending?, "no pending id after clean EOF")
assert_equal(nil, tracker.pending_id, "no pending_id after clean EOF")
assert_equal(true, lifecycle.closed?, "EOF closed the lifecycle")

# Handler-dispatch observations: every tools/call ran under exactly its
# own active record with no pending id left, and no other state.
assert_equal(tool_call_ids.length + 1, probe.active_ids.length,
             "handler invoked for every tools/call (valid calls plus the final call)")
k = 0
while k < probe.active_seen.length
  assert_equal(true, probe.active_seen[k], "active record present at dispatch #{k}")
  assert_equal(false, probe.pending_seen[k], "pending id consumed before dispatch #{k}")
  k += 1
end
expected_active_ids = tool_call_ids + ["final-call"]
assert_equal(expected_active_ids.length, probe.active_ids.length, "probe saw every active id")
j = 0
while j < expected_active_ids.length
  assert_equal(expected_active_ids[j], probe.active_ids[j], "active id at dispatch #{j}")
  j += 1
end

final = output.final_result
assert_equal([{ "type" => "text", "text" => "echo:done" }], final["content"],
             "final tool call returned the expected result")

puts "long_session: PASS"
