#!/usr/bin/env ruby
# frozen_string_literal: true

# Real MCP client session against the isolated extracted candidate
# binary (M3-E, issue #64). Harness-side CRuby + pinned ruby-sdk client
# (docs/pins/toolchain.json research.ruby_sdk). The SDK spawns
# tools/clean_runtime_relay.rb (observer tooling); the relay spawns ONLY
# the extracted binary with the exact clean env (PATH=<empty dir>,
# HOME/TMPDIR=<throwaway>, unsetenv_others: true) from an outside-checkout
# cwd. The client verifies handshake/list/calls, protocol-error recovery
# within the same session (unknown tool -32602, bad arguments isError,
# then valid calls), pure stdout (raw captured stdout is all MCP JSON-RPC
# frames), empty stderr and clean target exit status 0.
#
#   ruby -I <ruby-sdk>/lib clean_runtime_client.rb \
#     --binary PATH --relay PATH --work-dir DIR --run-dir DIR \
#     --empty-path DIR --home DIR --tmpdir DIR --version VERSION --out FILE

require "digest"
require "json"
require "open3"
require "rbconfig"
require "timeout"

ROOT = File.expand_path("..", __dir__)

def fail_usage(msg)
  warn "clean-runtime-client: FAIL - #{msg}"
  exit 2
end

opts = {}
argv = ARGV.dup
while !argv.empty?
  flag = argv.shift
  case flag
  when "--binary", "--relay", "--work-dir", "--run-dir",
       "--empty-path", "--home", "--tmpdir", "--version", "--out"
    value = argv.shift
    fail_usage("#{flag} requires a value") if value.nil? || value.empty?
    opts[flag] = value
  else
    fail_usage("unknown argument #{flag}")
  end
end
%w[--binary --relay --work-dir --run-dir --empty-path --home --tmpdir --version --out].each do |k|
  fail_usage("missing #{k}") unless opts.key?(k)
end

begin
  require "mcp"
rescue LoadError => e
  warn "clean-runtime-client: SDK unavailable (#{e.message}); run with -I <ruby-sdk>/lib"
  exit 125
end

pins_path = File.join(ROOT, "docs/pins/toolchain.json")
pins = JSON.parse(File.read(pins_path))
pinned_commit = pins.dig("research", "ruby_sdk", "commit").to_s
loaded = $LOADED_FEATURES.find { |f| f.end_with?("/lib/mcp.rb") }
sdk_commit = begin
  if loaded
    out, = Open3.capture2("git", "-C", File.expand_path("../..", loaded), "rev-parse", "HEAD")
    out.strip
  end
rescue StandardError
  nil
end

binary = File.expand_path(opts["--binary"])
relay = File.expand_path(opts["--relay"])
work_dir = File.expand_path(opts["--work-dir"])
run_dir = File.expand_path(opts["--run-dir"])
empty_path = File.expand_path(opts["--empty-path"])
home = File.expand_path(opts["--home"])
tmpdir = File.expand_path(opts["--tmpdir"])
out_path = File.expand_path(opts["--out"])
expected_version = opts["--version"]
capture_out = File.join(work_dir, "client-target.stdout")
capture_err = File.join(work_dir, "client-target.stderr")
status_file = File.join(work_dir, "client-target.status.json")

checks = {}
checks["sdk_checkout_is_pin"] = !sdk_commit.nil? && sdk_commit == pinned_commit
checks["binary_in_isolated_dir"] =
  !binary.start_with?(ROOT + "/") &&
  File.directory?(File.dirname(binary)) &&
  Dir.children(File.dirname(binary)) == [File.basename(binary)]
checks["relay_script_present"] = File.file?(relay)
checks["run_cwd_outside_checkout"] = !run_dir.start_with?(ROOT + "/") && run_dir != ROOT

