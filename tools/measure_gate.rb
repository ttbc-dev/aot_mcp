#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-F product measurement gate (issue #65; frozen contract
# docs/m3-distribution-contract.md). Runs the adapted tools/measure.py
# against the EXACT extracted candidate supplied by dist_verify.sh
# (--check hook) or a standalone tarball, validates that every required
# reading/workload is present and semantically validated, runs the
# measurement negative-control suite, and writes a
# ruby-mcp-gate-report/1 gate report bound to the candidate identity.
#
# Composable dist_verify hook (normal mode):
#   ruby tools/measure_gate.rb --from-env [--require] [--samples N]
#     [--warmup N] [--bulk-calls N] [--python PATH] [--deadline SECONDS]
#     DIST_TARBALL, DIST_BINARY, DIST_TARBALL_SHA256, DIST_BINARY_SHA256,
#     DIST_SOURCE_TREE_SHA256, DIST_SOURCE_GIT_COMMIT, DIST_VERSION,
#     DIST_PLATFORM_SYSTEM, DIST_PLATFORM_MACHINE, DIST_PINS_FILE,
#     DIST_OUT_DIR, DIST_GATE_REPORT, DIST_CHECK_DEADLINE,
#     DIST_REPO_ROOT, [DIST_CANDIDATE_MANIFEST]
#
# Standalone mode delegates to tools/dist_verify.sh so artifact
# extraction, identity binding and mutation checks stay in one place:
#   ruby tools/measure_gate.rb <tarball> [--manifest PATH] [--out DIR]
#     [--require] [--samples N] [--warmup N] [--bulk-calls N]
#     [--python PATH] [--deadline SECONDS] [--report PATH]
#
# Statuses: PASS / FAIL / TIMEOUT / NOT RUN. Missing python3 is NOT RUN
# (fails in --require mode, never silently skipped). The report is an
# observation record, not a performance budget or runtime-overhead claim.

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "bounded_run"
require_relative "dist_candidate_check"

ROOT = File.expand_path("..", __dir__)

EXPECTED_WORKLOADS = {
  "cold-start-eof" => { "metric" => "wall_ms", "responses" => 0, "interactive" => false },
  "cold-start-initialize" => { "metric" => "initialize_ms", "responses" => 1, "interactive" => true },
  "idle-ping" => { "metric" => "ping_ms", "responses" => 2, "interactive" => true },
  "reference-call-echo" => { "metric" => "call_ms", "responses" => 2, "interactive" => true },
  "representative-session" => { "metric" => "wall_ms", "responses" => 5, "interactive" => false },
  "initialize-list-one-call" => { "metric" => "wall_ms", "responses" => 3, "interactive" => false },
  "repeated-calls" => { "metric" => "wall_ms", "responses" => :bulk_plus_one, "interactive" => false }
}.freeze

MIN_SAMPLES = 30

def fail_usage(message)
  warn "measure-gate: FAIL - #{message}"
  exit 2
end

def sha256_file(path)
  require "digest"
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

def numeric?(value)
  value.is_a?(Numeric) && !value.is_a?(TrueClass) && !value.is_a?(FalseClass) &&
    value.to_f.finite?
end

def summary_ordered?(summary)
  return false unless summary.is_a?(Hash)
  %w[min median p95 max mean].all? { |k| numeric?(summary[k]) } &&
    summary["min"] <= summary["median"] &&
    summary["median"] <= summary["p95"] &&
    summary["p95"] <= summary["max"]
end

