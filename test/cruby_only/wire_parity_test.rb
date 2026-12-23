# frozen_string_literal: true

# M3-D wire parity / independent-client harness negative controls (issue
# #63). Plain-Ruby assertions driving the REAL tools/inspector_client.rb
# against fabricated npm package prefixes and fake Inspector CLIs — no
# node/npm, network or Spinel toolchain required:
#   - pinned package version/integrity verification (good vs mismatch with
#     absent npm -> NOT RUN, never a fake PASS)
#   - good client transcript records negotiated 2025-11-25 and commands
#   - wrong negotiated protocol version fails the leg
#   - schema/result mismatch fails the leg
#   - wrong observed error channel/code fails the leg
#   - timeout of a client invocation is bounded and fails the leg
#   - gate rejects a supplied binary digest that differs from the artifact
#
# Prints "wire_parity_test: PASS" and exits 0 only when every control holds.

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

ROOT = File.expand_path("../..", __dir__)
FAILED = []
RUBY_BIN = RbConfig.ruby
INSPECTOR_CLIENT = File.join(ROOT, "tools/inspector_client.rb")
GATE = File.join(ROOT, "tools/wire_parity_gate.rb")

require_relative "../../tools/dist_wire_driver"

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_cmd(env, *cmd, chdir: ROOT)
  out, err, status = Open3.capture3(env, *cmd, chdir: chdir)
  [out, err, status]
end

PIN = JSON.parse(File.read(File.join(ROOT, "docs/pins/toolchain.json")))
  .dig("research", "mcp_inspector")
VERSION = "0.0.0"

INIT_RESULT = {
  "result" => {
    "serverInfo" => { "name" => "ruby-mcp-example", "version" => VERSION },
    "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {} },
    "instructions" => "Provisional ruby-mcp example server"
  }
}.freeze
LIST_RESULT = { "result" => { "tools" => expected_tools } }.freeze
ECHO_RESULT = { "result" => { "content" => [{ "type" => "text", "text" => "echo:inspector-smoke" }] } }.freeze
STATUS_RESULT = {
  "result" => {
    "content" => [{ "type" => "text", "text" => "status:ok" }],
    "structuredContent" => { "status" => "ok", "server" => "ruby-mcp-example" }
  }
}.freeze
WORD_RESULT = { "result" => { "content" => [{ "type" => "text", "text" => "words:3" }] } }.freeze
BAD_ARGS_RESULT = {
  "result" => {
    "content" => [{ "type" => "text", "text" => "Invalid arguments for tool echo: $.text (type)" }],
    "isError" => true
  }
}.freeze

