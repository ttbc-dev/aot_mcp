#!/usr/bin/env ruby
# frozen_string_literal: true

# Independent real MCP client #2: pinned MCP Inspector 2.13.0 CLI
# (docs/pins/toolchain.json research.mcp_inspector; M3-A contract).
# Harness-only Node/npm tooling, never a product dependency. Installs the
# pinned npm package into an isolated cache prefix, verifies package
# version and npm lock integrity/shasum against the pin, then drives the
# candidate server through real initialize, tools/list and tools/call
# operations (valid arguments plus observed client-side error channels).
#
#   ruby tools/inspector_client.rb --leg NAME --prefix DIR \
#     --bin PATH [--server-version V] --out FILE
#   ruby tools/inspector_client.rb --leg NAME --prefix DIR \
#     --ruby PATH --server PATH [--server-version V] --out FILE
#   ruby tools/inspector_client.rb --self-test
#
# Exit 0 PASS, 1 FAIL, 125 NOT RUN (npm/node or pinned package absent).

require "fileutils"
require "json"
require "open3"
require "optparse"
require "tmpdir"

require_relative "bounded_run"
require_relative "dist_wire_driver"

ROOT = File.expand_path("..", __dir__)
PINS_PATH = File.join(ROOT, "docs/pins/toolchain.json")
INSPECTOR_PACKAGE = "@modelcontextprotocol/inspector"

def fail_usage(message)
  warn "inspector-client: FAIL - #{message}"
  exit 2
end

def parse_json_text(text)
  stripped = text.to_s.strip
  return nil if stripped.empty?
  JSON.parse(stripped)
rescue JSON::ParserError
  nil
end

def parse_json_lines(text)
  text.to_s.lines.map(&:strip).reject(&:empty?).map do |line|
    begin
      JSON.parse(line)
    rescue JSON::ParserError
      nil
    end
  end
end

def load_inspector_pin
  pins = JSON.parse(File.read(PINS_PATH))
  block = pins.dig("research", "mcp_inspector")
  unless block.is_a?(Hash)
    raise "docs/pins/toolchain.json missing research.mcp_inspector"
  end
  package = block["package"]
  version = block["version"]
  integrity = block["registry_integrity"]
  shasum = block["registry_shasum"]
  unless package == INSPECTOR_PACKAGE
    raise "unexpected inspector package pin #{package.inspect}"
  end
  unless version.is_a?(String) && !version.empty?
    raise "inspector version pin missing"
  end
  unless integrity.is_a?(String) && integrity.start_with?("sha512-")
    raise "inspector registry_integrity pin missing or malformed"
  end
  unless shasum.is_a?(String) && shasum.match?(/\A[0-9a-f]{40}\z/)
    raise "inspector registry_shasum pin missing or malformed"
  end
  {
    "package" => package,
    "version" => version,
    "registry_integrity" => integrity,
    "registry_shasum" => shasum
  }
rescue SystemCallError, JSON::ParserError => e
  raise "cannot read inspector pin: #{e.message}"
end

def lock_entries(prefix)
  [File.join(prefix, "package-lock.json"),
   File.join(prefix, "node_modules", ".package-lock.json")].filter_map do |path|
    next unless File.file?(path)
    begin
      doc = JSON.parse(File.read(path))
      packages = doc["packages"]
      next unless packages.is_a?(Hash)
      packages.filter_map do |key, value|
        next unless key.to_s.end_with?("/node_modules/#{INSPECTOR_PACKAGE}") ||
                    key.to_s == "node_modules/#{INSPECTOR_PACKAGE}"
        next unless value.is_a?(Hash)
        value.merge("__key" => key)
      end
    rescue JSON::ParserError
      nil
    end
  end.flatten
end

