#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-E clean-runtime, dependency/ABI and embedded-provenance gate (issue
# #64). Consumes ONE extracted candidate (binary + tarball + identity
# supplied by tools/clean_runtime_gate.sh, normally from dist_verify.sh
# --check so the run is bound to the immutable candidate artifact) and
# writes a ruby-mcp-gate-report/1 gate report plus details JSON.
#
# Checks (each recorded with the candidate identity binding):
#   clean-runtime-env            isolated binary-only launch, exact clean
#                                env (PATH empty dir, throwaway HOME/TMPDIR),
#                                cwd outside checkout, authored recovery
#                                session: pure stdout, error recovery, clean
#                                exit
#   clean-runtime-real-client    pinned ruby-sdk client drives the isolated
#                                binary through the relay; protocol-error
#                                recovery, pure raw stdout, clean exit
#   native-dependency-abi        inspect_package.sh: architecture, loader,
#                                deployment floor, shared-library allowlist
#   embedded-component-inventory embedded_inventory.rb: exact pin, build
#                                ingredients, linked runtime/package objects,
#                                license/notice status + release blockers
#   clean-runtime-negative-controls  fabricated controls for unexpected
#                                dependency, wrong target, missing executable,
#                                invalid package, developer-path reliance,
#                                hanging subprocess, stdout contamination
#
# Statuses: PASS / FAIL / NOT RUN / TIMEOUT. --require makes any non-PASS
# (including NOT RUN) exit nonzero. Unknown/unresolved embedded licensing
# remains an explicit release blocker in the inventory, never a silent pass.

require "fileutils"
require "json"
require "rbconfig"
require "tmpdir"
require_relative "clean_runtime_lib"
require_relative "dist_candidate_check"

def fail_usage(msg)
  warn "clean-runtime-gate: FAIL - #{msg}"
  exit 2
end

opts = {}
flags = []
argv = ARGV.dup
while !argv.empty?
  arg = argv.shift
  case arg
  when "--require"
    flags << arg
  when "--binary", "--tarball", "--work-dir", "--out-dir", "--report",
       "--deadline", "--tarball-sha256", "--binary-sha256",
       "--source-tree-sha256", "--source-git-commit", "--version",
       "--platform-system", "--platform-machine", "--pins", "--repo-root",
       "--source-root", "--spinel-src", "--spinel-prefix", "--sdk-lib",
       "--candidate-manifest"
    value = argv.shift
    fail_usage("#{arg} requires a value") if value.nil?
    opts[arg] = value
  else
    fail_usage("unknown argument #{arg}")
  end
end
%w[--binary --tarball --work-dir --out-dir --report --deadline
   --tarball-sha256 --binary-sha256 --source-tree-sha256
   --source-git-commit --version --platform-system --platform-machine
   --pins --repo-root --source-root --spinel-src --spinel-prefix].each do |k|
  fail_usage("missing #{k}") unless opts.key?(k)
end
require_mode = flags.include?("--require")

binary = File.expand_path(opts["--binary"])
tarball = File.expand_path(opts["--tarball"])
work_dir = File.expand_path(opts["--work-dir"])
out_dir = File.expand_path(opts["--out-dir"])
report_path = File.expand_path(opts["--report"])
repo_root = File.expand_path(opts["--repo-root"])
source_root = File.expand_path(opts["--source-root"])
pins_path = File.expand_path(opts["--pins"])
spinel_src = File.expand_path(opts["--spinel-src"])
spinel_prefix = File.expand_path(opts["--spinel-prefix"])
sdk_lib = opts["--sdk-lib"].to_s.empty? ? File.join(ENV["HOME"].to_s, ".local/src/ruby-sdk/lib") : File.expand_path(opts["--sdk-lib"])
candidate_manifest = opts["--candidate-manifest"].to_s.empty? ? nil : File.expand_path(opts["--candidate-manifest"])

deadline = begin
  Integer(opts["--deadline"], 10)
rescue ArgumentError
  fail_usage("--deadline must be an integer number of seconds")
end
fail_usage("--deadline must be within 1..3600") unless deadline.between?(1, 3600)

FileUtils.mkdir_p(work_dir)
FileUtils.mkdir_p(out_dir)

# Stale evidence must never survive a failed or rejected gate run.
[
  report_path,
  File.join(out_dir, "clean-runtime-details.json"),
  File.join(out_dir, "clean-runtime-client.json"),
  File.join(out_dir, "clean-runtime-inspect.log"),
  File.join(out_dir, "clean-runtime-negative-controls.log"),
  File.join(out_dir, "embedded-inventory.json")
].each { |path| File.delete(path) if File.file?(path) }

