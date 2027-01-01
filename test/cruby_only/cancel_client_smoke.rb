#!/usr/bin/env ruby
# frozen_string_literal: true

# Issue #118 real-client cancellation check using the pinned official
# ruby-sdk client (legacy 2025-11-25 mode) against the bounded
# cancellation fixture. CRuby-only harness; the spawned server may be
# CRuby-interpreted source or the compiled pinned Spinel binary.
#
# Client capability/limitation recorded honestly: the pinned SDK client
# supports MCP::Cancellation on request methods; cancelling sends
# notifications/cancelled through the stdio transport and raises
# MCP::CancelledError from the calling thread. Its underlying stdio
# request worker stays blocked awaiting a response because cooperative
# cancellation suppresses the terminal reply (the SDK intentionally does
# not force-kill that worker), so this smoke verifies server-side
# observation through a fixture marker and then closes the transport.
# Exact suppression/ordering/no-reply proof is covered by authored
# product and wire tests.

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
    warn "usage: cancel_client_smoke.rb --runtime cruby|native (--server SRC | --bin PATH)"
    exit 2
  end

  begin
    require "mcp"
  rescue LoadError => e
    warn "cancel_client_smoke: cannot load mcp (#{e.message}); pass -I <ruby-sdk>/lib"
    exit 2
  end

  cmd =
    if runtime == "cruby"
      unless opts["server"] && File.exist?(opts["server"])
        warn "cancel_client_smoke: --server source missing: #{opts['server']}"
        exit 2
      end
      [RbConfig.ruby, File.expand_path(opts["server"])]
    else
      unless opts["bin"] && File.executable?(opts["bin"])
        warn "cancel_client_smoke: --bin missing or not executable: #{opts['bin']}"
        exit 2
      end
      [File.expand_path(opts["bin"])]
    end

  marker = File.expand_path("../../.tmp/sdk-cancel-marker-#{Process.pid}.txt", __dir__)
  File.open(marker, "w") { |f| f.write("") }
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
  transport = nil
  call_thread = nil

  begin
    Timeout.timeout(SMOKE_TIMEOUT) do
      transport = MCP::Client::Stdio.new(
        command: cmd[0], args: cmd[1..] || [],
        env: { "AOT_MCP_CANCEL_MARKER" => marker }
      )
      client = MCP::Client.new(transport: transport)
      client.connect(
        client_info: { "name" => "issue-118-cancel-smoke", "version" => "0.0.0" },
        protocol_version: "2025-11-25"
      )
      checks["connect"] = client.connected?
      result["negotiated_protocol_version"] = client.protocol_version
      checks["protocol_version"] = client.protocol_version == "2025-11-25"

      cancellation = MCP::Cancellation.new
      call_error_class = nil
      call_result = nil
      call_thread = Thread.new do
        begin
          call_result = client.call_tool(
            name: "slow_cancel",
            arguments: { "label" => "sdk" },
            cancellation: cancellation
          )
        rescue MCP::CancelledError => e
          call_error_class = "MCP::CancelledError"
        rescue StandardError => e
          call_error_class = e.class.name
        end
      end

      checks["handler_started"] = wait_for_marker(marker, "started", 10.0)
      cancellation.cancel(reason: "issue-118 client cancellation")
      joined = call_thread.join(10.0)
      checks["cancelled_error"] = !joined.nil? && call_error_class == "MCP::CancelledError" &&
                                  call_result.nil?
      checks["cancel_observed_by_server"] = wait_for_marker(marker, "observed", 10.0)
      transport.close
      checks["close"] = true
    end
  rescue Timeout::Error
    checks["timeout"] = false
  rescue StandardError => e
    checks["exception"] = "#{e.class}: #{e.message}"
  ensure
    if !call_thread.nil? && call_thread.alive?
      call_thread.join(1.0)
    end
    if !transport.nil?
      begin
        transport.close
      rescue StandardError
        nil
      end
    end
    begin
      File.delete(marker) if File.exist?(marker)
    rescue StandardError
      nil
    end
  end

  ok = checks["sdk_checkout_is_pin"] && checks["connect"] && checks["protocol_version"] &&
       checks["handler_started"] && checks["cancelled_error"] &&
       checks["cancel_observed_by_server"] && checks["close"]
  result["status"] = ok ? "PASS" : "FAIL"
  result["client_limitation"] =
    "pinned ruby-sdk stdio cancellation raises MCP::CancelledError and sends " \
    "notifications/cancelled, but its blocked request worker stays waiting " \
    "because cooperative suppression emits no terminal reply; the connection " \
    "is closed after server-side observation and exact suppression is covered " \
    "by product/wire tests"
  puts JSON.generate(result)
  exit(ok ? 0 : 1)
end

def wait_for_marker(path, expected, timeout)
  deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + timeout
  loop do
    if File.exist?(path)
      content = File.read(path)
      return true if content.lines.any? { |line| line.strip == expected }
    end
    return false if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline
    sleep 0.01
  end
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
