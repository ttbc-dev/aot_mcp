#!/usr/bin/env ruby
# frozen_string_literal: true

# Consolidated macOS CRuby scaffold matrix controls (issue #109).
# Plain-Ruby assertions over:
#   - the exact supported CRuby matrix from docs/pins/toolchain.json vs
#     .github/workflows/scaffold.yml (parallel Linux, one consolidated
#     macOS job, fail-closed aggregate job);
#   - tools/cruby_matrix_runner.rb with fake exact-version Ruby
#     executables (all-pass, early failure without skipping later legs,
#     missing/mismatched legs, timeout, and per-version isolation);
#   - tools/ci_aggregate.rb fail-closed aggregation for failed, skipped,
#     cancelled, missing and incomplete required evidence;
#   - documenting the mandatory-vs-advisory split and runner
#     acquisition/queue classification.
# Prints "scaffold_matrix_test: PASS" only when every control holds.

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "yaml"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = ENV["RUBY"] && !ENV["RUBY"].empty? ? ENV["RUBY"] : RbConfig.ruby
PINS = File.join(ROOT, "docs/pins/toolchain.json")
RUNNER = File.join(ROOT, "tools/cruby_matrix_runner.rb")
AGGREGATE = File.join(ROOT, "tools/ci_aggregate.rb")
SCAFFOLD = File.join(ROOT, ".github/workflows/scaffold.yml")
POLICY_DOC = File.join(ROOT, "docs/ci-runner-policy.md")
RESULT_DOC = File.join(ROOT, "docs/results/2026-12-30-macos-runner-consolidation.md")
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_cli(script, *args)
  Open3.capture3({ "RUBY" => RUBY_BIN }, RUBY_BIN, script, *args, chdir: ROOT)
end

def write_json(path, doc)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, JSON.pretty_generate(doc) + "\n")
  path
end

def fake_ruby(path, version, behavior: "pass", reported_version: version,
              description_version: reported_version, version_probe_behavior: "ok")
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, <<~SH)
    #!/bin/sh
    version="#{version}"
    reported_version="#{reported_version}"
    description_version="#{description_version}"
    behavior="#{behavior}"
    version_probe_behavior="#{version_probe_behavior}"
    if [ "$1" = "-e" ]; then
      printf '%s' "$reported_version"
      exit 0
    fi
    if [ "$1" = "-v" ]; then
      printf 'ruby %s (fake) [arm64-darwin25]\\n' "$description_version"
      if [ "$version_probe_behavior" = "fail" ]; then
        exit 1
      fi
      exit 0
    fi
    echo "leg-check version=$version"
    echo "GEM_HOME=$GEM_HOME"
    echo "GEM_PATH=$GEM_PATH"
    echo "BUNDLE_PATH=$BUNDLE_PATH"
    echo "BUNDLE_USER_HOME=$BUNDLE_USER_HOME"
    echo "BUNDLE_APP_CONFIG=$BUNDLE_APP_CONFIG"
    echo "TMPDIR=$TMPDIR"
    echo "RUBY=$RUBY"
    echo "RUBYOPT=${RUBYOPT-<unset>}"
    echo "RUBYLIB=${RUBYLIB-<unset>}"
    echo "BUNDLE_GEMFILE=${BUNDLE_GEMFILE-<unset>}"
    echo "PATH=$PATH"
    if [ ! -d "$TMPDIR" ]; then
      echo "TMPDIR missing"
      exit 9
    fi
    if [ "$behavior" = "fail" ]; then
      echo "forced failure"
      exit 7
    fi
    if [ "$behavior" = "sleep" ]; then
      sleep 5
    fi
    exit 0
  SH
  File.chmod(0o755, path)
  path
end

pins = JSON.parse(File.read(PINS))
expected_versions = pins.dig("cruby", "supported_series").map { |s| s["latest_patch"].to_s }
expected_versions.sort!
report("pins define the exact supported CRuby patch matrix",
       expected_versions == %w[3.4.13 4.0.10 4.1.0] &&
       pins.dig("cruby", "development", "version") == "4.1.0",
       expected_versions.inspect)

# --- workflow static contract -----------------------------------------
puts "== scaffold workflow contract =="
scaffold_text = File.read(SCAFFOLD)
scaffold_doc = YAML.safe_load(scaffold_text, aliases: true)
on_section = scaffold_doc["on"] || scaffold_doc[true]
jobs = scaffold_doc["jobs"] || {}
linux_job = jobs["scaffold-linux"] || {}
macos_job = jobs["scaffold-macos"] || {}
aggregate_job = jobs["scaffold-required"] || {}
linux_matrix = linux_job.dig("strategy", "matrix", "include") || []
linux_legs = linux_matrix.map { |e| [e["os"], e["system"], e["machine"], e["ruby"]] }
macos_steps = Array(macos_job["steps"])
macos_setup_versions = macos_steps.filter_map do |step|
  next unless step.is_a?(Hash) && step["uses"].to_s.start_with?("ruby/setup-ruby@")
  step.dig("with", "ruby-version").to_s
end.sort
macos_runner_step = macos_steps.find do |step|
  step.is_a?(Hash) && step["run"].to_s.include?("tools/cruby_matrix_runner.rb")
end
macos_runner_run = macos_runner_step ? macos_runner_step["run"].to_s : ""
aggregate_steps = Array(aggregate_job["steps"])
aggregate_run_step = aggregate_steps.find do |step|
  step.is_a?(Hash) && step["run"].to_s.include?("tools/ci_aggregate.rb")
end
aggregate_run = aggregate_run_step ? aggregate_run_step["run"].to_s : ""

