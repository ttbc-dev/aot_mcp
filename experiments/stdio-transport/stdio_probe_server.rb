# frozen_string_literal: true

# M0-C probe server: bounded LF-delimited stdio framing (issue #4).
#
# One source, two runtimes: interpreted by CRuby 3.3.6 and compiled by the
# pinned Spinel build (docs/pins/toolchain.json). The driver
# (stdio_driver.rb) spawns this program and exercises the matrix.
#
# Bounds policy (documented in README.md — values fixed before
# implementation):
#   - frame: bytes preceding an LF (0x0A). No CRLF leniency — a trailing CR
#     is frame payload and makes JSON content malformed.
#   - MAX_FRAME_BYTES: accumulation limit enforced while reading; exceeding
#     it (with or without an LF) emits one frame_too_large reply, then input
#     is discarded until the frame's terminating LF or EOF (resync).
#   - READ_CHUNK: readpartial granularity; delivery boundaries are
#     meaningless to the framer.
#   - blank line (zero bytes): ignored. A CR-only line — e.g. an empty
#     CRLF line — is a non-empty frame ending in CR: malformed.
#   - invalid UTF-8 in a complete frame: invalid_utf8 reply.
#   - non-JSON content: malformed reply.
#   - precedence: the size limit is enforced before content rules — an
#     over-limit line gets frame_too_large even when it also ends in CR
#     or is otherwise malformed.
#   - EOF: pending unterminated tail discarded; eof summary frame emitted;
#     exit 0. discarded_frames counts every frame dropped by resync,
#     including a discard cut short by EOF.
#   - stdout carries only JSON frames; diagnostics go only to stderr.
#
# Spinel constraints honored here: literal-class rescue operands, no
# Set/Struct dispatch window, no splats of non-literal arrays, binary
# accumulation with explicit force_encoding (no IO#set_encoding).

require "json"

MAX_FRAME_BYTES = 1_048_576
READ_CHUNK = 4_096

$seq = 0
$errors = 0
$discarded = 0

def reply(frame)
  $stdout.write(JSON.generate(frame))
  $stdout.write("\n")
  $stdout.flush
end

def too_large_reply
  $errors += 1
  reply({ "ok" => false, "error" => "frame_too_large", "limit" => MAX_FRAME_BYTES })
end

def handle_line(line)
  return if line.empty?

  if line.end_with?("\r")
    $errors += 1
    reply({ "ok" => false, "error" => "malformed" })
    return
  end
  line.force_encoding(Encoding::UTF_8)
  unless line.valid_encoding?
    $errors += 1
    reply({ "ok" => false, "error" => "invalid_utf8" })
    return
  end
  begin
    JSON.parse(line)
  rescue JSON::ParserError
    $errors += 1
    reply({ "ok" => false, "error" => "malformed" })
    return
  end
  $seq += 1
  reply({ "ok" => true, "seq" => $seq, "bytes" => line.bytesize })
end

$stderr.puts("stdio-probe-server ready")
$stderr.flush

# Accumulate raw bytes; LF is the only frame boundary. In :discard mode the
# buffer is cleared per chunk so an unterminated oversize stream stays
# bounded too.
buf = +"".b
discarding = false
begin
  loop do
    buf << $stdin.readpartial(READ_CHUNK)
    loop do
      nl = buf.index("\n")
      if discarding
        if nl
          $discarded += 1
          buf = buf.slice(nl + 1, buf.bytesize - nl - 1) || +"".b
          discarding = false
        else
          buf.clear
          break
        end
      elsif nl
        line = buf.slice(0, nl)
        buf = buf.slice(nl + 1, buf.bytesize - nl - 1) || +"".b
        if line.bytesize > MAX_FRAME_BYTES
          too_large_reply
        else
          handle_line(line)
        end
      elsif buf.bytesize > MAX_FRAME_BYTES
        too_large_reply
        discarding = true
        buf.clear
      else
        break
      end
    end
  end
rescue EOFError
  # Clean shutdown: the unterminated tail in buf is discarded per policy.
  # A discard cut short by EOF still dropped a frame's bytes — count it.
  $discarded += 1 if discarding
end

reply({ "ok" => true, "event" => "eof", "frames" => $seq,
        "errors" => $errors, "discarded_frames" => $discarded })
$stderr.puts("eof")
$stderr.flush
