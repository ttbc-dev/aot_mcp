#!/usr/bin/env ruby
# frozen_string_literal: true

# M4-F (#72) public CI runner policy and release automation controls.
# Plain-Ruby assertions over:
#   - the active workflow configuration (standard GitHub-hosted runners
#     for actual target architectures, least privilege, pinned actions,
#     bounded timeouts, untrusted PR isolation, no secrets, separated
#     release build/promotion/publish authority);
#   - tools/release_build.rb candidate manifest build and input gates;
#   - tools/release_promote.rb fail-closed promotion against fabricated
#     two-target candidate artifacts/evidence (no toolchain or network);
#   - tools/release_publish.rb authorization/staging gates with a fake
#     gh executable (never publishing anything).
# Prints "release_automation_test: PASS" only when every control holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require "yaml"
require_relative "../../tools/release_build"
require_relative "../../tools/release_promote"
require_relative "../../tools/release_publish"
require_relative "../../tools/m3_readiness_gate"
require_relative "../../tools/dist_candidate_check"
require_relative "../../tools/test_discovery"

Encoding.default_external = Encoding::UTF_8

TEST_ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = RbConfig.ruby
FAILED = []
ALLOWED_RUNNERS = %w[ubuntu-24.04 macos-15].freeze
RUNNER_ARCHITECTURE = {
  "ubuntu-24.04" => { "system" => "Linux", "machine" => "x86_64" },
  "macos-15" => { "system" => "Darwin", "machine" => "arm64" }
}.freeze
HOST_COMPILE_COMMAND = "/Users/runner/.local/spinel-master-22e95820/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
PORTABLE_COMPILE_COMMAND = "spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
ALLOWED_ACTIONS = %w[
  actions/checkout actions/setup-node actions/upload-artifact
  actions/download-artifact ruby/setup-ruby
  rubygems/configure-rubygems-credentials
].freeze

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def sha256_file(path)
  Digest::SHA256.file(path).hexdigest
end

def sha256_text(text)
  Digest::SHA256.hexdigest(text)
end

def write_json(path, doc)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, JSON.pretty_generate(doc) + "\n")
  path
end

def run_tool(script, *args, env: {}, chdir: TEST_ROOT)
  Open3.capture3({ "RUBY" => RUBY_BIN }.merge(env),
                 RUBY_BIN, File.join(TEST_ROOT, script), *args, chdir: chdir)
end

def git_run(repo, *args)
  Open3.capture3("git", "-C", repo, "-c", "user.email=t@example.com",
                 "-c", "user.name=t", "-c", "commit.gpgsign=false", *args)
end