def validate_measurement_report(doc, expected)
  errors = []
  add = ->(msg) { errors << msg }
  return ["report is not a JSON object"] unless doc.is_a?(Hash)

  add.call("schema != ruby-mcp-measurement-report/1") unless doc["schema"] == "ruby-mcp-measurement-report/1"
  add.call("profile != product") unless doc["profile"] == "product"
  add.call("status != PASS") unless doc["status"] == "PASS"
  add.call("version mismatch") unless doc["version"] == expected[:version]

  platform = doc["platform"]
  if !platform.is_a?(Hash)
    add.call("platform missing")
  else
    add.call("platform.system mismatch") unless platform["system"] == expected[:system]
    add.call("platform.machine mismatch") unless platform["machine"] == expected[:machine]
  end

  clock = doc["clock"]
  if !clock.is_a?(Hash)
    add.call("clock metadata missing")
  else
    add.call("clock monotonic missing") unless clock["monotonic"].is_a?(String) && !clock["monotonic"].empty?
    add.call("clock unit != milliseconds") unless clock["unit"] == "milliseconds"
    add.call("clock deadline invalid") unless numeric?(clock["deadline_seconds"]) && clock["deadline_seconds"] > 0
  end

  sampling = doc["sampling"]
  if !sampling.is_a?(Hash)
    add.call("sampling metadata missing")
  else
    add.call("sampling measured_samples_per_workload mismatch") unless sampling["measured_samples_per_workload"] == expected[:samples]
    add.call("sampling warmup mismatch") unless sampling["warmup_samples_per_workload"] == expected[:warmup]
    %w[cold_definition warmup_definition dispersion_method os_page_cache].each do |k|
      add.call("sampling.#{k} missing") unless sampling[k].is_a?(String) && !sampling[k].empty?
    end
    add.call("sampling warmup not recorded separately") unless sampling["warmup_recorded_separately"] == true
  end

  toolchain = doc["toolchain"]
  if toolchain.is_a?(Hash) && expected[:pins]
    report_pins = toolchain["pins"]
    if !report_pins.is_a?(Hash)
      add.call("toolchain pins missing")
    else
      expected[:pins].each do |key, want|
        add.call("toolchain pins #{key} mismatch") unless report_pins[key] == want
      end
    end
  elsif expected[:pins]
    add.call("toolchain metadata missing")
  end

  artifact = doc["artifact"]
  if !artifact.is_a?(Hash)
    add.call("artifact metadata missing")
  else
    tarball = artifact["tarball"]
    binary = artifact["binary"]
    session = artifact["session"]
    if !tarball.is_a?(Hash) || !binary.is_a?(Hash) || !session.is_a?(Hash)
      add.call("artifact tarball/binary/session metadata missing")
    else
      add.call("artifact tarball sha mismatch") unless tarball["sha256"] == "sha256:#{expected[:tarball_sha]}"
      add.call("artifact tarball bytes mismatch") unless tarball["bytes"] == expected[:tarball_bytes]
      add.call("artifact binary sha mismatch") unless binary["sha256"] == "sha256:#{expected[:binary_sha]}"
      add.call("artifact binary bytes mismatch") unless binary["bytes"] == expected[:binary_bytes]
      add.call("artifact session sha mismatch") unless session["sha256"] == "sha256:#{expected[:session_sha]}"
      add.call("artifact session bytes mismatch") unless session["bytes"] == expected[:session_bytes]
      add.call("artifact binary_sha256_matches_tarball false") unless artifact["binary_sha256_matches_tarball"] == true
      add.call("artifact session_sha256_matches_tarball false") unless artifact["session_sha256_matches_tarball"] == true
      install_bytes = artifact["extracted_install_bytes"]
      if !install_bytes.is_a?(Integer) || install_bytes <= 0
        add.call("artifact extracted_install_bytes missing/invalid")
      elsif install_bytes < expected[:binary_bytes]
        add.call("artifact extracted_install_bytes < binary_bytes")
      end
    end
  end

  sizes = doc["sizes"]
  if !sizes.is_a?(Hash)
    add.call("sizes missing")
  else
    add.call("sizes unit != bytes") unless sizes["unit"] == "bytes"
    add.call("sizes bytes_definition missing") unless sizes["bytes_definition"].is_a?(String) && !sizes["bytes_definition"].empty?
    add.call("sizes tarball_archive_bytes mismatch") unless sizes["tarball_archive_bytes"] == expected[:tarball_bytes]
    add.call("sizes binary_bytes mismatch") unless sizes["binary_bytes"] == expected[:binary_bytes]
    install = sizes["extracted_install_bytes"]
    if !install.is_a?(Integer) || install <= 0
      add.call("sizes extracted_install_bytes missing/invalid")
    elsif artifact.is_a?(Hash) && artifact["extracted_install_bytes"] != install
      add.call("sizes extracted_install_bytes != artifact reading")
    end
  end

  expected_rss_unit = expected[:system] == "Darwin" ? "bytes" : "kilobytes"
  expected_rss_scale = expected[:system] == "Darwin" ? 1 : 1024
  add.call("rss_unit mismatch") unless doc["rss_unit"] == expected_rss_unit
  add.call("rss_scale_to_bytes mismatch") unless doc["rss_scale_to_bytes"] == expected_rss_scale
  add.call("rss_unit_definition missing") unless doc["rss_unit_definition"].is_a?(String) && !doc["rss_unit_definition"].empty?
  add.call("rss_kib_definition missing") unless doc["rss_kib_definition"].is_a?(String) && !doc["rss_kib_definition"].empty?
  add.call("samples_per_workload mismatch") unless doc["samples_per_workload"] == expected[:samples]
  add.call("warmup_samples_per_workload mismatch") unless doc["warmup_samples_per_workload"] == expected[:warmup]

  workloads = doc["workloads"]
  if !workloads.is_a?(Hash)
    add.call("workloads missing")
  else
    missing = EXPECTED_WORKLOADS.keys - workloads.keys
    extra = workloads.keys - EXPECTED_WORKLOADS.keys
    add.call("workloads missing: #{missing.join(', ')}") unless missing.empty?
    add.call("workloads unexpected: #{extra.join(', ')}") unless extra.empty?
    EXPECTED_WORKLOADS.each do |name, spec|
      w = workloads[name]
      next if w.nil?
      where = "workload #{name}"
      add.call("#{where}: not an object") and next unless w.is_a?(Hash)
      add.call("#{where}: status != PASS") unless w["status"] == "PASS"
      add.call("#{where}: metric mismatch") unless w["metric"] == spec["metric"]
      add.call("#{where}: interactive flag mismatch") unless w["interactive"] == spec["interactive"]
      expected_responses = spec["responses"] == :bulk_plus_one ? expected[:bulk_calls] + 1 : spec["responses"]
      if name == "repeated-calls"
        add.call("#{where}: calls mismatch") unless w["calls"] == expected[:bulk_calls]
        add.call("#{where}: stdin_bytes missing") unless w["stdin_bytes"].is_a?(Integer) && w["stdin_bytes"] > 0
        add.call("#{where}: stdin_sha256 missing") unless w["stdin_sha256"].to_s.match?(/\Asha256:[0-9a-f]{64}\z/)
      end
      validation = w["validation"]
      if !validation.is_a?(Hash)
        add.call("#{where}: validation missing")
      else
        add.call("#{where}: validation.ok != true") unless validation["ok"] == true
        add.call("#{where}: validation oracle mismatch") unless validation["oracle"] == "product-semantic-v1"
        add.call("#{where}: expected_responses mismatch") unless validation["expected_responses"] == expected_responses
        add.call("#{where}: all_samples_validated != true") unless validation["all_samples_validated"] == true
      end
      warmups = w["warmup_samples"]
      samples = w["samples"]
      check_samples = lambda do |list, singular, label, expected_count|
        unless list.is_a?(Array)
          add.call("#{where}: #{label} missing")
          next
        end
        add.call("#{where}: #{label} count mismatch") unless list.length == expected_count
        list.each_with_index do |sample, i|
          sw = "#{where} #{singular} #{i + 1}"
          add.call("#{sw}: not an object") and next unless sample.is_a?(Hash)
          add.call("#{sw}: exit != 0") unless sample["exit"] == 0
          add.call("#{sw}: timed_out != false") unless sample["timed_out"] == false
          add.call("#{sw}: stderr_bytes != 0") unless sample["stderr_bytes"] == 0
          sv = sample["validation"]
          if !sv.is_a?(Hash)
            add.call("#{sw}: validation missing")
          else
            add.call("#{sw}: validation.ok != true") unless sv["ok"] == true
            add.call("#{sw}: validation errors present") unless sv["errors"] == []
            add.call("#{sw}: validation expected_responses mismatch") unless sv["expected_responses"] == expected_responses
            add.call("#{sw}: validation observed_responses mismatch") unless sv["observed_responses"] == expected_responses
          end
          add.call("#{sw}: stdout_lines mismatch") unless sample["stdout_lines"] == expected_responses
          %w[wall_ms max_rss_raw rss_bytes].each do |key|
            add.call("#{sw}: missing/invalid #{key}") unless numeric?(sample[key]) && sample[key] >= 0
          end
          add.call("#{sw}: missing/invalid #{spec['metric']}") unless numeric?(sample[spec["metric"]]) && sample[spec["metric"]] >= 0
          raw = sample["max_rss_raw"]
          converted = sample["rss_bytes"]
          if numeric?(raw) && numeric?(converted)
            add.call("#{sw}: peak RSS reading non-positive") unless raw > 0 && converted > 0
            add.call("#{sw}: RSS unit conversion mismatch") unless converted == raw * expected_rss_scale
          end
        end
      end
      check_samples.call(samples, "sample", "samples", expected[:samples])
      check_samples.call(warmups, "warmup sample", "warmup_samples", expected[:warmup])
      if samples.is_a?(Array)
        summary = w["summary"]
        if !summary.is_a?(Hash)
          add.call("#{where}: summary missing")
        else
          add.call("#{where}: summary n mismatch") unless summary["n"] == expected[:samples]
          add.call("#{where}: summary timing_metric mismatch") unless summary["timing_metric"] == spec["metric"]
          add.call("#{where}: summary timing_ms invalid") unless summary_ordered?(summary["timing_ms"])
          add.call("#{where}: summary wall_ms invalid") unless summary_ordered?(summary["wall_ms"])
          add.call("#{where}: summary max_rss_raw invalid") unless summary_ordered?(summary["max_rss_raw"])
          add.call("#{where}: summary max_rss_bytes invalid") unless summary_ordered?(summary["max_rss_bytes"])
          add.call("#{where}: summary max_rss_kib invalid") unless summary_ordered?(summary["max_rss_kib"])
          if summary_ordered?(summary["max_rss_bytes"]) && summary_ordered?(summary["max_rss_kib"])
            %w[min median p95 max mean].each do |key|
              bytes = summary["max_rss_bytes"][key]
              kib = summary["max_rss_kib"][key]
              if numeric?(bytes) && numeric?(kib) && (kib * 1024.0 - bytes).abs > 2.0
                add.call("#{where}: max_rss_kib != max_rss_bytes / 1024 for #{key}")
              end
            end
          end
          add.call("#{where}: summary rss_unit mismatch") unless summary["rss_unit"] == expected_rss_unit
          add.call("#{where}: summary rss_scale mismatch") unless summary["rss_scale_to_bytes"] == expected_rss_scale
          add.call("#{where}: summary exits != [0]") unless summary["exits"] == [0]
          add.call("#{where}: summary all_validated != true") unless summary["all_validated"] == true
        end
      end
    end
  end

  errors
