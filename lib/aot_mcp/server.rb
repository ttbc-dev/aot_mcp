# frozen_string_literal: true

require_relative "protocol/envelope"
require_relative "protocol/json_codec"
require_relative "protocol/payload"
require_relative "protocol/boundary"
require_relative "session/lifecycle"
require_relative "session/request_tracker"
require_relative "session/bounded_request_tracker"
require_relative "tool_registry"
require_relative "handler_context"
require_relative "tool_dispatch"
require_relative "transport/stdio"

module AotMCP
  # M2-G product stdio server composition (issue #46).
  #
  # Owns one authoritative synchronous serving loop around the existing
  # M2 modules: Transport::Stdio frames bytes, M1 Envelope classifies each
  # complete frame once and builds every reply, Session::Lifecycle owns
  # per-connection admission/era state, Session::RequestTracker owns typed
  # IDs and active work, ToolRegistry/ToolDispatch own sealed tool lookup
  # and M1-H validated dispatch, and this class owns outcome ordering,
  # write/transition commit and cleanup. No parser, schema evaluator or
  # dispatch path is re-implemented here.
  #
  # Public API is provisional until M4 (docs/server-composition.md):
  #
  #   server = AotMCP::Server.new(server_info: {"name" => "example", "version" => "0.1"})
  #   server.register(EchoTool::METADATA, EchoTool.new)
  #   server.seal
  #   exit(server.serve_stdio)
  #
  # Each serve_stdio call is one connection: it builds a fresh Lifecycle
  # and RequestTracker so no session state crosses connections, and
  # returns 0 on clean EOF and 1 on unrecoverable read failure,
  # write/flush failure or broken pipe.
  class Server
    attr_reader :registry

    # Validate server_info/instructions eagerly through the lifecycle's M1
    # InitializeResult construction and 1 MiB bound so a misconfigured
    # server fails loud before any MCP message is read or written. The
    # v0.2.0 options are validated eagerly: page_size is an exact Integer
    # 1..256; logging is the boolean opt-in 2025-11-25 logging capability
    # flag (default false preserves capabilities exactly {"tools"=>{}});
    # execution is exactly :sync (default v0.1.x behavior) or :bounded
    # (opt-in bounded reader/worker + single writer model);
    # handler_deadline is nil or a positive finite Integer/Float seconds
    # (cooperative, no preemption).
    def initialize(server_info:, instructions: nil, page_size: 256,
                   logging: false, execution: :sync, handler_deadline: nil)
      logging_class = exact_class(logging)
      unless ::TrueClass.equal?(logging_class) || ::FalseClass.equal?(logging_class)
        raise ArgumentError, "logging must be true or false"
      end
      Protocol::ListPagination.validate_page_size!(page_size)
      validate_execution_option!(execution)
      validate_handler_deadline_option!(handler_deadline)
      Session::Lifecycle.new(
        server_info: server_info, instructions: instructions,
        logging: logging
      )
      @server_info = server_info
      @instructions = instructions
      @logging = logging
      @page_size = page_size
      @execution = execution
      @handler_deadline = handler_deadline
      @registry = ToolRegistry.new
    end

    # Register one validated tool declaration and handler instance.
    # Delegates atomically to ToolRegistry (raises its explicit errors
    # without mutating state).
    def register(declaration, handler)
      @registry.register(declaration, handler)
      nil
    end

    # Seal the registry against further registration. Idempotent.
    def seal
      @registry.seal
      nil
    end

    def sealed?
      @registry.sealed?
    end

    # Serve one connection over the given input/output streams until EOF
    # or a fatal I/O failure. The registry must be sealed first; the
    # caller owns process exit (the example entry point passes the
    # returned status to exit).
    def serve_stdio(input: $stdin, output: $stdout)
      unless @registry.sealed?
        raise ArgumentError, "server must be sealed before serving"
      end

      dispatch = ToolDispatch.new(
        registry: @registry,
        server_info: @server_info,
        instructions: @instructions,
        logging: @logging,
        page_size: @page_size
      )
      lifecycle = Session::Lifecycle.new(
        server_info: @server_info, instructions: @instructions,
        logging: @logging
      )
      if @execution == :bounded
        run_bounded_loop(input, output, lifecycle, dispatch)
      else
        tracker = Session::RequestTracker.new
        transport = Transport::Stdio.new(input: input, output: output)
        run_loop(transport, lifecycle, tracker, dispatch)
      end
    end

    private

    # One synchronous single-reader/single-writer loop: read the next
    # typed transport outcome, handle it completely (validation, handler
    # execution, serialization, write and flush), then read the next.
    def run_loop(transport, lifecycle, tracker, dispatch)
      loop do
        outcome = transport.read_outcome
        klass = exact_class(outcome)
        if Transport::Stdio::Frame.equal?(klass)
          status = handle_frame(transport, lifecycle, tracker, dispatch, outcome.text)
          return status unless status.nil?
        elsif Transport::Stdio::OversizeFrame.equal?(klass)
          write_error(transport, Protocol::Envelope::INVALID_REQUEST, nil)
        elsif Transport::Stdio::InvalidEncoding.equal?(klass)
          write_error(transport, Protocol::Envelope::PARSE_ERROR, nil)
        elsif Transport::Stdio::EndOfInput.equal?(klass)
          close_session(lifecycle, tracker)
          return 0
        else
          # ReadFailure (or an unexpected transport outcome): close with
          # failure status, no reply and no stdout summary.
          close_session(lifecycle, tracker)
          return 1
        end
      end
    rescue Transport::Stdio::WriteFailure
      close_session(lifecycle, tracker)
      1
    rescue Transport::Stdio::InvalidOutput
      close_session(lifecycle, tracker)
      1
    end

    # Classify one complete frame text exactly once and route it.
    def handle_frame(transport, lifecycle, tracker, dispatch, text)
      classified = Protocol::Envelope.process(text)
      klass = exact_class(classified)
      if Protocol::Envelope::Invalid.equal?(klass)
        # Envelope-invalid frames are answered before session admission
        # and never touch lifecycle or tracker state.
        write_envelope(transport, classified.reply)
        nil
      elsif Protocol::Envelope::Notification.equal?(klass)
        route_notification(lifecycle, tracker, classified)
      elsif Protocol::Envelope::InboundResponse.equal?(klass)
        route_response(lifecycle, tracker, classified)
      elsif Protocol::Envelope::Request.equal?(klass)
        handle_request(transport, lifecycle, tracker, dispatch, classified)
      else
        # Envelope.process outcomes are exhaustive (Invalid/Notification/
        # InboundResponse/Request); an unexpected class is an internal
        # invariant break. Fail closed with the same sanitized -32603
        # shape M1's classified seam uses, never an unvalidated reply.
        write_error(transport, Protocol::Envelope::INTERNAL_ERROR, nil)
        nil
      end
    end

    # Notifications are always silent; both lifecycle (initialized
    # transition) and tracker (cancelled/progress observation) see them.
    def route_notification(lifecycle, tracker, notification)
      outcome = lifecycle.route_notification(notification)
      tracker.route_notification(notification)
      if Session::Lifecycle::Closed.equal?(exact_class(outcome))
        tracker.close
        return 0
      end
      nil
    end

    # Inbound response-shaped frames are consumed silently; M2 sends no
    # server-initiated requests.
    def route_response(lifecycle, tracker, response)
      outcome = lifecycle.route_response(response)
      tracker.route_response(response)
      if Session::Lifecycle::Closed.equal?(exact_class(outcome))
        tracker.close
        return 0
      end
      nil
    end

    # A classified request: record its pending ID first, then apply
    # lifecycle admission, then dispatch the admitted method.
    def handle_request(transport, lifecycle, tracker, dispatch, request)
      recorded = tracker.record(request)
      rklass = exact_class(recorded)
      if Session::RequestTracker::Rejected.equal?(rklass)
        write_error(transport, recorded.code, recorded.id)
        return nil
      elsif Session::RequestTracker::Closed.equal?(rklass)
        close_session(lifecycle, tracker)
        return 0
      end

      admitted = lifecycle.admit_request(request)
      aklass = exact_class(admitted)
      if Session::Lifecycle::Closed.equal?(aklass)
        tracker.close
        return 0
      elsif Session::Lifecycle::Error.equal?(aklass)
        # Answered without active work: consume the pending ID so the
        # recorded request can never be started after its reply.
        tracker.discard(request)
        write_error(transport, admitted.code, admitted.id, admitted.message)
        nil
      elsif Session::Lifecycle::Result.equal?(aklass)
        serve_lifecycle_result(transport, lifecycle, tracker, request, admitted)
      elsif Session::Lifecycle::InitializePending.equal?(aklass)
        serve_initialize(transport, lifecycle, tracker, request, admitted)
      elsif Session::Lifecycle::Admitted.equal?(aklass)
        serve_admitted(transport, lifecycle, tracker, dispatch, request)
      else
        # Defensive: an unexpected lifecycle outcome fails closed as a
        # sanitized internal error with the readable ID.
        tracker.discard(request)
        write_error(transport, Protocol::Envelope::INTERNAL_ERROR, reply_id(request))
        nil
      end
    end

    # A lifecycle-owned result (ping): start active work, write the M1
    # result envelope, release the active record.
    def serve_lifecycle_result(transport, lifecycle, tracker, request, admitted)
      start = tracker.start(request, progress_token: progress_token_for(request))
      if Session::RequestTracker::Rejected.equal?(exact_class(start))
        return handle_start_rejection(transport, lifecycle, tracker, start)
      end

      envelope = Protocol::Envelope.result_envelope(request.id, admitted.result.to_h)
      write_envelope(transport, envelope)
      tracker.finish(request.id)
      nil
    end

    # A valid initialize in fresh: write and flush the result before
    # committing the lifecycle transition. A failed write never enters
    # initialize_accepted (the loop closes the session and returns 1).
    def serve_initialize(transport, lifecycle, tracker, request, pending)
      start = tracker.start(request, progress_token: progress_token_for(request))
      if Session::RequestTracker::Rejected.equal?(exact_class(start))
        return handle_start_rejection(transport, lifecycle, tracker, start)
      end

      envelope = Protocol::Envelope.result_envelope(request.id, pending.result.to_h)
      write_envelope(transport, envelope)
      lifecycle.commit_initialize(pending)
      tracker.finish(request.id)
      nil
    end

    # An admitted tools/list or tools/call request: a payload the M1
    # params validators reject — invalid or unsupported params, or a
    # task-augmented call — is answered by the boundary's own
    # -32602/-32603 path before dispatch and without an active record,
    # matching the lifecycle's pre-start params gates for
    # initialize/ping; discard consumes the pending ID the record left.
    # Rejections decided only inside dispatch (unregistered tool name,
    # schema-invalid arguments) still run under an active record.
    # Otherwise start active work, dispatch through the sealed M1-H
    # boundary seam and write the reply, or nothing for a Silence. The
    # active record is released on every outcome.
    def serve_admitted(transport, lifecycle, tracker, dispatch, request)
      validated = validated_params_for(request)

      started = false
      active = nil
      if pre_dispatch_rejection?(validated)
        tracker.discard(request)
      else
        start = tracker.start(request, progress_token: progress_token_of(validated))
        if Session::RequestTracker::Rejected.equal?(exact_class(start))
          return handle_start_rejection(transport, lifecycle, tracker, start)
        end
        started = true
        active = start.active
      end

      # A started tools/call carries the per-request HandlerContext for
      # additive context-aware handlers (issue #117) and the cooperative
      # execution governor for cancellation/deadline (issue #118):
      # deadline_at is fixed when the active tools/call request starts
      # (nil when handler_deadline is unconfigured). tools/list and
      # pre-dispatch rejections hold no handler context.
      context = nil
      if started && Protocol::Payload::CallToolParams.equal?(exact_class(validated))
        deadline_at = nil
        if !@handler_deadline.nil?
          deadline_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @handler_deadline
        end
        context = HandlerContext.new(
          request_id: active.id,
          progress_token: active.progress_token,
          writer: transport,
          deadline_at: deadline_at,
          logging: @logging,
          logging_state: lifecycle
        )
      end

      outcome = nil
      begin
        if context.nil?
          outcome = dispatch.handle_classified(request)
        else
          outcome = dispatch.handle_classified_with_context(request, context)
        end
      rescue StandardError
        outcome = nil
      end

      # A fatal progress-emission writer failure overrides the in-band
      # handler-error mapping: suppress the terminal reply, close with
      # status 1 and never retry (ADR 0012 handler context contract).
      if !context.nil? && context.fatal?
        tracker.finish(request.id) if started
        close_session(lifecycle, tracker)
        return 1
      end

      normal_envelope = outcome_envelope(outcome, request)
      if context.nil?
        if !normal_envelope.nil?
          write_json(transport, bounded_reply_json(normal_envelope))
        end
      else
        normal_json = normal_envelope.nil? ? nil : bounded_reply_json(normal_envelope)
        deadline_json = bounded_reply_json(
          Protocol::Boundary.deadline_reply(request.id).envelope
        )
        result = context.commit_terminal_sync(normal_json, deadline_json)
        if result == :fatal
          tracker.finish(request.id) if started
          close_session(lifecycle, tracker)
          return 1
        end
      end
      tracker.finish(request.id) if started
      nil
    end

    # Whether this request is answered before dispatch without an
    # active record: a non-Params validation outcome (InvalidParams,
    # Unsupported or an internal validator failure, which the boundary
    # itself answers -32602/-32603) or a validated tools/call carrying
    # `task` (the P-9 explicit -32602 rejection). The gate covers only
    # the rejections decidable from the M1 params-validation outcome
    # alone; the boundary's later pre-handler rejections inside dispatch
    # (unregistered or empty tool name, schema-invalid arguments) are
    # not visible in that outcome and still run under an active record —
    # predicting them here would duplicate boundary lookup/schema logic.
    # The reply still comes from dispatch.handle_classified, which never
    # invokes the handler on these paths.
    def pre_dispatch_rejection?(validated)
      return true if validated.nil?

      Protocol::Payload::CallToolParams.equal?(exact_class(validated)) &&
        !validated.task.nil?
    rescue StandardError
      # Fail closed to the rejection path: the boundary still produces
      # the correct reply for the request, just without active work.
      true
    end

    def handle_start_rejection(transport, lifecycle, tracker, rejected)
      write_error(transport, rejected.code, rejected.id)
      nil
    end

    # Build and write a pinned-message error envelope.
    def write_error(transport, code, id, message = nil)
      envelope = Protocol::Envelope.error_envelope(code, message, id: id)
      write_envelope(transport, envelope)
      nil
    end

    # Serialize one complete envelope through M1, replace an over-bound
    # reply with sanitized -32603 carrying the original ID before any
    # write, then hand the bounded string to the transport (which appends
    # exactly one LF and flushes).
    def write_envelope(transport, envelope)
      write_json(transport, bounded_reply_json(envelope))
    end

    def write_json(transport, json)
      transport.write_message(json)
      nil
    end

    def bounded_reply_json(envelope)
      id = envelope.key?("id") ? envelope["id"] : nil
      json = nil
      begin
        json = Protocol::Envelope.reply_json(envelope)
      rescue StandardError
        json = nil
      end
      if !json.nil? && byte_length(json) <= Transport::Stdio::MAX_OUTPUT_BYTES
        return json
      end

      fallback = nil
      begin
        fallback = Protocol::Envelope.error_envelope(
          Protocol::Envelope::INTERNAL_ERROR, id: id
        )
        json = Protocol::Envelope.reply_json(fallback)
      rescue StandardError
        raise Transport::Stdio::InvalidOutput, "error reply cannot be serialized"
      end
      if byte_length(json) > Transport::Stdio::MAX_OUTPUT_BYTES
        raise Transport::Stdio::InvalidOutput, "error reply exceeds output bound"
      end
      json
    end

    def close_session(lifecycle, tracker)
      lifecycle.close
      tracker.close
      nil
    end

    def validate_execution_option!(value)
      unless ::Symbol.equal?(exact_class(value)) &&
             (value == :sync || value == :bounded)
        raise ArgumentError, "execution must be :sync or :bounded"
      end
      nil
    end

    def validate_handler_deadline_option!(value)
      return nil if value.nil?

      klass = exact_class(value)
      if ::Integer.equal?(klass)
        unless value > 0
          raise ArgumentError, "handler_deadline must be positive finite seconds or nil"
        end
        seconds = value.to_f
        finite = ::Float.instance_method(:finite?).bind(seconds).call
        unless finite && seconds > 0.0
          raise ArgumentError, "handler_deadline must be positive finite seconds or nil"
        end
      elsif ::Float.equal?(klass)
        finite = ::Float.instance_method(:finite?).bind(value).call
        unless finite && value > 0.0
          raise ArgumentError, "handler_deadline must be positive finite seconds or nil"
        end
      else
        raise ArgumentError, "handler_deadline must be positive finite seconds or nil"
      end
      nil
    end

    # The optional progress token for an admitted request, taken from the
    # M1 payload validator outcome (M1 owns the token type rule). An
    # invalid payload yields nil here; the lifecycle or boundary still
    # produces the pinned params error. Only methods the lifecycle admits
    # (initialize, ping, tools/list, tools/call) reach this path, so the
    # table covers the complete M2 request surface; M1's validators are
    # pure and idempotent, so re-reading the typed params outcome here
    # does not introduce a second parser or schema evaluator.
    def progress_token_for(request)
      outcome = validated_params_for(request)
      return nil if outcome.nil?

      progress_token_of(outcome)
    rescue StandardError
      nil
    end

    def progress_token_of(outcome)
      meta = outcome.meta
      return nil if meta.nil?

      meta["progressToken"]
    rescue StandardError
      nil
    end

    def validated_params_for(request)
      contract = Protocol::Payload.contract_for(request.method_name)
      unless Protocol::Payload::MethodContract.equal?(exact_class(contract))
        return nil
      end

      name = contract.method_name
      outcome = nil
      begin
        if name == "initialize"
          outcome = Protocol::Payload.validate_initialize_params(request.params)
          return outcome if Protocol::Payload::InitializeParams.equal?(exact_class(outcome))
        elsif name == "ping"
          outcome = Protocol::Payload.validate_ping_params(request.params)
          return outcome if Protocol::Payload::PingParams.equal?(exact_class(outcome))
        elsif name == "tools/list"
          outcome = Protocol::Payload.validate_list_tools_params(request.params)
          return outcome if Protocol::Payload::ListToolsParams.equal?(exact_class(outcome))
        elsif name == "tools/call"
          outcome = Protocol::Payload.validate_call_tool_params(request.params)
          return outcome if Protocol::Payload::CallToolParams.equal?(exact_class(outcome))
        end
      rescue StandardError
        return nil
      end
      nil
    end

    def reply_id(request)
      id = request.id
      klass = exact_class(id)
      if ::Integer.equal?(klass)
        id
      elsif ::String.equal?(klass) && encodable_string?(id)
        ::String.new(id).freeze
      else
        nil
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

require_relative "server/bounded"
