#!/usr/bin/env ruby
# frozen_string_literal: true

# CRuby-only bounded-resource measurement harness for issue #118
# (v0.2.0-G). Observes the per-connection bounded thread shape and
# repeated-connection heap/RSS growth, and exercises the bounded
# outbound queue limit/backpressure with 64 complete entries. This is a
# measurement/evidence harness, not a product dependency and not a
# Spinel-compatible product test (uses GC.stat and ps RSS).

require "json"
require_relative "../../lib/aot_mcp"

SERVER_INFO = { "name" => "bounded-measure", "version" => "0.1.0" }.freeze

class MeasurementOutput
  attr_reader :writes

  def initialize
    @mutex = Mutex.new
    @cv = ConditionVariable.new
    @writes = []
  end

  def write(data)
    @mutex.synchronize do
      @writes << String.new(data)
      @cv.broadcast
    end
    data.bytesize
  end

  def flush
    nil
  end

  def wait_count(count, timeout = 5.0)
    deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
    @mutex.synchronize do
      while @writes.length < count
        remaining = deadline - Process.clock_gettime(Process::CLOCK_MONOTONIC)
        raise "measurement write timeout" if remaining <= 0.0
        @cv.wait(@mutex, remaining)
      end
      @writes.dup
    end
  end
end

class BlockingMeasurementHandler
  attr_reader :started, :release_queue

  def initialize
    @started = Queue.new
    @release_queue = Queue.new
  end

  def call(_arguments, context)
    @started << [context.deadline_at, context.cancelled?]
    @release_queue.pop
    { "content" => [{ "type" => "text", "text" => "measured" }] }
  end
end

class NormalMeasurementHandler
  def call(_arguments, _context)
    { "content" => [{ "type" => "text", "text" => "ok" }] }
  end
end

class GateMeasurementTransport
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

  def wait_entered(count)
    @mutex.synchronize do
      while @entered < count
        @cv.wait(@mutex)
      end
    end
  end

  def release_all
    @mutex.synchronize do
      @release = true
      @cv.broadcast
    end
  end
end

def rss_kb
  out = `ps -o rss= -p #{Process.pid}`.strip
  out.empty? ? nil : out.to_i
end

def init_frame(id)
  JSON.generate(
    "jsonrpc" => "2.0", "id" => id, "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25", "capabilities" => {},
      "clientInfo" => { "name" => "measure", "version" => "1.0" }
    }
  ) + "\n"
end

def call_frame(id)
  JSON.generate(
    "jsonrpc" => "2.0", "id" => id, "method" => "tools/call",
    "params" => { "name" => "tool", "arguments" => {} }
  ) + "\n"
end

def metadata
  {
    "name" => "tool",
    "description" => "Measurement tool",
    "inputSchema" => { "type" => "object" }
  }.freeze
end

def run_connection(server, frames, expected_writes)
  input_r, input_w = IO.pipe
  output = MeasurementOutput.new
  done = Queue.new
  thread = Thread.new do
    status = server.serve_stdio(input: input_r, output: output)
    input_r.close
    done << status
  end
  input_w.write(frames)
  output.wait_count(expected_writes)
  input_w.close
  joined = thread.join(5.0)
  raise "measurement server thread did not finish" if joined.nil?
  status = done.pop
  raise "measurement server status #{status}" unless status == 0
  true
end

result = {
  "schema" => "aot_mcp-bounded-resource-measurement/1",
  "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
  "ruby" => RUBY_DESCRIPTION,
  "platform" => { "system" => `uname -s`.strip, "machine" => `uname -m`.strip },
  "measurements" => {},
  "checks" => {}
}
checks = result["checks"]
measurements = result["measurements"]

baseline_threads = Thread.list.length
measure_handler = BlockingMeasurementHandler.new
measure_server = AotMCP::Server.new(server_info: SERVER_INFO, execution: :bounded)
measure_server.register(metadata, measure_handler)
measure_server.seal
input_r, input_w = IO.pipe
measure_output = MeasurementOutput.new
measure_done = Queue.new
measure_thread = Thread.new do
  status = measure_server.serve_stdio(input: input_r, output: measure_output)
  input_r.close
  measure_done << status
