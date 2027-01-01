# frozen_string_literal: true

require_relative "json_codec"
require_relative "envelope"
require_relative "payload"
require_relative "list_pagination"
require_relative "../schema/validator"

module AotMCP
  module Protocol
    # Transport-independent composition of the M1 protocol core (M1-H,
    # issue #30): one frame in, one outcome out.
    #
    # Boundary wires the JSON codec (M1-C), envelope classification and
    # error builders (M1-D), method payload validators/builders (M1-G)
    # and schema declaration/instance validation (M1-E/M1-F) into a
    # single pure entry point:
    #
    #   Boundary.handle_text(text, surface)   # wire text -> outcome
    #   Boundary.handle_value(value, surface) # decoded JSON -> outcome
    #   Boundary.handle_classified(classified, surface) # Envelope outcome -> outcome
    #
    # The outcome is either a Reply (an envelope to write back, or
    # serialize with #json) or a Silence (nothing is written — a
    # notification or an inbound response-shaped frame, D-2/D-3).
    #
    # What this module deliberately does NOT own (M2): lifecycle state
    # (initialize-once, session era), in-flight request-id registry,
    # notifications/cancelled routing, progress-token correlation,
    # tool registry/dispatch beyond the caller-supplied Surface, stdio
    # framing, pagination, and the public server API. The boundary is
    # stateless across frames: the same frame and Surface always yield
    # an equal outcome.
    #
    # Error policy (docs/protocol-boundary.md; docs/protocol-core.md
    # §7, D-7/D-8/D-11):
    #   - envelope failure             -> the envelope layer's reply
    #                                     (-32700/-32600/-32602)
    #   - unknown / notification-only
    #     method carrying an id        -> -32601 (D-4)
    #   - request payload shape failure-> -32602 (InvalidParams, and
    #                                     Unsupported for the parameter
    #                                     channel — never silently
    #                                     accepted)
    #   - unregistered tool name       -> -32602 (pc-call-unknown,
    #                                     distinct from argument values)
    #   - task-augmented tools/call
    #     (params.task present)        -> -32602 explicit rejection
    #                                     (task execution is M2+, P-9)
    #   - schema-invalid arguments     -> in-band isError:true result,
    #                                     handler never invoked (D-11)
    #   - handler raises StandardError -> in-band isError:true result
    #                                     with a fixed sanitized text
    #                                     (D-7)
    #   - invalid / unsupported /
    #     non-conforming handler result,
    #     argument-evaluation bound or
    #     unexpected internal failure  -> -32603 sanitized; the invalid
    #                                     value is never serialized (D-8)
    #   - notification (any method,
    #     any payload)                 -> Silence (no reply channel)
    #   - inbound response-shaped frame-> Silence (D-2)
    module Boundary
      # Fixed wire texts. They are program-supplied constants; no
      # exception text, backtrace, or internal diagnostic ever reaches
      # the wire (CWE-209).
      ARGUMENT_ERROR_PREFIX = "Invalid arguments for tool "
      HANDLER_ERROR_TEXT = "Tool execution failed"
      DEADLINE_ERROR_TEXT = "Tool execution deadline exceeded"

      # Diagnostic silence reasons carried on Silence#reason. They are
      # local diagnostics for tests and M2 logging, not wire output.
      SILENCE_NOTIFICATION = "notification"
      SILENCE_INBOUND_RESPONSE = "inbound-response"

      # An envelope to write back. envelope is the frozen JSON object
      # (jsonrpc + id? + exactly one of result|error); json is the only
      # sanctioned serialization path (Envelope.reply_json).
      class Reply
        attr_reader :envelope

        def initialize(envelope:)
          # Deep-frozen module-owned copy: a caller or handler retaining
          # a reference to the original Hash (or any nested value) can
          # never change a built Reply afterwards, and a built Reply
          # always serializes.
          @envelope = Boundary.isolate_json(envelope)
          freeze
        end

        def json
          Envelope.reply_json(@envelope)
        end

        def error?
          @envelope.key?("error")
        end
      end

      # Nothing is written for this frame: a notification (known or
      # unknown method) or an inbound response-shaped frame (well-formed
      # or malformed). reason is a local diagnostic string.
      class Silence
        attr_reader :reason

        def initialize(reason:)
          @reason = reason
          freeze
        end
      end

      # Internal: a value outside the exact-class JSON domain (subclass,
      # non-finite number, non-encodable string, arbitrary object) met
      # while isolating a tree. Mapped to the sanitized internal channel
      # by the caller, never serialized.
      class NonJsonValue < StandardError; end

      # Raised by the default Handler#invoke. It is a StandardError on
      # purpose: an unimplemented handler must be caught by the same
      # D-7 in-band rescue as any other handler failure and never escape
      # Boundary.handle_value as an uncaught exception
      # (NotImplementedError is a ScriptError, not a StandardError).
      class HandlerContractError < StandardError; end

      # The caller-supplied tool invocation contract. M2 or a test
      # fixture subclasses this and implements #invoke(name, arguments):
      # return a CallToolResult-shaped Hash (or a Payload::CallToolResult)
      # or raise StandardError to signal a tool execution failure (D-7,
      # mapped to the in-band isError result by the boundary).
      class Handler
        def invoke(_name, _arguments)
          raise HandlerContractError, "Handler#invoke must be implemented"
        end
      end

      # A frozen, pre-validated view of what a server offers: its
      # identity (server_info/instructions), the tools it advertises and
      # the handler that executes tools/call. Constructed once by the
      # caller (M2 or a test fixture); the boundary never mutates it.
      #
      # Construction validates eagerly and fails loudly with
      # ArgumentError — a misconfigured surface never starts serving:
      # server_info/instructions must form a valid InitializeResult,
      # every tool must pass M1-G Tool validation (including the M1-E
      # inputSchema/outputSchema declaration gate), tool names must be
      # unique within the surface, and handler must be a Handler.
      class Surface
        attr_reader :server_info, :instructions, :tools, :handler, :logging

        def initialize(server_info:, tools:, handler:, instructions: nil,
                       logging: false, page_size: 256)
          unless handler_contract?(handler)
            raise ArgumentError, "handler must be a Boundary::Handler"
          end
          logging_class = Boundary.exact_class(logging)
          unless ::TrueClass.equal?(logging_class) || ::FalseClass.equal?(logging_class)
            raise ArgumentError, "logging must be true or false"
          end
          ListPagination.validate_page_size!(page_size)

          info_result =
            begin
              Payload.build_initialize_result(
                server_info: server_info, instructions: instructions,
                logging: logging
              )
            rescue StandardError
              # A malformed Implementation object can raise inside to_h
              # before validation; construction must fail loud with
              # ArgumentError either way.
              raise ArgumentError, "server_info/instructions are not a valid InitializeResult"
            end
          unless Payload::InitializeResult.equal?(Boundary.exact_class(info_result))
            raise ArgumentError, "server_info/instructions are not a valid InitializeResult"
          end

          list = build_tools(tools)
          @server_info = info_result.server_info
          @instructions = info_result.instructions
          @tools = list
          @handler = handler
          @logging = logging
          @page_size = page_size
          @fingerprint = ListPagination.registry_fingerprint(list)
          freeze
        end

        # Internal pagination seam used by Boundary.handle_tools_list.
        # Returns the validated ListToolsResult page for cursor (nil for
        # first page); raises ListPagination::InvalidCursor for any
        # invalid/forged/foreign cursor and ListPagination::LimitExceeded
        # if the page result would exceed the list byte bound.
        def list_page(cursor)
          ListPagination.build_list_result(
            metadata: @tools,
            cursor: cursor,
            page_size: @page_size,
            fingerprint: @fingerprint
          )
        end

        # Linear name scan over the frozen tool list; returns the
        # validated ToolMetadata or nil. A production registry with
        # indexing/uniqueness state is M2's.
        def tool_named(name)
          i = 0
          while i < @tools.length
            tool = @tools[i]
            return tool if tool.name == name

            i += 1
          end
          nil
        end

        def tool_names
          out = []
          i = 0
          while i < @tools.length
            out << @tools[i].name
            i += 1
          end
          out.freeze
        end

        private

        # Handler contract check without dispatching on the candidate or
        # its class: Kernel#is_a? is bound to the candidate value and
        # compared against the literal Handler class, so an object
        # overriding is_a?/kind_of?/class, or a class overriding
        # ancestors/==, cannot pass the fail-loud construction gate.
        # BasicObject descendants and unrelated objects are rejected.
        def handler_contract?(handler)
          ::Kernel.instance_method(:is_a?).bind(handler).call(Handler)
        rescue TypeError
          false
        end

        def build_tools(tools)
          unless Array.equal?(Boundary.exact_class(tools))
            raise ArgumentError, "tools must be an Array of Tool declarations"
          end

          # Read the caller's Array through bound Array#each into a
          # module-owned list first: singleton length/[]/each overrides
          # on the caller's Array can then neither hide nor substitute
          # the elements that get validated.
          items = []
          ::Array.instance_method(:each).bind(tools).call do |item|
            items << item
          end

          out = []
          i = 0
          while i < items.length
            outcome = Payload.validate_tool(items[i])
            unless Payload::ToolMetadata.equal?(Boundary.exact_class(outcome))
              raise ArgumentError, "tool at index #{i} is not a valid Tool declaration"
            end
            # Re-validate a deep-frozen module-owned copy: M1-G shallow-
            # copies tool `_meta`, so without this a caller mutating a
            # nested `_meta` value after Surface.new would change later
            # tools/list replies.
            isolated = nil
            begin
              isolated = Payload.validate_tool(Boundary.isolate_json(outcome.to_h))
            rescue StandardError
              raise ArgumentError, "tool at index #{i} is not a valid Tool declaration"
            end
            unless Payload::ToolMetadata.equal?(Boundary.exact_class(isolated))
              raise ArgumentError, "tool at index #{i} is not a valid Tool declaration"
            end
            j = 0
            while j < out.length
              if out[j].name == isolated.name
                raise ArgumentError, "duplicate tool name #{isolated.name}"
              end

              j += 1
            end
            out << isolated
            i += 1
          end
          out.freeze
        end
      end

      # Handle one wire text frame. Decoding and classification are the
      # envelope layer's (Envelope.process); a codec failure is -32700.
      def self.handle_text(text, surface)
        handle_classified(Envelope.process(text), surface)
      end

      # Handle one already-decoded JSON value (same pipeline minus
      # decoding; non-object values are -32600).
      def self.handle_value(value, surface)
        handle_classified(Envelope.classify(value), surface)
      end

      # --- Pipeline ---------------------------------------------------

      # Public classified-frame seam (issue #51): one Envelope outcome in
      # (the result of Envelope.process / Envelope.classify), one boundary
      # outcome out, without re-running decoding or classification. M2
      # session routing uses this after handling Invalid / InboundResponse /
      # Notification itself and before request admission. Routing is the
      # same single implementation used by handle_text/handle_value; a
      # value that is not an Envelope outcome fails closed as sanitized
      # -32603 with no id member.
      def self.handle_classified(classified, surface)
        handle_classified_with_execution(classified, surface, nil)
      end

      # Internal server composition seam (issue #118): handle one
      # classified outcome with an optional cooperative execution
      # governor (the per-request HandlerContext). The governor marks
      # validated handler-execution entry and supplies the cooperative
      # pre-invocation deadline query; it never affects pre-handler
      # params/tool-lookup/schema-validation error channels. Direct
      # public handle_classified calls pass nil and remain stateless.
      def self.handle_classified_with_execution(classified, surface, execution)
        klass = exact_class(classified)
        if Envelope::Invalid.equal?(klass)
          error_reply(classified.code, classified.id)
        elsif Envelope::InboundResponse.equal?(klass)
          Silence.new(reason: SILENCE_INBOUND_RESPONSE)
        elsif Envelope::Notification.equal?(klass)
          handle_notification(classified)
        elsif Envelope::Request.equal?(klass)
          handle_request(classified, surface, execution)
        else
          # Unreachable for Envelope outcomes; fail closed without
          # trusting the object.
          error_reply(Envelope::INTERNAL_ERROR, nil)
        end
      end

      # A well-formed notification is never answered (pc-sil-notify),
      # whatever its method or payload: known notification methods have
      # their params validated (shape only, no state) but a failure has
      # no reply channel and is dropped; a notification naming a request
      # method is not dispatched (D-3); unknown methods are ignored.
      # Fail closed: an unexpected StandardError in the validation path
      # must still yield Silence, never escape to the transport as an
      # answered notification.
      def self.handle_notification(notification)
        begin
          contract = Payload.contract_for(notification.method_name)
          if Payload::MethodContract.equal?(exact_class(contract)) &&
             !contract.request?
            name = contract.method_name
            if name == "notifications/initialized"
              Payload.validate_initialized_params(notification.params)
            elsif name == "notifications/cancelled"
              Payload.validate_cancelled_params(notification.params)
            end
          end
        rescue StandardError
          nil
        end
        Silence.new(reason: SILENCE_NOTIFICATION)
      end

      # A request is always answered. Any unexpected StandardError while
      # handling it — including a result that cannot be encoded — is a
      # sanitized -32603 (pc-err-internal, D-8); the boundary keeps
      # serving subsequent frames.
      def self.handle_request(request, surface, execution)
        begin
          dispatch_request(request, surface, execution)
        rescue StandardError
          error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
      end

      def self.dispatch_request(request, surface, execution)
        if reply_id(request.id).nil?
          # An id that cannot be a wire JSON string (e.g. an ASCII-8BIT
          # String passed through handle_value) can never be echoed;
          # answer -32600 without an id member instead of raising while
          # building the reply (D-1).
          return error_reply(Envelope::INVALID_REQUEST, nil)
        end
        contract = Payload.contract_for(request.method_name)
        unless Payload::MethodContract.equal?(exact_class(contract))
          return error_reply(Envelope::METHOD_NOT_FOUND, request.id)
        end
        unless contract.request?
          # D-4: a notification-only method carrying an id is framed as
          # a request and has no request handler -> -32601.
          return error_reply(Envelope::METHOD_NOT_FOUND, request.id)
        end

        name = contract.method_name
        if name == "initialize"
          handle_initialize(request, surface)
        elsif name == "ping"
          handle_ping(request)
        elsif name == "tools/list"
          handle_tools_list(request, surface)
        elsif name == "tools/call"
          handle_tools_call(request, surface, execution)
        elsif name == "logging/setLevel"
          handle_logging_set_level(request, surface)
        else
          error_reply(Envelope::METHOD_NOT_FOUND, request.id)
        end
      end

      def self.handle_initialize(request, surface)
        outcome = Payload.validate_initialize_params(request.params)
        unless Payload::InitializeParams.equal?(exact_class(outcome))
          return params_error(request.id, outcome)
        end
        result = Payload.build_initialize_result(
          server_info: surface.server_info, instructions: surface.instructions,
          logging: surface.logging
        )
        unless Payload::InitializeResult.equal?(exact_class(result))
          return error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
        result_reply(request.id, result.to_h)
      end

      def self.handle_ping(request)
        outcome = Payload.validate_ping_params(request.params)
        unless Payload::PingParams.equal?(exact_class(outcome))
          return params_error(request.id, outcome)
        end
        result = Payload.build_empty_result
        unless Payload::EmptyResult.equal?(exact_class(result))
          return error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
        result_reply(request.id, result.to_h)
      end

      def self.handle_tools_list(request, surface)
        outcome = Payload.validate_list_tools_params(request.params)
        unless Payload::ListToolsParams.equal?(exact_class(outcome))
          return params_error(request.id, outcome)
        end
        result = nil
        begin
          result = surface.list_page(outcome.cursor)
        rescue ListPagination::InvalidCursor
          return error_reply(Envelope::INVALID_PARAMS, request.id)
        rescue ListPagination::LimitExceeded
          return error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
        unless Payload::ListToolsResult.equal?(exact_class(result))
          return error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
        result_reply(request.id, result.to_h)
      end

      # Stateless single-frame handling for logging/setLevel when the
      # surface opts into logging capability advertisement. Disabled
      # surfaces answer the known contract method as unknown (-32601).
      # Per-connection level state is owned by Session::Lifecycle in the
      # server composition, not by this pure boundary.
      def self.handle_logging_set_level(request, surface)
        unless surface.logging
          return error_reply(Envelope::METHOD_NOT_FOUND, request.id)
        end
        outcome = Payload.validate_set_level_params(request.params)
        unless Payload::SetLevelParams.equal?(exact_class(outcome))
          return params_error(request.id, outcome)
        end
        result = Payload.build_empty_result
        unless Payload::EmptyResult.equal?(exact_class(result))
          return error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
        result_reply(request.id, result.to_h)
      end

      def self.handle_tools_call(request, surface, execution)
        outcome = Payload.validate_call_tool_params(request.params)
        unless Payload::CallToolParams.equal?(exact_class(outcome))
          return params_error(request.id, outcome)
        end
        params = outcome
        unless params.task.nil?
          # P-9: task-augmented execution is outside the M1/M2 surface;
          # a SUBSET boundary rejects explicitly, never silently drops
          # the task request. The handler is not invoked.
          return error_reply(Envelope::INVALID_PARAMS, request.id)
        end
        tool = surface.tool_named(params.name)
        if tool.nil?
          # pc-call-unknown: unregistered or empty tool name is a
          # protocol error, distinct from argument validation and
          # handler execution.
          return error_reply(Envelope::INVALID_PARAMS, request.id)
        end

        arguments = params.invocation_arguments
        check = Schema::Validator.validate_tool(tool.input_schema, arguments)
        check_klass = exact_class(check)
        if Schema::Validator::Valid.equal?(check_klass)
          # Only after params validation, tool lookup and schema
          # validation succeed does the cooperative deadline gate apply
          # (INV-EXEC-04): if a configured deadline is already exceeded
          # when a validated handler invocation would start, the handler
          # is not invoked and the fixed deadline outcome is committed.
          # Pre-handler error channels above are never replaced.
          unless execution.nil?
            execution.mark_handler_execution!
            if execution.deadline_exceeded?
              return deadline_reply(request.id)
            end
          end
          # The handler receives a deeply frozen module-owned copy of the
          # admitted argument tree (see isolate_json): no in-place
          # mutation, top-level or nested, can reach the caller's frame.
          invoke_tool(request.id, surface, tool, isolate_json(arguments))
        elsif Schema::Validator::Invalid.equal?(check_klass)
          # pc-call-schema-invalid (D-11): in-band tool error, the
          # handler is never invoked.
          tool_error_reply(request.id, argument_error_text(tool.name, check.errors))
        else
          # BudgetExceeded or InvalidDefinition: fail closed, sanitized.
          error_reply(Envelope::INTERNAL_ERROR, request.id)
        end
      end

      def self.invoke_tool(id, surface, tool, arguments)
        raw =
          begin
            surface.handler.invoke(tool.name, arguments)
          rescue StandardError
            # pc-call-handler-error (D-7): tool-origin failure is
            # in-band with a fixed sanitized text.
            return tool_error_reply(id, HANDLER_ERROR_TEXT)
          end

        candidate = raw
        if Payload::CallToolResult.equal?(exact_class(raw))
          candidate = raw.to_h
        end
        outcome = Payload.validate_call_tool_result(candidate)
        unless Payload::CallToolResult.equal?(exact_class(outcome))
          # pc-call-bad-result (D-8): invalid or unsupported handler
          # result -> -32603, never serialized.
          return error_reply(Envelope::INTERNAL_ERROR, id)
        end

        if !tool.output_schema.nil? && outcome.is_error != true
          structured = outcome.structured_content
          if structured.nil?
            return error_reply(Envelope::INTERNAL_ERROR, id)
          end
          output_check = Schema::Validator.validate_tool(tool.output_schema, structured)
          unless Schema::Validator::Valid.equal?(exact_class(output_check))
            return error_reply(Envelope::INTERNAL_ERROR, id)
          end
        end

        # The result tree must be exact-class JSON before it becomes a
        # frozen reply: a nested Hash/Array/String subclass or other
        # non-JSON value that passed the shape validator is an invalid
        # handler result (-32603, never serialized, D-8).
        isolated =
          begin
            isolate_json(outcome.to_h)
          rescue StandardError
            return error_reply(Envelope::INTERNAL_ERROR, id)
          end
        result_reply(id, isolated)
      end

      def self.argument_error_text(tool_name, errors)
        first = errors[0]
        keyword = first.keyword.nil? ? "json-domain" : first.keyword
        ARGUMENT_ERROR_PREFIX + tool_name + ": " + first.instance_path + " (" + keyword + ")"
      end

      # Depth bound for isolate_json. 256 matches M1-E's
      # Definition::MAX_JSON_DEPTH: a legitimately 64-level schema nests
      # JSON containers ~129 deep, so the codec's wire bound (100) must
      # not be used here; the codec still rejects an over-wire result at
      # reply time. Cycles are rejected by identity regardless of depth.
      MAX_ISOLATE_DEPTH = 256

      # Deep-frozen module-owned copy of a JSON tree (handler arguments,
      # handler results, Surface tool declarations and every Reply
      # envelope). Values outside the exact-class JSON domain are
      # rejected with NonJsonValue, and cycles / nesting beyond
      # MAX_ISOLATE_DEPTH raise NonJsonValue instead of recursing without
      # bound (a SystemStackError is not a StandardError and would escape
      # the fail-closed paths). A Hash whose iterated keys collapse to
      # fewer distinct strings in a plain Hash (a compare_by_identity
      # input can carry them) is rejected as NonJsonValue — a decoded
      # JSON object can never carry it (M1-E copy_json_value parity).
      # Hash keys and String values are fresh frozen copies;
      # numbers/booleans/nil are immutable and passed through. A handler
      # mutating any level in place raises
      # FrozenError and leaves the caller's decoded frame untouched; a
      # handler retaining its result Hash cannot mutate a built Reply
      # afterwards.
      def self.isolate_json(value, ancestors = nil, depth = 0)
        if ancestors.nil?
          ancestors = []
        end
        klass = exact_class(value)
        if ::Hash.equal?(klass)
          guard_container(value, ancestors, depth)
          ancestors.push(value)
          out = Hash.new
          pairs = 0
          ::Hash.instance_method(:each).bind(value).call do |key, element|
            pairs += 1
            unless ::String.equal?(exact_class(key)) && encodable_string?(key)
              raise NonJsonValue, "object key is not an encodable String"
            end
            out[String.new(key).freeze] = isolate_json(element, ancestors, depth + 1)
          end
          # A compare_by_identity input can carry string-equal-but-
          # distinct keys that collapse in an ordinary hash — a decoded
          # JSON object never contains them, so a shrinking copy means
          # the input was outside the JSON domain (same admission rule
          # as M1-E's copy_json_value).
          if out.size != pairs
            raise NonJsonValue, "object keys must be distinct strings"
          end
          ancestors.pop
          out.freeze
        elsif ::Array.equal?(klass)
          guard_container(value, ancestors, depth)
          ancestors.push(value)
          out = []
          ::Array.instance_method(:each).bind(value).call do |element|
            out << isolate_json(element, ancestors, depth + 1)
          end
          ancestors.pop
          out.freeze
        elsif ::String.equal?(klass)
          unless encodable_string?(value)
            raise NonJsonValue, "string is not encodable JSON content"
          end
          String.new(value).freeze
        elsif ::Integer.equal?(klass)
          value
        elsif ::Float.equal?(klass)
          unless ::Float.instance_method(:finite?).bind(value).call
            raise NonJsonValue, "non-finite number is not a JSON value"
          end
          value
        elsif ::TrueClass.equal?(klass) || ::FalseClass.equal?(klass) || ::NilClass.equal?(klass)
          value
        else
          # Subclasses and arbitrary objects are outside the exact-class
          # JSON domain: never passed through into a frozen reply.
          raise NonJsonValue, "value is not an exact-class JSON value"
        end
      end

      # Fixed sanitized in-band deadline outcome (issue #118): exact ID,
      # isError true, content [{"type":"text","text":DEADLINE_ERROR_TEXT}],
      # no structuredContent, no _meta, no data. Internal seam used both
      # for pre-invocation expiry inside the boundary and for terminal
      # commit deadline replacement by Server composition.
      def self.deadline_reply(id)
        tool_error_reply(id, DEADLINE_ERROR_TEXT)
      end

      def self.tool_error_reply(id, text)
        block = Payload::TextContent.new(text: text)
        result = Payload.build_call_tool_result(content: [block], is_error: true)
        unless Payload::CallToolResult.equal?(exact_class(result))
          return error_reply(Envelope::INTERNAL_ERROR, id)
        end
        result_reply(id, result.to_h)
      end

      def self.params_error(id, outcome)
        klass = exact_class(outcome)
        if Payload::InvalidParams.equal?(klass) || Payload::Unsupported.equal?(klass)
          error_reply(Envelope::INVALID_PARAMS, id)
        else
          error_reply(Envelope::INTERNAL_ERROR, id)
        end
      end

      def self.result_reply(id, result)
        rid = reply_id(id)
        return error_reply(Envelope::INTERNAL_ERROR, nil) if rid.nil?

        begin
          Reply.new(envelope: Envelope.result_envelope(rid, result))
        rescue StandardError
          # A result that cannot be encoded (over the codec bounds) is
          # never serialized partially (D-8).
          error_reply(Envelope::INTERNAL_ERROR, id)
        end
      end

      def self.error_reply(code, id)
        Reply.new(envelope: Envelope.error_envelope(code, id: reply_id(id)))
      end

      # The id an error/result reply may echo: an Integer, or a String
      # that can actually be encoded as wire JSON (UTF-8/US-ASCII, valid
      # encoding). Anything else — including an ASCII-8BIT String that
      # Envelope's type-only id check admitted through handle_value —
      # is treated as unreadable and the id member is omitted (D-1).
      def self.reply_id(id)
        klass = exact_class(id)
        if ::Integer.equal?(klass)
          id
        elsif ::String.equal?(klass) && encodable_string?(id)
          # A module-owned plain String copy: a caller String carrying
          # singleton methods (encoding/is_a?/...) can never reach the
          # Envelope builders or the codec.
          String.new(id).freeze
        else
          nil
        end
      end

      # Cycle and depth guard for isolate_json containers: re-encountering
      # a container on its own path is a cycle, and nesting beyond
      # MAX_ISOLATE_DEPTH is rejected — both raise NonJsonValue so the
      # caller's sanitized failure channel handles them (never an
      # unbounded recursion / SystemStackError).
      def self.guard_container(value, ancestors, depth)
        # Bound Object#equal? on the ancestor: a plain Hash/Array with a
        # singleton equal? override cannot spoof cycle detection (same
        # pattern as Schema::Validator.enter_container).
        if ancestors.any? { |open| ::Object.instance_method(:equal?).bind(open).call(value) }
          raise NonJsonValue, "cyclic structure is not a JSON value"
        end
        if depth >= MAX_ISOLATE_DEPTH
          raise NonJsonValue, "value nests deeper than #{MAX_ISOLATE_DEPTH}"
        end
      end

      def self.encodable_string?(string)
        tag = ::String.instance_method(:encoding).bind(string).call
        (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
          ::String.instance_method(:valid_encoding?).bind(string).call
      end

      # Exact class via Kernel#class bound to the value; nil for
      # BasicObject descendants (fails every domain check without
      # dispatching anything on the input).
      def self.exact_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end

      private_class_method :handle_notification,
                           :handle_request, :dispatch_request,
                           :handle_initialize, :handle_ping,
                           :handle_tools_list, :handle_tools_call,
                           :handle_logging_set_level,
                           :invoke_tool, :argument_error_text,
                           :tool_error_reply, :params_error, :result_reply,
                           :error_reply, :reply_id, :guard_container,
                           :encodable_string?
    end
  end
end
