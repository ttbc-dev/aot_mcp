#!/usr/bin/env ruby
# frozen_string_literal: true

# M2-H real-client smoke (issue #47): drives the product example server
# (examples/stdio_server.rb — the actual RubyMCP::Server composition)
# with the official ruby-sdk client in legacy 2025-11-25 mode. CRuby-only
# harness; the runtime under test is the spawned server (CRuby-interpreted
# source or the pinned-Spinel binary), so it runs for both CRuby versions
# and the compiled native binary.
#
#   ruby -I <ruby-sdk>/lib sdk_client_smoke.rb --runtime cruby  --server SRC
#   ruby -I <ruby-sdk>/lib sdk_client_smoke.rb --runtime native --bin PATH
#
# The SDK checkout path is supplied by the caller via -I so the smoke runs
# against the pinned revision (docs/pins/toolchain.json: ruby_sdk
# @87cb94cc); the script records the checkout's HEAD commit and the SDK
# version in its output. SDK success alone is not conformance — the
# authored wire driver owns protocol conformance; this smoke proves a
# real independent client can complete the product handshake, list and
# calls, and that failures surface on the client side.

require "json"
require "optparse"
require "rbconfig"
require "timeout"

SMOKE_TIMEOUT = 30

def main
  opts = { "runtime" => nil, "server" => nil, "bin" => nil, "server_version" => nil }
  OptionParser.new do |o|
    o.on("--runtime NAME") { |v| opts["runtime"] = v }
    o.on("--server PATH") { |v| opts["server"] = v }
    o.on("--bin PATH") { |v| opts["bin"] = v }
    o.on("--server-version VERSION") { |v| opts["server_version"] = v }
  end.parse!
  expected_version = opts["server_version"] || begin
    require_relative "../../lib/ruby_mcp/version"
    RubyMCP::VERSION
  rescue StandardError
    nil
  end

  runtime = opts["runtime"]
  unless %w[cruby native].include?(runtime)
    warn "usage: sdk_client_smoke.rb --runtime cruby|native (--server SRC | --bin PATH)"
    exit 2
  end

  begin
    require "mcp"
  rescue LoadError => e
    warn "sdk_client_smoke: cannot load mcp (#{e.message}); pass -I <ruby-sdk>/lib"
    exit 2
  end

  cmd =
    if runtime == "cruby"
      unless opts["server"] && File.exist?(opts["server"])
        warn "sdk_client_smoke: --server source missing: #{opts['server']}"
        exit 2
      end
      [RbConfig.ruby, File.expand_path(opts["server"])]
    else
      unless opts["bin"] && File.executable?(opts["bin"])
        warn "sdk_client_smoke: --bin missing or not executable: #{opts['bin']}"
        exit 2
      end
      [File.expand_path(opts["bin"])]
    end

  commit = sdk_commit
  pinned = pinned_sdk_commit
  result = { "runtime" => runtime,
             "ruby" => RUBY_DESCRIPTION,
             "sdk_version" => MCP::VERSION,
             "sdk_commit" => commit,
             "pinned_sdk_commit" => pinned,
             "sdk_checkout" => sdk_checkout,
             "harness_dependencies" => harness_dependencies,
             "expected_server_version" => expected_version,
             "server_command" => cmd,
             "negotiated_protocol_version" => nil,
             "checks" => {} }
  checks = result["checks"]

  # Pin enforcement: the smoke only counts as interop evidence when the
  # resolved checkout IS the recorded pin (docs/pins/toolchain.json).
  # A drifted or unresolvable checkout fails loudly instead of passing
  # against an unverified SDK revision.
  checks["sdk_checkout_is_pin"] = !commit.nil? && !pinned.nil? && commit == pinned

  begin
    Timeout.timeout(SMOKE_TIMEOUT) do
      transport = MCP::Client::Stdio.new(command: cmd[0], args: cmd[1..] || [])
      client = MCP::Client.new(transport: transport)

      # An explicit legacy-generation protocol_version pins the legacy
      # handshake (initialize -> notifications/initialized) — see
      # MCP::Client#resolve_connect_mode at the pin.
      client.connect(client_info: { "name" => "m2h-sdk-smoke", "version" => "0.0.0" },
                     protocol_version: "2025-11-25")
      checks["connect"] = client.connected?
      result["negotiated_protocol_version"] = client.protocol_version
      checks["protocol_version"] = (client.protocol_version == "2025-11-25")

      info = client.server_info
      checks["server_info"] =
        info.is_a?(Hash) &&
        info["serverInfo"] == { "name" => "ruby-mcp-example", "version" => expected_version.to_s }
      caps = client.server_capabilities
      checks["capabilities_tools_only"] =
        caps.is_a?(Hash) && caps.keys == ["tools"]

      tools = client.tools
      checks["tools_list_three_named"] =
        tools.size == 3 &&
        tools.map { |tool| tool.name } == %w[echo status word_count] &&
        tools.all? { |tool| tool.input_schema.is_a?(Hash) && tool.input_schema["type"] == "object" }

      response = client.call_tool(name: "echo", arguments: { "text" => "hello-product" })
      call_result = response.is_a?(Hash) ? response["result"] : nil
      # The product result omits isError when false (M1 emits only set
      # members); accept absent-or-false, never true.
      checks["call_echo"] =
        call_result.is_a?(Hash) &&
        call_result["content"] == [{ "type" => "text", "text" => "echo:hello-product" }] &&
        (call_result["isError"].nil? || call_result["isError"] == false)

      response = client.call_tool(name: "status", arguments: {})
      call_result = response.is_a?(Hash) ? response["result"] : nil
      checks["call_status_structured"] =
        call_result.is_a?(Hash) &&
        call_result["structuredContent"] == { "status" => "ok", "server" => "ruby-mcp-example" }

      response = client.call_tool(name: "word_count", arguments: { "text" => "a b  c" })
      call_result = response.is_a?(Hash) ? response["result"] : nil
      checks["call_word_count"] =
        call_result.is_a?(Hash) &&
        call_result["content"] == [{ "type" => "text", "text" => "words:3" }]

      response = client.call_tool(name: "echo", arguments: { "text" => 5 })
      call_result = response.is_a?(Hash) ? response["result"] : nil
      checks["call_bad_args_iserror"] =
        call_result.is_a?(Hash) && call_result["isError"] == true

      # Unknown tool is a protocol error (-32602); the client must surface
      # a failure rather than a success. Any of raise/error-response is
      # acceptable here — the authored wire driver owns the exact channel.
      begin
        response = client.call_tool(name: "missing_tool", arguments: {})
        call_result = response.is_a?(Hash) ? response["result"] : nil
        checks["call_unknown_tool_fails"] =
          call_result.nil? || call_result["isError"] == true ||
          !response["error"].nil?
      rescue StandardError
        checks["call_unknown_tool_fails"] = true
      end

      transport.close
      checks["close"] = true
    end
  rescue Timeout::Error
    checks["timeout"] = false
  rescue StandardError => e
    checks["exception"] = "#{e.class}: #{e.message}"
  end

  ok = checks["sdk_checkout_is_pin"] &&
       checks["connect"] && checks["protocol_version"] && checks["server_info"] &&
       checks["capabilities_tools_only"] && checks["tools_list_three_named"] &&
       checks["call_echo"] && checks["call_status_structured"] &&
       checks["call_word_count"] && checks["call_bad_args_iserror"] &&
       checks["call_unknown_tool_fails"] && checks["close"]
  result["status"] = ok ? "PASS" : "FAIL"
  puts JSON.generate(result)
  exit(ok ? 0 : 1)
