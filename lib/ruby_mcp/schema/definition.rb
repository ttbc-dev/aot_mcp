# frozen_string_literal: true

require_relative "../protocol/json_codec"

module RubyMCP
  # JSON Schema declaration boundary (M1-E, issue #27). Validates a
  # declaration against the bounded subset pinned by
  # docs/protocol-core.md §8 (pc-sch-*) BEFORE it can be registered or
  # advertised: malformed declarations and valid-but-unsupported
  # declarations are separate, explicit failure classes — never a
  # silently widened or silently ignored declaration.
  #
  # Dialect: JSON Schema 2020-12. An absent $schema member defaults to
  # it (pc-sch-default); the canonical URI — with or without the
  # trailing "#" fragment — is the only accepted explicit dialect
  # (pc-sch-canonical); every other $schema value is Unsupported
  # (pc-sch-other-dialect). A $schema member anywhere but the root is
  # Unsupported too: it would switch the evaluation dialect, which
  # cannot be tolerated as an annotation.
  #
  # Supported assertion keywords (the full accepted set — every other
  # member key is Unsupported): type (incl. union arrays), properties,
  # required, additionalProperties (boolean or subschema), items
  # (single subschema — the array/tuple form is Unsupported), enum,
  # const, minimum/maximum, minLength/maxLength, minItems/maxItems.
  # Tolerated annotation members: title, description, default, and
  # $schema at the root. Annotations outside that set — $comment,
  # readOnly/writeOnly, examples, deprecated, content* — are
  # Unsupported, not ignored (pc-sch-unsupported).
  #
  # Boolean schemas are supported in every subschema position
  # (properties values, items, additionalProperties) and rejected at
  # the root: declare's root must be a schema object — a boolean root
  # is a valid-but-unsupported declaration (pc-sch-boolean). The
  # stronger tool boundary is declare_tool_root, which additionally
  # requires root type:"object" (pc-sch-root).
  #
  # declare(value) -> Accepted | Invalid | Unsupported:
  #   Accepted#schema    — a deep copy of the declaration, deep-frozen;
  #                        the caller's value is never retained or
  #                        mutated (ownership: the accepted schema is
  #                        fully module-owned).
  #   Invalid#path/#reason     — malformed: not a supported JSON value
  #                        (non-JSON objects, cycles, non-String keys,
  #                        non-finite numbers), a bad keyword value
  #                        shape, a subschema that is not an object or
  #                        boolean, or a declaration over the declared
  #                        bounds. path is a deterministic dotted
  #                        member path from "$" — deterministic, not
  #                        unambiguous: member names containing "."
  #                        are joined verbatim, so paths are
  #                        diagnostics for humans and tests, never an
  #                        equality key across different schemas.
  #   Unsupported#path/#reason — valid JSON Schema outside the subset:
  #                        unsupported dialect, unknown member keyword,
  #                        boolean root, or items in array form.
  #
  # Bounds (pc-sch-bounds): MAX_DEPTH 64 subschema levels,
  # MAX_SUBSCHEMAS 10,000 schema nodes; the JSON-domain copy pass
  # additionally bounds total values (MAX_JSON_VALUES) and total
  # container depth (MAX_JSON_DEPTH — schema containers account for
  # ~2 JSON levels per subschema level, leaf values get a further
  # bounded margin). No network/file resolution, no regex translation,
  # no eval, no external gems.
  module Schema
    module Definition
      DIALECT = "https://json-schema.org/draft/2020-12/schema"
      MAX_DEPTH = 64
      MAX_SUBSCHEMAS = 10_000
      MAX_JSON_DEPTH = 256
      MAX_JSON_VALUES = 100_000

      TYPES = %w[object array string integer number boolean null].freeze

      # (Bound base-class methods — `X.instance_method(:m).bind(v).call`
      # — drive every probe on raw input, so an overridden method — a
      # subclass override, or under CRuby a singleton def on a plain
      # Hash/Array/String instance — cannot spoof a domain class or
      # fabricate the canonical copy. Under Spinel, `bind` compiles only
      # on a call-result receiver: the UnboundMethod is fetched inline
      # or into a method-local, never held in a constant, and
      # `Object#equal?` — not `BasicObject#equal?` — is the identity
      # probe because Spinel's method table does not expose BasicObject.)

      ASSERTION_KEYWORDS = %w[
        type properties required additionalProperties items
        enum const minimum maximum minLength maxLength minItems maxItems
      ].freeze
      ANNOTATION_KEYWORDS = %w[title description default $schema].freeze

      # The declaration is supported. #schema is a deep-frozen,
      # module-owned copy — mutating it raises FrozenError.
      class Accepted
        attr_reader :schema

        def initialize(schema)
          @schema = schema
          freeze
        end
      end

      # Malformed declaration — deterministic path + reason.
      class Invalid
        attr_reader :path, :reason

        def initialize(path:, reason:)
          @path = path
          @reason = reason
          freeze
        end
      end

      # Valid JSON Schema outside the supported subset — deterministic
      # path + reason. Deliberately distinct from Invalid so callers
      # never conflate "we do not implement this" with "this is broken"
      # (pc-sch-unsupported vs pc-sch-malformed).
      class Unsupported
        attr_reader :path, :reason

        def initialize(path:, reason:)
          @path = path
          @reason = reason
          freeze
        end
      end

      # Validate a schema declaration. Returns Accepted with a
      # deep-frozen module-owned copy, or Invalid / Unsupported with a
      # deterministic path and reason. The input is read only.
      def self.declare(value)
        unless ::Hash.equal?(domain_class(value))
          # A boolean root is valid JSON Schema but outside the
          # documented subset boundary — boolean schemas are supported
          # in subschema positions only. Anything else (scalar, null,
          # array, non-JSON input) is not a schema at all.
          if json_boolean?(value)
            return Unsupported.new(path: "$",
                                   reason: "boolean root schemas are not supported; the root must be a schema object")
          end
          return invalid("$", "schema root must be a schema object")
        end

        canonical =
          begin
            # One bounded pass validates the JSON domain (cycles,
            # unsupported values, non-String keys, non-finite numbers,
            # invalid string encodings) AND produces the defensive copy
            # — the accepted outcome never aliases the caller's
            # structure. The codec's own wire-oriented bounds are not
            # reused: a legitimately 64-level schema nests JSON
            # containers ~129 deep, over the codec's 100. A schema at
            # the declaration bound can therefore exceed the wire
            # bound — encoding for advertisement fails explicitly at
            # that boundary (M1-C), never silently.
            copy_json_value(value, [], [MAX_JSON_VALUES])
          rescue Protocol::CodecError
            return invalid("$", "declaration is not a supported JSON value")
          end

        outcome = walk_schema(canonical, "$", 0, [0], true)
        return outcome if outcome

        Accepted.new(deep_freeze(canonical))
      end

      # The tool boundary (pc-sch-root): the declaration must be
      # accepted AND its root must declare type:"object" exactly —
      # unions or absent type do not satisfy the pinned
      # Tool.inputSchema/outputSchema contract.
      def self.declare_tool_root(value)
        outcome = declare(value)
        return outcome unless outcome.is_a?(Accepted)

        unless outcome.schema["type"] == "object"
          return invalid("$", "tool schema root must declare type \"object\"")
        end

        outcome
      end

      # --- Walk -------------------------------------------------------

      # Validates one schema node; returns the failure outcome or nil.
      # +depth+ counts subschema levels (root is 0); +budget+ counts
      # total schema nodes. +root+ marks the top-level schema ($schema
      # is tolerated there only).
      def self.walk_schema(schema, path, depth, budget, root)
        budget[0] += 1
        if budget[0] > MAX_SUBSCHEMAS
          return invalid(path, "schema node count exceeds #{MAX_SUBSCHEMAS}")
        end
        if depth > MAX_DEPTH
          return invalid(path, "schema nesting exceeds #{MAX_DEPTH}")
        end
        return nil if json_boolean?(schema)

        schema.each_key do |keyword|
          member_path = "#{path}.#{keyword}"
          if ASSERTION_KEYWORDS.include?(keyword)
            outcome = check_assertion(keyword, schema[keyword], member_path,
                                      depth, budget)
            return outcome if outcome
          elsif ANNOTATION_KEYWORDS.include?(keyword)
            outcome = check_annotation(keyword, schema[keyword],
                                       member_path, root)
            return outcome if outcome
          else
            return Unsupported.new(path: member_path,
                                   reason: "unsupported schema keyword \"#{keyword}\"")
          end
        end
        nil
      end

      # --- Assertion keyword value shapes -----------------------------

      def self.check_assertion(keyword, value, path, depth, budget)
        case keyword
        when "type"
          check_type(value, path)
        when "properties"
          return invalid(path, "properties must be an object") unless value.is_a?(Hash)

          value.each do |name, sub|
            outcome = walk_subschema(sub, "#{path}.#{name}", depth, budget)
            return outcome if outcome
          end
          nil
        when "required"
          return invalid(path, "required must be an array") unless value.is_a?(Array)
          # 2020-12 permits an empty required ("elements in the array,
          # if any, MUST be unique strings"), so `[]` is spec-valid —
          # the subset declines it as vacuous, which lands as
          # Unsupported rather than malformed.
          return Unsupported.new(path: path, reason: "required must be a non-empty array") if value.empty?

          value.each do |entry|
            return invalid(path, "required entries must be strings") unless entry.is_a?(String)
          end
          return invalid(path, "required entries must be unique") unless value.uniq.length == value.length

          nil
        when "additionalProperties"
          return invalid(path, "additionalProperties must be a boolean or schema") unless json_schema_node?(value)

          walk_subschema(value, path, depth, budget)
        when "items"
          if value.is_a?(Array)
            return Unsupported.new(path: path,
                                   reason: "items in array (tuple) form is not supported")
          end
          return invalid(path, "items must be a schema or boolean") unless json_schema_node?(value)

          walk_subschema(value, path, depth, budget)
        when "enum"
          return invalid(path, "enum must be an array") unless value.is_a?(Array)
          # 2020-12 words non-emptiness as SHOULD, so `[]` is
          # spec-valid — the subset declines a vacuous enum (it would
          # silently weaken the declaration a tool advertises), which
          # lands as Unsupported rather than malformed.
          return Unsupported.new(path: path, reason: "enum must be a non-empty array") if value.empty?

          nil
        when "const"
          nil # any supported JSON value; the domain was checked up front
        when "minimum", "maximum"
          return invalid(path, "#{keyword} must be a number") unless value.is_a?(Integer) || value.is_a?(Float)

          nil
        when "minLength", "maxLength", "minItems", "maxItems"
          # JSON Schema integer semantics: a number with zero
          # fractional part counts, so an integral Float like 1.0 is a
          # valid count (decoded JSON `1.0` arrives as Float). The
          # accepted copy carries the value verbatim — downstream
          # comparison is unaffected by Float vs Integer.
          return invalid(path, "#{keyword} must be a non-negative integer") unless non_negative_integer?(value)

          nil
        end
      end

      def self.non_negative_integer?(value)
        case value
        when Integer then value >= 0
        when Float then value.finite? && value >= 0 && value == value.truncate
        else false
        end
      end

      def self.check_type(value, path)
        names =
          if value.is_a?(String)
            [value]
          elsif value.is_a?(Array) && value.empty?
            # Unlike required:[]/enum:[], an empty type array is NOT a
            # spec-valid vacuous value: the 2020-12 meta-schema pins
            # minItems:1 on type's array form, so this is a malformed
            # keyword shape (pc-sch-malformed).
            return invalid(path, "type must be a type name or non-empty array of type names")
          elsif value.is_a?(Array) && value.all? { |t| t.is_a?(String) }
            value
          else
            return invalid(path, "type must be a type name or non-empty array of type names")
          end
        names.each do |name|
          unless TYPES.include?(name)
            return invalid(path, "unknown JSON Schema type \"#{name}\"")
          end
        end
        return invalid(path, "type union entries must be unique") unless names.uniq.length == names.length

        nil
      end

      # --- Annotation keyword value shapes ----------------------------

      def self.check_annotation(keyword, value, path, root)
        case keyword
        when "title", "description"
          return invalid(path, "#{keyword} must be a string") unless value.is_a?(String)
        when "$schema"
          # Shape before position: a non-string $schema is malformed in
          # any position (Invalid), never valid-but-unsupported.
          return invalid(path, "$schema must be a string") unless value.is_a?(String)
          unless root
            return Unsupported.new(path: path,
                                   reason: "$schema is only tolerated at the schema root")
          end
          unless value == DIALECT || value == "#{DIALECT}#"
            return Unsupported.new(path: path,
                                   reason: "unsupported JSON Schema dialect \"#{value}\"")
          end
        when "default"
          nil
        end
        nil
      end

      # --- Helpers ----------------------------------------------------

      # A subschema position accepts a schema object or a boolean.
      def self.json_schema_node?(value)
        value.is_a?(Hash) || json_boolean?(value)
      end

      # Identity, not ==: only the literal true/false singletons are
      # boolean schemas. A non-JSON object may overload == (value ==
      # true => true) to spoof a boolean; identity cannot be spoofed
      # that way — the same convention enter_container's cycle check
      # already uses.
      # The receiver's real class — nil for BasicObject-descended input
      # (Kernel#class cannot bind to it), which fails every domain
      # check downstream without dispatching anything on the input.
      def self.domain_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end

      # true/false cannot be subclassed or carry singleton methods, so
      # a real-class check is the only probe needed — no method on the
      # input is consulted.
      def self.json_boolean?(value)
        klass = domain_class(value)
        ::TrueClass.equal?(klass) || ::FalseClass.equal?(klass)
      end

      # Subschema positions outside properties/items/
      # additionalProperties member paths — nil only when the node is a
      # boolean (no walk needed).
      def self.walk_subschema(value, path, depth, budget)
        unless json_schema_node?(value)
          return invalid(path, "subschema must be an object or boolean")
        end

        walk_schema(value, path, depth + 1, budget, false)
      end

      # Domain check + defensive copy in one pass (CodecError on
      # rejection — the shared "no JSON representation" failure type).
      # +ancestors+ carries the live container path for cycle detection
      # and bounds recursion depth; +budget+ bounds total values.
      def self.copy_json_value(value, ancestors, budget)
        budget[0] -= 1
        if budget[0] < 0
          raise Protocol::CodecError, "declaration value count exceeds #{MAX_JSON_VALUES}"
        end
        # Exact-class domain admission: the JSON domain is the six
        # plain classes. A subclass instance — or an object spoofing
        # is_a?/instance_of?/equal?, or a plain Hash/Array/String
        # carrying a singleton override — is rejected as non-JSON-domain
        # before any of its own methods (each/map/encoding/
        # valid_encoding?) can run, so neither domain validation nor the
        # defensive copy can be bypassed or misrouted.
        klass = domain_class(value)
        if ::NilClass.equal?(klass) || ::TrueClass.equal?(klass) ||
           ::FalseClass.equal?(klass) || ::Integer.equal?(klass)
          value
        elsif ::Float.equal?(klass)
          unless value.finite?
            raise Protocol::CodecError, "non-finite number is not a supported JSON value"
          end
          value
        elsif ::String.equal?(klass)
          unless encodable_string?(value)
            raise Protocol::CodecError, "string is not valid UTF-8 JSON content"
          end
          String.new(value)
        elsif ::Array.equal?(klass)
          enter_container(value, ancestors)
          out = []
          ::Array.instance_method(:each).bind(value).call do |element|
            out << copy_json_value(element, ancestors, budget)
          end
          ancestors.pop
          out
        elsif ::Hash.equal?(klass)
          enter_container(value, ancestors)
          # Hash.new, not {}: under Spinel a plain-String literal key in
          # the store below narrows the inferred hash to String-keyed
          # and rejects Hash/Array member values; a constructed Hash
          # stays generic. Semantically identical (nil default).
          out = Hash.new
          pairs = 0
          ::Hash.instance_method(:each).bind(value).call do |key, element|
            pairs += 1
            unless ::String.equal?(domain_class(key)) && encodable_string?(key)
              raise Protocol::CodecError, "object key must be a valid UTF-8 String"
            end
            out[String.new(key)] = copy_json_value(element, ancestors, budget)
          end
          # A compare_by_identity input can carry string-equal-but-
          # distinct keys that collapse in an ordinary hash — a decoded
          # JSON object never contains them, so a shrinking copy means
          # the input was outside the JSON domain.
          if out.size != pairs
            raise Protocol::CodecError, "object keys must be distinct strings"
          end
          ancestors.pop
          out
        else
          # No interpolation: klass's own to_s/inspect is user-defined
          # code and may raise — the refusal must be a plain CodecError.
          raise Protocol::CodecError, "declaration contains a non-JSON value"
        end
      end

      def self.enter_container(container, ancestors)
        if ancestors.any? { |open| ::Object.instance_method(:equal?).bind(open).call(container) }
          raise Protocol::CodecError, "cyclic declaration cannot be accepted"
        end
        if ancestors.length >= MAX_JSON_DEPTH
          raise Protocol::CodecError, "declaration nests deeper than #{MAX_JSON_DEPTH}"
        end
        ancestors.push(container)
      end

      # Wire strings are UTF-8 text: UTF-8 or US-ASCII tag and bytes
      # valid for it. Deliberately duplicated from
      # protocol/json_codec.rb#encodable_string? — the two modules'
      # bound constants intentionally diverge, so the helpers cannot
      # share the codec's private implementation; keep the rules
      # behaviorally identical (test/schema/definition_test.rb's
      # binary/invalid-encoding cases cover both sides).
      def self.encodable_string?(string)
        tag = ::String.instance_method(:encoding).bind(string).call
        (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
          ::String.instance_method(:valid_encoding?).bind(string).call
      end

      def self.deep_freeze(value)
        case value
        when Hash
          value.each_value { |v| deep_freeze(v) }
        when Array
          value.each { |v| deep_freeze(v) }
        end
        value.freeze
      end

      def self.invalid(path, reason)
        Invalid.new(path: path, reason: reason)
      end

      private_class_method :walk_schema, :check_assertion, :check_type,
                           :check_annotation, :json_schema_node?,
                           :json_boolean?, :domain_class,
                           :non_negative_integer?, :walk_subschema,
                           :copy_json_value,
                           :enter_container, :encodable_string?,
                           :deep_freeze, :invalid
    end
  end
end
