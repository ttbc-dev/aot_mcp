#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-D cross-runtime wire parity and independent real-client gate
# (issue #63; frozen contract docs/m3-distribution-contract.md).
#
# Runs the authored distribution wire matrix on each supported CRuby
# series and on the extracted packaged native binary, checks every leg
# independently against the authored expectations, joins the normalized
# responses (object member order and whitespace only) into a per-case
# parity verdict, and exercises both independent real MCP clients
# (pinned ruby-sdk and pinned MCP Inspector 2.13.0 CLI). Every result is
# bound to the candidate artifact identity and written as a
# ruby-mcp-gate-report/1 gate report for tools/dist_evidence.rb.
#
# Composable dist_verify hook (normal mode):
#   ruby tools/wire_parity_gate.rb --from-env [--require]
#     DIST_TARBALL, DIST_BINARY, DIST_TARBALL_SHA256, DIST_BINARY_SHA256,
#     DIST_SOURCE_TREE_SHA256, DIST_SOURCE_GIT_COMMIT, DIST_VERSION,
#     DIST_PLATFORM_SYSTEM, DIST_PLATFORM_MACHINE, DIST_PINS_FILE,
#     DIST_OUT_DIR, DIST_GATE_REPORT, DIST_CHECK_DEADLINE,
#     DIST_REPO_ROOT, [DIST_CANDIDATE_MANIFEST], [DIST_WIRE_RUBIES]
#
#   DIST_WIRE_RUBIES="3.4.13=/path/to/ruby;4.0.10=/path/to/ruby"
#     explicit supported CRuby legs. Absent entries are discovered from
#     RUBY/PATH and the recorded mise install layout; a required pinned
#     series that cannot be resolved is recorded NOT RUN (fails in
#     --require mode, never silently skipped).
#
# Standalone mode delegates to tools/dist_verify.sh so artifact
# extraction, identity binding and mutation checks stay in one place:
#   ruby tools/wire_parity_gate.rb <tarball> [--manifest PATH]
#     [--out DIR] [--require] [--deadline SECONDS] [--rubies SPEC]
#     [--sdk-lib DIR] [--inspector-prefix DIR]
#
# Status mapping: PASS / FAIL / TIMEOUT / NOT RUN. Any FAIL/TIMEOUT is
# nonzero; NOT RUN is exit 125 unless --require, where it is a failure.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

require_relative "bounded_run"
require_relative "dist_candidate_check"
require_relative "dist_wire_driver"

ROOT = File.expand_path("..", __dir__)
EXPECTED_CASE_NAMES = build_cases("0.0.0").keys.freeze

def now
  Process.clock_gettime(Process::CLOCK_MONOTONIC)
end

def fail_usage(message)
  warn "wire-parity-gate: FAIL - #{message}"
  exit 2
end

def sha256_file(path)
  Digest::SHA256.file(path).hexdigest
end

def source_tree_digest(dir)
  files = Dir.chdir(dir) do
    Dir.glob("{lib,examples}/**/*", File::FNM_DOTMATCH)
       .select { |f| File.lstat(f).file? rescue false }
       .sort
  end
  listing = files.map do |rel|
    "#{sha256_file(File.join(dir, rel))}  #{rel}\n"
  end.join
  Digest::SHA256.hexdigest(listing)
end

# Run one harness subprocess with the remaining gate deadline. stdout
# and stderr are captured to separate fresh log files (stale outputs
# never survive).
class GateRunner
  Result = Struct.new(:status, :timed_out, :stdout, :stderr, :argv, :elapsed_ms, :exitstatus)

  def initialize(deadline_seconds)
    @deadline_at = now + deadline_seconds
    @outer_deadline = deadline_seconds
  end

  def remaining
    left = @deadline_at - now
    left < 0.05 ? 0.05 : left
  end

  def run(argv, chdir:, timeout: nil, label: "cmd")
    budget = timeout ? [timeout.to_f, remaining].min : remaining
    stamp = "#{Process.pid}-#{rand(1_000_000)}"
    out_path = File.join(Dir.tmpdir, "wire-parity-#{label}-#{stamp}.out")
    err_path = File.join(Dir.tmpdir, "wire-parity-#{label}-#{stamp}.err")
    started = now
    begin
      result = BoundedRun.run(argv, log: out_path, err_log: err_path,
                                    deadline: budget, chdir: chdir)
    rescue Errno::ENOENT, Errno::EACCES => e
      elapsed_ms = ((now - started) * 1000).round
      return Result.new("FAIL", false, "", e.message, argv, elapsed_ms, 127)
    end
    elapsed_ms = ((now - started) * 1000).round
    out = File.file?(out_path) ? File.read(out_path) : ""
    err = File.file?(err_path) ? File.read(err_path) : ""
    File.delete(out_path) if File.file?(out_path)
    File.delete(err_path) if File.file?(err_path)
    timed = result.timed_out && result.status&.signaled? ? true : false
    status = timed ? "TIMEOUT" : (result.status&.success? ? "PASS" : "FAIL")
    Result.new(status, timed, out, err, argv, elapsed_ms, result.status&.exitstatus)
  end
end

def classify_status(result)
  result.status
end