end

# The pinned ruby-sdk commit recorded in docs/pins/toolchain.json. The
# smoke runs from a repo checkout, so the pins file sits at the repo root
# relative to this file.
def pinned_sdk_commit
  path = File.expand_path("../../docs/pins/toolchain.json", __dir__)
  return nil unless File.exist?(path)

  require "json"
  pins = JSON.parse(File.read(path))
  commit = pins.dig("research", "ruby_sdk", "commit")
  commit.is_a?(String) ? commit : nil
rescue StandardError
  nil
end

# Checkout path of the loaded pinned SDK (the `lib/mcp.rb` feature).
def sdk_checkout
  loaded = $LOADED_FEATURES.find { |f| f.end_with?("/lib/mcp.rb") }
  return nil unless loaded

  File.expand_path("../..", loaded)
end

# Harness-only dependency identities recorded per docs/pins/toolchain.json
# (never product dependencies).
def harness_dependencies
  pins_path = File.expand_path("../../docs/pins/toolchain.json", __dir__)
  gem_name = nil
  gem_version = nil
  if File.exist?(pins_path)
    begin
      pins = JSON.parse(File.read(pins_path))
      gem_name = pins.dig("research", "ruby_sdk", "harness_gem_name")
      gem_version = pins.dig("research", "ruby_sdk", "harness_gem_version")
    rescue StandardError
      nil
    end
  end
  loaded_version = nil
  if gem_name && defined?(Gem) && Gem.respond_to?(:loaded_specs)
    spec = Gem.loaded_specs[gem_name]
    loaded_version = spec.version.to_s if spec
  end
  {
    "sdk_gem" => "mcp",
    "sdk_version" => (defined?(MCP::VERSION) ? MCP::VERSION : nil),
    "harness_gem" => gem_name,
    "harness_gem_version_pinned" => gem_version,
    "harness_gem_version_loaded" => loaded_version
  }
end

# HEAD commit of the checkout `require "mcp"` resolved from.
def sdk_commit
  loaded = $LOADED_FEATURES.find { |f| f.end_with?("/lib/mcp.rb") }
  return nil unless loaded

  require "open3"
  out, = Open3.capture2("git", "-C", File.expand_path("../..", loaded), "rev-parse", "HEAD")
  out.strip.empty? ? nil : out.strip
rescue StandardError
  nil
end

main
