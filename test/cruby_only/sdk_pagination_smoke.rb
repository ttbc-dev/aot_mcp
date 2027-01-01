#!/usr/bin/env ruby
# frozen_string_literal: true

# Real-client pagination evidence for issue #115: drives the library-backed
# pagination fixture server (page_size 2, seven static tools) with the
# pinned ruby-sdk client in legacy 2025-11-25 mode over stdio. Exercises
# both the explicit single-page `list_tools(cursor:)` iteration loop and
# the SDK's automatic all-pages `tools` helper, plus idempotent cursor
# replay and invalid-cursor failure. CRuby-only harness; the server under
# test may be CRuby-interpreted source or the compiled pinned Spinel
# binary.
#
#   ruby -I <ruby-sdk>/lib sdk_pagination_smoke.rb --runtime cruby --server SRC
#   ruby -I <ruby-sdk>/lib sdk_pagination_smoke.rb --runtime native --bin PATH

require "json"
require "optparse"
require "rbconfig"
require "timeout"

SMOKE_TIMEOUT = 30
EXPECTED_NAMES = %w[alpha beta gamma delta epsilon zeta eta].freeze

def pinned_sdk_commit
  path = File.expand_path("../../docs/pins/toolchain.json", __dir__)
  return nil unless File.exist?(path)

  pins = JSON.parse(File.read(path))
  commit = pins.dig("research", "ruby_sdk", "commit")
  commit.is_a?(String) ? commit : nil
end

def sdk_commit
  loaded = $LOADED_FEATURES.find { |f| f.end_with?("/lib/mcp.rb") }
  return nil unless loaded

  require "open3"
  out, status = Open3.capture2(
    "git", "-C", File.expand_path("../..", loaded), "rev-parse", "HEAD"
  )
  return nil unless status.success?

  out.strip.empty? ? nil : out.strip
end

def tool_names(page)
  page.tools.map { |tool| tool.name }
end

def main
  opts = { "runtime" => nil, "server" => nil, "bin" => nil }
  OptionParser.new do |o|
    o.on("--runtime NAME") { |v| opts["runtime"] = v }
    o.on("--server PATH") { |v| opts["server"] = v }
    o.on("--bin PATH") { |v| opts["bin"] = v }
  end.parse!
  runtime = opts["runtime"]
  unless %w[cruby native].include?(runtime)
    warn "usage: sdk_pagination_smoke.rb --runtime cruby|native (--server SRC | --bin PATH)"
    exit 2
  end

  begin
    require "mcp"
  rescue LoadError => e
    warn "sdk_pagination_smoke: cannot load mcp (#{e.message}); pass -I <ruby-sdk>/lib"
    exit 2
  end

  cmd = if runtime == "cruby"
          unless opts["server"] && File.exist?(opts["server"])
            warn "sdk_pagination_smoke: --server source missing: #{opts['server']}"
            exit 2
          end
          [RbConfig.ruby, File.expand_path(opts["server"])]
        else
          unless opts["bin"] && File.executable?(opts["bin"])
            warn "sdk_pagination_smoke: --bin missing or not executable: #{opts['bin']}"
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
    "server_command" => cmd,
    "checks" => {},
    "pages" => []
  }
  checks = result["checks"]
  checks["sdk_checkout_is_pin"] = !commit.nil? && !pinned.nil? && commit == pinned

  begin
    Timeout.timeout(SMOKE_TIMEOUT) do
      transport = MCP::Client::Stdio.new(command: cmd[0], args: cmd[1..] || [])
      client = MCP::Client.new(transport: transport)
      client.connect(
        client_info: { "name" => "pagination-sdk-smoke", "version" => "0.0.0" },
        protocol_version: "2025-11-25"
      )
      checks["connect"] = client.connected?
      checks["protocol_version"] = client.protocol_version == "2025-11-25"

      page1 = client.list_tools
      page2 = client.list_tools(cursor: page1.next_cursor)
      page3 = client.list_tools(cursor: page2.next_cursor)
      page4 = client.list_tools(cursor: page3.next_cursor)

      checks["explicit_page_1"] =
        tool_names(page1) == %w[alpha beta] &&
        page1.next_cursor.is_a?(String) && !page1.next_cursor.empty?
      checks["explicit_page_2"] =
        tool_names(page2) == %w[gamma delta] &&
        page2.next_cursor.is_a?(String) && !page2.next_cursor.empty? &&
        page2.next_cursor != page1.next_cursor
      checks["explicit_page_3"] =
        tool_names(page3) == %w[epsilon zeta] &&
        page3.next_cursor.is_a?(String) && !page3.next_cursor.empty? &&
        page3.next_cursor != page2.next_cursor
      checks["explicit_last_page"] =
        tool_names(page4) == %w[eta] && page4.next_cursor.nil?

      page2_repeat = client.list_tools(cursor: page1.next_cursor)
      checks["repeated_cursor_idempotent"] =
        tool_names(page2_repeat) == %w[gamma delta] &&
        page2_repeat.next_cursor == page2.next_cursor

      all_tools = client.tools
      checks["client_tools_all_pages"] =
        all_tools.map { |tool| tool.name } == EXPECTED_NAMES &&
        all_tools.all? do |tool|
          tool.input_schema.is_a?(Hash) && tool.input_schema["type"] == "object"
        end

      invalid_rejected = false
      begin
        response = client.list_tools(cursor: "forged-cursor")
        error = response.is_a?(Hash) ? response["error"] : nil
        invalid_rejected = error.is_a?(Hash) &&
                           error["code"] == -32_602 &&
                           !error.key?("data")
      rescue StandardError => e
        invalid_rejected = e.respond_to?(:code) && e.code == -32_602
      end
      checks["invalid_cursor_rejected"] = invalid_rejected

      result["pages"] = [page1, page2, page3, page4].map do |page|
        {
          "tools" => tool_names(page),
          "next_cursor" => page.next_cursor
        }
      end

      transport.close
      checks["close"] = true
    end
  rescue Timeout::Error
    checks["timeout"] = false
  rescue StandardError => e
    checks["exception"] = "#{e.class}: #{e.message}"
  end

  ok = checks["sdk_checkout_is_pin"] && checks["connect"] &&
       checks["protocol_version"] && checks["explicit_page_1"] &&
       checks["explicit_page_2"] && checks["explicit_page_3"] &&
       checks["explicit_last_page"] && checks["repeated_cursor_idempotent"] &&
       checks["client_tools_all_pages"] && checks["invalid_cursor_rejected"] &&
       checks["close"]
  result["status"] = ok ? "PASS" : "FAIL"
  puts JSON.generate(result)
  exit(ok ? 0 : 1)
end

main