end

def write_gate_report(path, report)
  FileUtils.mkdir_p(File.dirname(path))
  tmp = "#{path}.tmp"
  File.write(tmp, JSON.pretty_generate(report) + "\n")
  File.rename(tmp, path)
end

class GateRunner
  Result = Struct.new(:status, :exitstatus, :stdout, :stderr, :argv, :elapsed_ms, :timed_out)

  def initialize(deadline_seconds)
    @deadline_at = Process.clock_gettime(Process::CLOCK_MONOTONIC) + deadline_seconds
    @outer_deadline = deadline_seconds
  end

  def remaining
    left = @deadline_at - Process.clock_gettime(Process::CLOCK_MONOTONIC)
    left < 0.05 ? 0.05 : left
  end

  def run(argv, chdir:, label:)
    stamp = "#{Process.pid}-#{rand(1_000_000)}"
    out_path = File.join(Dir.tmpdir, "measure-gate-#{label}-#{stamp}.out")
    err_path = File.join(Dir.tmpdir, "measure-gate-#{label}-#{stamp}.err")
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    begin
      result = BoundedRun.run(argv, log: out_path, err_log: err_path,
                                    deadline: remaining, chdir: chdir)
    rescue Errno::ENOENT, Errno::EACCES => e
      elapsed = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
      return Result.new("FAIL", 127, "", e.message, argv, elapsed, false)
    end
    elapsed = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started) * 1000).round
    out = File.file?(out_path) ? File.read(out_path) : ""
    err = File.file?(err_path) ? File.read(err_path) : ""
    File.delete(out_path) if File.file?(out_path)
    File.delete(err_path) if File.file?(err_path)
    timed = result.timed_out && result.status&.signaled? ? true : false
    status = timed ? "TIMEOUT" : (result.status&.success? ? "PASS" : "FAIL")
    Result.new(status, result.status&.exitstatus, out, err, argv, elapsed, timed)
  end
