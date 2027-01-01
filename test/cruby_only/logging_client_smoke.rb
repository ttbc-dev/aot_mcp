#!/usr/bin/env ruby
# frozen_string_literal: true

# Issue #119 real-client logging check using the pinned official
# ruby-sdk client (legacy 2025-11-25 mode) against the logging fixture.
# CRuby-only harness; the spawned server may be CRuby-interpreted source
# or the compiled pinned Spinel binary.
#
# Client limitation recorded honestly: pinned ruby-sdk 87cb94cc exposes
# no public logging notification callback or logging helper, and its stdio
# read loop skips incoming method-carrying notification frames while
# awaiting a response (it only answers ping inline). This smoke therefore
# proves the real client receives the opt-in logging capability, sends
# logging/setLevel through the pinned stdio transport request seam,
# tolerates interleaved notifications/message frames before replies, and
# observes unchanged tool results/error channels. Exact notification
# receipt/filtering/shape is covered by the authored wire driver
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
    warn "usage: logging_client_smoke.rb --runtime cruby|native (--server SRC | --bin PATH)"
    exit 2
  end

  begin
    require "mcp"
  rescue LoadError => e
    warn "logging_client_smoke: cannot load mcp (#{e.message}); pass -I <ruby-sdk>/lib"
    exit 2
  end

  cmd =
    if runtime == "cruby"
      unless opts["server"] && File.exist?(opts["server"])
        warn "logging_client_smoke: --server source missing: #{opts['server']}"
        exit 2
      end
      [RbConfig.ruby, File.expand_path(opts["server"])]
    else
      unless opts["bin"] && File.executable?(opts["bin"])
        warn "logging_client_smoke: --bin missing or not executable: #{opts['bin']}"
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
        client_info: { "name" => "issue-119-logging-smoke", "version" => "0.0.0" },
        protocol_version: "2025-11-25"
      )
      checks["connect"] = client.connected?
      result["negotiated_protocol_version"] = client.protocol_version
      checks["protocol_version"] = client.protocol_version == "2025-11-25"
      caps = client.server_capabilities
      result["server_capabilities"] = caps
      checks["capabilities_logging"] =
        caps.is_a?(Hash) && caps["tools"] == {} && caps["logging"] == {}

      response = client.call_tool(name: "log_messages", arguments: {})
      call_result = response.is_a?(Hash) ? response["result"] : nil
      checks["log_messages_call"] =
        call_result.is_a?(Hash) &&
        call_result["content"] == [{ "type" => "text", "text" => "logged:log_messages" }]

      set_response = transport.send_request(request: {
        "jsonrpc" => "2.0",
        "id" => "sdk-log-set",
        "method" => "logging/setLevel",
        "params" => { "level" => "warning" }
      })
      checks["set_level_result"] =
        set_response.is_a?(Hash) &&
        set_response["id"] == "sdk-log-set" &&
        set_response["result"] == {} &&
        !set_response.key?("error")

      filtered_response = client.call_tool(name: "log_messages", arguments: {})
      filtered_result = filtered_response.is_a?(Hash) ? filtered_response["result"] : nil
      checks["log_messages_after_set_level"] =
        filtered_result.is_a?(Hash) &&
        filtered_result["content"] == [{ "type" => "text", "text" => "logged:log_messages" }]

      fail_response = client.call_tool(name: "log_fail", arguments: {})
      fail_result = fail_response.is_a?(Hash) ? fail_response["result"] : nil
      checks["log_fail_error_channel"] =
        fail_result.is_a?(Hash) &&
        fail_result["isError"] == true &&
        fail_result["content"] == [{ "type" => "text", "text" => "Tool execution failed" }] &&
        !JSON.generate(fail_response).include?("SECRET-WIRE-LOGGING-78654")

      invalid_response = client.call_tool(name: "log_invalid", arguments: {})
      invalid_result = invalid_response.is_a?(Hash) ? invalid_response["result"] : nil
      checks["log_invalid_error_channel"] =
        invalid_result.is_a?(Hash) &&
        invalid_result["isError"] == true &&
        invalid_result["content"] == [{ "type" => "text", "text" => "Tool execution failed" }]

      recovery_response = client.call_tool(name: "log_messages", arguments: {})
      recovery_result = recovery_response.is_a?(Hash) ? recovery_response["result"] : nil
      checks["recovery_call"] =
        recovery_result.is_a?(Hash) &&
        recovery_result["content"] == [{ "type" => "text", "text" => "logged:log_messages" }]

      transport.close
      checks["close"] = true
    end
  rescue Timeout::Error
    checks["timeout"] = false
  rescue StandardError => e
    checks["exception"] = "#{e.class}: #{e.message}"
  end

  ok = checks["sdk_checkout_is_pin"] && checks["connect"] && checks["protocol_version"] &&
       checks["capabilities_logging"] && checks["log_messages_call"] &&
       checks["set_level_result"] && checks["log_messages_after_set_level"] &&
       checks["log_fail_error_channel"] && checks["log_invalid_error_channel"] &&
       checks["recovery_call"] && checks["close"]
  result["status"] = ok ? "PASS" : "FAIL"
  result["client_limitation"] =
    "pinned ruby-sdk exposes no public logging notification callback/helper and its stdio " \
    "read loop skips method-carrying notification frames while awaiting a response; exact " \
    "notifications/message receipt/shape/filtering is covered by the authored wire driver " \
    "and product tests"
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