report("scaffold keeps push-main/pull_request triggers and head-SHA dedup",
       on_section.is_a?(Hash) && on_section.key?("pull_request") &&
       on_section.dig("push", "branches") == ["main"] &&
       !on_section.key?("schedule") &&
       scaffold_doc["concurrency"].to_s.include?("github.event.pull_request.head.sha || github.sha") &&
       scaffold_doc.dig("concurrency", "cancel-in-progress") == true)

report("Linux CRuby coverage stays parallel and exactly matches supported patches",
       linux_legs.sort == expected_versions.map { |v| ["ubuntu-24.04", "Linux", "x86_64", v] } &&
       linux_job.dig("strategy", "fail-fast") == false &&
       linux_job["needs"].nil? &&
       linux_job["runs-on"] == "${{ matrix.os }}" &&
       linux_job["timeout-minutes"] == 15 &&
       Array(linux_job["steps"]).any? { |s| s.is_a?(Hash) && s["run"].to_s.strip == "ruby tools/check.rb" },
       linux_legs.inspect)

report("one macOS arm64 job runs every supported CRuby patch sequentially",
       jobs.keys.sort == %w[scaffold-linux scaffold-macos scaffold-required] &&
       macos_job["runs-on"] == "macos-15" &&
       macos_job["strategy"].nil? &&
       macos_job["needs"].nil? &&
       macos_job["timeout-minutes"] == 30 &&
       macos_setup_versions == expected_versions &&
       macos_steps.select { |s| s.is_a?(Hash) && s["uses"].to_s.start_with?("ruby/setup-ruby@") }
                 .all? { |s| s.dig("with", "bundler-cache") == false } &&
       expected_versions.all? { |v| macos_runner_run.include?("--leg \"#{v}=$SCAFFOLD_RUBY_") } &&
       macos_runner_run.include?("--leg-timeout 480") &&
       macos_runner_run.include?("--pins docs/pins/toolchain.json") &&
       macos_runner_run.include?("--check tools/check.rb") &&
       macos_steps.any? do |s|
         s.is_a?(Hash) && s["uses"].to_s.start_with?("actions/upload-artifact@") &&
           s["if"] == "always()" &&
           s.dig("with", "name") == "scaffold-macos-results" &&
           s.dig("with", "if-no-files-found") == "error"
       end,
       "versions=#{macos_setup_versions.inspect}")

report("required aggregate job fails closed on missing/failed/skipped/cancelled evidence",
       aggregate_job["name"] == "scaffold-required" &&
       Array(aggregate_job["needs"]).sort == %w[scaffold-linux scaffold-macos] &&
       aggregate_job["if"] == "always()" &&
       aggregate_job["runs-on"] == "ubuntu-24.04" &&
       aggregate_job["timeout-minutes"] == 10 &&
       aggregate_run_step && aggregate_run_step["if"] == "always()" &&
       aggregate_run_step.dig("env", "SCAFFOLD_LINUX_RESULT") == "${{ needs.scaffold-linux.result }}" &&
       aggregate_run_step.dig("env", "SCAFFOLD_MACOS_RESULT") == "${{ needs.scaffold-macos.result }}" &&
       aggregate_run.include?("--require-job \"scaffold-linux=$SCAFFOLD_LINUX_RESULT\"") &&
       aggregate_run.include?("--require-job \"scaffold-macos=$SCAFFOLD_MACOS_RESULT\"") &&
       aggregate_run.include?("--macos-results .tmp/scaffold-macos-results/results.json") &&
       aggregate_run.include?("--expected-versions \"#{expected_versions.join(',')}\"") &&
       aggregate_steps.any? do |s|
         s.is_a?(Hash) && s["uses"].to_s.start_with?("actions/download-artifact@") &&
           s.dig("with", "name") == "scaffold-macos-results"
       end,
       aggregate_run.lines.first&.strip)

report("scaffold workflow never masks failures with continue-on-error, pipelines or skipped steps",
       !scaffold_text.include?("continue-on-error") &&
       !scaffold_text.include?("|| true") &&
       !scaffold_text.include?("| tee") &&
       !scaffold_text.match?(/^\s*if:\s*success\(\)/))

checkout_depth = lambda do |job|
  step = Array(job["steps"]).find do |candidate|
    candidate.is_a?(Hash) && candidate["uses"].to_s.start_with?("actions/checkout@")
  end
  step && step.dig("with", "fetch-depth")
end
scaffold_parse_ok = begin
  Open3.capture3(RbConfig.ruby, "-ryaml", "-e",
                 'doc = YAML.safe_load(File.read(ARGV[0]), aliases: true); abort unless doc.is_a?(Hash)',
                 SCAFFOLD)[2].success?
rescue StandardError
  false
end
report("scaffold checkouts used by tools/check.rb jobs keep full history exactly once",
       scaffold_parse_ok &&
       checkout_depth.call(linux_job) == 0 &&
       checkout_depth.call(macos_job) == 0 &&
       scaffold_text.scan("fetch-depth: 0").size == 2)

