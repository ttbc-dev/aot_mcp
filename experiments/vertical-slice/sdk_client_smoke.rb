# frozen_string_literal: true

# M0-E real-client smoke (issue #6): drives the vertical-slice server with
# the official ruby-sdk client in legacy 2025-11-25 mode. CRuby-only
# harness — it never runs under Spinel; the runtime under test is the
# spawned server (CRuby-interpreted source or the pinned-Spinel binary).
#
#   ruby -I <ruby-sdk>/lib sdk_client_smoke.rb --runtime cruby  --server SRC
#   ruby -I <ruby-sdk>/lib sdk_client_smoke.rb --runtime native --bin PATH
#
# The SDK checkout path is supplied by the caller via -I so the smoke runs
# against the pinned revision (docs/pins/toolchain.json: ruby_sdk
# @87cb94cc); the script records the checkout's HEAD commit in its output.
#
# Prints a JSON result on stdout; exit 0 on PASS, 1 on FAIL, 2 when the
# harness itself cannot evaluate (SDK absent, spawn failure, timeout).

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

  result = { "runtime" => runtime,
             "sdk_version" => MCP::VERSION,
             "sdk_dir" => sdk_dir_display,
             "sdk_commit" => sdk_commit,
             "checks" => {} }
  checks = result["checks"]

  begin
    Timeout.timeout(SMOKE_TIMEOUT) do
      transport = MCP::Client::Stdio.new(command: cmd[0], args: cmd[1..] || [])
      client = MCP::Client.new(transport: transport)

      # Passing an explicit legacy-generation protocol_version pins the
      # legacy handshake (initialize -> notifications/initialized) — see
      # MCP::Client#resolve_connect_mode at the pin.
      client.connect(client_info: { "name" => "m0e-sdk-smoke", "version" => "0.0.0" },
                     protocol_version: "2025-11-25")
      checks["connect"] = client.connected?

      checks["protocol_version"] = (client.protocol_version == "2025-11-25")
      info = client.server_info
      checks["server_info"] =
        info.is_a?(Hash) && info["serverInfo"].is_a?(Hash) &&
        info["serverInfo"]["name"] == "ruby-mcp-m0e-slice" &&
        info["serverInfo"]["version"].is_a?(String)
      caps = client.server_capabilities
      checks["capabilities_tools_only"] =
        caps.is_a?(Hash) && caps.keys == ["tools"]

      tools = client.tools
      checks["tools_list_single_echo"] =
        tools.size == 1 && tools[0].name == "echo" &&
        tools[0].input_schema.is_a?(Hash) &&
        tools[0].input_schema["type"] == "object"

      response = client.call_tool(name: "echo", arguments: { "text" => "hello-slice" })
      call_result = response.is_a?(Hash) ? response["result"] : nil
      checks["call_echo"] =
        call_result.is_a?(Hash) &&
        call_result["content"] == [{ "type" => "text", "text" => "echo:hello-slice" }] &&
        call_result["isError"] == false

      response = client.call_tool(name: "echo", arguments: { "text" => 5 })
      call_result = response.is_a?(Hash) ? response["result"] : nil
      checks["call_echo_bad_args_iserror"] =
        call_result.is_a?(Hash) && call_result["isError"] == true

      transport.close
      checks["close"] = true
    end
  rescue Timeout::Error
    checks["timeout"] = false
  rescue StandardError => e
    checks["exception"] = "#{e.class}: #{e.message}"
  end

  ok = checks["connect"] && checks["protocol_version"] && checks["server_info"] &&
       checks["capabilities_tools_only"] && checks["tools_list_single_echo"] &&
       checks["call_echo"] && checks["call_echo_bad_args_iserror"] &&
       checks["close"]
  result["status"] = ok ? "PASS" : "FAIL"
  puts JSON.generate(result)
  exit(ok ? 0 : 1)
end

# Directory `require "mcp"` resolved from ($LOADED_FEATURES).
def sdk_dir
  loaded = $LOADED_FEATURES.find { |f| f.end_with?("/lib/mcp.rb") }
  loaded ? File.dirname(loaded) : nil
end

# sdk_dir with the caller's $HOME collapsed to "~" — committed evidence
# must not carry host-absolute user paths. An empty HOME is not a
# prefix: "#{home}/" would be "/", collapsing every absolute path.
def sdk_dir_display
  dir = sdk_dir
  home = ENV["HOME"]
  if dir && home && !home.empty? && (dir == home || dir.start_with?("#{home}/"))
    dir = "~#{dir.delete_prefix(home)}"
  end
  dir
end

def sdk_commit
  dir = sdk_dir
  return nil unless dir

  require "open3"
  out, = Open3.capture2("git", "-C", File.expand_path("..", dir), "rev-parse", "HEAD")
  out.strip.empty? ? nil : out.strip
rescue StandardError
  nil
end

main
