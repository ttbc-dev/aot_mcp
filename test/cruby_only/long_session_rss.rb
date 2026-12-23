#!/usr/bin/env ruby
# frozen_string_literal: true

# CRuby-only RSS observation for issue #79 (long-session regression,
# separate from the hard outstanding-state bounds asserted in
# test/server/long_session_test.rb). Drives a generated wire stream of
# more than 4,096 valid distinct requests with cumulative ID bytes above
# 4 MiB and samples RSS at checkpoints.
#
#   ruby test/cruby_only/long_session_rss.rb            # in-process CRuby server
#   ruby test/cruby_only/long_session_rss.rb --bin PATH # external compiled server
#
# RSS is a process-level observation, not a hard state bound: it
# includes runtime/allocator overhead and transient per-frame garbage.
# The bounded outstanding-state invariant is proven by the product test
# and the tracker unit test.

require "json"
require "open3"
require_relative "../../lib/ruby_mcp"
require_relative "../../examples/stdio_server/tools/echo_tool"

SERVER_INFO = { "name" => "ruby-mcp-long-session-rss", "version" => "0.1.0" }.freeze
VALID_TOTAL = 4_300
LARGE_ID_TOTAL = 1_100
LARGE_ID_PREFIX = "L" * 4_096
CHECKPOINTS = [100, 1_000, 2_000, 3_000, 4_200].freeze

def rss_kb(pid)
  out = IO.popen(["ps", "-o", "rss=", "-p", pid.to_s], &:read)
  out.to_s.strip.to_i
end

def frame(hash)
  JSON.generate(hash) + "\n"
end

def id_for(index)
  return "#{LARGE_ID_PREFIX}-#{index}" if index < LARGE_ID_TOTAL

  if index % 2 == 0
    return 10_000 + index
  end
  "id-日本語-#{index}"
end

def frame_for(index)
  id = id_for(index)
  if index % 5 == 0
    frame(
      "jsonrpc" => "2.0", "id" => id, "method" => "tools/call",
      "params" => { "name" => "echo", "arguments" => { "text" => "v#{index}" } }
    )
  elsif index % 7 == 0
    frame("jsonrpc" => "2.0", "id" => id, "method" => "tools/list")
  else
    frame("jsonrpc" => "2.0", "id" => id, "method" => "ping")
  end
end

# Generates frames on demand (no retained input buffer). Frames are:
# initialize, notifications/initialized (silent), VALID_TOTAL valid
# distinct requests, then a final valid tool call.
class FrameSource
  attr_reader :valid_emitted, :id_bytes

  def initialize
    @phase = :init
    @index = 0
    @valid_emitted = 0
    @id_bytes = 0
  end

  def next_frame
    if @phase == :init
      @phase = :notification
      return frame(
        "jsonrpc" => "2.0", "id" => "init-1", "method" => "initialize",
        "params" => {
          "protocolVersion" => "2025-11-25",
          "capabilities" => {},
          "clientInfo" => { "name" => "rss-fixture", "version" => "1.0" }
        }
      )
    end
    if @phase == :notification
      @phase = :valid
      return frame("jsonrpc" => "2.0", "method" => "notifications/initialized")
    end
    if @phase == :valid
      if @index >= VALID_TOTAL
        @phase = :done
        return frame(
          "jsonrpc" => "2.0", "id" => "final-call", "method" => "tools/call",
          "params" => { "name" => "echo", "arguments" => { "text" => "done" } }
        )
      end
      i = @index
      @index += 1
      @valid_emitted += 1
      id = id_for(i)
      @id_bytes += id.is_a?(String) ? id.bytesize : id.to_s.bytesize
      return frame_for(i)
    end
    nil
  end
end

# In-process CRuby mode: streams generated frames into Server#serve_stdio
# and samples this process's RSS (post-GC) at checkpoints.
class RssStreamInput
  def initialize(samples)
    @samples = samples
    @source = FrameSource.new
    @buffer = +""
    @buffer.force_encoding(Encoding::BINARY)
    @next_checkpoint = 0
  end

  def valid_emitted
    @source.valid_emitted
  end

  def id_bytes
    @source.id_bytes
  end

  def readpartial(max_bytes)
    if @buffer.bytesize == 0
      next_frame = @source.next_frame
      raise EOFError, "end of input" if next_frame.nil?

      @buffer = String.new(next_frame)
      @buffer.force_encoding(Encoding::BINARY)
      sample_checkpoint
    end
    size = @buffer.bytesize < max_bytes ? @buffer.bytesize : max_bytes
    chunk = @buffer.slice(0, size)
    @buffer = @buffer.slice(size, @buffer.bytesize - size) || +""
    chunk
  end

  private

  def sample_checkpoint
    return if @next_checkpoint >= CHECKPOINTS.length
    count = @source.valid_emitted
    return unless count == CHECKPOINTS[@next_checkpoint]

    GC.start
    @samples << { "valid_requests" => count, "rss_kb" => rss_kb(Process.pid) }
    @next_checkpoint += 1
  end
