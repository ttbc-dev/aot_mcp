# frozen_string_literal: true

# Product contract test for the M2-F bounded LF stdio transport (issue
# #45): strict LF/UTF-8 framing, 1 MiB accumulation limit and resync,
# chunked reassembly, EOF/tail handling, bounded output writes and
# deterministic transport failures. Expectations are authored from
# docs/server-contract.md (M2-A) and M0-C evidence; no M0 probe is loaded.

require_relative "../support/assertions"
require_relative "../../lib/ruby_mcp"

Stdio = RubyMCP::Transport::Stdio
MAX_FRAME_BYTES = Stdio::MAX_FRAME_BYTES
READ_CHUNK_BYTES = Stdio::READ_CHUNK_BYTES
MAX_OUTPUT_BYTES = Stdio::MAX_OUTPUT_BYTES

class ChunkInput
  attr_accessor :transport
  attr_reader :max_pending

  def initialize(chunks)
    @chunks = chunks
    @index = 0
    @max_pending = 0
  end

  def readpartial(max_bytes)
    if @transport
      pending = @transport.pending_bytesize
      @max_pending = pending if pending > @max_pending
    end
    if @index >= @chunks.length
      raise EOFError, "end of input"
    end
    chunk = @chunks[@index]
    @index += 1
    if chunk.bytesize > max_bytes
      raise "test input chunk exceeds readpartial bound"
    end
    chunk
  end

  # True once every queued chunk has been handed to the transport. Lets a
  # test pin which read_outcome branch ran: an oversize outcome returned
  # with input still queued means the transport crossed the limit before
  # seeing LF and entered discard mode; an oversize outcome with all
  # chunks consumed means the complete-line branch classified the frame.
  def consumed_all?
    @index >= @chunks.length
  end
end

class FailingInput
  def initialize(kind)
    @kind = kind
  end

  def readpartial(_max_bytes)
    if @kind == :io_error
      raise IOError, "read failed"
    end
    raise EOFError, "end of input"
  end
end

class RecordingOutput
  attr_reader :writes, :flushes
  attr_accessor :mode

  def initialize
    @writes = []
    @flushes = 0
    @mode = :ok
  end

  def write(data)
    @writes << String.new(data)
    if @mode == :write_error
      raise IOError, "write failed"
    elsif @mode == :short
      return data.bytesize - 1
    end
    data.bytesize
  end

  def flush
    @flushes += 1
    if @mode == :flush_error
      raise IOError, "flush failed"
    end
    nil
  end
end

class CountingOutput
  attr_reader :bytes_written, :flushes

  def initialize
    @bytes_written = 0
    @flushes = 0
  end

  def write(data)
    @bytes_written += data.bytesize
    data.bytesize
  end

  def flush
    @flushes += 1
    nil
  end
end

def binary(string)
  out = String.new(string)
  out.force_encoding(Encoding::BINARY)
  out
end

def chunks_of(bytes, size = READ_CHUNK_BYTES)
  out = []
  offset = 0
  while offset < bytes.bytesize
    out << bytes.slice(offset, size)
    offset += size
  end
  out
end

def assert_frame(transport, expected, label)
  outcome = transport.read_outcome
  assert_equal(Stdio::Frame, outcome.class, "#{label}: frame outcome")
  assert_equal(expected, outcome.text, "#{label}: frame text")
  assert_equal(Encoding::UTF_8, outcome.text.encoding, "#{label}: UTF-8 text")
  assert(outcome.text.frozen?, "#{label}: frame text frozen")
  assert(outcome.frozen?, "#{label}: frame frozen")
  outcome
end

def assert_invalid_encoding(transport, reason, label)
  outcome = transport.read_outcome
  assert_equal(Stdio::InvalidEncoding, outcome.class, "#{label}: invalid encoding outcome")
  assert_equal(reason, outcome.reason, "#{label}: encoding reason")
  outcome
end

# --- Strict LF framing, chunked reassembly, blank lines ---------------