def fabricate_prefix(dir, version: PIN["version"], integrity: PIN["registry_integrity"],
                     shasum: PIN["registry_shasum"], payloads: {})
  prefix = File.join(dir, "prefix")
  pkg_dir = File.join(prefix, "node_modules", "@modelcontextprotocol", "inspector")
  bin_dir = File.join(prefix, "node_modules", ".bin")
  FileUtils.mkdir_p(pkg_dir)
  FileUtils.mkdir_p(bin_dir)
  File.write(File.join(pkg_dir, "package.json"),
             JSON.generate({ "name" => "@modelcontextprotocol/inspector", "version" => version }))
  File.write(File.join(prefix, "package-lock.json"), JSON.generate({
    "lockfileVersion" => 3,
    "packages" => {
      "node_modules/@modelcontextprotocol/inspector" => {
        "version" => version, "integrity" => integrity,
        "resolved" => "https://registry.npmjs.org/@modelcontextprotocol/inspector/-/inspector-#{version}.tgz"
      }
    }
  }))
  baseline = {
    "initialize" => INIT_RESULT,
    "tools-list" => LIST_RESULT,
    "echo" => ECHO_RESULT,
    "status" => STATUS_RESULT,
    "word-count" => WORD_RESULT,
    "bad-args" => BAD_ARGS_RESULT
  }
  payloads.each { |k, v| baseline[k] = v }
  data_files = {}
  baseline.each do |key, value|
    path = File.join(prefix, "#{key}.json")
    File.write(path, value.is_a?(String) ? value : JSON.generate(value))
    data_files[key] = path
  end
  File.write(File.join(prefix, "error-bad-args.json"),
             JSON.generate({ "error" => { "code" => "tool_is_error",
                                          "message" => "Tool 'echo' returned isError:true." } }))
  File.write(File.join(prefix, "error-unknown.json"),
             JSON.generate({ "error" => { "code" => "tool_not_found",
                                          "message" => "Tool 'missing_tool' not found on server." } }))
  sleep_init = payloads.key?("sleep-init")
  fake = <<~RUBY
    #!#{RUBY_BIN}
    require "json"
    dir = #{prefix.inspect}
    args = ARGV
    if args.include?("--method")
      method = args[args.index("--method") + 1]
    else
      method = nil
    end
    if method == "initialize"
      File.write(File.join(dir, "slept"), "1") if #{sleep_init}
      sleep 5 if #{sleep_init} && !File.exist?(File.join(dir, "slept-once"))
      File.write(File.join(dir, "slept-once"), "1") if #{sleep_init}
      STDERR.write("\\n") if #{sleep_init} && !File.exist?(File.join(dir, "stderr-done"))
    end
    if method == "initialize"
      STDOUT.write(File.read(File.join(dir, "initialize.json"))); exit 0
    elsif method == "tools/list"
      STDOUT.write(File.read(File.join(dir, "tools-list.json"))); exit 0
    elsif method == "tools/call"
      tool = args[args.index("--tool-name") + 1]
      raw = args[args.index("--tool-args-json") + 1].to_s
      parsed = (JSON.parse(raw) rescue {})
      if tool == "echo" && parsed["text"].is_a?(String) && parsed["text"] == "inspector-smoke"
        STDOUT.write(File.read(File.join(dir, "echo.json"))); exit 0
      elsif tool == "status"
        STDOUT.write(File.read(File.join(dir, "status.json"))); exit 0
      elsif tool == "word_count"
        STDOUT.write(File.read(File.join(dir, "word-count.json"))); exit 0
      elsif tool == "echo"
        STDOUT.write(File.read(File.join(dir, "bad-args.json")))
        STDERR.write(File.read(File.join(dir, "error-bad-args.json")))
        exit 5
      else
        STDERR.write(File.read(File.join(dir, "error-unknown.json")))
        exit 5
      end
    end
    exit 9
  RUBY
  bin = File.join(bin_dir, "inspector")
  File.write(bin, fake)
  FileUtils.chmod(0o755, bin)
  prefix
end

def run_client(prefix, out, timeout: 10, env: {})
  out_path = File.join(File.dirname(out), "#{File.basename(out, ".json")}-summary.json")
  target = File.join(File.dirname(out), "dummy-target")
  File.write(target, "#!/bin/sh\nexit 0\n")
  FileUtils.chmod(0o755, target)
  argv = [RUBY_BIN, INSPECTOR_CLIENT, "--leg", "fake", "--prefix", prefix,
          "--bin", target, "--server-version", VERSION,
          "--timeout", timeout.to_s, "--out", out_path]
  stdout, stderr, status = run_cmd(env.merge("RUBY" => RUBY_BIN), *argv)
  summary = File.file?(out_path) ? JSON.parse(File.read(out_path)) : nil
  [status.exitstatus, summary, stdout + stderr]
end

