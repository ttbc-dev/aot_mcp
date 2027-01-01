#!/usr/bin/env ruby
# frozen_string_literal: true

# Harness-only real-client evidence for v0.2.0-E content blocks (issue
# #116). Drives the library-backed wire fixture
# (test/server/fixtures/wire_fixture.rb) with the pinned official
# ruby-sdk client in legacy 2025-11-25 mode and checks that all five
# MCP content block types returned by tools/call parse and round-trip
# exactly through the client. The SDK checkout is harness-only and never
# a product dependency; the driver records its version/commit and the
# pinned commit from docs/pins/toolchain.json.
#
#   ruby -I <ruby-sdk>/lib content_blocks_client_driver.rb \
#     --runtime cruby --server test/server/fixtures/wire_fixture.rb
#   ruby -I <ruby-sdk>/lib content_blocks_client_driver.rb \
#     --runtime native --bin PATH
#
# Prints one JSON result line and exits 0 only when every check holds.

require "json"
require "open3"
require "optparse"
require "rbconfig"
require "timeout"

CLIENT_TIMEOUT = 30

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

  root = File.expand_path("../..", loaded)
  out, status = Open3.capture2("git", "-C", root, "rev-parse", "HEAD")
  status.success? ? out.strip : nil
rescue StandardError
  nil
end

def expected_content_blocks
  [
    { "type" => "text", "text" => "mixed:text",
      "annotations" => { "audience" => ["user"], "priority" => 0.5,
                         "lastModified" => "2025-01-12T15:00:58Z" },
      "_meta" => { "trace" => "t1" } },
    { "type" => "image", "data" => "Zg==", "mimeType" => "image/png",
      "annotations" => { "audience" => ["user"] } },
    { "type" => "audio", "data" => "Zm9v", "mimeType" => "audio/wav",
      "_meta" => { "source" => "mic" } },
    { "type" => "resource_link", "name" => "guide", "title" => "Guide",
      "description" => "User guide", "uri" => "file:///docs/guide.md",
      "mimeType" => "text/markdown", "size" => 123,
      "icons" => [{ "src" => "https://example.com/icon.png",
                    "mimeType" => "image/png",
                    "sizes" => ["48x48"], "theme" => "light" }],
      "_meta" => { "ref" => 1 } },
    { "type" => "resource",
      "resource" => { "uri" => "file:///docs/note.txt",
                      "mimeType" => "text/plain", "text" => "embedded text" },
      "annotations" => { "audience" => ["assistant"], "priority" => 1 },
      "_meta" => { "embedded" => true } },
    { "type" => "resource",
      "resource" => { "uri" => "file:///docs/blob.bin", "blob" => "AAAA" } }
  ]
end

opts = { "runtime" => nil, "server" => nil, "bin" => nil }
OptionParser.new do |o|
  o.on("--runtime NAME") { |v| opts["runtime"] = v }
  o.on("--server PATH") { |v| opts["server"] = v }
  o.on("--bin PATH") { |v| opts["bin"] = v }
end.parse!

runtime = opts["runtime"]
unless %w[cruby native].include?(runtime)
  warn "usage: content_blocks_client_driver.rb --runtime cruby|native (--server SRC | --bin PATH)"
  exit 2
end

begin
  require "mcp"
rescue LoadError => e
  warn "content_blocks_client_driver: cannot load mcp (#{e.message}); pass -I <ruby-sdk>/lib"
  exit 2
end

cmd =
  if runtime == "cruby"
    unless opts["server"] && File.exist?(opts["server"])
      warn "content_blocks_client_driver: --server missing: #{opts['server']}"
      exit 2
    end
    [RbConfig.ruby, File.expand_path(opts["server"])]
  else
    unless opts["bin"] && File.executable?(opts["bin"])
      warn "content_blocks_client_driver: --bin missing or not executable: #{opts['bin']}"
      exit 2
    end
    [File.expand_path(opts["bin"])]
  end

commit = sdk_commit
pinned = pinned_sdk_commit
checks = {}
result = {
  "runtime" => runtime,
  "ruby" => RUBY_DESCRIPTION,
  "client" => "modelcontextprotocol/ruby-sdk",
  "sdk_version" => MCP::VERSION,
  "sdk_commit" => commit,
  "pinned_sdk_commit" => pinned,
  "sdk_checkout" => sdk_checkout,
  "server_command" => cmd,
  "negotiated_protocol_version" => nil,
  "checks" => checks
}

begin
  Timeout.timeout(CLIENT_TIMEOUT) do
    transport = MCP::Client::Stdio.new(command: cmd[0], args: cmd[1..] || [])
    client = MCP::Client.new(transport: transport)
    client.connect(client_info: { "name" => "content-blocks-client-driver", "version" => "0.0.0" },
                   protocol_version: "2025-11-25")
    checks["sdk_checkout_is_pin"] = !commit.nil? && !pinned.nil? && commit == pinned
    checks["connect"] = client.connected?
    result["negotiated_protocol_version"] = client.protocol_version
    checks["protocol_version"] = client.protocol_version == "2025-11-25"
    caps = client.server_capabilities
    checks["capabilities_tools_only"] = caps.is_a?(Hash) && caps.keys == ["tools"]

    tools = client.tools
    checks["content_blocks_tool_listed"] =
      tools.map { |tool| tool.name }.include?("content_blocks")

    response = client.call_tool(name: "content_blocks", arguments: {})
    call_result = response.is_a?(Hash) ? response["result"] : nil
    checks["content_blocks_parsed_exactly"] =
      call_result.is_a?(Hash) &&
      call_result["content"] == expected_content_blocks &&
      !call_result.key?("isError") &&
      !call_result.key?("structuredContent")
    result["returned_content_types"] =
      if call_result.is_a?(Hash) && call_result["content"].is_a?(Array)
        call_result["content"].map { |block| block["type"] }
      else
        []
      end

    response = client.call_tool(name: "echo", arguments: { "text" => "after-content" })
    call_result = response.is_a?(Hash) ? response["result"] : nil
    checks["text_result_unchanged"] =
      call_result.is_a?(Hash) &&
      call_result["content"] == [{ "type" => "text", "text" => "echo:after-content" }]

    transport.close
    checks["close"] = true
  end
rescue Timeout::Error
  checks["timeout"] = false
rescue StandardError => e
  checks["exception"] = "#{e.class}: #{e.message}"
end

required = %w[
  sdk_checkout_is_pin connect protocol_version capabilities_tools_only
  content_blocks_tool_listed content_blocks_parsed_exactly text_result_unchanged close
]
ok = required.all? { |name| checks[name] == true }
result["status"] = ok ? "PASS" : "FAIL"
puts JSON.generate(result)
exit(ok ? 0 : 1)