sdk_error = nil
begin
  Timeout.timeout(45) do
    relay_args = [
      relay,
      "--binary", binary,
      "--stdout-capture", capture_out,
      "--stderr-capture", capture_err,
      "--status-file", status_file,
      "--empty-path", empty_path,
      "--home", home,
      "--tmpdir", tmpdir,
      "--cwd", run_dir
    ]
    # Observer tooling env: keep the relay runnable, unset inherited
    # variables the SDK would otherwise pass through. The TARGET env is
    # set exclusively inside the relay (exact hash + unsetenv_others).
    relay_env = {
      "PATH" => ENV["PATH"],
      "HOME" => ENV["HOME"],
      "LOGNAME" => nil,
      "SHELL" => nil,
      "TERM" => nil,
      "USER" => nil,
      "GEM_HOME" => nil,
      "GEM_PATH" => nil
    }
    transport = MCP::Client::Stdio.new(command: RbConfig.ruby, args: relay_args,
                                       env: relay_env, read_timeout: 10)
    client = MCP::Client.new(transport: transport)
    client.connect(client_info: { "name" => "m3e-clean-runtime", "version" => "0.0.0" },
                   protocol_version: "2025-11-25")
    checks["connect"] = client.connected?
    checks["protocol_version"] = (client.protocol_version == "2025-11-25")
    info = client.server_info
    checks["server_info"] = info.is_a?(Hash) &&
      info["serverInfo"] == { "name" => "ruby-mcp-example", "version" => expected_version }
    caps = client.server_capabilities
    checks["capabilities_tools_only"] = caps.is_a?(Hash) && caps.keys == ["tools"]
    tools = client.tools
    checks["tools_list_three_named"] =
      tools.size == 3 && tools.map(&:name) == %w[echo status word_count] &&
      tools.all? { |t| t.input_schema.is_a?(Hash) && t.input_schema["type"] == "object" }

    response = client.call_tool(name: "echo", arguments: { "text" => "clean-runtime" })
    result = response.is_a?(Hash) ? response["result"] : nil
    checks["call_echo"] = result.is_a?(Hash) &&
      result["content"] == [{ "type" => "text", "text" => "echo:clean-runtime" }] &&
      (result["isError"].nil? || result["isError"] == false)

    response = client.call_tool(name: "status", arguments: {})
    result = response.is_a?(Hash) ? response["result"] : nil
    checks["call_status_structured"] = result.is_a?(Hash) &&
      result["structuredContent"] == { "status" => "ok", "server" => "ruby-mcp-example" }

    response = client.call_tool(name: "word_count", arguments: { "text" => "a b  c" })
    result = response.is_a?(Hash) ? response["result"] : nil
    checks["call_word_count"] = result.is_a?(Hash) &&
      result["content"] == [{ "type" => "text", "text" => "words:3" }]

    # Error recovery 1: protocol error (-32602) on unknown tool, then a
    # valid call in the same session must still succeed. The SDK raises
    # ServerError for a JSON-RPC error response.
    unknown_code = nil
    begin
      unknown = client.call_tool(name: "missing_tool", arguments: {})
      unknown_code = unknown.dig("error", "code") if unknown.is_a?(Hash)
    rescue MCP::Client::ServerError => e
      unknown_code = e.code
    end
    checks["unknown_tool_error_frame"] = unknown_code == -32_602
    after_unknown = client.call_tool(name: "echo", arguments: { "text" => "after-unknown" })
    r = after_unknown.is_a?(Hash) ? after_unknown["result"] : nil
    checks["recover_after_protocol_error"] = r.is_a?(Hash) &&
      r["content"] == [{ "type" => "text", "text" => "echo:after-unknown" }]

    # Error recovery 2: invalid arguments produce an isError tool result
    # (not a protocol error), then another valid call succeeds.
    bad_args = client.call_tool(name: "echo", arguments: { "text" => 5 })
    r = bad_args.is_a?(Hash) ? bad_args["result"] : nil
    checks["bad_args_iserror"] = r.is_a?(Hash) && r["isError"] == true
    after_bad_args = client.call_tool(name: "status", arguments: {})
    r = after_bad_args.is_a?(Hash) ? after_bad_args["result"] : nil
    checks["recover_after_tool_error"] = r.is_a?(Hash) &&
      r["structuredContent"] == { "status" => "ok", "server" => "ruby-mcp-example" }

    transport.close
    checks["client_close"] = true
  end
rescue Timeout::Error
  checks["timeout"] = false
  sdk_error = "Timeout::Error"
rescue StandardError => e
  checks["exception"] = "#{e.class}: #{e.message}"
  sdk_error = "#{e.class}: #{e.message}"
end

# Raw target capture / exit status (the target process the relay spawned).
raw_out = File.file?(capture_out) ? File.binread(capture_out) : ""
raw_err = File.file?(capture_err) ? File.binread(capture_err) : ""
target_status = File.file?(status_file) ? (JSON.parse(File.read(status_file)) rescue nil) : nil

lines = raw_out.lines.map(&:chomp)
parsed = []
pure_stdout = true
lines.each do |line|
  begin
    msg = JSON.parse(line)
  rescue JSON::ParserError
    pure_stdout = false
    next
  end
  unless msg.is_a?(Hash) && msg["jsonrpc"] == "2.0" && (msg.key?("result") != msg.key?("error"))
    pure_stdout = false
    next
  end
  parsed << msg
end
checks["pure_stdout"] = pure_stdout && !lines.empty?
checks["stdout_frame_count"] = parsed.size == 9
checks["stderr_empty"] = raw_err.empty?
checks["target_clean_exit"] = target_status.is_a?(Hash) &&
  target_status["success"] == true && target_status["exitstatus"] == 0 &&
  target_status["signaled"] == false

required = %w[
  sdk_checkout_is_pin binary_in_isolated_dir relay_script_present
  run_cwd_outside_checkout connect protocol_version server_info
  capabilities_tools_only tools_list_three_named call_echo
  call_status_structured call_word_count unknown_tool_error_frame
  recover_after_protocol_error bad_args_iserror recover_after_tool_error
  client_close pure_stdout stdout_frame_count stderr_empty target_clean_exit
]
ok = required.all? { |k| checks[k] == true }

summary = {
  "status" => ok ? "PASS" : "FAIL",
  "sdk_version" => defined?(MCP::VERSION) ? MCP::VERSION : nil,
  "sdk_commit" => sdk_commit,
  "pinned_sdk_commit" => pinned_commit,
  "binary_sha256" => File.file?(binary) ? Digest::SHA256.file(binary).hexdigest : nil,
  "target_exit_status" => target_status,
  "stdout_lines" => lines.size,
  "stderr_bytes" => raw_err.bytesize,
  "checks" => checks,
  "error" => sdk_error
}
File.write(out_path, JSON.pretty_generate(summary) + "\n")
puts JSON.generate(summary)
exit(ok ? 0 : 1)