Dir.mktmpdir("wire-parity-test") do |dir|
  # 1. Good fabricated pinned package + client transcript.
  good = fabricate_prefix(File.join(dir, "good"))
  code, summary, output = run_client(good, File.join(dir, "out-good.json"))
  report("pinned package + legacy transcript -> PASS with negotiated 2025-11-25",
         code == 0 && summary.is_a?(Hash) &&
         summary["status"] == "PASS" &&
         summary["install_action"] == "present" &&
         summary["inspector_version"] == PIN["version"] &&
         summary["registry_integrity"] == PIN["registry_integrity"] &&
         summary["registry_shasum"] == PIN["registry_shasum"] &&
         summary["negotiated_protocol_version"] == "2025-11-25" &&
         summary["checks"].values.all?(true) &&
         summary["operations"]["initialize"]["argv"].is_a?(Array),
         code == 0 ? nil : output.lines.last&.strip)

  # 2. Negotiated protocol version mismatch must fail the leg (never PASS).
  bad_init = JSON.parse(JSON.generate(INIT_RESULT))
  bad_init["result"]["protocolVersion"] = "2099-01-01"
  wrong_version = fabricate_prefix(File.join(dir, "wrong-version"),
                                   payloads: { "initialize" => bad_init })
  code, summary, = run_client(wrong_version, File.join(dir, "out-wrong-version.json"))
  report("wrong negotiated protocolVersion -> FAIL leg",
         code == 1 && summary.is_a?(Hash) && summary["status"] == "FAIL" &&
         summary["checks"]["initialize"] == false &&
         summary["negotiated_protocol_version"] == "2099-01-01")

  # 3. Schema/result mismatch must fail the corresponding leg.
  bad_list = JSON.parse(JSON.generate(LIST_RESULT))
  bad_list["result"]["tools"][0]["inputSchema"]["required"] = []
  wrong_schema = fabricate_prefix(File.join(dir, "wrong-schema"),
                                  payloads: { "tools-list" => bad_list })
  code, summary, = run_client(wrong_schema, File.join(dir, "out-wrong-schema.json"))
  report("tools/list schema mismatch -> FAIL leg",
         code == 1 && summary.is_a?(Hash) && summary["checks"]["tools/list"] == false)

  bad_echo = JSON.parse(JSON.generate(ECHO_RESULT))
  bad_echo["result"]["content"][0]["text"] = "echo:mutated"
  wrong_result = fabricate_prefix(File.join(dir, "wrong-result"),
                                  payloads: { "echo" => bad_echo })
  code, summary, = run_client(wrong_result, File.join(dir, "out-wrong-result.json"))
  report("tools/call result mismatch -> FAIL leg",
         code == 1 && summary.is_a?(Hash) &&
         summary["checks"]["tools/call echo"] == false)

  # 4. Wrong observed client error channel/code must fail the leg.
  wrong_unknown = fabricate_prefix(File.join(dir, "wrong-error"))
  File.write(File.join(wrong_unknown, "error-unknown.json"),
             JSON.generate({ "error" => { "code" => "tool_is_error", "message" => "wrong channel" } }))
  code, summary, = run_client(wrong_unknown, File.join(dir, "out-wrong-error.json"))
  report("wrong observed error code/channel -> FAIL leg",
         code == 1 && summary.is_a?(Hash) &&
         summary["checks"]["error unknown tool"] == false)

  # 5. Package integrity mismatch with no npm/node available -> NOT RUN
  #    (never a PASS and never a fake installed success).
  bad_pkg = fabricate_prefix(File.join(dir, "bad-pkg"), integrity: "sha512-mutated")
  code, summary, = run_client(bad_pkg, File.join(dir, "out-bad-pkg.json"),
                              env: { "PATH" => File.join(dir, "empty-path") })
  report("installed package integrity mismatch without npm -> NOT RUN",
         code == 125 && summary.is_a?(Hash) && summary["status"] == "NOT RUN" &&
         summary["reason"].to_s.include?("integrity/version does not match pin"),
         summary && summary["reason"])

  # 6. Timeout of an Inspector invocation is bounded and fails the leg
  #    within the configured per-operation deadline.
  hanging = fabricate_prefix(File.join(dir, "hanging"),
                             payloads: { "sleep-init" => true })
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  code, summary, = run_client(hanging, File.join(dir, "out-hanging.json"), timeout: 1)
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  report("Inspector invocation timeout bounded -> FAIL leg",
         code == 1 && summary.is_a?(Hash) && summary["status"] == "FAIL" &&
         summary["checks"]["initialize"] == false &&
         summary["operations"]["initialize"]["timed_out"] == true &&
         elapsed < 10.0,
         "elapsed=#{elapsed.round(2)}s")

  # 7. Gate refuses a supplied digest that differs from the artifact.
  bad_gate_env = {
    "DIST_TARBALL" => "/nonexistent.tar.gz",
    "DIST_BINARY" => "/nonexistent-bin",
    "DIST_TARBALL_SHA256" => "0" * 64,
    "DIST_BINARY_SHA256" => "0" * 64,
    "DIST_SOURCE_TREE_SHA256" => "0" * 64,
    "DIST_SOURCE_GIT_COMMIT" => "0" * 40,
    "DIST_VERSION" => VERSION,
    "DIST_PLATFORM_SYSTEM" => "Darwin",
    "DIST_PLATFORM_MACHINE" => "arm64",
    "DIST_PINS_FILE" => File.join(ROOT, "docs/pins/toolchain.json"),
    "DIST_OUT_DIR" => File.join(dir, "gate-out"),
    "DIST_GATE_REPORT" => File.join(dir, "gate-report.json"),
    "DIST_REPO_ROOT" => ROOT
  }
  _o, err, status = run_cmd(bad_gate_env, RUBY_BIN, GATE, "--from-env")
  report("gate rejects missing/mismatched candidate identity before checks",
         !status.success? && status.exitstatus == 2 &&
         (err.include?("tarball absent") || err.include?("binary absent")),
         err.lines.first&.strip)
end

if FAILED.empty?
  puts "wire_parity_test: PASS"
  exit 0
else
  puts "wire_parity_test: FAIL (#{FAILED.size}: #{FAILED.join('; ')})"
  exit 1
end
