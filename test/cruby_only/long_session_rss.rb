#!/usr/bin/env ruby
# frozen_string_literal: true

# CRuby-only RSS observation for issue #79 (long-session regression,
# separate from the hard outstanding-state bounds asserted in
# test/server/long_session_test.rb). Drives the real
# RubyMCP::Server#serve_stdio over a generated wire stream of more than
# 4,096 valid distinct requests with cumulative ID bytes above 4 MiB,
# sampling this process's RSS (post-GC) at checkpoints.
#
# RSS is a process-level observation, not a hard state bound: it
# includes runtime/allocator overhead and transient per-frame garbage.
# The bounded outstanding-state invariant is proven by the product test
# and the tracker unit test.

require "json"
require_relative "../../lib/ruby_mcp"
require_relative "../../examples/stdio_server/tools/echo_tool"

SERVER_INFO = { "name" => "ruby-mcp-long-session-rss", "version" => "0.1.0" }.freeze
VALID_TOTAL = 4_300
LARGE_ID_TOTAL = 1_100
LARGE_ID_PREFIX = "L" * 4_096
CHECKPOINTS = [100, 1_000, 2_000, 3_000, 4_200].freeze

def rss_kb
  out = IO.popen(["ps", "-o", "rss=", "-p", Process.pid.to_s], &:read)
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

# Generates frames on demand (no retained input buffer) and samples RSS
# at checkpoints. Frames after the first VALID_TOTAL are the
# notifications/initialized handshake and a final tool call.
class RssStreamInput
  attr_reader :valid_emitted, :id_bytes

  def initialize(samples)
    @samples = samples
    @phase = :init
    @index = 0
    @buffer = +""
    @buffer.force_encoding(Encoding::BINARY)
    @valid_emitted = 0
    @id_bytes = 0
    @checkpoint_index = 0
  end

  def readpartial(max_bytes)
    if @buffer.bytesize == 0
      next_frame = build_next_frame
      raise EOFError, "end of input" if next_frame.nil?

      @buffer = String.new(next_frame)
      @buffer.force_encoding(Encoding::BINARY)
    end
    size = @buffer.bytesize < max_bytes ? @buffer.bytesize : max_bytes
    chunk = @buffer.slice(0, size)
    @buffer = @buffer.slice(size, @buffer.bytesize - size) || +""
    chunk
  end

  private

  def build_next_frame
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
        @phase = :final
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
      sample_checkpoint(i + 1)
      return frame_for(i)
    end
    nil
  end

  def sample_checkpoint(count)
    return if @checkpoint_index >= CHECKPOINTS.length
    return unless count == CHECKPOINTS[@checkpoint_index]

    GC.start
    @samples << { "valid_requests" => count, "rss_kb" => rss_kb }
    @checkpoint_index += 1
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

samples = []
GC.start
start_rss = rss_kb

server = RubyMCP::Server.new(server_info: SERVER_INFO, instructions: "RSS observation")
server.register(EchoTool::METADATA, EchoTool.new)
server.seal

input = RssStreamInput.new(samples)
output = DiscardOutput.new
status = server.serve_stdio(input: input, output: output)

GC.start
end_rss = rss_kb

report = {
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
puts JSON.generate(report)
exit(status == 0 ? 0 : 1)