# --- consolidated runner behavior -------------------------------------
puts "== cruby_matrix_runner.rb behavior =="
Dir.mktmpdir("scaffold-matrix") do |tmp|
  stub_root = File.join(tmp, "root")
  FileUtils.mkdir_p(File.join(stub_root, "tools"))
  File.write(File.join(stub_root, "tools/check.rb"), "# stub check entry\n")
  ruby34 = fake_ruby(File.join(tmp, "ruby-3.4.13"), "3.4.13")
  ruby40 = fake_ruby(File.join(tmp, "ruby-4.0.10"), "4.0.10")
  ruby41 = fake_ruby(File.join(tmp, "ruby-4.1.0"), "4.1.0")
  legs = ["3.4.13=#{ruby34}", "4.0.10=#{ruby40}", "4.1.0=#{ruby41}"]

  out_pass = File.join(stub_root, ".tmp", "out-pass")
  stdout, stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_pass, "--leg-timeout", "30", *legs.flat_map { |leg| ["--leg", leg] }
  )
  pass_doc = File.exist?(File.join(out_pass, "results.json")) ?
    JSON.parse(File.read(File.join(out_pass, "results.json"))) : {}
  logs = pass_doc.fetch("legs", []).map { |leg| File.read(File.join(out_pass, leg["log"])) }
  gem_homes = logs.map { |log| log[/^GEM_HOME=(.+)$/, 1] }
  tmpdirs = logs.map { |log| log[/^TMPDIR=(.+)$/, 1] }
  rubies = logs.map { |log| log[/^RUBY=(.+)$/, 1] }
  report("all-pass run records every exact version with isolated per-version state",
         status.success? && stdout.include?("scaffold-macos: PASS (3/3") &&
         pass_doc["aggregate"] == "PASS" && pass_doc["errors"] == [] &&
         pass_doc["expected_versions"] == expected_versions &&
         pass_doc["legs"].map { |l| [l["version"], l["status"], l["resolved_version"]] } ==
           expected_versions.map { |v| [v, "PASS", v] } &&
         logs.all? { |log| log.include?("leg-check version=") } &&
         gem_homes.uniq.size == 3 && gem_homes.compact.size == 3 &&
         tmpdirs.uniq.size == 3 &&
         rubies == [ruby34, ruby40, ruby41] &&
         logs.all? { |log| log.include?("GEM_HOME=") && log.include?("GEM_PATH=") &&
                           log.include?("BUNDLE_PATH=") && log.include?("BUNDLE_USER_HOME=") &&
                           log.include?("BUNDLE_APP_CONFIG=") && log.include?("RUBYOPT=<unset>") &&
                           log.include?("RUBYLIB=<unset>") && log.include?("BUNDLE_GEMFILE=<unset>") } &&
         pass_doc["legs"].all? { |leg| File.file?(File.join(out_pass, leg["log"])) &&
                                     File.file?(File.join(out_pass, "logs", "#{leg['version']}.ruby.log")) },
         "exit=#{status.exitstatus} stderr=#{stderr.lines.first&.strip}")

  failing34 = fake_ruby(File.join(tmp, "ruby-fail-3.4.13"), "3.4.13", behavior: "fail")
  out_fail = File.join(stub_root, ".tmp", "out-fail")
  stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_fail, "--leg-timeout", "30",
    "--leg", "3.4.13=#{failing34}", "--leg", "4.0.10=#{ruby40}", "--leg", "4.1.0=#{ruby41}"
  )
  fail_doc = JSON.parse(File.read(File.join(out_fail, "results.json")))
  report("earlier failing version does not skip later required versions and fails aggregate",
         !status.success? && stdout.include?("scaffold-macos: FAIL") &&
         fail_doc["aggregate"] == "FAIL" &&
         fail_doc["legs"].map { |l| [l["version"], l["status"]] } ==
           [["3.4.13", "FAIL"], ["4.0.10", "PASS"], ["4.1.0", "PASS"]] &&
         expected_versions.all? do |v|
           File.read(File.join(out_fail, "logs", "#{v}.log")).include?("leg-check version=#{v}")
         end,
         "exit=#{status.exitstatus}")

  out_missing = File.join(stub_root, ".tmp", "out-missing")
  stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_missing, "--leg-timeout", "30",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{ruby40}"
  )
  missing_doc = JSON.parse(File.read(File.join(out_missing, "results.json")))
  missing_leg = missing_doc["legs"].find { |l| l["version"] == "4.1.0" }
  report("missing required leg is recorded MISSING and fails aggregate",
         !status.success? && stdout.include?("scaffold-macos: FAIL") &&
         missing_doc["aggregate"] == "FAIL" &&
         missing_leg && missing_leg["status"] == "MISSING" &&
         missing_doc["failures"].any? { |f| f.include?("4.1.0") && f.include?("MISSING") },
         "exit=#{status.exitstatus}")

  missing_exe = File.join(tmp, "does-not-exist-ruby")
  out_missing_exe = File.join(stub_root, ".tmp", "out-missing-exe")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_missing_exe, "--leg-timeout", "30",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{ruby40}", "--leg", "4.1.0=#{missing_exe}"
  )
  missing_exe_doc = JSON.parse(File.read(File.join(out_missing_exe, "results.json")))
  report("missing executable is recorded and fails aggregate",
         !status.success? &&
         missing_exe_doc["legs"].find { |l| l["version"] == "4.1.0" }["status"] == "MISSING_EXECUTABLE" &&
         missing_exe_doc["aggregate"] == "FAIL")

  mismatched40 = fake_ruby(File.join(tmp, "ruby-mismatch-4.0.10"), "4.0.10", reported_version: "4.0.99")
  out_mismatch = File.join(stub_root, ".tmp", "out-mismatch")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_mismatch, "--leg-timeout", "30",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{mismatched40}", "--leg", "4.1.0=#{ruby41}"
  )
  mismatch_doc = JSON.parse(File.read(File.join(out_mismatch, "results.json")))
  report("exact version mismatch fails the leg and aggregate without skipping later legs",
         !status.success? &&
         mismatch_doc["legs"].map { |l| [l["version"], l["status"]] } ==
           [["3.4.13", "PASS"], ["4.0.10", "VERSION_MISMATCH"], ["4.1.0", "PASS"]] &&
         mismatch_doc["aggregate"] == "FAIL")

  slow40 = fake_ruby(File.join(tmp, "ruby-sleep-4.0.10"), "4.0.10", behavior: "sleep")
  out_timeout = File.join(stub_root, ".tmp", "out-timeout")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_timeout, "--leg-timeout", "1",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{slow40}", "--leg", "4.1.0=#{ruby41}"
  )
  timeout_doc = JSON.parse(File.read(File.join(out_timeout, "results.json"))) rescue {}
  report("timed-out leg is classified TIMEOUT and later legs still execute",
         !status.success? &&
         timeout_doc["legs"].map { |l| [l["version"], l["status"]] } ==
           [["3.4.13", "PASS"], ["4.0.10", "TIMEOUT"], ["4.1.0", "PASS"]] &&
         timeout_doc["aggregate"] == "FAIL")

  unexpected_ruby = fake_ruby(File.join(tmp, "ruby-unexpected"), "2.6.10")
  out_unexpected = File.join(stub_root, ".tmp", "out-unexpected")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_unexpected, "--leg-timeout", "30",
    *legs.flat_map { |leg| ["--leg", leg] },
    "--leg", "2.6.10=#{unexpected_ruby}"
  )
  unexpected_doc = JSON.parse(File.read(File.join(out_unexpected, "results.json"))) rescue {}
  report("unexpected extra leg is rejected fail-closed",
         !status.success? &&
         unexpected_doc["aggregate"] == "FAIL" &&
         unexpected_doc["errors"].any? { |e| e.include?("unexpected CRuby leg") && e.include?("2.6.10") })

  dev40 = fake_ruby(File.join(tmp, "ruby-dev-4.0.10"), "4.0.10",
                    description_version: "4.0.10dev")
  out_desc = File.join(stub_root, ".tmp", "out-description-mismatch")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_desc, "--leg-timeout", "30",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{dev40}", "--leg", "4.1.0=#{ruby41}"
  )
  desc_doc = JSON.parse(File.read(File.join(out_desc, "results.json"))) rescue {}
  report("dev/preview ruby -v description fails exact patch check and later legs still run",
         !status.success? &&
         desc_doc["legs"].map { |l| [l["version"], l["status"]] } ==
           [["3.4.13", "PASS"], ["4.0.10", "VERSION_DESCRIPTION_MISMATCH"], ["4.1.0", "PASS"]] &&
         desc_doc["aggregate"] == "FAIL" &&
         File.read(File.join(out_desc, "logs", "4.0.10.log")).include?("VERSION_DESCRIPTION_MISMATCH"))

  version_probe_fail = fake_ruby(File.join(tmp, "ruby-version-probe-fail-4.0.10"), "4.0.10",
                                 version_probe_behavior: "fail")
  out_version_probe_fail = File.join(stub_root, ".tmp", "out-version-probe-fail")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_version_probe_fail, "--leg-timeout", "30",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{version_probe_fail}", "--leg", "4.1.0=#{ruby41}"
  )
  version_probe_fail_doc = JSON.parse(File.read(File.join(out_version_probe_fail, "results.json"))) rescue {}
  report("failed ruby -v probe fails the leg and later legs still execute",
         !status.success? &&
         version_probe_fail_doc["legs"].map { |l| [l["version"], l["status"]] } ==
           [["3.4.13", "PASS"], ["4.0.10", "VERSION_PROBE_FAILED"], ["4.1.0", "PASS"]] &&
         version_probe_fail_doc["aggregate"] == "FAIL" &&
         File.read(File.join(out_version_probe_fail, "logs", "4.0.10.log")).include?("VERSION_PROBE_FAILED"),
         "exit=#{status.exitstatus}")

  bad_shebang_ruby = File.join(tmp, "ruby-bad-shebang")
  File.write(bad_shebang_ruby, "#!/nonexistent/ruby-interpreter\n")
  File.chmod(0o755, bad_shebang_ruby)
  out_spawn_failed = File.join(stub_root, ".tmp", "out-spawn-failed")
  _stdout, _stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", out_spawn_failed, "--leg-timeout", "30",
    "--leg", "3.4.13=#{ruby34}", "--leg", "4.0.10=#{bad_shebang_ruby}", "--leg", "4.1.0=#{ruby41}"
  )
  spawn_failed_doc = JSON.parse(File.read(File.join(out_spawn_failed, "results.json"))) rescue {}
  report("spawn failure is recorded and later legs still execute",
         !status.success? &&
         spawn_failed_doc["legs"].map { |l| [l["version"], l["status"]] } ==
           [["3.4.13", "PASS"], ["4.0.10", "SPAWN_FAILED"], ["4.1.0", "PASS"]] &&
         spawn_failed_doc["aggregate"] == "FAIL")

  outside_out = File.join(tmp, "outside-marker-out")
  FileUtils.mkdir_p(outside_out)
  marker = File.join(outside_out, "keep.txt")
  File.write(marker, "keep\n")
  _stdout, stderr, status = run_cli(
    RUNNER, "--root", stub_root, "--pins", PINS, "--check", "tools/check.rb",
    "--out", outside_out, "--leg-timeout", "30",
    *legs.flat_map { |leg| ["--leg", leg] }
  )
  report("runner refuses output directories outside repo .tmp without deleting them",
         !status.success? && status.exitstatus == 2 &&
         stderr.include?("--out must be a dedicated directory under") &&
         File.file?(marker) && File.read(marker) == "keep\n")

  # --- ci_aggregate.rb fail-closed behavior ---------------------------
  puts "== ci_aggregate.rb fail-closed behavior =="
  valid_macos = {
    "schema" => "ruby-mcp-scaffold-macos-results/1",
    "expected_versions" => expected_versions,
    "legs" => expected_versions.map do |version|
      {
        "version" => version, "status" => "PASS", "resolved_version" => version,
        "exit_status" => 0, "timed_out" => false, "log" => "logs/#{version}.log"
      }
    end,
    "errors" => [],
    "failures" => [],
    "aggregate" => "PASS"
  }
  FileUtils.mkdir_p(File.join(tmp, "logs"))
  expected_versions.each do |version|
    File.write(File.join(tmp, "logs", "#{version}.log"), "log for CRuby #{version}\n")
  end
  valid_macos_path = write_json(File.join(tmp, "macos-pass.json"), valid_macos)
  missing_log_macos = JSON.parse(JSON.generate(valid_macos))
  missing_log_macos["legs"][0]["log"] = "logs/missing-3.4.13.log"
  missing_log_macos_path = write_json(File.join(tmp, "macos-missing-log.json"), missing_log_macos)
  failing_macos = JSON.parse(JSON.generate(valid_macos))
  failing_macos["legs"][1]["status"] = "FAIL"
  failing_macos["legs"][1]["exit_status"] = 7
  failing_macos["aggregate"] = "FAIL"
  failing_macos_path = write_json(File.join(tmp, "macos-fail.json"), failing_macos)
  skipped_macos = JSON.parse(JSON.generate(valid_macos))
  skipped_macos["legs"][0]["status"] = "SKIPPED"
  skipped_macos["aggregate"] = "FAIL"
  skipped_macos_path = write_json(File.join(tmp, "macos-skipped.json"), skipped_macos)
  incomplete_macos = JSON.parse(JSON.generate(valid_macos))
  incomplete_macos["legs"].pop
  incomplete_macos_path = write_json(File.join(tmp, "macos-incomplete.json"), incomplete_macos)
  mismatched_macos = JSON.parse(JSON.generate(valid_macos))
  mismatched_macos["legs"][2]["resolved_version"] = "4.0.10"
  mismatched_macos_path = write_json(File.join(tmp, "macos-mismatch.json"), mismatched_macos)

  aggregate_ok = lambda do |*extra|
    out = File.join(tmp, "aggregate-ok.json")
    stdout, stderr, status = run_cli(
      AGGREGATE,
      "--require-job", "scaffold-linux=success",
      "--require-job", "scaffold-macos=success",
      "--macos-results", valid_macos_path,
      "--expected-versions", expected_versions.join(","),
      "--out", out, *extra
    )
    [stdout, stderr, status, out]
  end
  stdout, stderr, status, out_path = aggregate_ok.call
  agg_doc = File.exist?(out_path) ? JSON.parse(File.read(out_path)) : {}
  report("aggregate passes only when both required jobs succeeded and every macOS leg passed",
         status.success? && stdout.include?("ci-aggregate: PASS") &&
         agg_doc["verdict"] == "PASS" && agg_doc["failures"] == [] &&
         agg_doc["required_jobs"] == { "scaffold-linux" => "success", "scaffold-macos" => "success" } &&
         agg_doc.dig("macos_results", "aggregate") == "PASS",
         "exit=#{status.exitstatus} stderr=#{stderr.lines.first&.strip}")

  bad_job_cases = [
    ["failed job", "failure"],
    ["skipped job", "skipped"],
    ["cancelled job", "cancelled"],
    ["missing/empty result", ""]
  ]
  bad_job_cases.each do |label, result|
    out = File.join(tmp, "aggregate-bad-#{result.empty? ? 'empty' : result}.json")
    _o, _e, st = run_cli(
      AGGREGATE,
      "--require-job", "scaffold-linux=success",
      "--require-job", "scaffold-macos=#{result}",
      "--macos-results", valid_macos_path,
      "--expected-versions", expected_versions.join(","),
      "--out", out
    )
    doc = File.exist?(out) ? JSON.parse(File.read(out)) : {}
    report("aggregate rejects #{label}",
           !st.success? && doc["verdict"] == "FAIL" &&
           doc["failures"].any? { |f| f.include?("scaffold-macos") })
  end

  {
    "missing macOS results file" => File.join(tmp, "missing-macos.json"),
    "malformed macOS results file" => begin
      path = File.join(tmp, "malformed-macos.json")
      File.write(path, "{not json\n")
      path
    end,
    "missing macOS per-version log" => missing_log_macos_path,
    "failed macOS leg" => failing_macos_path,
    "skipped macOS leg" => skipped_macos_path,
    "incomplete macOS leg set" => incomplete_macos_path,
    "mismatched macOS resolved version" => mismatched_macos_path
  }.each do |label, mac_path|
    out = File.join(tmp, "aggregate-negative-#{label.tr(' ', '-')}.json")
    _o, _e, st = run_cli(
      AGGREGATE,
      "--require-job", "scaffold-linux=success",
      "--require-job", "scaffold-macos=success",
      "--macos-results", mac_path,
      "--expected-versions", expected_versions.join(","),
      "--out", out
    )
    doc = File.exist?(out) ? JSON.parse(File.read(out)) : {}
    report("aggregate rejects #{label}",
           !st.success? && doc["verdict"] == "FAIL" && !doc["failures"].empty?)
  end

  stdout_required, _e, st = run_cli(
    AGGREGATE,
    "--require-job", "scaffold-linux=success",
    "--require-job", "scaffold-macos=success",
    "--expected-versions", expected_versions.join(",")
  )
  report("aggregate requires macOS results evidence even when job results pass",
         !st.success? && !stdout_required.include?("ci-aggregate: PASS"))
  stdout_versions, _e, st = run_cli(
    AGGREGATE,
    "--require-job", "scaffold-linux=success",
    "--require-job", "scaffold-macos=success",
    "--macos-results", valid_macos_path
  )
  report("aggregate requires expected versions alongside macOS results",
         !st.success? && !stdout_versions.include?("ci-aggregate: PASS"))
  _o, _e, st = run_cli(AGGREGATE, "--require-job", "scaffold-linux=")
  report("aggregate rejects blank required job result", !st.success?)
  _o, _e, st = run_cli(AGGREGATE, "--help")
  report("aggregate exposes usage", st.success?)