tarball_sha = opts["--tarball-sha256"]
binary_sha = opts["--binary-sha256"]
source_tree_sha = opts["--source-tree-sha256"]
artifact_commit = opts["--source-git-commit"]
version = opts["--version"]
system_name = opts["--platform-system"]
machine = opts["--platform-machine"]

fail_usage("binary absent: #{binary}") unless File.file?(binary)
fail_usage("tarball absent: #{tarball}") unless File.file?(tarball)
fail_usage("candidate source root absent: #{source_root}") unless File.directory?(source_root)
actual_bin_sha = CleanRuntime.sha256_file(binary)
fail_usage("binary SHA256 #{actual_bin_sha} != supplied #{binary_sha}") unless actual_bin_sha == binary_sha
actual_tar_sha = CleanRuntime.sha256_file(tarball)
fail_usage("tarball SHA256 #{actual_tar_sha} != supplied #{tarball_sha}") unless actual_tar_sha == tarball_sha
unless artifact_commit.to_s.match?(/\A[0-9a-f]{40}\z/) &&
       binary_sha.match?(/\A[0-9a-f]{64}\z/) &&
       tarball_sha.match?(/\A[0-9a-f]{64}\z/) &&
       source_tree_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("candidate identity arguments are malformed")
end

pins = DistCandidate.expected_pins(pins_path)
current_commit = begin
  out, _err, st = Open3.capture3("git", "-C", repo_root, "rev-parse", "HEAD")
  st.success? ? out.strip : artifact_commit
rescue StandardError
  artifact_commit
end
current_commit = artifact_commit unless current_commit.to_s.match?(/\A[0-9a-f]{40}\z/)

