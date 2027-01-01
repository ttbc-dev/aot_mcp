#!/usr/bin/env ruby
# frozen_string_literal: true

# Issue #117 real-client progress check using the pinned official
# ruby-sdk client (legacy 2025-11-25 mode) against the progress fixture.
# CRuby-only harness; the spawned server may be CRuby-interpreted source
# or the compiled pinned Spinel binary.
#
# Client limitation recorded honestly: the pinned SDK client's stdio
# transport skips incoming method-carrying notification frames while
# awaiting a response (it only answers ping inline) and exposes no
# progress notification callback to callers. This smoke therefore
# proves a real independent client can send String/Integer/no
# progressToken tool calls, tolerate interleaved notifications/progress
# frames before the reply, and receive the final result unchanged.
# Exact notification observation is covered by the authored wire driver
# (test/cruby_only/stdio_wire_driver.rb) and product tests.

require "json"
require "optparse"
require "rbconfig"
require "timeout"

SMOKE_TIMEOUT = 30

def main
  opts = { "runtime" => nil, "server" => nil, "bin" => nil }
  OptionParser.new do |o|
    o.on("--runtime NAME") { |v| opts["runtime"] = v }
    o.on("--server PATH") { |v| opts["server"] = v }
    o.on("--bin PATH") { |v| opts["bin"] = v }
  end.parse!

  runtime = opts["runtime"]
  unless %w[cruby native].include?(runtime)
    warn "usage: progress_client_smoke.rb --runtime cruby|native (--server SRC | --bin PATH)"
    exit 2
  end

  begin
    require "mcp"
  rescue LoadError => e
    warn "progress_client_smoke: cannot load mcp (#{e.message}); pass -I <ruby-sdk>/lib"
    exit 2
  end

  cmd =
    if runtime == "cruby"
      unless opts["server"] && File.exist?(opts["server"])
        warn "progress_client_smoke: --server source missing: #{opts['server']}"
        exit 2
      end
      [RbConfig.ruby, File.expand_path(opts["server"])]
    else
      unless opts["bin"] && File.executable?(opts["bin"])
        warn "progress_client_smoke: --bin missing or not executable: #{opts['bin']}"
        exit 2
      end
      [File.expand_path(opts["bin"])]
    end

  commit = sdk_commit
  pinned = pinned_sdk_commit
  result = {
    "runtime" => runtime,
    "ruby" => RUBY_DESCRIPTION,
    "sdk_version" => MCP::VERSION,
    "sdk_commit" => commit,
    "pinned_sdk_commit" => pinned,
    "sdk_checkout" => sdk_checkout,
    "server_command" => cmd,
    "negotiated_protocol_version" => nil,
    "checks" => {}
  }
  checks = result["checks"]
  checks["sdk_checkout_is_pin"] = !commit.nil? && !pinned.nil? && commit == pinned

  begin
    Timeout.timeout(SMOKE_TIMEOUT) do
      transport = MCP::Client::Stdio.new(command: cmd[0], args: cmd[1..] || [])
      client = MCP::Client.new(transport: transport)
      client.connect(
        client_info: { "name" => "issue-117-progress-smoke", "version" => "0.0.0" },
        protocol_version: "2025-11-25"
      )
      checks["connect"] = client.connected?
      result["negotiated_protocol_version"] = client.protocol_version
      checks["protocol_version"] = client.protocol_version == "2025-11-25"

      string_response = client.call_tool(
        name: "progress_steps",
        arguments: { "count" => 3 },
        progress_token: "sdk-progress-token"
      )
      string_result = string_response.is_a?(Hash) ? string_response["result"] : nil
      checks["string_token_call"] =
        string_result.is_a?(Hash) &&
        string_result["content"] == [{ "type" => "text", "text" => "done:3" }]

      integer_response = client.call_tool(
        name: "progress_steps",
        arguments: { "count" => 2 },
        progress_token: 0
      )
      integer_result = integer_response.is_a?(Hash) ? integer_response["result"] : nil
      checks["integer_token_call"] =
        integer_result.is_a?(Hash) &&
        integer_result["content"] == [{ "type" => "text", "text" => "done:2" }]

      no_token_response = client.call_tool(
        name: "progress_steps",
        arguments: { "count" => 1 }
      )
      no_token_result = no_token_response.is_a?(Hash) ? no_token_response["result"] : nil
      checks["no_token_call"] =
        no_token_result.is_a?(Hash) &&
        no_token_result["content"] == [{ "type" => "text", "text" => "done:1" }]

      transport.close
      checks["close"] = true
    end
  rescue Timeout::Error
    checks["timeout"] = false
  rescue StandardError => e
    checks["exception"] = "#{e.class}: #{e.message}"
  end

  ok = checks["sdk_checkout_is_pin"] && checks["connect"] && checks["protocol_version"] &&
       checks["string_token_call"] && checks["integer_token_call"] &&
       checks["no_token_call"] && checks["close"]
  result["status"] = ok ? "PASS" : "FAIL"
  result["client_limitation"] =
    "pinned ruby-sdk stdio client skips incoming notification frames while awaiting a response " \
    "and exposes no progress callback; exact progress notification observation is covered by the authored wire driver"
  puts JSON.generate(result)
  exit(ok ? 0 : 1)
end

def pinned_sdk_commit
  path = File.expand_path("../../docs/pins/toolchain.json", __dir__)
  return nil unless File.exist?(path)

  pins = JSON.parse(File.read(path))
  commit = pins.dig("research", "ruby_sdk", "commit")
  commit.is_a?(String) ? commit : nil
rescue StandardError
  nil
end

def sdk_checkout
  loaded = $LOADED_FEATURES.find { |f| f.end_with?("/lib/mcp.rb") }
  return nil unless loaded

  File.expand_path("../..", loaded)
end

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