end

# --- schedule/stagger, documentation, mandatory vs advisory -----------
puts "== coordination and documentation =="
workflow_dir = File.join(ROOT, ".github/workflows")
def load_workflow_docs(dir)
  Dir.glob(File.join(dir, "*.{yml,yaml}")).sort.to_h do |path|
    [File.basename(path), YAML.safe_load(File.read(path), aliases: true)]
  end
end
workflow_docs = load_workflow_docs(workflow_dir)
scheduled_workflows = workflow_docs.select do |_name, doc|
  on = doc.is_a?(Hash) ? (doc["on"] || doc[true]) : nil
  on.is_a?(Hash) && on.key?("schedule")
end
spinel_doc = workflow_docs["spinel-compatibility.yml"] || {}
spinel_on = spinel_doc["on"] || spinel_doc[true]
spinel_crons = spinel_on.is_a?(Hash) ? Array(spinel_on["schedule"]).map { |e| e["cron"] } : []
report("only the advisory Spinel probe is scheduled and its heavy checks are staggered/serialized",
       scheduled_workflows.keys == ["spinel-compatibility.yml"] &&
       spinel_crons.sort == %w[17\ 4\ *\ *\ * 43\ 6\ *\ *\ 1].sort &&
       spinel_doc.dig("concurrency", "group").to_s.include?("github.workflow") &&
       spinel_doc.dig("concurrency", "cancel-in-progress") == false &&
       !workflow_docs["scaffold.yml"].to_s.include?("schedule") &&
       !workflow_docs["native.yml"].to_s.include?("schedule") &&
       !workflow_docs["release.yml"].to_s.include?("schedule"),
       "scheduled=#{scheduled_workflows.keys.inspect} crons=#{spinel_crons.inspect}")

