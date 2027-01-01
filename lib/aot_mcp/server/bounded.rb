# frozen_string_literal: true

module AotMCP
  # Internal bounded execution-mode plumbing for AotMCP::Server (issue
  # #118, ADR 0012). Reopened Server class methods and helper classes are
  # internal implementation surface; the public consumer API remains the
  # documented Server#new/#register/#seal/#sealed?/#serve_stdio surface.
  class Server
    MAX_HANDLER_SLOTS = 1
    MAX_ACTIVE_REQUESTS = 2
    MAX_OUTBOUND_QUEUE = 64

    # Thread-safe stop flag used to interrupt the reader's input wait
    # after a fatal writer failure without Thread#raise/Thread#kill.
    class StopFlag
      def initialize
        @mutex = Mutex.new
        @requested = false
      end

      def request!
        @mutex.synchronize do
          @requested = true
        end
        nil
      end

      def requested?
        result = false
        @mutex.synchronize do
          result = @requested
        end
        result
      end
    end

    # Input adapter used only by :bounded mode so a reader blocked on an
    # IO pipe wakes within a bounded poll interval to observe the stop
    # flag (fatal writer failure). Non-IO injected streams keep their
    # documented readpartial contract unchanged.
    class InterruptibleInput
      POLL_SECONDS = 0.05

      def initialize(input, stop_flag)
        @input = input
        @stop_flag = stop_flag
      end

      def readpartial(max_bytes)
        if io_stream?
          loop do
            stop_if_requested!
            ready = ::IO.select([@input], nil, nil, POLL_SECONDS)
            next if ready.nil?
            stop_if_requested!
            return @input.readpartial(max_bytes)
          end
        end
        @input.readpartial(max_bytes)
      end

      private

      def stop_if_requested!
        if @stop_flag.requested?
          raise IOError, "bounded server stop requested"
        end
        nil
      end

      def io_stream?
        ::Kernel.instance_method(:is_a?).bind(@input).call(::IO)
      rescue TypeError
        false
      end
    end

    # One writer thread owns every stdout serialization/flush in bounded
    # mode. Complete pre-validated JSON strings are queued in FIFO order
    # with a hard MAX_OUTBOUND_QUEUE bound; producers wait under
    # backpressure, nothing is dropped/reordered while healthy, and a
    # write failure marks the connection failed, wakes all waiters,
    # clears pending queue entries (signalling failed acks), and never
    # retries. Progress/initialize acknowledgements let a handler or
    # lifecycle commit observe write failure synchronously.
    class BoundedWriter
      class Item
        attr_reader :json, :ack

        def initialize(json, ack)
          @json = json
          @ack = ack
          freeze
        end
      end

      def initialize(transport:, limit:, on_failure: nil)
        @transport = transport
        @limit = limit
        @on_failure = on_failure
        @queue = []
        @mutex = Mutex.new
        @cv = ConditionVariable.new
        @stopping = false
        @failed = false
        @thread = nil
      end

      def start
        @thread = Thread.new do
          run_write_loop
        end
        nil
      end

      # Non-blocking terminal/control commit attempt. :enqueued means the
      # message was accepted into the writer's total order; :full means
      # bounded queue backpressure; :closed means the connection is
      # stopping before commit; a failed writer raises WriteFailure.
      def try_commit(json)
        @mutex.synchronize do
          raise Transport::Stdio::WriteFailure, "connection write failed" if @failed
          return :closed if @stopping
          return :full if @queue.length >= @limit

          @queue << Item.new(json, nil)
          @cv.broadcast
          :enqueued
        end
      end

      # Blocking commit for control/error replies and property-style
      # callers: waits for bounded queue space under backpressure.
      # Returns :enqueued or :closed; raises WriteFailure on failure.
      def commit_blocking(json)
        loop do
          status = nil
          @mutex.synchronize do
            loop do
              if @failed
                status = :failed
                break
              end
              if @stopping
                status = :closed
                break
              end
              if @queue.length < @limit
                @queue << Item.new(json, nil)
                @cv.broadcast
                status = :enqueued
                break
              end
              @cv.wait(@mutex)
            end
          end
          if status == :enqueued
            return :enqueued
          elsif status == :closed
            return :closed
          else
            raise Transport::Stdio::WriteFailure, "connection write failed"
          end
        end
      end

      # Enqueue and wait for the writer thread to write+flush one message
      # (progress emissions and initialize lifecycle commit). Returns :ok
      # when written+flushed, :closed when the connection is stopping
      # before enqueue; raises WriteFailure when the write failed.
      def commit_with_ack(json)
        ack = Queue.new
        loop do
          status = nil
          @mutex.synchronize do
            loop do
              if @failed
                status = :failed
                break
              end
              if @stopping
                status = :closed
                break
              end
              if @queue.length < @limit
                @queue << Item.new(json, ack)
                @cv.broadcast
                status = :enqueued
                break
              end
              @cv.wait(@mutex)
            end
          end
          if status == :enqueued
            result = ack.pop
            if result == :ok
              return :ok
            end
            raise Transport::Stdio::WriteFailure, "connection write failed"
          elsif status == :closed
            return :closed
          else
            raise Transport::Stdio::WriteFailure, "connection write failed"
          end
        end
      end

      # Wait until queue space is available or stopping/failing. Used by
      # the terminal-commit retry loop so cancellation observation can
      # win while a full-queue terminal commit waits outside the state
      # mutex.
      def wait_for_space
        result = nil
        @mutex.synchronize do
          while @queue.length >= @limit && !@failed && !@stopping
            @cv.wait(@mutex)
          end
          if @failed
            result = :failed
          elsif @stopping
            result = :closed
          else
            result = :ready
          end
        end
        result
      end

      # Stop accepting new messages and let the writer thread drain every
      # already-committed queued message before exiting (clean EOF/fatal
      # input close preserve the writer total order for committed replies).
      def finish_drain
        @mutex.synchronize do
          @stopping = true
          @cv.broadcast
        end
        nil
      end

      def failed?
        result = false
        @mutex.synchronize do
          result = @failed
        end
        result
      end

      def join
        thread = @thread
        return nil if thread.nil? || thread.equal?(Thread.current)
        thread.join
        nil
      end

      private

      def run_write_loop
        loop do
          item = nil
          @mutex.synchronize do
            while @queue.empty? && !@stopping
              @cv.wait(@mutex)
            end
            if @queue.empty? && @stopping
              item = nil
            else
              item = @queue.shift
              @cv.broadcast
            end
          end
          break if item.nil?

          begin
            @transport.write_message(item.json)
            item.ack << :ok unless item.ack.nil?
          rescue Transport::Stdio::WriteFailure
            handle_write_failure(item)
            break
          rescue Transport::Stdio::InvalidOutput
            handle_write_failure(item)
            break
          end
        end
        nil
      end

      def handle_write_failure(item)
        pending = []
        @mutex.synchronize do
          @failed = true
          @stopping = true
          pending = @queue
          @queue = []
          @cv.broadcast
        end
        item.ack << :failed unless item.ack.nil?
        i = 0
        while i < pending.length
          ack = pending[i].ack
          ack << :failed unless ack.nil?
          i += 1
        end
        unless @on_failure.nil?
          begin
            @on_failure.call
          rescue StandardError
            nil
          end
        end
        nil
      end
    end

    class BoundedJob
      attr_reader :request, :context

      def initialize(request:, context:)
        @request = request
        @context = context
        freeze
      end
    end

    # Per-connection bounded state shared by the reader (caller thread),
    # writer thread and handler worker thread. Never shared across
    # connections; all server-owned threads are joined before serve_stdio
    # returns.
    class BoundedState
      attr_reader :lifecycle, :dispatch, :tracker, :transport,
                  :stop_flag, :state_mutex, :active_contexts, :job_queue
      attr_accessor :writer, :worker, :closing, :write_failed, :handler_active,
                    :cleanup_started, :final_status

      def initialize(lifecycle:, dispatch:, tracker:, transport:, writer:,
                     stop_flag:, state_mutex:, active_contexts:, job_queue:)
        @lifecycle = lifecycle
        @dispatch = dispatch
        @tracker = tracker
        @transport = transport
        @writer = writer
        @stop_flag = stop_flag
        @state_mutex = state_mutex
        @active_contexts = active_contexts
        @job_queue = job_queue
        @worker = nil
        @closing = false
        @write_failed = false
        @handler_active = false
        @cleanup_started = false
        @final_status = nil
      end
    end

    private

    def run_bounded_loop(input, output, lifecycle, dispatch)
      stop_flag = StopFlag.new
      state_mutex = Mutex.new
      tracker = Session::BoundedRequestTracker.new
      wrapped_input = InterruptibleInput.new(input, stop_flag)
      transport = Transport::Stdio.new(input: wrapped_input, output: output)
      state = BoundedState.new(
        lifecycle: lifecycle,
        dispatch: dispatch,
        tracker: tracker,
        transport: transport,
        writer: nil,
        stop_flag: stop_flag,
        state_mutex: state_mutex,
        active_contexts: {},
        job_queue: Queue.new
      )
      writer = BoundedWriter.new(
        transport: transport,
        limit: MAX_OUTBOUND_QUEUE,
        on_failure: lambda { handle_bounded_connection_failure(state) }
      )
      state.writer = writer
      writer.start
      state.worker = Thread.new do
        bounded_worker_loop(state)
      end
      status = nil
      begin
        status = bounded_reader_loop(state)
      rescue Transport::Stdio::WriteFailure
        status = 1
      rescue Transport::Stdio::InvalidOutput
        status = 1
      ensure
        if !state.cleanup_started
          status = bounded_close(state, status.nil? ? 1 : status)
        end
      end
      status
    end

    def bounded_reader_loop(state)
      loop do
        if state.stop_flag.requested?
          return bounded_close(state, 1)
        end

        outcome = state.transport.read_outcome
        klass = exact_class(outcome)
        if Transport::Stdio::Frame.equal?(klass)
          status = bounded_handle_frame(state, outcome.text)
          return status unless status.nil?
        elsif Transport::Stdio::OversizeFrame.equal?(klass)
          status = bounded_send_error(state, Protocol::Envelope::INVALID_REQUEST, nil)
          return status unless status.nil?
        elsif Transport::Stdio::InvalidEncoding.equal?(klass)
          status = bounded_send_error(state, Protocol::Envelope::PARSE_ERROR, nil)
          return status unless status.nil?
        elsif Transport::Stdio::EndOfInput.equal?(klass)
          return bounded_close(state, 0)
        else
          return bounded_close(state, 1)
        end
      end
    end

    def bounded_handle_frame(state, text)
      classified = Protocol::Envelope.process(text)
      klass = exact_class(classified)
      if Protocol::Envelope::Invalid.equal?(klass)
        bounded_send_envelope(state, classified.reply)
      elsif Protocol::Envelope::Notification.equal?(klass)
        bounded_route_notification(state, classified)
        nil
      elsif Protocol::Envelope::InboundResponse.equal?(klass)
        bounded_route_response(state, classified)
        nil
      elsif Protocol::Envelope::Request.equal?(klass)
        bounded_handle_request(state, classified)
      else
        bounded_send_error(state, Protocol::Envelope::INTERNAL_ERROR, nil)
      end
    end

    def bounded_route_notification(state, notification)
      closed = false
      state.state_mutex.synchronize do
        lifecycle_outcome = state.lifecycle.route_notification(notification)
        if Session::Lifecycle::Closed.equal?(exact_class(lifecycle_outcome))
          state.tracker.close
          closed = true
        else
          tracker_outcome = state.tracker.route_notification(notification)
          if Session::RequestTracker::CancellationObserved.equal?(exact_class(tracker_outcome))
            record = tracker_outcome.active
            context = state.active_contexts[record.id]
            unless context.nil?
              context.request_cancellation
            end
          end
        end
      end
      return bounded_close(state, 0) if closed
      nil
    end

    def bounded_route_response(state, response)
      closed = false
      state.state_mutex.synchronize do
        lifecycle_outcome = state.lifecycle.route_response(response)
        if Session::Lifecycle::Closed.equal?(exact_class(lifecycle_outcome))
          state.tracker.close
          closed = true
        else
          state.tracker.route_response(response)
        end
      end
      return bounded_close(state, 0) if closed
      nil
    end

    def bounded_handle_request(state, request)
      recorded = nil
      closing = false
      state.state_mutex.synchronize do
        if state.closing || state.write_failed
          closing = true
        else
          recorded = state.tracker.record(request)
        end
      end
      return 1 if closing

      rklass = exact_class(recorded)
      if Session::RequestTracker::Rejected.equal?(rklass)
        return bounded_send_error(state, recorded.code, recorded.id)
      elsif Session::RequestTracker::Closed.equal?(rklass)
        return bounded_close(state, 0)
      end

      admitted = nil
      state.state_mutex.synchronize do
        admitted = state.lifecycle.admit_request(request)
      end
      aklass = exact_class(admitted)
      if Session::Lifecycle::Closed.equal?(aklass)
        state.state_mutex.synchronize { state.tracker.close }
        return bounded_close(state, 0)
      elsif Session::Lifecycle::Error.equal?(aklass)
        state.state_mutex.synchronize { state.tracker.discard(request) }
        bounded_send_error(state, admitted.code, admitted.id, admitted.message)
      elsif Session::Lifecycle::Result.equal?(aklass)
        bounded_serve_lifecycle_result(state, request, admitted)
      elsif Session::Lifecycle::InitializePending.equal?(aklass)
        bounded_serve_initialize(state, request, admitted)
      elsif Session::Lifecycle::Admitted.equal?(aklass)
        bounded_serve_admitted(state, request)
      else
        state.state_mutex.synchronize { state.tracker.discard(request) }
        bounded_send_error(state, Protocol::Envelope::INTERNAL_ERROR, reply_id(request))
      end
    end

    def bounded_serve_lifecycle_result(state, request, admitted)
      start = nil
      closing = false
      state.state_mutex.synchronize do
        if state.closing || state.write_failed
          state.tracker.discard(request)
          closing = true
        else
          start = state.tracker.start(request, progress_token: progress_token_for(request))
        end
      end
      return 1 if closing
      if Session::RequestTracker::Rejected.equal?(exact_class(start))
        return bounded_send_error(state, start.code, start.id)
      elsif Session::RequestTracker::Closed.equal?(exact_class(start))
        return bounded_close(state, 0)
      end

      envelope = Protocol::Envelope.result_envelope(request.id, admitted.result.to_h)
      json = bounded_reply_json(envelope)
      status = bounded_write_control(state, json, false)
      state.state_mutex.synchronize do
        state.tracker.finish(request.id)
      end
      status
    end

    def bounded_serve_initialize(state, request, pending)
      start = nil
      closing = false
      state.state_mutex.synchronize do
        if state.closing || state.write_failed
          state.tracker.discard(request)
          closing = true
        else
          start = state.tracker.start(request, progress_token: progress_token_for(request))
        end
      end
      return 1 if closing
      if Session::RequestTracker::Rejected.equal?(exact_class(start))
        return bounded_send_error(state, start.code, start.id)
      elsif Session::RequestTracker::Closed.equal?(exact_class(start))
        return bounded_close(state, 0)
      end

      envelope = Protocol::Envelope.result_envelope(request.id, pending.result.to_h)
      json = bounded_reply_json(envelope)
      result = state.writer.commit_with_ack(json)
      if result != :ok
        return bounded_close(state, 1)
      end
      state.state_mutex.synchronize do
        state.lifecycle.commit_initialize(pending)
        state.tracker.finish(request.id)
      end
      nil
    end

    def bounded_serve_admitted(state, request)
      validated = validated_params_for(request)
      if pre_dispatch_rejection?(validated)
        closing = false
        state.state_mutex.synchronize do
          state.tracker.discard(request)
          closing = state.closing || state.write_failed
        end
        return 1 if closing
        outcome = nil
        begin
          outcome = state.dispatch.handle_control_classified(request)
        rescue StandardError
          outcome = nil
        end
        envelope = outcome_envelope(outcome, request)
        return nil if envelope.nil?

        return bounded_write_control(state, bounded_reply_json(envelope), false)
      end

      if Protocol::Payload::ListToolsParams.equal?(exact_class(validated))
        start = nil
        closing = false
        state.state_mutex.synchronize do
          if state.closing || state.write_failed
            state.tracker.discard(request)
            closing = true
          else
            start = state.tracker.start(request, progress_token: progress_token_of(validated))
          end
        end
        return 1 if closing
        if Session::RequestTracker::Rejected.equal?(exact_class(start))
          return bounded_send_error(state, start.code, start.id)
        elsif Session::RequestTracker::Closed.equal?(exact_class(start))
          return bounded_close(state, 0)
        end

        outcome = nil
        begin
          outcome = state.dispatch.handle_control_classified(request)
        rescue StandardError
          outcome = nil
        end
        envelope = outcome_envelope(outcome, request)
        status = nil
        if !envelope.nil?
          status = bounded_write_control(state, bounded_reply_json(envelope), false)
        end
        state.state_mutex.synchronize do
          state.tracker.finish(request.id)
        end
        return status
      end

      if Protocol::Payload::CallToolParams.equal?(exact_class(validated))
        return bounded_serve_call(state, request)
      end

      closing = false
      state.state_mutex.synchronize do
        state.tracker.discard(request)
        closing = state.closing || state.write_failed
      end
      return 1 if closing
      bounded_send_error(state, Protocol::Envelope::INVALID_PARAMS, reply_id(request))
    end

    def bounded_serve_call(state, request)
      rejected = nil
      closed = false
      closing = false
      state.state_mutex.synchronize do
        if state.closing || state.write_failed
          # INV-EXEC-09: after closing/fatal connection state no new
          # handler work may be admitted or enqueued; consume the recorded
          # pending ID and let the reader loop close with failure status.
          state.tracker.discard(request)
          closing = true
        else
          start = state.tracker.start(request, progress_token: progress_token_for(request))
          if Session::RequestTracker::Rejected.equal?(exact_class(start))
            rejected = start
          elsif Session::RequestTracker::Closed.equal?(exact_class(start))
            closed = true
          else
            active = start.active
            deadline_at = nil
            if !@handler_deadline.nil?
              deadline_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + @handler_deadline
            end
            context = HandlerContext.new(
              request_id: active.id,
              progress_token: active.progress_token,
              writer: state.writer,
              deadline_at: deadline_at,
              bounded: true,
              logging: @logging,
              logging_state: state.lifecycle
            )
            state.active_contexts[active.id] = context
            state.handler_active = true
            job = BoundedJob.new(request: request, context: context)
            state.job_queue << job
          end
        end
      end
      return 1 if closing
      if !rejected.nil?
        return bounded_send_error(state, rejected.code, rejected.id)
      elsif closed
        return bounded_close(state, 0)
      end
      nil
    end

    def bounded_worker_loop(state)
      loop do
        job = state.job_queue.pop
        break if job == :stop
        bounded_run_handler_job(state, job)
      end
      nil
    end

    def bounded_run_handler_job(state, job)
      request = job.request
      context = job.context
      outcome = nil
      begin
        outcome = state.dispatch.handle_classified_with_context(request, context)
      rescue StandardError
        outcome = nil
      end

      if context.fatal?
        state.state_mutex.synchronize do
          context.suppress_terminal!(true)
          state.tracker.finish(context.request_id)
          state.active_contexts.delete(context.request_id)
          state.handler_active = false
        end
        return
      end

      normal_envelope = outcome_envelope(outcome, request)
      normal_json = normal_envelope.nil? ? nil : bounded_reply_json(normal_envelope)
      deadline_json = bounded_reply_json(
        Protocol::Boundary.deadline_reply(request.id).envelope
      )
      if normal_json.nil?
        state.state_mutex.synchronize do
          context.suppress_terminal!(false)
          state.tracker.finish(context.request_id)
          state.active_contexts.delete(context.request_id)
          state.handler_active = false
        end
        return
      end

      result = nil
      loop do
        state.state_mutex.synchronize do
          if state.closing || state.write_failed
            context.suppress_terminal!(state.write_failed)
            state.tracker.finish(context.request_id)
            state.active_contexts.delete(context.request_id)
            state.handler_active = false
            result = state.write_failed ? :fatal : :suppressed
          else
            res = context.try_commit_terminal_bounded(
              normal_json, deadline_json, state.writer
            )
            if res == :full
              result = :full
            else
              state.tracker.finish(context.request_id)
              state.active_contexts.delete(context.request_id)
              state.handler_active = false
              result = res
            end
          end
        end
        break unless result == :full
        status = state.writer.wait_for_space
        next unless status == :ready
      end

      if result == :fatal
        state.state_mutex.synchronize do
          state.write_failed = true
          state.closing = true
        end
        state.stop_flag.request!
        state.job_queue << :stop
      end
      nil
    end

    def outcome_envelope(outcome, request)
      klass = exact_class(outcome)
      if Protocol::Boundary::Reply.equal?(klass)
        outcome.envelope
      elsif Protocol::Boundary::Silence.equal?(klass)
        nil
      else
        Protocol::Envelope.error_envelope(
          Protocol::Envelope::INTERNAL_ERROR, id: reply_id(request)
        )
      end
    end

    def bounded_write_control(state, json, wait_ack)
      if wait_ack
        status = state.writer.commit_with_ack(json)
        return status == :ok ? nil : bounded_close(state, 1)
      end
      status = state.writer.commit_blocking(json)
      if status == :enqueued
        nil
      else
        bounded_close(state, 1)
      end
    end

    def bounded_send_envelope(state, envelope)
      bounded_write_control(state, bounded_reply_json(envelope), false)
    end

    def bounded_send_error(state, code, id, message = nil)
      envelope = Protocol::Envelope.error_envelope(code, message, id: id)
      bounded_send_envelope(state, envelope)
    end

    # Called on the writer thread after a fatal write/flush failure (after
    # pending ack waiters were signalled failed). Marks the connection
    # closing/fatal, requests reader stop, marks every active handler
    # context cancelled+inert+fatal, and asks the worker to exit after its
    # current cooperative job returns. Never joins or kills a handler.
    def handle_bounded_connection_failure(state)
      state.stop_flag.request!
      state.state_mutex.synchronize do
        state.write_failed = true
        state.closing = true
        contexts = state.active_contexts.values
        i = 0
        while i < contexts.length
          contexts[i].shutdown_fatal!
          i += 1
        end
      end
      state.job_queue << :stop
      nil
    rescue StandardError
      nil
    end

    # Close one bounded connection exactly once: stop admitting new work,
    # stop accepting new output while draining already-committed queued
    # messages, cancel/inert active handler contexts, clear session
    # pending/active/token/lifecycle state, cooperatively join the single
    # handler worker, and join the writer thread. Returns 0 on clean EOF
    # with a healthy writer; 1 on fatal read/write failure or writer
    # failure.
    def bounded_close(state, base_status)
      first = false
      state.state_mutex.synchronize do
        unless state.cleanup_started
          state.cleanup_started = true
          state.closing = true
          first = true
        end
      end
      return state.final_status unless first

      # Signal the worker to exit after any in-flight job returns, then
      # let the writer drain committed messages and stop new producers.
      state.job_queue << :stop
      state.writer.finish_drain

      state.state_mutex.synchronize do
        contexts = state.active_contexts.values
        i = 0
        while i < contexts.length
          contexts[i].shutdown_close!
          i += 1
        end
        state.active_contexts.clear
        state.tracker.close
        state.lifecycle.close
        state.handler_active = false
      end

      worker = state.worker
      if !worker.nil? && !worker.equal?(Thread.current)
        worker.join
      end
      state.writer.join

      failed = false
      state.state_mutex.synchronize do
        failed = state.write_failed
      end
      final = (failed || state.writer.failed?) ? 1 : base_status
      state.final_status = final
      final
    end
  end
end