def display_path(path, repo_root, work_dir)
  s = path.to_s
  s = s.sub(/\A#{Regexp.escape(work_dir)}(?=\/|\z)/, "<work>")
  s = s.sub(/\A#{Regexp.escape(repo_root)}(?=\/|\z)/, "<repo>")
  s = s.sub(/\A#{Regexp.escape(ENV['HOME'].to_s)}(?=\/|\z)/, "~") unless ENV["HOME"].to_s.empty?
  s
end

def classify_result(result, deadline)
  if CleanRuntime.timed_out?(result)
    "TIMEOUT"
  elsif result.status&.success?
    "PASS"
  else
    "FAIL"
  end
end

# Isolated binary-only directory (no lib/, examples/ or sibling files).
isolated_dir = File.join(work_dir, "isolated-bin")
isolated_binary = CleanRuntime.isolate_binary(binary, isolated_dir)
fail_usage("isolated copy SHA256 mismatch") unless CleanRuntime.sha256_file(isolated_binary) == binary_sha

empty_path = File.join(work_dir, "empty-path")
home = File.join(work_dir, "home")
tmpdir = File.join(work_dir, "tmp")
run_dir = File.join(work_dir, "run")
[empty_path, home, tmpdir, run_dir].each { |d| FileUtils.mkdir_p(d) }
if run_dir == repo_root || run_dir.start_with?(repo_root + "/")
  fail_usage("work dir is inside the checkout; clean runtime must run outside it")
end

checks = []
details = {
  "schema" => "ruby-mcp-clean-runtime-details/1",
  "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
  "platform" => { "system" => system_name, "machine" => machine },
  "artifact" => {
    "tarball_sha256" => tarball_sha,
    "binary_sha256" => binary_sha,
    "source_tree_sha256" => source_tree_sha,
    "artifact_source_git_commit" => artifact_commit
  },
  "checks" => {}
}

record = lambda do |name, status, detail|
  binding = status == "NOT RUN" ? {
    "verified_tarball_sha256" => nil,
    "verified_binary_sha256" => nil,
    "verified_source_tree_sha256" => nil,
    "verified_source_git_commit" => nil
  } : {
    "verified_tarball_sha256" => tarball_sha,
    "verified_binary_sha256" => binary_sha,
    "verified_source_tree_sha256" => source_tree_sha,
    "verified_source_git_commit" => artifact_commit
  }
  checks << { "name" => name, "status" => status }.merge(binding)
  details["checks"][name] = (detail || {}).merge("status" => status)
  puts "clean-runtime-gate: #{name}: #{status}#{detail && detail['reason'] ? " (#{detail['reason']})" : ''}"
end

# 1. clean-runtime-env (direct isolated binary-only session).
env_result = CleanRuntime.run_recovery_check(
  binary: isolated_binary, work_dir: work_dir, deadline: deadline,
  home: home, tmpdir: tmpdir, empty_path: empty_path, run_dir: run_dir
)
env_status = env_result["status"] == "PASS" ? "PASS" : "FAIL"
record.call("clean-runtime-env", env_status, env_result)

# 2. clean-runtime-real-client (pinned ruby-sdk observer).
client_json_path = File.join(out_dir, "clean-runtime-client.json")
client_stdout = File.join(work_dir, "client.stdout")
client_stderr = File.join(work_dir, "client.stderr")
if !File.file?(File.join(sdk_lib, "mcp.rb"))
  record.call("clean-runtime-real-client", "NOT RUN",
              { "reason" => "pinned ruby-sdk checkout absent at #{display_path(sdk_lib, repo_root, work_dir)}" })
else
  cmd = [
    RbConfig.ruby, "-I", sdk_lib,
    File.join(repo_root, "tools/clean_runtime_client.rb"),
    "--binary", isolated_binary,
    "--relay", File.join(repo_root, "tools/clean_runtime_relay.rb"),
    "--work-dir", work_dir,
    "--run-dir", run_dir,
    "--empty-path", empty_path,
    "--home", home,
    "--tmpdir", tmpdir,
    "--version", version,
    "--out", client_json_path
  ]
  client_result = CleanRuntime.run_bounded(
    {}, cmd, chdir: repo_root, deadline: deadline,
    stdout_path: client_stdout, stderr_path: client_stderr,
    inherit_env: true
  )
  client_status = classify_result(client_result, deadline)
  summary = File.file?(client_json_path) ? (JSON.parse(File.read(client_json_path)) rescue nil) : nil
  if client_status == "PASS"
    required_ok = summary.is_a?(Hash) && summary["status"] == "PASS" &&
                  summary["binary_sha256"] == binary_sha
    client_status = "FAIL" unless required_ok
  end
  detail = {
    "reason" => client_status == "PASS" ? nil : display_path(client_stderr, repo_root, work_dir),
    "sdk_version" => summary && summary["sdk_version"],
    "sdk_commit" => summary && summary["sdk_commit"],
    "pinned_sdk_commit" => summary && summary["pinned_sdk_commit"],
    "target_exit_status" => summary && summary["target_exit_status"],
    "stdout_lines" => summary && summary["stdout_lines"],
    "stderr_bytes" => summary && summary["stderr_bytes"],
    "checks" => summary && summary["checks"],
    "summary_file" => "clean-runtime-client.json"
  }
  record.call("clean-runtime-real-client", client_status, detail)
end

# 3. native-dependency-abi (inspect_package.sh: architecture, loader,
# deployment floor, dependency allowlist).
inspect_out = File.join(work_dir, "inspect.stdout")
inspect_err = File.join(work_dir, "inspect.stderr")
inspect_result = CleanRuntime.run_bounded(
  {}, ["bash", File.join(repo_root, "tools/inspect_package.sh"), tarball],
  chdir: repo_root, deadline: deadline,
  stdout_path: inspect_out, stderr_path: inspect_err,
  inherit_env: true
)
inspect_status = classify_result(inspect_result, deadline)
inspect_text = File.binread(inspect_out)
inspect_stderr_text = File.binread(inspect_err)
File.write(File.join(out_dir, "clean-runtime-inspect.log"), inspect_text + inspect_stderr_text)
facts = {}
if inspect_status == "PASS"
  required_patterns = {
    "whitelist" => /^whitelist: ok$/,
    "host_abi" => /^host ABI gate .*: PASS$/,
    "dependency_gate" => /^dependency gate \((otool|ldd|objdump)\): PASS/
  }
  missing = required_patterns.reject { |_k, re| inspect_text.match?(re) }.keys
  if facts["system"] = system_name
    if system_name == "Darwin"
      m = inspect_text[/^deployment: (.+)$/, 1]
      facts["deployment"] = m
      missing << "deployment" if m.nil?
    elsif system_name == "Linux"
      m = inspect_text[/^interpreter: (.+)$/, 1]
      facts["interpreter"] = m
      missing << "interpreter" if m.nil?
      g = inspect_text[/^glibc_symbol_version_max: (.+)$/, 1]
      facts["glibc_symbol_version_max"] = g
      missing << "glibc_symbol_version_max" if g.nil?
    end
  end
  unless missing.empty?
    inspect_status = "FAIL"
    facts["missing_inspection_facts"] = missing
  end
end
facts["reason"] = inspect_status == "PASS" ? nil : inspect_stderr_text.lines.first.to_s.strip
facts["log"] = "clean-runtime-inspect.log"
record.call("native-dependency-abi", inspect_status, facts)

# 4. embedded-component-inventory (exact pin + build/link + license/notice
# status; unresolved obligations stay explicit release blockers).
inventory_out = File.join(out_dir, "embedded-inventory.json")
inventory_stdout = File.join(work_dir, "inventory.stdout")
inventory_stderr = File.join(work_dir, "inventory.stderr")
compiler_present = File.executable?(File.join(spinel_prefix, "bin", "spinel")) &&
                   File.directory?(spinel_src)
if !compiler_present
  record.call("embedded-component-inventory", "NOT RUN",
              { "reason" => "pinned Spinel source/prefix absent" })
else
  inv_cmd = [
    RbConfig.ruby, File.join(repo_root, "tools/embedded_inventory.rb"),
    "--binary", binary,
    "--spinel-src", spinel_src,
    "--spinel-prefix", spinel_prefix,
    "--pins", pins_path,
    "--repo-root", repo_root,
    "--source-root", source_root,
    "--out", inventory_out
  ]
  inv_result = CleanRuntime.run_bounded(
    {}, inv_cmd, chdir: repo_root, deadline: deadline,
    stdout_path: inventory_stdout, stderr_path: inventory_stderr,
    inherit_env: true
  )
  inv_status = classify_result(inv_result, deadline)
  inv_doc = File.file?(inventory_out) ? (JSON.parse(File.read(inventory_out)) rescue nil) : nil
  if inv_status == "PASS"
    inv_ok = inv_doc.is_a?(Hash) && inv_doc.dig("binary", "sha256") == binary_sha &&
             inv_doc["schema"] == "ruby-mcp-embedded-inventory/1" &&
             inv_doc["status"] == "PASS" &&
             inv_doc["release_blockers"] == []
    inv_status = "FAIL" unless inv_ok
  end
  detail = {
    "reason" => inv_status == "PASS" ? nil :
      (inv_doc && inv_doc["status"] == "BLOCKERS_RECORDED" ?
        "release blockers recorded: #{Array(inv_doc["release_blockers"]).size}" :
        File.binread(inventory_stderr).lines.first.to_s.strip),
    "inventory_status" => inv_doc && inv_doc["status"],
    "runtime_objects" => inv_doc && CleanRuntime.runtime_object_count(inv_doc),
    "generated_c_sources" => inv_doc && inv_doc["generated_c_sources"]&.size,
    "release_blockers" => inv_doc && inv_doc["release_blockers"],
    "inventory_file" => "embedded-inventory.json"
  }
  record.call("embedded-component-inventory", inv_status, detail)
end

# 5. clean-runtime-negative-controls (fabricated controls; bound to this
# candidate run).
neg_stdout = File.join(work_dir, "negative.stdout")
neg_stderr = File.join(work_dir, "negative.stderr")
neg_result = CleanRuntime.run_bounded(
  { "RUBY" => RbConfig.ruby },
  [RbConfig.ruby, File.join(repo_root, "test/cruby_only/clean_runtime_test.rb")],
  chdir: repo_root, deadline: deadline,
  stdout_path: neg_stdout, stderr_path: neg_stderr,
  inherit_env: true
)
neg_status = classify_result(neg_result, deadline)
neg_log = File.binread(neg_stdout) + File.binread(neg_stderr)
File.write(File.join(out_dir, "clean-runtime-negative-controls.log"), neg_log)
record.call("clean-runtime-negative-controls", neg_status, {
  "reason" => neg_status == "PASS" ? nil : neg_log.lines.last.to_s.strip,
  "log" => "clean-runtime-negative-controls.log"
})

# Gate report (ruby-mcp-gate-report/1, kind gate) — joins with
# dist_evidence.rb against the candidate manifest/inventory.
report = {
  "schema" => "ruby-mcp-gate-report/1",
  "kind" => "gate",
  "gate" => "clean-runtime-provenance",
  "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
  "artifact" => {
    "tarball_sha256" => tarball_sha,
    "binary_sha256" => binary_sha
  },
  "artifact_source_tree_sha256" => source_tree_sha,
  "artifact_source_git_commit" => artifact_commit,
  "source_git_commit" => current_commit,
  "version" => version,
  "platform" => { "system" => system_name, "machine" => machine },
  "pins" => pins,
  "required" => require_mode,
  "checks" => checks
}
FileUtils.mkdir_p(File.dirname(report_path))
tmp_report = "#{report_path}.tmp"
File.write(tmp_report, JSON.pretty_generate(report) + "\n")
File.rename(tmp_report, report_path)
File.write(File.join(out_dir, "clean-runtime-details.json"),
           JSON.pretty_generate(details) + "\n")

has_fail = checks.any? { |c| %w[FAIL TIMEOUT].include?(c["status"]) }
has_not_run = checks.any? { |c| c["status"] == "NOT RUN" }
if has_fail || (require_mode && has_not_run)
  overall = "FAIL"
  code = 1
elsif has_not_run
  overall = "NOT RUN"
  code = 125
else
  overall = "PASS"
  code = 0
end
puts "clean-runtime-gate: #{overall} (gate report: #{display_path(report_path, repo_root, work_dir)})"
exit(code)