spinel_text = File.read(File.join(workflow_dir, "spinel-compatibility.yml"))
spinel_probe_steps = Array(spinel_doc.dig("jobs", "probe", "steps"))
spinel_setup_versions = spinel_probe_steps.filter_map do |step|
  next unless step.is_a?(Hash) && step["uses"].to_s.start_with?("ruby/setup-ruby@")
  step.dig("with", "ruby-version").to_s
end.sort
report("advisory upstream probe covers current CRuby series with separate 4.0.10 build host",
       spinel_setup_versions == expected_versions &&
       spinel_text.include?("SPINEL_COMPAT_CRUBY_PATHS=3.4.13=$RUBY_34;4.0.10=$RUBY_40;4.1.0=$RUBY_41") &&
       spinel_text.include?('--cruby-supported "3.4.13,4.0.10,4.1.0"') &&
       spinel_text.include?('--cruby-build-host "4.0.10"') &&
       spinel_text.include?('--cruby-oracle "4.1.0 --enable-frozen-string-literal"') &&
       spinel_text.scan('for spec in "3.4.13=$RUBY_34" "4.0.10=$RUBY_40" "4.1.0=$RUBY_41"; do').size == 2 &&
       spinel_text.include?('env -u GEM_HOME -u GEM_PATH "PATH=$(dirname "$RUBY_40"):$PATH" make -j1') &&
       spinel_text.include?(%q{ruby -e 'abort "Spinel build host is #{RUBY_VERSION}, expected 4.0.10" unless RUBY_VERSION == "4.0.10"'}) &&
       spinel_text.include?('test "$build_ruby" = "$RUBY_40"') &&
       spinel_text.include?('build_ruby="$(PATH="$(dirname "$RUBY_40"):$PATH" command -v ruby)"') &&
       !spinel_text.match?(/env\s+-u\s+GEM_HOME[^\n]*command\s+-v\s+ruby/) &&
       'build_ruby="$(env -u GEM_HOME -u GEM_PATH PATH="$(dirname "$RUBY_40"):$PATH" command -v ruby)"'.match?(/env\s+-u\s+GEM_HOME[^\n]*command\s+-v\s+ruby/) &&
       spinel_text.include?('env -u GEM_HOME -u GEM_PATH "PATH=$(dirname "$RUBY_40"):$PATH" make deps') &&
       spinel_text.include?('env -u GEM_HOME -u GEM_PATH "PATH=$(dirname "$RUBY_40"):$PATH" make install PREFIX="$RUNNER_TEMP/spinel-compat/prefix"') &&
       spinel_text.include?('"$RUBY_41" tools/native_test.rb --require'),
       "probe_versions=#{spinel_setup_versions.inspect}")

