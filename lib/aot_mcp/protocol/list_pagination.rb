# frozen_string_literal: true

require_relative "json_codec"
require_relative "payload"

module AotMCP
  module Protocol
    # Internal bounded pagination helper for tools/list (v0.2.0, issue
    # #115; ADR 0012). Cursors are stateless, deterministic opaque
    # strings carrying the page offset, page size, registry fingerprint
    # and an integrity checksum. No server-side cursor history exists.
    #
    # This module is internal (not documented public API); ToolRegistry,
    # Boundary::Surface and callers share the same page selection and
    # cursor validation so a cursor issued through one seam is rejected
    # for any different registry, page size or tampered value.
    module ListPagination
      MIN_PAGE_SIZE = 1
      MAX_PAGE_SIZE = 256
      MAX_CURSOR_BYTES = 256
      MAX_LIST_BYTES = 1_048_576

      CURSOR_VERSION = "v1"
      DELIMITER_BYTE = 45 # "-"
      CURSOR_MAX_FIELD_BYTES = 8
      FINGERPRINT_SEED = 2_166_136_261 # FNV-1a 32-bit offset basis
      CURSOR_SEED = 3_035_036_690 # distinct deterministic seed
      FNV_PRIME = 16_777_619
      MASK32 = 4_294_967_295

      DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
      HEX_DIGITS = "0123456789abcdef"

      # Internal control-flow outcomes; public seams translate these to
      # ToolRegistry::InvalidCursorError / -32602 and LimitExceededError /
      # sanitized -32603.
      class InvalidCursor < StandardError; end
      class LimitExceeded < StandardError; end

      # Validate the shared page_size option: exact Integer in 1..256.
      # Raises ArgumentError eagerly on any other value.
      def self.validate_page_size!(page_size)
        klass = exact_class(page_size)
        unless ::Integer.equal?(klass)
          raise ArgumentError, "page_size must be an exact Integer in #{MIN_PAGE_SIZE}..#{MAX_PAGE_SIZE}"
        end
        if page_size < MIN_PAGE_SIZE || page_size > MAX_PAGE_SIZE
          raise ArgumentError, "page_size must be in #{MIN_PAGE_SIZE}..#{MAX_PAGE_SIZE}"
        end
        page_size
      end

      # Deterministic 32-bit registry fingerprint over the canonical
      # metadata list. The same canonical tool metadata produces the
      # same fingerprint in ToolRegistry and Boundary::Surface.
      def self.registry_fingerprint(metadata)
        tools = []
        i = 0
        while i < metadata.length
          tools << metadata[i].to_h
          i += 1
        end
        json = JSONCodec.encode(tools)
        hash32_string(json, FINGERPRINT_SEED)
      end

      # Build one validated ListToolsResult page from +metadata+ in
      # stable insertion order. +cursor+ nil requests the first page;
      # any non-nil cursor must decode, match the page size and registry
      # fingerprint, and point to an aligned in-range page boundary.
      # Raises InvalidCursor before page selection and LimitExceeded if
      # the validated page result exceeds MAX_LIST_BYTES (never truncates).
      def self.build_list_result(metadata:, cursor:, page_size:, fingerprint:)
        validate_page_size!(page_size)
        total = metadata.length
        offset = resolve_offset(cursor, page_size, fingerprint, total)

        limit = offset + page_size
        limit = total if limit > total
        page_tools = []
        i = offset
        while i < limit
          page_tools << metadata[i]
          i += 1
        end

        next_cursor = nil
        if limit < total
          next_cursor = encode_cursor(limit, page_size, fingerprint)
        end

        result = Payload.build_list_tools_result(
          tools: page_tools, next_cursor: next_cursor
        )
        unless Payload::ListToolsResult.equal?(exact_class(result))
          raise LimitExceeded, "tools/list page result is not a valid ListToolsResult"
        end

        json = JSONCodec.encode(result.to_h)
        if byte_length(json) > MAX_LIST_BYTES
          raise LimitExceeded, "tools/list page result exceeds #{MAX_LIST_BYTES} bytes"
        end
        result
      end

      def self.resolve_offset(cursor, page_size, fingerprint, total)
        return 0 if cursor.nil?

        decoded = decode_cursor(cursor)
        unless decoded[1] == page_size
          raise InvalidCursor, "cursor page size does not match"
        end
        unless decoded[2] == fingerprint
          raise InvalidCursor, "cursor registry fingerprint does not match"
        end
        offset = decoded[0]
        if offset <= 0 || offset >= total
          raise InvalidCursor, "cursor offset is out of range"
        end
        if offset % page_size != 0
          raise InvalidCursor, "cursor offset is not aligned to page_size"
        end
        offset
      end

      def self.encode_cursor(offset, page_size, fingerprint)
        payload = CURSOR_VERSION + "-" +
                  base36_encode(offset) + "-" +
                  base36_encode(page_size) + "-" +
                  hex8(fingerprint)
        mac = hash32_string(payload, CURSOR_SEED)
        cursor = payload + "-" + hex8(mac)
        if byte_length(cursor) > MAX_CURSOR_BYTES
          raise InvalidCursor, "encoded cursor exceeds #{MAX_CURSOR_BYTES} bytes"
        end
        cursor
      end

      # Decode and integrity-check one cursor. Returns
      # [offset, page_size, fingerprint]; raises InvalidCursor for every
      # malformed, truncated, tampered, non-string or over-bound value.
      def self.decode_cursor(cursor)
        string = cursor_string(cursor)
        raise InvalidCursor, "cursor is not a valid string" if string.nil?
        if byte_length(string) < 1 || byte_length(string) > MAX_CURSOR_BYTES
          raise InvalidCursor, "cursor length is out of range"
        end

        bytes = []
        ::String.instance_method(:each_byte).bind(string).call do |byte|
          bytes << byte
        end
        if bytes.length > MAX_CURSOR_BYTES
          raise InvalidCursor, "cursor length is out of range"
        end

        segments = split_segments(bytes)
        raise InvalidCursor, "cursor has the wrong shape" unless segments.length == 5

        version_ok = segments[0].length == 2 &&
                     segments[0][0] == 118 && # "v"
                     segments[0][1] == 49    # "1"
        raise InvalidCursor, "cursor version is unsupported" unless version_ok

        if segments[1].length < 1 || segments[1].length > CURSOR_MAX_FIELD_BYTES
          raise InvalidCursor, "cursor offset field is malformed"
        end
        if segments[2].length < 1 || segments[2].length > CURSOR_MAX_FIELD_BYTES
          raise InvalidCursor, "cursor page size field is malformed"
        end
        offset = base36_value(segments[1])
        cursor_page_size = base36_value(segments[2])
        if offset.nil? || cursor_page_size.nil?
          raise InvalidCursor, "cursor numeric fields are malformed"
        end
        if cursor_page_size < MIN_PAGE_SIZE || cursor_page_size > MAX_PAGE_SIZE
          raise InvalidCursor, "cursor page size is out of range"
        end

        unless segments[3].length == 8 && segments[4].length == 8
          raise InvalidCursor, "cursor integrity fields are malformed"
        end
        fingerprint = hex_value(segments[3])
        mac = hex_value(segments[4])
        if fingerprint.nil? || mac.nil?
          raise InvalidCursor, "cursor integrity fields are malformed"
        end

        payload = CURSOR_VERSION + "-" +
                  segments_string(segments[1]) + "-" +
                  segments_string(segments[2]) + "-" +
                  segments_string(segments[3])
        expected = hash32_string(payload, CURSOR_SEED)
        unless mac == expected
          raise InvalidCursor, "cursor integrity check failed"
        end

        [offset, cursor_page_size, fingerprint]
      end

      def self.cursor_string(cursor)
        klass = exact_class(cursor)
        return nil unless ::String.equal?(klass)
        tag = ::String.instance_method(:encoding).bind(cursor).call
        utf8_or_ascii = ::Encoding::UTF_8.equal?(tag) ||
                        ::Encoding::US_ASCII.equal?(tag)
        return nil unless utf8_or_ascii
        valid = ::String.instance_method(:valid_encoding?).bind(cursor).call
        return nil unless valid
        ::String.new(cursor).freeze
      end

      def self.split_segments(bytes)
        segments = []
        current = []
        i = 0
        while i < bytes.length
          byte = bytes[i]
          if byte == DELIMITER_BYTE
            segments << current
            current = []
          else
            current << byte
          end
          i += 1
        end
        segments << current
        segments
      end

      def self.segments_string(bytes)
        out = ""
        i = 0
        while i < bytes.length
          out = out + bytes[i].chr
          i += 1
        end
        out
      end

      def self.base36_digit(byte)
        if byte >= 48 && byte <= 57
          byte - 48
        elsif byte >= 97 && byte <= 122
          byte - 87
        else
          -1
        end
      end

      def self.base36_value(bytes)
        return nil if bytes.length == 0

        value = 0
        i = 0
        while i < bytes.length
          digit = base36_digit(bytes[i])
          return nil if digit < 0

          value = value * 36 + digit
          i += 1
        end
        value
      end

      def self.base36_encode(value)
        return "0" if value == 0

        out = ""
        current = value
        while current > 0
          digit = current % 36
          current = current / 36
          out = DIGITS.slice(digit, 1) + out
        end
        out
      end

      def self.hex_value(bytes)
        return nil unless bytes.length == 8

        value = 0
        i = 0
        while i < bytes.length
          byte = bytes[i]
          digit = if byte >= 48 && byte <= 57
                    byte - 48
                  elsif byte >= 97 && byte <= 102
                    byte - 87
                  else
                    -1
                  end
          return nil if digit < 0

          value = value * 16 + digit
          i += 1
        end
        value
      end

      def self.hex8(value)
        out = ""
        shift = 28
        while shift >= 0
          nibble = (value >> shift) & 15
          out = out + HEX_DIGITS.slice(nibble, 1)
          shift -= 4
        end
        out
      end

      def self.hash32_string(string, seed)
        h = seed & MASK32
        ::String.instance_method(:each_byte).bind(string).call do |byte|
          h = h ^ byte
          h = (h * FNV_PRIME) & MASK32
        end
        h
      end

      def self.byte_length(string)
        ::String.instance_method(:bytesize).bind(string).call
      end

      def self.exact_class(value)
        ::Kernel.instance_method(:class).bind(value).call
      rescue TypeError
        nil
      end

      private_class_method :cursor_string, :split_segments,
                           :segments_string, :base36_digit,
                           :base36_value, :base36_encode, :hex_value,
                           :hex8, :hash32_string, :byte_length,
                           :exact_class
    end
  end
end
