# frozen_string_literal: true

# Standalone stdio transport fixture (M2-F, issue #45).
#
# Exercises the actual RubyMCP::Transport::Stdio over real stdin/stdout
# pipes on both CRuby and the pinned Spinel. The fixture only maps typed
# transport outcomes through M1 Envelope builders; it does not implement
# session state, tool dispatch or product server behavior. Diagnostics
# go to stderr only; stdout carries complete JSON-RPC messages or nothing.

require_relative "../../../lib/ruby_mcp"

Stdio = RubyMCP::Transport::Stdio
Envelope = RubyMCP::Protocol::Envelope

transport = Stdio.new(input: $stdin, output: $stdout)
$stderr.puts("stdio-fixture ready")
$stderr.flush

begin
  loop do
    outcome = transport.read_outcome
    klass = outcome.class
    if Stdio::Frame.equal?(klass)
      classified = Envelope.process(outcome.text)
      cklass = classified.class
      if Envelope::Invalid.equal?(cklass)
        transport.write_message(Envelope.reply_json(classified.reply))
      elsif Envelope::Request.equal?(cklass)
        result = Envelope.result_envelope(classified.id, { "ok" => true })
        transport.write_message(Envelope.reply_json(result))
      else
        # Notification or inbound response-shaped frame: silence (D-2/D-3).
      end
    elsif Stdio::OversizeFrame.equal?(klass)
      envelope = Envelope.error_envelope(Envelope::INVALID_REQUEST)
      transport.write_message(Envelope.reply_json(envelope))
    elsif Stdio::InvalidEncoding.equal?(klass)
      envelope = Envelope.error_envelope(Envelope::PARSE_ERROR)
      transport.write_message(Envelope.reply_json(envelope))
    elsif Stdio::EndOfInput.equal?(klass)
      break
    else
      $stderr.puts("stdio-fixture read failure")
      $stderr.flush
      exit 1
    end
  end
rescue Stdio::WriteFailure
  $stderr.puts("stdio-fixture write failure")
  $stderr.flush
  exit 1
end
