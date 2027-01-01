#!/usr/bin/env ruby
# frozen_string_literal: true

# CRuby-only ordinary-consumption check for the M4-B public API freeze
# (issue #68). Spawns a separate CRuby process from a temporary working
# directory with `--disable-gems` and only the checkout's lib/ on the
# load path, then drives a documented-API-only consumer over real pipes.
# It also statically asserts that lib/ uses only static relative loading
# (plus the stdlib json require) and no forbidden metaprogramming or
# dynamic-loading call sites.
#
# Prints "public_api_consumption: PASS" and exits 0 only when every check
# holds.

require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../lib/aot_mcp/version"

ROOT = File.expand_path("../..", __dir__)
LIB = File.join(ROOT, "lib")
RUBY_BIN = ENV["RUBY"] && !ENV["RUBY"].empty? ? ENV["RUBY"] : RbConfig.ruby
FAILED = []

def check(label, ok, detail = nil)
  return if ok

  FAILED << label
  puts format("  FAIL %s%s", label, detail ? " — #{detail}" : "")
end

# --- static lib/ loading and metaprogramming policy --------------------

lib_files = Dir.glob(File.join(LIB, "**", "*.rb")).sort
check("lib/ has Ruby source files", !lib_files.empty?)

lib_files.each do |path|
  rel = path.sub("#{ROOT}/", "")
  File.read(path).lines.each_with_index do |line, index|
    location = "#{rel}:#{index + 1}"
    stripped = line.strip
    next if stripped.start_with?("#")

    require_call = stripped.match(/\Arequire\b/)
    if require_call
      allowed = stripped == 'require "json"'
      check("only static require \"json\" or require_relative in lib (#{location})",
            allowed, stripped)
    end
    forbidden = [
      [/\beval\s*\(/, "eval"],
      [/\.instance_eval\b/, "instance_eval"],
      [/\.class_eval\b/, "class_eval"],
      [/\.module_eval\b/, "module_eval"],
      [/\bmethod_missing\b/, "method_missing"],
      [/\bdefine_method\b/, "define_method"],
      [/\bdefine_singleton_method\b/, "define_singleton_method"],
      [/\bautoload\b/, "autoload"],
      [/\bconst_get\b/, "const_get"],
      [/\.parameters\b/, "Proc#/Method#parameters"]
    ]
    forbidden.each do |pattern, name|
      check("lib/ has no #{name} call site (#{location})", !stripped.match?(pattern))
    end
  end
end

# --- ordinary CRuby consumption from outside the checkout --------------

consumer_source = <<~'RUBY'
  require "aot_mcp"

  class ConsumptionGreetTool
    METADATA = {
      "name" => "greet",
      "description" => "Greet a name",
      "inputSchema" => {
        "type" => "object",
        "properties" => { "name" => { "type" => "string" } },
        "required" => ["name"],
        "additionalProperties" => false
      }
    }.freeze

    def call(arguments)
      {
        "content" => [{ "type" => "text", "text" => "hi #{arguments["name"]}" }]
      }
    end
  end

  class ConsumptionFailTool
    METADATA = {
      "name" => "fail",
      "description" => "Raise a tool execution failure",
      "inputSchema" => {
        "type" => "object",
        "properties" => {},
        "additionalProperties" => false
      }
    }.freeze

    def call(_arguments)
      raise RuntimeError, "SECRET-CONSUMPTION-DETAIL"
    end
  end

  server = AotMCP::Server.new(
    server_info: { "name" => "consumption-smoke", "version" => AotMCP::VERSION }
  )
  server.register(ConsumptionGreetTool::METADATA, ConsumptionGreetTool.new)
  server.register(ConsumptionFailTool::METADATA, ConsumptionFailTool.new)
  server.seal
  exit(server.serve_stdio)
RUBY

session_lines = [
  {
    "jsonrpc" => "2.0", "id" => 1, "method" => "initialize",
    "params" => {
      "protocolVersion" => "2025-11-25",
      "capabilities" => {},
      "clientInfo" => { "name" => "consumption-check", "version" => "1.0" }
    }
  },
  { "jsonrpc" => "2.0", "method" => "notifications/initialized" },
  { "jsonrpc" => "2.0", "id" => 2, "method" => "tools/list" },
  {
    "jsonrpc" => "2.0", "id" => 3, "method" => "tools/call",
    "params" => { "name" => "greet", "arguments" => { "name" => "Ruby" } }
  },
  {
    "jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
    "params" => { "name" => "fail", "arguments" => {} }
  }
].map { |frame| JSON.generate(frame) }.join("\n") + "\n"

Dir.mktmpdir("aot_mcp-consumer") do |dir|
  consumer = File.join(dir, "consumer.rb")
  File.write(consumer, consumer_source)
  env = {
    "RUBYLIB" => nil,
    "RUBYOPT" => nil,
    "GEM_HOME" => nil,
    "GEM_PATH" => nil
  }
  out, err, status = Open3.capture3(
    env, RUBY_BIN, "--disable-gems", "-I", LIB, consumer,
    chdir: dir, stdin_data: session_lines
  )
  check("ordinary CRuby consumption exits 0", status.success?,
        "exit #{status.exitstatus.inspect}: #{err.lines.first&.strip}")
  check("ordinary CRuby consumption writes no stderr", err.empty?, err.lines.first&.strip)

  replies = out.lines.map do |line|
    begin
      JSON.parse(line)
    rescue JSON::ParserError
      check("stdout line is valid JSON", false, line.strip)
      nil
    end
  end.compact
  check("four replies (notification silent)", replies.length == 4,
        "got #{replies.length}")
  check("initialize replies with pinned version and VERSION",
        replies[0].is_a?(Hash) && replies[0]["id"] == 1 &&
          replies[0]["result"].is_a?(Hash) &&
          replies[0]["result"]["protocolVersion"] == "2025-11-25" &&
          replies[0]["result"]["serverInfo"] == { "name" => "consumption-smoke",
                                                 "version" => AotMCP::VERSION })
  check("tools/list returns both consumer tools",
        replies[1].is_a?(Hash) && replies[1]["result"].is_a?(Hash) &&
          replies[1]["result"]["tools"].map { |tool| tool["name"] } == ["greet", "fail"])
  check("greet call returns documented content",
        replies[2].is_a?(Hash) && replies[2]["id"] == 3 &&
          replies[2]["result"].is_a?(Hash) &&
          replies[2]["result"]["content"] == [{ "type" => "text", "text" => "hi Ruby" }])
  check("handler raise maps in-band without exception text",
        replies[3].is_a?(Hash) && replies[3]["id"] == 4 &&
          replies[3]["result"].is_a?(Hash) &&
          replies[3]["result"]["isError"] == true &&
          replies[3]["result"]["content"] ==
            [{ "type" => "text", "text" => "Tool execution failed" }] &&
          !out.include?("SECRET-CONSUMPTION-DETAIL"))
end

session_accounting_doc = File.read(File.join(ROOT, "docs/session-request-accounting.md"))
check("session request accounting distinguishes synchronous and bounded active-record bounds",
      session_accounting_doc.include?("The synchronous tracker holds at most one pending ID and one active") &&
      session_accounting_doc.include?("internal bounded tracker holds the same one pending slot and") &&
      session_accounting_doc.include?("MAX_ACTIVE_REQUESTS = 2") &&
      !session_accounting_doc.include?("The tracker holds at most one pending ID and one active record."))

if FAILED.empty?
  puts "public_api_consumption: PASS"
  exit 0
end
puts "public_api_consumption: FAIL (#{FAILED.length})"
exit 1
