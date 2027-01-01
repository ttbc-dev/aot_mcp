# frozen_string_literal: true

require_relative "protocol/envelope"
require_relative "protocol/json_codec"
require_relative "protocol/payload"
require_relative "protocol/boundary"
require_relative "transport/stdio"

module AotMCP
  # Per-request server-owned handler execution context (v0.2.0, issues
  # #117 and #118 / ADR 0012). Context-aware handlers receive this object
  # as the second argument of `call(arguments, context)`; legacy
  # `call(arguments)` handlers never receive it.
  #
  # This file implements the ADR 0012 HandlerContext surface for issues
  # #117, #118 and #119 (request/token, progress/log emission,
  # cooperative cancellation/deadline/bounded-mode behavior):
  #
  # Public readers/methods:
  #
  #   #request_id      exact owned request ID (String or Integer)
  #   #progress_token  exact owned validated token (String/Integer/nil)
  #   #cancelled?      cooperative cancellation/shutdown flag (monotonic)
  #   #deadline_at     fixed monotonic deadline Float or nil
  #   #deadline_exceeded? cooperative monotonic deadline query
  #   #progress(value, total: nil, message: nil)
  #   #log(level, data, logger: nil)
  #
  # `#log` and logging state are implemented by issue #119 (v0.2.0-H);
  # `#cancelled?`, `#deadline_at`, `#deadline_exceeded?` and bounded-mode
  # context behavior are implemented by issue #118 (v0.2.0-G).
  #
  # Direct construction is internal/unsupported. The server constructs
  # one context per active request and passes the connection writer so
  # every progress emission is one complete M1-serialized JSON-RPC
  # notification envelope + LF through the single writer. A detached
  # context constructed for direct ToolDispatch/Boundary use is inert:
  # valid progress calls validate and return false without writing,
  # cancelled? is false, deadline_at is nil and deadline_exceeded? false.
  #
  # Ordering and thread safety: progress emissions, cancellation/depth
  # state and terminal commit share this per-context Mutex, so concurrent
  # handler-thread progress calls cannot interleave envelopes or race the
  # request's terminal reply. Once the terminal reply is committed (or
  # the context is closed/fatal) the context stays inert even if a
  # handler retained it. Cancellation/deadline terminal suppression is
  # decided under this mutex; in bounded mode the server also holds its
  # connection state mutex across cancellation observation and terminal
  # commit so the race has one deterministic outcome.
  class HandlerContext
    # Internal server/direct-dispatch constructor. writer is nil for a
    # detached inert context; otherwise it is the single connection
    # writer: Transport::Stdio in :sync mode or Server::BoundedWriter in
    # :bounded mode. logging/logging_state carry the connection's opt-in
    # logging enablement and per-connection level source
    # (Session::Lifecycle); a detached context has neither and emits
    # nothing. Direct construction is not supported public API.
    def initialize(request_id:, progress_token:, writer: nil,
                   deadline_at: nil, bounded: false, logging: false,
                   logging_state: nil)
      @request_id = own_id(request_id)
      @progress_token = own_token(progress_token)
      @writer = writer
      @bounded = bounded
      @logging = logging
      @logging_state = logging_state
      @active = !writer.nil?
      @fatal = false
      @cancelled = false
      @shutdown = false
      @committed = false
      @reached_execution = false
      @last_progress = nil
      @deadline_at = own_deadline(deadline_at)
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

    # Monotonic cooperative cancellation/shutdown flag. True once a
    # matching notifications/cancelled for this active non-initialize
    # request was observed (bounded mode) or the connection entered
    # closing/fatal state while this request was active. Retained final
    # value after close; normal terminal completion never flips it.
    def cancelled?
      result = false
      @mutex.synchronize do
        result = @cancelled
      end
      result
    end

    # Fixed Process::CLOCK_MONOTONIC deadline Float for this tools/call
    # request when handler_deadline is configured, else nil. Immutable.
    def deadline_at
      @deadline_at
    end

    # Cooperative deadline query; false when no deadline, otherwise true
    # iff the monotonic clock is at/after deadline_at. No preemption.
    def deadline_exceeded?
      deadline = @deadline_at
      return false if deadline.nil?

      Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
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
    # notification raises ArgumentError before write. Shape and
    # output-bound validation run before the no-token, inactive, closed or
    # detached short-circuit so over-bound calls always raise without
    # writing or advancing state. A writer failure is fatal: the context
    # becomes cancelled/inert, the error propagates, and the server closes
    # the connection with status 1 without a terminal reply even if the
    # handler rescues the error.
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
            if @bounded
              status = @writer.commit_with_ack(json)
              if status == :ok
                accepted = true
              else
                # Connection is closing; no notification after close.
                @active = false
              end
            else
              @writer.write_message(json)
              accepted = true
            end
          rescue Transport::Stdio::WriteFailure
            mark_fatal_emission!
            raise
          rescue Transport::Stdio::InvalidOutput
            mark_fatal_emission!
            raise
          end
          @last_progress = params.progress if accepted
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
            if @bounded
              status = @writer.commit_with_ack(json)
              if status == :ok
                accepted = true
              else
                @active = false
              end
            else
              @writer.write_message(json)
              accepted = true
            end
          rescue Transport::Stdio::WriteFailure
            mark_fatal_emission!
            raise
          rescue Transport::Stdio::InvalidOutput
            mark_fatal_emission!
            raise
          end
        end
      end
      accepted
    end

    # Internal: end the handler invocation scope at the exact moment the
    # handler's call method returns or raises. The context stays active
    # only while the handler call is running; any handler-created thread
    # progress call that already won the Mutex lock completes before this
    # returns, while later retained-context calls return false and write
    # nothing. Cancellation/deadline/fatal state is preserved for terminal
    # commit/suppression.
    def close_handler_scope
      @mutex.synchronize do
        @active = false
      end
      nil
    end

    # Internal: boundary execution hook marks this request as having
    # reached the validated handler-execution stage (handler invoked or
    # pre-invocation deadline outcome). Pre-handler validation errors
    # never mark it, so the deadline outcome cannot replace them.
    def mark_handler_execution!
      @mutex.synchronize do
        @reached_execution = true
      end
      nil
    end

    # Internal: record a matching client cancellation or equivalent
    # cooperative cancellation before terminal commit. Returns true when
    # newly marked; false when already cancelled or already committed
    # (stale cancellation after commit).
    def request_cancellation
      changed = false
      @mutex.synchronize do
        if !@committed && !@cancelled
          @cancelled = true
          changed = true
        end
      end
      changed
    end

    # Internal: connection clean-close/EOF shutdown while this context may
    # still be active. Marks cancelled/inert only when the request has not
    # finished its terminal commit; a completed context retains its final
    # cancelled? value.
    def shutdown_close!
      @mutex.synchronize do
        unless @committed
          @cancelled = true
          @shutdown = true
        end
        @active = false
      end
      nil
    end

    # Internal: fatal connection/write failure shutdown. Marks the
    # context cancelled/inert/fatal when not already committed; a
    # completed context retains its final cancelled? value.
    def shutdown_fatal!
      @mutex.synchronize do
        unless @committed
          @cancelled = true
          @shutdown = true
          @fatal = true
        end
        @active = false
      end
      nil
    end

    # Internal: suppress a terminal outcome because the connection is
    # closing/fatal before this request committed a reply. Sets the
    # cooperative cancelled flag when the request was still active.
    def suppress_terminal!(fatal)
      @mutex.synchronize do
        unless @committed
          @cancelled = true
          @shutdown = true
          @fatal = true if fatal
          @committed = true
        end
        @active = false
      end
      nil
    end

    # Internal :sync terminal commit: decide cancellation/deadline under
    # the context mutex and write one complete message through the direct
    # transport writer. Returns :written, :suppressed or :fatal.
    def commit_terminal_sync(normal_json, deadline_json)
      outcome = nil
      @mutex.synchronize do
        @active = false
        if @fatal
          @committed = true
          outcome = :fatal
        elsif @committed
          outcome = :suppressed
        elsif @shutdown || @cancelled
          @cancelled = true
          @committed = true
          outcome = :suppressed
        else
          json = selected_terminal_json(normal_json, deadline_json)
          if json.nil?
            @committed = true
            outcome = :suppressed
          else
            begin
              @writer.write_message(json)
              @committed = true
              outcome = :written
            rescue Transport::Stdio::WriteFailure
              mark_terminal_write_failure!
              raise
            rescue Transport::Stdio::InvalidOutput
              mark_terminal_write_failure!
              raise
            end
          end
        end
      end
      outcome
    end

    # Internal :bounded terminal commit attempt under the server state
    # mutex. Non-blocking writer enqueue: :committed when accepted by the
    # writer (terminal commit point), :full when the bounded queue is
    # full (caller releases the state mutex, waits for space, and
    # retries so cancellation observation can win before commit),
    # :suppressed when cancelled/closing/closed, or :fatal on writer
    # failure.
    def try_commit_terminal_bounded(normal_json, deadline_json, writer)
      outcome = nil
      @mutex.synchronize do
        @active = false
        if @fatal
          @committed = true
          outcome = :fatal
        elsif @committed
          outcome = :suppressed
        elsif @shutdown || @cancelled
          @cancelled = true
          @committed = true
          outcome = :suppressed
        else
          json = selected_terminal_json(normal_json, deadline_json)
          if json.nil?
            @committed = true
            outcome = :suppressed
          else
            begin
              status = writer.try_commit(json)
            rescue Transport::Stdio::WriteFailure
              mark_terminal_write_failure!
              outcome = :fatal
            rescue Transport::Stdio::InvalidOutput
              mark_terminal_write_failure!
              outcome = :fatal
            else
              if status == :enqueued
                @committed = true
                outcome = :committed
              elsif status == :full
                outcome = :full
              else
                # :closed connection stopping before commit
                @cancelled = true
                @shutdown = true
                @committed = true
                outcome = :suppressed
              end
            end
          end
        end
      end
      outcome
    end

    # Internal: whether a progress emission or terminal commit hit a fatal
    # writer failure.
    def fatal?
      result = false
      @mutex.synchronize do
        result = @fatal
      end
      result
    end

    private

    def selected_terminal_json(normal_json, deadline_json)
      if @reached_execution && !@deadline_at.nil? && deadline_exceeded?
        deadline_json
      else
        normal_json
      end
    end

    def mark_fatal_emission!
      @fatal = true
      @active = false
      @cancelled = true unless @committed
      nil
    end

    def mark_terminal_write_failure!
      @fatal = true
      @active = false
      @cancelled = true unless @committed
      @committed = true
      nil
    end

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

    def own_deadline(value)
      return nil if value.nil?

      klass = exact_class(value)
      if ::Integer.equal?(klass)
        raise ArgumentError, "deadline_at must be positive finite seconds" unless value > 0
        seconds = value.to_f
        finite = ::Float.instance_method(:finite?).bind(seconds).call
        unless finite && seconds > 0.0
          raise ArgumentError, "deadline_at must be positive finite seconds"
        end
        seconds
      elsif ::Float.equal?(klass)
        finite = ::Float.instance_method(:finite?).bind(value).call
        unless finite && value > 0.0
          raise ArgumentError, "deadline_at must be positive finite seconds"
        end
        value
      else
        raise ArgumentError, "deadline_at must be a Float or nil"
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