def verify_installation(prefix, pin)
  pkg_dir = File.join(prefix, "node_modules", *INSPECTOR_PACKAGE.split("/"))
  pkg_json_path = File.join(pkg_dir, "package.json")
  bin = File.join(prefix, "node_modules", ".bin", "inspector")
  return ["installed package.json missing at #{pkg_json_path}"] unless File.file?(pkg_json_path)
  unless File.executable?(bin)
    return ["installed inspector bin missing or not executable at #{bin}"]
  end
  begin
    pkg = JSON.parse(File.read(pkg_json_path))
  rescue JSON::ParserError => e
    return ["installed package.json is not JSON: #{e.message}"]
  end
  return ["installed package name #{pkg['name'].inspect} != #{INSPECTOR_PACKAGE.inspect}"] unless pkg["name"] == INSPECTOR_PACKAGE
  return ["installed version #{pkg['version'].inspect} != pinned #{pin['version'].inspect}"] unless pkg["version"] == pin["version"]
  entries = lock_entries(prefix)
  matching = entries.find do |entry|
    entry["version"] == pin["version"] && entry["integrity"] == pin["registry_integrity"]
  end
  if matching.nil?
    detail = entries.map { |e| "#{e['__key']}=#{e['version']}/#{e['integrity']}" }.join("; ")
    return ["npm lock integrity/version does not match pin (entries: #{detail})"]
  end
  resolved = matching["resolved"].to_s
  unless resolved.end_with?("/inspector-#{pin['version']}.tgz")
    return ["npm lock resolved URL #{resolved.inspect} does not identify inspector-#{pin['version']}.tgz"]
  end
  []
end

def ensure_inspector(prefix, pin)
  errors = verify_installation(prefix, pin)
  return ["present", errors] if errors.empty?

  npm = ENV["PATH"].to_s.split(File::PATH_SEPARATOR).map { |d|
    File.join(d, "npm")
  }.find { |path| File.executable?(path) }
  node = ENV["PATH"].to_s.split(File::PATH_SEPARATOR).map { |d|
    File.join(d, "node")
  }.find { |path| File.executable?(path) }
  return [nil, errors + ["npm unavailable on PATH; cannot install pinned package"]] if npm.nil?
  return [nil, errors + ["node unavailable on PATH; cannot install pinned package"]] if node.nil?

  FileUtils.rm_rf(prefix)
  FileUtils.mkdir_p(File.dirname(prefix))
  argv = [
    npm, "install", "--prefix", prefix, "--ignore-scripts",
    "--no-audit", "--no-fund", "#{pin['package']}@#{pin['version']}"
  ]
  install = BoundedRun.run(argv, log: File.join(Dir.tmpdir, "inspector-install-#{Process.pid}.log"),
                                err_log: File.join(Dir.tmpdir, "inspector-install-#{Process.pid}.err"),
                                deadline: 180, chdir: Dir.tmpdir)
  unless install.status&.success?
    detail = begin
      File.read(File.join(Dir.tmpdir, "inspector-install-#{Process.pid}.err")).lines.last.to_s.strip
    rescue StandardError
      ""
    end
    return [nil, ["npm install #{pin['package']}@#{pin['version']} failed: #{detail}"]]
  end
  errors = verify_installation(prefix, pin)
  ["installed", errors]
end

def initialize_result_ok?(doc, server_version)
  return false unless doc.is_a?(Hash)
  return false unless doc.keys == ["result"]
  doc["result"] == {
    "serverInfo" => { "name" => EXPECTED_SERVER_NAME, "version" => server_version },
    "protocolVersion" => EXPECTED_PROTOCOL_VERSION,
    "capabilities" => { "tools" => {} },
    "instructions" => EXPECTED_INSTRUCTIONS
  }
end

def tools_list_ok?(doc)
  doc.is_a?(Hash) && doc.keys == ["result"] &&
    doc["result"].is_a?(Hash) && doc["result"].keys == ["tools"] &&
    doc["result"]["tools"] == expected_tools
end

def call_result_ok?(doc, expected_result)
  doc.is_a?(Hash) && doc.keys == ["result"] && doc["result"] == expected_result
