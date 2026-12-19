# frozen_string_literal: true

require_relative "json_codec"

module RubyMCP
  module Protocol
    # JSON-RPC message classification, envelope validation, and error
    # envelope builders (M1-D, issue #26). Pure functions and immutable
    # outcome objects over decoded JSON values — no transport, framing,
    # session state, stdout, or method dispatch. Method-specific
    # payloads and the dispatch table are M1-G/H; this layer decides
    # only what a frame *is*.
    #
    # Contract: docs/protocol-core.md §§1–5 and the D-1..D-4, D-10,
    # D-13 decisions; every classification rule below cites its pc-*
    # fixture. The result of classify/process is one of four tagged
    # outcomes:
    #
    #   Request         — valid call-shaped frame carrying an id;
    #                     #reply is absent: the reply comes from M1-H
    #                     dispatch, not the envelope layer.
    #   Notification    — valid call-shaped frame without an id; never
    #                     answered, whatever the method (pc-sil-notify).
    #   InboundResponse — no method + result/error present; member-
    #                     presence judgment made BEFORE validity, so
    #                     malformed response shapes land here too and
    #                     are dropped identically (D-2). #well_formed
    #                     records whether it satisfies the schema
    #                     shapes for M2's session correlation.
    #   Invalid         — every §1/§2 envelope failure; #reply is the
    #                     error envelope to send back, built per D-1:
    #                     the id member is echoed only when the frame's
    #                     id was readable AND valid, and is absent —
    #                     never null — otherwise.
    #
    # Unknown request methods are NOT rejected here: classification
    # carries no method table, so a valid request with an
    # unimplemented method reaches integration as a Request and the
    # -32601 builder answers it there (pc-req-known).
    module Envelope
      PARSE_ERROR = -32_700
      INVALID_REQUEST = -32_600
      METHOD_NOT_FOUND = -32_601
      INVALID_PARAMS = -32_602
      INTERNAL_ERROR = -32_603

      # Concise program-supplied messages (pc-err-*; CWE-209 — raw
      # exception or parser text never reaches the wire).
      MESSAGES = {
        PARSE_ERROR => "Parse error",
        INVALID_REQUEST => "Invalid Request",
        METHOD_NOT_FOUND => "Method not found",
        INVALID_PARAMS => "Invalid params",
        INTERNAL_ERROR => "Internal error"
      }.freeze

      RPC_PREFIX = "rpc."
      JSONRPC_VERSION = "2.0"

      # Valid call-shaped frame carrying a request id. params is a
      # frozen top-level copy of the decoded frame's params Hash — a
      # consumer cannot mutate the caller's decoded members through it
      # (nested structure stays shared and is treated as read-only);
      # nil when the member was absent or explicit null
      # (pc-params-object: null is treated as absent).
      class Request
        attr_reader :id, :method_name, :params

        def initialize(id:, method_name:, params:)
          @id = id
          @method_name = method_name
          @params = params && params.dup.freeze
          freeze
        end
      end

      # Valid call-shaped frame without an id member. The contract
      # never allows a reply to a notification (pc-sil-notify);
      # whether a notification naming a request method is dispatched is
      # M1-H's decision, not this layer's (D-3). params is a frozen
      # top-level copy, same convention as Request.
      class Notification
        attr_reader :method_name, :params

        def initialize(method_name:, params:)
          @method_name = method_name
          @params = params && params.dup.freeze
          freeze
        end
      end

      # A frame carrying no method but result/error — the inbound
      # response shape (pc-cls-response). Never answered (D-2);
      # well_formed distinguishes a schema-valid response the session
      # layer may correlate from malformed response-shaped data that is
      # dropped. id/result/error are the raw frame members (in a
      # malformed response they may carry any JSON type).
      class InboundResponse
        attr_reader :well_formed, :id, :result, :error

        def initialize(well_formed:, id:, result:, error:)
          @well_formed = well_formed
          @id = id
          @result = result
          @error = error
          freeze
        end

        def well_formed?
          @well_formed
        end
      end

      # An envelope-validation failure. #reply is the error envelope to
      # write back — always -32600/-32602/-32700 family here; -32601 and
      # -32603 replies are built by the builders below at the layers
      # that own those decisions. #reason is an internal diagnostic
      # string — it is deliberately NOT serialized into the reply
      # (fixed wire messages only, CWE-209).
      class Invalid
        attr_reader :code, :reason, :id

        def initialize(code:, reason:, id:)
          @code = code
          @reason = reason
          @id = id
          freeze
        end

        # The JSONRPCErrorResponse envelope for this failure: jsonrpc,
        # the echoed id iff one was readable+valid (omitted — never
        # null — otherwise, D-1), and the error object.
        def reply
          Envelope.error_envelope(code, id: id)
        end
      end

      # Classify one already-decoded JSON value. Only Hash values can
      # be messages — scalars, arrays (no batching, D-10) and null are
      # Invalid -32600 with no id member (pc-cls-nonobject/-array).
      def self.classify(value)
        unless value.is_a?(Hash)
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "frame is not a JSON object",
                             id: nil)
        end

        has_method = value.key?("method")
        has_result = value.key?("result")
        has_error = value.key?("error")

        # §1 ordering: response members on a call-shaped frame
        # invalidate it before anything else is judged (pc-cls-both,
        # D-13).
        if has_method && (has_result || has_error)
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "call-shaped frame carries response members",
                             id: readable_id(value))
        end

        # No method + result/error present -> response-shaped, judged
        # by member presence before validity (D-2): every such frame is
        # consumed silently, well-formed or malformed.
        unless has_method
          return inbound_response(value) if has_result || has_error
        end

        classify_call(value)
      end

      # Decode a frame and classify it. A codec failure is a parse
      # error -> -32700 with no id member (pc-err-parse, D-1); the
      # caller keeps reading frames afterward — this is a pure
      # function, "service continues" is the transport's property.
      def self.process(text)
        value =
          begin
            JSONCodec.decode(text)
          rescue CodecError
            return Invalid.new(code: PARSE_ERROR,
                               reason: "frame is not valid JSON",
                               id: nil)
          end
        classify(value)
      end

      # --- Response envelope builders (§4/§5) -------------------------
      #
      # Builders validate what they are handed: code is an Integer with
      # a known or explicit message, id is String/Integer-or-absent,
      # result is a JSON object (JSONRPCResultResponse.result), data is
      # eagerly checked to be encodable so a built envelope always
      # survives reply_json. id: nil means the member is omitted — the
      # D-1 shape, never an emitted null.

      # JSONRPCResultResponse: jsonrpc + id + result, never an error
      # member (pc-rsp-shape).
      def self.result_envelope(id, result)
        unless id.is_a?(String) || id.is_a?(Integer)
          raise ArgumentError, "result id must be a String or Integer"
        end
        unless result.is_a?(Hash)
          raise ArgumentError, "result must be a JSON object"
        end

        envelope = { "jsonrpc" => JSONRPC_VERSION, "id" => id, "result" => result }
        # Same eager encodability rule as error data (D-8): a result
        # that cannot become JSON fails at build, not mid-serialization.
        # The check encodes the built envelope, not the standalone
        # value — a result near the wire bounds can fit alone yet
        # overflow under the envelope's extra levels.
        JSONCodec.encode(envelope)
        envelope
      end

      # JSONRPCErrorResponse: jsonrpc + optional id + error object —
      # never a result member. message defaults to the pinned text for
      # the code; an explicit message must be a String.
      def self.error_envelope(code, message = nil, id: nil, data: nil)
        unless code.is_a?(Integer)
          raise ArgumentError, "error code must be an Integer"
        end
        if !message.nil? && !message.is_a?(String)
          raise ArgumentError, "error message must be a String"
        end
        text = message.nil? ? MESSAGES[code] : message
        if text.nil?
          raise ArgumentError, "error code has no pinned message; pass an explicit String"
        end
        unless id.nil? || id.is_a?(String) || id.is_a?(Integer)
          raise ArgumentError, "error id must be a String or Integer"
        end

        error = { "code" => code, "message" => text }
        error["data"] = data unless data.nil?
        envelope = { "jsonrpc" => JSONRPC_VERSION }
        envelope["id"] = id unless id.nil?
        envelope["error"] = error
        # Eager encodability check: data that cannot become JSON must
        # fail here, not mid-serialization at the transport edge. The
        # built envelope is encoded, not standalone data — the added
        # envelope/error levels can push a boundary value over the
        # wire bounds.
        JSONCodec.encode(envelope)
        envelope
      end

      def self.parse_error
        error_envelope(PARSE_ERROR)
      end

      def self.invalid_request(id: nil)
        error_envelope(INVALID_REQUEST, id: id)
      end

      def self.method_not_found(id)
        error_envelope(METHOD_NOT_FOUND, id: id)
      end

      def self.invalid_params(id, data: nil)
        error_envelope(INVALID_PARAMS, id: id, data: data)
      end

      def self.internal_error(id, data: nil)
        error_envelope(INTERNAL_ERROR, id: id, data: data)
      end

      # Serialize a built envelope to wire text — the only sanctioned
      # path out (JSON, never Hash#inspect, ADR 0004 / D01).
      def self.reply_json(envelope)
        JSONCodec.encode(envelope)
      end

      # --- Classification internals -----------------------------------
      #
      # A call-shaped frame (method present, no response members) or a
      # member-less/unknown-member frame is validated against the §1/§3
      # envelope rules. The id echo rule is uniform: the reply carries
      # the frame's id iff it is a String or Integer — a present-but-
      # invalid id is not readable+valid, so the member is omitted
      # (pc-cls-id-float/-null, D-1).
      def self.classify_call(frame)
        echo = readable_id(frame)

        unless frame["jsonrpc"] == JSONRPC_VERSION
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "jsonrpc member must be \"2.0\"",
                             id: echo)
        end

        method_name = frame["method"]
        unless method_name.is_a?(String)
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "method member must be a string",
                             id: echo)
        end
        if method_name.start_with?(RPC_PREFIX)
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "rpc.-prefixed method names are reserved",
                             id: echo)
        end

        if frame.key?("id") && !valid_id?(frame["id"])
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "id must be a string or integer, never null",
                             id: nil)
        end

        params = frame["params"]
        if frame.key?("params") && !params.nil? && !params.is_a?(Hash)
          # params must be a JSON object when present (pc-params-object).
          # A request-shaped frame reports -32602 with the echoed id; a
          # no-id frame has no params channel — its envelope failure is
          # the -32600 invalid-message family (pc-sil-notify-invalid).
          if frame.key?("id")
            return Invalid.new(code: INVALID_PARAMS,
                               reason: "params must be a JSON object",
                               id: echo)
          end
          return Invalid.new(code: INVALID_REQUEST,
                             reason: "params must be a JSON object",
                             id: nil)
        end

        if frame.key?("id")
          Request.new(id: frame["id"], method_name: method_name,
                      params: params)
        else
          Notification.new(method_name: method_name, params: params)
        end
      end

      def self.inbound_response(frame)
        InboundResponse.new(
          well_formed: response_well_formed?(frame),
          id: frame["id"],
          result: frame.key?("result") ? frame["result"] : nil,
          error: frame.key?("error") ? frame["error"] : nil
        )
      end

      # JSONRPCResultResponse / JSONRPCErrorResponse shapes: jsonrpc is
      # "2.0", exactly one of result|error is present, result is a JSON
      # object, error is an object with integer code and string message,
      # and the id is RequestId-typed — required on result responses,
      # optional-but-typed on error responses (schema `id?`, D-1).
      def self.response_well_formed?(frame)
        return false unless frame["jsonrpc"] == JSONRPC_VERSION

        has_result = frame.key?("result")
        has_error = frame.key?("error")
        return false if has_result == has_error

        if has_error
          error = frame["error"]
          return false unless error.is_a?(Hash)
          return false unless error["code"].is_a?(Integer)
          return false unless error["message"].is_a?(String)
          return false if frame.key?("id") && !valid_id?(frame["id"])

          true
        else
          return false unless valid_id?(frame["id"])

          frame["result"].is_a?(Hash)
        end
      end

      def self.valid_id?(id)
        id.is_a?(String) || id.is_a?(Integer)
      end

      # The frame's id iff it is readable AND valid — the only value an
      # error reply may echo (pc-cls-version/-method-type echo it;
      # pc-cls-id-float/-null/-rsp-unreadable-id must not).
      def self.readable_id(frame)
        id = frame["id"]
        valid_id?(id) ? id : nil
      end

      private_class_method :classify_call, :inbound_response,
                           :response_well_formed?, :valid_id?,
                           :readable_id
    end
  end
end