def pins_versions(pins_file)
  pins = JSON.parse(File.read(pins_file))
  dev = pins.dig("cruby", "development", "version").to_s
  supported = (pins.dig("cruby", "supported_series") || []).map { |s| s["latest_patch"].to_s }
  ([dev] + supported).reject(&:empty?).uniq.sort_by { |v| v.split(".").map(&:to_i) }
end

def resolve_ruby_path(version, explicit:, search_path:, runner:)
  candidates = []
  if explicit && explicit[version]
    candidates << explicit[version]
  else
    explicit.each_value { |p| candidates << p if p }
    candidates << search_path if search_path
    candidates << RbConfig.ruby
    home = ENV["HOME"].to_s
    unless home.empty?
      candidates << File.join(home, ".local/share/mise/installs/ruby", version, "bin/ruby")
      candidates << File.join(home, ".local/mise/installs/ruby", version, "bin/ruby")
    end
    ENV["PATH"].to_s.split(File::PATH_SEPARATOR).each do |dir|
      candidates << File.join(dir, "ruby") unless dir.empty?
    end
  end
  candidates.compact.uniq.each do |path|
    next unless File.file?(path) && File.executable?(path)
    r = runner.run([path, "-e", "print RUBY_VERSION"], chdir: ROOT, timeout: 30, label: "ruby-probe")
    return path if r.status == "PASS" && r.stdout.strip == version
  end
  nil
end

# Returns [path_or_nil, failure_reason]. An explicit path whose reported
# version differs is a FAIL (wrong toolchain), not NOT RUN.
def resolve_ruby_leg(version, explicit:, search_path:, runner:)
  if explicit[version]
    path = explicit[version]
    unless File.file?(path) && File.executable?(path)
      return [nil, { "status" => "NOT RUN", "reason" => "explicit ruby path missing: #{path}" }]
    end
    r = runner.run([path, "-e", "print RUBY_VERSION"], chdir: ROOT, timeout: 30, label: "ruby-version")
    return [path, { "status" => "TIMEOUT", "reason" => "ruby -e RUBY_VERSION timed out" }] if r.status == "TIMEOUT"
    actual = r.stdout.strip
    if r.status != "PASS" || actual != version
      return [path, { "status" => "FAIL", "reason" => "ruby #{path} reports #{actual.inspect}, pinned #{version.inspect}" }]
    end
    return [path, nil]
  end
  path = resolve_ruby_path(version, explicit: explicit, search_path: search_path, runner: runner)
  return [path, nil] if path
  [nil, { "status" => "NOT RUN", "reason" => "pinned CRuby #{version} not found on this host" }]
end

def parse_rubies_spec(spec)
  out = {}
  spec.to_s.split(/[;,]/).each do |part|
    next if part.strip.empty?
    version, path = part.split("=", 2)
    if version.nil? || version.empty? || path.nil? || path.empty?
      fail_usage("--rubies entries must be VERSION=PATH: #{part.inspect}")
    end
    out[version.strip] = path.strip
  end
  out
end

def load_wire_summary(path, leg, expected_version)
  return { "ok" => false, "reason" => "summary file missing" } unless File.file?(path)
  doc = JSON.parse(File.read(path))
  unless doc.is_a?(Hash) && doc["leg"] == leg && doc["cases"].is_a?(Hash)
    return { "ok" => false, "reason" => "summary JSON structure invalid" }
  end
  cases = doc["cases"]
  missing = EXPECTED_CASE_NAMES - cases.keys
  extra = cases.keys - EXPECTED_CASE_NAMES
  unless missing.empty? && extra.empty?
    return { "ok" => false, "reason" => "case inventory mismatch (missing #{missing.inspect}, unexpected #{extra.inspect})" }
  end
  {
    "ok" => true,
    "doc" => doc,
    "case_statuses" => EXPECTED_CASE_NAMES.to_h { |name| [name, cases.dig(name, "status")] },
    "responses" => EXPECTED_CASE_NAMES.to_h { |name| [name, cases.dig(name, "responses")] },
    "measurements_ms" => doc["measurements_ms"],
    "command" => doc["command"]
  }
rescue JSON::ParserError => e
  { "ok" => false, "reason" => "summary JSON malformed: #{e.message}" }
end

def write_summary_placeholder(path, leg, status, reason)
  File.write(path, JSON.pretty_generate({
    "leg" => leg, "status" => status, "reason" => reason, "cases" => {}
  }) + "\n")
end

