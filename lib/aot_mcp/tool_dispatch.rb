# frozen_string_literal: true

require_relative "protocol/boundary"
require_relative "protocol/envelope"
require_relative "protocol/payload"
require_relative "handler_context"
require_relative "tool_registry"

module AotMCP
  # Registry-backed M2-E dispatch (issue #44). Connects a sealed
  # ToolRegistry to M1-H's Protocol::Boundary mapping and validation
  # through a Boundary::Handler adapter. Owns no transport, lifecycle or
  # request-accounting state.
  #
  # tools/list, tools/call params/schema/result validation and every
  # error channel are M1-H Boundary's single implementation; this class
  # only supplies the sealed registry list as the Surface tools and the
  # registry-backed handler adapter. Calls are stateless across frames.
  class ToolDispatch
    # Internal per-dispatch context plumbing. HandlerAdapter remains
    # frozen; the mutable current-context slot lives in this small
    # coordinated object. with_context holds the Mutex for the whole
    # boundary invocation, so concurrent dispatches cannot observe each
    # other's context and are serialized like handler invocation itself.
    class ContextSlot
      def initialize(default_context)
        @default = default_context
        @current = default_context
        @mutex = Mutex.new
      end

      def with_context(context)
        @mutex.synchronize do
          @current = context
          begin
            yield
          ensure
            @current = @default
          end
        end
      end

      def current
        @current
      end
    end

    # Registry-backed Boundary::Handler adapter: exact-name lookup of
    # the statically registered handler instance, invoked through its
    # fixed legacy call(arguments) interface or the additive exact
    # context-aware call(arguments, context) interface (issue #117).
    # Missing handlers fail closed as a StandardError mapped in-band by
    # M1-H (never a second dispatch path).
    class HandlerAdapter < Protocol::Boundary::Handler
      def initialize(registry)
        unless ToolRegistry.equal?(exact_class(registry))
          raise ArgumentError, "handler adapter requires a AotMCP::ToolRegistry"
        end
        unless registry.sealed?
          raise ArgumentError, "tool registry must be sealed before dispatch"
        end

        @registry = registry
        @context_slot = ContextSlot.new(
          HandlerContext.new(request_id: nil, progress_token: nil, writer: nil)
        )
        freeze
      end

      # Internal: run one invocation with an explicit request context.
      def with_context(context)
        @context_slot.with_context(context) do
          yield
        end
      end

      def invoke(name, arguments)
        handler = @registry.handler_for(name)
        if handler.nil?
          raise Protocol::Boundary::HandlerContractError,
                "no registered handler for the requested tool"
        end
        if @registry.context_aware_handler?(handler)
          context = @context_slot.current
          begin
            handler.call(arguments, context)
          ensure
            context.close_handler_scope
          end
        else
          handler.call(arguments)
        end
      end

      private

      def exact_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end
    end

    attr_reader :registry, :surface, :handler_adapter

    # Build the dispatch view from a sealed registry and server metadata.
    # An unsealed or non-registry object fails loud before any frame is
    # handled; Surface construction validates server_info/instructions
    # and the sealed registry list through M1.
    def initialize(registry:, server_info:, instructions: nil,
                   page_size: 256, logging: false)
      unless ToolRegistry.equal?(exact_class(registry))
        raise ArgumentError, "dispatch requires a AotMCP::ToolRegistry"
      end
      unless registry.sealed?
        raise ArgumentError, "tool registry must be sealed before dispatch"
      end
      Protocol::ListPagination.validate_page_size!(page_size)

      @registry = registry
      @handler_adapter = HandlerAdapter.new(registry)

      declarations = []
      metadata = registry.list
      i = 0
      while i < metadata.length
        declarations << metadata[i].to_h
        i += 1
      end

      @surface = Protocol::Boundary::Surface.new(
        server_info: server_info,
        tools: declarations,
        handler: @handler_adapter,
        instructions: instructions,
        logging: logging,
        page_size: page_size
      )
      freeze
    end

    # Handle one classified Envelope outcome through the sealed surface
    # using M1-H's public classified-frame seam. Returns Boundary::Reply
    # or Boundary::Silence; the caller owns serialization/transport.
    #
    # Direct library use (outside Server#serve_stdio) gives context-aware
    # handlers a detached inert HandlerContext reflecting the supplied
    # request ID/token where available; progress validation still runs
    # but emits nothing because there is no session writer.
    def handle_classified(classified)
      handle_classified_with_context(classified, detached_context_for(classified))
    end

    # Internal server composition seam: handle one classified outcome
    # with the active per-request HandlerContext. Not part of the public
    # consumer API (ADR 0012 HandlerAdapter context plumbing).
    def handle_classified_with_context(classified, context)
      unless HandlerContext.equal?(exact_class(context))
        raise ArgumentError, "context must be a AotMCP::HandlerContext"
      end
      @handler_adapter.with_context(context) do
        Protocol::Boundary.handle_classified_with_execution(
          classified, @surface, context
        )
      end
    end

    # Internal #118 bounded reader/control seam: handle a non-handler
    # classified request (tools/list or a pre-dispatch params/task
    # rejection) through the same M1-H boundary without taking the
    # handler adapter context slot, so prompt control replies run while
    # the single handler worker executes. Callers must never pass a
    # request that reaches handler invocation.
    def handle_control_classified(classified)
      Protocol::Boundary.handle_classified(classified, @surface)
    end

    private

    def detached_context_for(classified)
      request_id = nil
      progress_token = nil
      if Protocol::Envelope::Request.equal?(exact_class(classified))
        request_id = classified.id
        if method_named?(classified.method_name, "tools/call")
          outcome = nil
          begin
            outcome = Protocol::Payload.validate_call_tool_params(classified.params)
          rescue StandardError
            outcome = nil
          end
          if Protocol::Payload::CallToolParams.equal?(exact_class(outcome))
            meta = outcome.meta
            if !meta.nil? && meta.key?("progressToken")
              raw = meta["progressToken"]
              klass = exact_class(raw)
              if ::String.equal?(klass) || ::Integer.equal?(klass)
                progress_token = raw
              end
            end
          end
        end
      end
      HandlerContext.new(
        request_id: request_id,
        progress_token: progress_token,
        writer: nil
      )
    end

    def method_named?(value, expected)
      klass = exact_class(value)
      return false unless ::String.equal?(klass)
      tag = ::String.instance_method(:encoding).bind(value).call
      unless (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
             ::String.instance_method(:valid_encoding?).bind(value).call
        return false
      end
      ::String.instance_method(:==).bind(value).call(expected)
    end

    def exact_class(value)
      ::Kernel.instance_method(:class).bind(value).call
    rescue TypeError
      nil
    end
  end
end
