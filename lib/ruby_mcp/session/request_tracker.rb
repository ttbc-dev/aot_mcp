# frozen_string_literal: true

require_relative "../protocol/envelope"
require_relative "../protocol/payload"

module RubyMCP
  module Session
    # M2-C request accounting and notification routing (issue #42).
    # Transport-, lifecycle- and registry-independent session state for
    # one connection, implementing docs/server-contract.md "Execution
    # and request accounting".
    #
    # A serving loop drives the explicit transitions:
    #
    #   tracker.record(request)                 # classified Request seen-history
    #   tracker.start(request, progress_token:) # admitted request -> active work
    #   tracker.discard(request)                # answered without active work
    #   tracker.finish(request.id)              # release active work exactly once
    #   tracker.route_notification(notification)
    #   tracker.route_response(response)        # consume response-shaped frames
    #   tracker.close                           # connection end clears all state
    #
    # record is the classified-request transition: every classified
    # Request consumes its ID budget even when a later lifecycle, method
    # or payload check rejects it. start registers the one active record
    # only after admission. The pending ID a record leaves behind is
    # consumed exactly once — by a start attempt, or by discard when the
    # serving loop answers the request without active work — so an
    # already-answered request can never start a record afterwards. One
    # tracker belongs to one connection; close clears active, seen IDs
    # and owned bytes, and a new connection uses a new tracker.
    #
    # The M2-A execution model is synchronous: one active request, no
    # worker queue, no background handler, no server-initiated requests.
    # Cancellation notifications are validated with M1
    # Protocol::Payload.validate_cancelled_params and can only mark the active
    # non-initialize request as cancellation-requested; they never
    # interrupt or release live work. No progress notifications are
    # emitted. See docs/session-request-accounting.md for the documented
    # wire-level limitations and open gate dispositions.
    class RequestTracker
      MAX_SEEN_IDS = 4_096
      MAX_SEEN_ID_BYTES = 4 * 1024 * 1024
      NON_CANCELLABLE = "non-cancellable"

      # Frozen snapshot of the active request. id, method_name and
      # progress_token are tracker-owned immutable copies independent of
      # caller mutations.
      class ActiveRequest
        attr_reader :id, :method_name, :progress_token

        def initialize(id:, method_name:, progress_token:, cancellation_requested:)
          @id = id
          @method_name = method_name
          @progress_token = progress_token
          @cancellation_requested = cancellation_requested
          freeze
        end

        def cancellation_requested?
          @cancellation_requested
        end

        def with_cancellation_requested
          ActiveRequest.new(
            id: @id,
            method_name: @method_name,
            progress_token: @progress_token,
            cancellation_requested: true
          )
        end
      end

      # A newly classified Request was recorded in bounded seen history.
      class Recorded
        attr_reader :id

        def initialize(id:)
          @id = id
          freeze
        end

        def accepted?
          true
        end
      end

      # An admitted request started the one active record.
      class Started
        attr_reader :active

        def initialize(active:)
          @active = active
          freeze
        end

        def accepted?
          true
        end
      end

      # An admission/accounting rejection. code is the JSON-RPC error
      # code the serving loop should build (-32600 duplicate/seen/busy/
      # limit/unreadable); id is the owned exact ID (or nil when
      # unreadable); close_after_flush is true only for the final
      # history-limit rejection.
      class Rejected
        attr_reader :code, :id, :reason

        def initialize(code:, id:, reason:, close_after_flush: false)
          @code = code
          @id = id
          @reason = reason
          @close_after_flush = close_after_flush
          freeze
        end

        def accepted?
          false
        end

        def close_after_flush?
          @close_after_flush
        end
      end

      # The active record was released exactly once.
      class Released
        attr_reader :active

        def initialize(active:)
          @active = active
          freeze
        end
      end

      # finish had nothing matching to release (no active, wrong ID,
      # already finished, or closed). No state changes.
      class NotActive
        attr_reader :reason

        def initialize(reason:)
          @reason = reason
          freeze
        end
      end

      # A notification or inbound response was consumed silently.
      class Ignored
        attr_reader :reason

        def initialize(reason:)
          @reason = reason
          freeze
        end

        def silent?
          true
        end
      end

      # A valid cancellation matched the active non-initialize request.
      # The operation is non-cancellable in the synchronous M2 model:
      # active work is not interrupted or released.
      class CancellationObserved
        attr_reader :active, :execution_policy

        def initialize(active:)
          @active = active
          @execution_policy = NON_CANCELLABLE
          freeze
        end

        def silent?
          true
        end
      end

      # The connection is closed; no further requests are admitted.
      class Closed
        def accepted?
          false
        end

        def initialize
          freeze
        end
      end

      def initialize
        @active = nil
        @seen_strings = {}
        @seen_integers = {}
        @pending_strings = {}
        @pending_integers = {}
        @seen_count = 0
        @seen_bytes = 0
        @closed = false
      end

      # --- queries ----------------------------------------------------

      def active
        @active
      end

      def active?
        !@active.nil?
      end

      def closed?
        @closed
      end

      def seen_count
        @seen_count
      end

      def seen_bytes
        @seen_bytes
      end

      # Whether an exact ID has been recorded on this connection (active,
      # pending or completed). No reuse/eviction.
      def seen?(id)
        owned = own_id(id)
        return false if owned.nil?

        seen_key?(@seen_strings, @seen_integers, owned)
      end

      # --- transitions ------------------------------------------------

      # Record a classified Request in bounded seen history. Called for
      # every classified Request before later lifecycle/method/payload
      # checks so a rejected request still consumes its ID budget.
      def record(request)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "record requires a classified Envelope::Request"
        end
        return Closed.new if @closed

        owned = own_id(request.id)
        if owned.nil?
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id is not readable"
          )
        end

        if seen_key?(@seen_strings, @seen_integers, owned)
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "duplicate request id"
          )
        end

        bytes = id_bytes(owned)
        if @seen_count + 1 > MAX_SEEN_IDS || @seen_bytes + bytes > MAX_SEEN_ID_BYTES
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request id history limit exceeded",
            close_after_flush: true
          )
        end

        add_key(@seen_strings, @seen_integers, owned)
        add_key(@pending_strings, @pending_integers, owned)
        @seen_count += 1
        @seen_bytes += bytes
        Recorded.new(id: owned)
      end

      # Start the one active record for an admitted request. progress_token
      # must be the exact String/Integer token from the M1 payload
      # validator outcome (or nil); M1 owns the wire token-type rule (D-14)
      # and the tracker does not re-check it. A non-String/Integer token is
      # a programmer error (ArgumentError), not a wire rejection. The
      # pending ID is consumed by this attempt; rejected starts leave the
      # ID in seen history.
      def start(request, progress_token: nil)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "start requires a classified Envelope::Request"
        end
        return Closed.new if @closed

        owned = own_id(request.id)
        if owned.nil?
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id is not readable"
          )
        end

        unless pending_key?(@pending_strings, @pending_integers, owned)
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request id was not recorded or was already started"
          )
        end

        # The ID is consumed by this admission attempt even when a check
        # below rejects it.
        remove_key(@pending_strings, @pending_integers, owned)

        if !@active.nil?
          # One-active-request model: a second active request is rejected
          # -32600 without altering the first. Token uniqueness among
          # multiple active requests is therefore unreachable and remains
          # an open gate disposition (docs/session-request-accounting.md).
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request already in flight"
          )
        end

        token = own_token(progress_token)

        # Defensive guard: Envelope::Request guarantees a plain String
        # method_name from classification; a direct construction with a
        # subclass/non-encodable string fails closed here (the pending ID
        # has already been consumed).
        method_name = own_string(request.method_name)
        if method_name.nil?
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request method is not readable"
          )
        end

        @active = ActiveRequest.new(
          id: owned,
          method_name: method_name,
          progress_token: token,
          cancellation_requested: false
        )
        Started.new(active: @active)
      end

      # Consume the pending ID of a recorded request the serving loop
      # answers without active work — a lifecycle rejection or a
      # pre-dispatch payload rejection. The pending tables exist only
      # between record and the request's resolution; without this
      # transition such an ID would stay startable after its reply was
      # already written. Seen history is retained (burn-on-reject is
      # unchanged). A closed tracker, an unreadable ID or an ID that is
      # not pending (never recorded, already started or already
      # discarded) is a silent no-op; an active record is never touched.
      def discard(request)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "discard requires a classified Envelope::Request"
        end
        return Ignored.new(reason: "closed") if @closed

        owned = own_id(request.id)
        if owned.nil? ||
           !pending_key?(@pending_strings, @pending_integers, owned)
          return Ignored.new(reason: "no pending request id")
        end

        remove_key(@pending_strings, @pending_integers, owned)
        Ignored.new(reason: "pending request id discarded")
      end

      # Release the active record exactly once. A missing active record,
      # wrong ID or repeated finish is a no-op that leaves state intact.
      def finish(id)
        return NotActive.new(reason: "closed") if @closed
        return NotActive.new(reason: "no active request") if @active.nil?

        owned = own_id(id)
        if owned.nil? || !same_id?(@active.id, owned)
          return NotActive.new(reason: "id does not match active request")
        end

        released = @active
        @active = nil
        Released.new(active: released)
      end

      # Route a classified Notification. Always silent: no notification
      # manufactures a reply. Only a valid notifications/cancelled payload
      # whose exact requestId matches the active non-initialize request
      # observes cancellation; malformed, absent, stale, type-mismatched,
      # duplicate and initialize cancellations change no state.
      def route_notification(notification)
        unless Protocol::Envelope::Notification.equal?(exact_class(notification))
          raise ArgumentError, "route_notification requires a classified Envelope::Notification"
        end
        return Ignored.new(reason: "closed") if @closed

        method_name = notification.method_name
        if method_named?(method_name, "notifications/cancelled")
          return route_cancelled(notification.params)
        end
        if method_named?(method_name, "notifications/progress")
          return Ignored.new(reason: "progress notification ignored")
        end

        Ignored.new(reason: "notification ignored")
      end

      # Consume an inbound response-shaped frame. The server sends no
      # requests in M2, so every response is unsolicited: silent, no
      # state change, no handler dispatch.
      def route_response(response)
        unless Protocol::Envelope::InboundResponse.equal?(exact_class(response))
          raise ArgumentError, "route_response requires a classified Envelope::InboundResponse"
        end
        return Ignored.new(reason: "closed") if @closed

        Ignored.new(reason: "unsolicited response consumed")
      end

      # Connection end: clear active, seen history and owned ID bytes.
      # The tracker stays closed; a new connection uses a new tracker.
      def close
        @active = nil
        @seen_strings = {}
        @seen_integers = {}
        @pending_strings = {}
        @pending_integers = {}
        @seen_count = 0
        @seen_bytes = 0
        @closed = true
        nil
      end

      private

      def route_cancelled(params)
        # M1 validate_cancelled_params is total over decoded JSON values and
        # reports malformed input as InvalidParams; internal validator
        # failures are not masked as a malformed-payload ignore.
        outcome = Protocol::Payload.validate_cancelled_params(params)
        unless Protocol::Payload::CancelledParams.equal?(exact_class(outcome))
          return Ignored.new(reason: "invalid cancellation payload")
        end

        request_id = outcome.request_id
        return Ignored.new(reason: "cancellation without request id") if request_id.nil?
        return Ignored.new(reason: "no active request") if @active.nil?

        unless same_id?(@active.id, request_id)
          return Ignored.new(reason: "cancellation does not match active request")
        end
        if method_named?(@active.method_name, "initialize")
          return Ignored.new(reason: "initialize is not cancellable")
        end
        if @active.cancellation_requested?
          return Ignored.new(reason: "duplicate cancellation")
        end

        @active = @active.with_cancellation_requested
        CancellationObserved.new(active: @active)
      end

      # --- owned keys and exact comparisons ---------------------------

      def exact_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end

      def encodable_string?(string)
        tag = ::String.instance_method(:encoding).bind(string).call
        (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
          ::String.instance_method(:valid_encoding?).bind(string).call
      end

      def own_id(value)
        klass = exact_class(value)
        if ::Integer.equal?(klass)
          value
        elsif ::String.equal?(klass) && encodable_string?(value)
          ::String.new(value).freeze
        else
          nil
        end
      end

      def own_string(value)
        klass = exact_class(value)
        return nil unless ::String.equal?(klass) && encodable_string?(value)

        ::String.new(value).freeze
      end

      # The token is already admitted by the M1 payload validator (string
      # or integer, D-14); the tracker only takes an owned copy. A value
      # outside String/Integer is a caller contract violation, not a wire
      # error, so it raises ArgumentError.
      def own_token(token)
        return nil if token.nil?

        klass = exact_class(token)
        if ::Integer.equal?(klass)
          token
        elsif ::String.equal?(klass)
          ::String.new(token).freeze
        else
          raise ArgumentError, "progress_token must be the M1-admitted String/Integer token"
        end
      end

      def id_bytes(id)
        if ::String.equal?(exact_class(id))
          ::String.instance_method(:bytesize).bind(id).call
        else
          # Plain Integer#to_s: exact Integer instances are immutable and
          # cannot carry singleton overrides. Bound unbound-method
          # invocation raises RangeError on Spinel bignums, while plain
          # to_s handles the full codec integer range on both runtimes.
          id.to_s.bytesize
        end
      end

      def same_id?(left, right)
        left_class = exact_class(left)
        right_class = exact_class(right)
        return false unless left_class.equal?(right_class)

        if ::String.equal?(left_class)
          ::String.instance_method(:==).bind(left).call(right)
        elsif ::Integer.equal?(left_class)
          # Plain ==: exact Integer instances are immutable and cannot
          # carry singleton overrides; bound unbound-method invocation
          # raises RangeError on Spinel bignums.
          left == right
        else
          false
        end
      end

      def method_named?(value, expected)
        klass = exact_class(value)
        return false unless ::String.equal?(klass) && encodable_string?(value)

        ::String.instance_method(:==).bind(value).call(expected)
      end

      def seen_key?(strings, integers, id)
        if ::String.equal?(exact_class(id))
          strings.key?(id)
        else
          integers.key?(id)
        end
      end

      def pending_key?(strings, integers, id)
        if ::String.equal?(exact_class(id))
          strings.key?(id)
        else
          integers.key?(id)
        end
      end

      def add_key(strings, integers, id)
        if ::String.equal?(exact_class(id))
          strings[id] = true
        else
          integers[id] = true
        end
      end

      def remove_key(strings, integers, id)
        if ::String.equal?(exact_class(id))
          strings.delete(id)
        else
          integers.delete(id)
        end
      end
    end
  end
end