end

def parse_positive_int(raw, name, default:, min: 1, max: 10_000)
  return default if raw.nil?
  unless raw.to_s.match?(/\A\d{1,10}\z/)
    fail_usage("#{name} must be a positive integer: #{raw.inspect}")
  end
  value = raw.to_i
  unless value >= min && value <= max
    fail_usage("#{name} must be within #{min}..#{max}: #{raw.inspect}")
  end
  value
end

def clear_stale_outputs(out_dir, report_path)
  out_dir = out_dir.to_s
  report_path = report_path.to_s
  unless out_dir.empty?
    out_dir_abs = File.expand_path(out_dir)
    [
      File.join(out_dir_abs, "measurement-details.json"),
      File.join(out_dir_abs, "measurement-negative-controls.log"),
      File.join(out_dir_abs, "measurement-run.log"),
      File.join(out_dir_abs, "measurement-run.err"),
      File.join(out_dir_abs, "measurement-raw.json"),
      File.join(out_dir_abs, "bulk-session.jsonl"),
      File.join(out_dir_abs, "one-call-session.jsonl"),
      File.join(out_dir_abs, "gate-measurement.json")
    ].each { |path| File.delete(path) if File.file?(path) }
  end
  unless report_path.empty?
    report_abs = File.expand_path(report_path)
    File.delete(report_abs) if File.file?(report_abs)
  end
end

