# frozen_string_literal: true

require_relative "protocol/boundary"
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
    # Registry-backed Boundary::Handler adapter: exact-name lookup of
    # the statically registered handler instance, invoked through its
    # fixed call(arguments) interface. Missing handlers fail closed as a
    # StandardError mapped in-band by M1-H (never a second dispatch path).
    class HandlerAdapter < Protocol::Boundary::Handler
      def initialize(registry)
        unless ToolRegistry.equal?(exact_class(registry))
          raise ArgumentError, "handler adapter requires a AotMCP::ToolRegistry"
        end
        unless registry.sealed?
          raise ArgumentError, "tool registry must be sealed before dispatch"
        end

        @registry = registry
        freeze
      end

      def invoke(name, arguments)
        handler = @registry.handler_for(name)
        if handler.nil?
          raise Protocol::Boundary::HandlerContractError,
                "no registered handler for the requested tool"
        end
        handler.call(arguments)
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
    def initialize(registry:, server_info:, instructions: nil, page_size: 256)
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
        page_size: page_size
      )
      freeze
    end

    # Handle one classified Envelope outcome through the sealed surface
    # using M1-H's public classified-frame seam. Returns Boundary::Reply
    # or Boundary::Silence; the caller owns serialization/transport.
    def handle_classified(classified)
      Protocol::Boundary.handle_classified(classified, @surface)
    end

    private

    def exact_class(value)
      ::Kernel.instance_method(:class).bind(value).call
    rescue TypeError
      nil
    end
  end
end
