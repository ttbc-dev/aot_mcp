# frozen_string_literal: true

require_relative "protocol/envelope"
require_relative "protocol/json_codec"
require_relative "protocol/payload"
require_relative "transport/stdio"

module AotMCP
  # Per-request server-owned handler execution context (v0.2.0, issue
  # #117 / ADR 0012). Context-aware handlers receive this object as the
  # second argument of `call(arguments, context)`; legacy
  # `call(arguments)` handlers never receive it.
  #
  # This file implements the ADR 0012 HandlerContext methods assigned to
  # issues #117 and #119:
  #
  #   #request_id      exact owned request ID (String or Integer)
  #   #progress_token  exact owned validated token (String/Integer/nil)
  #   #progress(value, total: nil, message: nil)
  #   #log(level, data, logger: nil)
  #
  # The remaining ADR 0012 HandlerContext methods are deliberately NOT
  # implemented here and are owned by later issue #118 (v0.2.0-G):
  #
  #   #cancelled?, #deadline_at, #deadline_exceeded? and bounded-mode
  #   context behavior
  #
  # Direct construction is internal/unsupported. The server constructs
  # one context per active request and passes the connection writer so
  # every progress emission is one complete M1-serialized JSON-RPC
  # notification envelope + LF through the single writer. A detached
  # context constructed for direct ToolDispatch/Boundary use is inert:
  # valid progress calls validate and return false without writing.
  #
  # Ordering and thread safety: progress emissions and terminal commit
  # share one per-context Mutex, so concurrent handler-thread progress
  # calls cannot interleave envelopes or race the request's terminal
  # reply. Once the terminal reply is committed (or the context is
  # closed/fatal) the context stays inert even if a handler retained it.
  class HandlerContext
    # Internal server/direct-dispatch constructor. writer is nil for a
    # detached inert context; otherwise it is the single connection
    # writer (Transport::Stdio) that owns output serialization.
    # logging/logging_state carry the connection's opt-in logging
    # enablement and per-connection level source (Session::Lifecycle);
    # a detached context has neither and emits nothing.
    def initialize(request_id:, progress_token:, writer: nil,
                   logging: false, logging_state: nil)
      @request_id = own_id(request_id)
      @progress_token = own_token(progress_token)
      @writer = writer
      @logging = logging
      @logging_state = logging_state
      @active = !writer.nil?
      @fatal = false
      @last_progress = nil
      @mutex = Mutex.new
    end

    # Frozen owned copy of the exact request ID, or nil when unavailable
    # (detached direct-dispatch context without a readable request ID).
    def request_id
      @request_id
    end

    # Frozen owned copy of the exact validated progress token, or nil
    # when the active request supplied no token. Retained after close.
    def progress_token
      @progress_token
    end

    # Emit one notifications/progress notification for the active
    # request's validated token. Validates arguments before any effect:
    # value is a finite JSON number, optional total is a finite JSON
    # number >= value, optional message is a String. A request without a
    # token, an inactive/closed context, or a detached context returns
    # false and writes nothing for valid arguments. Accepted values must
    # strictly exceed the last accepted value for this active request;
    # invalid or non-increasing arguments raise ArgumentError without
    # writing or advancing the accepted sequence. An over-bound
    # notification raises ArgumentError before write. A writer failure
    # is fatal: the context becomes inert, the error propagates, and the
    # server closes the connection with status 1 without a terminal
    # reply even if the handler rescues the error.
    #
    # Shape and output-bound validation run before the no-token,
    # inactive, closed or detached short-circuit: a shape-valid
    # over-bound message raises ArgumentError in every context state
    # without writing or advancing state.
    def progress(value, total: nil, message: nil)
      params = validated_progress_params(value, total, message)
      json = progress_envelope_json(params)
      if byte_length(json) > Transport::Stdio::MAX_OUTPUT_BYTES
        raise ArgumentError, "progress notification exceeds output bound"
      end
      accepted = false
      @mutex.synchronize do
        if @active && !@fatal && !@progress_token.nil?
          last = @last_progress
          if !last.nil? && !(params.progress > last)
            raise ArgumentError, "progress must be strictly increasing"
          end
          begin
            @writer.write_message(json)
          rescue Transport::Stdio::WriteFailure
            @fatal = true
            @active = false
            raise
          rescue Transport::Stdio::InvalidOutput
            @fatal = true
            @active = false
            raise
          end
          @last_progress = params.progress
          accepted = true
        end
      end
      accepted
    end

    # Emit one notifications/message notification when logging is
    # enabled for this connection, the context is active, and the
    # requested level is at or above the connection's current log level.
    # Arguments validate first: level exact String in LOGGING_LEVELS,
    # logger nil or String, data an exact-class JSON value within codec
    # depth/value bounds and the notification output bound. Invalid or
    # over-bound arguments raise ArgumentError before any write and
    # never serialize invalid data. Disabled/inactive/closed contexts or
    # levels below the threshold return false and write nothing. A
    # writer failure is fatal to the connection and leaves the context
    # inert, same as progress.
    def log(level, data, logger: nil)
      params = validated_logging_params(level, data, logger)
      json = logging_envelope_json(params)
      if byte_length(json) > Transport::Stdio::MAX_OUTPUT_BYTES
        raise ArgumentError, "logging notification exceeds output bound"
      end
      accepted = false
      @mutex.synchronize do
        if log_emittable?(params.level)
          begin
            @writer.write_message(json)
          rescue Transport::Stdio::WriteFailure
            @fatal = true
            @active = false
            raise
          rescue Transport::Stdio::InvalidOutput
            @fatal = true
            @active = false
            raise
          end
          accepted = true
        end
      end
      accepted
    end

    # Internal: end the handler invocation scope at the exact moment the
    # handler's call method returns or raises. The context stays active
    # only while the handler call is running; any handler-created thread
    # progress call that already won the Mutex lock completes before this
    # returns, while later retained-context calls return false and write
    # nothing. Fatal writer state is preserved for terminal suppression.
    def close_handler_scope
      @mutex.synchronize do
        @active = false
      end
      nil
    end

    # Internal: run the request's terminal write while coordinating with
    # concurrent progress emissions, then mark the context inactive.
    # Returns :written when the block ran, or :fatal without yielding
    # when a progress emission already failed fatally (the caller must
    # suppress the terminal reply and close the connection with failure).
    def terminal_commit
      outcome = nil
      @mutex.synchronize do
        @active = false
        if @fatal
          outcome = :fatal
        else
          begin
            yield
            outcome = :written
          rescue Transport::Stdio::WriteFailure
            @fatal = true
            raise
          rescue Transport::Stdio::InvalidOutput
            @fatal = true
            raise
          end
        end
      end
      outcome
    end

    # Internal: whether a progress emission hit a fatal writer failure.
    def fatal?
      result = false
      @mutex.synchronize do
        result = @fatal
      end
      result
    end

    private

    def validated_progress_params(value, total, message)
      token = @progress_token.nil? ? 0 : @progress_token
      outcome = Protocol::Payload.build_progress_params(
        progress_token: token,
        progress: value,
        total: total,
        message: message
      )
      unless Protocol::Payload::ProgressParams.equal?(exact_class(outcome))
        raise ArgumentError, "invalid progress notification arguments"
      end
      outcome
    end

    def validated_logging_params(level, data, logger)
      outcome =
        begin
          Protocol::Payload.build_logging_message_params(
            level: level, data: data, logger: logger
          )
        rescue StandardError
          nil
        end
      unless Protocol::Payload::LoggingMessageParams.equal?(exact_class(outcome))
        raise ArgumentError, "invalid logging notification arguments"
      end
      outcome
    end

    def logging_envelope_json(params)
      envelope = Hash.new
      envelope["jsonrpc"] = Protocol::Envelope::JSONRPC_VERSION
      envelope["method"] = "notifications/message"
      envelope["params"] = params.to_h
      begin
        Protocol::Envelope.reply_json(envelope)
      rescue Protocol::CodecError
        raise ArgumentError, "logging notification cannot be encoded"
      end
    end

    # Caller holds @mutex. Filter against the connection's current log
    # level using the RFC 5424 severity order; equal emits.
    def log_emittable?(level)
      return false unless @active && !@fatal && @logging
      return false if @logging_state.nil?

      current = @logging_state.log_level
      level_rank = severity_rank(level)
      current_rank = severity_rank(current)
      return false if level_rank.nil? || current_rank.nil?
      level_rank >= current_rank
    end

    def severity_rank(level)
      klass = exact_class(level)
      return nil unless ::String.equal?(klass)

      levels = Protocol::Payload::LOGGING_LEVELS
      i = 0
      while i < levels.length
        if ::String.instance_method(:==).bind(level).call(levels[i])
          return i
        end
        i += 1
      end
      nil
    end

    def progress_envelope_json(params)
      envelope = Hash.new
      envelope["jsonrpc"] = Protocol::Envelope::JSONRPC_VERSION
      envelope["method"] = "notifications/progress"
      envelope["params"] = params.to_h
      begin
        Protocol::Envelope.reply_json(envelope)
      rescue Protocol::CodecError
        raise ArgumentError, "progress notification cannot be encoded"
      end
    end

    def own_id(value)
      return nil if value.nil?

      klass = exact_class(value)
      if ::Integer.equal?(klass)
        value
      elsif ::String.equal?(klass) && encodable_string?(value)
        String.new(value).freeze
      else
        nil
      end
    end

    def own_token(value)
      return nil if value.nil?

      klass = exact_class(value)
      if ::Integer.equal?(klass)
        value
      elsif ::String.equal?(klass) && encodable_string?(value)
        String.new(value).freeze
      else
        raise ArgumentError, "progress_token must be a String, Integer or nil"
      end
    end

    def encodable_string?(string)
      tag = ::String.instance_method(:encoding).bind(string).call
      (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
        ::String.instance_method(:valid_encoding?).bind(string).call
    end

    def byte_length(string)
      ::String.instance_method(:bytesize).bind(string).call
    end

    def exact_class(value)
      ::Kernel.instance_method(:class).bind(value).call
    rescue TypeError
      nil
    end
  end
end
