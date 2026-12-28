#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-G distribution readiness gate (issue #66; frozen contract
# docs/m3-distribution-contract.md). Joins already candidate-bound
# evidence from the distribution gates (#62/#63/#64/#65) and native
# product-test reports for the required target platforms, validating
# that both targets cover the same source tree/toolchain/version with
# all required checks PASS and bound to one tarball/binary identity per
# target. It records observations/decisions; it does not grant release
# or licensing authorization (M4).
#
#   ruby tools/m3_readiness_gate.rb --inventory PATH \
#     --target darwin-arm64=AGGREGATE.json,NATIVE_REPORT.json \
#     --target linux-x86_64=AGGREGATE.json,NATIVE_REPORT.json \
#     --out REPORT.json [--require] [--repo DIR] [--self-test]
#
# Statuses: PASS / FAIL / NOT RUN. Missing target/report evidence is NOT
# RUN (exit 125) in optional mode and FAIL (exit 1) with --require. A
# rejected/failed invocation removes a pre-existing report at --out
# before validation and writes output atomically only on PASS/NOT RUN.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "time"
require_relative "dist_candidate_check"
require_relative "dist_evidence"
require_relative "native_test"
require_relative "test_discovery"

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)

module M3Readiness
  SCHEMA = "ruby-mcp-m3-readiness-report/1"
  AGGREGATE_SCHEMA = "ruby-mcp-evidence-report/1"
  NATIVE_SCHEMA = "ruby-mcp-native-test-report/1"
  TARGETS = {
    "darwin-arm64" => { "system" => "Darwin", "machine" => "arm64" },
    "linux-x86_64" => { "system" => "Linux", "machine" => "x86_64" }
  }.freeze
  REQUIRED_TARGETS = TARGETS.keys.sort.freeze

  class Error < StandardError; end

  module_function

  def sha256_file(path)
    Digest::SHA256.file(path).hexdigest
  end

  def sha256?(value)
    value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
  end

  def commit?(value)
    value.is_a?(String) && value.match?(/\A[0-9a-f]{40}\z/)
  end

  def source_tree_digest(root)
    # Candidate packaged source closure (same mapping as tools/package.sh
    # and tools/native_test.rb): lib/** plus the packaged examples files,
    # with examples/stdio_server/session.jsonl staged as
    # examples/session.jsonl; repo-only examples/README.md is excluded.
    NativeTest.source_tree_sha256(root)
  end

  def read_version(root)
    path = File.join(root, "lib", "ruby_mcp", "version.rb")
    text = File.file?(path) ? File.read(path) : ""
    match = text.match(/^[[:space:]]*VERSION = "([^"]+)"/)
    raise Error, "cannot read RubyMCP::VERSION from #{path}" unless match
    match[1]
  end

  def expected_repo(root)
    pins_path = File.join(root, "docs", "pins", "toolchain.json")
    begin
      pins = DistCandidate.expected_pins(pins_path)
    rescue DistCandidate::Error => e
      raise Error, "cannot read pins: #{e.message}"
    end
    {
      "version" => read_version(root),
      "source_tree_sha256" => source_tree_digest(root),
      "pins" => pins
    }
  end

  def parse_json(path, label)
    raise Error, "#{label} absent: #{path}" unless path && File.file?(path)
    doc = JSON.parse(File.read(path))
    raise Error, "#{label} #{path} is not a JSON object" unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    raise Error, "#{label} #{path} is not valid JSON: #{e.message.lines.first&.strip}"
  rescue SystemCallError => e
    raise Error, "cannot read #{label} #{path}: #{e.message}"
  end

  def parse_inventory(path)
    expected = begin
      DistEvidence.parse_inventory(path)
    rescue DistEvidence::Error => e
      raise Error, "inventory: #{e.message}"
    end
    optional = expected.reject { |_name, required| required }.keys
    raise Error, "inventory has optional case(s); readiness requires all gates required: #{optional.sort.join(', ')}" unless optional.empty?
    expected
  end

  def display_path(path, root)
    cwd = Dir.pwd
    return path[root.size + 1..] if path.start_with?("#{root}/")
    return path[cwd.size + 1..] if path.start_with?("#{cwd}/")
    path
  end

  def validate_aggregate(doc, path, path_display, label, target, candidate, expected_repo, inventory_abs, inventory_display, expected_inventory, root, repo_commit)
    where = "aggregate #{label}"
    raise Error, "#{where} schema #{doc['schema'].inspect} != #{AGGREGATE_SCHEMA}" unless doc["schema"] == AGGREGATE_SCHEMA
    raise Error, "#{where} kind #{doc['kind'].inspect} != \"aggregate\"" unless doc["kind"] == "aggregate"
    raise Error, "#{where} verdict #{doc['verdict'].inspect} != \"PASS\"" unless doc["verdict"] == "PASS"

    candidate_block = doc["candidate"]
    raise Error, "#{where} candidate missing" unless candidate_block.is_a?(Hash)
    expected_keys = %w[tarball_sha256 binary_sha256 source_tree_sha256 artifact_source_git_commit version platform_system platform_machine pins]
    extra = candidate_block.keys - expected_keys
    missing = expected_keys - candidate_block.keys
    raise Error, "#{where} candidate unexpected field(s): #{extra.sort.join(', ')}" unless extra.empty?
    raise Error, "#{where} candidate missing field(s): #{missing.sort.join(', ')}" unless missing.empty?
    %w[tarball_sha256 binary_sha256].each do |key|
      raise Error, "#{where} candidate #{key} malformed" unless sha256?(candidate_block[key])
    end
    raise Error, "#{where} candidate source_tree_sha256 malformed" unless sha256?(candidate_block["source_tree_sha256"])
    raise Error, "#{where} candidate artifact_source_git_commit malformed" unless commit?(candidate_block["artifact_source_git_commit"])
    begin
      _o, st = Open3.capture2e("git", "-C", root, "merge-base", "--is-ancestor",
                                candidate_block["artifact_source_git_commit"], repo_commit)
    rescue SystemCallError => e
      raise Error, "#{where} cannot verify candidate commit ancestry: #{e.message}"
    end
    unless st.success?
      raise Error, "#{where} candidate artifact_source_git_commit #{candidate_block['artifact_source_git_commit']} is not in checkout history (HEAD #{repo_commit})"
    end
    raise Error, "#{where} candidate version #{candidate_block['version'].inspect} != #{expected_repo['version'].inspect}" unless candidate_block["version"] == expected_repo["version"]
    unless candidate_block["platform_system"] == target["system"] && candidate_block["platform_machine"] == target["machine"]
      raise Error, "#{where} candidate platform #{candidate_block['platform_system']}/#{candidate_block['platform_machine']} != #{target['system']}/#{target['machine']}"
    end
    raise Error, "#{where} candidate pins != docs/pins/toolchain.json" unless candidate_block["pins"] == expected_repo["pins"]
    unless candidate_block["source_tree_sha256"] == expected_repo["source_tree_sha256"]
      raise Error, "#{where} candidate source_tree_sha256 #{candidate_block['source_tree_sha256']} != checkout source tree #{expected_repo['source_tree_sha256']} — stale/changed product source"
    end

    checks = doc["checks"]
    raise Error, "#{where} checks must be an array" unless checks.is_a?(Array)
    names = {}
    checks.each_with_index do |check, i|
      cw = "#{where} check #{i + 1}"
      raise Error, "#{cw} must be an object" unless check.is_a?(Hash)
      name = check["name"]
      raise Error, "#{cw} name missing" unless name.is_a?(String) && !name.empty?
      raise Error, "#{where} duplicate check #{name.inspect}" if names.key?(name)
      names[name] = check
      raise Error, "#{where} check #{name} status #{check['status'].inspect} != \"PASS\"" unless check["status"] == "PASS"
      raise Error, "#{where} check #{name} has non-string gate" unless check["gate"].is_a?(String) && !check["gate"].empty?
      raise Error, "#{where} check #{name} has non-string report" unless check["report"].is_a?(String) && !check["report"].empty?
      {
        "verified_tarball_sha256" => candidate_block["tarball_sha256"],
        "verified_binary_sha256" => candidate_block["binary_sha256"],
        "verified_source_tree_sha256" => candidate_block["source_tree_sha256"],
        "verified_source_git_commit" => candidate_block["artifact_source_git_commit"]
      }.each do |key, want|
        raise Error, "#{where} check #{name} #{key} #{check[key].inspect} != candidate #{want.inspect} — cross-candidate or unbound evidence" unless check[key] == want
      end
    end
    missing_checks = expected_inventory.keys - names.keys
    unexpected = names.keys - expected_inventory.keys
    raise Error, "#{where} missing required case(s): #{missing_checks.sort.join(', ')}" unless missing_checks.empty?
    raise Error, "#{where} unexpected case(s): #{unexpected.sort.join(', ')}" unless unexpected.empty?

    inv = doc["inventory"]
    raise Error, "#{where} inventory block missing" unless inv.is_a?(Hash)
    begin
      want_sha = sha256_file(inventory_abs)
    rescue SystemCallError => e
      raise Error, "#{where} cannot hash inventory: #{e.message}"
    end
    raise Error, "#{where} inventory sha256 != #{inventory_display}" unless inv["sha256"] == want_sha
    required = inv["required"]
    raise Error, "#{where} inventory required list missing" unless required.is_a?(Array)
    raise Error, "#{where} inventory required list != expected cases" unless required.sort == expected_inventory.keys.sort

    {
      "label" => label,
      "status" => "PASS",
      "platform" => target,
      "tarball_sha256" => candidate_block["tarball_sha256"],
      "binary_sha256" => candidate_block["binary_sha256"],
      "source_tree_sha256" => candidate_block["source_tree_sha256"],
      "artifact_source_git_commit" => candidate_block["artifact_source_git_commit"],
      "version" => candidate_block["version"],
      "pins" => candidate_block["pins"],
      "distribution_cases" => checks.size,
      "aggregate_path" => path_display,
      "aggregate_sha256" => sha256_file(path),
      "inventory" => { "path" => inventory_display, "sha256" => want_sha }
    }
  end

  def validate_native_report(doc, path, path_display, label, target, candidate, expected_repo, expected_entries)
    where = "native report #{label}"
    raise Error, "#{where} schema #{doc['schema'].inspect} != #{NATIVE_SCHEMA}" unless doc["schema"] == NATIVE_SCHEMA
    raise Error, "#{where} status #{doc['status'].inspect} != \"PASS\"" unless doc["status"] == "PASS"
    raise Error, "#{where} verdict #{doc['verdict'].inspect} != \"PASS\"" unless doc["verdict"] == "PASS"
    platform = doc["platform"]
    unless platform.is_a?(Hash) && platform["system"] == target["system"] && platform["machine"] == target["machine"]
      raise Error, "#{where} platform #{platform.inspect} != #{target['system']}/#{target['machine']}"
    end
    raise Error, "#{where} pins != docs/pins/toolchain.json" unless doc["pins"] == expected_repo["pins"]
    raise Error, "#{where} source_git_commit malformed" unless commit?(doc["source_git_commit"])
    unless doc["source_git_commit"] == candidate["artifact_source_git_commit"]
      raise Error, "#{where} source_git_commit #{doc['source_git_commit']} != candidate artifact commit #{candidate['artifact_source_git_commit']}"
    end
    raise Error, "#{where} source_tree_sha256 malformed" unless sha256?(doc["source_tree_sha256"])
    unless doc["source_tree_sha256"] == candidate["source_tree_sha256"]
      raise Error, "#{where} source_tree_sha256 != candidate source tree"
    end
    compiler = doc["compiler"]
    version = compiler.is_a?(Hash) ? compiler["version"] : nil
    pin_short = expected_repo["pins"]["spinel_commit"][0, 8]
    unless version.is_a?(String) && version.include?(pin_short)
      raise Error, "#{where} compiler version #{version.inspect} does not include pinned Spinel #{pin_short}"
    end
    entries = doc["entries_discovered"]
    raise Error, "#{where} entries_discovered must be a positive integer" unless entries.is_a?(Integer) && entries.positive?
    expected_count = expected_entries.size
    raise Error, "#{where} entries_discovered #{entries} != discovered product test entries #{expected_count}" unless entries == expected_count
    cases = doc["cases"]
    raise Error, "#{where} cases must be an object" unless cases.is_a?(Hash)
    raise Error, "#{where} cases count #{cases.size} != entries_discovered #{entries}" unless cases.size == entries
    missing_tests = expected_entries - cases.keys
    extra_tests = cases.keys - expected_entries
    raise Error, "#{where} missing discovered test entry/entries: #{missing_tests.sort.join(', ')}" unless missing_tests.empty?
    raise Error, "#{where} unexpected test entry/entries: #{extra_tests.sort.join(', ')}" unless extra_tests.empty?
    nonpass = cases.reject { |_entry, status| status == "PASS" }
    raise Error, "#{where} non-PASS case(s): #{nonpass.keys.sort.join(', ')}" unless nonpass.empty?
    failures = doc["failures"]
    raise Error, "#{where} failures must be an array" unless failures.is_a?(Array)
    raise Error, "#{where} failures non-empty: #{failures.inspect}" unless failures.empty?
    raise Error, "#{where} exit_status != 0" unless doc["exit_status"] == 0
    {
      "label" => label,
      "status" => "PASS",
      "entries" => entries,
      "source_tree_sha256" => doc["source_tree_sha256"],
      "source_git_commit" => doc["source_git_commit"],
      "native_report_path" => path_display,
      "native_report_sha256" => sha256_file(path)
    }
  end

  def validate(opts, require_mode: false)
    root = File.expand_path(opts.fetch(:repo))
    inventory_path = File.expand_path(opts.fetch(:inventory))
    inventory_display = display_path(inventory_path, root)
    targets = opts.fetch(:targets)
    raise Error, "inventory absent: #{inventory_path}" unless File.file?(inventory_path)
    expected_inventory = parse_inventory(inventory_path)
    expected_repo = expected_repo(root)
    expected_entries = TestDiscovery.entries(root)
    raise Error, "no product test entries discovered under #{root}/test" if expected_entries.empty?
    repo_commit = begin
      out, st = Open3.capture2e("git", "-C", root, "rev-parse", "HEAD")
      st.success? ? out.strip : ""
    rescue SystemCallError
      ""
    end
    raise Error, "cannot resolve checkout git HEAD for #{root}; candidate commit cannot be bound" unless commit?(repo_commit)

    supplied = {}
    targets.each do |label, paths|
      unless TARGETS.key?(label)
        raise Error, "unknown target label #{label.inspect} (expected #{REQUIRED_TARGETS.join(', ')})"
      end
      raise Error, "duplicate target #{label}" if supplied.key?(label)
      supplied[label] = paths
    end
    missing_labels = REQUIRED_TARGETS - supplied.keys.sort
    unless missing_labels.empty?
      if require_mode
        raise Error, "missing required target(s): #{missing_labels.join(', ')}"
      else
        return { status: "NOT RUN", report: nil, missing: missing_labels }
      end
    end

    target_results = {}
    artifacts = {}
    checks = []
    commits = {}
    supplied.keys.sort.each do |label|
      paths = supplied[label]
      aggregate_path = paths[:aggregate]
      native_path = paths[:native_report]
      if !File.file?(aggregate_path) || !File.file?(native_path)
        if require_mode
          missing = []
          missing << "aggregate #{aggregate_path}" unless File.file?(aggregate_path)
          missing << "native report #{native_path}" unless File.file?(native_path)
          raise Error, "target #{label} missing evidence file(s): #{missing.join(', ')}"
        else
          return { status: "NOT RUN", report: nil, missing: [label] }
        end
      end
      agg_doc = parse_json(aggregate_path, "aggregate #{label}")
      target = TARGETS[label]
      agg_info = validate_aggregate(agg_doc, aggregate_path, display_path(aggregate_path, root),
                                    label, target, agg_doc["candidate"], expected_repo,
                                    inventory_path, inventory_display,
                                    expected_inventory, root, repo_commit)
      native_doc = parse_json(native_path, "native report #{label}")
      native_info = validate_native_report(native_doc, native_path,
                                           display_path(native_path, root), label,
                                           target, agg_doc["candidate"], expected_repo, expected_entries)
      commits[label] = agg_doc["candidate"]["artifact_source_git_commit"]
      target_results[label] = {
        "status" => "PASS",
        "platform" => target,
        "version" => agg_info["version"],
        "tarball_sha256" => agg_info["tarball_sha256"],
        "binary_sha256" => agg_info["binary_sha256"],
        "source_tree_sha256" => agg_info["source_tree_sha256"],
        "artifact_source_git_commit" => agg_info["artifact_source_git_commit"],
        "distribution_cases" => agg_info["distribution_cases"],
        "native_test_entries" => native_info["entries"],
        "pins" => agg_info["pins"]
      }
      artifacts[label] = {
        "aggregate" => { "path" => agg_info["aggregate_path"], "sha256" => agg_info["aggregate_sha256"] },
        "native_report" => { "path" => native_info["native_report_path"], "sha256" => native_info["native_report_sha256"] }
      }
      checks << {
        "name" => "distribution-evidence:#{label}",
        "status" => "PASS",
        "tarball_sha256" => agg_info["tarball_sha256"],
        "binary_sha256" => agg_info["binary_sha256"],
        "source_tree_sha256" => agg_info["source_tree_sha256"],
        "artifact_source_git_commit" => agg_info["artifact_source_git_commit"],
        "cases" => agg_info["distribution_cases"]
      }
      checks << {
        "name" => "native-product-tests:#{label}",
        "status" => "PASS",
        "source_tree_sha256" => native_info["source_tree_sha256"],
        "source_git_commit" => native_info["source_git_commit"],
        "entries" => native_info["entries"]
      }
    end
    unless commits.values.uniq.size == 1
      raise Error, "targets disagree on artifact source commit: #{commits.inspect} — cross-candidate evidence"
    end
    report = {
      "schema" => SCHEMA,
      "kind" => "gate",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "status" => "PASS",
      "verdict" => "PASS",
      "version" => expected_repo["version"],
      "source_tree_sha256" => expected_repo["source_tree_sha256"],
      "pins" => expected_repo["pins"],
      "required_targets" => REQUIRED_TARGETS,
      "artifact_source_git_commit" => commits.values.first,
      "repo_git_commit" => commit?(repo_commit) ? repo_commit : nil,
      "inventory" => { "path" => inventory_display, "sha256" => sha256_file(inventory_path) },
      "targets" => target_results,
      "artifacts" => artifacts,
      "checks" => checks,
      "findings" => []
    }
    { status: "PASS", report: report, missing: [] }
  end

  def write_output(path, doc)
    FileUtils.mkdir_p(File.dirname(path))
    tmp = "#{path}.tmp"
    File.write(tmp, JSON.pretty_generate(doc) + "\n")
    File.rename(tmp, path)
  end

  def parse_args(argv)
    opts = { targets: {}, require: false, repo: ROOT, inventory: nil, out: nil, self_test: false }
    i = 0
    while i < argv.length
      arg = argv[i]
      case arg
      when "--self-test"
        opts[:self_test] = true
        i += 1
      when "--require"
        opts[:require] = true
        i += 1
      when "--inventory", "--out", "--repo", "--target"
        value = argv[i + 1]
        if value.nil? || value.empty? || value.start_with?("--")
          raise ArgumentError, "#{arg} requires a value"
        end
        case arg
        when "--inventory" then opts[:inventory] = value
        when "--out" then opts[:out] = File.expand_path(value)
        when "--repo" then opts[:repo] = File.expand_path(value)
        when "--target"
          label, rest = value.split("=", 2)
          aggregate, native = rest.to_s.split(",", 2)
          if label.to_s.empty? || aggregate.to_s.empty? || native.to_s.empty?
            raise ArgumentError, "--target expects LABEL=AGGREGATE,NATIVE_REPORT"
          end
          (opts[:targets][label] ||= []) << { aggregate: File.expand_path(aggregate), native_report: File.expand_path(native) }
        end
        i += 2
      else
        raise ArgumentError, "unknown argument #{arg}"
      end
    end
    opts
  end

  def run_cli(argv)
    # Clear a stale report before ANY validation, including usage errors.
    stripped = argv.dup
    stripped.each_with_index do |arg, idx|
      if arg == "--out" && stripped[idx + 1]
        out = stripped[idx + 1]
        FileUtils.rm_f(File.expand_path(out)) unless out.start_with?("--")
      end
    end
    opts = parse_args(argv)
    return self_test ? 0 : 1 if opts[:self_test]
    out = opts[:out]
    raise ArgumentError, "--inventory is required" unless opts[:inventory]
    raise ArgumentError, "--out is required" unless out
    unknown = opts[:targets].keys - REQUIRED_TARGETS
    unless unknown.empty?
      raise ArgumentError, "unknown target label(s): #{unknown.sort.join(', ')} (expected #{REQUIRED_TARGETS.join(', ')})"
    end
    targets = opts[:targets].transform_values do |entries|
      raise ArgumentError, "duplicate --target for same label" unless entries.size == 1
      entries.first
    end
    opts[:targets] = targets
    result = validate(opts, require_mode: opts[:require])
    if result[:status] == "NOT RUN"
      doc = {
        "schema" => SCHEMA, "kind" => "gate",
        "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "status" => "NOT RUN", "verdict" => "NOT RUN",
        "missing_targets" => result[:missing],
        "errors" => ["missing target evidence: #{result[:missing].join(', ')}"]
      }
      write_output(out, doc)
      puts "m3-readiness-gate: NOT RUN (missing #{result[:missing].join(', ')})"
      return 125
    end
    write_output(out, result[:report])
    puts "m3-readiness-gate: PASS (#{result[:report]['required_targets'].join(', ')}; source tree #{result[:report]['source_tree_sha256'][0, 12]}…, commit #{result[:report]['artifact_source_git_commit'][0, 12]})"
    0
  rescue ArgumentError => e
    warn "m3-readiness-gate: FAIL - #{e.message}"
    2
  rescue Error => e
    warn "m3-readiness-gate: FAIL - #{e.message}"
    1
  end

  def self_test
    require "tmpdir"
    passed = 0
    failed = 0
    check = lambda do |ok, label, detail = nil|
      ok ? passed += 1 : failed += 1
      puts "  #{ok ? 'ok  ' : 'FAIL'} #{label}#{detail && !ok ? " — #{detail}" : ''}"
    end

    Dir.mktmpdir("m3-readiness-selftest") do |dir|
      root = File.join(dir, "repo")
      FileUtils.mkdir_p(File.join(root, "lib/ruby_mcp"))
      FileUtils.mkdir_p(File.join(root, "examples"))
      FileUtils.mkdir_p(File.join(root, "test"))
      FileUtils.mkdir_p(File.join(root, "docs/pins"))
      File.write(File.join(root, "test/a_test.rb"), "# fixture\n")
      File.write(File.join(root, "test/b_test.rb"), "# fixture\n")
      File.write(File.join(root, "lib/ruby_mcp/version.rb"), "module RubyMCP\n  VERSION = \"0.0.0\"\nend\n")
      File.write(File.join(root, "examples/stdio_server.rb"), "# fixture\n")
      pins_src = File.join(ROOT, "docs/pins/toolchain.json")
      FileUtils.cp(pins_src, File.join(root, "docs/pins/toolchain.json"))
      out, st = Open3.capture2e("git", "-C", root, "init", "-q")
      raise "self-test git init failed: #{out}" unless st.success?
      out, st = Open3.capture2e("git", "-C", root, "add", "-A")
      raise "self-test git add failed: #{out}" unless st.success?
      out, st = Open3.capture2e("git", "-C", root, "-c", "user.email=test@example.com",
                                "-c", "user.name=test", "-c", "commit.gpgsign=false",
                                "commit", "-q", "-m", "fixture")
      raise "self-test git commit failed: #{out}" unless st.success?
      commit, st = Open3.capture2e("git", "-C", root, "rev-parse", "HEAD")
      raise "self-test git rev-parse failed" unless st.success?
      commit = commit.strip
      repo = expected_repo(root)
      inv = { "build-manifest" => true, "measurement" => true }
      inv_path = File.join(dir, "inventory.json")
      File.write(inv_path,
                 JSON.pretty_generate({ "schema" => "ruby-mcp-evidence-inventory/1",
                                        "cases" => inv.keys.map { |n| { "name" => n, "required" => true } } }) + "\n")
      inv_sha = sha256_file(inv_path)
      mk_agg = lambda do |system, machine, tarball, binary|
        {
          "schema" => AGGREGATE_SCHEMA, "kind" => "aggregate", "verdict" => "PASS",
          "candidate" => {
            "tarball_sha256" => tarball, "binary_sha256" => binary,
            "source_tree_sha256" => repo["source_tree_sha256"],
            "artifact_source_git_commit" => commit,
            "version" => repo["version"],
            "platform_system" => system, "platform_machine" => machine,
            "pins" => repo["pins"]
          },
          "inventory" => { "path" => "inventory.json", "sha256" => inv_sha,
                           "required" => inv.keys.sort, "optional" => [] },
          "checks" => inv.keys.map do |name|
            { "name" => name, "gate" => "test", "status" => "PASS", "report" => "r.json",
              "verified_tarball_sha256" => tarball, "verified_binary_sha256" => binary,
              "verified_source_tree_sha256" => repo["source_tree_sha256"],
              "verified_source_git_commit" => commit }
          end
        }
      end
      mk_native = lambda do |system, machine|
        {
          "schema" => NATIVE_SCHEMA, "kind" => "gate", "status" => "PASS", "verdict" => "PASS",
          "platform" => { "system" => system, "machine" => machine },
          "pins" => repo["pins"], "source_git_commit" => commit,
          "source_tree_sha256" => repo["source_tree_sha256"],
          "compiler" => { "version" => "spinel unreleased (#{repo['pins']['spinel_commit'][0, 8]}) [cc]" },
          "entries_discovered" => 2, "cases" => { "test/a_test.rb" => "PASS", "test/b_test.rb" => "PASS" },
          "failures" => [], "exit_status" => 0
        }
      end
      agg_mac = mk_agg.call("Darwin", "arm64", "1" * 64, "2" * 64)
      agg_lin = mk_agg.call("Linux", "x86_64", "3" * 64, "4" * 64)
      nat_mac = mk_native.call("Darwin", "arm64")
      nat_lin = mk_native.call("Linux", "x86_64")
      write = lambda do |name, doc|
        p = File.join(dir, name)
        File.write(p, JSON.pretty_generate(doc) + "\n")
        p
      end
      am = write.call("am.json", agg_mac)
      al = write.call("al.json", agg_lin)
      nm = write.call("nm.json", nat_mac)
      nl = write.call("nl.json", nat_lin)
      opts = { repo: root, inventory: inv_path,
               targets: { "darwin-arm64" => { aggregate: am, native_report: nm },
                          "linux-x86_64" => { aggregate: al, native_report: nl } } }
      res = validate(opts, require_mode: true)
      check.call(res[:status] == "PASS" && res[:report]["targets"].size == 2,
                 "valid two-platform evidence -> PASS")
      begin
        validate(opts.merge(targets: { "darwin-arm64" => { aggregate: am, native_report: nm } }), require_mode: true)
        check.call(false, "missing target rejected in required mode")
      rescue Error => e
        check.call(e.message.include?("missing required target"), "missing target rejected in required mode", e.message)
      end
      opt = validate(opts.merge(targets: { "darwin-arm64" => { aggregate: am, native_report: nm } }), require_mode: false)
      check.call(opt[:status] == "NOT RUN" && opt[:missing] == ["linux-x86_64"],
                 "missing target NOT RUN in optional mode")
      bad = JSON.parse(JSON.generate(agg_lin))
      bad["checks"][0]["verified_binary_sha256"] = "f" * 64
      begin
        validate(opts.merge(targets: opts[:targets].merge("linux-x86_64" => { aggregate: write.call("bad-agg.json", bad), native_report: nl })), require_mode: true)
        check.call(false, "cross-candidate check binding rejected")
      rescue Error => e
        check.call(e.message.include?("cross-candidate"), "cross-candidate check binding rejected", e.message)
      end
      badn = JSON.parse(JSON.generate(nat_lin))
      badn["cases"]["test/b_test.rb"] = "FAIL"
      badn["failures"] = ["test/b_test.rb"]
      begin
        validate(opts.merge(targets: opts[:targets].merge("linux-x86_64" => { aggregate: al, native_report: write.call("bad-nat.json", badn) })), require_mode: true)
        check.call(false, "native report non-PASS entry rejected")
      rescue Error => e
        check.call(e.message.include?("non-PASS case"), "native report non-PASS entry rejected", e.message)
      end
      badn2 = JSON.parse(JSON.generate(nat_lin))
      badn2["entries_discovered"] = 1
      badn2["cases"] = { "test/a_test.rb" => "PASS" }
      begin
        validate(opts.merge(targets: opts[:targets].merge("linux-x86_64" => { aggregate: al, native_report: write.call("bad-nat2.json", badn2) })), require_mode: true)
        check.call(false, "native report fabricated entry set rejected")
      rescue Error => e
        check.call(e.message.include?("entries_discovered") || e.message.include?("main_entries"),
                   "native report fabricated entry set rejected", e.message)
      end
    end

    puts "m3-readiness-gate self-test: #{passed} ok / #{failed} bad"
    failed.zero?
  end
end

if __FILE__ == $PROGRAM_NAME
  exit M3Readiness.run_cli(ARGV.dup)
end