json_utf8 = '{"jsonrpc":"2.0","id":2,"method":"probe/utf8","params":{"s":"日本語"}}'
raw_utf8 = binary(json_utf8)
# Split inside the multi-byte 日 bytes so no chunk boundary aligns with
# a character boundary. The offset is computed from the actual byte
# position — hardcoded offsets silently drift back into ASCII when the
# JSON prefix changes length.
multibyte = raw_utf8.index("日".b)
parts = [
  raw_utf8.slice(0, multibyte + 1),
  raw_utf8.slice(multibyte + 1, 1),
  raw_utf8.slice(multibyte + 2, raw_utf8.bytesize - multibyte - 2)
]
input = ChunkInput.new(parts + [binary("\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
input.transport = transport
assert_frame(transport, json_utf8, "split multibyte UTF-8 frame reassembled")

# Coalesced/pipelined frames in one read chunk arrive in order; blank
# LF-only lines are skipped; a whitespace-only line is handed on.
input = ChunkInput.new([
  binary("\n\n{\"a\":1}\n\n   \n{\"b\":2}\n\n")
])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_frame(transport, '{"a":1}', "first coalesced frame")
assert_frame(transport, "   ", "whitespace-only line passed to codec")
assert_frame(transport, '{"b":2}', "third coalesced frame after blanks")
assert_equal(Stdio::EndOfInput, transport.read_outcome.class, "EOF after coalesced frames")
assert_equal(Stdio::EndOfInput, transport.read_outcome.class, "EOF is terminal")

# Transport does not decode JSON: arbitrary non-JSON bytes are a Frame.
input = ChunkInput.new([binary("not json at all\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_frame(transport, "not json at all", "transport leaves JSON decoding to codec")

# --- Trailing CR and invalid UTF-8 ------------------------------------

input = ChunkInput.new([binary("{\"jsonrpc\":\"2.0\"}\r\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_invalid_encoding(transport, "trailing_cr", "CRLF terminator rejected")

input = ChunkInput.new([binary("\r\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_invalid_encoding(transport, "trailing_cr", "bare CRLF line is not blank")

bad_utf8 = binary("\xFF\xFE")
input = ChunkInput.new([bad_utf8 + binary("\n"), binary("{\"ok\":true}\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_invalid_encoding(transport, "invalid_utf8", "invalid UTF-8 frame rejected")
assert_frame(transport, '{"ok":true}', "valid frame served after invalid UTF-8")

# Trailing CR takes precedence over invalid UTF-8 (strict LF check first).
input = ChunkInput.new([bad_utf8 + binary("\r\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_invalid_encoding(transport, "trailing_cr", "trailing CR precedes UTF-8 check")

# --- Partial frame, unterminated tail and EOF -------------------------

input = ChunkInput.new([binary("{\"partial\":")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_equal(Stdio::EndOfInput, transport.read_outcome.class,
             "unterminated tail at EOF is dropped silently")
assert_equal(0, transport.pending_bytesize, "pending tail cleared at EOF")
assert_equal(Stdio::EndOfInput, transport.read_outcome.class, "EOF remains terminal")

# A complete frame before EOF is still delivered before EndOfInput.
input = ChunkInput.new([binary("{\"a\":1}\n{\"tail\":")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_frame(transport, '{"a":1}', "complete frame before EOF")
assert_equal(Stdio::EndOfInput, transport.read_outcome.class,
             "unterminated tail after complete frame dropped")

# --- 1 MiB accumulation limit, precedence and resync ------------------

exact = binary("x" * MAX_FRAME_BYTES)
input = ChunkInput.new(chunks_of(exact) + [binary("\n{\"after\":1}\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
input.transport = transport
outcome = transport.read_outcome
assert_equal(Stdio::Frame, outcome.class, "exact 1 MiB frame admitted")
assert_equal(MAX_FRAME_BYTES, outcome.text.bytesize, "exact 1 MiB frame size")
assert_frame(transport, '{"after":1}', "frame after exact-limit frame")
assert(input.max_pending <= MAX_FRAME_BYTES + READ_CHUNK_BYTES,
       "retained pending bytes bounded by limit plus one read chunk")

# Over limit complete line with LF: pending sits exactly at the limit
# when the chunk carrying the crossing byte and the LF arrives, so the
# line is classified through the complete-line oversize branch — not
# discard mode, which would return before consuming later chunks.
over_line = binary("y" * MAX_FRAME_BYTES)
input = ChunkInput.new(chunks_of(over_line) + [binary("y\n{\"next\":1}\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
input.transport = transport
assert_equal(Stdio::OversizeFrame, transport.read_outcome.class,
             "overlimit complete line emits one oversize outcome")
assert(input.consumed_all?,
       "complete-line oversize branch: LF chunk consumed before outcome")
assert_frame(transport, '{"next":1}', "resync after overlimit line")
assert(input.max_pending <= MAX_FRAME_BYTES + READ_CHUNK_BYTES,
       "overlimit pending bounded")

# Size precedes content checks: over-limit line ending in CR is oversize.
over_cr = binary("z" * (MAX_FRAME_BYTES + 1) + "\r")
input = ChunkInput.new(chunks_of(over_cr) + [binary("\n{\"ok\":1}\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_equal(Stdio::OversizeFrame, transport.read_outcome.class,
             "size precedes trailing-CR check")
assert_frame(transport, '{"ok":1}', "recovery after oversize CR frame")

# Over limit without LF: outcome immediately on crossing, then discard
# through LF without accumulating discarded bytes.
first_chunk = binary("q" * READ_CHUNK_BYTES)
crossing_chunks = []
i = 0
while i < (MAX_FRAME_BYTES / READ_CHUNK_BYTES)
  crossing_chunks << first_chunk
  i += 1
end
crossing_chunks << binary("0123456789") # crosses 1 MiB without LF
discard_chunks = []
j = 0
while j < 300
  discard_chunks << first_chunk
  j += 1
end
input = ChunkInput.new(crossing_chunks + discard_chunks + [binary("\n{\"resync\":1}\n")])
transport = Stdio.new(input: input, output: RecordingOutput.new)
input.transport = transport
assert_equal(Stdio::OversizeFrame, transport.read_outcome.class,
             "overlimit without LF emits immediately on crossing")
assert_frame(transport, '{"resync":1}', "endless discard resyncs at LF")
assert(input.max_pending <= MAX_FRAME_BYTES + READ_CHUNK_BYTES,
       "discard mode never accumulates beyond one pending frame bound")
assert(transport.pending_bytesize <= MAX_FRAME_BYTES + READ_CHUNK_BYTES,
       "pending bytes bounded after resync")

# An oversize frame ended by EOF is reported once, then EOF (no repeat).
input = ChunkInput.new(crossing_chunks)
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_equal(Stdio::OversizeFrame, transport.read_outcome.class,
             "oversize crossing before EOF")
assert_equal(Stdio::EndOfInput, transport.read_outcome.class,
             "EOF during discard is clean and does not repeat oversize")

# --- Read failures ----------------------------------------------------

input = FailingInput.new(:io_error)
transport = Stdio.new(input: input, output: RecordingOutput.new)
assert_equal(Stdio::ReadFailure, transport.read_outcome.class, "read failure outcome")
assert_equal(0, transport.pending_bytesize, "read failure clears pending bytes")

# --- Output writes, validation and failures ---------------------------

output = RecordingOutput.new
transport = Stdio.new(input: ChunkInput.new([]), output: output)
message = '{"jsonrpc":"2.0","id":1,"result":{}}'
assert_equal(nil, transport.write_message(message), "write_message returns nil")
assert_equal(1, output.writes.length, "one write per message")
assert_equal(message + "\n", output.writes[0], "exact message bytes plus one LF")
assert_equal(1, output.flushes, "write flushes once")

transport.write_message('{"id":2}')
assert_equal(2, output.writes.length, "second message written separately")
assert_equal("{\"id\":2}\n", output.writes[1], "no batching between messages")
assert_equal(2, output.flushes, "second message flushed")

# Invalid output is rejected before any write.
invalid_messages = [
  ["non-string", 42],
  ["nil", nil],
  ["empty", ""],
  ["raw LF", "{\n\"a\":1}"],
  ["invalid UTF-8", bad_utf8],
  ["oversize rejected before copy", "a" * (MAX_OUTPUT_BYTES + 1)]
]
invalid_messages.each do |label, value|
  bad_output = RecordingOutput.new
  bad_transport = Stdio.new(input: ChunkInput.new([]), output: bad_output)
  assert_raises(Stdio::InvalidOutput, "#{label} output rejected") do
    bad_transport.write_message(value)
  end
  assert_equal(0, bad_output.writes.length, "#{label}: nothing written")
  assert_equal(0, bad_output.flushes, "#{label}: no flush")
end

# Exact output limit is admitted (counting sink avoids extra copies).
counting = CountingOutput.new
limit_transport = Stdio.new(input: ChunkInput.new([]), output: counting)
limit_message = "a" * MAX_OUTPUT_BYTES
limit_transport.write_message(limit_message)
assert_equal(MAX_OUTPUT_BYTES + 1, counting.bytes_written,
             "exact output limit plus LF admitted")
assert_equal(1, counting.flushes, "exact output limit flushed")

# Short write: WriteFailure, no retry, no flush.
short_output = RecordingOutput.new
short_output.mode = :short
short_transport = Stdio.new(input: ChunkInput.new([]), output: short_output)
assert_raises(Stdio::WriteFailure, "short write raises WriteFailure") do
  short_transport.write_message('{"id":1}')
end
assert_equal(1, short_output.writes.length, "short write is not retried")
assert_equal(0, short_output.flushes, "short write does not flush")

# Write failure: WriteFailure, no retry.
write_output = RecordingOutput.new
write_output.mode = :write_error
write_transport = Stdio.new(input: ChunkInput.new([]), output: write_output)
assert_raises(Stdio::WriteFailure, "write error raises WriteFailure") do
  write_transport.write_message('{"id":1}')
end
assert_equal(1, write_output.writes.length, "write error is not retried")
assert_equal(0, write_output.flushes, "write error does not flush")

# Flush failure: WriteFailure after one write, no retry.
flush_output = RecordingOutput.new
flush_output.mode = :flush_error
flush_transport = Stdio.new(input: ChunkInput.new([]), output: flush_output)
assert_raises(Stdio::WriteFailure, "flush error raises WriteFailure") do
  flush_transport.write_message('{"id":1}')
end
assert_equal(1, flush_output.writes.length, "flush failure does not retry write")
assert_equal(1, flush_output.flushes, "flush attempted once")

puts "stdio: PASS"