end

def text_call_result(text)
  { "content" => [{ "type" => "text", "text" => text }] }
end

def structured_call_result(text, structured)
  {
    "content" => [{ "type" => "text", "text" => text }],
    "structuredContent" => structured
  }
end

def tool_error_call_result(text)
  {
    "content" => [{ "type" => "text", "text" => text }],
    "isError" => true
  }
end

def error_doc_code(doc)
  doc.is_a?(Hash) && doc["error"].is_a?(Hash) ? doc["error"]["code"] : nil
end

def run_inspector(bin, args, cwd, timeout)
  stamp = "#{Process.pid}-#{rand(1_000_000)}"
  out_path = File.join(Dir.tmpdir, "inspector-out-#{stamp}.txt")
  err_path = File.join(Dir.tmpdir, "inspector-err-#{stamp}.txt")
  result = BoundedRun.run([bin] + args, log: out_path, err_log: err_path,
                                            deadline: timeout, chdir: cwd)
  out = File.file?(out_path) ? File.read(out_path) : ""
  err = File.file?(err_path) ? File.read(err_path) : ""
  File.delete(out_path) if File.file?(out_path)
  File.delete(err_path) if File.file?(err_path)
  {
    "argv" => [bin] + args,
    "exitstatus" => result.status&.exitstatus,
    "signaled" => result.status&.signaled? ? true : false,
    "timed_out" => result.timed_out && result.status&.signaled? ? true : false,
    "stdout" => out,
    "stderr" => err,
    "stdout_json" => parse_json_text(out),
    "stderr_json" => parse_json_text(err)
  }
end

