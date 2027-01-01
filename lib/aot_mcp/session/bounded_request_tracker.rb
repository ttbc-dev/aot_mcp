# frozen_string_literal: true

require_relative "request_tracker"

module AotMCP
  module Session
    # Internal bounded execution-mode request accounting (issue #118,
    # ADR 0012). Not part of the public consumer API; the synchronous
    # Session::RequestTracker contract and its direct-seam behavior are
    # unchanged.
    #
    # Holds at most one pending reader request ID and at most
    # MAX_ACTIVE_REQUESTS (2) active records: at most one active handler
    # request (`tools/call` on the single handler worker slot) plus at
    # most one reader-processed non-handler control/lifecycle request.
    # Duplicate pending/active IDs are rejected -32600 without mutating
    # existing state; no lifetime completed-ID history is retained;
    # exact type-sensitive ID/token rules and owned copies match
    # RequestTracker. Every active record releases exactly once on
    # finish/close.
    class BoundedRequestTracker
      MAX_ACTIVE_REQUESTS = 2

      def initialize
        @active_records = []
        @pending_id = nil
        @closed = false
      end

      # --- queries ----------------------------------------------------

      def active?
        !@active_records.empty?
      end

      def active_records
        @active_records.dup.freeze
      end

      def active_count
        @active_records.length
      end

      def active
        @active_records[0]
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

      def record(request)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "record requires a classified Envelope::Request"
        end
        return RequestTracker::Closed.new if @closed

        owned = own_id(request.id)
        if owned.nil?
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id is not readable"
          )
        end

        if id_bytes(owned) > RequestTracker::MAX_ID_BYTES
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id exceeds the per-id byte bound"
          )
        end

        if !@pending_id.nil? && same_id?(@pending_id, owned)
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "duplicate pending request id"
          )
        end

        unless @pending_id.nil?
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "a request is already pending"
          )
        end

        if active_id_present?(owned)
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "duplicate active request id"
          )
        end

        if @active_records.length >= MAX_ACTIVE_REQUESTS
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "bounded active request limit reached"
          )
        end

        @pending_id = owned
        RequestTracker::Recorded.new(id: owned)
      end

      def start(request, progress_token: nil)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "start requires a classified Envelope::Request"
        end
        return RequestTracker::Closed.new if @closed

        owned = own_id(request.id)
        if owned.nil?
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id is not readable"
          )
        end

        if id_bytes(owned) > RequestTracker::MAX_ID_BYTES
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: nil,
            reason: "request id exceeds the per-id byte bound"
          )
        end

        if @pending_id.nil? || !same_id?(@pending_id, owned)
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request id was not recorded or was already started"
          )
        end

        # The pending ID is consumed by this admission attempt even when a
        # check below rejects it.
        @pending_id = nil

        if @active_records.length >= MAX_ACTIVE_REQUESTS
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "bounded active request limit reached"
          )
        end

        if active_id_present?(owned)
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "duplicate active request id"
          )
        end

        token = own_token(progress_token)

        method_name = own_string(request.method_name)
        if method_name.nil?
          return RequestTracker::Rejected.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: owned,
            reason: "request method is not readable"
          )
        end

        if method_name == "tools/call"
          i = 0
          while i < @active_records.length
            if @active_records[i].method_name == "tools/call"
              return RequestTracker::Rejected.new(
                code: Protocol::Envelope::INVALID_REQUEST,
                id: owned,
                reason: "handler slot already active"
              )
            end
            i += 1
          end
        else
          i = 0
          while i < @active_records.length
            if @active_records[i].method_name != "tools/call"
              return RequestTracker::Rejected.new(
                code: Protocol::Envelope::INVALID_REQUEST,
                id: owned,
                reason: "control slot already active"
              )
            end
            i += 1
          end
        end

        # Progress tokens must be unique among simultaneously active
        # requests under the bounded model (one handler plus one control
        # request); a collision rejects -32602 with the exact request ID
        # without replacing the existing active request's token. Exact
        # type-sensitive equality preserves e.g. string "0" vs 0.
        if !token.nil?
          i = 0
          while i < @active_records.length
            existing_token = @active_records[i].progress_token
            if !existing_token.nil? && same_id?(existing_token, token)
              return RequestTracker::Rejected.new(
                code: Protocol::Envelope::INVALID_PARAMS,
                id: owned,
                reason: "progress token already active"
              )
            end
            i += 1
          end
        end

        record = RequestTracker::ActiveRequest.new(
          id: owned,
          method_name: method_name,
          progress_token: token,
          cancellation_requested: false
        )
        @active_records << record
        RequestTracker::Started.new(active: record)
      end

      def discard(request)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "discard requires a classified Envelope::Request"
        end
        return RequestTracker::Ignored.new(reason: "closed") if @closed

        owned = own_id(request.id)
        if owned.nil? || @pending_id.nil? || !same_id?(@pending_id, owned)
          return RequestTracker::Ignored.new(reason: "no pending request id")
        end

        @pending_id = nil
        RequestTracker::Ignored.new(reason: "pending request id discarded")
      end

      def finish(id)
        return RequestTracker::NotActive.new(reason: "closed") if @closed

        owned = own_id(id)
        if owned.nil?
          return RequestTracker::NotActive.new(reason: "id does not match active request")
        end

        i = 0
        while i < @active_records.length
          record = @active_records[i]
          if same_id?(record.id, owned)
            @active_records.delete_at(i)
            return RequestTracker::Released.new(active: record)
          end
          i += 1
        end
        RequestTracker::NotActive.new(reason: "no active request matches id")
      end

      def route_notification(notification)
        unless Protocol::Envelope::Notification.equal?(exact_class(notification))
          raise ArgumentError, "route_notification requires a classified Envelope::Notification"
        end
        return RequestTracker::Ignored.new(reason: "closed") if @closed

        method_name = notification.method_name
        if method_named?(method_name, "notifications/cancelled")
          return route_cancelled(notification.params)
        end
        if method_named?(method_name, "notifications/progress")
          return RequestTracker::Ignored.new(reason: "progress notification ignored")
        end

        RequestTracker::Ignored.new(reason: "notification ignored")
      end

      def route_response(response)
        unless Protocol::Envelope::InboundResponse.equal?(exact_class(response))
          raise ArgumentError, "route_response requires a classified Envelope::InboundResponse"
        end
        return RequestTracker::Ignored.new(reason: "closed") if @closed

        RequestTracker::Ignored.new(reason: "unsolicited response consumed")
      end

      def close
        @active_records = []
        @pending_id = nil
        @closed = true
        nil
      end

      private

      def route_cancelled(params)
        outcome = Protocol::Payload.validate_cancelled_params(params)
        unless Protocol::Payload::CancelledParams.equal?(exact_class(outcome))
          return RequestTracker::Ignored.new(reason: "invalid cancellation payload")
        end

        request_id = outcome.request_id
        return RequestTracker::Ignored.new(reason: "cancellation without request id") if request_id.nil?

        i = 0
        match_index = nil
        while i < @active_records.length
          if same_id?(@active_records[i].id, request_id)
            match_index = i
            break
          end
          i += 1
        end
        if match_index.nil?
          return RequestTracker::Ignored.new(reason: "cancellation does not match active request")
        end

        record = @active_records[match_index]
        if method_named?(record.method_name, "initialize")
          return RequestTracker::Ignored.new(reason: "initialize is not cancellable")
        end
        if record.cancellation_requested?
          return RequestTracker::Ignored.new(reason: "duplicate cancellation")
        end

        updated = record.with_cancellation_requested
        @active_records[match_index] = updated
        RequestTracker::CancellationObserved.new(active: updated)
      end

      def active_id_present?(owned)
        i = 0
        while i < @active_records.length
          return true if same_id?(@active_records[i].id, owned)
          i += 1
        end
        false
      end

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
