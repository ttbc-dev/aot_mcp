# frozen_string_literal: true

require_relative "protocol/boundary"
require_relative "protocol/json_codec"
require_relative "protocol/list_pagination"
require_relative "protocol/payload"

module AotMCP
  # Product tool registry (M2-D, issue #43).
  #
  # Startup registration of tool metadata and statically constructed
  # handler instances, sealed before serving. The registry owns a deep
  # canonical copy of each declaration, validates every declaration and
  # handler through the M1 payload/schema boundary before mutating state,
  # and exposes an immutable, insertion-ordered list/lookup view plus the
  # exact handler for dispatch. Wire method execution, cursor routing and
  # lifecycle state remain outside this module (M2 dispatch/server
  # issues #44/#46).
  #
  # Handler contract (v0.2.0 additive, issue #117 / ADR 0012): an
  # instance with one public `call(arguments)` method (legacy) or an
  # exact two-required-positional `call(arguments, context)` method
  # (context-aware). Optional/variadic signatures remain legacy. Handlers
  # are never serialized or exposed through list metadata; consumer code
  # looks the instance up by exact tool name (`handler_for`) and calls it
  # through that fixed interface.
  #
  # Bounds (docs/server-contract.md): at most MAX_TOOLS tools and
  # MAX_LIST_BYTES for the complete validated tools/list result in
  # compact serialized UTF-8, excluding the enclosing reply. Both are
  # preflighted through the M1 validator and codec on every registration
  # and rechecked at seal; a rejected registration leaves the registry
  # unchanged.
  class ToolRegistry
    MAX_TOOLS = 256
    MAX_LIST_BYTES = 1_048_576

    # Explicit registration/configuration failures. Callers rescue these
    # literal classes; the registry never mutates state before raising.
    class Error < StandardError; end
    class SealedError < Error; end
    class DuplicateNameError < Error; end
    class InvalidDeclarationError < Error; end
    class UnsupportedDeclarationError < Error; end
    class InvalidHandlerError < Error; end
    class LimitExceededError < Error; end
    class InvalidCursorError < Error; end

    def initialize
      @metadata = [].freeze
      @handlers = [].freeze
      @index = {}
      @sealed = false
      @fingerprint = Protocol::ListPagination.registry_fingerprint(@metadata)
    end

    # Register one validated tool declaration and its handler instance.
    # Returns nil. Every failure raises before any registry state changes.
    def register(declaration, handler)
      if @sealed
        raise SealedError, "tool registry is sealed"
      end
      if handler_kind(handler).nil?
        raise InvalidHandlerError,
              "handler must provide a public call(arguments) or call(arguments, context) method"
      end

      canonical = canonical_declaration(declaration)
      name = canonical.name
      if @index.key?(name)
        raise DuplicateNameError, "duplicate tool name: #{name}"
      end
      if @metadata.length >= MAX_TOOLS
        raise LimitExceededError, "tool count exceeds #{MAX_TOOLS}"
      end

      next_metadata = @metadata + [canonical]
      next_handlers = @handlers + [handler]
      preflight_list!(next_metadata)
      next_fingerprint = Protocol::ListPagination.registry_fingerprint(next_metadata)

      @metadata = next_metadata.freeze
      @handlers = next_handlers.freeze
      @fingerprint = next_fingerprint
      @index[name] = next_metadata.length - 1
      nil
    end

    # Seal the registry against further registration. Rechecking the
    # complete list preflight before sealing makes the sealed view the
    # exact shape that was validated. Repeated seal is harmless.
    def seal
      return nil if @sealed

      preflight_list!(@metadata)
      @sealed = true
      @index.freeze
      nil
    end

    def sealed?
      @sealed
    end

    # Frozen Array of canonical Payload::ToolMetadata in insertion order.
    # Each element is immutable at every depth (module-owned copy).
    def list
      @metadata
    end

    # Exact-name lookup: the canonical immutable ToolMetadata on a hit,
    # nil on a miss.
    def lookup(name)
      index = index_for(name)
      return nil if index.nil?

      @metadata[index]
    end

    # Exact-name handler lookup for dispatch: the registered handler
    # instance on a hit, nil on a miss.
    def handler_for(name)
      index = index_for(name)
      return nil if index.nil?

      @handlers[index]
    end

    # Frozen Array of registered tool names in insertion order.
    def names
      out = []
      i = 0
      while i < @metadata.length
        out << @metadata[i].name
        i += 1
      end
      out.freeze
    end

    def size
      @metadata.length
    end

    # The validated tools/list result for the current list. With default
    # cursor nil/page_size MAX_TOOLS the single-page v0.1.x shape is
    # unchanged (no nextCursor); a smaller page_size or server-issued
    # cursor returns a bounded page with nextCursor only when more tools
    # exist. Invalid cursor raises InvalidCursorError before selection;
    # invalid page_size raises ArgumentError; state is unchanged.
    def list_result(cursor: nil, page_size: MAX_TOOLS)
      Protocol::ListPagination.validate_page_size!(page_size)
      begin
        Protocol::ListPagination.build_list_result(
          metadata: @metadata,
          cursor: cursor,
          page_size: page_size,
          fingerprint: @fingerprint
        )
      rescue Protocol::ListPagination::InvalidCursor
        raise InvalidCursorError, "invalid tools/list cursor"
      rescue Protocol::ListPagination::LimitExceeded
        raise LimitExceededError,
              "tools/list page result exceeds #{MAX_LIST_BYTES} bytes"
      end
    end

    # Internal dispatch seam: true when the handler's public call method
    # is the additive exact two-positional context-aware contract. The
    # registry validated the same rule at register; a handler is never
    # reinterpreted between legacy and context-aware for the same shape.
    def context_aware_handler?(handler)
      handler_kind(handler) == :context_aware
    end

    private

    # Validate a raw declaration through M1-G/M1-E, then canonicalize it
    # into a deep-frozen module-owned ToolMetadata (the same isolation
    # rule M1-H's Surface uses: isolate the wire shape, revalidate, so no
    # nested _meta/schema/annotation value aliases caller state).
    def canonical_declaration(declaration)
      outcome = nil
      begin
        outcome = Protocol::Payload.validate_tool(declaration)
      rescue StandardError
        raise InvalidDeclarationError, "tool declaration is not a valid Tool"
      end

      klass = exact_class(outcome)
      if Protocol::Payload::InvalidResult.equal?(klass)
        raise InvalidDeclarationError,
              "invalid tool declaration at #{outcome.path}: #{outcome.reason}"
      elsif Protocol::Payload::Unsupported.equal?(klass)
        raise UnsupportedDeclarationError,
              "unsupported tool declaration at #{outcome.path}: #{outcome.reason}"
      elsif !Protocol::Payload::ToolMetadata.equal?(klass)
        raise InvalidDeclarationError, "tool declaration is not a valid Tool"
      end

      isolated = nil
      begin
        isolated = Protocol::Boundary.isolate_json(outcome.to_h)
      rescue StandardError
        raise InvalidDeclarationError, "tool declaration is not a JSON value"
      end

      revalidated = nil
      begin
        revalidated = Protocol::Payload.validate_tool(isolated)
      rescue StandardError
        raise InvalidDeclarationError, "tool declaration is not a valid Tool"
      end

      revalidated_class = exact_class(revalidated)
      if Protocol::Payload::Unsupported.equal?(revalidated_class)
        raise UnsupportedDeclarationError,
              "unsupported tool declaration at #{revalidated.path}: #{revalidated.reason}"
      elsif !Protocol::Payload::ToolMetadata.equal?(revalidated_class)
        raise InvalidDeclarationError, "tool declaration is not a valid Tool"
      end

      revalidated
    end

    def build_list_result(metadata_list)
      result = Protocol::Payload.build_list_tools_result(tools: metadata_list)
      unless Protocol::Payload::ListToolsResult.equal?(exact_class(result))
        raise InvalidDeclarationError, "tools/list result is not a valid M1 ListToolsResult"
      end

      result
    end

    # Preflight the complete tools/list result through the M1 validator
    # and codec and enforce the compact UTF-8 byte bound. Returns the
    # validated ListToolsResult or raises before any state mutation.
    def preflight_list!(metadata_list)
      result = build_list_result(metadata_list)
      json = nil
      begin
        json = Protocol::JSONCodec.encode(result.to_h)
      rescue Protocol::CodecError
        raise InvalidDeclarationError, "tools/list result cannot be encoded as JSON"
      end

      if byte_length(json) > MAX_LIST_BYTES
        raise LimitExceededError, "tools/list result exceeds #{MAX_LIST_BYTES} bytes"
      end

      result
    end

    def index_for(name)
      key = lookup_key(name)
      return nil if key.nil?

      @index[key]
    end

    # Normalize an untrusted lookup name into a module-owned plain frozen
    # String so Hash lookup cannot dispatch on a caller override.
    def lookup_key(name)
      klass = exact_class(name)
      return nil unless ::String.equal?(klass)
      return nil unless encodable_string?(name)

      String.new(name).freeze
    end

    # Classify a handler's public call method without dispatching on the
    # candidate or its respond_to?/method overrides. Bound public_method
    # avoids respond_to? spoofing. Per AGENTS.md this does not rely on
    # Proc#/Method#parameters; it derives the parameter shape from the
    # finite Method#inspect signature text (same format on CRuby and the
    # pinned Spinel, covered by native tests) plus Method#arity.
    #
    # Accepted shapes (ADR 0012):
    #   :legacy         arity 1/-1/-2, at most one required positional,
    #                   no required keyword, at least one positional slot
    #   :context_aware  arity 2, exactly two required positional
    #                   parameters, no required keyword
    #   nil             every other signature (invalid)
    def handler_kind(handler)
      public_names = ::Kernel.instance_method(:public_methods).bind(handler).call
      return nil unless public_names.include?(:call)

      call_method = ::Kernel.instance_method(:public_method).bind(handler).call(:call)
      arity = call_method.arity
      tokens = signature_parameter_tokens(call_method)
      return nil if tokens.nil?

      if arity == 2 && context_callable?(tokens)
        :context_aware
      elsif (arity == 1 || arity == -1 || arity == -2) && positional_callable?(tokens)
        :legacy
      else
        nil
      end
    rescue StandardError
      nil
    end

    # Extract the parameter list text from Method#inspect:
    # "#<Method: Owner#call(x, y=..., k: ...) file:line>" (CRuby singleton
    # owner uses ".call(...)" instead of "#call(...)"; Spinel expands
    # "..." forwarding to anonymous rest/keyrest/block tokens). This is a
    # bounded local parse over a module-owned plain String; no caller
    # object is dispatched on.
    def signature_parameter_tokens(call_method)
      text = call_method.inspect
      unless ::String.equal?(exact_class(text))
        return nil
      end
      hash_at = text.index("#call(")
      dot_at = text.index(".call(")
      start = nil
      if hash_at.nil?
        start = dot_at
      elsif dot_at.nil?
        start = hash_at
      elsif hash_at < dot_at
        start = hash_at
      else
        start = dot_at
      end
      return nil if start.nil?

      i = start + 6
      depth = 1
      tokens = []
      current = String.new
      while i < text.length
        ch = text.slice(i, 1)
        if ch == "("
          depth += 1
          current << ch if depth > 1
        elsif ch == ")"
          depth -= 1
          if depth == 0
            cleaned = current.strip
            tokens << cleaned unless cleaned.empty?
            return tokens
          end
          current << ch
        elsif ch == "," && depth == 1
          cleaned = current.strip
          tokens << cleaned unless cleaned.empty?
          current = String.new
        else
          current << ch
        end
        i += 1
      end
      nil
    end

    # Parameter shape summary from signature tokens:
    # [required_positional, positional_slots, has_rest, required_keyword].
    # Method#inspect elides defaults as "..." ("y=...", "k: ..."), so a
    # keyword token's first colon marks the keyword separator and a bare
    # trailing colon marks a required keyword.
    def parameter_shape(tokens)
      required_positional = 0
      positional_slots = 0
      has_rest = false
      required_keyword = false
      i = 0
      while i < tokens.length
        token = tokens[i]
        if token.start_with?("**")
          # optional keyword rest
        elsif token.start_with?("*")
          has_rest = true
        elsif token.start_with?("&")
          # block parameter does not add a positional slot
        elsif token == "..."
          has_rest = true
        else
          colon = token.index(":")
          equal = token.index("=")
          if !colon.nil? && (equal.nil? || colon < equal)
            if colon == token.length - 1
              required_keyword = true
            end
          else
            positional_slots += 1
            if equal.nil?
              required_positional += 1
            end
          end
        end
        i += 1
      end
      [required_positional, positional_slots, has_rest, required_keyword]
    end

    # True when call(arguments) can be invoked with exactly one positional
    # argument: no required keyword parameters and at least one positional
    # parameter slot (req/opt/rest). Rejects def call(**options),
    # def call(flag:), def call(*args, flag:), and similar signatures.
    def positional_callable?(tokens)
      shape = parameter_shape(tokens)
      return false if shape[3]
      return false if shape[0] > 1

      shape[2] || shape[1] >= 1
    end

    # True when call(arguments, context) has exactly two required
    # positional parameters and no required keyword parameter.
    def context_callable?(tokens)
      shape = parameter_shape(tokens)
      shape[0] == 2 && shape[1] == 2 && !shape[2] && !shape[3]
    end

    def byte_length(string)
      ::String.instance_method(:bytesize).bind(string).call
    end

    def encodable_string?(string)
      tag = ::String.instance_method(:encoding).bind(string).call
      (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
        ::String.instance_method(:valid_encoding?).bind(string).call
    end

    def exact_class(value)
      ::Kernel.instance_method(:class).bind(value).call
    rescue TypeError
      nil
    end
  end
end