def self_test
  pass = 0
  bad = 0
  report = lambda do |ok, label|
    ok ? pass += 1 : bad += 1
    puts "  #{ok ? "ok  " : "FAIL"} #{label}"
  end

  good_init = {
    "result" => {
      "serverInfo" => { "name" => EXPECTED_SERVER_NAME, "version" => "0.0.0" },
      "protocolVersion" => "2025-11-25",
      "capabilities" => { "tools" => {} },
      "instructions" => EXPECTED_INSTRUCTIONS
    }
  }
  report.call(initialize_result_ok?(good_init, "0.0.0"),
              "initialize predicate accepts negotiated 2025-11-25 exact result")
  mutated = JSON.parse(JSON.generate(good_init))
  mutated["result"]["protocolVersion"] = "2099-01-01"
  report.call(!initialize_result_ok?(mutated, "0.0.0"),
              "initialize predicate rejects negotiated-version mismatch")
  mutated = JSON.parse(JSON.generate(good_init))
  mutated["result"]["serverInfo"]["version"] = "9.9.9"
  report.call(!initialize_result_ok?(mutated, "0.0.0"),
              "initialize predicate rejects server version mismatch")
  mutated = JSON.parse(JSON.generate(good_init))
  mutated["result"]["capabilities"]["logging"] = {}
  report.call(!initialize_result_ok?(mutated, "0.0.0"),
              "initialize predicate rejects extra capabilities")

  good_list = { "result" => { "tools" => expected_tools } }
  report.call(tools_list_ok?(good_list), "tools list predicate accepts exact declarations")
  mutated = JSON.parse(JSON.generate(good_list))
  mutated["result"]["tools"][0]["inputSchema"]["required"] = []
  report.call(!tools_list_ok?(mutated), "tools list predicate rejects schema mismatch")

  good_echo = { "result" => text_call_result("echo:inspector-smoke") }
  report.call(call_result_ok?(good_echo, text_call_result("echo:inspector-smoke")),
              "call predicate accepts exact text result")
  report.call(!call_result_ok?(good_echo, text_call_result("echo:other")),
              "call predicate rejects wrong result text")
  good_status = {
    "result" => structured_call_result("status:ok",
      { "status" => "ok", "server" => EXPECTED_SERVER_NAME })
  }
  report.call(call_result_ok?(good_status,
    structured_call_result("status:ok", { "status" => "ok", "server" => EXPECTED_SERVER_NAME })),
              "call predicate accepts exact structured result")
  report.call(!call_result_ok?(good_status,
    structured_call_result("status:ok", { "status" => "bad", "server" => EXPECTED_SERVER_NAME })),
              "call predicate rejects wrong structuredContent")

  error_result = { "result" => tool_error_call_result("Invalid arguments for tool echo: $.text (type)") }
  report.call(call_result_ok?(error_result,
    tool_error_call_result("Invalid arguments for tool echo: $.text (type)")),
              "in-band tool error predicate accepts exact isError result")
  report.call(!call_result_ok?(error_result,
    tool_error_call_result("Invalid arguments for tool echo: $.text (required)")),
              "in-band tool error predicate rejects wrong error text")
  report.call(error_doc_code({ "error" => { "code" => "tool_is_error" } }) == "tool_is_error",
              "error code predicate extracts tool_is_error")
  report.call(error_doc_code({ "error" => { "code" => "tool_not_found" } }) != "tool_is_error",
              "error code predicate rejects wrong client error code")

  # Installed package verification negative controls.
  Dir.mktmpdir("inspector-client-selftest") do |dir|
    pin = {
      "package" => INSPECTOR_PACKAGE, "version" => "2.13.0",
      "registry_integrity" => "sha512-test", "registry_shasum" => "0" * 40
    }
    prefix = File.join(dir, "good")
    FileUtils.mkdir_p(File.join(prefix, "node_modules", "@modelcontextprotocol", "inspector"))
    FileUtils.mkdir_p(File.join(prefix, "node_modules", ".bin"))
    File.write(File.join(prefix, "node_modules", "@modelcontextprotocol", "inspector", "package.json"),
               JSON.generate({ "name" => INSPECTOR_PACKAGE, "version" => "2.13.0" }))
    File.write(File.join(prefix, "node_modules", ".bin", "inspector"), "#!/bin/sh\nexit 0\n")
    FileUtils.chmod(0o755, File.join(prefix, "node_modules", ".bin", "inspector"))
    File.write(File.join(prefix, "package-lock.json"), JSON.generate({
      "lockfileVersion" => 3,
      "packages" => {
        "node_modules/@modelcontextprotocol/inspector" => {
          "version" => "2.13.0", "integrity" => "sha512-test",
          "resolved" => "https://registry.npmjs.org/@modelcontextprotocol/inspector/-/inspector-2.13.0.tgz"
        }
      }
    }))
    report.call(verify_installation(prefix, pin).empty?,
                "installed package pin/version/integrity accepted")

    File.write(File.join(prefix, "package-lock.json"), JSON.generate({
      "lockfileVersion" => 3,
      "packages" => {
        "node_modules/@modelcontextprotocol/inspector" => {
          "version" => "2.13.0", "integrity" => "sha512-other",
          "resolved" => "https://registry.npmjs.org/@modelcontextprotocol/inspector/-/inspector-2.13.0.tgz"
        }
      }
    }))
    report.call(!verify_installation(prefix, pin).empty?,
                "installed package integrity mismatch rejected")

    File.write(File.join(prefix, "node_modules", "@modelcontextprotocol", "inspector", "package.json"),
               JSON.generate({ "name" => INSPECTOR_PACKAGE, "version" => "2.12.0" }))
    report.call(!verify_installation(prefix, pin).empty?,
                "installed package version mismatch rejected")
  end

  puts "inspector client self-test: #{pass} ok / #{bad} bad"
  exit(bad.zero? ? 0 : 1)
end

if ARGV.include?("--self-test")
  require "tmpdir"
  ARGV.delete("--self-test")
  self_test
end

opts = { leg: nil, prefix: nil, bin: nil, ruby: nil, server: nil,
         out: nil, version: nil, timeout: 60, chdir: ROOT }
