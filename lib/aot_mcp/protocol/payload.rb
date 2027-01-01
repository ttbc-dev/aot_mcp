# frozen_string_literal: true

require_relative "../schema/definition"
require_relative "json_codec"

module AotMCP
  module Protocol
    # MCP 2025-11-25 method payload and result contracts (M1-G, issue
    # #29). Transport-independent validators and builders over decoded
    # JSON values for the initial server method surface pinned by
    # docs/protocol-core.md §6/§7:
    #
    #   initialize, notifications/initialized, ping, tools/list,
    #   tools/call, notifications/cancelled, Tool metadata, and
    #   CallToolResult.
    #
    # This module is shape validation only. It carries no lifecycle
    # state (initialize-once, version negotiation, ping serving),
    # no registry or dispatch, no cursor state, no handler invocation,
    # and no JSON Schema instance evaluation — M1-F evaluates argument
    # and structuredContent instances against accepted declarations;
    # M1-H/M2 compose these outcomes into protocol replies.
    #
    # Outcomes are tagged classes, never booleans or hashes:
    #
    #   InvalidParams      — malformed inbound wire payload -> M1-H maps
    #                        to -32602 (invalid params).
    #   UnsupportedMethod  — method has no payload contract in the M1
    #                        surface -> M1-H maps to -32601 (method not
    #                        found).
    #   InvalidResult      — malformed outbound server/handler output
    #                        (InitializeResult, tools/list result, Tool
    #                        metadata, CallToolResult) -> M1-H maps to
    #                        -32603 and never serializes the value
    #                        (D-8).
    #   Unsupported        — valid JSON outside the supported subset:
    #                        unsupported server capability, unsupported
    #                        content block variant, or unsupported tool
    #                        feature advertisement. Never silently
    #                        accepted or dropped.
    #   UnsupportedMethod / MethodContract — contract lookup only; no
    #                        dispatch.
    #
    # Schema-invalid arguments are NOT a payload-shape failure: a
    # well-formed tools/call returns CallToolParams with the arguments
    # object intact, and M1-H evaluates it with M1-F and maps an
    # instance failure to the in-band isError result (D-7/D-11).
    #
    # Extension policy (docs/protocol-core.md §1 pc-cls-extension and
    # §9): request params and result objects tolerate unknown members
    # (the pinned Request/Result schemas are open; client capabilities
    # are explicitly "not a closed set"). Known members are always
    # type-checked. Closed advertisement objects — Tool, ToolAnnotations,
    # content Annotations, and content blocks — reject unknown members
    # explicitly as Unsupported rather than ignoring them. `_meta` is
    # the permitted extension point: String keys, values passed through
    # uninterpreted (pc-params-meta), with the one declared member
    # `progressToken` (string or integer, D-14) type-checked in request
    # params.
    #
    # Domain admission mirrors M1-E: only exact-class JSON values are
    # accepted (Hash/Array/String/Integer/Float/true/false/nil), and
    # every probe on raw input goes through bound base-class methods so
    # a subclass or spoofed `==`/`is_a?`/`instance_of?`/`equal?` cannot
    # fabricate acceptance. Arbitrary JSON-valued members (`arguments`,
    # `structuredContent`, `_meta` values) are passed through with
    # String keys checked at the top level; the M1-C codec owns the
    # wire JSON domain/bounds and M1-F owns argument instance checks.
    #
    # Deterministic paths are dotted member paths from "$" (array
    # elements as `[i]`); like M1-E they are diagnostics, not equality
    # keys — member names containing "." are joined verbatim.
    module Payload
      PROTOCOL_VERSION = "2025-11-25"
      MAX_TOOL_NAME_LENGTH = 128
      LOGGING_LEVELS = %w[debug info notice warning error critical alert emergency].freeze
      DEFAULT_LOGGING_LEVEL = "info"

      TOOL_MEMBERS = %w[
        name title description inputSchema outputSchema annotations icons
        _meta execution
      ].freeze
      TOOL_ANNOTATION_MEMBERS = %w[
        title readOnlyHint destructiveHint idempotentHint openWorldHint
      ].freeze
      ANNOTATION_MEMBERS = %w[audience priority lastModified].freeze
      TEXT_CONTENT_MEMBERS = %w[type text annotations _meta].freeze
      EXECUTION_MEMBERS = %w[taskSupport].freeze
      UNSUPPORTED_CONTENT_TYPES = %w[image audio resource_link resource].freeze
      SET_LEVEL_MEMBERS = %w[level _meta].freeze
      LOGGING_MESSAGE_MEMBERS = %w[level logger data _meta].freeze
      # Reserve the enclosing notifications/message envelope (root object,
      # params object, level/logger values) so validated data always fits
      # the complete envelope's codec depth/value limits: 98 nested data
      # containers and 999,994 data values (1,000,000 - 6 envelope values).
      LOGGING_DATA_DEPTH_LIMIT = JSONCodec::MAX_DEPTH - 2
      LOGGING_DATA_VALUE_LIMIT = JSONCodec::MAX_VALUE_COUNT - 6

      # --- Outcomes ---------------------------------------------------

      # Contract lookup result: a method with a payload contract in the
      # M1 surface. kind is :request or :notification. Carries no
      # handler; dispatch is M1-H/M2.
      class MethodContract
        attr_reader :method_name, :kind

        def initialize(method_name:, kind:)
          @method_name = method_name
          @kind = kind
          freeze
        end

        def request?
          @kind == :request
        end

        def notification?
          @kind == :notification
        end
      end

      # A method name with no payload contract in the M1 surface. M1-H
      # maps this to -32601 (method not found); it is deliberately
      # distinct from InvalidParams (-32602). method_name is a frozen
      # String copy, or nil when the input was not a valid string.
      class UnsupportedMethod
        attr_reader :method_name

        def initialize(method_name:)
          @method_name = method_name
          freeze
        end
      end

      # Malformed inbound wire payload -> -32602 (invalid params).
      class InvalidParams
        attr_reader :path, :reason

        def initialize(path:, reason:)
          @path = path
          @reason = reason
          freeze
        end
      end

      # Malformed outbound server/handler output -> -32603; never
      # serialized (D-8).
      class InvalidResult
        attr_reader :path, :reason

        def initialize(path:, reason:)
          @path = path
          @reason = reason
          freeze
        end
      end

      # Valid JSON outside the supported subset — explicit rejection,
      # never silent acceptance (pc-sch-unsupported precedent).
      class Unsupported
        attr_reader :path, :reason

        def initialize(path:, reason:)
          @path = path
          @reason = reason
          freeze
        end
      end

      # Internal failure carrier for check helpers; public validators
      # map it to InvalidParams or InvalidResult. Not part of the
      # consumer API.
      class Problem
        attr_reader :path, :reason

        def initialize(path, reason)
          @path = path
          @reason = reason
          freeze
        end
      end
      private_constant :Problem, :SET_LEVEL_MEMBERS,
                       :LOGGING_MESSAGE_MEMBERS,
                       :LOGGING_DATA_DEPTH_LIMIT,
                       :LOGGING_DATA_VALUE_LIMIT

      # --- Validated payload objects ---------------------------------

      # An Icon (BaseMetadata/Icons/Tool/Implementation member). src is
      # required; URI format/scheme is an annotation and is not
      # validated here (no URI parsing or network resolution).
      class Icon
        attr_reader :src, :mime_type, :sizes, :theme

        def initialize(src:, mime_type:, sizes:, theme:)
          @src = src
          @mime_type = mime_type
          @sizes = sizes
          @theme = theme
          freeze
        end

        def to_h
          out = Hash.new
          out["src"] = @src
          out["mimeType"] = @mime_type unless @mime_type.nil?
          out["sizes"] = @sizes.map { |s| s } unless @sizes.nil?
          out["theme"] = @theme unless @theme.nil?
          out
        end
      end

      # An Implementation (clientInfo/serverInfo): name and version
      # required, optional title/description/websiteUrl/icons.
      class Implementation
        attr_reader :name, :version, :title, :description, :website_url,
                    :icons

        def initialize(name:, version:, title: nil, description: nil,
                       website_url: nil, icons: nil)
          @name = name
          @version = version
          @title = title
          @description = description
          @website_url = website_url
          @icons = icons
          freeze
        end

        def to_h
          out = Hash.new
          out["name"] = @name
          out["version"] = @version
          out["title"] = @title unless @title.nil?
          out["description"] = @description unless @description.nil?
          out["websiteUrl"] = @website_url unless @website_url.nil?
          out["icons"] = @icons.map { |icon| icon.to_h } unless @icons.nil?
          out
        end
      end

      # Content Annotations (TextContent.annotations). audience entries
      # are "user"/"assistant"; priority is 0..1.
      class Annotations
        attr_reader :audience, :priority, :last_modified

        def initialize(audience:, priority:, last_modified:)
          @audience = audience
          @priority = priority
          @last_modified = last_modified
          freeze
        end

        def to_h
          out = Hash.new
          out["audience"] = @audience.map { |r| r } unless @audience.nil?
          out["priority"] = @priority unless @priority.nil?
          out["lastModified"] = @last_modified unless @last_modified.nil?
          out
        end
      end

      # ToolAnnotations hints (Tool.annotations). Booleans stay
      # explicit — false is emitted, absent stays absent.
      class ToolAnnotations
        attr_reader :title, :read_only_hint, :destructive_hint,
                    :idempotent_hint, :open_world_hint

        def initialize(title: nil, read_only_hint: nil,
                       destructive_hint: nil, idempotent_hint: nil,
                       open_world_hint: nil)
          @title = title
          @read_only_hint = read_only_hint
          @destructive_hint = destructive_hint
          @idempotent_hint = idempotent_hint
          @open_world_hint = open_world_hint
          freeze
        end

        def to_h
          out = Hash.new
          out["title"] = @title unless @title.nil?
          out["readOnlyHint"] = @read_only_hint unless @read_only_hint.nil?
          out["destructiveHint"] = @destructive_hint unless @destructive_hint.nil?
          out["idempotentHint"] = @idempotent_hint unless @idempotent_hint.nil?
          out["openWorldHint"] = @open_world_hint unless @open_world_hint.nil?
          out
        end
      end

      # A supported text content block (the only CallToolResult content
      # variant this library supports).
      class TextContent
        attr_reader :text, :annotations, :meta

        def initialize(text:, annotations: nil, meta: nil)
          @text = text
          @annotations = annotations
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["type"] = "text"
          out["text"] = @text
          out["annotations"] = @annotations.to_h unless @annotations.nil?
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated initialize request params. capabilities is a frozen
      # top-level copy preserving unknown extension capabilities for
      # M2; nested structure is read-only shared.
      class InitializeParams
        attr_reader :protocol_version, :capabilities, :client_info, :meta

        def initialize(protocol_version:, capabilities:, client_info:,
                       meta:)
          @protocol_version = protocol_version
          @capabilities = capabilities
          @client_info = client_info
          @meta = meta
          freeze
        end
      end

      # Validated InitializeResult: protocolVersion is always the one
      # supported revision and capabilities exactly {"tools" => {}}.
      class InitializeResult
        attr_reader :protocol_version, :capabilities, :server_info,
                    :instructions, :meta

        def initialize(server_info:, instructions: nil, meta: nil,
                       logging: false)
          @protocol_version = PROTOCOL_VERSION
          caps = Hash.new
          caps["tools"] = Hash.new
          caps["logging"] = Hash.new if logging
          @capabilities = caps.freeze
          @logging = logging
          @server_info = server_info
          @instructions = instructions
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["protocolVersion"] = PROTOCOL_VERSION
          caps = Hash.new
          caps["tools"] = Hash.new
          caps["logging"] = Hash.new if @logging
          out["capabilities"] = caps
          out["serverInfo"] = @server_info.to_h
          out["instructions"] = @instructions unless @instructions.nil?
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated notifications/initialized params (params optional).
      class InitializedParams
        attr_reader :meta

        def initialize(meta: nil)
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated notifications/cancelled params (shape only; cancel
      # semantics are M2). requestId follows the M1 RequestId rule
      # (string or integer, never float/null).
      class CancelledParams
        attr_reader :request_id, :reason, :meta

        def initialize(request_id:, reason:, meta:)
          @request_id = request_id
          @reason = reason
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["requestId"] = @request_id unless @request_id.nil?
          out["reason"] = @reason unless @reason.nil?
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated logging/setLevel request params (v0.2.0-H, issue
      # #119). level is one of the exact RFC 5424 LOGGING_LEVELS strings;
      # _meta is an optional object. to_h emits the canonical member
      # order level, _meta.
      class SetLevelParams
        attr_reader :level, :meta

        def initialize(level:, meta: nil)
          @level = level
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["level"] = @level
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated notifications/message params (v0.2.0-H, issue #119).
      # level is an exact RFC 5424 LOGGING_LEVELS string, logger is an
      # optional String, data is a deeply frozen module-owned JSON value.
      # to_h emits canonical wire member order level, logger, data, _meta.
      class LoggingMessageParams
        attr_reader :level, :logger, :data, :meta

        def initialize(level:, data:, logger: nil, meta: nil)
          @level = level
          @logger = logger
          @data = data
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["level"] = @level
          out["logger"] = @logger unless @logger.nil?
          out["data"] = @data
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated notifications/progress params (v0.2.0 baseline,
      # issue #117). progressToken follows the D-14 string-or-integer
      # rule; progress and total are finite JSON numbers with total >=
      # progress when total is present; message is an optional String.
      # to_h emits canonical wire member order.
      class ProgressParams
        attr_reader :progress_token, :progress, :total, :message, :meta

        def initialize(progress_token:, progress:, total:, message:, meta:)
          @progress_token = progress_token
          @progress = progress
          @total = total
          @message = message
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["progressToken"] = @progress_token
          out["progress"] = @progress
          out["total"] = @total unless @total.nil?
          out["message"] = @message unless @message.nil?
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated ping request params (params optional).
      class PingParams
        attr_reader :meta

        def initialize(meta: nil)
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated EmptyResult (ping result). Unknown result members are
      # tolerated on input; to_h emits only the optional _meta.
      class EmptyResult
        attr_reader :meta

        def initialize(meta: nil)
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated tools/list params: optional cursor string, optional
      # _meta. Shape only — cursor state is M2.
      class ListToolsParams
        attr_reader :cursor, :meta

        def initialize(cursor: nil, meta: nil)
          @cursor = cursor
          @meta = meta
          freeze
        end
      end

      # Validated tools/list result: tools array required, optional
      # nextCursor string and _meta. The validator accepts the schema
      # member; pagination callers emit nextCursor only when a later
      # page exists.
      class ListToolsResult
        attr_reader :tools, :next_cursor, :meta

        def initialize(tools:, next_cursor: nil, meta: nil)
          @tools = tools
          @next_cursor = next_cursor
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["tools"] = @tools.map { |tool| tool.to_h }
          out["nextCursor"] = @next_cursor unless @next_cursor.nil?
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated Tool metadata. input_schema/output_schema are the
      # deep-frozen module-owned declarations accepted by M1-E;
      # execution is "forbidden" or nil (the only supported setting).
      class ToolMetadata
        attr_reader :name, :title, :description, :input_schema,
                    :output_schema, :annotations, :icons, :execution,
                    :meta

        def initialize(name:, title:, description:, input_schema:,
                       output_schema:, annotations:, icons:, execution:,
                       meta:)
          @name = name
          @title = title
          @description = description
          @input_schema = input_schema
          @output_schema = output_schema
          @annotations = annotations
          @icons = icons
          @execution = execution
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["name"] = @name
          out["title"] = @title unless @title.nil?
          out["description"] = @description unless @description.nil?
          out["inputSchema"] = @input_schema
          out["outputSchema"] = @output_schema unless @output_schema.nil?
          out["annotations"] = @annotations.to_h unless @annotations.nil?
          out["icons"] = @icons.map { |icon| icon.to_h } unless @icons.nil?
          unless @execution.nil?
            execution = Hash.new
            execution["taskSupport"] = @execution
            out["execution"] = execution
          end
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # Validated tools/call params. arguments_present? distinguishes
      # an absent arguments member from a present (validated object)
      # one; invocation_arguments normalizes only absent arguments to
      # {} at the invocation boundary.
      class CallToolParams
        attr_reader :name, :arguments, :meta, :task

        def initialize(name:, arguments:, arguments_present:, meta:, task:)
          @name = name
          @arguments = arguments
          @arguments_present = arguments_present
          @meta = meta
          @task = task
          freeze
        end

        def arguments_present?
          @arguments_present
        end

        # The arguments object a handler receives: the validated
        # arguments when present, or a fresh {} when omitted. Callers
        # must not normalize before this boundary.
        def invocation_arguments
          return @arguments if @arguments_present

          Hash.new
        end
      end

      # Validated CallToolResult: supported text content blocks,
      # optional structuredContent object, optional isError boolean.
      class CallToolResult
        attr_reader :content, :structured_content, :is_error, :meta

        def initialize(content:, structured_content: nil, is_error: nil,
                       meta: nil)
          @content = content
          @structured_content = structured_content
          @is_error = is_error
          @meta = meta
          freeze
        end

        def to_h
          out = Hash.new
          out["content"] = @content.map { |block| block.to_h }
          out["structuredContent"] = @structured_content unless @structured_content.nil?
          out["isError"] = @is_error unless @is_error.nil?
          out["_meta"] = @meta unless @meta.nil?
          out
        end
      end

      # --- Method contract lookup -------------------------------------

      # The M1 payload contract surface (docs/protocol-core.md §6).
      # Lookup only — no handler, no dispatch, no serving.
      def self.contract_for(method_name)
        unless string?(method_name)
          return UnsupportedMethod.new(method_name: nil)
        end

        kind = contract_kind(method_name)
        if kind.nil?
          UnsupportedMethod.new(method_name: frozen_string(method_name))
        else
          MethodContract.new(method_name: frozen_string(method_name),
                             kind: kind)
        end
      end

      def self.contract_kind(method_name)
        case method_name
        when "initialize" then :request
        when "ping" then :request
        when "tools/list" then :request
        when "tools/call" then :request
        when "logging/setLevel" then :request
        when "notifications/initialized" then :notification
        when "notifications/cancelled" then :notification
        else nil
        end
      end

      # --- initialize -------------------------------------------------

      # Validate initialize request params (pc-init-*, D-6): object
      # params, string protocolVersion, object capabilities, and
      # clientInfo{name,version}. Known client capability subfields are
      # type-checked; unknown capabilities/members are tolerated.
      def self.validate_initialize_params(value)
        p = object_problem(value, "$", "params")
        return params_failure(p) if p

        p = check_required_string(value, "protocolVersion", "$.protocolVersion")
        return params_failure(p) if p

        unless hash_key?(value, "capabilities")
          return params_failure(Problem.new("$.capabilities", "capabilities is required"))
        end
        p = check_client_capabilities(hash_get(value, "capabilities"), "$.capabilities")
        return params_failure(p) if p

        unless hash_key?(value, "clientInfo")
          return params_failure(Problem.new("$.clientInfo", "clientInfo is required"))
        end
        info = check_implementation(hash_get(value, "clientInfo"), "$.clientInfo")
        return params_failure(info) if info.is_a?(Problem)

        p = check_request_meta(value, "$")
        return params_failure(p) if p

        InitializeParams.new(
          protocol_version: frozen_string(hash_get(value, "protocolVersion")),
          capabilities: copy_object_shallow(hash_get(value, "capabilities")),
          client_info: info,
          meta: optional_frozen_meta(value)
        )
      end

      # Build an InitializeResult from server info/instructions/meta.
      # The pinned contract always answers protocolVersion 2025-11-25
      # (never echoes the request, D-12) and advertises exactly
      # {"tools" => {}} unless opt-in logging adds {"logging" => {}}
      # (no unsupported capabilities, D-9 / ADR 0012).
      def self.build_initialize_result(server_info: nil, instructions: nil,
                                       meta: nil, logging: false)
        unless true_or_false?(logging)
          return InvalidResult.new(path: "$.capabilities.logging",
                                   reason: "logging must be a boolean")
        end
        raw = Hash.new
        raw["protocolVersion"] = PROTOCOL_VERSION
        caps = Hash.new
        caps["tools"] = Hash.new
        caps["logging"] = Hash.new if logging
        raw["capabilities"] = caps
        unless server_info.nil?
          if implementation_object?(server_info)
            raw["serverInfo"] = server_info.to_h
          else
            raw["serverInfo"] = server_info
          end
        end
        raw["instructions"] = instructions unless instructions.nil?
        raw["_meta"] = meta unless meta.nil?
        validate_initialize_result(raw)
      end

      # Validate an InitializeResult: protocolVersion must be the one
      # supported revision (another string is Unsupported), capabilities
      # exactly {"tools" => {}} or {"tools" => {}, "logging" => {}}
      # (any other named capability or sub-member is Unsupported),
      # serverInfo an Implementation, optional instructions string.
      def self.validate_initialize_result(value)
        p = object_problem(value, "$", "result")
        return result_failure(p) if p

        unless hash_key?(value, "protocolVersion")
          return result_failure(Problem.new("$.protocolVersion", "protocolVersion is required"))
        end
        version = hash_get(value, "protocolVersion")
        p = string_problem(version, "$.protocolVersion", "protocolVersion")
        return result_failure(p) if p
        unless string_equals?(version, PROTOCOL_VERSION)
          return Unsupported.new(
            path: "$.protocolVersion",
            reason: "unsupported protocol version \"#{safe_text(version)}\""
          )
        end

        unless hash_key?(value, "capabilities")
          return result_failure(Problem.new("$.capabilities", "capabilities is required"))
        end
        caps = hash_get(value, "capabilities")
        p = object_problem(caps, "$.capabilities", "capabilities")
        return result_failure(p) if p
        cap_keys = hash_keys(caps)
        logging_capability = false
        i = 0
        while i < cap_keys.length
          key = cap_keys[i]
          if string_equals?(key, "logging")
            logging_capability = true
          elsif !string_equals?(key, "tools")
            return Unsupported.new(
              path: "$.capabilities.#{safe_text(key)}",
              reason: "server capability \"#{safe_text(key)}\" is outside the supported surface"
            )
          end
          i += 1
        end
        unless hash_key?(caps, "tools")
          return result_failure(Problem.new("$.capabilities.tools", "capabilities must advertise the tools capability"))
        end
        tools_cap = hash_get(caps, "tools")
        p = object_problem(tools_cap, "$.capabilities.tools", "tools capability")
        return result_failure(p) if p
        tool_cap_keys = hash_keys(tools_cap)
        if tool_cap_keys.length > 0
          key = tool_cap_keys[0]
          return Unsupported.new(
            path: "$.capabilities.tools.#{safe_text(key)}",
            reason: "tools capability member \"#{safe_text(key)}\" is outside the supported surface"
          )
        end
        if logging_capability
          logging_cap = hash_get(caps, "logging")
          p = object_problem(logging_cap, "$.capabilities.logging", "logging capability")
          return result_failure(p) if p
          logging_cap_keys = hash_keys(logging_cap)
          if logging_cap_keys.length > 0
            key = logging_cap_keys[0]
            return Unsupported.new(
              path: "$.capabilities.logging.#{safe_text(key)}",
              reason: "logging capability member \"#{safe_text(key)}\" is outside the supported surface"
            )
          end
        end

        unless hash_key?(value, "serverInfo")
          return result_failure(Problem.new("$.serverInfo", "serverInfo is required"))
        end
        info = check_implementation(hash_get(value, "serverInfo"), "$.serverInfo")
        return result_failure(info) if info.is_a?(Problem)

        p = check_optional_string(value, "instructions", "$.instructions")
        return result_failure(p) if p

        p = check_result_meta(value, "$")
        return result_failure(p) if p

        InitializeResult.new(
          server_info: info,
          instructions: optional_frozen_string(value, "instructions"),
          meta: optional_frozen_meta(value),
          logging: logging_capability
        )
      end

      # --- notifications/initialized, ping, cancelled -----------------

      # Validate notifications/initialized params (optional; _meta
      # object when present; unknown params members tolerated).
      def self.validate_initialized_params(value)
        return InitializedParams.new(meta: nil) if nil_value?(value)

        p = object_problem(value, "$", "params")
        return params_failure(p) if p
        p = check_result_meta(value, "$")
        return params_failure(p) if p

        InitializedParams.new(meta: optional_frozen_meta(value))
      end

      # Validate notifications/cancelled params (shape only). params is
      # required by CancelledNotification; requestId follows the M1
      # RequestId rule (string or integer); reason is a string.
      def self.validate_cancelled_params(value)
        p = object_problem(value, "$", "params")
        return params_failure(p) if p

        if hash_key?(value, "requestId")
          id = hash_get(value, "requestId")
          unless string?(id) || integer_value?(id)
            return params_failure(Problem.new("$.requestId",
                                              "requestId must be a string or integer"))
          end
        end
        p = check_optional_string(value, "reason", "$.reason")
        return params_failure(p) if p
        p = check_result_meta(value, "$")
        return params_failure(p) if p

        request_id = nil
        if hash_key?(value, "requestId")
          raw_id = hash_get(value, "requestId")
          request_id = string?(raw_id) ? frozen_string(raw_id) : raw_id
        end
        CancelledParams.new(
          request_id: request_id,
          reason: optional_frozen_string(value, "reason"),
          meta: optional_frozen_meta(value)
        )
      end

      # Validate notifications/progress params. progressToken is
      # required and must be an exact String or Integer (D-14); progress
      # is a required finite JSON number; optional total is a finite JSON
      # number >= progress; optional message is a String; optional _meta
      # is a JSON object. Unknown params members are tolerated, matching
      # the other notification payload validators.
      def self.validate_progress_params(value)
        p = object_problem(value, "$", "params")
        return params_failure(p) if p

        unless hash_key?(value, "progressToken")
          return params_failure(Problem.new("$.progressToken", "progressToken is required"))
        end
        token = hash_get(value, "progressToken")
        unless string?(token) || integer_value?(token)
          return params_failure(Problem.new("$.progressToken",
                                            "progressToken must be a string or integer"))
        end

        unless hash_key?(value, "progress")
          return params_failure(Problem.new("$.progress", "progress is required"))
        end
        progress = hash_get(value, "progress")
        p = number_problem(progress, "$.progress", "progress")
        return params_failure(p) if p

        total = nil
        if hash_key?(value, "total")
          raw_total = hash_get(value, "total")
          p = number_problem(raw_total, "$.total", "total")
          return params_failure(p) if p
          if raw_total < progress
            return params_failure(Problem.new("$.total",
                                              "total must be greater than or equal to progress"))
          end
          total = raw_total
        end

        p = check_optional_string(value, "message", "$.message")
        return params_failure(p) if p
        p = check_result_meta(value, "$")
        return params_failure(p) if p

        ProgressParams.new(
          progress_token: string?(token) ? frozen_string(token) : token,
          progress: progress,
          total: total,
          message: optional_frozen_string(value, "message"),
          meta: optional_frozen_meta(value)
        )
      end

      # Build notifications/progress params from named members. Returns
      # a validated frozen ProgressParams or InvalidResult; never
      # serializes or retains invalid data.
      def self.build_progress_params(progress_token:, progress:, total: nil,
                                      message: nil, meta: nil)
        raw = Hash.new
        raw["progressToken"] = progress_token unless progress_token.nil?
        raw["progress"] = progress unless progress.nil?
        raw["total"] = total unless total.nil?
        raw["message"] = message unless message.nil?
        raw["_meta"] = meta unless meta.nil?
        outcome = validate_progress_params(raw)
        if ProgressParams.equal?(domain_class(outcome))
          outcome
        elsif InvalidParams.equal?(domain_class(outcome))
          InvalidResult.new(path: outcome.path, reason: outcome.reason)
        else
          outcome
        end
      end

      # Validate logging/setLevel request params: closed object with
      # required exact String level in LOGGING_LEVELS and optional _meta
      # object; missing/non-string/unknown level or any other member is
      # InvalidParams (-32602).
      def self.validate_set_level_params(value)
        p = object_problem(value, "$", "params")
        return params_failure(p) if p

        unless hash_key?(value, "level")
          return params_failure(Problem.new("$.level", "level is required"))
        end
        raw_level = hash_get(value, "level")
        p = string_problem(raw_level, "$.level", "level")
        return params_failure(p) if p
        unless logging_level?(raw_level)
          return params_failure(Problem.new("$.level",
                                            "level must be one of the RFC 5424 logging levels"))
        end

        p = check_result_meta(value, "$")
        return params_failure(p) if p
        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless SET_LEVEL_MEMBERS.include?(key)
            return params_failure(Problem.new(
                                    "$.#{safe_text(key)}",
                                    "unsupported setLevel param \"#{safe_text(key)}\""
                                  ))
          end
          i += 1
        end

        SetLevelParams.new(
          level: frozen_string(raw_level),
          meta: optional_frozen_meta(value)
        )
      end

      # Validate notifications/message params: required level in
      # LOGGING_LEVELS, optional String logger, required exact-class JSON
      # data and optional object _meta within the shared codec depth/value
      # budget reserving the notification envelope (at most 98 nested
      # containers each and 999,994 combined data/meta values), and no
      # other members. data and _meta are stored as deeply frozen owned
      # copies.
      def self.validate_logging_message_params(value)
        p = object_problem(value, "$", "params")
        return params_failure(p) if p

        unless hash_key?(value, "level")
          return params_failure(Problem.new("$.level", "level is required"))
        end
        raw_level = hash_get(value, "level")
        p = string_problem(raw_level, "$.level", "level")
        return params_failure(p) if p
        unless logging_level?(raw_level)
          return params_failure(Problem.new("$.level",
                                            "level must be one of the RFC 5424 logging levels"))
        end

        p = check_optional_string(value, "logger", "$.logger")
        return params_failure(p) if p

        unless hash_key?(value, "data")
          return params_failure(Problem.new("$.data", "data is required"))
        end
        budget = [LOGGING_DATA_VALUE_LIMIT]
        copied = isolate_logging_value(hash_get(value, "data"), [], 0, budget, "$.data")
        if Problem.equal?(domain_class(copied))
          return params_failure(Problem.new(copied.path, copied.reason))
        end

        meta_copy = nil
        if hash_key?(value, "_meta")
          raw_meta = hash_get(value, "_meta")
          p = object_problem(raw_meta, "$._meta", "_meta")
          return params_failure(p) if p
          meta_copy = isolate_logging_value(raw_meta, [], 0, budget, "$._meta")
          if Problem.equal?(domain_class(meta_copy))
            return params_failure(Problem.new(meta_copy.path, meta_copy.reason))
          end
        end

        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless LOGGING_MESSAGE_MEMBERS.include?(key)
            return params_failure(Problem.new(
                                    "$.#{safe_text(key)}",
                                    "unsupported logging message param \"#{safe_text(key)}\""
                                  ))
          end
          i += 1
        end

        LoggingMessageParams.new(
          level: frozen_string(raw_level),
          logger: optional_frozen_string(value, "logger"),
          data: copied,
          meta: meta_copy
        )
      end

      # Build notifications/message params from named members. Returns a
      # validated frozen LoggingMessageParams with a deeply frozen owned
      # data copy or InvalidResult; never serializes or retains invalid
      # data.
      def self.build_logging_message_params(level:, data:, logger: nil,
                                             meta: nil)
        raw = Hash.new
        raw["level"] = level unless level.nil?
        raw["logger"] = logger unless logger.nil?
        raw["data"] = data
        raw["_meta"] = meta unless meta.nil?
        outcome = validate_logging_message_params(raw)
        klass = domain_class(outcome)
        if LoggingMessageParams.equal?(klass)
          outcome
        elsif InvalidParams.equal?(klass) || Unsupported.equal?(klass)
          InvalidResult.new(path: outcome.path, reason: outcome.reason)
        else
          outcome
        end
      end

      # Validate ping request params (optional; _meta object with typed
      # progressToken when present).
      def self.validate_ping_params(value)
        return PingParams.new(meta: nil) if nil_value?(value)

        p = object_problem(value, "$", "params")
        return params_failure(p) if p
        p = check_request_meta(value, "$")
        return params_failure(p) if p

        PingParams.new(meta: optional_frozen_meta(value))
      end

      # Build the ping EmptyResult ({} with optional _meta).
      def self.build_empty_result(meta: nil)
        raw = Hash.new
        raw["_meta"] = meta unless meta.nil?
        validate_empty_result(raw)
      end

      # Validate an EmptyResult (Result shape: object, optional _meta;
      # unknown result members tolerated).
      def self.validate_empty_result(value)
        p = object_problem(value, "$", "result")
        return result_failure(p) if p
        p = check_result_meta(value, "$")
        return result_failure(p) if p

        EmptyResult.new(meta: optional_frozen_meta(value))
      end

      # --- tools/list -------------------------------------------------

      # Validate tools/list params: optional cursor string and _meta.
      def self.validate_list_tools_params(value)
        return ListToolsParams.new(cursor: nil, meta: nil) if nil_value?(value)

        p = object_problem(value, "$", "params")
        return params_failure(p) if p
        p = check_optional_string(value, "cursor", "$.cursor")
        return params_failure(p) if p
        p = check_request_meta(value, "$")
        return params_failure(p) if p

        ListToolsParams.new(
          cursor: optional_frozen_string(value, "cursor"),
          meta: optional_frozen_meta(value)
        )
      end

      # Build a tools/list result from raw tool declarations. The
      # default next_cursor: nil omits nextCursor and preserves the
      # original single-page shape; pagination callers supply one only
      # when a later page exists.
      def self.build_list_tools_result(tools: nil, next_cursor: nil, meta: nil)
        raw = Hash.new
        unless tools.nil?
          raw["tools"] = build_tool_list(tools)
        end
        raw["nextCursor"] = next_cursor unless next_cursor.nil?
        raw["_meta"] = meta unless meta.nil?
        validate_list_tools_result(raw)
      end

      def self.build_tool_list(tools)
        if array?(tools)
          items = array_items(tools)
          out = []
          i = 0
          while i < items.length
            item = items[i]
            out << (tool_metadata_object?(item) ? item.to_h : item)
            i += 1
          end
          out
        else
          tools
        end
      end

      # Validate a tools/list result: tools array required (each tool
      # validated), optional nextCursor string, optional _meta.
      def self.validate_list_tools_result(value)
        p = object_problem(value, "$", "result")
        return result_failure(p) if p

        unless hash_key?(value, "tools")
          return result_failure(Problem.new("$.tools", "tools is required"))
        end
        tools_value = hash_get(value, "tools")
        p = array_problem(tools_value, "$.tools", "tools")
        return result_failure(p) if p
        items = array_items(tools_value)
        tools = []
        i = 0
        while i < items.length
          outcome = validate_tool_at(items[i], "$.tools[#{i}]")
          return outcome if outcome.is_a?(InvalidResult) || outcome.is_a?(Unsupported)

          tools << outcome
          i += 1
        end

        p = check_optional_string(value, "nextCursor", "$.nextCursor")
        return result_failure(p) if p
        p = check_result_meta(value, "$")
        return result_failure(p) if p

        ListToolsResult.new(
          tools: tools.freeze,
          next_cursor: optional_frozen_string(value, "nextCursor"),
          meta: optional_frozen_meta(value)
        )
      end

      # --- Tool metadata ----------------------------------------------

      # Validate Tool metadata at the root path.
      def self.validate_tool(value)
        validate_tool_at(value, "$")
      end

      # Build Tool metadata from named members. inputSchema/outputSchema
      # are declared raw and validated through M1-E declare_tool_root.
      def self.build_tool(name: nil, input_schema: nil, description: nil,
                          title: nil, output_schema: nil, annotations: nil,
                          icons: nil, execution: nil, meta: nil)
        raw = Hash.new
        raw["name"] = name unless name.nil?
        raw["inputSchema"] = input_schema unless input_schema.nil?
        raw["description"] = description unless description.nil?
        raw["title"] = title unless title.nil?
        raw["outputSchema"] = output_schema unless output_schema.nil?
        raw["annotations"] = annotations unless annotations.nil?
        raw["icons"] = icons unless icons.nil?
        raw["execution"] = execution unless execution.nil?
        raw["_meta"] = meta unless meta.nil?
        validate_tool_at(raw, "$")
      end

      def self.validate_tool_at(value, base)
        p = object_problem(value, base, "tool")
        return result_failure(p) if p

        unless hash_key?(value, "name")
          return result_failure(Problem.new("#{base}.name", "name is required"))
        end
        name = hash_get(value, "name")
        p = string_problem(name, "#{base}.name", "name")
        return result_failure(p) if p
        unless valid_tool_name?(name)
          return result_failure(Problem.new(
                                  "#{base}.name",
                                  "name must be 1-#{MAX_TOOL_NAME_LENGTH} characters of [A-Za-z0-9_.-]"
                                ))
        end

        p = check_optional_string(value, "title", "#{base}.title")
        return result_failure(p) if p
        p = check_optional_string(value, "description", "#{base}.description")
        return result_failure(p) if p

        unless hash_key?(value, "inputSchema")
          return result_failure(Problem.new("#{base}.inputSchema", "inputSchema is required"))
        end
        schema = check_tool_schema(hash_get(value, "inputSchema"),
                                   "#{base}.inputSchema", "inputSchema")
        return schema_failure(schema) if schema.is_a?(Problem) || schema.is_a?(Unsupported)

        output_schema = nil
        if hash_key?(value, "outputSchema")
          output = check_tool_schema(hash_get(value, "outputSchema"),
                                     "#{base}.outputSchema", "outputSchema")
          return schema_failure(output) if output.is_a?(Problem) || output.is_a?(Unsupported)

          output_schema = output
        end

        annotations = nil
        if hash_key?(value, "annotations")
          annotations = check_tool_annotations(hash_get(value, "annotations"),
                                               "#{base}.annotations")
          if annotations.is_a?(Problem)
            return result_failure(annotations)
          elsif annotations.is_a?(Unsupported)
            return annotations
          end
        end

        icons = nil
        if hash_key?(value, "icons")
          icons = check_icons(hash_get(value, "icons"), "#{base}.icons")
          return result_failure(icons) if icons.is_a?(Problem)
        end

        execution = nil
        if hash_key?(value, "execution")
          outcome = check_tool_execution(hash_get(value, "execution"),
                                         "#{base}.execution")
          if outcome.is_a?(Problem)
            return result_failure(outcome)
          elsif outcome.is_a?(Unsupported)
            return outcome
          end
          execution = outcome
        end

        p = check_result_meta(value, base)
        return result_failure(p) if p

        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless tool_member?(key)
            return Unsupported.new(
              path: "#{base}.#{safe_text(key)}",
              reason: "unsupported tool member \"#{safe_text(key)}\""
            )
          end
          i += 1
        end

        ToolMetadata.new(
          name: frozen_string(name),
          title: optional_frozen_string(value, "title"),
          description: optional_frozen_string(value, "description"),
          input_schema: schema.schema,
          output_schema: output_schema.nil? ? nil : output_schema.schema,
          annotations: annotations,
          icons: icons,
          execution: execution,
          meta: optional_frozen_meta(value)
        )
      end

      # --- tools/call -------------------------------------------------

      # Validate tools/call params: object params, required string name,
      # optional object arguments (explicit null is invalid; absent is
      # preserved), optional _meta, optional task metadata (shape only;
      # task execution/negotiation is M2).
      def self.validate_call_tool_params(value)
        p = object_problem(value, "$", "params")
        return params_failure(p) if p

        unless hash_key?(value, "name")
          return params_failure(Problem.new("$.name", "name is required"))
        end
        p = string_problem(hash_get(value, "name"), "$.name", "name")
        return params_failure(p) if p

        arguments_present = hash_key?(value, "arguments")
        arguments = nil
        if arguments_present
          raw_arguments = hash_get(value, "arguments")
          p = object_problem(raw_arguments, "$.arguments", "arguments")
          return params_failure(p) if p
          arguments = copy_object_shallow(raw_arguments)
        end

        task = nil
        if hash_key?(value, "task")
          raw_task = hash_get(value, "task")
          p = object_problem(raw_task, "$.task", "task")
          return params_failure(p) if p
          if hash_key?(raw_task, "ttl")
            p = number_problem(hash_get(raw_task, "ttl"), "$.task.ttl", "ttl")
            return params_failure(p) if p
          end
          task = copy_object_shallow(raw_task)
        end

        p = check_request_meta(value, "$")
        return params_failure(p) if p

        CallToolParams.new(
          name: frozen_string(hash_get(value, "name")),
          arguments: arguments,
          arguments_present: arguments_present,
          meta: optional_frozen_meta(value),
          task: task
        )
      end

      # Build a CallToolResult from content blocks and optional
      # structuredContent/isError/_meta.
      def self.build_call_tool_result(content: nil, structured_content: nil,
                                      is_error: nil, meta: nil)
        raw = Hash.new
        unless content.nil?
          if array?(content)
            items = array_items(content)
            out = []
            i = 0
            while i < items.length
              item = items[i]
              out << (text_content_object?(item) ? item.to_h : item)
              i += 1
            end
            raw["content"] = out
          else
            raw["content"] = content
          end
        end
        raw["structuredContent"] = structured_content unless structured_content.nil?
        raw["isError"] = is_error unless is_error.nil?
        raw["_meta"] = meta unless meta.nil?
        validate_call_tool_result(raw)
      end

      # Validate a CallToolResult: content required array of supported
      # text blocks; optional structuredContent object; optional isError
      # boolean; optional _meta. Unsupported content variants are
      # Unsupported; malformed or unknown block types are InvalidResult.
      def self.validate_call_tool_result(value)
        p = object_problem(value, "$", "result")
        return result_failure(p) if p

        unless hash_key?(value, "content")
          return result_failure(Problem.new("$.content", "content is required"))
        end
        content_value = hash_get(value, "content")
        p = array_problem(content_value, "$.content", "content")
        return result_failure(p) if p
        items = array_items(content_value)
        blocks = []
        i = 0
        while i < items.length
          block = check_content_block(items[i], "$.content[#{i}]")
          if block.is_a?(Problem)
            return result_failure(block)
          elsif block.is_a?(Unsupported)
            return block
          end
          blocks << block
          i += 1
        end

        structured_content = nil
        if hash_key?(value, "structuredContent")
          raw_structured = hash_get(value, "structuredContent")
          p = object_problem(raw_structured, "$.structuredContent", "structuredContent")
          return result_failure(p) if p
          structured_content = copy_object_shallow(raw_structured)
        end

        is_error = nil
        if hash_key?(value, "isError")
          raw_error = hash_get(value, "isError")
          p = boolean_problem(raw_error, "$.isError", "isError")
          return result_failure(p) if p
          is_error = raw_error
        end

        p = check_result_meta(value, "$")
        return result_failure(p) if p

        CallToolResult.new(
          content: blocks.freeze,
          structured_content: structured_content,
          is_error: is_error,
          meta: optional_frozen_meta(value)
        )
      end

      # --- Check helpers ----------------------------------------------

      def self.check_implementation(value, path)
        p = object_problem(value, path, "implementation")
        return p if p

        p = check_required_string(value, "name", "#{path}.name")
        return p if p
        p = check_required_string(value, "version", "#{path}.version")
        return p if p
        p = check_optional_string(value, "title", "#{path}.title")
        return p if p
        p = check_optional_string(value, "description", "#{path}.description")
        return p if p
        p = check_optional_string(value, "websiteUrl", "#{path}.websiteUrl")
        return p if p

        icons = nil
        if hash_key?(value, "icons")
          icons = check_icons(hash_get(value, "icons"), "#{path}.icons")
          return icons if icons.is_a?(Problem)
        end

        Implementation.new(
          name: frozen_string(hash_get(value, "name")),
          version: frozen_string(hash_get(value, "version")),
          title: optional_frozen_string(value, "title"),
          description: optional_frozen_string(value, "description"),
          website_url: optional_frozen_string(value, "websiteUrl"),
          icons: icons
        )
      end

      def self.check_icons(value, path)
        p = array_problem(value, path, "icons")
        return p if p
        items = array_items(value)
        out = []
        i = 0
        while i < items.length
          icon = check_icon(items[i], "#{path}[#{i}]")
          return icon if icon.is_a?(Problem)

          out << icon
          i += 1
        end
        out.freeze
      end

      def self.check_icon(value, path)
        p = object_problem(value, path, "icon")
        return p if p

        p = check_required_string(value, "src", "#{path}.src")
        return p if p
        p = check_optional_string(value, "mimeType", "#{path}.mimeType")
        return p if p
        if hash_key?(value, "theme")
          theme = hash_get(value, "theme")
          p = string_problem(theme, "#{path}.theme", "theme")
          return p if p
          unless string_equals?(theme, "light") || string_equals?(theme, "dark")
            return Problem.new("#{path}.theme", "theme must be \"light\" or \"dark\"")
          end
        end
        sizes = nil
        if hash_key?(value, "sizes")
          sizes = check_string_array(hash_get(value, "sizes"), "#{path}.sizes", "sizes")
          return sizes if sizes.is_a?(Problem)
        end

        Icon.new(
          src: frozen_string(hash_get(value, "src")),
          mime_type: optional_frozen_string(value, "mimeType"),
          sizes: sizes,
          theme: optional_frozen_string(value, "theme")
        )
      end

      def self.check_string_array(value, path, label)
        p = array_problem(value, path, label)
        return p if p
        items = array_items(value)
        out = []
        i = 0
        while i < items.length
          p = string_problem(items[i], "#{path}[#{i}]", "#{label} entry")
          return p if p

          out << frozen_string(items[i])
          i += 1
        end
        out.freeze
      end

      # Known client capability members are type-checked; unknown
      # capabilities are tolerated (ClientCapabilities is not a closed
      # set) and unknown sub-members of known capabilities are tolerated.
      def self.check_client_capabilities(value, path)
        p = object_problem(value, path, "capabilities")
        return p if p

        if hash_key?(value, "experimental")
          p = check_experimental_capability(hash_get(value, "experimental"),
                                            "#{path}.experimental")
          return p if p
        end
        if hash_key?(value, "roots")
          roots = hash_get(value, "roots")
          p = object_problem(roots, "#{path}.roots", "roots capability")
          return p if p
          p = check_optional_boolean_field(roots, "listChanged",
                                           "#{path}.roots.listChanged", "listChanged")
          return p if p
        end
        if hash_key?(value, "sampling")
          sampling = hash_get(value, "sampling")
          p = object_problem(sampling, "#{path}.sampling", "sampling capability")
          return p if p
          p = check_optional_object_field(sampling, "context",
                                          "#{path}.sampling.context", "context")
          return p if p
          p = check_optional_object_field(sampling, "tools",
                                          "#{path}.sampling.tools", "tools")
          return p if p
        end
        if hash_key?(value, "elicitation")
          elicitation = hash_get(value, "elicitation")
          p = object_problem(elicitation, "#{path}.elicitation", "elicitation capability")
          return p if p
          p = check_optional_object_field(elicitation, "form",
                                          "#{path}.elicitation.form", "form")
          return p if p
          p = check_optional_object_field(elicitation, "url",
                                          "#{path}.elicitation.url", "url")
          return p if p
        end
        if hash_key?(value, "tasks")
          p = check_tasks_capability(hash_get(value, "tasks"), "#{path}.tasks")
          return p if p
        end
        nil
      end

      def self.check_experimental_capability(value, path)
        p = object_problem(value, path, "experimental capability")
        return p if p
        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          p = object_problem(hash_get(value, key),
                             "#{path}.#{safe_text(key)}",
                             "experimental capability")
          return p if p

          i += 1
        end
        nil
      end

      def self.check_tasks_capability(value, path)
        p = object_problem(value, path, "tasks capability")
        return p if p

        p = check_optional_object_field(value, "list", "#{path}.list", "list")
        return p if p
        p = check_optional_object_field(value, "cancel", "#{path}.cancel", "cancel")
        return p if p
        return nil unless hash_key?(value, "requests")

        requests = hash_get(value, "requests")
        p = object_problem(requests, "#{path}.requests", "tasks.requests")
        return p if p
        if hash_key?(requests, "sampling")
          sampling = hash_get(requests, "sampling")
          p = object_problem(sampling, "#{path}.requests.sampling", "tasks.requests.sampling")
          return p if p
          p = check_optional_object_field(sampling, "createMessage",
                                          "#{path}.requests.sampling.createMessage",
                                          "createMessage")
          return p if p
        end
        if hash_key?(requests, "elicitation")
          elicitation = hash_get(requests, "elicitation")
          p = object_problem(elicitation, "#{path}.requests.elicitation",
                             "tasks.requests.elicitation")
          return p if p
          p = check_optional_object_field(elicitation, "create",
                                          "#{path}.requests.elicitation.create",
                                          "create")
          return p if p
        end
        nil
      end

      def self.check_tool_annotations(value, path)
        p = object_problem(value, path, "annotations")
        return p if p

        p = check_optional_string(value, "title", "#{path}.title")
        return p if p
        p = check_optional_boolean_field(value, "readOnlyHint",
                                         "#{path}.readOnlyHint", "readOnlyHint")
        return p if p
        p = check_optional_boolean_field(value, "destructiveHint",
                                         "#{path}.destructiveHint", "destructiveHint")
        return p if p
        p = check_optional_boolean_field(value, "idempotentHint",
                                         "#{path}.idempotentHint", "idempotentHint")
        return p if p
        p = check_optional_boolean_field(value, "openWorldHint",
                                         "#{path}.openWorldHint", "openWorldHint")
        return p if p

        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless TOOL_ANNOTATION_MEMBERS.include?(key)
            return Unsupported.new(
              path: "#{path}.#{safe_text(key)}",
              reason: "unsupported annotation member \"#{safe_text(key)}\""
            )
          end
          i += 1
        end

        ToolAnnotations.new(
          title: optional_frozen_string(value, "title"),
          read_only_hint: optional_boolean(value, "readOnlyHint"),
          destructive_hint: optional_boolean(value, "destructiveHint"),
          idempotent_hint: optional_boolean(value, "idempotentHint"),
          open_world_hint: optional_boolean(value, "openWorldHint")
        )
      end

      def self.check_tool_execution(value, path)
        p = object_problem(value, path, "execution")
        return p if p

        task_support = nil
        if hash_key?(value, "taskSupport")
          raw = hash_get(value, "taskSupport")
          p = string_problem(raw, "#{path}.taskSupport", "taskSupport")
          return p if p
          if string_equals?(raw, "forbidden")
            task_support = "forbidden"
          elsif string_equals?(raw, "optional") || string_equals?(raw, "required")
            return Unsupported.new(
              path: "#{path}.taskSupport",
              reason: "task-augmented execution is outside the supported surface"
            )
          else
            return Problem.new(
              "#{path}.taskSupport",
              "taskSupport must be \"forbidden\", \"optional\", or \"required\""
            )
          end
        end

        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless EXECUTION_MEMBERS.include?(key)
            return Unsupported.new(
              path: "#{path}.#{safe_text(key)}",
              reason: "unsupported execution member \"#{safe_text(key)}\""
            )
          end
          i += 1
        end

        task_support
      end

      def self.check_tool_schema(value, path, label)
        outcome = Schema::Definition.declare_tool_root(value)
        if outcome.is_a?(Schema::Definition::Accepted)
          outcome
        elsif outcome.is_a?(Schema::Definition::Invalid)
          Problem.new(prefixed_schema_path(path, outcome.path),
                      "#{label}: #{outcome.reason}")
        else
          Unsupported.new(path: prefixed_schema_path(path, outcome.path),
                          reason: "#{label}: #{outcome.reason}")
        end
      end

      def self.prefixed_schema_path(base, definition_path)
        return base if string_equals?(definition_path, "$")

        base + definition_path[1, definition_path.length - 1]
      end

      def self.check_annotations(value, path)
        p = object_problem(value, path, "annotations")
        return p if p

        audience = nil
        if hash_key?(value, "audience")
          raw_audience = hash_get(value, "audience")
          p = array_problem(raw_audience, "#{path}.audience", "audience")
          return p if p
          items = array_items(raw_audience)
          out = []
          i = 0
          while i < items.length
            entry = items[i]
            p = string_problem(entry, "#{path}.audience[#{i}]", "audience entry")
            return p if p
            unless string_equals?(entry, "user") || string_equals?(entry, "assistant")
              return Problem.new("#{path}.audience[#{i}]",
                                 "audience entry must be \"user\" or \"assistant\"")
            end
            out << frozen_string(entry)
            i += 1
          end
          audience = out.freeze
        end

        priority = nil
        if hash_key?(value, "priority")
          raw_priority = hash_get(value, "priority")
          p = number_problem(raw_priority, "#{path}.priority", "priority")
          return p if p
          if raw_priority < 0 || raw_priority > 1
            return Problem.new("#{path}.priority", "priority must be between 0 and 1")
          end
          priority = raw_priority
        end

        p = check_optional_string(value, "lastModified", "#{path}.lastModified")
        return p if p

        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless ANNOTATION_MEMBERS.include?(key)
            return Unsupported.new(
              path: "#{path}.#{safe_text(key)}",
              reason: "unsupported annotation member \"#{safe_text(key)}\""
            )
          end
          i += 1
        end

        Annotations.new(
          audience: audience,
          priority: priority,
          last_modified: optional_frozen_string(value, "lastModified")
        )
      end

      def self.check_content_block(value, path)
        p = object_problem(value, path, "content block")
        return p if p

        unless hash_key?(value, "type")
          return Problem.new("#{path}.type", "type is required")
        end
        type = hash_get(value, "type")
        p = string_problem(type, "#{path}.type", "type")
        return p if p

        if string_equals?(type, "text")
          check_text_content(value, path)
        elsif unsupported_content_type?(type)
          Unsupported.new(
            path: "#{path}.type",
            reason: "content block type \"#{safe_text(type)}\" is outside the supported subset"
          )
        else
          Problem.new("#{path}.type",
                      "unknown content block type \"#{safe_text(type)}\"")
        end
      end

      def self.check_text_content(value, path)
        unless hash_key?(value, "text")
          return Problem.new("#{path}.text", "text is required")
        end
        p = string_problem(hash_get(value, "text"), "#{path}.text", "text")
        return p if p

        annotations = nil
        if hash_key?(value, "annotations")
          annotations = check_annotations(hash_get(value, "annotations"),
                                          "#{path}.annotations")
          if annotations.is_a?(Problem)
            return annotations
          elsif annotations.is_a?(Unsupported)
            return annotations
          end
        end

        p = check_result_meta(value, path)
        return p if p

        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          unless TEXT_CONTENT_MEMBERS.include?(key)
            return Unsupported.new(
              path: "#{path}.#{safe_text(key)}",
              reason: "unsupported text content member \"#{safe_text(key)}\""
            )
          end
          i += 1
        end

        TextContent.new(
          text: frozen_string(hash_get(value, "text")),
          annotations: annotations,
          meta: optional_frozen_meta(value)
        )
      end

      # --- Small helpers ----------------------------------------------

      def self.check_required_string(hash, key, path)
        unless hash_key?(hash, key)
          return Problem.new(path, "#{key} is required")
        end
        string_problem(hash_get(hash, key), path, key)
      end

      def self.check_optional_string(hash, key, path)
        return nil unless hash_key?(hash, key)

        string_problem(hash_get(hash, key), path, key)
      end

      def self.check_optional_boolean_field(hash, key, path, label)
        return nil unless hash_key?(hash, key)

        boolean_problem(hash_get(hash, key), path, label)
      end

      def self.check_optional_object_field(hash, key, path, label)
        return nil unless hash_key?(hash, key)

        object_problem(hash_get(hash, key), path, label)
      end

      def self.check_result_meta(object, base)
        return nil unless hash_key?(object, "_meta")

        object_problem(hash_get(object, "_meta"), "#{base}._meta", "_meta")
      end

      def self.check_request_meta(object, base)
        p = check_result_meta(object, base)
        return p if p
        return nil unless hash_key?(object, "_meta")

        meta = hash_get(object, "_meta")
        if hash_key?(meta, "progressToken")
          token = hash_get(meta, "progressToken")
          unless string?(token) || integer_value?(token)
            return Problem.new("#{base}._meta.progressToken",
                               "progressToken must be a string or integer")
          end
        end
        nil
      end

      def self.optional_frozen_string(hash, key)
        return nil unless hash_key?(hash, key)

        frozen_string(hash_get(hash, key))
      end

      def self.optional_boolean(hash, key)
        return nil unless hash_key?(hash, key)

        hash_get(hash, key)
      end

      def self.optional_frozen_meta(hash)
        return nil unless hash_key?(hash, "_meta")

        copy_object_shallow(hash_get(hash, "_meta"))
      end

      def self.frozen_string(value)
        String.new(value).freeze
      end

      # Safe copy for diagnostic interpolation: never calls a method on
      # the raw input string.
      def self.safe_text(value)
        String.new(value)
      end

      # Top-level copy with fresh frozen String keys; nested values are
      # read-only shared (Envelope convention). Assumes the value was
      # already admitted as a JSON object with String keys.
      def self.copy_object_shallow(value)
        out = Hash.new
        keys = hash_keys(value)
        i = 0
        while i < keys.length
          key = keys[i]
          out[String.new(key).freeze] = hash_get(value, key)
          i += 1
        end
        out.freeze
      end

      def self.string_problem(value, path, label)
        return nil if string?(value)

        Problem.new(path, "#{label} must be a string")
      end

      def self.object_problem(value, path, label)
        return Problem.new(path, "#{label} must be a JSON object") unless object?(value)

        check_keys_are_strings(value, path)
      end

      def self.array_problem(value, path, label)
        return nil if array?(value)

        Problem.new(path, "#{label} must be an array")
      end

      def self.boolean_problem(value, path, label)
        return nil if true_or_false?(value)

        Problem.new(path, "#{label} must be a boolean")
      end

      def self.number_problem(value, path, label)
        return nil if finite_number?(value)

        Problem.new(path, "#{label} must be a finite number")
      end

      def self.check_keys_are_strings(hash, path)
        keys = hash_keys(hash)
        i = 0
        while i < keys.length
          return Problem.new(path, "object keys must be strings") unless string?(keys[i])

          i += 1
        end
        nil
      end

      def self.params_failure(problem)
        InvalidParams.new(path: problem.path, reason: problem.reason)
      end

      def self.result_failure(problem)
        InvalidResult.new(path: problem.path, reason: problem.reason)
      end

      def self.schema_failure(outcome)
        if outcome.is_a?(Problem)
          InvalidResult.new(path: outcome.path, reason: outcome.reason)
        else
          outcome
        end
      end

      # --- Domain and membership probes -------------------------------

      def self.domain_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end

      def self.object?(value)
        ::Hash.equal?(domain_class(value))
      end

      def self.array?(value)
        ::Array.equal?(domain_class(value))
      end

      def self.nil_value?(value)
        ::NilClass.equal?(domain_class(value))
      end

      def self.true_or_false?(value)
        klass = domain_class(value)
        ::TrueClass.equal?(klass) || ::FalseClass.equal?(klass)
      end

      def self.integer_value?(value)
        ::Integer.equal?(domain_class(value))
      end

      def self.finite_number?(value)
        klass = domain_class(value)
        if ::Integer.equal?(klass)
          true
        elsif ::Float.equal?(klass)
          value.finite?
        else
          false
        end
      end

      def self.encodable_string?(string)
        tag = ::String.instance_method(:encoding).bind(string).call
        (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
          ::String.instance_method(:valid_encoding?).bind(string).call
      end

      def self.string?(value)
        ::String.equal?(domain_class(value)) && encodable_string?(value)
      end

      def self.string_equals?(value, expected)
        ::String.instance_method(:==).bind(value).call(expected)
      end

      def self.hash_key?(hash, key)
        ::Hash.instance_method(:key?).bind(hash).call(key)
      end

      def self.hash_get(hash, key)
        ::Hash.instance_method(:[]).bind(hash).call(key)
      end

      def self.hash_keys(hash)
        keys = []
        ::Hash.instance_method(:each).bind(hash).call do |key, _value|
          keys << key
        end
        keys
      end

      def self.array_items(array)
        items = []
        ::Array.instance_method(:each).bind(array).call do |element|
          items << element
        end
        items
      end

      def self.valid_tool_name?(name)
        length = ::String.instance_method(:length).bind(name).call
        return false if length < 1 || length > MAX_TOOL_NAME_LENGTH

        ok = true
        ::String.instance_method(:each_byte).bind(name).call do |byte|
          ok = false unless allowed_tool_name_byte?(byte)
        end
        ok
      end

      def self.allowed_tool_name_byte?(byte)
        (byte >= 65 && byte <= 90) ||
          (byte >= 97 && byte <= 122) ||
          (byte >= 48 && byte <= 57) ||
          byte == 95 || byte == 45 || byte == 46
      end

      def self.tool_member?(key)
        TOOL_MEMBERS.include?(key)
      end

      def self.unsupported_content_type?(type)
        UNSUPPORTED_CONTENT_TYPES.include?(type)
      end

      def self.logging_level?(value)
        LOGGING_LEVELS.include?(value)
      end

      def self.isolate_logging_value(value, ancestors, depth, budget, path)
        budget[0] -= 1
        if budget[0] < 0
          return Problem.new(path, "data/meta value count exceeds #{LOGGING_DATA_VALUE_LIMIT}")
        end
        klass = domain_class(value)
        if ::Hash.equal?(klass)
          guard = logging_container_problem(value, ancestors, depth, path)
          return guard unless guard.nil?

          ancestors.push(value)
          out = Hash.new
          pairs = 0
          ::Hash.instance_method(:each).bind(value).call do |key, element|
            pairs += 1
            unless ::String.equal?(domain_class(key)) && encodable_string?(key)
              ancestors.pop
              return Problem.new(path, "data/meta object key must be an encodable String")
            end
            copied = isolate_logging_value(element, ancestors, depth + 1, budget, path)
            if Problem.equal?(domain_class(copied))
              ancestors.pop
              return copied
            end
            out[String.new(key).freeze] = copied
          end
          ancestors.pop
          if out.size != pairs
            return Problem.new(path, "data/meta object keys must be distinct strings")
          end
          out.freeze
        elsif ::Array.equal?(klass)
          guard = logging_container_problem(value, ancestors, depth, path)
          return guard unless guard.nil?

          ancestors.push(value)
          out = []
          ::Array.instance_method(:each).bind(value).call do |element|
            copied = isolate_logging_value(element, ancestors, depth + 1, budget, path)
            if Problem.equal?(domain_class(copied))
              ancestors.pop
              return copied
            end
            out << copied
          end
          ancestors.pop
          out.freeze
        elsif ::String.equal?(klass)
          unless encodable_string?(value)
            return Problem.new(path, "data/meta string is not valid JSON content")
          end
          String.new(value).freeze
        elsif ::Integer.equal?(klass)
          value
        elsif ::Float.equal?(klass)
          unless ::Float.instance_method(:finite?).bind(value).call
            return Problem.new(path, "non-finite number is not a JSON value")
          end
          value
        elsif ::TrueClass.equal?(klass) || ::FalseClass.equal?(klass) || ::NilClass.equal?(klass)
          value
        else
          Problem.new(path, "data/meta must be an exact-class JSON value")
        end
      end

      def self.logging_container_problem(value, ancestors, depth, path)
        if ancestors.any? { |open| ::Object.instance_method(:equal?).bind(open).call(value) }
          return Problem.new(path, "cyclic data/meta structure is not a JSON value")
        end
        if depth >= LOGGING_DATA_DEPTH_LIMIT
          return Problem.new(path, "data/meta nests deeper than #{LOGGING_DATA_DEPTH_LIMIT}")
        end
        nil
      end

      def self.implementation_object?(value)
        Implementation.equal?(domain_class(value))
      end

      def self.tool_metadata_object?(value)
        ToolMetadata.equal?(domain_class(value))
      end

      def self.text_content_object?(value)
        TextContent.equal?(domain_class(value))
      end

      private_class_method :contract_kind, :validate_tool_at, :build_tool_list,
                           :check_implementation, :check_icons, :check_icon,
                           :check_string_array, :check_client_capabilities,
                           :check_experimental_capability,
                           :check_tasks_capability, :check_tool_annotations,
                           :check_tool_execution, :check_tool_schema,
                           :prefixed_schema_path, :check_annotations,
                           :check_content_block, :check_text_content,
                           :check_required_string, :check_optional_string,
                           :check_optional_boolean_field,
                           :check_optional_object_field, :check_result_meta,
                           :check_request_meta, :optional_frozen_string,
                           :optional_boolean, :optional_frozen_meta,
                           :frozen_string, :safe_text, :copy_object_shallow,
                           :string_problem, :object_problem, :array_problem,
                           :boolean_problem, :number_problem,
                           :check_keys_are_strings, :params_failure,
                           :result_failure, :schema_failure, :domain_class,
                           :object?, :array?, :nil_value?, :true_or_false?,
                           :integer_value?, :finite_number?,
                           :encodable_string?, :string?, :string_equals?,
                           :hash_key?, :hash_get, :hash_keys, :array_items,
                           :valid_tool_name?, :allowed_tool_name_byte?,
                           :tool_member?, :unsupported_content_type?,
                           :implementation_object?, :tool_metadata_object?,
                           :text_content_object?, :logging_level?,
                           :isolate_logging_value,
                           :logging_container_problem
    end
  end
end