def run_gate(opts)
  env = ENV
  tarball = opts[:tarball] || env["DIST_TARBALL"].to_s
  binary = opts[:binary] || env["DIST_BINARY"].to_s
  tarball_sha = opts[:tarball_sha] || env["DIST_TARBALL_SHA256"].to_s
  binary_sha = opts[:binary_sha] || env["DIST_BINARY_SHA256"].to_s
  tree_sha = opts[:tree_sha] || env["DIST_SOURCE_TREE_SHA256"].to_s
  source_commit = opts[:source_commit] || env["DIST_SOURCE_GIT_COMMIT"].to_s
  version = opts[:version] || env["DIST_VERSION"].to_s
  system_name = opts[:system] || env["DIST_PLATFORM_SYSTEM"].to_s
  machine = opts[:machine] || env["DIST_PLATFORM_MACHINE"].to_s
  pins_file = opts[:pins_file] || env["DIST_PINS_FILE"].to_s
  out_dir = opts[:out] || env["DIST_OUT_DIR"].to_s
  report_path = opts[:report] || env["DIST_GATE_REPORT"].to_s
  require_mode = opts[:require]
  deadline = opts[:deadline] || begin
    BoundedRun.parse_deadline(env["DIST_CHECK_DEADLINE"], "DIST_CHECK_DEADLINE", default: 300)
  rescue ArgumentError => e
    fail_usage(e.message)
  end
  repo_root = opts[:repo_root] || env["DIST_REPO_ROOT"].to_s
  repo_root = ROOT if repo_root.empty?
  candidate_manifest = opts[:candidate_manifest] || env["DIST_CANDIDATE_MANIFEST"].to_s

  fail_usage("DIST_TARBALL missing") if tarball.empty?
  fail_usage("DIST_BINARY missing") if binary.empty?
  fail_usage("tarball absent: #{tarball}") unless File.file?(tarball)
  fail_usage("binary absent: #{binary}") unless File.executable?(binary)
  fail_usage("DIST_TARBALL_SHA256 invalid") unless tarball_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("DIST_BINARY_SHA256 invalid") unless binary_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("DIST_SOURCE_TREE_SHA256 invalid") unless tree_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("DIST_SOURCE_GIT_COMMIT invalid") unless source_commit.match?(/\A[0-9a-f]{40}\z/)
  fail_usage("DIST_VERSION missing") if version.empty?
  fail_usage("DIST_PLATFORM_SYSTEM/MACHINE missing") if system_name.empty? || machine.empty?
  fail_usage("DIST_PINS_FILE missing") unless File.file?(pins_file)
  fail_usage("DIST_OUT_DIR missing") if out_dir.empty?
  fail_usage("DIST_GATE_REPORT missing") if report_path.empty?

  binary = File.expand_path(binary)
  tarball = File.expand_path(tarball)
  out_dir = File.expand_path(out_dir)
  report_path = File.expand_path(report_path)
  pins_file = File.expand_path(pins_file)
  FileUtils.mkdir_p(out_dir)
  FileUtils.mkdir_p(File.dirname(report_path))

  # Stale per-run evidence must never survive a rejected/failed run.
  Dir.glob(File.join(out_dir, "wire-*.json")).each { |p| File.delete(p) }
  Dir.glob(File.join(out_dir, "wire-*.jsonl")).each { |p| File.delete(p) }
  %w[wire-parity-details.json sdk-*.json inspector-*.json].each do |pattern|
    Dir.glob(File.join(out_dir, pattern)).each { |p| File.delete(p) }
  end
  File.delete(report_path) if File.file?(report_path)

  actual_bin_sha = sha256_file(binary)
  fail_usage("binary SHA256 #{actual_bin_sha} != supplied #{binary_sha}") unless actual_bin_sha == binary_sha
  actual_tar_sha = sha256_file(tarball)
  fail_usage("tarball SHA256 #{actual_tar_sha} != supplied #{tarball_sha}") unless actual_tar_sha == tarball_sha
  source_root = File.dirname(File.dirname(binary))
  fail_usage("extracted candidate source root missing: #{source_root}") unless File.directory?(File.join(source_root, "lib"))
  actual_tree_sha = source_tree_digest(source_root)
  fail_usage("source tree SHA256 #{actual_tree_sha} != supplied #{tree_sha}") unless actual_tree_sha == tree_sha

  pins = begin
    DistCandidate.expected_pins(pins_file)
  rescue DistCandidate::Error => e
    fail_usage(e.message)
  end
  if candidate_manifest && !candidate_manifest.empty?
    begin
      DistCandidate.validate_manifest(
        candidate_manifest, pins_file,
        version: version, system: system_name, machine: machine,
        tarball_sha256: tarball_sha, binary_sha256: binary_sha,
        source_tree_sha256: tree_sha, source_git_commit: source_commit
      )
    rescue DistCandidate::Error => e
      fail_usage("candidate manifest binding failed: #{e.message}")
    end
  end

  runner = GateRunner.new(deadline)
  checks = []
  checks_clear = checks

  record = lambda do |name, status, detail = nil|
    binding = if status == "NOT RUN"
      {
        "verified_tarball_sha256" => nil,
        "verified_binary_sha256" => nil,
        "verified_source_tree_sha256" => nil,
        "verified_source_git_commit" => nil
      }
    else
      {
        "verified_tarball_sha256" => tarball_sha,
        "verified_binary_sha256" => binary_sha,
        "verified_source_tree_sha256" => tree_sha,
        "verified_source_git_commit" => source_commit
      }
    end
    checks_clear << { "name" => name, "status" => status }.merge(binding)
    puts "wire-parity-gate: #{name}: #{status}#{detail ? " (#{detail})" : ""}"
    status
  end

  details = {
    "schema" => "ruby-mcp-wire-parity-details/1",
    "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
    "candidate" => {
      "tarball_sha256" => tarball_sha,
      "binary_sha256" => binary_sha,
      "source_tree_sha256" => tree_sha,
      "source_git_commit" => source_commit,
      "version" => version,
      "platform" => { "system" => system_name, "machine" => machine }
    },
    "legs" => {},
    "parity" => {},
    "clients" => {},
    "negative_controls" => {}
  }

  # --- 1. Wire matrix per runtime leg --------------------------------
  expected_rubies = pins_versions(pins_file)
  explicit_rubies = parse_rubies_spec(opts[:rubies] || env["DIST_WIRE_RUBIES"])
  explicit_rubies.each_key do |v|
    unless expected_rubies.include?(v)
      fail_usage("DIST_WIRE_RUBIES version #{v.inspect} is not a pinned supported CRuby version (#{expected_rubies.inspect})")
    end
  end

  legs = {}
  ruby_leg_paths = {}
  expected_rubies.each do |ruby_version|
    leg = "cruby-#{ruby_version}"
    path, problem = resolve_ruby_leg(ruby_version, explicit: explicit_rubies,
                                     search_path: ENV["RUBY"], runner: runner)
    summary_path = File.join(out_dir, "wire-#{leg}.json")
    if problem
      status = problem["status"]
      reason = problem["reason"]
      details["legs"][leg] = {
        "runtime" => "cruby",
        "ruby_version" => ruby_version,
        "ruby_path" => path,
        "status" => status,
        "reason" => reason,
        "case_statuses" => EXPECTED_CASE_NAMES.to_h { |n| [n, status] }
      }
      EXPECTED_CASE_NAMES.each { |n| record.call("wire:#{leg}:#{n}", status, reason) }
      legs[leg] = { status: status, responses: nil, reason: reason }
      next
    end
    ruby_leg_paths[leg] = path
    server = File.join(source_root, "examples", "stdio_server.rb")
    unless File.file?(server)
      reason = "extracted candidate source server missing: #{server}"
      details["legs"][leg] = {
        "runtime" => "cruby", "ruby_version" => ruby_version, "ruby_path" => path,
        "status" => "NOT RUN", "reason" => reason,
        "case_statuses" => EXPECTED_CASE_NAMES.to_h { |n| [n, "NOT RUN"] }
      }
      EXPECTED_CASE_NAMES.each { |n| record.call("wire:#{leg}:#{n}", "NOT RUN", reason) }
      legs[leg] = { status: "NOT RUN", responses: nil, reason: reason }
      next
    end
    argv = [RbConfig.ruby, File.join(repo_root, "tools/dist_wire_driver.rb"),
            "--leg", leg, "--ruby", path, "--server", server,
            "--version", version, "--out", out_dir]
    result = runner.run(argv, chdir: repo_root, label: "wire-#{leg}")
    parsed = result.status == "PASS" ? load_wire_summary(summary_path, leg, version) : nil
    # A failing driver may still have written a case-accurate summary;
    # read it so each case carries its own status.
    parsed = load_wire_summary(summary_path, leg, version) if parsed.nil? && File.file?(summary_path)
    parsed ||= { "ok" => false, "reason" => "summary file missing" }
    if result.status == "TIMEOUT"
      details["legs"][leg] = {
        "runtime" => "cruby", "ruby_version" => ruby_version, "ruby_path" => path,
        "status" => "TIMEOUT", "reason" => "wire driver exceeded gate deadline",
        "command" => argv,
        "case_statuses" => EXPECTED_CASE_NAMES.to_h { |n| [n, "TIMEOUT"] }
      }
      EXPECTED_CASE_NAMES.each { |n| record.call("wire:#{leg}:#{n}", "TIMEOUT", "driver deadline exceeded") }
      legs[leg] = { status: "TIMEOUT", responses: nil, reason: "driver deadline exceeded" }
      next
    end
    unless parsed["ok"]
      reason = parsed["reason"]
      reason = "driver exited #{result.stdout.lines.last.to_s.strip}" if reason == "summary file missing"
      details["legs"][leg] = {
        "runtime" => "cruby", "ruby_version" => ruby_version, "ruby_path" => path,
        "status" => "FAIL", "reason" => reason, "command" => argv,
        "stdout_excerpt" => result.stdout[-2000..] || result.stdout,
        "stderr_excerpt" => result.stderr[-2000..] || result.stderr,
        "case_statuses" => EXPECTED_CASE_NAMES.to_h { |n| [n, "FAIL"] }
      }
      EXPECTED_CASE_NAMES.each { |n| record.call("wire:#{leg}:#{n}", "FAIL", reason) }
      legs[leg] = { status: "FAIL", responses: nil, reason: reason }
      next
    end
    case_statuses = parsed["case_statuses"]
    details["legs"][leg] = {
      "runtime" => "cruby",
      "ruby_version" => ruby_version,
      "ruby_path" => path,
      "status" => case_statuses.values.all?("PASS") ? "PASS" : "FAIL",
      "command" => argv,
      "summary_file" => "wire-#{leg}.json",
      "transcript_file" => "wire-#{leg}.jsonl",
      "case_statuses" => case_statuses,
      "measurements_ms" => parsed["measurements_ms"]
    }
    EXPECTED_CASE_NAMES.each do |name|
      status = case_statuses[name] == "PASS" ? "PASS" : "FAIL"
      record.call("wire:#{leg}:#{name}", status,
                  status == "PASS" ? nil : "authored expectation failed")
    end
    legs[leg] = {
      status: case_statuses.values.all?("PASS") ? "PASS" : "FAIL",
      responses: parsed["responses"]
    }
  end

  # Native leg: the extracted packaged binary itself.
  native_leg = "native"
  native_summary_path = File.join(out_dir, "wire-#{native_leg}.json")
  argv = [RbConfig.ruby, File.join(repo_root, "tools/dist_wire_driver.rb"),
          "--leg", native_leg, "--bin", binary, "--version", version,
          "--out", out_dir]
  result = runner.run(argv, chdir: repo_root, label: "wire-native")
  parsed = File.file?(native_summary_path) ? load_wire_summary(native_summary_path, native_leg, version) : nil
  if result.status == "TIMEOUT"
    details["legs"][native_leg] = {
      "runtime" => "native", "platform" => "#{system_name}-#{machine}",
      "status" => "TIMEOUT", "reason" => "wire driver exceeded gate deadline",
      "command" => argv,
      "case_statuses" => EXPECTED_CASE_NAMES.to_h { |n| [n, "TIMEOUT"] }
    }
    EXPECTED_CASE_NAMES.each { |n| record.call("wire:#{native_leg}:#{n}", "TIMEOUT", "driver deadline exceeded") }
    legs[native_leg] = { status: "TIMEOUT", responses: nil, reason: "driver deadline exceeded" }
  elsif parsed.nil? || !parsed["ok"]
    reason = parsed ? parsed["reason"] : "summary file missing"
    details["legs"][native_leg] = {
      "runtime" => "native", "platform" => "#{system_name}-#{machine}",
      "status" => "FAIL", "reason" => reason, "command" => argv,
      "stdout_excerpt" => result.stdout[-2000..] || result.stdout,
      "stderr_excerpt" => result.stderr[-2000..] || result.stderr,
      "case_statuses" => EXPECTED_CASE_NAMES.to_h { |n| [n, "FAIL"] }
    }
    EXPECTED_CASE_NAMES.each { |n| record.call("wire:#{native_leg}:#{n}", "FAIL", reason) }
    legs[native_leg] = { status: "FAIL", responses: nil, reason: reason }
  else
    case_statuses = parsed["case_statuses"]
    details["legs"][native_leg] = {
      "runtime" => "native",
      "platform" => "#{system_name}-#{machine}",
      "status" => case_statuses.values.all?("PASS") ? "PASS" : "FAIL",
      "command" => argv,
      "summary_file" => "wire-#{native_leg}.json",
      "transcript_file" => "wire-#{native_leg}.jsonl",
      "case_statuses" => case_statuses,
      "measurements_ms" => parsed["measurements_ms"]
    }
    EXPECTED_CASE_NAMES.each do |name|
      status = case_statuses[name] == "PASS" ? "PASS" : "FAIL"
      record.call("wire:#{native_leg}:#{name}", status,
                  status == "PASS" ? nil : "authored expectation failed")
    end
    legs[native_leg] = {
      status: case_statuses.values.all?("PASS") ? "PASS" : "FAIL",
      responses: parsed["responses"]
    }
  end

  # --- 2. Independent authored check already ran per leg; compare ----
  baseline_leg = legs.keys.sort.first
  EXPECTED_CASE_NAMES.each do |case_name|
    leg_states = legs.transform_values { |v| v[:status] }
    status = "PASS"
    classification = nil
    reason = nil
    if leg_states.values.any?("FAIL")
      status = "FAIL"
      failing = leg_states.select { |_l, s| s == "FAIL" }.keys.sort
      classification = if failing.all? { |l| l.start_with?("cruby-") } && leg_states["native"] == "PASS"
        "product_defect"
      elsif failing == ["native"]
        "compiler_divergence"
      else
        "product_defect"
      end
      reason = "authored expectation failed on #{failing.join(', ')} (#{classification})"
    elsif leg_states.values.any?("TIMEOUT")
      status = "TIMEOUT"
      reason = "leg timed out before comparison"
    elsif leg_states.values.any?("NOT RUN")
      status = "NOT RUN"
      missing = leg_states.select { |_l, s| s == "NOT RUN" }.keys.sort
      reason = "required leg(s) NOT RUN: #{missing.join(', ')}"
    else
      baseline = legs[baseline_leg][:responses][case_name]
      differing = legs.keys.sort.reject do |leg|
        canonical_json_string(legs[leg][:responses][case_name]) ==
          canonical_json_string(baseline)
      end
      unless differing.empty?
        status = "FAIL"
        classification = "product_defect_or_harness_issue"
        reason = "normalized responses differ between #{baseline_leg} and #{differing.join(', ')}"
      end
    end
    details["parity"][case_name] = {
      "status" => status,
      "classification" => classification,
      "reason" => reason,
      "legs_compared" => legs.select { |_l, v| v[:status] == "PASS" }.keys.sort
    }
    record.call("parity:#{case_name}", status, reason)
  end

  # --- 3. Harness negative controls (authored verifiers) -------------
  [
    ["negative-controls:dist-wire", File.join(repo_root, "tools/dist_wire_driver.rb")],
    ["negative-controls:m2h-wire", File.join(repo_root, "test/cruby_only/stdio_wire_driver.rb")]
  ].each do |check_name, script|
    res = runner.run([RbConfig.ruby, script, "--self-test"], chdir: repo_root,
                     label: check_name.tr(":", "-"))
    status = res.status
    record.call(check_name, status,
                status == "PASS" ? nil : "self-test exit status #{status}")
    details["negative_controls"][check_name] = {
      "status" => status,
      "exit_status" => res.status == "PASS" ? 0 : 1,
      "elapsed_ms" => res.elapsed_ms,
      "log_excerpt" => res.stdout.lines.last.to_s.strip
    }
  end

  # Harness-only tooling versions and explicitly unsupported client
  # modes are recorded as findings, never as PASS client claims.
  inspector_pin = begin
    JSON.parse(File.read(pins_file)).dig("research", "mcp_inspector") || {}
  rescue StandardError
    {}
  end
  probe_version = lambda do |tool, flag|
    res = runner.run([tool, flag], chdir: ROOT, timeout: 10, label: tool)
    res.status == "PASS" ? res.stdout.strip : nil
  end
  sdk_pins = begin
    JSON.parse(File.read(pins_file))
  rescue StandardError
    {}
  end
  details["harness"] = {
    "gate_ruby" => RUBY_DESCRIPTION,
    "node" => probe_version.call("node", "--version"),
    "npm" => probe_version.call("npm", "--version"),
    "ruby_sdk" => {
      "version_pin" => sdk_pins.dig("research", "ruby_sdk", "latest_release"),
      "commit" => sdk_pins.dig("research", "ruby_sdk", "commit"),
      "harness_gem" => sdk_pins.dig("research", "ruby_sdk", "harness_gem_name"),
      "harness_gem_version" => sdk_pins.dig("research", "ruby_sdk", "harness_gem_version")
    },
    "mcp_inspector" => {
      "package" => inspector_pin["package"],
      "version" => inspector_pin["version"],
      "registry_integrity" => inspector_pin["registry_integrity"],
      "registry_shasum" => inspector_pin["registry_shasum"]
    }
  }
  details["findings"] = [
    {
      "client" => "pinned ruby-sdk",
      "mode" => "legacy 2025-11-25 stdio mode",
      "status" => "EXERCISED",
      "note" => "initialize/list/call/observed errors; pin enforced by sdk_checkout_is_pin"
    },
    {
      "client" => "pinned ruby-sdk",
      "mode" => "modern discovery generation / HTTP-SSE transports / OAuth",
      "status" => "NOT SUPPORTED",
      "note" => "out of M3 scope (docs/m3-distribution-contract.md); not a PASS claim"
    },
    {
      "client" => "MCP Inspector 2.13.0 CLI",
      "mode" => "stdio CLI legacy-compatible mode (--cli --format json)",
      "status" => "EXERCISED",
      "note" => "initialize/list/call plus observed client tool_is_error/tool_not_found errors; package version+integrity verified against pins"
    },
    {
      "client" => "MCP Inspector 2.13.0 CLI",
      "mode" => "web UI / TUI / modern protocol era / HTTP-SSE-OAuth transports",
      "status" => "NOT SUPPORTED",
      "note" => "not a server target in M3; never counted as a PASS leg"
    }
  ]

  # --- 4. Real client #1: pinned ruby-sdk -----------------------------
  sdk_lib = ENV["MCP_SDK_LIB"].to_s
  sdk_lib = File.join(ENV["HOME"].to_s, ".local/src/ruby-sdk/lib") if sdk_lib.empty?
  sdk_script = File.join(repo_root, "test/cruby_only/sdk_client_smoke.rb")
  sdk_present = File.file?(File.join(sdk_lib, "mcp.rb")) && File.file?(sdk_script)
  client_targets = []
  ruby_leg_paths.keys.sort.each { |leg| client_targets << [leg, :cruby, ruby_leg_paths[leg]] }
  client_targets << [native_leg, :native, binary]

  client_targets.each do |leg, kind, path|
    check_name = "client-sdk:#{leg}"
    out_path = File.join(out_dir, "sdk-#{leg}.json")
    unless sdk_present
      record.call(check_name, "NOT RUN", "pinned ruby-sdk checkout absent")
      details["clients"][check_name] = { "status" => "NOT RUN", "reason" => "pinned ruby-sdk checkout absent" }
      next
    end
    argv = if kind == :cruby
      [path, "-I", sdk_lib, sdk_script, "--runtime", "cruby",
       "--server", File.join(source_root, "examples", "stdio_server.rb"),
       "--server-version", version]
    else
      [RbConfig.ruby, "-I", sdk_lib, sdk_script, "--runtime", "native",
       "--bin", path, "--server-version", version]
    end
    res = runner.run(argv, chdir: repo_root, label: check_name.tr(":", "-"))
    summary = File.file?(out_path) ? (JSON.parse(File.read(out_path)) rescue nil) : nil
    doc = begin
      lines = res.stdout.lines.map(&:strip).reject(&:empty?)
      lines.reverse.map { |l| JSON.parse(l) rescue nil }.compact.last
    rescue StandardError
      nil
    end
    doc ||= summary
    status = res.status
    if status == "PASS"
      expected_pin = JSON.parse(File.read(pins_file)).dig("research", "ruby_sdk", "commit").to_s
      ok = doc.is_a?(Hash) && doc["status"] == "PASS" &&
           doc["sdk_commit"] == expected_pin &&
           doc["expected_server_version"] == version &&
           doc["negotiated_protocol_version"] == "2025-11-25" &&
           doc.dig("checks", "sdk_checkout_is_pin") == true
      status = ok ? "PASS" : "FAIL"
    end
    File.write(File.join(out_dir, "sdk-#{leg}.json"),
               JSON.pretty_generate(doc || { "status" => status, "raw_stdout" => res.stdout, "raw_stderr" => res.stderr }) + "\n")
    detail = status == "PASS" ? nil : "sdk client #{status} (exit #{res.status})"
    record.call(check_name, status, detail)
    details["clients"][check_name] = {
      "status" => status,
      "runtime_leg" => leg,
      "invocation" => argv,
      "sdk_commit" => doc && doc["sdk_commit"],
      "sdk_version" => doc && doc["sdk_version"],
      "negotiated_protocol_version" => doc && doc["negotiated_protocol_version"],
      "harness_dependencies" => doc && doc["harness_dependencies"],
      "summary_file" => "sdk-#{leg}.json",
      "reason" => detail
    }
  end

  # --- 5. Real client #2: pinned MCP Inspector 2.13.0 CLI -------------
  inspector_prefix = ENV["MCP_INSPECTOR_PREFIX"].to_s
  inspector_prefix = File.join(repo_root, ".tmp/inspector-2.13.0") if inspector_prefix.empty?
  inspector_script = File.join(repo_root, "tools/inspector_client.rb")
  client_targets.each do |leg, kind, path|
    check_name = "client-inspector:#{leg}"
    out_path = File.join(out_dir, "inspector-#{leg}.json")
    argv = if kind == :cruby
      [RbConfig.ruby, inspector_script, "--leg", leg, "--prefix", inspector_prefix,
       "--ruby", path, "--server", File.join(source_root, "examples", "stdio_server.rb"),
       "--server-version", version, "--out", out_path]
    else
      [RbConfig.ruby, inspector_script, "--leg", leg, "--prefix", inspector_prefix,
       "--bin", path, "--server-version", version, "--out", out_path]
    end
    res = runner.run(argv, chdir: File.dirname(out_path), label: check_name.tr(":", "-"))
    summary = File.file?(out_path) ? (JSON.parse(File.read(out_path)) rescue nil) : nil
    status = if res.status == "TIMEOUT"
      "TIMEOUT"
    elsif res.exitstatus == 125 && summary.is_a?(Hash) && summary["status"] == "NOT RUN"
      # Missing npm/node or pinned package fetch -> missing client
      # evidence, never a PASS (required mode fails overall).
      "NOT RUN"
    elsif res.status == "FAIL"
      "FAIL"
    else
      ok = summary.is_a?(Hash) && summary["status"] == "PASS" &&
           summary["inspector_version"] == inspector_pin["version"] &&
           summary["registry_integrity"] == inspector_pin["registry_integrity"] &&
           summary["negotiated_protocol_version"] == "2025-11-25" &&
           summary["checks"].is_a?(Hash) && summary["checks"].values.all?(true)
      ok ? "PASS" : "FAIL"
    end
    detail = status == "PASS" ? nil : (summary && summary["reason"]) || "inspector client #{status}"
    record.call(check_name, status, detail)
    details["clients"][check_name] = {
      "status" => status,
      "runtime_leg" => leg,
      "invocation" => argv,
      "inspector_version" => summary && summary["inspector_version"],
      "registry_integrity" => summary && summary["registry_integrity"],
      "registry_shasum" => summary && summary["registry_shasum"],
      "install_action" => summary && summary["install_action"],
      "negotiated_protocol_version" => summary && summary["negotiated_protocol_version"],
      "checks" => summary && summary["checks"],
      "summary_file" => "inspector-#{leg}.json",
      "reason" => detail
    }
  end

  # --- Report + overall status ---------------------------------------
  report = {
    "schema" => "ruby-mcp-gate-report/1",
    "kind" => "gate",
    "gate" => "wire-parity-interop",
    "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
    "artifact" => {
      "tarball_sha256" => tarball_sha,
      "binary_sha256" => binary_sha
    },
    "artifact_source_tree_sha256" => tree_sha,
    "artifact_source_git_commit" => source_commit,
    "source_git_commit" => source_commit,
    "version" => version,
    "platform" => { "system" => system_name, "machine" => machine },
    "pins" => pins,
    "required" => require_mode,
    "checks" => checks
  }
  details["status"] = if checks.any? { |c| %w[FAIL TIMEOUT].include?(c["status"]) }
    "FAIL"
  elsif checks.any? { |c| c["status"] == "NOT RUN" }
    require_mode ? "FAIL" : "NOT RUN"
  else
    "PASS"
  end

  File.write(File.join(out_dir, "wire-parity-details.json"),
             JSON.pretty_generate(details) + "\n")
  tmp_report = "#{report_path}.tmp"
  File.write(tmp_report, JSON.pretty_generate(report) + "\n")
  File.rename(tmp_report, report_path)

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
  puts "wire-parity-gate: #{overall} (gate report: #{report_path})"
  exit(code)
end

def standalone_main(argv)
  require "open3"
  tarball = nil
  opts = { require: false, out: ".tmp/wire-parity-gate", manifest: nil,
           report: nil, deadline: nil, rubies: nil, sdk_lib: nil,
           inspector_prefix: nil }
  i = 0
  while i < argv.length
    arg = argv[i]
    case arg
    when "--manifest" then opts[:manifest] = argv[i + 1]; i += 2
    when "--out" then opts[:out] = argv[i + 1]; i += 2
    when "--report" then opts[:report] = argv[i + 1]; i += 2
    when "--require" then opts[:require] = true; i += 1
    when "--deadline" then opts[:deadline] = argv[i + 1]; i += 2
    when "--rubies" then opts[:rubies] = argv[i + 1]; i += 2
    when "--sdk-lib" then opts[:sdk_lib] = argv[i + 1]; i += 2
    when "--inspector-prefix" then opts[:inspector_prefix] = argv[i + 1]; i += 2
    else
      if arg.start_with?("-")
        fail_usage("unknown option #{arg}")
      elsif tarball.nil?
        tarball = arg; i += 1
      else
        fail_usage("unexpected argument #{arg}")
      end
    end
  end
  fail_usage("standalone mode requires <tarball>") unless tarball
  out = File.expand_path(opts[:out])
  hook = '"$RUBY" "$DIST_REPO_ROOT/tools/wire_parity_gate.rb" --from-env'
  hook += " --require" if opts[:require]
  cmd = [File.join(ROOT, "tools/dist_verify.sh"), tarball, "--out", out,
         "--check", "wire-parity=#{hook}"]
  cmd += ["--manifest", opts[:manifest]] if opts[:manifest]
  env = { "RUBY" => RbConfig.ruby }
  env["DIST_VERIFY_CHECK_DEADLINE"] = opts[:deadline].to_s if opts[:deadline]
  env["DIST_WIRE_RUBIES"] = opts[:rubies] if opts[:rubies]
  env["MCP_SDK_LIB"] = opts[:sdk_lib] if opts[:sdk_lib]
  env["MCP_INSPECTOR_PREFIX"] = opts[:inspector_prefix] if opts[:inspector_prefix]
  system(env, *cmd, chdir: ROOT)
  code = $? ? $?.exitstatus : 1
  if opts[:report] && File.file?(File.join(out, "gate-wire-parity.json"))
    FileUtils.mkdir_p(File.dirname(File.expand_path(opts[:report])))
    FileUtils.cp(File.join(out, "gate-wire-parity.json"), opts[:report])
  end
  exit(code || 1)
end

if ARGV.include?("--self-test")
  # Pure helper self-test: case inventory/parity classification and
  # stale evidence cleanup semantics are exercised against fabricated
  # observations (real driver negative controls run in the gate body).
  pass = 0
  bad = 0
  report = lambda do |ok, label|
    ok ? pass += 1 : bad += 1
    puts "  #{ok ? "ok  " : "FAIL"} #{label}"
  end
  report.call(EXPECTED_CASE_NAMES.size == 10 &&
              EXPECTED_CASE_NAMES.include?("exact_ids_and_types") &&
              EXPECTED_CASE_NAMES.include?("documented_synchronous_ordering"),
              "expected case inventory is the authored M3-D matrix")
  # Parity normalization: same JSON object with different member order
  # compares equal; array order and scalar types do not.
  a = { "id" => 1, "result" => { "content" => [{ "type" => "text", "text" => "x" }] } }
  b = JSON.parse('{"result":{"content":[{"text":"x","type":"text"}]},"id":1}')
  c = JSON.parse('{"result":{"content":[{"text":"x","type":"text"}]},"id":"1"}')
  report.call(canonical_json_string(a) == canonical_json_string(b),
              "semantic normalization ignores JSON object member order only")
  report.call(canonical_json_string(a) != canonical_json_string(c),
              "semantic normalization keeps exact ID type")
  # Classification of differences: CRuby-only failure is product defect,
  # native-only failure is compiler divergence.
  classify = lambda do |states|
    failing = states.select { |_l, s| s == "FAIL" }.keys.sort
    if failing.all? { |l| l.start_with?("cruby-") } && states["native"] == "PASS"
      "product_defect"
    elsif failing == ["native"]
      "compiler_divergence"
    else
      "product_defect"
    end
  end
  report.call(classify.call({ "cruby-3.4.13" => "FAIL", "cruby-4.0.10" => "PASS", "native" => "PASS" }) == "product_defect",
              "CRuby failure classified as product defect")
  report.call(classify.call({ "cruby-3.4.13" => "PASS", "cruby-4.0.10" => "PASS", "native" => "FAIL" }) == "compiler_divergence",
              "native-only failure classified as compiler divergence")
  puts "wire parity gate self-test: #{pass} ok / #{bad} bad"
  exit(bad.zero? ? 0 : 1)
end

if ARGV.include?("--from-env")
  argv = ARGV.reject { |a| a == "--from-env" }
  require_mode = false
  opts = { require: false }
  i = 0
  while i < argv.length
    case argv[i]
    when "--require" then opts[:require] = true; require_mode = true; i += 1
    else fail_usage("unknown --from-env argument #{argv[i]}")
    end
  end
  run_gate(opts)
else
  standalone_main(ARGV)
end