OptionParser.new do |o|
  o.on("--leg NAME") { |v| opts[:leg] = v }
  o.on("--prefix DIR") { |v| opts[:prefix] = v }
  o.on("--bin PATH") { |v| opts[:bin] = v }
  o.on("--ruby PATH") { |v| opts[:ruby] = v }
  o.on("--server PATH") { |v| opts[:server] = v }
  o.on("--server-version V") { |v| opts[:version] = v }
  o.on("--out FILE") { |v| opts[:out] = v }
  o.on("--timeout SECONDS") { |v| opts[:timeout] = v.to_i }
  o.on("--chdir DIR") { |v| opts[:chdir] = v }
end.parse!

fail_usage("--leg required") unless opts[:leg].is_a?(String) && !opts[:leg].empty?
fail_usage("--prefix required") unless opts[:prefix].is_a?(String) && !opts[:prefix].empty?
fail_usage("--out required") unless opts[:out].is_a?(String) && !opts[:out].empty?
if opts[:bin]
  fail_usage("--bin missing or not executable: #{opts[:bin]}") unless File.executable?(opts[:bin])
  target = [File.expand_path(opts[:bin])]
else
  unless opts[:ruby] && opts[:server]
    fail_usage("provide --bin PATH or --ruby PATH --server PATH")
  end
  fail_usage("--server missing: #{opts[:server]}") unless File.file?(opts[:server])
  target = [File.expand_path(opts[:ruby]), File.expand_path(opts[:server])]
end
fail_usage("--timeout must be 1..3600") unless (1..3600).cover?(opts[:timeout])

server_version = opts[:version]
unless server_version
  begin
    require_relative "../lib/ruby_mcp/version"
    server_version = RubyMCP::VERSION
  rescue StandardError
    fail_usage("--server-version required when product version is unreadable")
  end
end

pin = begin
  load_inspector_pin
rescue RuntimeError => e
  fail_usage(e.message)
end

prefix = File.expand_path(opts[:prefix])
action, install_errors = ensure_inspector(prefix, pin)
if action.nil?
  summary = {
    "leg" => opts[:leg],
    "status" => "NOT RUN",
    "reason" => install_errors.join("; "),
    "inspector_version_pin" => pin["version"],
    "registry_integrity" => pin["registry_integrity"],
    "registry_shasum" => pin["registry_shasum"],
    "target_command" => target
  }
  FileUtils.mkdir_p(File.dirname(opts[:out]))
  File.write(opts[:out], JSON.pretty_generate(summary) + "\n")
  puts "inspector-client (#{opts[:leg]}): NOT RUN - #{summary['reason']}"
  exit 125
end

unless install_errors.empty?
  summary = {
    "leg" => opts[:leg],
    "status" => "FAIL",
    "reason" => install_errors.join("; "),
    "inspector_version_pin" => pin["version"],
    "registry_integrity" => pin["registry_integrity"],
    "registry_shasum" => pin["registry_shasum"],
    "target_command" => target
  }
  FileUtils.mkdir_p(File.dirname(opts[:out]))
  File.write(opts[:out], JSON.pretty_generate(summary) + "\n")
  puts "inspector-client (#{opts[:leg]}): FAIL - #{summary['reason']}"
  exit 1
end

bin = File.join(prefix, "node_modules", ".bin", "inspector")
base = ["--cli", "--format", "json", "--quiet"]
operations = {}
checks = {}

