# frozen_string_literal: true

require_relative "definition"

module RubyMCP
  # Schema declaration boundary (M1-E, issue #27) and bounded instance
  # evaluation (M1-F, issue #28) for the JSON Schema 2020-12 subset
  # pinned by docs/protocol-core.md §8. Registration, dispatch and RPC
  # error mapping are M1-G/M1-H/M2 concerns and never live here.
  module Schema
    # Bounded instance validator for the accepted M1-E subset.
    #
    # Entry points:
    #   Validator.validate(declaration, instance)
    #       Validates the declaration through Definition.declare and
    #       evaluates +instance+ against the resulting module-owned
    #       copy. A Definition::Accepted contributes its schema to the
    #       same gate (it is revalidated), so neither a raw hash nor a
    #       forged Accepted can bypass the declaration boundary.
    #   Validator.validate_tool(declaration, instance)
    #       Same, but the declaration must also pass
    #       Definition.declare_tool_root (root type "object") — the tool
    #       arguments / structured output boundary.
    #
    # Outcomes (plain frozen classes, no exceptions for expected
    # failures):
    #   Valid
    #       The instance satisfies the declaration.
    #   Invalid#errors
    #       A frozen array of 1..MAX_ERRORS Error objects. Each error
    #       carries instance_path, schema_path, keyword and a stable
    #       reason. keyword is nil for an instance-domain rejection
    #       (the value is not a supported JSON value); a false boolean
    #       subschema reports keyword "false" at its own schema_path.
    #   InvalidDefinition#path/#reason/#kind
    #       The declaration failed M1-E validation before evaluation.
    #       kind is "invalid" (malformed) or "unsupported"
    #       (valid-but-outside-subset) — the M1-E distinction is never
    #       collapsed.
    #   BudgetExceeded#unit/#limit/#path/#reason
    #       An explicit evaluation bound was exhausted. unit is one of
    #       "work", "errors", "instance-depth", "evaluation-depth".
    #
    # Paths: dotted member paths from "$", matching M1-E's diagnostic
    # convention (`$.a`, `$.a[0]`, `$.properties.a.type`). Array items
    # append `[index]`; member names are joined verbatim (paths are
    # deterministic diagnostics, never a cross-schema equality key).
    #
    # Limits and units (documented constants, fail closed):
    #   MAX_WORK = 5,000
    #       One unit per instance value admitted/canonicalized, per schema-node
    #       evaluation, per required/property/items/additionalProperties
    #       loop step, and per JSON-equality step (enum/const/nested
    #       comparison). Exhaustion -> BudgetExceeded(unit: "work").
    #   MAX_ERRORS = 100
    #       Maximum recorded validation errors. Exactly 100 errors is
    #       Invalid with 100 entries; attempting error 101 ->
    #       BudgetExceeded(unit: "errors").
    #   MAX_INSTANCE_DEPTH = 100
    #       Maximum nested instance containers (matches the JSON codec's
    #       wire depth bound). 100 nested containers admitted; the 101st
    #       -> BudgetExceeded(unit: "instance-depth").
    #   MAX_EVALUATION_DEPTH = 64
    #       Schema recursion levels (root 0), matching M1-E's
    #       MAX_DEPTH. Accepted declarations cannot exceed it; the guard
    #       is fail-closed defense in depth.
    #
    # Precedence (deterministic):
    #   1. Declaration gate first — a bad declaration is
    #      InvalidDefinition; the instance is never inspected.
    #   2. Instance JSON-domain admission in pre-order (member insertion
    #      order, array index order): non-JSON/cyclic -> Invalid
    #      (keyword nil), depth/work exhaustion -> BudgetExceeded. The
    #      first failure encountered wins.
    #   3. Schema evaluation in the fixed KEYWORD_ORDER below, then
    #      schema/instance member insertion order within a keyword.
    #      Every applicable keyword is evaluated and errors are
    #      collected up to the error-count bound.
    #
    # The validator is pure: it never mutates the instance or schema,
    # never coerces types, never applies defaults, and never resolves
    # external references. Accepted schemas are read from M1-E's
    # deep-frozen module-owned copy. Raw input values are only read via
    # exact-class checks and bound base-class methods, and admitted
    # instances are canonicalized into a module-owned plain copy (with
    # String.new keys/values) before evaluation, so singleton overrides
    # on containers, keys, or values cannot spoof the JSON domain or
    # its object lookups.
    module Validator
      MAX_EVALUATION_DEPTH = 64
      MAX_INSTANCE_DEPTH = 100
      MAX_WORK = 5_000
      MAX_ERRORS = 100

      # Fixed keyword evaluation order (independent of declaration hash
      # insertion order). Only keywords accepted by M1-E appear here.
      KEYWORD_ORDER = %w[
        type enum const minimum maximum minLength maxLength
        minItems maxItems required properties additionalProperties items
      ].freeze

      # The instance satisfies the declaration.
      class Valid
        def initialize
          freeze
        end
      end

      # One deterministic schema violation.
      class Error
        attr_reader :instance_path, :schema_path, :keyword, :reason

        def initialize(instance_path:, schema_path:, keyword:, reason:)
          @instance_path = instance_path
          @schema_path = schema_path
          @keyword = keyword
          @reason = reason
          freeze
        end
      end

      # The instance violates the declaration; errors is a frozen
      # bounded list (1..MAX_ERRORS).
      class Invalid
        attr_reader :errors

        def initialize(errors)
          @errors = errors.freeze
          freeze
        end
      end

      # The declaration itself failed M1-E validation before evaluation.
      class InvalidDefinition
        attr_reader :path, :reason, :kind

        def initialize(path:, reason:, kind:)
          @path = path
          @reason = reason
          @kind = kind
          freeze
        end
      end

      # An explicit evaluation bound was exhausted — fail closed.
      class BudgetExceeded
        attr_reader :unit, :limit, :path, :reason

        def initialize(unit:, limit:, path:, reason:)
          @unit = unit
          @limit = limit
          @path = path
          @reason = reason
          freeze
        end
      end

      # Per-call mutable evaluation state. Never shared between calls.
      class Run
        attr_accessor :work, :errors, :halt

        def initialize
          @work = MAX_WORK
          @errors = []
          @halt = nil
        end
      end

      # Validate +instance+ against +declaration+ (raw declaration or a
      # Definition::Accepted).
      def self.validate(declaration, instance)
        validate_with(declaration, instance, false)
      end

      # Tool boundary variant: the declaration must also satisfy
      # Definition.declare_tool_root (root type "object").
      def self.validate_tool(declaration, instance)
        validate_with(declaration, instance, true)
      end

      def self.validate_with(declaration, instance, tool_root)
        resolved = resolve_declaration(declaration, tool_root)
        return resolved if InvalidDefinition.equal?(exact_class(resolved))

        run = Run.new
        canonical = admit_instance(instance, [], "$", run)
        return run.halt unless run.halt.nil?

        evaluated = evaluate_node(resolved, canonical, "$", "$", 0, run)
        return evaluated if evaluated
        return run.halt unless run.halt.nil?

        if run.errors.empty?
          Valid.new
        else
          Invalid.new(run.errors)
        end
      end

      # --- Declaration gate -------------------------------------------

      def self.resolve_declaration(declaration, tool_root)
        schema_input = declaration
        if Definition::Accepted.equal?(exact_class(declaration))
          schema_input = declaration.schema
        end

        outcome =
          if tool_root
            Definition.declare_tool_root(schema_input)
          else
            Definition.declare(schema_input)
          end

        if Definition::Accepted.equal?(exact_class(outcome))
          outcome.schema
        else
          kind = Definition::Unsupported.equal?(exact_class(outcome)) ? "unsupported" : "invalid"
          InvalidDefinition.new(path: outcome.path, reason: outcome.reason, kind: kind)
        end
      end

      # --- Instance JSON-domain admission -----------------------------

      # One bounded pre-order pass: exact JSON classes only, valid UTF-8
      # strings, no non-finite numbers, no cycles, no identity-keyed
      # hashes, bounded container depth and work. Returns a module-owned
      # canonical copy (plain Strings/Arrays/Hashes with object keys
      # copied via String.new), so singleton overrides on the caller's
      # containers, values, or keys can never reach evaluation; the
      # caller's instance is never mutated or retained. Admission
      # failures are recorded on run.halt and yield nil.
      def self.admit_instance(value, ancestors, ipath, run)
        return nil unless run.halt.nil?
        return nil if spend(run, ipath)

        klass = exact_class(value)
        if ::NilClass.equal?(klass) || ::TrueClass.equal?(klass) ||
           ::FalseClass.equal?(klass) || ::Integer.equal?(klass)
          return value
        elsif ::Float.equal?(klass)
          unless value.finite?
            return reject_instance(run, ipath, "instance contains a non-finite number")
          end
          return value
        elsif ::String.equal?(klass)
          unless encodable_string?(value)
            return reject_instance(
              run,
              ipath,
              "instance contains a string that is not valid UTF-8 JSON content"
            )
          end
          return String.new(value)
        elsif ::Array.equal?(klass)
          halt = enter_container(value, ancestors, ipath)
          unless halt.nil?
            run.halt = halt
            return nil
          end

          length = ::Array.instance_method(:length).bind(value).call
          out = []
          index = 0
          while index < length && run.halt.nil?
            element = ::Array.instance_method(:[]).bind(value).call(index)
            copy = admit_instance(element, ancestors, "#{ipath}[#{index}]", run)
            out << copy if run.halt.nil?
            index += 1
          end
          ancestors.pop
          return nil unless run.halt.nil?
          return out
        elsif ::Hash.equal?(klass)
          if identity_hash?(value)
            return reject_instance(
              run,
              ipath,
              "instance object must be a regular String-keyed Hash"
            )
          end

          halt = enter_container(value, ancestors, ipath)
          unless halt.nil?
            run.halt = halt
            return nil
          end

          out = Hash.new
          ::Hash.instance_method(:each).bind(value).call do |key, element|
            break unless run.halt.nil?

            key_klass = exact_class(key)
            unless ::String.equal?(key_klass) && encodable_string?(key)
              reject_instance(
                run,
                ipath,
                "instance object keys must be valid UTF-8 Strings"
              )
              break
            end
            key_copy = String.new(key)
            child = admit_instance(element, ancestors, "#{ipath}.#{key_copy}", run)
            break unless run.halt.nil?

            out[key_copy] = child
          end
          ancestors.pop
          return nil unless run.halt.nil?
          return out
        else
          return reject_instance(
            run,
            ipath,
            "instance contains a value outside the supported JSON domain"
          )
        end
      end

      def self.enter_container(container, ancestors, ipath)
        if ancestors.any? { |open| ::Object.instance_method(:equal?).bind(open).call(container) }
          return instance_rejection(ipath, "instance contains a cyclic structure")
        end
        if ancestors.length >= MAX_INSTANCE_DEPTH
          return BudgetExceeded.new(
            unit: "instance-depth",
            limit: MAX_INSTANCE_DEPTH,
            path: ipath,
            reason: "instance nesting exceeds #{MAX_INSTANCE_DEPTH} containers"
          )
        end
        ancestors.push(container)
        nil
      end

      def self.instance_rejection(ipath, reason)
        Invalid.new([Error.new(instance_path: ipath, schema_path: "$",
                               keyword: nil, reason: reason)])
      end
      def self.reject_instance(run, ipath, reason)
        run.halt = instance_rejection(ipath, reason)
        nil
      end


      # --- Bounds helpers ---------------------------------------------

      def self.spend(run, ipath)
        run.work -= 1
        return false if run.work >= 0

        run.halt = BudgetExceeded.new(
          unit: "work",
          limit: MAX_WORK,
          path: ipath,
          reason: "evaluation work exceeds #{MAX_WORK} units"
        )
        true
      end

      def self.record_error(run, ipath, spath, keyword, reason)
        if run.errors.length >= MAX_ERRORS
          run.halt = BudgetExceeded.new(
            unit: "errors",
            limit: MAX_ERRORS,
            path: ipath,
            reason: "validation error count exceeds #{MAX_ERRORS}"
          )
          return run.halt
        end
        run.errors << Error.new(instance_path: ipath, schema_path: spath,
                                keyword: keyword, reason: reason)
        nil
      end

      # --- Schema evaluation ------------------------------------------

      def self.evaluate_node(schema, instance, ipath, spath, depth, run)
        return run.halt if run.halt
        if depth > MAX_EVALUATION_DEPTH
          return BudgetExceeded.new(
            unit: "evaluation-depth",
            limit: MAX_EVALUATION_DEPTH,
            path: ipath,
            reason: "evaluation recursion exceeds #{MAX_EVALUATION_DEPTH} schema levels"
          )
        end
        return run.halt if spend(run, ipath)

        schema_klass = exact_class(schema)
        if ::TrueClass.equal?(schema_klass)
          return nil
        elsif ::FalseClass.equal?(schema_klass)
          return record_error(run, ipath, spath, "false",
                              "false schema rejects every instance")
        end

        KEYWORD_ORDER.each do |keyword|
          next unless schema.key?(keyword)

          value = schema[keyword]
          outcome = check_keyword(keyword, value, schema, instance,
                                  ipath, spath, depth, run)
          return outcome if outcome
          return run.halt if run.halt
        end
        nil
      end

      def self.check_keyword(keyword, value, schema, instance, ipath, spath,
                              depth, run)
        case keyword
        when "type"
          check_type(value, instance, ipath, spath, run)
        when "enum"
          check_enum(value, instance, ipath, spath, run)
        when "const"
          check_const(value, instance, ipath, spath, run)
        when "minimum"
          check_minimum(value, instance, ipath, spath, run)
        when "maximum"
          check_maximum(value, instance, ipath, spath, run)
        when "minLength"
          check_min_length(value, instance, ipath, spath, run)
        when "maxLength"
          check_max_length(value, instance, ipath, spath, run)
        when "minItems"
          check_min_items(value, instance, ipath, spath, run)
        when "maxItems"
          check_max_items(value, instance, ipath, spath, run)
        when "required"
          check_required(value, instance, ipath, spath, run)
        when "properties"
          check_properties(value, instance, ipath, spath, depth, run)
        when "additionalProperties"
          declared = schema.key?("properties") ? schema["properties"] : nil
          check_additional_properties(value, declared, instance,
                                      ipath, spath, depth, run)
        when "items"
          check_items(value, instance, ipath, spath, depth, run)
        end
      end

      def self.check_type(names_value, instance, ipath, spath, run)
        names =
          if ::String.equal?(exact_class(names_value))
            [names_value]
          else
            names_value
          end

        matches = false
        index = 0
        while index < names.length && !matches
          matches = type_matches?(names[index], instance)
          index += 1
        end
        return nil if matches

        expected = names.join(" or ")
        record_error(run, ipath, "#{spath}.type", "type",
                     "expected type #{expected}, got #{instance_type_name(instance)}")
      end

      def self.type_matches?(name, instance)
        klass = exact_class(instance)
        case name
        when "null"
          ::NilClass.equal?(klass)
        when "boolean"
          ::TrueClass.equal?(klass) || ::FalseClass.equal?(klass)
        when "string"
          ::String.equal?(klass)
        when "array"
          ::Array.equal?(klass)
        when "object"
          ::Hash.equal?(klass)
        when "number"
          ::Integer.equal?(klass) || ::Float.equal?(klass)
        when "integer"
          integer_value?(instance, klass)
        else
          false
        end
      end

      def self.integer_value?(value, klass)
        return true if ::Integer.equal?(klass)
        return false unless ::Float.equal?(klass)
        return false unless value.finite?

        value == value.truncate
      end

      def self.instance_type_name(instance)
        klass = exact_class(instance)
        if ::NilClass.equal?(klass)
          "null"
        elsif ::TrueClass.equal?(klass) || ::FalseClass.equal?(klass)
          "boolean"
        elsif ::String.equal?(klass)
          "string"
        elsif ::Array.equal?(klass)
          "array"
        elsif ::Hash.equal?(klass)
          "object"
        elsif ::Integer.equal?(klass) || ::Float.equal?(klass)
          "number"
        else
          "unsupported"
        end
      end

      def self.check_enum(enum_values, instance, ipath, spath, run)
        found = false
        index = 0
        length = ::Array.instance_method(:length).bind(enum_values).call
        while index < length && !found && run.halt.nil?
          candidate = ::Array.instance_method(:[]).bind(enum_values).call(index)
          found = json_equal?(candidate, instance, run, ipath)
          index += 1
        end
        return run.halt if run.halt
        return nil if found

        record_error(run, ipath, "#{spath}.enum", "enum",
                     "instance does not equal any enum value")
      end

      def self.check_const(const_value, instance, ipath, spath, run)
        equal = json_equal?(const_value, instance, run, ipath)
        return run.halt if run.halt
        return nil if equal

        record_error(run, ipath, "#{spath}.const", "const",
                     "instance does not equal the const value")
      end

      def self.check_minimum(minimum, instance, ipath, spath, run)
        return nil unless numeric_instance?(instance)
        return nil unless instance < minimum

        record_error(run, ipath, "#{spath}.minimum", "minimum",
                     "instance is less than minimum")
      end

      def self.check_maximum(maximum, instance, ipath, spath, run)
        return nil unless numeric_instance?(instance)
        return nil unless instance > maximum

        record_error(run, ipath, "#{spath}.maximum", "maximum",
                     "instance is greater than maximum")
      end

      def self.numeric_instance?(instance)
        klass = exact_class(instance)
        ::Integer.equal?(klass) || ::Float.equal?(klass)
      end

      def self.check_min_length(minimum, instance, ipath, spath, run)
        return nil unless ::String.equal?(exact_class(instance))
        length = ::String.instance_method(:length).bind(instance).call
        return nil unless length < minimum

        record_error(run, ipath, "#{spath}.minLength", "minLength",
                     "string is shorter than minLength")
      end

      def self.check_max_length(maximum, instance, ipath, spath, run)
        return nil unless ::String.equal?(exact_class(instance))
        length = ::String.instance_method(:length).bind(instance).call
        return nil unless length > maximum

        record_error(run, ipath, "#{spath}.maxLength", "maxLength",
                     "string is longer than maxLength")
      end

      def self.check_min_items(minimum, instance, ipath, spath, run)
        return nil unless ::Array.equal?(exact_class(instance))
        length = ::Array.instance_method(:length).bind(instance).call
        return nil unless length < minimum

        record_error(run, ipath, "#{spath}.minItems", "minItems",
                     "array has fewer items than minItems")
      end

      def self.check_max_items(maximum, instance, ipath, spath, run)
        return nil unless ::Array.equal?(exact_class(instance))
        length = ::Array.instance_method(:length).bind(instance).call
        return nil unless length > maximum

        record_error(run, ipath, "#{spath}.maxItems", "maxItems",
                     "array has more items than maxItems")
      end

      def self.check_required(required, instance, ipath, spath, run)
        return nil unless ::Hash.equal?(exact_class(instance))

        index = 0
        length = ::Array.instance_method(:length).bind(required).call
        while index < length
          return run.halt if spend(run, ipath)

          name = ::Array.instance_method(:[]).bind(required).call(index)
          unless object_key?(instance, name)
            outcome = record_error(run, ipath, "#{spath}.required", "required",
                                   "missing required property \"#{name}\"")
            return outcome if outcome
          end
          index += 1
        end
        nil
      end

      def self.check_properties(properties_schema, instance, ipath, spath, depth, run)
        return nil unless ::Hash.equal?(exact_class(instance))

        outcome = nil
        ::Hash.instance_method(:each).bind(properties_schema).call do |name, subschema|
          if spend(run, ipath)
            outcome = run.halt
            break
          end
          if object_key?(instance, name)
            value = object_get(instance, name)
            outcome = evaluate_node(subschema, value, "#{ipath}.#{name}",
                                    "#{spath}.properties.#{name}", depth + 1, run)
            break if outcome
          end
        end
        outcome
      end

      def self.check_additional_properties(additional_schema, properties_schema,
                                           instance, ipath, spath, depth, run)
        return nil unless ::Hash.equal?(exact_class(instance))

        outcome = nil
        ::Hash.instance_method(:each).bind(instance).call do |key, value|
          if spend(run, ipath)
            outcome = run.halt
            break
          end
          key_copy = String.new(key)
          declared = properties_schema &&
                     ::Hash.instance_method(:key?).bind(properties_schema).call(key_copy)
          next if declared

          outcome = evaluate_node(additional_schema, value,
                                  "#{ipath}.#{key_copy}",
                                  "#{spath}.additionalProperties", depth + 1, run)
          break if outcome
        end
        outcome
      end

      def self.check_items(items_schema, instance, ipath, spath, depth, run)
        return nil unless ::Array.equal?(exact_class(instance))

        length = ::Array.instance_method(:length).bind(instance).call
        index = 0
        while index < length
          return run.halt if spend(run, ipath)

          value = ::Array.instance_method(:[]).bind(instance).call(index)
          outcome = evaluate_node(items_schema, value, "#{ipath}[#{index}]",
                                  "#{spath}.items", depth + 1, run)
          return outcome if outcome
          index += 1
        end
        nil
      end

      # --- JSON-semantic equality -------------------------------------

      # Equality per JSON Schema: numbers compare mathematically across
      # Integer/Float (1 == 1.0), booleans are not numbers, null only
      # equals null, strings by value, arrays ordered by length/element,
      # objects by unordered key set with recursive value equality.
      def self.json_equal?(left, right, run, ipath)
        return false if spend(run, ipath)

        left_klass = exact_class(left)
        right_klass = exact_class(right)

        if numeric_klass?(left_klass) && numeric_klass?(right_klass)
          return left == right
        end

        if ::NilClass.equal?(left_klass)
          ::NilClass.equal?(right_klass)
        elsif ::TrueClass.equal?(left_klass)
          ::TrueClass.equal?(right_klass)
        elsif ::FalseClass.equal?(left_klass)
          ::FalseClass.equal?(right_klass)
        elsif ::String.equal?(left_klass) && ::String.equal?(right_klass)
          ::String.instance_method(:==).bind(left).call(right)
        elsif ::Array.equal?(left_klass) && ::Array.equal?(right_klass)
          equal_arrays?(left, right, run, ipath)
        elsif ::Hash.equal?(left_klass) && ::Hash.equal?(right_klass)
          equal_hashes?(left, right, run, ipath)
        else
          false
        end
      end

      def self.numeric_klass?(klass)
        ::Integer.equal?(klass) || ::Float.equal?(klass)
      end

      def self.equal_arrays?(left, right, run, ipath)
        left_length = ::Array.instance_method(:length).bind(left).call
        right_length = ::Array.instance_method(:length).bind(right).call
        return false unless left_length == right_length

        index = 0
        while index < left_length
          left_value = ::Array.instance_method(:[]).bind(left).call(index)
          right_value = ::Array.instance_method(:[]).bind(right).call(index)
          equal = json_equal?(left_value, right_value, run, ipath)
          return false if run.halt
          return false unless equal
          index += 1
        end
        true
      end

      def self.equal_hashes?(left, right, run, ipath)
        left_size = ::Hash.instance_method(:size).bind(left).call
        right_size = ::Hash.instance_method(:size).bind(right).call
        return false unless left_size == right_size

        outcome = true
        ::Hash.instance_method(:each).bind(left).call do |key, left_value|
          if spend(run, ipath)
            outcome = false
            break
          end
          key_copy = String.new(key)
          unless ::Hash.instance_method(:key?).bind(right).call(key_copy)
            outcome = false
            break
          end
          right_value = ::Hash.instance_method(:[]).bind(right).call(key_copy)
          equal = json_equal?(left_value, right_value, run, ipath)
          if run.halt || !equal
            outcome = false
            break
          end
        end
        outcome
      end

      # --- Raw-value probes and base-class readers --------------------

      def self.object_key?(hash, key)
        ::Hash.instance_method(:key?).bind(hash).call(key)
      end

      def self.object_get(hash, key)
        ::Hash.instance_method(:[]).bind(hash).call(key)
      end

      def self.identity_hash?(hash)
        ::Hash.instance_method(:compare_by_identity?).bind(hash).call
      end

      # Exact class via Kernel#class bound to the value; nil for
      # BasicObject descendants (fails every domain check without
      # dispatching anything on the input).
      def self.exact_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end

      def self.encodable_string?(string)
        tag = ::String.instance_method(:encoding).bind(string).call
        (::Encoding::UTF_8.equal?(tag) || ::Encoding::US_ASCII.equal?(tag)) &&
          ::String.instance_method(:valid_encoding?).bind(string).call
      end

      private_class_method :validate_with, :resolve_declaration,
                           :admit_instance,
                           :enter_container, :instance_rejection,
                           :reject_instance, :spend,
                           :record_error, :evaluate_node, :check_keyword,
                           :check_type, :type_matches?, :integer_value?,
                           :instance_type_name, :check_enum, :check_const,
                           :check_minimum, :check_maximum,
                           :numeric_instance?, :check_min_length,
                           :check_max_length, :check_min_items,
                           :check_max_items, :check_required,
                           :check_properties, :check_additional_properties,
                           :check_items, :json_equal?, :numeric_klass?,
                           :equal_arrays?, :equal_hashes?, :object_key?,
                           :object_get, :identity_hash?, :exact_class,
                           :encodable_string?
    end
  end
end