build_host_resolution_ok = Dir.mktmpdir("spinel-build-host") do |host_tmp|
  fake = File.join(host_tmp, "ruby")
  File.write(fake, "#!/bin/sh\necho 'ruby 4.0.10 (fake) [arm64-darwin25]'\n")
  File.chmod(0o755, fake)
  out, err, st = Open3.capture3(
    "bash", "-c",
    'build_ruby="$(PATH="$1:$PATH" command -v ruby)"; printf "%s" "$build_ruby"',
    "bash", host_tmp
  )
  st.success? && out.strip == fake && err.empty?
end
report("advisory build-host resolution uses shell builtin (not env command) and resolves exact path",
       build_host_resolution_ok)

policy_text = File.file?(POLICY_DOC) ? File.read(POLICY_DOC) : ""
result_text = File.file?(RESULT_DOC) ? File.read(RESULT_DOC) : ""
report("CI runner policy documents mandatory gates, advisory probe, contexts and retry classification",
       !policy_text.empty? &&
       ["mandatory", "advisory", "scaffold-macos", "scaffold-required",
        "required status", "queued", "cancelled", "infrastructure", "unverified",
        "manual retry", "acquisition", "GEM_HOME", "GEM_PATH",
        "3.4.13", "4.0.10", "4.1.0"].all? { |marker| policy_text.downcase.include?(marker.downcase) } &&
       policy_text.include?("not a compatibility PASS") &&
       policy_text.include?("three-CRuby product/oracle checks (`3.4.13`/`4.0.10`/`4.1.0`"))