end
input_w.write(init_frame(1))
measure_output.wait_count(1)
input_w.write(call_frame(2))
measure_handler.started.pop
active_threads = Thread.list.length
measurements["baseline_threads"] = baseline_threads
measurements["active_threads"] = active_threads
measurements["active_thread_delta"] = active_threads - baseline_threads
checks["active_thread_delta_bounded"] = (active_threads - baseline_threads) <= 3
measure_handler.release_queue << true
measure_output.wait_count(2)
input_w.close
joined = measure_thread.join(5.0)
raise "measurement blocking connection did not finish" if joined.nil?
measure_status = measure_done.pop
checks["blocking_connection_status_zero"] = measure_status == 0
measurements["threads_after_return"] = Thread.list.length
measurements["thread_leak_delta"] = Thread.list.length - baseline_threads
checks["threads_joined_before_return"] = Thread.list.length <= baseline_threads

# Bounded queue/backpressure measurement with 64 complete 4096-byte entries.
queue_entries = AotMCP::Server::MAX_OUTBOUND_QUEUE
entry_bytes = 4_096
gate = GateMeasurementTransport.new
writer = AotMCP::Server::BoundedWriter.new(transport: gate, limit: queue_entries)
writer.start
first = String.new("x" * entry_bytes)
checks["writer_first_enqueue"] = writer.try_commit(first) == :enqueued
gate.wait_entered(1)
fill = 0
while fill < queue_entries
  payload = String.new("q" * entry_bytes)
  status = writer.try_commit(payload)
  raise "queue rejected before limit" unless status == :enqueued
  fill += 1
end
overflow = writer.try_commit(String.new("z" * entry_bytes))
measurements["queue_limit_entries"] = queue_entries
measurements["queue_fill_entries"] = fill
measurements["queue_estimated_payload_bytes"] = queue_entries * entry_bytes
measurements["queue_overflow_status"] = overflow.to_s
checks["queue_bounded_at_limit"] = overflow == :full
gate.release_all
writer.finish_drain
writer.join
measurements["queue_drained_entries"] = gate.writes.length
checks["queue_drained_all_ordered"] =
  gate.writes.length == queue_entries + 1 &&
  gate.writes[0].start_with?("x") &&
  gate.writes[queue_entries].start_with?("q")

# Repeated bounded connections: no thread/queue growth and bounded heap/RSS.
normal_handler = NormalMeasurementHandler.new
repeat_server = AotMCP::Server.new(server_info: SERVER_INFO, execution: :bounded)
repeat_server.register(metadata, normal_handler)
repeat_server.seal
GC.start
heap_before = GC.stat(:heap_live_slots)
rss_before = rss_kb
connections = 30
i = 0
while i < connections
  run_connection(repeat_server, init_frame(1) + call_frame(2), 2)
  i += 1
end
GC.start
heap_after = GC.stat(:heap_live_slots)
rss_after = rss_kb
threads_after_repeats = Thread.list.length
measurements["repeated_connections"] = connections
measurements["heap_before_slots"] = heap_before
measurements["heap_after_slots"] = heap_after
measurements["heap_growth_slots"] = heap_after - heap_before
measurements["rss_before_kb"] = rss_before
measurements["rss_after_kb"] = rss_after
measurements["rss_growth_kb"] = rss_after.nil? || rss_before.nil? ? nil : rss_after - rss_before
measurements["threads_after_repeated_connections"] = threads_after_repeats
checks["repeated_heap_growth_bounded"] = (heap_after - heap_before) < 100_000
checks["repeated_rss_growth_bounded"] =
  rss_before.nil? || rss_after.nil? ? false : (rss_after - rss_before) < 50_000
checks["repeated_no_thread_leak"] = threads_after_repeats <= baseline_threads

ok = checks.values.all? { |v| v == true }
result["status"] = ok ? "PASS" : "FAIL"
puts JSON.pretty_generate(result)
exit(ok ? 0 : 1)