def failing_architecture_test?(lines, variable, token, diagnostic)
  prefix = Regexp.new('\Atest "\$' + variable + '" = "' + Regexp.escape(token) + '" \|\|')
  idx = lines.index { |line| line.match?(prefix) }
  return false unless idx
  line = lines[idx]
  return line.include?(diagnostic) && line.match?(/\|\|.*\bexit\s+1\b/) if line.match?(/\|\|.*\{.*\}/)
  return false unless line.match?(/\|\|\s*\{\s*\z/)
  block = []
  (idx + 1...lines.length).each do |i|
    candidate = lines[i].strip
    break if candidate == "}" || candidate.start_with?("}")
    block << candidate
  end
  block.any? { |l| l.include?(diagnostic) } && block.any? { |l| l.match?(/\Aexit\s+1\b/) }
end

def architecture_assertion_errors(job, system_token:, machine_token:)
  candidate_errors = nil
  Array(job["steps"]).each do |step|
    next unless step.is_a?(Hash) && step["run"].is_a?(String)
    lines = step["run"].lines.map(&:strip).reject { |line| line.empty? || line.start_with?("#") }
    next unless lines.any? { |l| l.include?("uname -s") || l.include?("uname -m") || l.include?("architecture mismatch") }
    errors = []
    errors << "architecture step must not set continue-on-error" if step.key?("continue-on-error") && step["continue-on-error"] != false
    errors << "architecture step must be unconditional (if: present)" if step.key?("if")
    errors << "missing actual_system=$(uname -s)" unless lines.any? { |l| l == "actual_system=$(uname -s)" }
    errors << "missing actual_machine=$(uname -m)" unless lines.any? { |l| l == "actual_machine=$(uname -m)" }
    unless failing_architecture_test?(lines, "actual_system", system_token,
                                      'echo "runner architecture mismatch: system')
      errors << "system assertion #{system_token.inspect} must fail (exit 1) with mismatch diagnostic"
    end
    unless failing_architecture_test?(lines, "actual_machine", machine_token,
                                      'echo "runner architecture mismatch: machine')
      errors << "machine assertion #{machine_token.inspect} must fail (exit 1) with mismatch diagnostic"
    end
    return [] if errors.empty?
    candidate_errors ||= errors
  end
  candidate_errors || ["missing architecture assertion step with uname -s/-m and fail-closed mismatch diagnostics"]
end

# ---------------------------------------------------------------------
# 1. Workflow configuration and public runner policy
# ---------------------------------------------------------------------

puts "== workflow configuration (issue #72) =="
workflow_dir = File.join(TEST_ROOT, ".github/workflows")
workflow_paths = Dir.glob(File.join(workflow_dir, "*.yml")).sort
workflow_texts = workflow_paths.to_h { |p| [File.basename(p), File.read(p)] }
workflow_docs = {}
workflow_paths.each do |path|
  name = File.basename(path)
  begin
    doc = YAML.safe_load(File.read(path), aliases: true)
    workflow_docs[name] = doc.is_a?(Hash) ? doc : nil
  rescue Psych::SyntaxError => e
    workflow_docs[name] = nil
    report("workflow #{name} parses as YAML", false, e.message.lines.first&.strip)
  end
end
report("active workflows parse as YAML objects",
       workflow_paths.size == 6 && workflow_docs.values.all? { |d| d.is_a?(Hash) },
       workflow_paths.map { |p| File.basename(p) }.join(", "))

report("active workflows contain no Blacksmith runner references",
       workflow_texts.values.none? { |t| t.downcase.include?("blacksmith") })
report("active workflows use no self-hosted or larger macOS runner labels",
       workflow_texts.values.none? { |t| t.match?(/self-hosted|macos-15-large|macos-15-xlarge|macos-15-intel/i) })
report("untrusted PR triggers avoid pull_request_target",
       workflow_texts.values.none? { |t| t.include?("pull_request_target") })
report("workflows require no repository secrets",
       workflow_texts.values.none? { |t| t.match?(/\$\{\{\s*secrets\./) })
report("workflows do not continue failed jobs silently",
       workflow_texts.values.none? { |t| t.include?("continue-on-error") })

runs_on_values = []
action_refs = []
workflow_docs.each_value do |doc|
  next unless doc.is_a?(Hash)
  jobs = doc["jobs"]
  next unless jobs.is_a?(Hash)
  jobs.each_value do |job|
    next unless job.is_a?(Hash)
    runs_on_values << job["runs-on"]
    Array(job["steps"]).each do |step|
      next unless step.is_a?(Hash)
      action_refs << step["uses"] if step.key?("uses")
    end
  end
end
runner_values = workflow_texts.values.flat_map { |t| t.scan(/^\s*(?:runner|os):\s*['"]?([A-Za-z0-9_.-]+)['"]?\s*$/).flatten }
all_runner_labels = (runs_on_values + runner_values).uniq
report("all runner labels are standard GitHub-hosted targets for required architectures",
       all_runner_labels.all? do |label|
         ALLOWED_RUNNERS.include?(label) || label.to_s.match?(/\A\$\{\{\s*matrix\.(?:runner|os)\s*\}\}\z/)
       end &&
       runner_values.uniq.sort == %w[macos-15 ubuntu-24.04] &&
       runner_values.size >= 4,
       "runs-on=#{runs_on_values.uniq.inspect} runners=#{runner_values.uniq.inspect}")

report("all workflow actions are pinned to full reviewed commit SHAs",
       !action_refs.empty? &&
       action_refs.all? { |ref| ref.is_a?(String) && ref.match?(/\A([A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+)@[0-9a-f]{40}\z/) } &&
       action_refs.all? { |ref| ALLOWED_ACTIONS.include?(ref.split("@", 2).first) },
       action_refs.uniq.join(", "))

workflow_docs.each do |name, doc|
  next unless doc.is_a?(Hash)
  top_perms = doc["permissions"]
  jobs = doc["jobs"]
  next unless jobs.is_a?(Hash)
  report("workflow #{name} declares top-level contents: read",
         top_perms == { "contents" => "read" }, top_perms.inspect)
  jobs.each do |job_name, job|
    next unless job.is_a?(Hash)
    timeout = job["timeout-minutes"]
    report("workflow #{name} job #{job_name} has bounded timeout-minutes",
           timeout.is_a?(Integer) && timeout.positive? && timeout <= 180, timeout.inspect)
    effective = job["permissions"] || top_perms
    expected = if name == "release.yml" && job_name == "publish-draft"
      { "contents" => "write", "actions" => "read" }
    elsif name == "rubygems.yml" && job_name == "publish-gem"
      { "contents" => "read", "actions" => "read", "id-token" => "write" }
    elsif %w[release.yml rubygems.yml].include?(name)
      { "contents" => "read", "actions" => "read" }
    elsif name == "release-candidate.yml" && job_name == "stage-package"
      { "contents" => "read", "actions" => "read" }
    else
      { "contents" => "read" }
    end
    report("workflow #{name} job #{job_name} has least-privilege permissions #{expected.inspect}",
           effective == expected, effective.inspect)
  end
end

workflow_docs.each do |name, doc|
  next unless doc.is_a?(Hash)
  steps = (doc["jobs"] || {}).values.flat_map { |j| j.is_a?(Hash) ? Array(j["steps"]) : [] }
  checkout_steps = steps.select { |s| s.is_a?(Hash) && s["uses"].to_s.start_with?("actions/checkout@") }
  report("workflow #{name} checkout steps disable persisted credentials",
         !checkout_steps.empty? &&
         checkout_steps.all? { |s| s.dig("with", "persist-credentials") == false })
  ruby_steps = steps.select { |s| s.is_a?(Hash) && s["uses"].to_s.start_with?("ruby/setup-ruby@") }
  report("workflow #{name} ruby setup steps disable bundler cache",
         !ruby_steps.empty? &&
         ruby_steps.all? { |s| s.dig("with", "bundler-cache") == false })
  node_steps = steps.select { |s| s.is_a?(Hash) && s["uses"].to_s.start_with?("actions/setup-node@") }
  report("workflow #{name} node setup steps configure no dependency cache",
         node_steps.all? { |s| s.dig("with").nil? || !s.dig("with").key?("cache") })
end

workflow_arch_failures = []
workflow_docs.each do |name, doc|
  next unless doc.is_a?(Hash)
  jobs = doc["jobs"]
  next unless jobs.is_a?(Hash)
  jobs.each do |job_name, job|
    next unless job.is_a?(Hash)
    matrix = job.dig("strategy", "matrix")
    if matrix.is_a?(Hash)
      entries = matrix["include"]
      unless entries.is_a?(Array) && !entries.empty?
        workflow_arch_failures << "#{name}:#{job_name} matrix missing include entries"
        next
      end
      entries.each_with_index do |entry, idx|
        label = entry.is_a?(Hash) ? (entry["os"] || entry["runner"]) : nil
        expected = RUNNER_ARCHITECTURE[label]
        if expected.nil?
          workflow_arch_failures << "#{name}:#{job_name}[#{idx}] unknown matrix runner #{label.inspect}"
          next
        end
        unless entry["system"] == expected["system"] && entry["machine"] == expected["machine"]
          workflow_arch_failures << "#{name}:#{job_name}[#{idx}] expected #{expected['system']}/#{expected['machine']} for #{label}, got #{entry['system'].inspect}/#{entry['machine'].inspect}"
        end
        errors = architecture_assertion_errors(
          job, system_token: "${{ matrix.system }}", machine_token: "${{ matrix.machine }}"
        )
        workflow_arch_failures << "#{name}:#{job_name}[#{idx}] #{errors.join('; ')}" unless errors.empty?
      end
    else
      label = job["runs-on"]
      expected = RUNNER_ARCHITECTURE[label]
      if expected.nil?
        workflow_arch_failures << "#{name}:#{job_name} unknown literal runner #{label.inspect}"
        next
      end
      errors = architecture_assertion_errors(
        job, system_token: expected["system"], machine_token: expected["machine"]
      )
      workflow_arch_failures << "#{name}:#{job_name} #{errors.join('; ')}" unless errors.empty?
    end
  end
end
valid_arch_script = <<~'SH'
  actual_system=$(uname -s)
  actual_machine=$(uname -m)
  test "$actual_system" = "Linux" || {
    echo "runner architecture mismatch: system $actual_system != Linux" >&2
    exit 1
  }
  test "$actual_machine" = "x86_64" || {
    echo "runner architecture mismatch: machine $actual_machine != x86_64" >&2
    exit 1
  }
  echo "runner=ubuntu-24.04 system=$actual_system machine=$actual_machine"
SH
warning_only_arch_script = <<~'SH'
  actual_system=$(uname -s)
  actual_machine=$(uname -m)
  test "$actual_system" = "Linux" || echo "runner architecture mismatch: system $actual_system != Linux" >&2
  test "$actual_machine" = "x86_64" || {
    echo "runner architecture mismatch: machine $actual_machine != x86_64" >&2
    exit 1
  }
  echo "runner=ubuntu-24.04 system=$actual_system machine=$actual_machine"
SH
valid_arch_job = { "steps" => [{ "run" => valid_arch_script }] }
fail_open_arch_jobs = {
  "warning-only" => { "steps" => [{ "run" => warning_only_arch_script }] },
  "continue-on-error" => { "steps" => [{ "run" => valid_arch_script, "continue-on-error" => true }] },
  "skipped-if" => { "steps" => [{ "run" => valid_arch_script, "if" => false }] }
}
arch_policy_selftest =
  architecture_assertion_errors(valid_arch_job, system_token: "Linux", machine_token: "x86_64").empty? &&
  fail_open_arch_jobs.all? do |_label, job|
    !architecture_assertion_errors(job, system_token: "Linux", machine_token: "x86_64").empty?
  end
report("all workflows record actual architecture via uname assertions",
       workflow_docs.size == 6 && workflow_arch_failures.empty? && arch_policy_selftest,
       (workflow_arch_failures.first(3) + (arch_policy_selftest ? [] : ["fail-open fixture accepted"])).join(" | "))
report("workflows configure no dependency cache action",
       workflow_texts.values.none? { |t| t.include?("actions/cache@") || t.match?(/^\s*cache:/) })

scaffold_doc = workflow_docs["scaffold.yml"] || {}
scaffold_on = scaffold_doc["on"] || scaffold_doc[true]
scaffold_jobs = scaffold_doc["jobs"] || {}
scaffold_matrix = scaffold_jobs.dig("scaffold-linux", "strategy", "matrix", "include") || []
scaffold_legs = scaffold_matrix.map { |e| [e["os"], e["ruby"]] }.sort
scaffold_macos_job = scaffold_jobs["scaffold-macos"] || {}
scaffold_macos_steps = Array(scaffold_macos_job["steps"])
scaffold_macos_rubies = scaffold_macos_steps.filter_map do |step|
  next unless step.is_a?(Hash) && step["uses"].to_s.start_with?("ruby/setup-ruby@")
  step.dig("with", "ruby-version").to_s
end.sort
scaffold_macos_run = scaffold_macos_steps.select { |s| s.is_a?(Hash) && s["run"].to_s.include?("tools/cruby_matrix_runner.rb") }
                               .map { |s| s["run"].to_s }.join("\n")
report("scaffold preserves CRuby 3.4.13/4.0.10/4.1.0 on parallel Linux and one consolidated macOS job",
       scaffold_legs == [
         ["ubuntu-24.04", "3.4.13"], ["ubuntu-24.04", "4.0.10"], ["ubuntu-24.04", "4.1.0"]
       ] &&
       scaffold_macos_job["runs-on"] == "macos-15" &&
       scaffold_macos_rubies == %w[3.4.13 4.0.10 4.1.0] &&
       scaffold_macos_run.include?("tools/cruby_matrix_runner.rb") &&
       scaffold_macos_run.scan(/--leg "/).size == 3,
       "linux=#{scaffold_legs.inspect} macos=#{scaffold_macos_rubies.inspect}")
release_text_early = workflow_texts["release-candidate.yml"].to_s
report("native and release verification cover CRuby 3.4.13/4.0.10/4.1.0 wire parity with the 74-case inventory",
       workflow_texts["native.yml"].to_s.include?("3.4.13=${RUBY_34};4.0.10=${RUBY_40};4.1.0=${RUBY_41}") &&
       release_text_early.include?("3.4.13=${RUBY_34};4.0.10=${RUBY_40};4.1.0=${RUBY_41}") &&
       workflow_texts["native.yml"].to_s.scan("docs/results/2026-12-30-aot-mcp-rename/evidence-inventory.json").size == 2 &&
       release_text_early.scan("docs/results/2026-12-30-aot-mcp-rename/evidence-inventory.json").size == 3 &&
       workflow_texts["native.yml"].to_s.include?("ruby-version: '4.1.0'") &&
       release_text_early.include?("ruby-version: '4.1.0'"))
build_host_fail_closed = lambda do |text, expected_steps|
  text.scan("Build and install pinned Spinel").size == expected_steps &&
    text.include?("ruby-version: '4.0.10'") &&
    text.include?('RUBY_40=$(which ruby)') &&
    text.scan('[ -n "$RUBY_40" ] || { echo "CRuby 4.0.10 build-host path is empty" >&2; exit 1; }').size == expected_steps &&
    text.scan('export PATH="$(dirname "$RUBY_40"):$PATH"').size == expected_steps &&
    text.scan("unset GEM_HOME GEM_PATH").size == expected_steps &&
    text.scan(%q{ruby -e 'abort "Spinel build host is #{RUBY_VERSION}, expected 4.0.10" unless RUBY_VERSION == "4.0.10"'}).size == expected_steps
end
report("native and release workflows retain a fail-closed CRuby 4.0.10 Spinel build host",
       build_host_fail_closed.call(workflow_texts["native.yml"].to_s, 1) &&
       build_host_fail_closed.call(release_text_early, 2))
report("scaffold preserves push-main/pull_request triggers and head-SHA dedup",
       scaffold_on.is_a?(Hash) && scaffold_on.key?("pull_request") &&
       scaffold_on.dig("push", "branches") == ["main"] &&
       scaffold_doc["concurrency"].to_s.include?("github.event.pull_request.head.sha || github.sha"))
scaffold_text = workflow_texts["scaffold.yml"]
report("scaffold runs required gem packaging/install checks and negative controls",
       scaffold_text.include?("tools/gem_package.rb build") &&
       scaffold_text.include?("tools/gem_install_test.rb") &&
       scaffold_text.include?("--allow-incomplete") &&
       scaffold_text.include?("test/cruby_only/gem_packaging_test.rb") &&
       scaffold_text.include?("test/cruby_only/gem_release_test.rb"))

native_doc = workflow_docs["native.yml"] || {}
native_on = native_doc["on"] || native_doc[true]
native_jobs = native_doc["jobs"] || {}
native_matrix = native_jobs.dig("native", "strategy", "matrix", "include") || []
native_targets = native_matrix.map { |e| [e["target"], e["os"], e["system"], e["machine"]] }.sort
report("native preserves #21 main/manual spend policy and two required target legs",
       native_on.is_a?(Hash) &&
       native_on.key?("workflow_dispatch") &&
       native_on.dig("push", "branches") == ["main"] &&
       native_on.dig("push", "paths-ignore") == ["docs/**"] &&
       native_targets == [
         ["darwin-arm64", "macos-15", "Darwin", "arm64"],
         ["linux-x86_64", "ubuntu-24.04", "Linux", "x86_64"]
       ],
       native_targets.inspect)
report("native preserves head-SHA concurrency dedup",
       native_doc["concurrency"].to_s.include?("github.event.pull_request.head.sha || github.sha"))
native_text = workflow_texts["native.yml"]
report("native records architecture, pins, source and candidate digests",
       native_text.include?("leg-identity.json") &&
       native_text.include?("spinel_pin.sh --commit") &&
       native_text.include?("tools/dist_name.sh") &&
       native_text.include?("\"system\"") && native_text.include?("\"machine\"") &&
       native_text.include?("\"source_git_commit\"") &&
       native_text.include?("\"sha256\"") && native_text.include?("\"binary_sha256\""))
report("native may not run on pull requests and uses no pull_request trigger",
       native_on.is_a?(Hash) && !native_on.key?("pull_request"))
report("native m3-readiness joins both new target artifact names",
       native_text.include?("cross-platform-darwin-arm64") &&
       native_text.include?("cross-platform-linux-x86_64") &&
       native_text.scan(/cross-platform-\$\{\{\s*matrix\.target\s*\}\}/).size >= 1)
quickstart_step = Array(native_jobs.dig("native", "steps")).find do |step|
  step.is_a?(Hash) && step["name"].to_s.include?("Fresh-checkout native quickstart")
end
quickstart_run = quickstart_step.is_a?(Hash) ? quickstart_step["run"].to_s : ""
report("native runs fresh-checkout documented quickstart commands on both target legs",
       quickstart_step &&
       quickstart_step["name"] == "Fresh-checkout native quickstart commands (README, #71/#98)" &&
       quickstart_run.include?("tools/native_quickstart_check.rb --require") &&
       quickstart_run.include?("--spinel") &&
       quickstart_run.include?(".tmp/evidence/native-quickstart.log") &&
       quickstart_run.include?("tee"))

release_doc = workflow_docs["release.yml"] || {}
release_on = release_doc["on"] || release_doc[true]
release_jobs = release_doc["jobs"] || {}
release_text = workflow_texts["release.yml"]
report("release promotion workflow is dispatch-only (no push/PR trigger)",
       release_on.is_a?(Hash) && release_on.keys == ["workflow_dispatch"] &&
       !release_doc.key?("pull_request") && !release_doc.key?("push"))
inputs = release_on.is_a?(Hash) ? release_on.dig("workflow_dispatch", "inputs") || {} : {}
mode_input = inputs["mode"] || {}
report("release promotion requires exact version/tag/source and previous-run candidate identity/digest",
       %w[version tag source_commit candidate_run_id candidate_artifact_name approval_digest].all? { |k| inputs[k].is_a?(Hash) && inputs[k]["required"] == true } &&
       mode_input["default"] == "dry-run" &&
       (mode_input["options"] || []) == %w[dry-run release-draft] &&
       inputs.key?("authorization"))
report("release promotion separates read-only validation from protected draft payload creation",
       release_jobs.dig("preflight", "permissions") == { "contents" => "read", "actions" => "read" } &&
       release_jobs.dig("staging-check", "permissions") == { "contents" => "read", "actions" => "read" } &&
       release_jobs.dig("publish-draft", "permissions") == { "contents" => "write", "actions" => "read" } &&
       release_jobs.dig("publish-draft", "environment") == "release")
report("release promotion consumes a previous candidate artifact without rebuilding or same-run staging",
       (release_jobs.dig("publish-draft", "needs") || []).sort == %w[preflight staging-check].sort &&
       release_jobs.dig("publish-draft", "if").to_s.include?("inputs.mode == 'release-draft'") &&
       release_jobs.dig("publish-draft", "if").to_s.include?("inputs.authorization != ''") &&
       release_text.include?("tools/release_candidate.rb validate-promotion") &&
       release_text.include?("tools/release_candidate.rb verify-staging") &&
       release_text.include?("ruby toolbox/tools/release_candidate.rb publish-draft") &&
       release_text.include?("args=(toolbox/tools/release_candidate.rb verify-staging") &&
       release_text.include?("ruby \"${args[@]}\"") &&
       !release_text.include?("args=(ruby toolbox/tools/release_candidate.rb verify-staging") &&
       release_text.include?("--execute") &&
       !release_text.include?("tools/release_build.rb") &&
       !release_text.include?("tools/release_promote.rb") &&
       !release_text.include?("tools/release_publish.rb") &&
       !release_text.include?("tools/gem_release.rb") &&
       !release_text.match?(/gem push|rubygems|npm publish|docker push/i))
report("workflows with tee'd required gates pin shell: bash (pipefail)",
       workflow_texts.all? do |name, text|
         next true unless text.include?("| tee")
         doc = workflow_docs[name]
         doc.is_a?(Hash) && doc.dig("defaults", "run", "shell") == "bash"
       end,
       workflow_texts.select { |_, text| text.include?("| tee") }
                      .reject { |name, _| workflow_docs.dig(name, "defaults", "run", "shell") == "bash" }
                      .keys.join(", "))

release_preflight_steps = Array(release_jobs.dig("preflight", "steps"))
release_publish_steps = Array(release_jobs.dig("publish-draft", "steps"))
release_preflight_gate = release_preflight_steps.find do |step|
  step.is_a?(Hash) && step["run"].to_s.include?("tools/release_environment_gate.rb")
end
release_publish_gate = release_publish_steps.find do |step|
  step.is_a?(Hash) && step["run"].to_s.include?("tools/release_environment_gate.rb")
end
gate_step_ok = lambda do |step, conditional:|
  step.is_a?(Hash) &&
    (!conditional || step["if"].to_s.include?("inputs.mode == 'release-draft'")) &&
    step.dig("env", "GH_TOKEN") == "${{ github.token }}" &&
    step.dig("env", "GITHUB_REPOSITORY") == "${{ github.repository }}" &&
    step["run"].to_s.include?("--environment release") &&
    step["run"].to_s.include?("--branch main") &&
    step["run"].to_s.include?("--reviewer shimpeiws")
end
report("release-draft preflight and publish-draft fail closed unless repository is public and release environment protected",
       gate_step_ok.call(release_preflight_gate, conditional: true) &&
       gate_step_ok.call(release_publish_gate, conditional: false) &&
       release_text.include?("tools/release_environment_gate.rb") &&
       release_text.include?("tools/release_candidate.rb publish-draft"))

rubygems_doc = workflow_docs["rubygems.yml"] || {}
rubygems_on = rubygems_doc["on"] || rubygems_doc[true]
rubygems_jobs = rubygems_doc["jobs"] || {}
rubygems_text = workflow_texts["rubygems.yml"]
candidate_text = workflow_texts["release-candidate.yml"]
report("RubyGems promotion workflow is dispatch-only (no push/tag/PR trigger)",
       rubygems_on.is_a?(Hash) && rubygems_on.keys == ["workflow_dispatch"] &&
       !rubygems_doc.key?("pull_request") && !rubygems_doc.key?("push"))
rg_inputs = rubygems_on.is_a?(Hash) ? rubygems_on.dig("workflow_dispatch", "inputs") || {} : {}
rg_mode = rg_inputs["mode"] || {}
report("RubyGems promotion requires exact version/tag/source and previous-run candidate identity/digest",
       %w[version tag source_commit candidate_run_id candidate_artifact_name approval_digest].all? { |k| rg_inputs[k].is_a?(Hash) && rg_inputs[k]["required"] == true } &&
       rg_mode["default"] == "dry-run" &&
       (rg_mode["options"] || []) == %w[dry-run rubygems-publish] &&
       rg_inputs.key?("authorization"))
report("RubyGems promotion separates read-only validation from protected OIDC publication",
       rubygems_jobs.dig("preflight", "permissions") == { "contents" => "read", "actions" => "read" } &&
       rubygems_jobs.dig("staging-check", "permissions") == { "contents" => "read", "actions" => "read" } &&
       rubygems_jobs.dig("publish-gem", "permissions") == { "contents" => "read", "actions" => "read", "id-token" => "write" } &&
       rubygems_jobs.dig("publish-gem", "environment") == "release")
report("RubyGems publication consumes previous candidate staging and retains OIDC Trusted Publishing identity",
       (rubygems_jobs.dig("publish-gem", "needs") || []).sort == %w[preflight staging-check].sort &&
       rubygems_jobs.dig("publish-gem", "if").to_s.include?("inputs.mode == 'rubygems-publish'") &&
       rubygems_jobs.dig("publish-gem", "if").to_s.include?("inputs.authorization != ''") &&
       rubygems_text.include?("tools/release_candidate.rb validate-promotion") &&
       rubygems_text.include?("tools/release_candidate.rb verify-staging") &&
       rubygems_text.include?("ruby toolbox/tools/release_candidate.rb rubygems-publish") &&
       rubygems_text.include?("args=(toolbox/tools/release_candidate.rb verify-staging") &&
       rubygems_text.include?("ruby \"${args[@]}\"") &&
       !rubygems_text.include?("args=(ruby toolbox/tools/release_candidate.rb verify-staging") &&
       rubygems_text.include?("rubygems/configure-rubygems-credentials@c6ca7f4bac0e29c9bde8eeae0a0a986b27efa05f") &&
       rubygems_text.include?("--execute") &&
       rubygems_text.include?("EXPECTED_REPOSITORY: ttbc-dev/aot_mcp") &&
       !rubygems_text.include?("tools/gem_release.rb stage") &&
       !rubygems_text.include?("tools/gem_install_test.rb"))
report("release candidate workflow builds both channels with required CRuby matrix/oracle and stages one approval package",
       candidate_text.include?("ruby toolbox/tools/release_candidate.rb validate") &&
       candidate_text.include?("ruby toolbox/tools/release_candidate.rb stage") &&
       candidate_text.include?("tools/gem_package.rb build") &&
       candidate_text.include?("tools/gem_install_test.rb") &&
       candidate_text.include?("tools/release_build.rb") &&
       candidate_text.include?("tools/release_promote.rb") &&
       candidate_text.include?("--enable-frozen-string-literal") &&
       candidate_text.include?("test/cruby_only/gem_packaging_test.rb") &&
       candidate_text.include?("test/cruby_only/gem_release_test.rb") &&
       candidate_text.include?("test/cruby_only/release_candidate_test.rb") &&
       candidate_text.include?("release-candidate-${{ github.run_id }}-${{ github.run_attempt }}") &&
       candidate_text.include?("retention-days: 14") &&
       candidate_text.include?("release-candidate-native-${{ github.run_id }}-${{ github.run_attempt }}") &&
       candidate_text.include?("release-candidate-gem-${{ github.run_id }}-${{ github.run_attempt }}") &&
       candidate_text.scan("--allow-existing-tag-mismatch").size >= 4 &&
       candidate_text.include?("--candidate-override"))
report("release candidate workflow installs pinned SDK harness dependency for all target rubies and passes sdk-lib",
       candidate_text.include?(%q{env -u GEM_HOME -u GEM_PATH PATH="$(dirname "$ruby"):$PATH" gem install "$(./tools/sdk_pin.sh --gem-name)" -v "$(./tools/sdk_pin.sh --gem-version)" --no-document}) &&
       candidate_text.include?(%q{for ruby in "$RUBY_34" "$RUBY_41" "$RUBY_40"; do}) &&
       candidate_text.scan(%q{--sdk-lib "$HOME/.local/src/ruby-sdk/lib"}).size == 3)

# ---------------------------------------------------------------------
# 1b. Release environment gate negative/positive controls
# ---------------------------------------------------------------------

puts "== release_environment_gate.rb public/protected environment controls =="
Dir.mktmpdir("release-env-gate") do |dir|
  repo_json = File.join(dir, "repo.json")
  env_json = File.join(dir, "env.json")
  policies_json = File.join(dir, "policies.json")
  fake_gh = File.join(dir, "gh")
  File.write(fake_gh, <<~SH)
    #!/bin/sh
    case "$2" in
      repos/ttbc-dev/fixture) cat #{Shellwords.escape(repo_json)} ;;
      repos/ttbc-dev/fixture/environments/release) cat #{Shellwords.escape(env_json)} ;;
      repos/ttbc-dev/fixture/environments/release/deployment-branch-policies) cat #{Shellwords.escape(policies_json)} ;;
      *) echo "unexpected api path: $2" >&2; exit 1 ;;
    esac
  SH
  File.chmod(0o755, fake_gh)
  good_repo = { "private" => false, "visibility" => "public" }
  good_env = {
    "name" => "release",
    "can_admins_bypass" => false,
    "protection_rules" => [
      {
        "type" => "required_reviewers",
        "prevent_self_review" => false,
        "reviewers" => [{ "type" => "User", "reviewer" => { "login" => "shimpeiws" } }]
      }
    ],
    "deployment_branch_policy" => {
      "protected_branches" => false, "custom_branch_policies" => true
    }
  }
  good_policies = {
    "total_count" => 1,
    "branch_policies" => [{ "id" => 1, "name" => "main", "type" => "branch" }]
  }
  write_docs = lambda do |repo_doc: good_repo, env_doc: good_env, policies_doc: good_policies|
    File.write(repo_json, JSON.pretty_generate(repo_doc))
    File.write(env_json, JSON.pretty_generate(env_doc))
    File.write(policies_json, JSON.pretty_generate(policies_doc))
  end
  run_gate = lambda do |repository: "ttbc-dev/fixture"|
    run_tool("tools/release_environment_gate.rb",
             "--repository", repository, "--gh", fake_gh)
  end
  gate_positive = lambda do
    write_docs.call
    out, err, st = run_gate.call
    [st.success? && out.include?("release-environment-gate: PASS"), (err + out).lines.first&.strip]
  end

  ok, detail = gate_positive.call
  report("environment gate accepts public repo + protected release environment + main policy",
         ok, detail)

  env_wait_zero = JSON.parse(JSON.generate(good_env))
  env_wait_zero["protection_rules"] << { "type" => "wait_timer", "wait_timer" => 0 }
  write_docs.call(env_doc: env_wait_zero)
  out, err, st = run_gate.call
  report("environment gate accepts wait_timer protection rule with value 0",
         st.success? && out.include?("release-environment-gate: PASS"), (err + out).lines.first&.strip)

  env_wait_nonzero = JSON.parse(JSON.generate(good_env))
  env_wait_nonzero["protection_rules"] << { "type" => "wait_timer", "wait_timer" => 30 }
  write_docs.call(env_doc: env_wait_nonzero)
  _o, err, st = run_gate.call
  report("environment gate rejects wait_timer protection rule with nonzero value",
         !st.success? && err.include?("wait_timer"), err.lines.first&.strip)

  write_docs.call(repo_doc: good_repo.merge("private" => true, "visibility" => "private"))
  _o, err, st = run_gate.call
  report("environment gate rejects private repository (private-period release-draft prohibition)",
         !st.success? && err.include?("is private"), err.lines.first&.strip)

  env_no_rules = JSON.parse(JSON.generate(good_env)); env_no_rules["protection_rules"] = []
  write_docs.call(env_doc: env_no_rules)
  _o, err, st = run_gate.call
  report("environment gate rejects environment without protection rules",
         !st.success? && err.include?("no protection_rules"), err.lines.first&.strip)

  env_bypass = JSON.parse(JSON.generate(good_env)); env_bypass["can_admins_bypass"] = true
  write_docs.call(env_doc: env_bypass)
  _o, err, st = run_gate.call
  report("environment gate rejects admin-bypass environment",
         !st.success? && err.include?("can_admins_bypass"), err.lines.first&.strip)

  env_wrong_reviewer = JSON.parse(JSON.generate(good_env))
  env_wrong_reviewer["protection_rules"][0]["reviewers"][0]["reviewer"]["login"] = "other"
  write_docs.call(env_doc: env_wrong_reviewer)
  _o, err, st = run_gate.call
  report("environment gate rejects wrong required reviewer",
         !st.success? && err.include?("required reviewer"), err.lines.first&.strip)

  env_self_review = JSON.parse(JSON.generate(good_env))
  env_self_review["protection_rules"][0]["prevent_self_review"] = true
  write_docs.call(env_doc: env_self_review)
  _o, err, st = run_gate.call
  report("environment gate rejects prevent_self_review=true for the sole maintainer",
         !st.success? && err.include?("prevent_self_review"), err.lines.first&.strip)

  env_branch_policy = JSON.parse(JSON.generate(good_env))
  env_branch_policy["deployment_branch_policy"] = {
    "protected_branches" => true, "custom_branch_policies" => false
  }
  write_docs.call(env_doc: env_branch_policy)
  _o, err, st = run_gate.call
  report("environment gate rejects non-custom/protected deployment branch policy",
         !st.success? && err.include?("deployment_branch_policy"), err.lines.first&.strip)

  bad_policies = JSON.parse(JSON.generate(good_policies))
  bad_policies["branch_policies"][0]["name"] = "develop"
  write_docs.call(policies_doc: bad_policies)
  _o, err, st = run_gate.call
  report("environment gate rejects wrong deployment branch policy",
         !st.success? && err.include?("deployment branch policies"), err.lines.first&.strip)

  write_docs.call
  _o, err, st = run_gate.call(repository: "ttbc-dev/missing")
  report("environment gate fails closed when GitHub API access fails",
         !st.success? && err.include?("gh api"), err.lines.first&.strip)
end

# ---------------------------------------------------------------------
# 2. Fixture helpers for release build/promote/publish controls
# ---------------------------------------------------------------------

def copy_legal_files(repo)
  %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.dist.txt].each do |rel|
    FileUtils.cp(File.join(TEST_ROOT, rel), File.join(repo, rel))
  end
  FileUtils.mkdir_p(File.join(repo, "licenses"))
  Dir.glob(File.join(TEST_ROOT, "licenses/*.txt")).sort.each do |src|
    FileUtils.cp(src, File.join(repo, "licenses", File.basename(src)))
  end
end

def create_fixture_repo(dir, version: "0.0.0", tag: "v0.0.0")
  repo = File.join(dir, "repo")
  FileUtils.mkdir_p(File.join(repo, "lib/aot_mcp"))
  FileUtils.mkdir_p(File.join(repo, "examples/stdio_server/tools"))
  FileUtils.mkdir_p(File.join(repo, "test"))
  FileUtils.mkdir_p(File.join(repo, "docs/pins"))
  FileUtils.mkdir_p(File.join(repo, "docs/release-notes"))
  File.write(File.join(repo, "lib/aot_mcp/version.rb"),
             "module AotMCP\n  VERSION = \"#{version}\"\nend\n")
  File.write(File.join(repo, "lib/aot_mcp.rb"), "# fixture library\n")
  File.write(File.join(repo, "lib/aot_mcp/helper.rb"), "# fixture helper\n")
  File.write(File.join(repo, "examples/stdio_server.rb"), "# fixture server\n")
  File.write(File.join(repo, "examples/stdio_server/tools/echo_tool.rb"), "# fixture tool\n")
  File.write(File.join(repo, "examples/stdio_server/session.jsonl"), "{\"fixture\":true}\n")
  File.write(File.join(repo, "test/a_test.rb"), "# fixture test\n")
  File.write(File.join(repo, "test/b_test.rb"), "# fixture test\n")
  FileUtils.cp(File.join(TEST_ROOT, "docs/pins/toolchain.json"),
               File.join(repo, "docs/pins/toolchain.json"))
  copy_legal_files(repo)
  File.write(File.join(repo, "docs/release-notes", "#{tag}.md"),
             "# Release notes #{tag}\n\nFixture release notes.\n")
  _, e1, s1 = git_run(repo, "init", "-q")
  raise "fixture git init failed: #{e1}" unless s1.success?
  _, e2, s2 = git_run(repo, "add", "-A")
  raise "fixture git add failed: #{e2}" unless s2.success?
  _, e3, s3 = git_run(repo, "commit", "-q", "-m", "fixture files")
  raise "fixture first commit failed: #{e3}" unless s3.success?
  parent, _, sp = git_run(repo, "rev-parse", "HEAD")
  raise "fixture first rev-parse failed" unless sp.success?
  _, e4, s4 = git_run(repo, "commit", "--allow-empty", "-q", "-m", "reviewed candidate")
  raise "fixture reviewed commit failed: #{e4}" unless s4.success?
  commit, _, sc = git_run(repo, "rev-parse", "HEAD")
  raise "fixture second rev-parse failed" unless sc.success?
  commit = commit.strip
  parent = parent.strip
  _, e5, s5 = git_run(repo, "tag", tag, commit)
  raise "fixture tag failed: #{e5}" unless s5.success?
  {
    repo: repo, commit: commit, parent_commit: parent,
    version: version, tag: tag,
    pins: DistCandidate.expected_pins(File.join(repo, "docs/pins/toolchain.json"))
  }
end

def build_fixture_package(info, target_label, out_dir, mutate_package: nil,
                          compile_command: HOST_COMPILE_COMMAND)
  spec = ReleaseBuild::TARGETS[target_label]
  version = info[:version]
  pins = info[:pins]
  name = "mcp-example-server-#{version}-#{spec['os']}-#{spec['arch']}"
  parent = File.join(out_dir, "pkg-#{target_label}")
  staging = File.join(parent, name)
  FileUtils.mkdir_p(File.join(staging, "bin"))
  FileUtils.mkdir_p(File.join(staging, "examples/stdio_server/tools"))
  FileUtils.mkdir_p(File.join(staging, "licenses"))
  FileUtils.cp_r(File.join(info[:repo], "lib/."), File.join(staging, "lib"))
  FileUtils.cp(File.join(info[:repo], "examples/stdio_server.rb"),
               File.join(staging, "examples/stdio_server.rb"))
  Dir.glob(File.join(info[:repo], "examples/stdio_server/tools/*.rb")).each do |src|
    FileUtils.cp(src, File.join(staging, "examples/stdio_server/tools", File.basename(src)))
  end
  FileUtils.cp(File.join(info[:repo], "examples/stdio_server/session.jsonl"),
               File.join(staging, "examples/session.jsonl"))
  binary = File.join(staging, "bin/mcp-example-server")
  File.write(binary, "fake-#{target_label}-binary\n")
  File.chmod(0o755, binary)
  copy_legal_files(staging)
  # README.dist.txt is staged as README.txt, not as an extra package file
  # (matches the canonical product layout enforced by inspect_package.sh).
  FileUtils.rm_f(File.join(staging, "README.dist.txt"))
  FileUtils.cp(File.join(TEST_ROOT, "README.dist.txt"), File.join(staging, "README.txt"))
  bin_sha = sha256_file(binary)
  bin_bytes = File.size(binary)
  tree_sha = ReleaseBuild.source_tree_sha256(staging)
  pin_commit = pins["spinel_commit"]
  pin_ref = pins["spinel_ref"]
  pin_short = pin_commit[0, 8]
  file_type = target_label == "darwin-arm64" ?
    "Mach-O 64-bit executable arm64" : "ELF 64-bit LSB executable, x86-64"
  manifest = {
    "schema" => "aot_mcp-dist-manifest/1",
    "kind" => "build",
    "recorded_at" => "2026-12-26T00:00:00Z",
    "artifact" => {
      "name" => name, "version" => version,
      "version_source" => "lib/aot_mcp/version.rb AotMCP::VERSION"
    },
    "source" => {
      "git_commit" => info[:commit], "tree_clean" => true,
      "server_source" => "examples/stdio_server.rb",
      "library_sources" => "lib/**/*.rb",
      "source_tree_sha256" => tree_sha
    },
    "toolchain" => {
      "pin_ref" => pin_ref, "pin_commit" => pin_commit,
      "resolved_bin" => "~/.local/spinel-#{pin_ref}/bin/spinel",
      "resolved_bin_sha256" => "a" * 64,
      "version_output" => "spinel unreleased (#{pin_short}) [fake cc]",
      "compile_command" => compile_command
    },
    "target" => { "os" => spec["os"], "arch" => spec["arch"], "file_type" => file_type },
    "pins" => {
      "protocol_revision" => pins["protocol_revision"],
      "cruby_development" => pins["cruby_development"],
      "cruby_minimum_series" => pins["cruby_minimum_series"],
      "spinel_commit" => pin_commit
    },
    "binary_sha256" => bin_sha
  }
  write_json(File.join(staging, "manifest.json"), manifest)
  mutate_package.call(staging) if mutate_package
  tarball = File.join(out_dir, "#{name}.tar.gz")
  _, terr, tst = Open3.capture3("tar", "-czf", tarball, "-C", parent, name)
  raise "fixture tar failed: #{terr}" unless tst.success?
  {
    target: target_label, spec: spec, name: name, archive_name: File.basename(tarball),
    path: tarball, bytes: File.size(tarball), tar_sha: sha256_file(tarball),
    binary_sha: bin_sha, binary_bytes: bin_bytes,
    tree_sha: tree_sha, manifest: manifest,
    build_command: manifest.dig("toolchain", "compile_command")
  }
end

def make_candidate_doc(pkg, info)
  {
    "schema" => DistCandidate::SCHEMA,
    "kind" => "candidate",
    "recorded_at" => "2026-12-26T00:00:00Z",
    "platform" => { "system" => pkg[:spec]["system"], "machine" => pkg[:spec]["machine"] },
    "version" => info[:version],
    "pins" => info[:pins],
    "build_command" => ReleaseBuild.portable_build_command(pkg[:build_command]),
    "source_git_commit" => info[:commit],
    "artifact_source_git_commit" => info[:commit],
    "artifact_source_tree_sha256" => pkg[:tree_sha],
    "artifact" => {
      "tarball" => pkg[:archive_name],
      "tarball_sha256" => pkg[:tar_sha],
      "tarball_bytes" => pkg[:bytes],
      "binary_sha256" => pkg[:binary_sha],
      "binary_bytes" => pkg[:binary_bytes]
    }
  }
end

def check_entries(pkg, info, status: "PASS")
  ReleasePromote::REQUIRED_VERIFICATION_CHECKS.map do |name|
    {
      "name" => name,
      "status" => status,
      "verified_tarball_sha256" => pkg[:tar_sha],
      "verified_binary_sha256" => pkg[:binary_sha],
      "verified_source_tree_sha256" => pkg[:tree_sha],
      "verified_source_git_commit" => info[:commit]
    }
  end
end

def make_verification_doc(pkg, info, candidate_sha, checks: check_entries(pkg, info))
  {
    "schema" => DistCandidate::SCHEMA,
    "kind" => "verification",
    "recorded_at" => "2026-12-26T00:00:00Z",
    "platform" => { "system" => pkg[:spec]["system"], "machine" => pkg[:spec]["machine"] },
    "version" => info[:version],
    "pins" => info[:pins],
    "build_command" => pkg[:build_command],
    "source_git_commit" => info[:commit],
    "artifact_source_git_commit" => info[:commit],
    "artifact_source_tree_sha256" => pkg[:tree_sha],
    "artifact" => {
      "tarball" => pkg[:archive_name],
      "tarball_sha256" => pkg[:tar_sha],
      "tarball_bytes" => pkg[:bytes],
      "binary_sha256" => pkg[:binary_sha],
      "binary_bytes" => pkg[:binary_bytes]
    },
    "integrity" => {
      "tarball_sha256_before" => pkg[:tar_sha],
      "tarball_sha256_after" => pkg[:tar_sha],
      "binary_sha256_before" => pkg[:binary_sha],
      "binary_sha256_after" => pkg[:binary_sha],
      "source_tree_sha256_before" => pkg[:tree_sha],
      "source_tree_sha256_after" => pkg[:tree_sha],
      "unchanged" => true
    },
    "candidate_manifest" => { "path" => "candidate-manifest.json", "sha256" => candidate_sha },
    "required" => true,
    "checks" => checks
  }
end

def make_aggregate_doc(pkg, info, inventory_sha, cases)
  {
    "schema" => "aot_mcp-evidence-report/1",
    "kind" => "aggregate",
    "verdict" => "PASS",
    "candidate" => {
      "tarball_sha256" => pkg[:tar_sha],
      "binary_sha256" => pkg[:binary_sha],
      "source_tree_sha256" => pkg[:tree_sha],
      "artifact_source_git_commit" => info[:commit],
      "version" => info[:version],
      "platform_system" => pkg[:spec]["system"],
      "platform_machine" => pkg[:spec]["machine"],
      "pins" => info[:pins]
    },
    "inventory" => {
      "path" => "inventory.json",
      "sha256" => inventory_sha,
      "required" => cases.sort,
      "optional" => []
    },
    "checks" => cases.map do |name|
      {
        "name" => name, "gate" => "verification", "status" => "PASS",
        "report" => "verification-manifest.json",
        "verified_tarball_sha256" => pkg[:tar_sha],
        "verified_binary_sha256" => pkg[:binary_sha],
        "verified_source_tree_sha256" => pkg[:tree_sha],
        "verified_source_git_commit" => info[:commit]
      }
    end
  }
end

def make_native_doc(pkg, info, entries)
  {
    "schema" => "aot_mcp-native-test-report/1",
    "kind" => "gate",
    "status" => "PASS",
    "verdict" => "PASS",
    "platform" => { "system" => pkg[:spec]["system"], "machine" => pkg[:spec]["machine"] },
    "pins" => info[:pins],
    "source_git_commit" => info[:commit],
    "source_tree_sha256" => pkg[:tree_sha],
    "compiler" => { "version" => "spinel unreleased (#{info[:pins]['spinel_commit'][0, 8]}) [fake cc]" },
    "entries_discovered" => entries.size,
    "cases" => entries.to_h { |e| [e, "PASS"] },
    "failures" => [],
    "exit_status" => 0
  }
end

def prepare_fixture(dir, package_mutator: nil, compile_command: HOST_COMPILE_COMMAND)
  info = create_fixture_repo(dir)
  artifacts_dir = File.join(dir, "artifacts")
  evidence_dir = File.join(dir, "evidence")
  targets = {}
  entries = TestDiscovery.entries(info[:repo])
  cases = ReleasePromote::REQUIRED_VERIFICATION_CHECKS
  inventory_path = File.join(dir, "inventory.json")
  write_json(inventory_path, {
    "schema" => "aot_mcp-evidence-inventory/1",
    "cases" => cases.map { |name| { "name" => name, "required" => true } }
  })
  inventory_sha = sha256_file(inventory_path)
  ReleaseBuild::TARGET_ORDER.each do |label|
    pkg = build_fixture_package(info, label, File.join(artifacts_dir, label),
                                mutate_package: package_mutator,
                                compile_command: compile_command)
    target_dir = File.join(artifacts_dir, label)
    FileUtils.mkdir_p(target_dir)
    candidate_path = write_json(File.join(target_dir, "candidate-manifest.json"),
                                make_candidate_doc(pkg, info))
    candidate_sha = sha256_file(candidate_path)
    target_ev = File.join(evidence_dir, label)
    FileUtils.mkdir_p(target_ev)
    write_json(File.join(target_ev, "verification-manifest.json"),
               make_verification_doc(pkg, info, candidate_sha))
    write_json(File.join(target_ev, "aggregate.json"),
               make_aggregate_doc(pkg, info, inventory_sha, cases))
    write_json(File.join(target_ev, "native-report.json"),
               make_native_doc(pkg, info, entries))
    targets[label] = {
      artifact: pkg[:path],
      candidate: candidate_path,
      verification: File.join(target_ev, "verification-manifest.json"),
      aggregate: File.join(target_ev, "aggregate.json"),
      native_report: File.join(target_ev, "native-report.json")
    }
  end
  readiness_path = File.join(dir, "readiness", "m3-readiness-report.json")
  FileUtils.mkdir_p(File.dirname(readiness_path))
  out, err, st = run_tool(
    "tools/m3_readiness_gate.rb",
    "--repo", info[:repo],
    "--inventory", inventory_path,
    "--target", "darwin-arm64=#{targets['darwin-arm64'][:aggregate]},#{targets['darwin-arm64'][:native_report]}",
    "--target", "linux-x86_64=#{targets['linux-x86_64'][:aggregate]},#{targets['linux-x86_64'][:native_report]}",
    "--out", readiness_path,
    "--require"
  )
  raise "fixture readiness gate failed: #{out}#{err}" unless st.success? && File.file?(readiness_path)

  {
    info: info, repo: info[:repo], commit: info[:commit], parent_commit: info[:parent_commit],
    version: info[:version], tag: info[:tag], pins: info[:pins],
    inventory: inventory_path, readiness: readiness_path,
    targets: targets, staging: File.join(dir, "staging")
  }
end

def clone_fixture(base, dest, base_fx)
  FileUtils.mkdir_p(dest)
  Dir.children(base).each do |child|
    FileUtils.cp_r(File.join(base, child), File.join(dest, child))
  end
  targets = ReleaseBuild::TARGET_ORDER.to_h do |label|
    name = ReleaseBuild.expected_artifact_name(base_fx[:version], label)
    [label, {
      artifact: File.join(dest, "artifacts", label, name),
      candidate: File.join(dest, "artifacts", label, "candidate-manifest.json"),
      verification: File.join(dest, "evidence", label, "verification-manifest.json"),
      aggregate: File.join(dest, "evidence", label, "aggregate.json"),
      native_report: File.join(dest, "evidence", label, "native-report.json")
    }]
  end
  {
    info: base_fx[:info].merge(repo: File.join(dest, "repo")),
    repo: File.join(dest, "repo"), commit: base_fx[:commit],
    parent_commit: base_fx[:parent_commit], version: base_fx[:version],
    tag: base_fx[:tag], pins: base_fx[:pins],
    inventory: File.join(dest, "inventory.json"),
    readiness: File.join(dest, "readiness", "m3-readiness-report.json"),
    targets: targets, staging: File.join(dest, "staging")
  }
end

def promote_args(fx, mode: "dry-run", tag: nil, source_commit: nil, staging: nil,
                 omit: [], replace: {}, require_tag: false)
  args = [
    "--repo", fx[:repo],
    "--version", fx[:version],
    "--tag", tag || fx[:tag],
    "--source-commit", source_commit || fx[:commit],
    "--mode", mode,
    "--readiness", fx[:readiness],
    "--inventory", fx[:inventory],
    "--staging", staging || fx[:staging]
  ]
  args << "--require-tag" if require_tag
  ReleaseBuild::TARGET_ORDER.each do |label|
    next if omit.include?("all") || omit.include?(label)
    paths = fx[:targets][label].merge(replace[label] || {})
    args += [
      "--artifact", "#{label}=#{paths[:artifact]}",
      "--candidate", "#{label}=#{paths[:candidate]}",
      "--verification", "#{label}=#{paths[:verification]}",
      "--aggregate", "#{label}=#{paths[:aggregate]}",
      "--native-report", "#{label}=#{paths[:native_report]}"
    ]
  end
  args
end

def expect_promote_failure(label, args, expect_text = nil)
  out, err, st = run_tool("tools/release_promote.rb", *args)
  text = out + err
  ok = !st.success? && (expect_text.nil? || text.include?(expect_text))
  report("promote rejects #{label}", ok, text.lines.first&.strip)
end

def expect_publish_failure(label, args, env: {}, expect_text: nil)
  out, err, st = run_tool("tools/release_publish.rb", *args, env: env)
  text = out + err
  ok = !st.success? && (expect_text.nil? || text.include?(expect_text))
  report("publish rejects #{label}", ok, text.lines.first&.strip)
end

# ---------------------------------------------------------------------
# 3. Release build candidate manifest and input gates
# ---------------------------------------------------------------------

puts "== release_build.rb candidate manifest and input gates =="
Dir.mktmpdir("release-automation-test") do |tmp|
  base_dir = File.join(tmp, "base")
  base_fx = prepare_fixture(base_dir)
  host_target = begin
    host = ReleaseBuild.host_platform
    ReleaseBuild.target_for_host(host)
  rescue ReleaseBuild::Error
    nil
  end

  if host_target.nil?
    report("release_build positive control requires a supported host target", false,
           "unsupported host #{ReleaseBuild.host_platform.inspect}")
  else
    build_dir = File.join(tmp, "build-case")
    fx = clone_fixture(base_dir, build_dir, base_fx)
    pkg_path = fx[:targets][host_target][:artifact]
    out_manifest = File.join(build_dir, "candidate-out.json")
    checksums = File.join(build_dir, "SHA256SUMS")
    out, err, st = run_tool(
      "tools/release_build.rb",
      "--repo", fx[:repo], "--tarball", pkg_path,
      "--version", fx[:version], "--tag", fx[:tag],
      "--source-commit", fx[:commit], "--target", host_target,
      "--out", out_manifest, "--checksums-out", checksums
    )
    doc = (JSON.parse(File.read(out_manifest)) rescue nil)
    report("release_build positive control emits bound candidate manifest/checksums",
           st.success? && doc.is_a?(Hash) &&
           doc["kind"] == "candidate" &&
           doc["schema"] == "aot_mcp-dist-manifest/1" &&
           doc.dig("platform", "system") == ReleaseBuild::TARGETS[host_target]["system"] &&
           doc.dig("platform", "machine") == ReleaseBuild::TARGETS[host_target]["machine"] &&
           doc["source_git_commit"] == fx[:commit] &&
           doc["artifact_source_git_commit"] == fx[:commit] &&
           doc["pins"] == fx[:pins] &&
           doc["build_command"] == PORTABLE_COMPILE_COMMAND &&
           doc.dig("artifact", "tarball_sha256") == sha256_file(pkg_path) &&
           File.read(checksums).strip == "#{sha256_file(pkg_path)}  #{File.basename(pkg_path)}",
           err.lines.first&.strip)

    # Preflight validate-only succeeds and rejects mismatches.
    out, err, st = run_tool("tools/release_build.rb", "--validate-only",
                            "--repo", fx[:repo], "--version", fx[:version],
                            "--tag", fx[:tag], "--source-commit", fx[:commit])
    report("release_build preflight accepts exact version/tag/commit", st.success?, err.lines.first&.strip)

    expect_build_failure = lambda do |label, args, expect_text|
      out, err, st = run_tool("tools/release_build.rb", *args)
      text = out + err
      ok = !st.success? && text.include?(expect_text)
      report("release_build rejects #{label}", ok, text.lines.first&.strip)
    end

    stale = File.join(build_dir, "stale-candidate.json")
    File.write(stale, "{\"stale\":true}\n")
    base_build_args = [
      "--repo", fx[:repo], "--tarball", pkg_path,
      "--version", fx[:version], "--tag", fx[:tag],
      "--source-commit", fx[:commit], "--target", host_target,
      "--out", stale
    ]
    expect_build_failure.call(
      "mismatched tag/version",
      ["--repo", fx[:repo], "--tarball", pkg_path,
       "--version", fx[:version], "--tag", "v9.9.9",
       "--source-commit", fx[:commit], "--target", host_target, "--out", stale],
      "mismatched tag/version"
    )
    report("release_build removes stale output on failure", !File.exist?(stale))
    expect_build_failure.call(
      "mismatched source commit",
      ["--repo", fx[:repo], "--tarball", pkg_path,
       "--version", fx[:version], "--tag", fx[:tag],
       "--source-commit", "0" * 40, "--target", host_target, "--out", stale],
      "mismatched tag/commit"
    )
    other_target = ReleaseBuild::TARGET_ORDER.find { |t| t != host_target }
    expect_build_failure.call(
      "wrong host platform target",
      ["--repo", fx[:repo], "--tarball", pkg_path,
       "--version", fx[:version], "--tag", fx[:tag],
       "--source-commit", fx[:commit], "--target", other_target, "--out", stale],
      "does not match actual host architecture"
    )
    expect_build_failure.call(
      "missing archive",
      ["--repo", fx[:repo], "--tarball", File.join(build_dir, "absent.tar.gz"),
       "--version", fx[:version], "--tag", fx[:tag],
       "--source-commit", fx[:commit], "--target", host_target, "--out", stale],
      "absent"
    )

    # Existing tag pointing at the wrong commit is refused.
    tag_repo = File.join(tmp, "tag-wrong-repo")
    tag_fx = clone_fixture(base_dir, tag_repo, base_fx)
    _, terr, tst = git_run(tag_fx[:repo], "tag", "-f", tag_fx[:tag], tag_fx[:parent_commit])
    raise "fixture tag move failed: #{terr}" unless tst.success?
    expect_build_failure.call(
      "existing tag pointing to another commit",
      ["--repo", tag_fx[:repo], "--tarball", tag_fx[:targets][host_target][:artifact],
       "--version", tag_fx[:version], "--tag", tag_fx[:tag],
       "--source-commit", tag_fx[:commit], "--target", host_target, "--out", stale],
      "existing tag"
    )

    # Argument parsing errors must still clear pre-existing outputs.
    stale_out = File.join(build_dir, "parse-stale-candidate.json")
    stale_sums = File.join(build_dir, "parse-stale-SHA256SUMS")
    parse_error_cleared = [
      ["unknown argument", ["--unknown-option"]],
      ["missing option value", ["--source-commit"]]
    ].all? do |_label, tail|
      File.write(stale_out, "{\"stale\":true}\n")
      File.write(stale_sums, "stale\n")
      _out, _err, status = run_tool(
        "tools/release_build.rb",
        "--out", stale_out, "--checksums-out", stale_sums, *tail
      )
      !status.success? && !File.exist?(stale_out) && !File.exist?(stale_sums)
    end
    report("release_build clears stale outputs when argument parsing fails",
           parse_error_cleared)

    # A literal "~" in --out must resolve like the later output/cleanup
    # code (cwd-relative), not expand into HOME during pre-parse cleanup.
    tilde_dir = File.join(tmp, "tilde-out-case")
    tilde_home = File.join(tilde_dir, "home")
    tilde_cwd = File.join(tilde_dir, "cwd")
    literal_tilde_out = File.join(tilde_cwd, "~", ".ssh", "authorized_keys")
    expanded_home_out = File.join(tilde_home, ".ssh", "authorized_keys")
    [literal_tilde_out, expanded_home_out].each do |path|
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "stale\n")
    end
    _out, _err, tilde_status = run_tool(
      "tools/release_build.rb",
      "--out", "~/.ssh/authorized_keys", "--unknown-option",
      env: { "HOME" => tilde_home }, chdir: tilde_cwd
    )
    report("release_build pre-parse cleanup resolves --out consistently without tilde expansion",
           !tilde_status.success? && !File.exist?(literal_tilde_out) && File.exist?(expanded_home_out))

    # A removal failure must be reported instead of being swallowed by
    # FileUtils force semantics; a directory path cannot be unlinked.
    unremovable_out_dir = File.join(build_dir, "stale-output-directory")
    unremovable_checksums = File.join(build_dir, "stale-output-checksums")
    FileUtils.mkdir_p(unremovable_out_dir)
    File.write(unremovable_checksums, "stale\n")
    out, err, unremovable_status = run_tool(
      "tools/release_build.rb",
      "--out", unremovable_out_dir, "--checksums-out", unremovable_checksums,
      "--unknown-option"
    )
    report("release_build fails closed when stale output cannot be removed",
           !unremovable_status.success? &&
           (out + err).include?("cannot remove stale output") &&
           File.directory?(unremovable_out_dir) && !File.exist?(unremovable_checksums),
           (out + err).lines.first&.strip)

    # A malformed option before --out must not make the raw scanner treat
    # the following flag token as a real --out cleanup target.
    malformed_victim = File.join(build_dir, "malformed-flag-victim.txt")
    malformed_cleared = [
      [["--repo", "--out", malformed_victim], "--repo requires a value"],
      [["--unknown-option", "--out", malformed_victim], "unknown argument --unknown-option"]
    ].all? do |args, want|
      File.write(malformed_victim, "keep\n")
      out, err, status = run_tool("tools/release_build.rb", *args)
      !status.success? && File.file?(malformed_victim) && (out + err).include?(want)
    end
    report("release_build pre-parse cleanup ignores tokens after malformed option",
           malformed_cleared)
  end

  # Package missing an approved notice must be rejected by the candidate
  # build gate (archive notice inventory), even with updated hashes.
  missing_notice_dir = File.join(tmp, "missing-notice")
  missing_fx = prepare_fixture(missing_notice_dir, package_mutator: lambda do |staging|
    FileUtils.rm_f(File.join(staging, "LICENSE-MIT"))
  end)
  if host_target
    out, err, st = run_tool(
      "tools/release_build.rb",
      "--repo", missing_fx[:repo],
      "--tarball", missing_fx[:targets][host_target][:artifact],
      "--version", missing_fx[:version], "--tag", missing_fx[:tag],
      "--source-commit", missing_fx[:commit], "--target", host_target,
      "--out", File.join(missing_notice_dir, "out.json")
    )
    report("release_build rejects archive missing approved notice",
           !st.success? && (out + err).include?("LICENSE-MIT"),
           (out + err).lines.first&.strip)
  end

  # A fabricated archive whose modified source is rebound only inside its
  # own manifest.json must still fail against the clean checkout tree.
  tampered_tree_dir = File.join(tmp, "tampered-source-tree")
  tampered_tree_fx = prepare_fixture(
    tampered_tree_dir,
    package_mutator: lambda do |staging|
      File.write(File.join(staging, "lib/aot_mcp/helper.rb"), "# tampered source\n")
      manifest_path = File.join(staging, "manifest.json")
      doc = JSON.parse(File.read(manifest_path))
      doc["source"]["source_tree_sha256"] = ReleaseBuild.source_tree_sha256(staging)
      write_json(manifest_path, doc)
    end
  )
  if host_target
    out, err, st = run_tool(
      "tools/release_build.rb",
      "--repo", tampered_tree_fx[:repo],
      "--tarball", tampered_tree_fx[:targets][host_target][:artifact],
      "--version", tampered_tree_fx[:version], "--tag", tampered_tree_fx[:tag],
      "--source-commit", tampered_tree_fx[:commit], "--target", host_target,
      "--out", File.join(tampered_tree_dir, "out.json")
    )
    report("release_build rejects archive whose source tree differs from checkout",
           !st.success? && (out + err).include?("checkout source tree"),
           (out + err).lines.first&.strip)
  end

  # Candidate build and promotion/publication revalidation must enforce
  # the canonical product contents whitelist, rejecting archives with
  # unexpected extra top-level or bin files.
  unexpected_archive_cases = [
    ["top-level", lambda { |staging| File.write(File.join(staging, "README-extra.txt"), "extra\n") }],
    ["bin", lambda { |staging| File.write(File.join(staging, "bin/extra-tool"), "extra\n") }]
  ]
  unexpected_rejected = unexpected_archive_cases.all? do |label, add_extra|
    extra_dir = File.join(tmp, "unexpected-package-#{label}")
    extra_fx = prepare_fixture(extra_dir, package_mutator: lambda do |staging|
      add_extra.call(staging)
    end)
    promote_out, promote_err, promote_st = run_tool(
      "tools/release_promote.rb", *promote_args(extra_fx)
    )
    promote_rejected = !promote_st.success? &&
                       (promote_out + promote_err).include?("canonical package contents whitelist")
    build_rejected = true
    if host_target
      build_out, build_err, build_st = run_tool(
        "tools/release_build.rb",
        "--repo", extra_fx[:repo],
        "--tarball", extra_fx[:targets][host_target][:artifact],
        "--version", extra_fx[:version], "--tag", extra_fx[:tag],
        "--source-commit", extra_fx[:commit], "--target", host_target,
        "--out", File.join(extra_dir, "candidate-out.json")
      )
      build_rejected = !build_st.success? &&
                       (build_out + build_err).include?("canonical package contents whitelist")
    end
    publish_rejected = begin
      pins_path = File.join(extra_fx[:repo], "docs", "pins", "toolchain.json")
      repo_tree = M3Readiness.source_tree_digest(extra_fx[:repo])
      ReleasePromote.validate_pair!(
        "linux-x86_64", ReleaseBuild::TARGETS["linux-x86_64"], extra_fx[:targets]["linux-x86_64"],
        repo: extra_fx[:repo], version: extra_fx[:version],
        source_commit: extra_fx[:commit], pins: extra_fx[:pins],
        pins_path: pins_path, repo_tree: repo_tree
      )
      false
    rescue ReleasePromote::Error, ReleaseBuild::Error => e
      e.message.include?("canonical package contents whitelist")
    end
    promote_rejected && build_rejected && publish_rejected
  end
  report("release build, promotion and publication validation reject unexpected package archive entries",
         unexpected_rejected)

  # Source notice drift is caught directly by the approved-notice check.
  notice_drift_dir = File.join(tmp, "notice-drift-repo")
  notice_fx = clone_fixture(base_dir, notice_drift_dir, base_fx)
  File.write(File.join(notice_fx[:repo], "NOTICE"),
             File.read(File.join(notice_fx[:repo], "NOTICE")) + "\nMarker-preserving drift.\n")
  check_raised = false
  check_msg = nil
  begin
    ReleasePromote.check_approved_source_notices(notice_fx[:repo])
  rescue ReleasePromote::Error => e
    check_raised = true
    check_msg = e.message
  end
  report("approved source notice drift rejected",
         check_raised && check_msg.to_s.include?("approved source notice"),
         check_msg.to_s.lines.first&.strip)

  # -------------------------------------------------------------------
  # 4. Fail-closed promotion positive + negative controls
  # -------------------------------------------------------------------

  puts "== release_promote.rb positive dry run and negative controls =="
  promo_fx = clone_fixture(base_dir, File.join(tmp, "promote-positive"), base_fx)
  out, err, st = run_tool("tools/release_promote.rb", *promote_args(promo_fx, mode: "dry-run"))
  staged_files = Dir.glob(File.join(promo_fx[:staging], "**", "*"))
                    .select { |p| (File.lstat(p).file? rescue false) }
                    .map { |p| p.delete_prefix("#{promo_fx[:staging]}/") }.sort
  manifest = File.file?(File.join(promo_fx[:staging], "release-manifest.json")) ?
    (JSON.parse(File.read(File.join(promo_fx[:staging], "release-manifest.json"))) rescue nil) : nil
  expected_archives = ReleaseBuild::TARGET_ORDER.map do |label|
    ReleaseBuild.expected_artifact_name(promo_fx[:version], label)
  end
  staged_ok = manifest.is_a?(Hash) &&
    manifest["schema"] == ReleasePromote::MANIFEST_SCHEMA &&
    manifest["mode"] == "dry-run" &&
    manifest["version"] == promo_fx[:version] &&
    manifest["tag"] == promo_fx[:tag] &&
    manifest["source_git_commit"] == promo_fx[:commit] &&
    manifest["targets"].keys.sort == ReleaseBuild::TARGET_ORDER.sort &&
    expected_archives.all? do |name|
      src = ReleaseBuild::TARGET_ORDER.find { |l| ReleaseBuild.expected_artifact_name(promo_fx[:version], l) == name }
      staged = File.join(promo_fx[:staging], name)
      File.file?(staged) && sha256_file(staged) == sha256_file(promo_fx[:targets][src][:artifact])
    end &&
    File.file?(File.join(promo_fx[:staging], "SHA256SUMS")) &&
    File.file?(File.join(promo_fx[:staging], "RELEASE_NOTES.md")) &&
    %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md].all? { |n| staged_files.include?(n) } &&
    staged_files.include?("release-manifest.json") &&
    File.read(File.join(promo_fx[:staging], "SHA256SUMS")).lines.all? do |line|
      sha, name = line.strip.split(/\s+/, 2)
      path = File.join(promo_fx[:staging], name.to_s)
      File.file?(path) && sha256_file(path) == sha
    end
  report("promote positive dry run stages exact verified bytes, SHA256SUMS, manifest and notices",
         st.success? && staged_ok, err.lines.first&.strip)
  staged_metadata_files = staged_files.select do |rel|
    rel == "release-manifest.json" || (rel.start_with?("evidence/") && rel.end_with?(".json"))
  end
  staged_host_path_hits = staged_metadata_files.select do |rel|
    File.read(File.join(promo_fx[:staging], rel)).match?(%r{/Users/|/home/|/tmp/|/var/})
  end
  staged_verification_commands_ok = ReleaseBuild::TARGET_ORDER.all? do |label|
    path = File.join(promo_fx[:staging], "evidence", label, "verification-manifest.json")
    doc = JSON.parse(File.read(path))
    doc["build_command"] == PORTABLE_COMPILE_COMMAND
  end
  report("staging manifest and evidence contain no host-absolute paths",
         manifest.is_a?(Hash) &&
         manifest["targets"].is_a?(Hash) &&
         manifest["targets"].values.all? { |t| t["build_command"] == PORTABLE_COMPILE_COMMAND } &&
         !JSON.generate(manifest).match?(%r{/Users/|/home/|/tmp/|/var/}) &&
         staged_verification_commands_ok &&
         staged_host_path_hits.empty?,
         "host path in #{staged_host_path_hits.join(', ')}")

  rejected_host_arg = begin
    ReleaseBuild.portable_build_command(
      "spinel examples/stdio_server.rb -I /Users/runner/lib -o build/bin/mcp-example-server"
    )
    false
  rescue ReleaseBuild::Error => e
    e.message.include?("host-absolute path")
  end
  report("release build_command rejects host-absolute paths outside compiler prefix", rejected_host_arg)

  spaced_prefix = begin
    ReleaseBuild.portable_build_command(
      "/Users/runner name/.local/spinel-master-22e95820/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
    )
  rescue ReleaseBuild::Error => e
    "ERROR: #{e.message}"
  end
  report("release build_command normalizes whitespace-containing compiler prefix",
         spaced_prefix == PORTABLE_COMPILE_COMMAND, spaced_prefix.inspect)

  standalone_home_rejected = [
    "spinel examples/stdio_server.rb -I $HOME -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I ~ -o build/bin/mcp-example-server"
  ].all? do |command|
    begin
      ReleaseBuild.portable_build_command(command)
      false
    rescue ReleaseBuild::Error => e
      e.message.include?("host-absolute path")
    end
  end
  report("release build_command rejects standalone $HOME/~ arguments", standalone_home_rejected)

  relative_hyphen_command =
    "spinel examples/stdio_server.rb -I lib/aot_mcp/src -o build/bin/mcp-example-server"
  relative_hyphen_ok = begin
    ReleaseBuild.portable_build_command(relative_hyphen_command) == relative_hyphen_command
  rescue ReleaseBuild::Error
    false
  end
  report("release build_command accepts relative paths with hyphenated segments", relative_hyphen_ok)

  misplaced_prefix_commands = [
    "/Users/runner/bin/spinel -L/Users/runner/lib examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel --verbose examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel /Users/runner/lib examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/Users/runner/lib examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin=spinel:/Users/runner/lib examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel@/Users/runner/lib examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/../lib/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel:../../x examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "spinel -L/Users/runner/lib examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
  ]
  misplaced_prefix_rejected = misplaced_prefix_commands.all? do |command|
    begin
      ReleaseBuild.portable_build_command(command)
      false
    rescue ReleaseBuild::Error => e
      e.message.include?("compiler prefix")
    end
  end
  report("release build_command rejects extra/unsafe tokens folded into compiler prefix",
         misplaced_prefix_rejected)

  delimiter_prefix_commands = [
    "/Users/runner/bin/spinel=\\\\server\\share\\spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel:../x examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=./x examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel@../x examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=../x examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel:./x examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel:/home examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=\\Users\\runner\\bin\\evil examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/usr/local/bin/evil examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/run/x/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/lib/x/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/nix/store/x/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/build/toolchain/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=/github/workspace/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/bin/spinel=C:\\Users\\runner\\bin\\spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
  ]
  delimiter_prefix_rejected = delimiter_prefix_commands.all? do |command|
    begin
      ReleaseBuild.portable_build_command(command)
      false
    rescue ReleaseBuild::Error => e
      e.message.include?("compiler prefix")
    end
  end
  delimiter_named_prefixes_ok = [
    "/Users/runner/my=tools/runner@v1/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/foo:bar/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/@scope/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server",
    "/Users/runner/tools=/bin/spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
  ].all? do |command|
    begin
      ReleaseBuild.portable_build_command(command) == PORTABLE_COMPILE_COMMAND
    rescue ReleaseBuild::Error
      false
    end
  end
  report("release build_command rejects embedded UNC or delimiter-relative traversal in single-token compiler prefix",
         delimiter_prefix_rejected && delimiter_named_prefixes_ok)

  attached_host_rejected = [
    "spinel examples/stdio_server.rb -I/Users/runner/lib -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I$HOME/lib -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I~/lib -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb --include=/Users/runner/lib -o build/bin/mcp-example-server"
  ].all? do |command|
    begin
      ReleaseBuild.portable_build_command(command)
      false
    rescue ReleaseBuild::Error => e
      e.message.include?("host-absolute path")
    end
  end
  report("release build_command rejects attached-option host-absolute paths", attached_host_rejected)

  unrecognized_shape_rejected = begin
    ReleaseBuild.portable_build_command("spinel examples/other_server.rb -I lib")
    false
  rescue ReleaseBuild::Error => e
    e.message.include?("unrecognized")
  end
  report("release build_command rejects unrecognized compile argument shape", unrecognized_shape_rejected)

  quoted_host_commands = [
    "spinel examples/stdio_server.rb --include=\"/Users/runner/lib\" -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I\"/Users/runner/lib\" -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I \"/Users/me/my lib\" -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I \"/Users/runner/lib -o build/bin/mcp-example-server",
    "\"spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
  ]
  quoted_host_rejected = quoted_host_commands.all? do |command|
    begin
      ReleaseBuild.portable_build_command(command)
      false
    rescue ReleaseBuild::Error => e
      e.message.include?("host-absolute") || e.message.include?("quot")
    end
  end
  report("release build_command rejects quoted host-absolute arguments", quoted_host_rejected)

  quoted_relative_command =
    "spinel examples/stdio_server.rb -I\"lib/aot_mcp/src\" -o build/bin/mcp-example-server"
  quoted_relative_ok = begin
    ReleaseBuild.portable_build_command(quoted_relative_command) == quoted_relative_command
  rescue ReleaseBuild::Error
    false
  end
  report("release build_command accepts quoted relative library path", quoted_relative_ok)

  embedded_host_rejected = [
    "spinel examples/stdio_server.rb -Wl,-rpath,/Users/runner/lib -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -isystem/Users/runner/include -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -rpath,/Users/runner/lib -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -Wl,-rpath,@/Users/runner/lib -o build/bin/mcp-example-server"
  ].all? do |command|
    begin
      ReleaseBuild.portable_build_command(command)
      false
    rescue ReleaseBuild::Error => e
      e.message.include?("host-absolute")
    end
  end
  report("release build_command rejects host-absolute paths embedded in option values",
         embedded_host_rejected)

  relative_rpath_commands = [
    "spinel examples/stdio_server.rb -Wl,-rpath,$ORIGIN -o build/bin/mcp-example-server",
    "spinel examples/stdio_server.rb -I lib/home/example -o build/bin/mcp-example-server"
  ]
  relative_rpath_ok = relative_rpath_commands.all? do |command|
    begin
      ReleaseBuild.portable_build_command(command) == command
    rescue ReleaseBuild::Error
      false
    end
  end
  report("release build_command accepts relative rpath and segment names", relative_rpath_ok)

  flat_notice_names = %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md] +
                      ::EXPECTED_LICENSE_FILES.keys.map { |rel| File.basename(rel) }.sort
  flat_ok = manifest.is_a?(Hash) &&
    flat_notice_names.all? { |name| staged_files.include?(name) } &&
    manifest["approved_notices"].is_a?(Array) &&
    manifest["approved_notices"].sort == flat_notice_names.sort &&
    manifest["assets"].all? { |a| !a["name"].include?("/") } &&
    manifest["assets"].select { |a| a["kind"] == "notice" }.all? do |a|
      a["source_path"].is_a?(String) && a["name"] == File.basename(a["source_path"])
    end &&
    manifest.dig("readiness", "name") == "evidence/m3-readiness-report.json" &&
    manifest.dig("inventory", "name") == "evidence/evidence-inventory.json" &&
    ReleaseBuild::TARGET_ORDER.all? do |label|
      %w[candidate-manifest.json verification-manifest.json aggregate.json native-report.json].all? do |file|
        staged_files.include?("evidence/#{label}/#{file}")
      end
    end &&
    File.readlines(File.join(promo_fx[:staging], "SHA256SUMS"), chomp: true).all? do |line|
      sha, name = line.split(/\s+/, 2)
      sha.to_s.match?(/\A[0-9a-f]{64}\z/) && name.is_a?(String) &&
        !name.include?("/") && !name.include?("\\")
    end &&
    File.readlines(File.join(promo_fx[:staging], "SHA256SUMS"), chomp: true).any? do |line|
      line.end_with?("  release-manifest.json")
    end
  report("staging uses flat release asset names matching SHA256SUMS/manifest/GitHub uploads",
         flat_ok)

  # Release-draft staging includes notes and can feed publish dry-run.
  draft_fx = clone_fixture(base_dir, File.join(tmp, "promote-draft"), base_fx)
  out, err, st = run_tool("tools/release_promote.rb", *promote_args(draft_fx, mode: "release-draft"))
  draft_manifest = File.file?(File.join(draft_fx[:staging], "release-manifest.json")) ?
    JSON.parse(File.read(File.join(draft_fx[:staging], "release-manifest.json"))) : nil
  report("promote release-draft mode stages approved release notes",
         st.success? && draft_manifest.is_a?(Hash) &&
         draft_manifest["mode"] == "release-draft" &&
         draft_manifest.dig("release_notes", "name") == "RELEASE_NOTES.md" &&
         draft_manifest.dig("release_notes", "source_path") == "docs/release-notes/#{draft_fx[:tag]}.md" &&
         File.file?(File.join(draft_fx[:staging], "RELEASE_NOTES.md")),
         err.lines.first&.strip)

  notes_mismatch_fx = clone_fixture(base_dir, File.join(tmp, "promote-notes-mismatch"), base_fx)
  alternate_notes = File.join(tmp, "alternate-release-notes.md")
  File.write(alternate_notes, "# Unapproved notes\n")
  expect_promote_failure(
    "release-draft notes differing from repository source",
    promote_args(notes_mismatch_fx, mode: "release-draft") + ["--release-notes", alternate_notes],
    "differ from approved repository release notes"
  )

  # Missing platform.
  miss = clone_fixture(base_dir, File.join(tmp, "missing-platform"), base_fx)
  FileUtils.mkdir_p(miss[:staging])
  File.write(File.join(miss[:staging], "stale"), "stale")
  expect_promote_failure("missing platform", promote_args(miss, omit: ["linux-x86_64"]),
                         "missing required target linux-x86_64")
  report("promote removes stale staging on missing-platform failure",
         !File.exist?(miss[:staging]))

  # Early CLI validation/argument failures must also clear stale staging,
  # still respecting the safe staging path boundary.
  early_fx = clone_fixture(base_dir, File.join(tmp, "promote-stale-early-cli"), base_fx)
  early_base_args = promote_args(early_fx, mode: "release-draft")
  early_failures = [
    lambda do |args|
      idx = args.index("--readiness")
      args.dup.tap { |copy| copy.slice!(idx, 2) }
    end,
    ->(args) { args + ["--unknown-option"] },
    ->(args) { args + ["--readiness"] }
  ]
  early_cleared = early_failures.all? do |mutate|
    FileUtils.mkdir_p(early_fx[:staging])
    File.write(File.join(early_fx[:staging], "release-manifest.json"), "{\"stale\":true}\n")
    _out, _err, status = run_tool("tools/release_promote.rb", *mutate.call(early_base_args))
    !status.success? && !File.exist?(early_fx[:staging])
  end
  second_early_staging = File.join(tmp, "promote-stale-early-cli-second")
  FileUtils.mkdir_p(early_fx[:staging])
  File.write(File.join(early_fx[:staging], "release-manifest.json"), "{\"stale\":true}\n")
  FileUtils.mkdir_p(second_early_staging)
  File.write(File.join(second_early_staging, "release-manifest.json"), "{\"stale\":true}\n")
  _out, _err, duplicate_status = run_tool(
    "tools/release_promote.rb",
    *(early_base_args + ["--staging", second_early_staging, "--unknown-option"])
  )
  duplicate_cleared = !duplicate_status.success? &&
                       !File.exist?(early_fx[:staging]) && !File.exist?(second_early_staging)
  FileUtils.mkdir_p(early_fx[:staging])
  File.write(File.join(early_fx[:staging], "release-manifest.json"), "{\"stale\":true}\n")
  _out, _err, unsafe_order_status = run_tool(
    "tools/release_promote.rb",
    *(["--staging", "/"] + early_base_args + ["--unknown-option"])
  )
  unsafe_then_safe_cleared = !unsafe_order_status.success? && !File.exist?(early_fx[:staging])
  report("promote clears stale staging before early CLI validation failures",
         early_cleared && duplicate_cleared && unsafe_then_safe_cleared)

  # Removal failure must be reported instead of silently proceeding.
  unremovable_staging = File.join(tmp, "promote-stale-unremovable")
  FileUtils.mkdir_p(unremovable_staging)
  File.write(File.join(unremovable_staging, "stale"), "stale\n")
  File.chmod(0o555, unremovable_staging)
  begin
    out, err, unremovable_status = run_tool(
      "tools/release_promote.rb", "--staging", unremovable_staging, "--unknown-option"
    )
    report("promote fails closed when stale staging cannot be removed",
           !unremovable_status.success? &&
           (out + err).include?("cannot remove stale staging") &&
           File.directory?(unremovable_staging),
           (out + err).lines.first&.strip)
  ensure
    File.chmod(0o755, unremovable_staging)
  end

  # A malformed target option must not let the raw scanner consume the
  # following --staging token as a cleanup target.
  malformed_staging_victim = File.join(tmp, "malformed-staging-victim")
  FileUtils.mkdir_p(malformed_staging_victim)
  promote_malformed_cleared = [
    [["--artifact", "--staging", malformed_staging_victim], "--artifact requires TARGET=PATH"],
    [["--unknown-option", "--staging", malformed_staging_victim], "unknown argument --unknown-option"]
  ].all? do |args, want|
    File.write(File.join(malformed_staging_victim, "keep"), "keep\n")
    out, err, status = run_tool("tools/release_promote.rb", *args)
    !status.success? && File.directory?(malformed_staging_victim) &&
      (out + err).include?(want)
  end
  report("promote pre-parse cleanup ignores tokens after malformed option",
         promote_malformed_cleared)

  # Unsafe arbitrary staging paths are refused before any deletion.
  unsafe = clone_fixture(base_dir, File.join(tmp, "unsafe-staging"), base_fx)
  expect_promote_failure("unsafe arbitrary staging path", promote_args(unsafe, staging: "/"),
                         "unsafe --staging")
  report("unsafe staging refusal leaves root intact", File.directory?("/"))

  # Symlinked allowed roots are refused before any deletion can follow them.
  root_link_fx = clone_fixture(base_dir, File.join(tmp, "staging-root-symlink"), base_fx)
  root_link_outside = File.join(tmp, "staging-root-symlink-outside")
  FileUtils.mkdir_p(File.join(root_link_outside, "staging"))
  root_link_victim = File.join(root_link_outside, "staging", "victim.txt")
  File.write(root_link_victim, "keep\n")
  File.open(File.join(root_link_fx[:repo], ".git", "info", "exclude"), "a") do |f|
    f.puts ".tmp"
  end
  File.symlink(root_link_outside, File.join(root_link_fx[:repo], ".tmp"))
  root_link_staging = File.join(root_link_fx[:repo], ".tmp", "staging")
  expect_promote_failure("symlinked .tmp staging root",
                         promote_args(root_link_fx, staging: root_link_staging), "symlink component")
  report("symlinked .tmp staging root refusal leaves outside files intact",
         File.file?(root_link_victim))

  tmp_root_link_fx = clone_fixture(base_dir, File.join(tmp, "staging-tmp-root-symlink"), base_fx)
  tmp_root_real = File.join(tmp, "staging-tmp-root-real")
  tmp_root_link = File.join(tmp, "staging-tmp-root-link")
  FileUtils.mkdir_p(File.join(tmp_root_real, "staging"))
  tmp_root_victim = File.join(tmp_root_real, "staging", "victim.txt")
  File.write(tmp_root_victim, "keep\n")
  File.symlink(tmp_root_real, tmp_root_link)
  tmp_root_staging = File.join(tmp_root_link, "staging")
  out, err, st = run_tool("tools/release_promote.rb",
                          *promote_args(tmp_root_link_fx, staging: tmp_root_staging),
                          env: { "TMPDIR" => tmp_root_link })
  tmp_root_text = out + err
  report("promote rejects symlinked temp root",
         !st.success? && tmp_root_text.include?("symlink component"),
         tmp_root_text.lines.first&.strip)
  report("symlinked temp root refusal leaves outside files intact",
         File.file?(tmp_root_victim))

  # Wrong platform (swapped target manifests/artifacts).
  wrong = clone_fixture(base_dir, File.join(tmp, "wrong-platform"), base_fx)
  expect_promote_failure(
    "wrong platform artifact/manifest binding",
    promote_args(wrong, replace: {
      "darwin-arm64" => {
        artifact: wrong[:targets]["linux-x86_64"][:artifact],
        candidate: wrong[:targets]["linux-x86_64"][:candidate]
      }
    }),
    "artifact name"
  )

  # Mismatched tag/version and commit.
  mismatch = clone_fixture(base_dir, File.join(tmp, "tag-commit-mismatch"), base_fx)
  expect_promote_failure("mismatched tag/version", promote_args(mismatch, tag: "v9.9.9"),
                         "mismatched tag/version")
  expect_promote_failure("mismatched source commit", promote_args(mismatch, source_commit: "0" * 40),
                         "mismatched tag/commit")
  promote_error_cases = [
    [promote_args(mismatch, tag: "v9.9.9"), "mismatched tag/version"],
    [promote_args(mismatch, source_commit: "0" * 40), "mismatched tag/commit"]
  ]
  formatted_promote_errors = promote_error_cases.all? do |args, want|
    out, err, st = run_tool("tools/release_promote.rb", *args)
    text = out + err
    !st.success? && st.exitstatus == 1 &&
      text.lines.any? { |line| line.start_with?("release-promote: FAIL - ") && line.include?(want) } &&
      !text.match?(/\.rb:\d+:in/)
  end
  report("promote formats ReleaseBuild validation failures without backtrace",
         formatted_promote_errors)
  _, terr, tst = git_run(mismatch[:repo], "tag", "-f", mismatch[:tag], mismatch[:parent_commit])
  raise "fixture tag move failed: #{terr}" unless tst.success?
  expect_promote_failure("existing tag on wrong commit", promote_args(mismatch),
                         "existing tag")

  # Manifest/hash substitution: tampered archive bytes.
  hash_fx = clone_fixture(base_dir, File.join(tmp, "hash-substitution"), base_fx)
  tampered_artifact = hash_fx[:targets]["darwin-arm64"][:artifact]
  File.open(tampered_artifact, "ab") { |f| f.write("tamper\n") }
  expect_promote_failure("tampered archive hash substitution", promote_args(hash_fx),
                         "tarball")

  # Manifest substitution: verification candidate_manifest sha differs.
  manifest_fx = clone_fixture(base_dir, File.join(tmp, "manifest-substitution"), base_fx)
  candidate_path = manifest_fx[:targets]["darwin-arm64"][:candidate]
  candidate_doc = JSON.parse(File.read(candidate_path))
  candidate_doc["recorded_at"] = "2026-12-27T00:00:00Z"
  File.write(candidate_path, JSON.pretty_generate(candidate_doc) + "\n")
  expect_promote_failure("substituted candidate manifest", promote_args(manifest_fx),
                         "manifest substitution")

  # Absent results: missing readiness / aggregate / native report.
  absent = clone_fixture(base_dir, File.join(tmp, "absent-results"), base_fx)
  absent_args = promote_args(absent)
  idx = absent_args.index("--readiness")
  absent_args[idx + 1] = File.join(tmp, "no-readiness.json")
  expect_promote_failure("absent M3 readiness result", absent_args, "absent")
  absent2 = clone_fixture(base_dir, File.join(tmp, "absent-aggregate"), base_fx)
  expect_promote_failure(
    "absent aggregate evidence",
    promote_args(absent2, replace: {
      "linux-x86_64" => { aggregate: File.join(tmp, "no-aggregate.json") }
    }),
    "absent"
  )

  # Timeout / failed job evidence blocks promotion.
  timeout_fx = clone_fixture(base_dir, File.join(tmp, "timeout-evidence"), base_fx)
  ver_path = timeout_fx[:targets]["darwin-arm64"][:verification]
  ver_doc = JSON.parse(File.read(ver_path))
  ver_doc["checks"][0]["status"] = "TIMEOUT"
  write_json(ver_path, ver_doc)
  expect_promote_failure("TIMEOUT verification check", promote_args(timeout_fx), "TIMEOUT")

  failed_fx = clone_fixture(base_dir, File.join(tmp, "failed-job-evidence"), base_fx)
  ver_path = failed_fx[:targets]["linux-x86_64"][:verification]
  ver_doc = JSON.parse(File.read(ver_path))
  ver_doc["checks"][1]["status"] = "FAIL"
  write_json(ver_path, ver_doc)
  expect_promote_failure("failed verification check", promote_args(failed_fx), "FAIL")

  # Missing required check in verification manifest.
  missing_check_fx = clone_fixture(base_dir, File.join(tmp, "missing-check"), base_fx)
  ver_path = missing_check_fx[:targets]["darwin-arm64"][:verification]
  ver_doc = JSON.parse(File.read(ver_path))
  ver_doc["checks"].pop
  write_json(ver_path, ver_doc)
  expect_promote_failure("missing required verification check", promote_args(missing_check_fx),
                         "missing required check")

  # Readiness report status FAIL (failed join/job).
  readiness_fx = clone_fixture(base_dir, File.join(tmp, "readiness-fail"), base_fx)
  readiness_doc = JSON.parse(File.read(readiness_fx[:readiness]))
  readiness_doc["status"] = "FAIL"
  readiness_doc["verdict"] = "FAIL"
  write_json(readiness_fx[:readiness], readiness_doc)
  expect_promote_failure("non-PASS readiness report", promote_args(readiness_fx), "M3 readiness")

  # Native report non-PASS case / timeout.
  native_fx = clone_fixture(base_dir, File.join(tmp, "native-timeout"), base_fx)
  native_path = native_fx[:targets]["darwin-arm64"][:native_report]
  native_doc = JSON.parse(File.read(native_path))
  key = native_doc["cases"].keys.first
  native_doc["cases"][key] = "COMPILE-TIMEOUT"
  native_doc["failures"] = [key]
  native_doc["status"] = "FAIL"
  native_doc["verdict"] = "FAIL"
  native_doc["exit_status"] = 1
  write_json(native_path, native_doc)
  expect_promote_failure("native COMPILE-TIMEOUT/failed report", promote_args(native_fx),
                         "M3 readiness")

  # Archive missing approved notice with fully rebound evidence.
  missing_notice_promo = prepare_fixture(
    File.join(tmp, "promote-missing-notice"),
    package_mutator: lambda { |staging| FileUtils.rm_f(File.join(staging, "LICENSE-MIT")) }
  )
  expect_promote_failure("archive missing approved notice", promote_args(missing_notice_promo),
                         "approved notice")

  # -------------------------------------------------------------------
  # 5. Release publish authorization and staging integrity controls
  # -------------------------------------------------------------------

  puts "== release_publish.rb authorization/staging gates and fake gh =="
  fake_gh_dir = File.join(tmp, "fake-gh")
  FileUtils.mkdir_p(fake_gh_dir)
  gh_log = File.join(fake_gh_dir, "calls.log")
  fake_gh = File.join(fake_gh_dir, "gh")
  File.write(fake_gh, <<~SH)
    #!/bin/sh
    printf '%s\\n' "$*" >> #{gh_log.inspect}
    exit 0
  SH
  File.chmod(0o755, fake_gh)
  auth = ReleasePublish.expected_authorization(draft_fx[:tag], draft_fx[:commit])

  base_publish = [
    "--staging", draft_fx[:staging], "--repo", draft_fx[:repo],
    "--version", draft_fx[:version], "--tag", draft_fx[:tag],
    "--source-commit", draft_fx[:commit],
    "--repository", "ttbc-dev/fixture",
    "--gh", fake_gh
  ]
  out, err, st = run_tool("tools/release_publish.rb", *base_publish,
                          "--authorization", auth, env: { "GH_TOKEN" => "fixture" })
  report("publish dry-run validates staged draft and invokes no gh",
         st.success? && !File.exist?(gh_log), err.lines.first&.strip)

  expect_publish_failure(
    "wrong authorization text",
    base_publish + ["--authorization", "authorize-release v9.9.9 #{draft_fx[:commit]}", "--execute"],
    env: { "GH_TOKEN" => "fixture" },
    expect_text: "authorization does not match"
  )
  report("failed authorization invokes no gh", !File.exist?(gh_log))

  dry_staging_fx = clone_fixture(base_dir, File.join(tmp, "publish-dry-staging"), base_fx)
  run_tool("tools/release_promote.rb", *promote_args(dry_staging_fx, mode: "dry-run"))
  expect_publish_failure(
    "dry-run staging for publication",
    ["--staging", dry_staging_fx[:staging], "--repo", dry_staging_fx[:repo],
     "--version", dry_staging_fx[:version], "--tag", dry_staging_fx[:tag],
     "--source-commit", dry_staging_fx[:commit],
     "--authorization", ReleasePublish.expected_authorization(dry_staging_fx[:tag], dry_staging_fx[:commit]),
     "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute"],
    env: { "GH_TOKEN" => "fixture" },
    expect_text: "dry-run staging cannot be published"
  )

  tampered_pub_fx = clone_fixture(base_dir, File.join(tmp, "publish-tampered"), base_fx)
  run_tool("tools/release_promote.rb", *promote_args(tampered_pub_fx, mode: "release-draft"))
  tampered_archive = File.join(tampered_pub_fx[:staging],
                               ReleaseBuild.expected_artifact_name(tampered_pub_fx[:version], "darwin-arm64"))
  File.open(tampered_archive, "ab") { |f| f.write("tamper\n") }
  expect_publish_failure(
    "tampered staged archive",
    ["--staging", tampered_pub_fx[:staging], "--repo", tampered_pub_fx[:repo],
     "--version", tampered_pub_fx[:version], "--tag", tampered_pub_fx[:tag],
     "--source-commit", tampered_pub_fx[:commit],
     "--authorization", ReleasePublish.expected_authorization(tampered_pub_fx[:tag], tampered_pub_fx[:commit]),
     "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute"],
    env: { "GH_TOKEN" => "fixture" },
    expect_text: "mismatch"
  )

  refresh_staging_manifest = lambda do |staging, doc|
    manifest_path = File.join(staging, "release-manifest.json")
    File.write(manifest_path, JSON.pretty_generate(doc) + "\n")
    entries = doc["assets"].map { |a| [a["name"], a["sha256"]] }
    entries << ["release-manifest.json", sha256_file(manifest_path)]
    File.write(
      File.join(staging, "SHA256SUMS"),
      entries.sort_by { |name, _sha| name }.map { |name, sha| "#{sha}  #{name}\n" }.join
    )
  end

  # Malformed staged release-manifest assets entries must fail closed with a
  # named diagnostic instead of an unhandled NoMethodError/TypeError in
  # verify_staged_staging or an accidental gh invocation.
  malformed_asset_variants = [
    ["non-hash", lambda { |assets| assets << 1 }],
    ["missing-name", lambda { |assets| assets << { "sha256" => "0" * 64, "bytes" => 0, "kind" => "notice" } }],
    ["invalid-name", lambda { |assets| assets << { "name" => nil, "sha256" => "0" * 64, "bytes" => 0, "kind" => "notice" } }]
  ]
  malformed_assets_rejected = malformed_asset_variants.all? do |label, mutate_assets|
    mal_fx = clone_fixture(base_dir, File.join(tmp, "publish-malformed-assets-#{label}"), base_fx)
    _o, _e, mal_promote_st = run_tool(
      "tools/release_promote.rb", *promote_args(mal_fx, mode: "release-draft")
    )
    raise "fixture promote failed for malformed assets #{label}" unless mal_promote_st.success?
    manifest_path = File.join(mal_fx[:staging], "release-manifest.json")
    doc = JSON.parse(File.read(manifest_path))
    mutate_assets.call(doc["assets"])
    File.write(manifest_path, JSON.pretty_generate(doc) + "\n")
    sums_path = File.join(mal_fx[:staging], "SHA256SUMS")
    sums_lines = File.readlines(sums_path, chomp: true).map do |line|
      line.end_with?("  release-manifest.json") ? "#{sha256_file(manifest_path)}  release-manifest.json" : line
    end
    File.write(sums_path, sums_lines.join("\n") + "\n")
    out, err, st = run_tool(
      "tools/release_publish.rb",
      "--staging", mal_fx[:staging], "--repo", mal_fx[:repo],
      "--version", mal_fx[:version], "--tag", mal_fx[:tag],
      "--source-commit", mal_fx[:commit],
      "--authorization", ReleasePublish.expected_authorization(mal_fx[:tag], mal_fx[:commit]),
      "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
      env: { "GH_TOKEN" => "fixture" }
    )
    text = out + err
    !st.success? && st.exitstatus == 1 &&
      text.match?(/release-publish: FAIL - .*asset/i) &&
      !text.match?(/NoMethodError|TypeError|undefined method|\.rb:\d+:in/) &&
      !File.exist?(gh_log)
  end
  report("publish rejects malformed staged manifest assets with fail-closed diagnostic",
         malformed_assets_rejected)

  # Crafted staging manifests may not smuggle arbitrary extra upload files
  # under unsupported, missing or release-notes asset kinds.
  craft_extra_asset = lambda do |label, kind|
    extra_fx = clone_fixture(base_dir, File.join(tmp, "publish-extra-#{label}"), base_fx)
    _o, _e, pst = run_tool("tools/release_promote.rb", *promote_args(extra_fx, mode: "release-draft"))
    raise "fixture promote failed for extra asset #{label}" unless pst.success?
    extra_name = "extra-#{label}.txt"
    extra_path = File.join(extra_fx[:staging], extra_name)
    File.write(extra_path, "unexpected release asset\n")
    manifest_path = File.join(extra_fx[:staging], "release-manifest.json")
    doc = JSON.parse(File.read(manifest_path))
    asset = {
      "name" => extra_name,
      "sha256" => sha256_file(extra_path),
      "bytes" => File.size(extra_path)
    }
    asset["kind"] = kind unless kind.nil?
    doc["assets"] << asset
    doc["assets"].sort_by! { |a| a["name"] }
    refresh_staging_manifest.call(extra_fx[:staging], doc)
    extra_fx
  end
  rejected_extra_assets = [
    ["unsupported", "debug"],
    ["missing", nil],
    ["release-notes", "release-notes"]
  ].all? do |label, kind|
    extra_fx = craft_extra_asset.call(label, kind)
    out, err, st = run_tool(
      "tools/release_publish.rb",
      "--staging", extra_fx[:staging], "--repo", extra_fx[:repo],
      "--version", extra_fx[:version], "--tag", extra_fx[:tag],
      "--source-commit", extra_fx[:commit],
      "--authorization", ReleasePublish.expected_authorization(extra_fx[:tag], extra_fx[:commit]),
      "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
      env: { "GH_TOKEN" => "fixture" }
    )
    !st.success? && (out + err).include?("asset")
  end
  report("publish rejects extra staging assets outside expected release set",
         rejected_extra_assets)
  report("rejected extra publish assets invoke no gh", !File.exist?(gh_log))

  # release-manifest.json must be authenticated by SHA256SUMS and its
  # evidence hashes must match staged evidence files.
  manifest_auth_cases = [
    ["tampered-manifest", lambda do |staging, doc, _manifest_path|
      doc.dig("targets", "darwin-arm64")["build_command"] = "tampered command"
      File.write(File.join(staging, "release-manifest.json"), JSON.pretty_generate(doc) + "\n")
    end],
    ["unlisted-manifest", lambda do |staging, _doc, _manifest_path|
      sums = File.join(staging, "SHA256SUMS")
      lines = File.readlines(sums, chomp: true).reject { |line| line.end_with?("  release-manifest.json") }
      File.write(sums, lines.join("\n") + "\n")
    end]
  ]
  rejected_manifest_auth = manifest_auth_cases.all? do |label, mutate|
    cs_fx = clone_fixture(base_dir, File.join(tmp, "publish-manifest-auth-#{label}"), base_fx)
    _o, _e, pst = run_tool("tools/release_promote.rb", *promote_args(cs_fx, mode: "release-draft"))
    raise "fixture promote failed for manifest auth case #{label}" unless pst.success?
    manifest_path = File.join(cs_fx[:staging], "release-manifest.json")
    doc = JSON.parse(File.read(manifest_path))
    mutate.call(cs_fx[:staging], doc, manifest_path)
    out, err, st = run_tool(
      "tools/release_publish.rb",
      "--staging", cs_fx[:staging], "--repo", cs_fx[:repo],
      "--version", cs_fx[:version], "--tag", cs_fx[:tag],
      "--source-commit", cs_fx[:commit],
      "--authorization", ReleasePublish.expected_authorization(cs_fx[:tag], cs_fx[:commit]),
      "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
      env: { "GH_TOKEN" => "fixture" }
    )
    !st.success? && (out + err).match?(/SHA256SUMS|release-manifest/)
  end
  report("publish rejects tampered or unlisted staging manifest",
         rejected_manifest_auth && !File.exist?(gh_log))

  # Verification build_command must normalize to the package/candidate
  # command during promotion, and staged publish evidence must already be
  # the host-path-free portable form.
  cmd_mismatch_fx = clone_fixture(base_dir, File.join(tmp, "promote-verification-command-mismatch"), base_fx)
  cmd_ver_path = cmd_mismatch_fx[:targets]["linux-x86_64"][:verification]
  cmd_ver_doc = JSON.parse(File.read(cmd_ver_path))
  cmd_ver_doc["build_command"] = "other-spinel examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
  write_json(cmd_ver_path, cmd_ver_doc)
  out, err, cmd_promote_st = run_tool("tools/release_promote.rb", *promote_args(cmd_mismatch_fx))
  promote_cmd_rejected = !cmd_promote_st.success? &&
                         (out + err).include?("verification manifest build_command")

  cmd_drift_fx = clone_fixture(base_dir, File.join(tmp, "publish-verification-command-drift"), base_fx)
  _o, _e, cmd_drift_promote_st = run_tool("tools/release_promote.rb",
                                          *promote_args(cmd_drift_fx, mode: "release-draft"))
  raise "fixture promote failed for verification command drift case" unless cmd_drift_promote_st.success?
  cmd_drift_path = File.join(cmd_drift_fx[:staging], "evidence", "linux-x86_64", "verification-manifest.json")
  cmd_drift_doc = JSON.parse(File.read(cmd_drift_path))
  cmd_drift_doc["build_command"] = HOST_COMPILE_COMMAND
  write_json(cmd_drift_path, cmd_drift_doc)
  cmd_drift_manifest_path = File.join(cmd_drift_fx[:staging], "release-manifest.json")
  cmd_drift_manifest = JSON.parse(File.read(cmd_drift_manifest_path))
  cmd_drift_manifest.dig("targets", "linux-x86_64")["verification_manifest_sha256"] =
    sha256_file(cmd_drift_path)
  refresh_staging_manifest.call(cmd_drift_fx[:staging], cmd_drift_manifest)
  out, err, cmd_drift_pub_st = run_tool(
    "tools/release_publish.rb",
    "--staging", cmd_drift_fx[:staging], "--repo", cmd_drift_fx[:repo],
    "--version", cmd_drift_fx[:version], "--tag", cmd_drift_fx[:tag],
    "--source-commit", cmd_drift_fx[:commit],
    "--authorization", ReleasePublish.expected_authorization(cmd_drift_fx[:tag], cmd_drift_fx[:commit]),
    "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
    env: { "GH_TOKEN" => "fixture" }
  )
  publish_cmd_drift_rejected = !cmd_drift_pub_st.success? &&
                               (out + err).include?("verification manifest") &&
                               (out + err).include?("build_command") &&
                               !File.exist?(gh_log)
  report("promote and publish reject verification build_command mismatch or staged drift",
         promote_cmd_rejected && publish_cmd_drift_rejected,
         (out + err).lines.first&.strip)

  # Verification manifests carry their own source_git_commit (the
  # checkout where verification ran), which must bind to the reviewed
  # source commit just like the candidate manifest.
  commit_promote_rejected = ["mismatch", "missing"].all? do |mode|
    commit_fx = clone_fixture(base_dir, File.join(tmp, "promote-verification-commit-#{mode}"), base_fx)
    commit_ver_path = commit_fx[:targets]["darwin-arm64"][:verification]
    commit_ver_doc = JSON.parse(File.read(commit_ver_path))
    if mode == "mismatch"
      commit_ver_doc["source_git_commit"] = commit_fx[:parent_commit]
    else
      commit_ver_doc.delete("source_git_commit")
    end
    write_json(commit_ver_path, commit_ver_doc)
    c_out, c_err, c_st = run_tool("tools/release_promote.rb", *promote_args(commit_fx))
    !c_st.success? && (c_out + c_err).include?("verification manifest source_git_commit")
  end

  commit_pub_fx = clone_fixture(base_dir, File.join(tmp, "publish-verification-commit-drift"), base_fx)
  _o, _e, commit_pub_promote_st = run_tool("tools/release_promote.rb",
                                           *promote_args(commit_pub_fx, mode: "release-draft"))
  raise "fixture promote failed for verification commit drift case" unless commit_pub_promote_st.success?
  commit_drift_path = File.join(commit_pub_fx[:staging], "evidence", "linux-x86_64", "verification-manifest.json")
  commit_drift_doc = JSON.parse(File.read(commit_drift_path))
  commit_drift_doc["source_git_commit"] = commit_pub_fx[:parent_commit]
  write_json(commit_drift_path, commit_drift_doc)
  commit_drift_manifest_path = File.join(commit_pub_fx[:staging], "release-manifest.json")
  commit_drift_manifest = JSON.parse(File.read(commit_drift_manifest_path))
  commit_drift_manifest.dig("targets", "linux-x86_64")["verification_manifest_sha256"] =
    sha256_file(commit_drift_path)
  refresh_staging_manifest.call(commit_pub_fx[:staging], commit_drift_manifest)
  c_out, c_err, c_pub_st = run_tool(
    "tools/release_publish.rb",
    "--staging", commit_pub_fx[:staging], "--repo", commit_pub_fx[:repo],
    "--version", commit_pub_fx[:version], "--tag", commit_pub_fx[:tag],
    "--source-commit", commit_pub_fx[:commit],
    "--authorization", ReleasePublish.expected_authorization(commit_pub_fx[:tag], commit_pub_fx[:commit]),
    "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
    env: { "GH_TOKEN" => "fixture" }
  )
  publish_commit_drift_rejected = !c_pub_st.success? &&
                                  (c_out + c_err).include?("verification manifest source_git_commit") &&
                                  !File.exist?(gh_log)
  report("promote and publish reject verification manifest source_git_commit mismatch or drift",
         commit_promote_rejected && publish_commit_drift_rejected,
         (c_out + c_err).lines.first&.strip)

  # Staged RELEASE_NOTES.md must bind to approved repository release notes,
  # not merely to mutable staging manifest metadata and SHA256SUMS.
  notes_pub_fx = clone_fixture(base_dir, File.join(tmp, "publish-substituted-notes"), base_fx)
  _o, _e, notes_promote_st = run_tool("tools/release_promote.rb",
                                      *promote_args(notes_pub_fx, mode: "release-draft"))
  raise "fixture promote failed for publish notes case" unless notes_promote_st.success?
  unapproved_notes_path = File.join(notes_pub_fx[:staging], "RELEASE_NOTES.md")
  File.write(unapproved_notes_path, "# Unapproved release notes\n")
  notes_manifest_path = File.join(notes_pub_fx[:staging], "release-manifest.json")
  notes_doc = JSON.parse(File.read(notes_manifest_path))
  notes_sha = sha256_file(unapproved_notes_path)
  notes_bytes = File.size(unapproved_notes_path)
  notes_doc["release_notes"]["sha256"] = notes_sha
  notes_doc["release_notes"]["bytes"] = notes_bytes
  notes_doc["release_notes"]["source_path"] = "docs/release-notes/#{notes_pub_fx[:tag]}.md"
  notes_asset = notes_doc["assets"].find { |a| a["kind"] == "release-notes" }
  notes_asset["sha256"] = notes_sha
  notes_asset["bytes"] = notes_bytes
  notes_asset["source_path"] = "docs/release-notes/#{notes_pub_fx[:tag]}.md"
  refresh_staging_manifest.call(notes_pub_fx[:staging], notes_doc)
  out, err, notes_pub_st = run_tool(
    "tools/release_publish.rb",
    "--staging", notes_pub_fx[:staging], "--repo", notes_pub_fx[:repo],
    "--version", notes_pub_fx[:version], "--tag", notes_pub_fx[:tag],
    "--source-commit", notes_pub_fx[:commit],
    "--authorization", ReleasePublish.expected_authorization(notes_pub_fx[:tag], notes_pub_fx[:commit]),
    "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
    env: { "GH_TOKEN" => "fixture" }
  )
  report("publish rejects substituted release notes not matching repository source",
         !notes_pub_st.success? &&
         (out + err).include?("approved repository release notes") &&
         !File.exist?(gh_log))

  # Coordinated replacement of archive, package manifest, release manifest
  # and SHA256SUMS must still fail against unchanged candidate/verification
  # evidence and manifest-recorded evidence hashes.
  coord_fx = clone_fixture(base_dir, File.join(tmp, "publish-coordinated-substitution"), base_fx)
  _o, _e, coord_promote_st = run_tool("tools/release_promote.rb",
                                      *promote_args(coord_fx, mode: "release-draft"))
  raise "fixture promote failed for coordinated substitution case" unless coord_promote_st.success?
  coord_label = "darwin-arm64"
  coord_archive_name = ReleaseBuild.expected_artifact_name(coord_fx[:version], coord_label)
  coord_archive = File.join(coord_fx[:staging], coord_archive_name)
  coord_work = File.join(tmp, "publish-coordinated-substitution-work")
  FileUtils.mkdir_p(coord_work)
  _to, _te, coord_extract_st = Open3.capture3("tar", "-xzf", coord_archive, "-C", coord_work)
  raise "fixture coordinated archive extract failed" unless coord_extract_st.success?
  coord_top_name = Dir.children(coord_work).first
  coord_top = File.join(coord_work, coord_top_name)
  coord_bin = File.join(coord_top, "bin", "mcp-example-server")
  File.write(coord_bin, "tampered coordinated binary\n")
  File.chmod(0o755, coord_bin)
  coord_pkg_manifest_path = File.join(coord_top, "manifest.json")
  coord_pkg = JSON.parse(File.read(coord_pkg_manifest_path))
  coord_pkg["binary_sha256"] = sha256_file(coord_bin)
  File.write(coord_pkg_manifest_path, JSON.pretty_generate(coord_pkg) + "\n")
  coord_new_tar = File.join(coord_work, "replacement.tar.gz")
  _to, _te, coord_tar_st = Open3.capture3("tar", "-czf", coord_new_tar, "-C", coord_work, coord_top_name)
  raise "fixture coordinated archive rebuild failed" unless coord_tar_st.success?
  FileUtils.cp(coord_new_tar, coord_archive)
  coord_manifest_path = File.join(coord_fx[:staging], "release-manifest.json")
  coord_doc = JSON.parse(File.read(coord_manifest_path))
  coord_target = coord_doc.dig("targets", coord_label)
  coord_new_archive_sha = sha256_file(coord_archive)
  coord_new_archive_bytes = File.size(coord_archive)
  coord_new_bin_sha = sha256_file(coord_bin)
  coord_new_bin_bytes = File.size(coord_bin)
  coord_target["artifact"]["sha256"] = coord_new_archive_sha
  coord_target["artifact"]["bytes"] = coord_new_archive_bytes
  coord_target["artifact"]["binary_sha256"] = coord_new_bin_sha
  coord_target["artifact"]["binary_bytes"] = coord_new_bin_bytes
  coord_asset = coord_doc["assets"].find { |a| a["name"] == coord_archive_name }
  coord_asset["sha256"] = coord_new_archive_sha
  coord_asset["bytes"] = coord_new_archive_bytes
  refresh_staging_manifest.call(coord_fx[:staging], coord_doc)
  out, err, coord_pub_st = run_tool(
    "tools/release_publish.rb",
    "--staging", coord_fx[:staging], "--repo", coord_fx[:repo],
    "--version", coord_fx[:version], "--tag", coord_fx[:tag],
    "--source-commit", coord_fx[:commit],
    "--authorization", ReleasePublish.expected_authorization(coord_fx[:tag], coord_fx[:commit]),
    "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
    env: { "GH_TOKEN" => "fixture" }
  )
  report("publish rejects coordinated archive/manifest/checksum substitution",
         !coord_pub_st.success? &&
         (out + err).match?(/binding|tarball|mismatch/) &&
         !File.exist?(gh_log),
         (out + err).lines.first&.strip)

  evidence_hash_fx = clone_fixture(base_dir, File.join(tmp, "publish-stale-evidence-hash"), base_fx)
  _o, _e, evidence_promote_st = run_tool("tools/release_promote.rb",
                                         *promote_args(evidence_hash_fx, mode: "release-draft"))
  raise "fixture promote failed for evidence hash case" unless evidence_promote_st.success?
  evidence_manifest_path = File.join(evidence_hash_fx[:staging], "release-manifest.json")
  evidence_doc = JSON.parse(File.read(evidence_manifest_path))
  evidence_doc.dig("targets", "linux-x86_64")["candidate_manifest_sha256"] = "0" * 64
  refresh_staging_manifest.call(evidence_hash_fx[:staging], evidence_doc)
  out, err, evidence_pub_st = run_tool(
    "tools/release_publish.rb",
    "--staging", evidence_hash_fx[:staging], "--repo", evidence_hash_fx[:repo],
    "--version", evidence_hash_fx[:version], "--tag", evidence_hash_fx[:tag],
    "--source-commit", evidence_hash_fx[:commit],
    "--authorization", ReleasePublish.expected_authorization(evidence_hash_fx[:tag], evidence_hash_fx[:commit]),
    "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
    env: { "GH_TOKEN" => "fixture" }
  )
  report("publish rejects manifest evidence hash mismatch",
         !evidence_pub_st.success? &&
         (out + err).match?(/evidence|hash mismatch/) &&
         !File.exist?(gh_log),
         (out + err).lines.first&.strip)

  # Staged readiness and aggregate evidence must be revalidated by the M3
  # readiness join/readiness-report binding, not only pass SHA256SUMS and
  # validate_pair! archive binding.
  readiness_evidence_cases = [
    ["readiness-report", lambda do |staging, doc|
      readiness_path = File.join(staging, "evidence", "m3-readiness-report.json")
      readiness_doc = JSON.parse(File.read(readiness_path))
      readiness_doc["repo_git_commit"] = "0" * 40
      write_json(readiness_path, readiness_doc)
      doc["readiness"]["sha256"] = sha256_file(readiness_path)
      doc["readiness"]["bytes"] = File.size(readiness_path)
      doc
    end],
    ["aggregate-verdict", lambda do |staging, doc|
      aggregate_path = File.join(staging, "evidence", "linux-x86_64", "aggregate.json")
      aggregate_doc = JSON.parse(File.read(aggregate_path))
      aggregate_doc["verdict"] = "FAIL"
      write_json(aggregate_path, aggregate_doc)
      aggregate_sha = sha256_file(aggregate_path)
      doc.dig("targets", "linux-x86_64")["aggregate_sha256"] = aggregate_sha
      # Aggregate is staged evidence, not a published release asset; the
      # manifest target hash and SHA256SUMS manifest line are sufficient.
      doc
    end]
  ]
  rejected_readiness_evidence = readiness_evidence_cases.all? do |label, mutate|
    re_fx = clone_fixture(base_dir, File.join(tmp, "publish-readiness-evidence-#{label}"), base_fx)
    _o, _e, re_promote_st = run_tool("tools/release_promote.rb",
                                     *promote_args(re_fx, mode: "release-draft"))
    raise "fixture promote failed for readiness evidence case #{label}" unless re_promote_st.success?
    manifest_path = File.join(re_fx[:staging], "release-manifest.json")
    doc = JSON.parse(File.read(manifest_path))
    doc = mutate.call(re_fx[:staging], doc)
    refresh_staging_manifest.call(re_fx[:staging], doc)
    out, err, st = run_tool(
      "tools/release_publish.rb",
      "--staging", re_fx[:staging], "--repo", re_fx[:repo],
      "--version", re_fx[:version], "--tag", re_fx[:tag],
      "--source-commit", re_fx[:commit],
      "--authorization", ReleasePublish.expected_authorization(re_fx[:tag], re_fx[:commit]),
      "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute",
      env: { "GH_TOKEN" => "fixture" }
    )
    !st.success? && (out + err).include?("M3 readiness") && !File.exist?(gh_log)
  end
  report("publish rejects tampered staged readiness and aggregate evidence",
         rejected_readiness_evidence && !File.exist?(gh_log))

  missing_tag_fx = clone_fixture(base_dir, File.join(tmp, "publish-missing-tag"), base_fx)
  git_run(missing_tag_fx[:repo], "tag", "-d", missing_tag_fx[:tag])
  # The tag may be created after staging completes and before environment
  # approval: preflight and promote accept an absent tag, while publish
  # requires the existing matching tag only when publish-draft executes.
  _o_pre, err_pre, st_pre = run_tool(
    "tools/release_build.rb", "--validate-only",
    "--repo", missing_tag_fx[:repo], "--version", missing_tag_fx[:version],
    "--tag", missing_tag_fx[:tag], "--source-commit", missing_tag_fx[:commit]
  )
  _o_prom, err_prom, st_prom = run_tool(
    "tools/release_promote.rb", *promote_args(missing_tag_fx, mode: "release-draft")
  )
  report("preflight and staging accept absent tag (tag creation may follow staging)",
         st_pre.success? && st_prom.success?,
         (err_pre + err_prom).lines.first&.strip)
  expect_publish_failure(
    "missing operator-approved tag",
    ["--staging", missing_tag_fx[:staging], "--repo", missing_tag_fx[:repo],
     "--version", missing_tag_fx[:version], "--tag", missing_tag_fx[:tag],
     "--source-commit", missing_tag_fx[:commit],
     "--authorization", ReleasePublish.expected_authorization(missing_tag_fx[:tag], missing_tag_fx[:commit]),
     "--repository", "ttbc-dev/fixture", "--gh", fake_gh, "--execute"],
    env: { "GH_TOKEN" => "fixture" },
    expect_text: "absent"
  )
  git_run(missing_tag_fx[:repo], "tag", missing_tag_fx[:tag], missing_tag_fx[:commit])
  _o_post, err_post, st_post = run_tool(
    "tools/release_publish.rb",
    "--staging", missing_tag_fx[:staging], "--repo", missing_tag_fx[:repo],
    "--version", missing_tag_fx[:version], "--tag", missing_tag_fx[:tag],
    "--source-commit", missing_tag_fx[:commit],
    "--authorization", ReleasePublish.expected_authorization(missing_tag_fx[:tag], missing_tag_fx[:commit])
  )
  report("publish validation accepts tag created at exact commit after staging",
         st_post.success?, err_post.lines.first&.strip)
  report("failed publish negative controls invoke no gh", !File.exist?(gh_log))

  FileUtils.rm_f(gh_log)
  out, err, st = run_tool(
    "tools/release_publish.rb", *base_publish, "--authorization", auth, "--execute",
    env: { "GH_TOKEN" => "fixture" }
  )
  report("legacy release_publish --execute path is disabled and invokes no gh",
         !st.success? && (out + err).include?("legacy release_publish --execute path is disabled") &&
         !File.exist?(gh_log),
         (out + err).lines.first&.strip)
end

puts
if FAILED.empty?
  puts "release_automation_test: PASS"
else
  puts "release_automation_test: FAIL (#{FAILED.length})"
  exit 1
end