yaml_scan_ok = Dir.mktmpdir("workflow-yaml-scan") do |dir|
  File.write(File.join(dir, "existing.yml"), "permissions:\n  contents: read\n")
  File.write(File.join(dir, "extra.yaml"), "permissions:\n  contents: write\njobs: {}\n")
  docs = load_workflow_docs(dir)
  docs.keys.sort == ["existing.yml", "extra.yaml"] &&
    docs.dig("extra.yaml", "permissions", "contents") == "write"
end
report("workflow inventory scan includes both .yml and .yaml workflow files", yaml_scan_ok)

def job_write_scopes_for(docs)
  docs.flat_map do |name, doc|
    jobs = doc.is_a?(Hash) ? doc["jobs"] : nil
    next [] unless jobs.is_a?(Hash)
    jobs.filter_map do |job_name, job|
      perms = job.is_a?(Hash) ? job["permissions"] : nil
      case perms
      when nil
        next
      when Hash
        writes = perms.reject { |_scope, level| %w[read none].include?(level.to_s) }.keys.sort
        [name, job_name, writes] unless writes.empty?
      else
        next if perms.to_s == "read-all"
        [name, job_name, [perms.to_s]]
      end
    end
  end.sort
end

def top_level_permissions_ok?(docs)
  docs.all? do |_name, doc|
    perms = doc.is_a?(Hash) ? doc["permissions"] : nil
    perms.is_a?(Hash) &&
      perms["contents"] == "read" &&
      perms.values.all? { |v| %w[read none].include?(v.to_s) }
  end
end

job_write_scopes = job_write_scopes_for(workflow_docs)
read_only_top_level = top_level_permissions_ok?(workflow_docs)
permissions_paragraph = policy_text[/All workflows use standard GitHub-hosted runners.*?disable dependency caches\./m].to_s
report("CI runner policy permissions inventory matches actual workflow write jobs",
       read_only_top_level &&
       job_write_scopes == [["release.yml", "publish-draft", ["contents"]],
                            ["rubygems.yml", "publish-gem", ["id-token"]]] &&
       permissions_paragraph.include?("contents: read") &&
       permissions_paragraph.include?("contents: write") &&
       permissions_paragraph.include?("publish-draft") &&
       permissions_paragraph.include?("id-token: write") &&
       permissions_paragraph.include?("publish-gem") &&
       permissions_paragraph.match?(/only/i) &&
       !permissions_paragraph.include?("use least-privilege read permissions"),
       "write_jobs=#{job_write_scopes.inspect} top_level_read_only=#{read_only_top_level}")

permission_guard_ok = Dir.mktmpdir("workflow-permission-guard") do |dir|
  File.write(File.join(dir, "good.yml"), <<~YAML)
    permissions:
      contents: read
    jobs:
      run:
        permissions:
          contents: read
  YAML
  File.write(File.join(dir, "extra-read.yaml"), <<~YAML)
    permissions:
      contents: read
      actions: read
    jobs:
      run:
        permissions: read-all
  YAML
  File.write(File.join(dir, "scalar.yaml"), <<~YAML)
    permissions:
      contents: read
    jobs:
      job:
        permissions: write-all
  YAML
  File.write(File.join(dir, "missing.yml"), <<~YAML)
    permissions:
      actions: read
    jobs:
      run:
        permissions:
          contents: read
  YAML
  File.write(File.join(dir, "none.yml"), <<~YAML)
    permissions:
      contents: none
    jobs:
      run:
        permissions:
          contents: read
  YAML
  docs = load_workflow_docs(dir)
  allowed = docs.reject { |name, _| %w[missing.yml none.yml].include?(name) }
  job_write_scopes_for(docs) == [["scalar.yaml", "job", ["write-all"]]] &&
    top_level_permissions_ok?(allowed) &&
    !top_level_permissions_ok?(docs.slice("missing.yml")) &&
    !top_level_permissions_ok?(docs.slice("none.yml"))
end
report("permission inventory rejects scalar job write-all and top-level missing/none contents",
       permission_guard_ok)