run_op = lambda do |name, method_args, validator|
  argv = base + method_args + ["--"] + target
  record = run_inspector(bin, argv, opts[:chdir], opts[:timeout])
  ok, detail = validator.call(record)
  record["status"] = ok ? "PASS" : "FAIL"
  record["detail"] = detail
  operations[name] = record
  checks[name] = ok
  puts "  #{name}: #{record['status']}#{ok ? "" : " (#{detail})"}"
  record
end

init_record = run_op.call("initialize", ["--method", "initialize"],
  lambda do |rec|
    ok = rec["exitstatus"] == 0 && initialize_result_ok?(rec["stdout_json"], server_version)
    [ok, ok ? nil : "negotiated=#{rec.dig('stdout_json', 'result', 'protocolVersion').inspect} exit=#{rec['exitstatus']}"]
  end)

run_op.call("tools/list", ["--method", "tools/list"],
  lambda do |rec|
    ok = rec["exitstatus"] == 0 && tools_list_ok?(rec["stdout_json"])
    [ok, ok ? nil : "tools list result differs from authored declarations (exit=#{rec['exitstatus']})"]
  end)

run_op.call("tools/call echo", ["--method", "tools/call", "--tool-name", "echo",
                                "--tool-args-json", JSON.generate({ "text" => "inspector-smoke" })],
  lambda do |rec|
    ok = rec["exitstatus"] == 0 &&
         call_result_ok?(rec["stdout_json"], text_call_result("echo:inspector-smoke"))
    [ok, ok ? nil : "echo result differs (exit=#{rec['exitstatus']})"]
  end)

run_op.call("tools/call status", ["--method", "tools/call", "--tool-name", "status",
                                  "--tool-args-json", "{}"],
  lambda do |rec|
    expected = structured_call_result("status:ok",
      { "status" => "ok", "server" => EXPECTED_SERVER_NAME })
    ok = rec["exitstatus"] == 0 && call_result_ok?(rec["stdout_json"], expected)
    [ok, ok ? nil : "status structured result differs (exit=#{rec['exitstatus']})"]
  end)

run_op.call("tools/call word_count", ["--method", "tools/call", "--tool-name", "word_count",
                                      "--tool-args-json", JSON.generate({ "text" => "a b  c" })],
  lambda do |rec|
    ok = rec["exitstatus"] == 0 &&
         call_result_ok?(rec["stdout_json"], text_call_result("words:3"))
    [ok, ok ? nil : "word_count result differs (exit=#{rec['exitstatus']})"]
  end)

run_op.call("error bad arguments", ["--method", "tools/call", "--tool-name", "echo",
                                    "--tool-args-json", JSON.generate({ "text" => 5 })],
  lambda do |rec|
    expected_result = tool_error_call_result("Invalid arguments for tool echo: $.text (type)")
    ok = rec["exitstatus"] == 5 &&
         call_result_ok?(rec["stdout_json"], expected_result) &&
         rec.dig("stderr_json", "error", "code") == "tool_is_error"
    [ok, ok ? nil : "expected client tool_is_error with in-band isError result (exit=#{rec['exitstatus']})"]
  end)

run_op.call("error unknown tool", ["--method", "tools/call", "--tool-name", "missing_tool",
                                   "--tool-args-json", "{}"],
  lambda do |rec|
    ok = rec["exitstatus"] == 5 &&
         rec["stdout"].strip.empty? &&
         rec.dig("stderr_json", "error", "code") == "tool_not_found"
    [ok, ok ? nil : "expected client tool_not_found error (exit=#{rec['exitstatus']})"]
  end)

ok = checks.values.all?
summary = {
  "leg" => opts[:leg],
  "status" => ok ? "PASS" : "FAIL",
  "inspector_version" => pin["version"],
  "inspector_package" => pin["package"],
  "registry_integrity" => pin["registry_integrity"],
  "registry_shasum" => pin["registry_shasum"],
  "install_action" => action,
  "prefix" => prefix,
  "target_command" => target,
  "negotiated_protocol_version" => init_record.dig("stdout_json", "result", "protocolVersion"),
  "server_version_expected" => server_version,
  "checks" => checks,
  "operations" => operations
}
FileUtils.mkdir_p(File.dirname(opts[:out]))
File.write(opts[:out], JSON.pretty_generate(summary) + "\n")
puts "inspector-client (#{opts[:leg]}): #{summary['status']}"
exit(ok ? 0 : 1)
