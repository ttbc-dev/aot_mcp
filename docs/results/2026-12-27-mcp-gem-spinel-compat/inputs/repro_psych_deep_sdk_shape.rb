# Minimal standalone reproducer for the frontmatter depth-limit divergence:
# Spinel's bundled Psych reads the whole node document before replaying events
# to the handler, so a BoundedTreeBuilder never stops a deeply nested flow
# document; it overflows the stack instead.
require "psych"

class BoundedTreeBuilder < Psych::TreeBuilder
  MAX_DEPTH = 64

  def initialize
    super
    @depth = 0
  end

  def start_sequence(*)
    descend
    super
  end

  def start_mapping(*)
    descend
    super
  end

  def end_sequence
    @depth -= 1
    super
  end

  def end_mapping
    @depth -= 1
    super
  end

  private

  def descend
    @depth += 1
    raise ArgumentError, "too deep" if @depth > MAX_DEPTH
  end
end

levels = Integer(ARGV.fetch(0))
source = "x: #{"[" * levels}0#{"]" * levels}\n"
begin
  parser = Psych::Parser.new(BoundedTreeBuilder.new)
  parser.parse(source)
  puts "parsed depth=#{levels}"
rescue ArgumentError => e
  puts "refused: #{e.message}"
rescue Exception => e
  puts "error: #{e.class}"
end