# The result document is a permanent historical record. Its verified PR
# commit may be absent from a shallow clone or after a squash/rebase
# merge, so validate the record's internal evidence binding instead of
# requiring the transient PR commit to remain reachable from HEAD.
def result_doc_evidence_consistent?(text, repo_root: ROOT)
  # repo_root is accepted for explicit context; the regression also runs with
  # a failing `git` shim on PATH so any reintroduced git/ancestry lookup fails
  # the test even in a full clone. The check itself uses no repo state.
  _unused_repo_root = repo_root
  cited_commit = text[/Verified code\/evidence commit: `([0-9a-f]{7,40})`/, 1]
  cited_run = text[/Verified code\/evidence commit: `[0-9a-f]{7,40}` \(PR run `(\d+)`/, 1]
  return false unless cited_commit && cited_run && cited_commit.match?(/\A[0-9a-f]{7,40}\z/)

  if text.include?("pending PR CI run")
    return text.include?("NOT RUN") && !text.include?("observed on PR CI run recorded below")
  end

  verified_refs = text.scan(/verified(?:\s+code\/evidence)?\s+commit[:\s]+`([0-9a-f]{7,40})`/i).flatten.uniq
  observations = text.split("## Verification observations", 2)[1].to_s
  observation_runs = observations.scan(%r{github\.com/ttbc-dev/ruby-mcp/actions/runs/(\d+)}).flatten.uniq
  observation_rows = observations.lines.select { |line| line.start_with?("| GitHub-hosted") }
  row_binding = "(verified commit `#{cited_commit}`)"

  text.include?("observed on PR CI run") &&
    !text.include?("NOT RUN") &&
    text.include?("PR run `#{cited_run}` at verified commit `#{cited_commit}`") &&
    verified_refs == [cited_commit] &&
    observation_runs == [cited_run] &&
    observation_rows.size == 3 &&
    observation_rows.all? { |row| row.include?("PR run `#{cited_run}`") } &&
    observation_rows.count { |row| row.include?(row_binding) } >= 2
end

report("consolidation result doc records baseline and bound pending/observed CI evidence",
       !result_text.empty? &&
       result_text.include?("Baseline") &&
       result_text.include?("acquisition") &&
       result_doc_evidence_consistent?(result_text, repo_root: ROOT))

# Regression: a shallow clone or squash/rebase merge has a git directory
# but does not contain the transient PR commit; the permanent check must
# still pass against the recorded evidence.
history_rewrite_ok = begin
  Dir.mktmpdir("result-doc-history") do |repo|
    Open3.capture3("git", "init", "-q", repo)
    File.write(File.join(repo, "README.md"), "squashed history\n")
    Open3.capture3("git", "-C", repo, "add", "README.md")
    Open3.capture3("git", "-C", repo, "-c", "user.name=test", "-c", "user.email=test@example.com",
                   "commit", "-q", "-m", "squash merge without transient PR commit")
    cited = result_text[/Verified code\/evidence commit: `([0-9a-f]{7,40})`/, 1]
    _out, _err, cat_st = Open3.capture3("git", "-C", repo, "cat-file", "-e", "#{cited}^{commit}")
    Dir.mktmpdir("result-doc-git-shim") do |shim_dir|
      shim = File.join(shim_dir, "git")
      File.write(shim, "#!/bin/sh\necho 'git invocation forbidden during result-doc evidence check' >&2\nexit 127\n")
      File.chmod(0o755, shim)
      old_path = ENV["PATH"]
      helper_ok = false
      shim_blocks_git = false
      begin
        ENV["PATH"] = "#{shim_dir}:#{old_path}"
        shim_blocks_git = !Open3.capture3("git", "--version")[2].success?
        helper_ok = result_doc_evidence_consistent?(result_text, repo_root: repo)
      ensure
        ENV["PATH"] = old_path
      end
      cited && !cat_st.success? && shim_blocks_git && helper_ok
    end
  end
end
report("result-doc evidence check passes when cited PR commit is absent from rewritten/shallow history",
       history_rewrite_ok)

cited_commit = result_text[/Verified code\/evidence commit: `([0-9a-f]{7,40})`/, 1]
cited_run = result_text[/Verified code\/evidence commit: `[0-9a-f]{7,40}` \(PR run `(\d+)`/, 1]
if cited_commit && cited_run
  other_commit = cited_commit == "0000000" ? "1111111" : "0000000"
  other_run = cited_run == "1" ? "2" : "1"
  stale_docs = {
    "stale observation row commit" => result_text.sub(
      "(verified commit `#{cited_commit}`) | CRuby",
      "(verified commit `#{other_commit}`) | CRuby"
    ),
    "conflicting observation run link" => result_text.sub(
      "actions/runs/#{cited_run})",
      "actions/runs/#{other_run})"
    ),
    "observed claim with NOT RUN present" => result_text.sub(
      "Status: **PASS on local checks",
      "Status: NOT RUN **PASS on local checks"
    ),
    "missing verified commit record" => result_text.sub(
      /^- Verified code\/evidence commit: .*\n/, ""
    )
  }
  stale_mutations_changed = stale_docs.values.all? { |doc| doc != result_text }
else
  stale_docs = {}
  stale_mutations_changed = false
end
stale_accepted = stale_docs.select { |_label, doc| result_doc_evidence_consistent?(doc) }.keys
report("result-doc evidence check rejects stale, unbound or contradictory evidence",
       stale_mutations_changed &&
       !stale_docs.empty? &&
       stale_docs.values.none? { |doc| result_doc_evidence_consistent?(doc) },
       "mutations_changed=#{stale_mutations_changed} accepted=#{stale_accepted.inspect}")

puts
if FAILED.empty?
  puts "scaffold_matrix_test: PASS"
else
  puts "scaffold_matrix_test: FAIL (#{FAILED.length})"
  exit 1
end