end

class DiscardOutput
  attr_reader :replies, :bytes

  def initialize
    @replies = 0
    @bytes = 0
  end

  def write(data)
    @replies += 1
    @bytes += data.bytesize
    data.bytesize
  end

  def flush
    nil
  end
end

def run_in_process(samples)
  GC.start
  start_rss = rss_kb(Process.pid)

  server = RubyMCP::Server.new(server_info: SERVER_INFO, instructions: "RSS observation")
  server.register(EchoTool::METADATA, EchoTool.new)
  server.seal

  input = RssStreamInput.new(samples)
  output = DiscardOutput.new
  status = server.serve_stdio(input: input, output: output)

  GC.start
  end_rss = rss_kb(Process.pid)
  {
    "mode" => "in-process",
    "platform" => "#{RbConfig::CONFIG["host_os"]}/#{RbConfig::CONFIG["host_cpu"]}",
    "ruby" => RUBY_VERSION,
    "valid_requests" => input.valid_emitted,
    "cumulative_id_bytes" => input.id_bytes,
    "status" => status,
    "replies" => output.replies,
    "output_bytes" => output.bytes,
    "rss_kb_start" => start_rss,
    "rss_kb_samples" => samples,
    "rss_kb_end" => end_rss
  }
end

# External compiled-binary mode: spawns the server, writes generated
# frames, drains stdout in a thread and samples the child's RSS on a
# sampler thread while the session runs (the parent's read position
# lags the child's processing, so samples are time-based observations,
# not exact checkpoint snapshots).
def run_binary(bin, samples)
  source = FrameSource.new
  stdin, stdout, stderr, wait_thr = Open3.popen3(bin)
  child_pid = wait_thr.pid
  stderr_thread = Thread.new do
    begin
      stderr.read
    rescue StandardError
      nil
    end
  end

  sampler = nil

  writer = Thread.new do
    begin
      while (out = source.next_frame)
        stdin.write(out)
      end
      stdin.close
    rescue StandardError
      nil
    end
  end

  replies = 0
  bytes = 0
  begin
    while (line = stdout.gets)
      replies += 1
      bytes += line.bytesize
      if replies == 1 && sampler.nil?
        # Start sampling only after the server is up and has answered
        # initialize, so spawn-time transients are not recorded.
        sampler = Thread.new do
          while wait_thr.alive?
            kb = rss_kb(child_pid)
            samples << kb if kb > 0
            sleep 0.05
          end
        end
      end
    end
  rescue StandardError
    nil
  end
  writer.join
  status = wait_thr.value
  sampler.join if sampler
  stderr_thread.join
  rss_min = nil
  rss_max = nil
  k = 0
  while k < samples.length
    value = samples[k]
    rss_min = value if rss_min.nil? || value < rss_min
    rss_max = value if rss_max.nil? || value > rss_max
    k += 1
  end
  {
    "mode" => "binary",
    "binary" => bin,
    "platform" => "#{RbConfig::CONFIG["host_os"]}/#{RbConfig::CONFIG["host_cpu"]}",
    "ruby_driver" => RUBY_VERSION,
    "valid_requests" => source.valid_emitted,
    "cumulative_id_bytes" => source.id_bytes,
    "exit_status" => status.nil? ? nil : status.exitstatus,
    "replies" => replies,
    "output_bytes" => bytes,
    "rss_kb_min" => rss_min,
    "rss_kb_max" => rss_max,
    "rss_kb_samples" => samples
  }
end

bin = nil
i = 0
while i < ARGV.length
  if ARGV[i] == "--bin"
    bin = ARGV[i + 1]
    i += 2
  else
    abort "usage: long_session_rss.rb [--bin PATH]"
  end
end

samples = []
report =
  if bin.nil?
    run_in_process(samples)
  else
    run_binary(bin, samples)
  end
puts JSON.generate(report)
ok = report["status"] == 0 || report["exit_status"] == 0
exit(ok ? 0 : 1)
