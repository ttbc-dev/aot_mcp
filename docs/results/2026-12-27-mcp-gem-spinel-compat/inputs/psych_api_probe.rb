# frozen_string_literal: true

# Standalone check of Spinel's bundled Psych node/event API, independent of
# the mcp gem. Prints deterministic lines; compared line-for-line with CRuby.

require "psych"

def check(label)
  value = yield
  puts "#{label}: #{value}"
rescue StandardError => e
  puts "#{label}: ERROR #{e.class}: #{e.message}"
end

check("parse_root_class") do
  root = Psych.parse("a: 1\n").root
  root.class.name
end

check("parse_root_value") do
  root = Psych.parse("a: 1\n").root
  root.children[1].value
end

check("parse_stream_documents") do
  Psych.parse_stream("a: 1\n---\nb: 2\n").children.size
end

class ProbeTreeBuilder < Psych::TreeBuilder
  attr_reader :mapping_starts, :sequence_starts
  def initialize
    super
    @mapping_starts = 0
    @sequence_starts = 0
  end
  def start_mapping(*)
    @mapping_starts += 1
    super
  end
  def start_sequence(*)
    @sequence_starts += 1
    super
  end
end

check("parser_tree_builder") do
  handler = ProbeTreeBuilder.new
  parser = Psych::Parser.new(handler)
  parser.parse("a:\n  - 1\n  - 2\n")
  root = handler.root.children.first.root
  "#{root.class.name} maps=#{handler.mapping_starts} seqs=#{handler.sequence_starts} depth=#{root.children[1].children.size}"
end

check("scalar_scanner") do
  scanner = Psych::ScalarScanner.new(Psych::ClassLoader.new)
  values = ["yes", "True", "010", "1.5", "plain"]
  values.map { |v| "#{v}=#{scanner.tokenize(v).inspect}" }.join(",")
end

class ProbeHandler < Psych::Handler
  attr_reader :events
  def initialize
    @events = []
  end
  def start_mapping(*)
    @events << "start_mapping"
  end
  def scalar(value, *)
    @events << "scalar:#{value}"
  end
  def end_mapping
    @events << "end_mapping"
  end
end

check("handler_events") do
  handler = ProbeHandler.new
  Psych::Parser.new(handler).parse("a: b\n")
  handler.events.join(",")
end

check("syntax_error") do
  begin
    Psych.parse("a: [1\n")
    "no error"
  rescue Psych::SyntaxError
    "Psych::SyntaxError"
  end
end

puts "psych_api: PASS"