def run_gate(opts)
  env = ENV
  tarball = opts[:tarball] || env["DIST_TARBALL"].to_s
  binary = opts[:binary] || env["DIST_BINARY"].to_s
  tarball_sha = opts[:tarball_sha] || env["DIST_TARBALL_SHA256"].to_s
  binary_sha = opts[:binary_sha] || env["DIST_BINARY_SHA256"].to_s
  tree_sha = opts[:tree_sha] || env["DIST_SOURCE_TREE_SHA256"].to_s
  artifact_commit = opts[:source_commit] || env["DIST_SOURCE_GIT_COMMIT"].to_s
  version = opts[:version] || env["DIST_VERSION"].to_s
  system_name = opts[:system] || env["DIST_PLATFORM_SYSTEM"].to_s
  machine = opts[:machine] || env["DIST_PLATFORM_MACHINE"].to_s
  pins_file = opts[:pins_file] || env["DIST_PINS_FILE"].to_s
  out_dir = opts[:out] || env["DIST_OUT_DIR"].to_s
  report_path = opts[:report] || env["DIST_GATE_REPORT"].to_s
  # Stale evidence must never survive a failed/rejected run, including a
  # usage/validation rejection before any measurement starts.
  clear_stale_outputs(out_dir, report_path)
  require_mode = opts[:require]
  deadline = if opts[:deadline]
    parse_positive_int(opts[:deadline], "deadline", default: 300, min: 1, max: 3600)
  else
    begin
      BoundedRun.parse_deadline(env["DIST_CHECK_DEADLINE"], "DIST_CHECK_DEADLINE", default: 300)
    rescue ArgumentError => e
      fail_usage(e.message)
    end
  end
  repo_root = opts[:repo_root] || env["DIST_REPO_ROOT"].to_s
  repo_root = ROOT if repo_root.empty?

  fail_usage("DIST_TARBALL missing") if tarball.empty?
  fail_usage("DIST_BINARY missing") if binary.empty?
  fail_usage("tarball absent: #{tarball}") unless File.file?(tarball)
  fail_usage("binary absent: #{binary}") unless File.executable?(binary)
  fail_usage("DIST_TARBALL_SHA256 invalid") unless tarball_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("DIST_BINARY_SHA256 invalid") unless binary_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("DIST_SOURCE_TREE_SHA256 invalid") unless tree_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_usage("DIST_SOURCE_GIT_COMMIT invalid") unless artifact_commit.match?(/\A[0-9a-f]{40}\z/)
  fail_usage("DIST_VERSION missing") if version.empty?
  fail_usage("DIST_PLATFORM_SYSTEM/MACHINE missing") if system_name.empty? || machine.empty?
  fail_usage("DIST_PINS_FILE missing") unless File.file?(pins_file)
  fail_usage("DIST_OUT_DIR missing") if out_dir.empty?
  fail_usage("DIST_GATE_REPORT missing") if report_path.empty?

  samples = opts[:samples] || parse_positive_int(env["MEASURE_SAMPLES"], "MEASURE_SAMPLES", default: MIN_SAMPLES, min: 1, max: 10_000)
  samples = parse_positive_int(samples, "samples", default: MIN_SAMPLES, min: 1, max: 10_000)
  if samples < MIN_SAMPLES
    fail_usage("measurement contract requires >= #{MIN_SAMPLES} samples (got #{samples})")
  end
  warmup = opts[:warmup] || parse_positive_int(env["MEASURE_WARMUP"], "MEASURE_WARMUP", default: 1, min: 0, max: 100)
  warmup = parse_positive_int(warmup, "warmup", default: 1, min: 0, max: 100)
  bulk_calls = opts[:bulk_calls] || parse_positive_int(env["MEASURE_BULK_CALLS"], "MEASURE_BULK_CALLS", default: 200, min: 1, max: 10_000)
  bulk_calls = parse_positive_int(bulk_calls, "bulk-calls", default: 200, min: 1, max: 10_000)
  sample_deadline = opts[:sample_deadline] || parse_positive_int(env["MEASURE_SAMPLE_DEADLINE"], "MEASURE_SAMPLE_DEADLINE", default: 30, min: 1, max: 300)
  python = opts[:python] || env["MEASURE_PYTHON"].to_s
  python = "python3" if python.empty?

  binary = File.expand_path(binary)
  tarball = File.expand_path(tarball)
  out_dir = File.expand_path(out_dir)
  report_path = File.expand_path(report_path)
  pins_file = File.expand_path(pins_file)
  repo_root = File.expand_path(repo_root)
  FileUtils.mkdir_p(out_dir)
  FileUtils.mkdir_p(File.dirname(report_path))

  details_path = File.join(out_dir, "measurement-details.json")
  neg_log = File.join(out_dir, "measurement-negative-controls.log")
  run_log = File.join(out_dir, "measurement-run.log")
  run_err = File.join(out_dir, "measurement-run.err")

  actual_bin_sha = sha256_file(binary)
  fail_usage("binary SHA256 #{actual_bin_sha} != supplied #{binary_sha}") unless actual_bin_sha == binary_sha
  actual_tar_sha = sha256_file(tarball)
  fail_usage("tarball SHA256 #{actual_tar_sha} != supplied #{tarball_sha}") unless actual_tar_sha == tarball_sha
  source_root = File.dirname(File.dirname(binary))
  fail_usage("extracted candidate source root missing: #{source_root}") unless File.directory?(File.join(source_root, "lib"))
  fail_usage("extracted candidate examples/session.jsonl missing") unless File.file?(File.join(source_root, "examples", "session.jsonl"))
  actual_tree_sha = source_tree_digest(source_root)
  fail_usage("source tree SHA256 #{actual_tree_sha} != supplied #{tree_sha}") unless actual_tree_sha == tree_sha
  session_path = File.join(source_root, "examples", "session.jsonl")
  session_sha = sha256_file(session_path)
  session_bytes = File.size(session_path)
  pins = DistCandidate.expected_pins(pins_file)
  current_commit = begin
    out, _err, st = Open3.capture3("git", "-C", repo_root, "rev-parse", "HEAD")
    st.success? && out.strip.match?(/\A[0-9a-f]{40}\z/) ? out.strip : artifact_commit
  rescue StandardError
    artifact_commit
  end

  checks = []
  record = lambda do |name, status, detail|
    binding = status == "NOT RUN" ? {
      "verified_tarball_sha256" => nil,
      "verified_binary_sha256" => nil,
      "verified_source_tree_sha256" => nil,
      "verified_source_git_commit" => nil
    } : {
      "verified_tarball_sha256" => tarball_sha,
      "verified_binary_sha256" => binary_sha,
      "verified_source_tree_sha256" => tree_sha,
      "verified_source_git_commit" => artifact_commit
    }
    checks << { "name" => name, "status" => status }.merge(binding)
    puts "measure-gate: #{name}: #{status}#{detail && detail['reason'] ? " (#{detail['reason']})" : ''}"
  end

  runner = GateRunner.new(deadline)
  python_ok = system(python, "-c", "import sys", out: File::NULL, err: File::NULL)

  if !python_ok
    record.call("measurement-run", "NOT RUN", { "reason" => "#{python} unavailable" })
    record.call("measurement-negative-controls", "NOT RUN", { "reason" => "#{python} unavailable" })
  else
    # 1. Negative controls (fabricated fake servers/packages; no real
    # toolchain needed). Run first so a broken harness is recorded even
    # if the candidate measurement fails.
    neg_res = runner.run(
      ["env", "RUBY=#{RbConfig.ruby}", "MEASURE_PYTHON=#{python}",
       RbConfig.ruby, File.join(repo_root, "test/cruby_only/measurement_test.rb")],
      chdir: repo_root, label: "negative-controls"
    )
    File.write(neg_log, neg_res.stdout + neg_res.stderr)
    neg_status = neg_res.status
    neg_reason = neg_status == "PASS" ? nil : (neg_res.stderr.lines.last || neg_res.stdout.lines.last).to_s.strip
    record.call("measurement-negative-controls", neg_status, {
      "reason" => neg_reason, "log" => "measurement-negative-controls.log"
    })

    # 2. Actual measurement against the exact extracted candidate.
    measure_cmd = [
      python, File.join(repo_root, "tools/measure.py"),
      "--profile", "product",
      "--binary", binary,
      "--session", session_path,
      "--tarball", tarball,
      "--out", details_path,
      "--samples", samples.to_s,
      "--warmup", warmup.to_s,
      "--bulk-calls", bulk_calls.to_s,
      "--deadline", sample_deadline.to_s,
      "--pins", pins_file,
      "--expected-version", version,
      "--expected-binary-sha256", binary_sha,
      "--expected-tarball-sha256", tarball_sha,
      "--expected-session-sha256", session_sha
    ]
    mres = runner.run(measure_cmd, chdir: repo_root, label: "measurement")
    File.write(run_log, mres.stdout)
    File.write(run_err, mres.stderr)
    mstatus = mres.status
    mreason = nil
    if mstatus == "PASS"
      doc = begin
        JSON.parse(File.read(details_path))
      rescue StandardError => e
        mreason = "details JSON unreadable: #{e.class}"
        nil
      end
      if doc.nil?
        mstatus = "FAIL"
      else
        expected = {
          tarball_sha: tarball_sha, tarball_bytes: File.size(tarball),
          binary_sha: binary_sha, binary_bytes: File.size(binary),
          session_sha: session_sha, session_bytes: session_bytes,
          version: version, system: system_name, machine: machine,
          samples: samples, warmup: warmup, bulk_calls: bulk_calls,
          pins: pins
        }
        errs = validate_measurement_report(doc, expected)
        unless errs.empty?
          mstatus = "FAIL"
          mreason = "report validation: #{errs.first(5).join('; ')}"
        end
      end
    else
      mreason = (mres.stderr.lines.first || mres.stderr.lines.last || "measurement #{mstatus}").to_s.strip
    end
    if mstatus == "PASS"
      # Keep only the validated report and deterministic generated input
      # as evidence; the full stdout duplicate and stderr scratch are not
      # needed on success.
      File.delete(run_log) if File.file?(run_log)
      File.delete(run_err) if File.file?(run_err)
    end
    record.call("measurement-run", mstatus, {
      "reason" => mreason,
      "details_file" => mstatus == "PASS" ? "measurement-details.json" : nil
    })
  end

  report = {
    "schema" => "ruby-mcp-gate-report/1",
    "kind" => "gate",
    "gate" => "measurement-observations",
    "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
    "artifact" => {
      "tarball_sha256" => tarball_sha,
      "binary_sha256" => binary_sha
    },
    "artifact_source_tree_sha256" => tree_sha,
    "artifact_source_git_commit" => artifact_commit,
    "source_git_commit" => current_commit,
    "version" => version,
    "platform" => { "system" => system_name, "machine" => machine },
    "pins" => pins,
    "required" => require_mode,
    "checks" => checks
  }
  write_gate_report(report_path, report)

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
  puts "measure-gate: #{overall} (gate report: #{report_path})"
  exit(code)
end

def require_option_value(argv, i, flag)
  value = argv[i + 1]
  if value.nil? || value.empty? || value.start_with?("--")
    fail_usage("#{flag} requires a value")
  end
  value
end

def standalone_cleanup_targets(argv)
  out = ".tmp/measure-gate"
  report = nil
  i = 0
  while i < argv.length
    arg = argv[i]
    value = argv[i + 1]
    usable = value && !value.empty? && !value.start_with?("--")
    if arg == "--out" && usable
      out = value
      i += 2
    elsif arg == "--report" && usable
      report = value
      i += 2
    else
      i += 1
    end
  end
  [out, report]
end

def standalone_main(argv)
  tarball = nil
  opts = { require: false, out: ".tmp/measure-gate", manifest: nil, report: nil,
           deadline: nil, samples: nil, warmup: nil, bulk_calls: nil, python: nil }
  cleanup_out, cleanup_report = standalone_cleanup_targets(argv)
  clear_stale_outputs(cleanup_out, File.join(File.expand_path(cleanup_out), "gate-measurement.json"))
  clear_stale_outputs("", cleanup_report) if cleanup_report
  i = 0
  while i < argv.length
    arg = argv[i]
    case arg
    when "--manifest" then opts[:manifest] = require_option_value(argv, i, arg); i += 2
    when "--out" then opts[:out] = require_option_value(argv, i, arg); i += 2
    when "--report" then opts[:report] = require_option_value(argv, i, arg); i += 2
    when "--require" then opts[:require] = true; i += 1
    when "--deadline" then opts[:deadline] = require_option_value(argv, i, arg); i += 2
    when "--samples" then opts[:samples] = require_option_value(argv, i, arg); i += 2
    when "--warmup" then opts[:warmup] = require_option_value(argv, i, arg); i += 2
    when "--bulk-calls" then opts[:bulk_calls] = require_option_value(argv, i, arg); i += 2
    when "--python" then opts[:python] = require_option_value(argv, i, arg); i += 2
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
  hook = '"$RUBY" "$DIST_REPO_ROOT/tools/measure_gate.rb" --from-env'
  hook += " --require" if opts[:require]
  cmd = [File.join(ROOT, "tools/dist_verify.sh"), tarball, "--out", out,
         "--check", "measurement=#{hook}"]
  cmd += ["--manifest", opts[:manifest]] if opts[:manifest]
  env = { "RUBY" => RbConfig.ruby }
  env["DIST_VERIFY_CHECK_DEADLINE"] = opts[:deadline].to_s if opts[:deadline]
  env["MEASURE_SAMPLES"] = opts[:samples].to_s if opts[:samples]
  env["MEASURE_WARMUP"] = opts[:warmup].to_s if opts[:warmup]
  env["MEASURE_BULK_CALLS"] = opts[:bulk_calls].to_s if opts[:bulk_calls]
  env["MEASURE_PYTHON"] = opts[:python].to_s if opts[:python]
  system(env, *cmd, chdir: ROOT)
  code = $? ? $?.exitstatus : 1
  if opts[:report] && File.file?(File.join(out, "gate-measurement.json"))
    FileUtils.mkdir_p(File.dirname(File.expand_path(opts[:report])))
    FileUtils.cp(File.join(out, "gate-measurement.json"), opts[:report])
  end
  exit(code || 1)
end

def self_test
  pass = 0
  bad = 0
  report = lambda do |ok, label, detail = nil|
    ok ? pass += 1 : bad += 1
    puts "  #{ok ? 'ok  ' : 'FAIL'} #{label}#{ok || detail.nil? || detail.empty? ? '' : " — #{detail}"}"
  end

  samples = 30
  version = "0.0.0"
  system_name = "Darwin"
  rss_unit = "bytes"
  rss_scale = 1
  pins = {
    "spinel_ref" => "master-22e95820",
    "spinel_commit" => "22e9582018369e9156ac36a2ccf599dede7916c3",
    "cruby_development" => "4.0.10",
    "cruby_minimum_series" => "3.4.13",
    "protocol_revision" => "2025-11-25"
  }
  expected = {
    tarball_sha: "a" * 64, tarball_bytes: 1000,
    binary_sha: "b" * 64, binary_bytes: 500,
    session_sha: "c" * 64, session_bytes: 400,
    version: version, system: system_name, machine: "arm64",
    samples: samples, warmup: 1, bulk_calls: 3, pins: pins
  }

  # build a fabricated report for pure validator tests
  def build_valid_report(expected, samples, rss_unit, rss_scale, pins)
    workload_defs = EXPECTED_WORKLOADS
    workloads = {}
    workload_defs.each do |name, spec|
      responses = spec["responses"] == :bulk_plus_one ? expected[:bulk_calls] + 1 : spec["responses"]
      mk_sample = lambda do |idx|
        {
          "wall_ms" => 1.0 + idx * 0.01,
          spec["metric"] => 0.5 + idx * 0.01,
          "exit" => 0, "timed_out" => false,
          "max_rss_raw" => 1000 + idx, "rss_bytes" => (1000 + idx) * rss_scale,
          "stderr_bytes" => 0, "stdout_lines" => responses,
          "validation" => { "ok" => true, "errors" => [],
                            "expected_responses" => responses,
                            "observed_responses" => responses }
        }
      end
      measured = (0...samples).map { |i| mk_sample.call(i) }
      warmups = (0...expected[:warmup]).map { |i| mk_sample.call(i) }
      summary = {
        "n" => samples,
        "timing_metric" => spec["metric"],
        "timing_ms" => { "min" => 0.5, "median" => 0.6, "p95" => 0.7, "max" => 0.8, "mean" => 0.6,
                         "p95_method" => "nearest-rank (ceil(0.95*n)-th sorted value)" },
        "wall_ms" => { "min" => 1.0, "median" => 1.1, "p95" => 1.2, "max" => 1.3, "mean" => 1.1,
                       "p95_method" => "nearest-rank (ceil(0.95*n)-th sorted value)" },
        "max_rss_raw" => { "min" => 1000, "median" => 1010, "p95" => 1020, "max" => 1030, "mean" => 1010,
                           "p95_method" => "nearest-rank (ceil(0.95*n)-th sorted value)" },
        "max_rss_bytes" => { "min" => 1000 * rss_scale, "median" => 1010 * rss_scale,
                             "p95" => 1020 * rss_scale, "max" => 1030 * rss_scale,
                             "mean" => 1010 * rss_scale,
                             "p95_method" => "nearest-rank (ceil(0.95*n)-th sorted value)" },
        "max_rss_kib" => {
          "min" => (1000 * rss_scale / 1024.0).round(3),
          "median" => (1010 * rss_scale / 1024.0).round(3),
          "p95" => (1020 * rss_scale / 1024.0).round(3),
          "max" => (1030 * rss_scale / 1024.0).round(3),
          "mean" => (1010 * rss_scale / 1024.0).round(3),
          "p95_method" => "nearest-rank (ceil(0.95*n)-th sorted value)"
        },
        "rss_unit" => rss_unit, "rss_scale_to_bytes" => rss_scale,
        "exits" => [0], "all_validated" => true
      }
      entry = {
        "status" => "PASS", "stdin" => nil, "interactive" => spec["interactive"],
        "metric" => spec["metric"], "metric_definition" => "test",
        "warmup_samples" => warmups, "samples" => measured, "summary" => summary,
        "validation" => { "ok" => true, "oracle" => "product-semantic-v1",
                          "expected_responses" => responses,
                          "all_samples_validated" => true }
      }
      if name == "repeated-calls"
        entry["calls"] = expected[:bulk_calls]
        entry["stdin_bytes"] = 123
        entry["stdin_sha256"] = "sha256:#{'d' * 64}"
      end
      workloads[name] = entry
    end
    {
      "schema" => "ruby-mcp-measurement-report/1",
      "profile" => "product",
      "status" => "PASS",
      "version" => expected[:version],
      "platform" => { "system" => expected[:system], "machine" => expected[:machine] },
      "clock" => { "monotonic" => "time.perf_counter", "unit" => "milliseconds", "deadline_seconds" => 30 },
      "sampling" => {
        "cold_definition" => "fresh process", "warmup_definition" => "discarded first sample",
        "warmup_samples_per_workload" => expected[:warmup],
        "measured_samples_per_workload" => samples,
        "warmup_recorded_separately" => true, "os_page_cache" => "not dropped",
        "dispersion_method" => "median/p95 nearest-rank"
      },
      "toolchain" => { "pins_file" => "docs/pins/toolchain.json", "pins" => pins },
      "artifact" => {
        "tarball" => { "path" => "build/dist/candidate.tar.gz", "bytes" => expected[:tarball_bytes],
                       "sha256" => "sha256:#{expected[:tarball_sha]}" },
        "binary" => { "path" => "<extracted-candidate>/bin/mcp-example-server",
                      "bytes" => expected[:binary_bytes], "sha256" => "sha256:#{expected[:binary_sha]}" },
        "session" => { "path" => "<extracted-candidate>/examples/session.jsonl",
                       "bytes" => expected[:session_bytes], "sha256" => "sha256:#{expected[:session_sha]}" },
        "extracted_install_bytes" => expected[:binary_bytes] + 300,
        "binary_sha256_matches_tarball" => true,
        "session_sha256_matches_tarball" => true
      },
      "sizes" => {
        "unit" => "bytes", "bytes_definition" => "test sizes",
        "tarball_archive_bytes" => expected[:tarball_bytes],
        "binary_bytes" => expected[:binary_bytes],
        "extracted_install_bytes" => expected[:binary_bytes] + 300
      },
      "rss_unit" => rss_unit, "rss_scale_to_bytes" => rss_scale,
      "rss_unit_definition" => "Darwin bytes / Linux KiB",
      "rss_kib_definition" => "max_rss_kib = max_rss_bytes / 1024",
      "samples_per_workload" => samples,
      "warmup_samples_per_workload" => expected[:warmup],
      "workloads" => workloads
    }
  end

  doc = build_valid_report(expected, samples, rss_unit, rss_scale, pins)
  report.call(validate_measurement_report(doc, expected).empty?, "valid fabricated report accepted")
  linux_expected = expected.merge(system: "Linux", machine: "x86_64")
  linux_doc = build_valid_report(linux_expected, samples, "kilobytes", 1024, pins)
  report.call(validate_measurement_report(linux_doc, linux_expected).empty?,
              "valid fabricated Linux KiB report accepted")

  mutations = {
    "missing workload" => lambda do |d|
      d["workloads"].delete("cold-start-eof")
    end,
    "missing timing reading" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0].delete("ping_ms")
    end,
    "missing RSS reading" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0].delete("max_rss_raw")
    end,
    "zero RSS reading" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0]["max_rss_raw"] = 0
    end,
    "wrong RSS conversion" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0]["rss_bytes"] = 999
    end,
    "wrong rss unit" => lambda do |d|
      d["rss_unit"] = "kilobytes"
    end,
    "failed sample validation" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0]["validation"]["ok"] = false
    end,
    "non-zero exit sample" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0]["exit"] = 1
    end,
    "timed out sample" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"][0]["timed_out"] = true
    end,
    "too few samples" => lambda do |d|
      d["workloads"]["idle-ping"]["samples"].pop
    end,
    "wrong binary sha" => lambda do |d|
      d["artifact"]["binary"]["sha256"] = "sha256:#{'e' * 64}"
    end,
    "wrong tarball sha" => lambda do |d|
      d["artifact"]["tarball"]["sha256"] = "sha256:#{'e' * 64}"
    end,
    "missing sizes" => lambda do |d|
      d["sizes"].delete("extracted_install_bytes")
    end,
    "missing summary" => lambda do |d|
      d["workloads"]["repeated-calls"].delete("summary")
    end,
    "wrong repeated calls count" => lambda do |d|
      d["workloads"]["repeated-calls"]["calls"] = 99
    end,
    "invalid warmup sample" => lambda do |d|
      d["workloads"]["idle-ping"]["warmup_samples"][0]["timed_out"] = true
    end,
    "failed warmup validation" => lambda do |d|
      d["workloads"]["idle-ping"]["warmup_samples"][0]["validation"]["ok"] = false
    end,
    "wrong pins" => lambda do |d|
      d["toolchain"]["pins"]["spinel_commit"] = "0" * 40
    end,
    "missing clock metadata" => lambda do |d|
      d.delete("clock")
    end
  }
  mutations.each do |label, mutate|
    bad_doc = JSON.parse(JSON.generate(doc))
    mutate.call(bad_doc)
    errs = validate_measurement_report(bad_doc, expected)
    report.call(!errs.empty?, "report validator rejects #{label}", errs.join("; "))
  end

  puts "measure gate self-test: #{pass} ok / #{bad} bad"
  bad.zero? ? 0 : 1
end

if ARGV.include?("--self-test")
  exit(self_test)
elsif ARGV.include?("--from-env")
  argv = ARGV.reject { |a| a == "--from-env" }
  opts = { require: false }
  clear_stale_outputs(ENV["DIST_OUT_DIR"].to_s, ENV["DIST_GATE_REPORT"].to_s)
  i = 0
  while i < argv.length
    arg = argv[i]
    case arg
    when "--require" then opts[:require] = true; i += 1
    when "--samples" then opts[:samples] = require_option_value(argv, i, arg); i += 2
    when "--warmup" then opts[:warmup] = require_option_value(argv, i, arg); i += 2
    when "--bulk-calls" then opts[:bulk_calls] = require_option_value(argv, i, arg); i += 2
    when "--python" then opts[:python] = require_option_value(argv, i, arg); i += 2
    when "--deadline" then opts[:deadline] = require_option_value(argv, i, arg); i += 2
    else fail_usage("unknown --from-env argument #{argv[i]}")
    end
  end
  run_gate(opts)
else
  standalone_main(ARGV)
end
