# frozen_string_literal: true

module RubyMCP
  # Transport layer (M2-F, issue #45): bounded byte framing and wire I/O,
  # independent of session lifecycle, registry, schema evaluation and MCP
  # method dispatch. The stdio implementation owns strict LF framing,
  # accumulation/input limits, typed read outcomes and complete-message
  # writes with LF + flush. JSON decoding and JSON-RPC classification stay
  # in M1 (Protocol::Envelope / JSONCodec) and are invoked by composition.
  module Transport
    class Stdio
      MAX_FRAME_BYTES = 1_048_576
      READ_CHUNK_BYTES = 4_096
      MAX_OUTPUT_BYTES = 8_388_608

      # Typed configuration/I/O failures. Callers rescue these literal
      # classes; no exception text is ever written to stdout.
      class Error < StandardError; end
      class InvalidOutput < Error; end
      class WriteFailure < Error; end

      # A complete, non-empty frame: valid UTF-8 bytes before LF, with no
      # trailing CR. #text is a module-owned frozen UTF-8 String ready for
      # Protocol::Envelope.process.
      class Frame
        attr_reader :text

        def initialize(text:)
          @text = text
          freeze
        end
      end

      # The input crossed MAX_FRAME_BYTES. Returned exactly once per
      # oversize frame (with or without LF); the transport then discards
      # through the next LF or EOF without accumulating discarded bytes.
      class OversizeFrame
        def initialize
          freeze
        end
      end

      # A complete frame rejected by strict LF/UTF-8 framing. reason is a
      # local diagnostic ("trailing_cr" or "invalid_utf8"), not wire text.
      class InvalidEncoding
        attr_reader :reason

        def initialize(reason:)
          @reason = reason
          freeze
        end
      end

      # EOF: the unterminated tail (if any) was dropped; clean shutdown.
      class EndOfInput
        def initialize
          freeze
        end
      end

      # Unrecoverable read I/O failure; composition closes with failure.
      class ReadFailure
        def initialize
          freeze
        end
      end

      def initialize(input:, output:)
        @input = input
        @output = output
        @pending = binary_buffer
        @discarding = false
      end

      # Return the next typed outcome in stream order:
      #   Frame | OversizeFrame | InvalidEncoding | EndOfInput | ReadFailure
      # Blank LF-only lines are skipped silently. An incomplete frame
      # blocks waiting for more input (readpartial) and yields nothing.
      def read_outcome
        loop do
          if @discarding
            outcome = read_discard_chunk
            return outcome unless outcome.nil?
            next
          end

          newline = index_of_lf(@pending)
          if newline
            line = @pending.slice(0, newline)
            @pending = slice_remainder(@pending, newline + 1)
            if byte_length(line) > MAX_FRAME_BYTES
              return OversizeFrame.new
            end
            next if byte_length(line) == 0
            return classify_complete_frame(line)
          end

          if byte_length(@pending) > MAX_FRAME_BYTES
            @pending = binary_buffer
            @discarding = true
            return OversizeFrame.new
          end

          chunk = read_chunk
          return chunk unless ::String.equal?(exact_class(chunk))
          @pending << chunk
        end
      end

      # Validate and write one complete serialized JSON-RPC message:
      # all bytes plus exactly one LF, then flush. Returns nil on success;
      # raises InvalidOutput before writing for an invalid message and
      # WriteFailure on short write / write failure / flush failure.
      # Never retries after a potentially partial write.
      def write_message(message)
        payload = validated_copy(message)
        payload << "\n"
        begin
          written = @output.write(payload)
          unless ::Integer.equal?(exact_class(written)) && written == byte_length(payload)
            raise WriteFailure, "short write"
          end
          @output.flush
        rescue WriteFailure
          raise
        rescue StandardError
          raise WriteFailure, "write failed"
        end
        nil
      end

      # Diagnostic bound for tests/composition: bytes retained for the
      # in-progress frame. Never exceeds MAX_FRAME_BYTES + READ_CHUNK_BYTES.
      def pending_bytesize
        byte_length(@pending)
      end

      private

      def read_chunk
        chunk = @input.readpartial(READ_CHUNK_BYTES)
        unless ::String.equal?(exact_class(chunk))
          return finish_read_failure
        end

        copy = String.new(chunk)
        copy.force_encoding(Encoding::BINARY)
        return finish_end_of_input if byte_length(copy) == 0
        copy
      rescue EOFError
        finish_end_of_input
      rescue StandardError
        finish_read_failure
      end

      def read_discard_chunk
        chunk = read_chunk
        return chunk unless ::String.equal?(exact_class(chunk))

        newline = index_of_lf(chunk)
        if newline.nil?
          # Drop the whole chunk: discard mode never accumulates bytes.
          return nil
        end
        @pending = slice_remainder(chunk, newline + 1)
        @discarding = false
        nil
      end

      def classify_complete_frame(line)
        if line.end_with?("\r")
          return InvalidEncoding.new(reason: "trailing_cr")
        end
        text = String.new(line)
        text.force_encoding(Encoding::UTF_8)
        unless text.valid_encoding?
          return InvalidEncoding.new(reason: "invalid_utf8")
        end
        Frame.new(text: text.freeze)
      end

      def validated_copy(message)
        unless ::String.equal?(exact_class(message))
          raise InvalidOutput, "message must be a String"
        end
        # Bound size check precedes any copy: an over-limit caller String
        # is rejected without allocating a transport-owned copy, and a
        # singleton bytesize override on an exact String cannot spoof it.
        size = ::String.instance_method(:bytesize).bind(message).call
        if size == 0
          raise InvalidOutput, "message must not be empty"
        end
        if size > MAX_OUTPUT_BYTES
          raise InvalidOutput, "message exceeds #{MAX_OUTPUT_BYTES} bytes"
        end
        copy = String.new(message)
        unless encodable_string?(copy)
          raise InvalidOutput, "message must be valid UTF-8"
        end
        if contains_lf?(copy)
          raise InvalidOutput, "message must not contain a raw LF"
        end
        copy
      end

      def finish_end_of_input
        @pending = binary_buffer
        @discarding = false
        EndOfInput.new
      end

      def finish_read_failure
        @pending = binary_buffer
        @discarding = false
        ReadFailure.new
      end

      def binary_buffer
        buffer = String.new
        buffer.force_encoding(Encoding::BINARY)
        buffer
      end

      def slice_remainder(string, start)
        rest = string.slice(start, byte_length(string) - start)
        if rest.nil?
          binary_buffer
        else
          rest
        end
      end

      # All callers pass module-owned plain Strings (buffer/copy), so
      # direct String operations cannot dispatch on caller overrides.
      def index_of_lf(string)
        string.index("\n")
      end

      def contains_lf?(string)
        !string.index("\n").nil?
      end

      def encodable_string?(string)
        tag = ::String.instance_method(:encoding).bind(string).call
        (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
          ::String.instance_method(:valid_encoding?).bind(string).call
      end

      def byte_length(string)
        string.bytesize
      end

      def exact_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end
    end
  end
end
