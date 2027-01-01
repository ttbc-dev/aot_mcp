# frozen_string_literal: true

require_relative "../protocol/envelope"
require_relative "../protocol/payload"

module AotMCP
  module Session
    # M2-C request accounting and notification routing (issue #42),
    # amended by issue #79 to bounded outstanding-request accounting only.
    # Transport-, lifecycle- and registry-independent session state for
    # one connection, implementing docs/server-contract.md "Execution
    # and request accounting".
    #
    # A serving loop drives the explicit transitions:
    #
    #   tracker.record(request)                 # classified Request -> pending ID
    #   tracker.start(request, progress_token:) # admitted request -> active work
    #   tracker.discard(request)                # answered without active work
    #   tracker.finish(request.id)              # release active work exactly once
    #   tracker.route_notification(notification)
    #   tracker.route_response(response)        # consume response-shaped frames
    #   tracker.close                           # connection end clears all state
    #
    # The tracker retains only outstanding state: at most one pending ID
    # (between record and its start/discard resolution) and at most one
    # active request. It keeps no session-lifetime history of completed
    # IDs and no cumulative request count or byte counter, so nothing
    # accumulates across requests and no session close is driven by
    # cumulative completed work.
    #
    # record is the classified-request transition: every classified
    # Request needs its pending slot even when a later lifecycle, method
    # or payload check rejects it. A duplicate pending or active ID is
    # rejected -32600 without mutating the existing record. The pending
    # ID a record leaves behind is consumed exactly once — by a start
    # attempt, or by discard when the serving loop answers the request
    # without active work — so an already-answered request can never
    # start a record afterwards. Completed-ID reuse is not detected: the
    # pinned specification binds non-reuse to the sender, and the server
    # promises no lifetime detection or replay protection. One tracker
    # belongs to one connection; close clears pending and active state,
    # and a new connection uses a new tracker.
    #
    # The M2-A execution model is synchronous: one active request, no
    # worker queue, no background handler, no server-initiated requests.
    # Cancellation notifications are validated with M1
    # Protocol::Payload.validate_cancelled_params and can only mark the active
    # non-initialize request as cancellation-requested; they never
    # interrupt or release live work. The tracker stores the active
    # request's optional validated progress token; outbound progress
    # notifications (issue #117) are emitted by Server/HandlerContext
    # through the single writer, not by the tracker. See
    # docs/session-request-accounting.md for the documented wire-level
    # limitations and open gate dispositions.
    class RequestTracker
      # Defensive per-ID bound at the direct seam, matching the
      # transport's 1 MiB frame bound: an ID larger than a whole frame
      # cannot arrive over the wire. Exceeding it is rejected -32600 with
      # no id echoed and no state retained; it never closes the session.
      MAX_ID_BYTES = 1_048_576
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

      # A newly classified Request now owns the one pending ID slot.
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
      # code the serving loop should build (-32600 duplicate/pending/
      # active/unreadable/over-bound); id is the owned exact ID (or nil
      # when unreadable or over-bound). No rejection closes the session.
      class Rejected
        attr_reader :code, :id, :reason

        def initialize(code:, id:, reason:)
          @code = code
          @id = id
          @reason = reason
          freeze
        end

        def accepted?
          false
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
        @pending_id = nil
        @closed = false
      end

      # --- queries ----------------------------------------------------

      def active
        @active
      end

      def active?
        !@active.nil?
      end

      def pending?
        !@pending_id.nil?
      end

      def pending_id
        @pending_id
      end

      def closed?
        @closed
      end

      # --- transitions ------------------------------------------------

      # Record a classified Request in the one bounded pending slot.
      # Called for every classified Request before later lifecycle/
      # method/payload checks so a rejected request still consumes its
      # pending ID until the serving loop discards it. A duplicate
      # pending or active ID, an unreadable ID or an over-bound ID is
      # rejected -32600 without mutating outstanding state. No completed
      # ID is retained: an ID from an earlier resolved request is
      # recorded as a fresh request.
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

        if id_bytes(owned) > MAX_ID_BYTES
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id exceeds the per-id byte bound"
          )
        end

        if !@pending_id.nil? && same_id?(@pending_id, owned)
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "duplicate pending request id"
          )
        end

        unless @pending_id.nil?
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "a request is already pending"
          )
        end

        if !@active.nil? && same_id?(@active.id, owned)
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "duplicate active request id"
          )
        end

        @pending_id = owned
        Recorded.new(id: owned)
      end

      # Start the one active record for an admitted request. progress_token
      # must be the exact String/Integer token from the M1 payload
      # validator outcome (or nil); M1 owns the wire token-type rule (D-14)
      # and the tracker does not re-check it. A non-String/Integer token is
      # a programmer error (ArgumentError), not a wire rejection. The
      # pending ID is consumed by this attempt only when it matches; a
      # stale start for a different ID leaves the pending ID intact.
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

        if id_bytes(owned) > MAX_ID_BYTES
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id exceeds the per-id byte bound"
          )
        end

        if @pending_id.nil? || !same_id?(@pending_id, owned)
          return Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request id was not recorded or was already started"
          )
        end

        # The pending ID is consumed by this admission attempt even when a
        # check below rejects it.
        @pending_id = nil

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
      # pre-dispatch payload rejection. Without this transition such an
      # ID would stay startable after its reply was already written. A
      # closed tracker, an unreadable ID or an ID that is not the
      # pending one (never recorded, already started, already discarded,
      # or a different request) is a silent no-op; the pending and
      # active records are never touched otherwise.
      def discard(request)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "discard requires a classified Envelope::Request"
        end
        return Ignored.new(reason: "closed") if @closed

        owned = own_id(request.id)
        if owned.nil? || @pending_id.nil? || !same_id?(@pending_id, owned)
          return Ignored.new(reason: "no pending request id")
        end

        @pending_id = nil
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

      # Connection end: clear pending and active state. The tracker stays
      # closed; a new connection uses a new tracker.
      def close
        @active = nil
        @pending_id = nil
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
    end
  end
end
