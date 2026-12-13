# frozen_string_literal: true

# Probe: exception raise/rescue/ensure semantics a protocol layer needs.
# Literal-class rescue is used deliberately; the spike evidence records
# `rescue <variable>` not class-matching under Spinel, so this probe
# intentionally uses only literal class operands.

class ProtocolError < StandardError
  attr_reader :code

  def initialize(code, message)
    super(message)
    @code = code
  end
end

def raise_protocol
  raise ProtocolError.new(-32_601, "Method not found")
end

def raise_plain
  raise ArgumentError, "bad argument"
end

ensure_order = []

begin
  raise_protocol
rescue ProtocolError => e
  puts "protocol: #{e.code} #{e.message}"
ensure
  ensure_order << "first"
end

begin
  raise_plain
rescue ProtocolError => e
  puts "wrong-rescue: #{e.code}"
rescue ArgumentError => e
  puts "argument: #{e.message}"
ensure
  ensure_order << "second"
end

begin
  raise "uncaught style"
rescue StandardError => e
  puts "standard: #{e.class}"
ensure
  ensure_order << "third"
end

puts "ensure_order: #{ensure_order.join(",")}"
