# frozen_string_literal: true

require_relative "../protocol/envelope"
require_relative "../protocol/payload"
require_relative "../protocol/json_codec"
require_relative "../protocol/boundary"

module AotMCP
  module Session
    # M2-B session lifecycle and method admission (issue #41).
    # Transport-, registry- and request-tracker-independent per-connection
    # state implementing docs/server-contract.md "Lifecycle and method
    # admission":
    #
    #   fresh -> initialize_accepted -> ready -> closed
    #
    # A valid initialize does not mutate state until the serving loop
    # confirms the reply write/flush through commit_initialize; a write
    # failure calls close and never enters initialize_accepted. All
    # payload validation and result building reuse M1 Payload outcomes.
    class Lifecycle
      FRESH = :fresh
      INITIALIZE_ACCEPTED = :initialize_accepted
      READY = :ready
      CLOSED = :closed

      MAX_INITIALIZE_RESULT_BYTES = 1_048_576
      DUPLICATE_INITIALIZE_MESSAGE = "Server already initialized"

      # A valid tools/list or tools/call request is admitted for boundary
      # dispatch in every open state (pc-req-preinit). The lifecycle does
      # not validate tool payloads or invoke handlers.
      class Admitted
        attr_reader :method_name

        def initialize(method_name:)
          @method_name = method_name
          freeze
        end

        def accepted?
          true
        end
      end

      # A valid initialize request in fresh produced the InitializeResult
      # and owned client data. The serving loop writes/flushes the reply
      # and then calls commit_initialize(pending) to enter
      # initialize_accepted; a failed write calls close instead.
      class InitializePending
        attr_reader :result, :negotiated_version, :offered_version,
                    :client_info, :client_capabilities

        def initialize(result:, negotiated_version:, offered_version:,
                       client_info:, client_capabilities:)
          @result = result
          @negotiated_version = negotiated_version
          @offered_version = offered_version
          @client_info = client_info
          @client_capabilities = client_capabilities
          freeze
        end

        def pending?
          true
        end
      end

      # A lifecycle-owned request result (ping EmptyResult).
      class Result
        attr_reader :result

        def initialize(result:)
          @result = result
          freeze
        end

        def accepted?
          true
        end
      end

      # A lifecycle-owned error outcome. The serving loop builds the wire
      # envelope with Envelope.error_envelope(code, message, id: id).
      # message is nil for the pinned default code text, or the explicit
      # duplicate-initialize message.
      class Error
        attr_reader :code, :id, :message

        def initialize(code:, id:, message: nil)
          @code = code
          @id = id
          @message = message
          freeze
        end

        def accepted?
          false
        end
      end

      # A notification or response-shaped frame consumed silently.
      class Silent
        attr_reader :reason

        def initialize(reason:)
          @reason = reason
          freeze
        end

        def silent?
          true
        end
      end

      # Closed connection: no read or reply; state cannot reopen.
      class Closed
        def accepted?
          false
        end

        def silent?
          true
        end

        def initialize
          freeze
        end
      end

      attr_reader :state, :negotiated_version, :client_info,
                  :client_capabilities

      # server_info/instructions are validated eagerly through M1's
      # InitializeResult builder and bounded to 1 MiB compact serialized
      # UTF-8 before serving; invalid startup fails loud. logging is a
      # per-connection opt-in boolean capability flag (default false).
      def initialize(server_info:, instructions: nil, logging: false)
        logging_class = exact_class(logging)
        unless ::TrueClass.equal?(logging_class) || ::FalseClass.equal?(logging_class)
          raise ArgumentError, "logging must be true or false"
        end
        result =
          begin
            Protocol::Payload.build_initialize_result(
              server_info: server_info, instructions: instructions,
              logging: logging
            )
          rescue StandardError
            raise ArgumentError, "server_info/instructions are not a valid InitializeResult"
          end
        unless Protocol::Payload::InitializeResult.equal?(exact_class(result))
          raise ArgumentError, "server_info/instructions are not a valid InitializeResult"
        end

        begin
          encoded = Protocol::JSONCodec.encode(result.to_h)
        rescue StandardError
          raise ArgumentError, "initialize result cannot be serialized"
        end
        if encoded.bytesize > MAX_INITIALIZE_RESULT_BYTES
          raise ArgumentError,
                "initialize result exceeds #{MAX_INITIALIZE_RESULT_BYTES} bytes"
        end

        @initialize_result = result
        @logging = logging
        @log_level = Protocol::Payload::DEFAULT_LOGGING_LEVEL
        @state = FRESH
        @negotiated_version = nil
        @client_info = nil
        @client_capabilities = nil
        @pending_initialize = nil
      end

      def fresh?
        @state == FRESH
      end

      def initialize_accepted?
        @state == INITIALIZE_ACCEPTED
      end

      def ready?
        @state == READY
      end

      def closed?
        @state == CLOSED
      end

      # Frozen current per-connection log level (default "info").
      def log_level
        @log_level
      end

      # Set the per-connection log level to one of
      # Payload::LOGGING_LEVELS. Invalid input raises ArgumentError before
      # changing state; returns the frozen assigned level String.
      def set_log_level(level)
        unless logging_level_value?(level)
          raise ArgumentError, "log level must be one of #{Protocol::Payload::LOGGING_LEVELS.join(", ")}"
        end
        @log_level = own_string(level)
        @log_level
      end

      # Admit one classified Envelope::Request according to the M2-A
      # lifecycle/admission table. The lifecycle owns initialize/ping and
      # the method gate; tools/list and tools/call are admitted for
      # boundary dispatch in all open states.
      def admit_request(request)
        unless Protocol::Envelope::Request.equal?(exact_class(request))
          raise ArgumentError, "admit_request requires a classified Envelope::Request"
        end
        return Closed.new if @state == CLOSED

        id = reply_id(request.id)
        contract = Protocol::Payload.contract_for(request.method_name)
        if Protocol::Payload::UnsupportedMethod.equal?(exact_class(contract))
          return Error.new(code: Protocol::Envelope::METHOD_NOT_FOUND, id: id)
        end
        unless contract.request?
          # D-4: a notification-only method carrying an id is framed as a
          # request and has no request handler -> -32601.
          return Error.new(code: Protocol::Envelope::METHOD_NOT_FOUND, id: id)
        end

        name = contract.method_name
        if name == "initialize"
          admit_initialize(request, id)
        elsif name == "ping"
          admit_ping(request, id)
        elsif name == "tools/list" || name == "tools/call"
          Admitted.new(method_name: own_string(name))
        elsif name == "logging/setLevel"
          admit_logging_set_level(request, id)
        else
          Error.new(code: Protocol::Envelope::METHOD_NOT_FOUND, id: id)
        end
      end

      # Commit the pending initialize after the initialize reply was
      # successfully written and flushed. Only the exact pending outcome
      # created by this lifecycle in fresh transitions the state.
      def commit_initialize(pending)
        unless InitializePending.equal?(exact_class(pending))
          return false
        end
        return false unless @state == FRESH
        return false if @pending_initialize.nil?
        unless ::Object.instance_method(:equal?).bind(@pending_initialize).call(pending)
          return false
        end

        @negotiated_version = pending.negotiated_version
        @client_info = pending.client_info
        @client_capabilities = pending.client_capabilities
        @pending_initialize = nil
        @state = INITIALIZE_ACCEPTED
        true
      end

      # Route one classified Envelope::Notification. Always silent. Only
      # a valid notifications/initialized in initialize_accepted advances
      # to ready; premature/duplicate/invalid notifications change no
      # state, and every other notification (including cancelled,
      # progress and id-less request methods) is ignored here.
      def route_notification(notification)
        unless Protocol::Envelope::Notification.equal?(exact_class(notification))
          raise ArgumentError,
                "route_notification requires a classified Envelope::Notification"
        end
        return Closed.new if @state == CLOSED

        begin
          if method_named?(notification.method_name, "notifications/initialized")
            outcome = Protocol::Payload.validate_initialized_params(notification.params)
            unless Protocol::Payload::InitializedParams.equal?(exact_class(outcome))
              return Silent.new(reason: "invalid initialized notification")
            end
            if @state == INITIALIZE_ACCEPTED
              @state = READY
              return Silent.new(reason: "initialized")
            end
            return Silent.new(reason: "initialized ignored")
          end
        rescue StandardError
          # P-1 fail-closed: no notification may turn into a reply or
          # escape as an exception.
          return Silent.new(reason: "notification ignored")
        end

        Silent.new(reason: "notification ignored")
      end

      # Consume an inbound response-shaped frame silently. M2 sends no
      # server-initiated requests; state never changes.
      def route_response(response)
        unless Protocol::Envelope::InboundResponse.equal?(exact_class(response))
          raise ArgumentError,
                "route_response requires a classified Envelope::InboundResponse"
        end
        return Closed.new if @state == CLOSED

        Silent.new(reason: "inbound response ignored")
      end

      # Connection termination (EOF, fatal I/O or failed write): clear all
      # session-owned state and enter terminal closed. Idempotent; cannot
      # reopen.
      def close
        @state = CLOSED
        @negotiated_version = nil
        @client_info = nil
        @client_capabilities = nil
        @pending_initialize = nil
        @log_level = Protocol::Payload::DEFAULT_LOGGING_LEVEL
        nil
      end

      private

      def admit_initialize(request, id)
        if @state == INITIALIZE_ACCEPTED || @state == READY
          return Error.new(
            code: Protocol::Envelope::INVALID_REQUEST,
            id: id,
            message: DUPLICATE_INITIALIZE_MESSAGE
          )
        end

        outcome =
          begin
            Protocol::Payload.validate_initialize_params(request.params)
          rescue StandardError
            nil
          end
        unless Protocol::Payload::InitializeParams.equal?(exact_class(outcome))
          return Error.new(code: Protocol::Envelope::INVALID_PARAMS, id: id)
        end

        owned_info = nil
        owned_capabilities = nil
        begin
          owned_info = Protocol::Boundary.isolate_json(outcome.client_info.to_h)
          owned_capabilities = Protocol::Boundary.isolate_json(outcome.capabilities)
        rescue StandardError
          return Error.new(code: Protocol::Envelope::INTERNAL_ERROR, id: id)
        end
        offered = own_string(outcome.protocol_version)
        if owned_info.nil? || owned_capabilities.nil? || offered.nil?
          return Error.new(code: Protocol::Envelope::INTERNAL_ERROR, id: id)
        end

        pending = InitializePending.new(
          result: @initialize_result,
          negotiated_version: Protocol::Payload::PROTOCOL_VERSION,
          offered_version: offered,
          client_info: owned_info,
          client_capabilities: owned_capabilities
        )
        @pending_initialize = pending
        pending
      end

      # logging/setLevel is served only when the lifecycle was
      # constructed with logging: true. Disabled connections keep the
      # unknown-method -32601 outcome; enabled ones validate params and
      # update this connection's level only on valid input.
      def admit_logging_set_level(request, id)
        unless @logging
          return Error.new(code: Protocol::Envelope::METHOD_NOT_FOUND, id: id)
        end

        outcome =
          begin
            Protocol::Payload.validate_set_level_params(request.params)
          rescue StandardError
            nil
          end
        unless Protocol::Payload::SetLevelParams.equal?(exact_class(outcome))
          return Error.new(code: Protocol::Envelope::INVALID_PARAMS, id: id)
        end

        begin
          set_log_level(outcome.level)
        rescue ArgumentError
          return Error.new(code: Protocol::Envelope::INVALID_PARAMS, id: id)
        end

        result =
          begin
            Protocol::Payload.build_empty_result
          rescue StandardError
            nil
          end
        unless Protocol::Payload::EmptyResult.equal?(exact_class(result))
          return Error.new(code: Protocol::Envelope::INTERNAL_ERROR, id: id)
        end
        Result.new(result: result)
      end

      def admit_ping(request, id)
        outcome =
          begin
            Protocol::Payload.validate_ping_params(request.params)
          rescue StandardError
            nil
          end
        unless Protocol::Payload::PingParams.equal?(exact_class(outcome))
          return Error.new(code: Protocol::Envelope::INVALID_PARAMS, id: id)
        end

        result =
          begin
            Protocol::Payload.build_empty_result
          rescue StandardError
            nil
          end
        unless Protocol::Payload::EmptyResult.equal?(exact_class(result))
          return Error.new(code: Protocol::Envelope::INTERNAL_ERROR, id: id)
        end
        Result.new(result: result)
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

      def own_string(value)
        klass = exact_class(value)
        return nil unless ::String.equal?(klass) && encodable_string?(value)

        ::String.new(value).freeze
      end

      # The id an outcome may echo: exact Integer or encodable String copy;
      # unreadable ids are omitted (D-1).
      def reply_id(id)
        klass = exact_class(id)
        if ::Integer.equal?(klass)
          id
        elsif ::String.equal?(klass) && encodable_string?(id)
          ::String.new(id).freeze
        else
          nil
        end
      end

      def method_named?(value, expected)
        klass = exact_class(value)
        return false unless ::String.equal?(klass) && encodable_string?(value)

        ::String.instance_method(:==).bind(value).call(expected)
      end

      def logging_level_value?(value)
        klass = exact_class(value)
        return false unless ::String.equal?(klass) && encodable_string?(value)

        levels = Protocol::Payload::LOGGING_LEVELS
        i = 0
        while i < levels.length
          if ::String.instance_method(:==).bind(value).call(levels[i])
            return true
          end
          i += 1
        end
        false
      end
    end
  end
end
