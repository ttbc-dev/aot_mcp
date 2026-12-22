# frozen_string_literal: true

# Evidence aggregation and candidate-identity join (M3-C, issue #62;
# final aggregation path for #66). Joins per-gate verification manifests
# and gate reports against one candidate manifest and an expected case
# inventory, rejecting cross-candidate, malformed, substituted, missing
# or incomplete evidence.
#
#   ruby tools/dist_evidence.rb --manifest CANDIDATE_MANIFEST.json \
#     --inventory INVENTORY.json --report REPORT.json [--report ...] \
#     [--out AGGREGATE.json] [--require] [--self-test]
#
# Accepted report shapes:
#   - ruby-mcp-dist-manifest/1 kind "verification" (tools/dist_verify.sh
#     output): artifact {tarball_sha256, binary_sha256},
#     artifact_source_tree_sha256, artifact_source_git_commit, version,
#     platform, pins, checks[]
#   - ruby-mcp-gate-report/1 kind "gate" (later M3-D/E/F gates): same
#     candidate identity fields plus gate name and checks[]
#   Each check carries name, status (PASS/FAIL/SKIPPED/NOT RUN/TIMEOUT/
#   COMPILE-FAIL/ERROR) and verified_{tarball,binary,source_tree}_sha256
#   + verified_source_git_commit. Executed checks must bind to the
#   candidate identity; SKIPPED/NOT RUN checks must carry null bindings.
#
# Inventory shape (ruby-mcp-evidence-inventory/1):
#   {"schema": "ruby-mcp-evidence-inventory/1",
#    "cases": [{"name": "build-manifest", "required": true}, ...]}
# Every required expected case must be present with PASS; unexpected or
# duplicate cases fail; non-PASS/missing optional cases fail only under
# --require. Any non-PASS required case or missing report fails.
#
# Parsed with the harness CRuby's JSON (never text matching).

require "json"
require "digest"
require "fileutils"
require_relative "dist_candidate_check"

module DistEvidence
  MANIFEST_SCHEMA = "ruby-mcp-dist-manifest/1"
  GATE_SCHEMA = "ruby-mcp-gate-report/1"
  INVENTORY_SCHEMA = "ruby-mcp-evidence-inventory/1"
  AGGREGATE_SCHEMA = "ruby-mcp-evidence-report/1"
  PIN_KEYS = %w[
    spinel_ref spinel_commit cruby_development cruby_minimum_series protocol_revision
  ].freeze
  STATUSES = ["PASS", "FAIL", "SKIPPED", "NOT RUN", "TIMEOUT", "COMPILE-FAIL", "ERROR"].freeze
  BINDING_KEYS = %w[
    verified_tarball_sha256 verified_binary_sha256
    verified_source_tree_sha256 verified_source_git_commit
  ].freeze

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  def sha256?(value)
    value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
  end

  def commit?(value)
    value.is_a?(String) && value.match?(/\A[0-9a-f]{40}\z/)
  end

  def parse_json(path, label)
    fail!("#{label} #{path} absent") unless path && File.file?(path)
    doc = JSON.parse(File.read(path))
    fail!("#{label} #{path} is not a JSON object") unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    fail!("#{label} #{path} is not valid JSON: #{e.message.lines.first&.strip}")
  rescue SystemCallError => e
    fail!("cannot read #{label} #{path}: #{e.message}")
  end

  def parse_pins(doc, label)
    pins = doc["pins"]
    fail!("#{label} pins must be an object") unless pins.is_a?(Hash)
    fail!("#{label} pins keys #{pins.keys.sort.inspect} != #{PIN_KEYS.sort.inspect}") unless pins.keys.sort == PIN_KEYS.sort
    out = {}
    PIN_KEYS.each do |key|
      value = pins[key]
      fail!("#{label} pins.#{key} must be a non-empty string") unless value.is_a?(String) && !value.empty?
      out[key] = value
    end
    out
  end

  def parse_identity(doc, label)
    artifact = doc["artifact"]
    fail!("#{label} artifact must be an object") unless artifact.is_a?(Hash)
    tarball_sha = artifact["tarball_sha256"]
    binary_sha = artifact["binary_sha256"]
    fail!("#{label} artifact.tarball_sha256 is not a 64-hex SHA256") unless sha256?(tarball_sha)
    fail!("#{label} artifact.binary_sha256 is not a 64-hex SHA256") unless sha256?(binary_sha)
    tree_sha = doc["artifact_source_tree_sha256"]
    fail!("#{label} artifact_source_tree_sha256 is not a 64-hex SHA256") unless sha256?(tree_sha)
    source_commit = doc["artifact_source_git_commit"]
    fail!("#{label} artifact_source_git_commit is not a 40-hex commit") unless commit?(source_commit)
    version = doc["version"]
    fail!("#{label} version must be a non-empty string") unless version.is_a?(String) && !version.empty?
    platform = doc["platform"]
    fail!("#{label} platform must be an object") unless platform.is_a?(Hash)
    %w[system machine].each do |key|
      unless platform[key].is_a?(String) && !platform[key].empty?
        fail!("#{label} platform.#{key} must be a non-empty string")
      end
    end
    if doc.key?("source_git_commit") && !doc["source_git_commit"].nil? && !commit?(doc["source_git_commit"])
      fail!("#{label} source_git_commit is not a 40-hex commit")
    end
    {
      "tarball_sha256" => tarball_sha,
      "binary_sha256" => binary_sha,
      "source_tree_sha256" => tree_sha,
      "artifact_source_git_commit" => source_commit,
      "version" => version,
      "platform_system" => platform["system"],
      "platform_machine" => platform["machine"],
      "pins" => parse_pins(doc, label)
    }
  end

  def validate_integrity(doc, identity, label)
    fail!("#{label} integrity block missing — verification evidence requires before/after hashes") unless doc.key?("integrity")

    integ = doc["integrity"]
    fail!("#{label} integrity must be an object") unless integ.is_a?(Hash)
    fail!("#{label} integrity.unchanged is false or missing — artifact changed during verification") unless integ["unchanged"] == true
    expected = {
      "tarball_sha256_before" => identity["tarball_sha256"],
      "tarball_sha256_after" => identity["tarball_sha256"],
      "binary_sha256_before" => identity["binary_sha256"],
      "binary_sha256_after" => identity["binary_sha256"],
      "source_tree_sha256_before" => identity["source_tree_sha256"],
      "source_tree_sha256_after" => identity["source_tree_sha256"]
    }
    expected.each do |key, want|
      fail!("#{label} integrity missing #{key}") unless integ.key?(key)
      fail!("#{label} integrity.#{key} #{integ[key].inspect} != candidate identity #{want.inspect}") unless integ[key] == want
    end
  end

  def parse_checks(doc, label, identity)
    checks = doc["checks"]
    fail!("#{label} checks must be a non-empty array") unless checks.is_a?(Array) && !checks.empty?
    checks.each_with_index do |check, i|
      where = "#{label} check #{i + 1}"
      fail!("#{where} must be an object") unless check.is_a?(Hash)
      name = check["name"]
      fail!("#{where} name must be a non-empty string") unless name.is_a?(String) && !name.empty?
      where = "#{label} check #{name}"
      status = check["status"]
      fail!("#{where} has unknown status #{status.inspect}") unless STATUSES.include?(status)
      BINDING_KEYS.each do |key|
        fail!("#{where} missing binding field #{key}") unless check.key?(key)
      end
      if status == "SKIPPED" || status == "NOT RUN"
        BINDING_KEYS.each do |key|
          fail!("#{where} is #{status} but carries a non-null #{key} binding") unless check[key].nil?
        end
      else
        expected = {
          "verified_tarball_sha256" => identity["tarball_sha256"],
          "verified_binary_sha256" => identity["binary_sha256"],
          "verified_source_tree_sha256" => identity["source_tree_sha256"],
          "verified_source_git_commit" => identity["artifact_source_git_commit"]
        }
        expected.each do |key, want|
          unless check[key] == want
            fail!("#{where} #{key} #{check[key].inspect} does not match candidate identity #{want.inspect} — cross-candidate or unbound evidence")
          end
        end
      end
    end
    checks
  end

  def parse_report(path, candidate_identity)
    doc = parse_json(path, "report")
    schema = doc["schema"]
    label = "report #{File.basename(path)}"
    case schema
    when MANIFEST_SCHEMA
      fail!("#{label} kind #{doc['kind'].inspect} is not \"verification\"") unless doc["kind"] == "verification"
      identity = parse_identity(doc, label)
      gate = "verification"
    when GATE_SCHEMA
      fail!("#{label} kind #{doc['kind'].inspect} is not \"gate\"") unless doc["kind"] == "gate"
      gate = doc["gate"]
      fail!("#{label} gate must be a non-empty string") unless gate.is_a?(String) && !gate.empty?
      identity = parse_identity(doc, label)
    else
      fail!("#{label} schema #{schema.inspect} is not #{MANIFEST_SCHEMA} or #{GATE_SCHEMA}")
    end
    unless identity == candidate_identity
      differing = identity.keys.reject { |k| identity[k] == candidate_identity[k] }
      fail!("#{label} candidate identity mismatch on #{differing.join(', ')} — cross-candidate or substituted report")
    end
    validate_integrity(doc, candidate_identity, label) if schema == MANIFEST_SCHEMA
    checks = parse_checks(doc, label, identity)
    { gate: gate, checks: checks, path: path }
  end

  def parse_inventory(path)
    doc = parse_json(path, "inventory")
    fail!("inventory schema #{doc['schema'].inspect} is not #{INVENTORY_SCHEMA}") unless doc["schema"] == INVENTORY_SCHEMA
    cases = doc["cases"]
    fail!("inventory cases must be a non-empty array") unless cases.is_a?(Array) && !cases.empty?
    expected = {}
    cases.each_with_index do |entry, i|
      where = "inventory case #{i + 1}"
      fail!("#{where} must be an object") unless entry.is_a?(Hash)
      name = entry["name"]
      fail!("#{where} name must be a non-empty string") unless name.is_a?(String) && !name.empty?
      unknown = entry.keys - %w[name required]
      fail!("#{where} has unexpected field(s): #{unknown.sort.join(', ')}") unless unknown.empty?
      required = entry.key?("required") ? entry["required"] : true
      fail!("#{where} required must be true or false") unless [true, false].include?(required)
      fail!("inventory has duplicate case #{name.inspect}") if expected.key?(name)
      expected[name] = required
    end
    expected
  end

  def validate(manifest_path:, inventory_path:, report_paths:, require_mode: false)
    candidate_doc = parse_json(manifest_path, "candidate manifest")
    begin
      DistCandidate.validate_structure(candidate_doc, "candidate manifest")
    rescue DistCandidate::Error => e
      fail!(e.message)
    end
    candidate = parse_identity(candidate_doc, "candidate manifest")
    expected = parse_inventory(inventory_path)
    fail!("no reports supplied") if report_paths.nil? || report_paths.empty?

    joined = {}
    reports = report_paths.map do |path|
      report = parse_report(path, candidate)
      report[:checks].each do |check|
        name = check["name"]
        fail!("duplicate check #{name.inspect} across reports") if joined.key?(name)
        joined[name] = { "check" => check, "gate" => report[:gate], "report" => path }
      end
      report
    end

    unexpected = joined.keys - expected.keys
    fail!("unexpected case(s) not in expected inventory: #{unexpected.sort.join(', ')}") unless unexpected.empty?

    expected.each do |name, required|
      entry = joined[name]
      if entry.nil?
        if required
          fail!("missing required case #{name.inspect} (incomplete evidence)")
        elsif require_mode
          fail!("missing expected case #{name.inspect} in required mode (incomplete evidence)")
        end
        next
      end
      status = entry["check"]["status"]
      next if status == "PASS"

      if required
        fail!("required case #{name.inspect} has status #{status.inspect}, not PASS")
      elsif require_mode
        fail!("optional case #{name.inspect} has status #{status.inspect} in required mode")
      end
    end

    ordered = expected.keys.filter_map do |name|
      entry = joined[name]
      next unless entry
      {
        "name" => name,
        "gate" => entry["gate"],
        "status" => entry["check"]["status"],
        "report" => entry["report"],
        "verified_tarball_sha256" => entry["check"]["verified_tarball_sha256"],
        "verified_binary_sha256" => entry["check"]["verified_binary_sha256"],
        "verified_source_tree_sha256" => entry["check"]["verified_source_tree_sha256"],
        "verified_source_git_commit" => entry["check"]["verified_source_git_commit"]
      }
    end

    {
      "schema" => AGGREGATE_SCHEMA,
      "kind" => "aggregate",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "candidate" => candidate,
      "inventory" => {
        "path" => inventory_path,
        "sha256" => Digest::SHA256.file(inventory_path).hexdigest,
        "required" => expected.select { |_k, v| v }.keys,
        "optional" => expected.reject { |_k, v| v }.keys
      },
      "reports" => reports.map { |r| { "path" => r[:path], "gate" => r[:gate] } },
      "checks" => ordered,
      "verdict" => "PASS"
    }
  end

  def run_cli(argv)
    return self_test if argv.delete("--self-test")

    require_mode = argv.delete("--require") ? true : false
    manifest = nil
    inventory = nil
    out = nil
    reports = []
    until argv.empty?
      flag = argv.shift
      case flag
      when "--manifest", "--inventory", "--report", "--out"
        value = argv.shift
        if value.nil? || value.empty?
          warn "dist-evidence: FAIL - #{flag} requires a value"
          return 2
        end
        case flag
        when "--manifest" then manifest = value
        when "--inventory" then inventory = value
        when "--report" then reports << value
        when "--out" then out = value
        end
      else
        warn "usage: dist_evidence.rb --manifest PATH --inventory PATH --report PATH [--report ...] [--out PATH] [--require] [--self-test]"
        return 2
      end
    end
    unless manifest && inventory && !reports.empty?
      warn "usage: dist_evidence.rb --manifest PATH --inventory PATH --report PATH [--report ...] [--out PATH] [--require] [--self-test]"
      return 2
    end

    # A previous PASS aggregate must never survive a failed or rejected
    # join as if it were fresh evidence (same rule as dist_verify --out).
    if out
      FileUtils.mkdir_p(File.dirname(out))
      File.delete(out) if File.exist?(out)
      tmp_out = "#{out}.tmp"
      File.delete(tmp_out) if File.exist?(tmp_out)
    end

    begin
      aggregate = validate(manifest_path: manifest, inventory_path: inventory,
                           report_paths: reports, require_mode: require_mode)
      if out
        File.write(tmp_out, JSON.pretty_generate(aggregate) + "\n")
        File.rename(tmp_out, out)
      end
      c = aggregate["candidate"]
      puts "dist-evidence: PASS (#{aggregate['checks'].size} case(s) joined to tarball #{c['tarball_sha256'][0, 12]}…, binary #{c['binary_sha256'][0, 12]}…, source #{c['artifact_source_git_commit'][0, 12]})"
      0
    rescue Error => e
      File.delete(tmp_out) if out && File.exist?(tmp_out)
      warn "dist-evidence: FAIL - #{e.message}"
      1
    end
  end

  # Self-test: fabricated manifests/reports/inventories exercise every
  # rejection path without any real artifact.
  def self_test
    require "tmpdir"

    pass = 0
    bad = 0
    report = lambda do |ok, label|
      puts "  #{ok ? 'ok  ' : 'FAIL'} #{label}"
      ok ? pass += 1 : bad += 1
    end

    Dir.mktmpdir("dist-evidence-selftest") do |dir|
      pins = {
        "spinel_ref" => "master-22e95820",
        "spinel_commit" => "22e9582018369e9156ac36a2ccf599dede7916c3",
        "cruby_development" => "4.0.10",
        "cruby_minimum_series" => "3.4.13",
        "protocol_revision" => "2025-11-25"
      }
      identity = {
        "tarball_sha256" => "a" * 64,
        "binary_sha256" => "b" * 64,
        "source_tree_sha256" => "c" * 64,
        "artifact_source_git_commit" => "d" * 40,
        "source_git_commit" => "e" * 40,
        "version" => "0.0.0",
        "platform" => { "system" => "Darwin", "machine" => "arm64" },
        "pins" => pins
      }
      integrity = {
        "tarball_sha256_before" => identity["tarball_sha256"],
        "tarball_sha256_after" => identity["tarball_sha256"],
        "binary_sha256_before" => identity["binary_sha256"],
        "binary_sha256_after" => identity["binary_sha256"],
        "source_tree_sha256_before" => identity["source_tree_sha256"],
        "source_tree_sha256_after" => identity["source_tree_sha256"],
        "unchanged" => true
      }
      candidate = {
        "schema" => MANIFEST_SCHEMA, "kind" => "verification",
        "recorded_at" => "2026-12-22T00:00:00Z",
        "platform" => identity["platform"], "version" => identity["version"],
        "pins" => pins,
        "source_git_commit" => identity["source_git_commit"],
        "artifact_source_git_commit" => identity["artifact_source_git_commit"],
        "artifact_source_tree_sha256" => identity["source_tree_sha256"],
        "artifact" => {
          "tarball" => "build/dist/mcp-example-server-0.0.0-darwin-arm64.tar.gz",
          "tarball_sha256" => identity["tarball_sha256"], "tarball_bytes" => 1,
          "binary_sha256" => identity["binary_sha256"], "binary_bytes" => 1
        },
        "integrity" => integrity,
        "checks" => []
      }
      check = lambda do |name, status, bound: true|
        c = {
          "name" => name, "status" => status,
          "verified_tarball_sha256" => bound ? identity["tarball_sha256"] : nil,
          "verified_binary_sha256" => bound ? identity["binary_sha256"] : nil,
          "verified_source_tree_sha256" => bound ? identity["source_tree_sha256"] : nil,
          "verified_source_git_commit" => bound ? identity["artifact_source_git_commit"] : nil
        }
        c
      end
      write_json = lambda do |name, doc|
        path = File.join(dir, name)
        File.write(path, doc.is_a?(String) ? doc : JSON.pretty_generate(doc))
        path
      end
      inventory = {
        "schema" => INVENTORY_SCHEMA,
        "cases" => [
          { "name" => "build-manifest", "required" => true },
          { "name" => "inspect", "required" => true },
          { "name" => "wire", "required" => true },
          { "name" => "optional-probe", "required" => false }
        ]
      }
      manifest_path = write_json.call("candidate.json", candidate)
      inventory_path = write_json.call("inventory.json", inventory)
      report1_doc = candidate.merge(
        "checks" => [check.call("build-manifest", "PASS"), check.call("inspect", "PASS")],
        "integrity" => integrity
      )
      report1 = write_json.call("report1.json", report1_doc)
      report2_doc = {
        "schema" => GATE_SCHEMA, "kind" => "gate", "gate" => "wire-parity",
        "recorded_at" => "2026-12-22T00:00:00Z",
        "artifact" => { "tarball_sha256" => identity["tarball_sha256"],
                        "binary_sha256" => identity["binary_sha256"] },
        "artifact_source_git_commit" => identity["artifact_source_git_commit"],
        "artifact_source_tree_sha256" => identity["source_tree_sha256"],
        "source_git_commit" => identity["source_git_commit"],
        "version" => identity["version"], "platform" => identity["platform"],
        "pins" => pins,
        "checks" => [check.call("wire", "PASS")]
      }
      report2 = write_json.call("report2.json", report2_doc)

      ok_case = lambda do |label, **kw|
        args = { manifest_path: manifest_path, inventory_path: inventory_path,
                 report_paths: [report1, report2], require_mode: false }.merge(kw)
        begin
          agg = validate(**args)
          report.call(agg["verdict"] == "PASS" && agg["checks"].size >= 3, label)
          agg
        rescue Error => e
          report.call(false, "#{label} — unexpected FAIL: #{e.message}")
          nil
        end
      end
      fail_case = lambda do |label, want, **kw|
        args = { manifest_path: manifest_path, inventory_path: inventory_path,
                 report_paths: [report1, report2], require_mode: false }.merge(kw)
        begin
          validate(**args)
          report.call(false, "#{label} — accepted but should fail")
        rescue Error => e
          ok = want.nil? || e.message.include?(want)
          report.call(ok, "#{label}#{ok ? '' : " — got: #{e.message}"}")
        end
      end

      agg = ok_case.call("positive: verification manifest + gate report join to one candidate")
      if agg
        report.call(agg["candidate"]["tarball_sha256"] == identity["tarball_sha256"] &&
                    agg["checks"].map { |c| c["name"] }.sort == %w[build-manifest inspect wire],
                    "aggregate carries joined candidate identity and expected cases")
      end

      # Missing artifact/summary/report inputs.
      fail_case.call("missing report file rejected", "absent",
                     report_paths: [report1, File.join(dir, "nope.json")])
      fail_case.call("no reports rejected", "no reports", report_paths: [])
      fail_case.call("malformed JSON report rejected", "not valid JSON",
                     report_paths: [write_json.call("bad.json", "{not json")])
      fail_case.call("malformed JSON manifest rejected", "not valid JSON",
                     manifest_path: write_json.call("bad-manifest.json", "{"))
      fail_case.call("candidate manifest missing source tree rejected", "artifact_source_tree_sha256",
                     manifest_path: write_json.call("incomplete.json",
                       candidate.reject { |k, _v| k == "artifact_source_tree_sha256" }))
      cand_integrity = JSON.parse(JSON.generate(candidate))
      cand_integrity["integrity"] = {
        "tarball_sha256_before" => identity["tarball_sha256"],
        "tarball_sha256_after" => identity["tarball_sha256"],
        "binary_sha256_before" => identity["binary_sha256"],
        "binary_sha256_after" => identity["binary_sha256"],
        "source_tree_sha256_before" => identity["source_tree_sha256"],
        "source_tree_sha256_after" => identity["source_tree_sha256"],
        "unchanged" => false
      }
      fail_case.call("candidate manifest with integrity.unchanged=false rejected", "integrity",
                     manifest_path: write_json.call("cand-bad-integrity.json", cand_integrity))
      cand_unknown = JSON.parse(JSON.generate(candidate))
      cand_unknown["unexpected"] = true
      fail_case.call("candidate manifest with unknown field rejected", "unexpected field",
                     manifest_path: write_json.call("cand-unknown.json", cand_unknown))
      cand_bytes = JSON.parse(JSON.generate(candidate))
      cand_bytes["artifact"].delete("binary_bytes")
      fail_case.call("candidate manifest missing artifact bytes rejected", "binary_bytes",
                     manifest_path: write_json.call("cand-bytes.json", cand_bytes))
      fail_case.call("inventory missing schema rejected", "inventory schema",
                     inventory_path: write_json.call("bad-inv.json", { "cases" => [] }))

      # Wrong schema/kind/substituted report.
      fail_case.call("report wrong schema rejected", "schema",
                     report_paths: [write_json.call("wrong-schema.json",
                       report1_doc.merge("schema" => "other/1"))])
      fail_case.call("gate report wrong kind rejected", "kind",
                     report_paths: [report1, write_json.call("wrong-kind.json",
                       report2_doc.merge("kind" => "verification"))])

      # Altered digest / cross-candidate identity fields.
      [
        ["tarball_sha256", "1" * 64],
        ["binary_sha256", "2" * 64],
        ["source_tree_sha256", "3" * 64],
        ["artifact_source_git_commit", "4" * 40],
        ["version", "9.9.9"],
        ["platform_system", "Linux"],
        ["platform_machine", "x86_64"]
      ].each do |field, value|
        bad_report = JSON.parse(JSON.generate(report1_doc))
        case field
        when "tarball_sha256", "binary_sha256"
          bad_report["artifact"][field] = value
          bad_report["checks"].each { |c| c["verified_#{field == 'tarball_sha256' ? 'tarball' : 'binary'}_sha256"] = value }
        when "source_tree_sha256"
          bad_report["artifact_source_tree_sha256"] = value
          bad_report["checks"].each { |c| c["verified_source_tree_sha256"] = value }
        when "artifact_source_git_commit"
          bad_report["artifact_source_git_commit"] = value
          bad_report["checks"].each { |c| c["verified_source_git_commit"] = value }
        when "platform_system"
          bad_report["platform"]["system"] = value
        when "platform_machine"
          bad_report["platform"]["machine"] = value
        else
          bad_report[field] = value
        end
        path = write_json.call("bad-#{field}.json", bad_report)
        fail_case.call("cross-candidate #{field} rejected", "identity mismatch",
                       report_paths: [path])
      end
      bad_pins = JSON.parse(JSON.generate(report1_doc))
      bad_pins["pins"]["protocol_revision"] = "1999-01-01"
      fail_case.call("cross-candidate pins rejected", "pins",
                     report_paths: [write_json.call("bad-pins.json", bad_pins)])

      # Check-level binding / status integrity.
      unbound = JSON.parse(JSON.generate(report1_doc))
      unbound["checks"][0]["verified_binary_sha256"] = "f" * 64
      fail_case.call("check binding to another binary rejected", "verified_binary_sha256",
                     report_paths: [write_json.call("unbound-check.json", unbound)])
      missing_binding = JSON.parse(JSON.generate(report1_doc))
      missing_binding["checks"][0].delete("verified_source_git_commit")
      fail_case.call("check missing binding field rejected", "missing binding field",
                     report_paths: [write_json.call("missing-binding.json", missing_binding)])
      skipped_fake = JSON.parse(JSON.generate(report1_doc))
      skipped_fake["checks"][1] = check.call("inspect", "SKIPPED", bound: true)
      fail_case.call("SKIPPED check with fake binding rejected", "non-null",
                     report_paths: [write_json.call("fake-skip.json", skipped_fake)])

      # Verification integrity: a manifest from a run where the artifact
      # changed during verification must never join as PASS.
      mutated = JSON.parse(JSON.generate(report1_doc))
      mutated["integrity"]["unchanged"] = false
      fail_case.call("verification manifest with integrity.unchanged=false rejected", "integrity",
                     report_paths: [write_json.call("mutated-integrity.json", mutated)])
      tampered_integrity = JSON.parse(JSON.generate(report1_doc))
      tampered_integrity["integrity"]["binary_sha256_after"] = "f" * 64
      fail_case.call("verification manifest with mismatched integrity hash rejected", "integrity.binary_sha256_after",
                     report_paths: [write_json.call("tampered-integrity.json", tampered_integrity)])
      no_integrity = JSON.parse(JSON.generate(report1_doc))
      no_integrity.delete("integrity")
      fail_case.call("verification manifest omitting integrity block rejected", "integrity",
                     report_paths: [write_json.call("no-integrity.json", no_integrity)])

      # Expected case inventory completeness/statuses.
      fail_case.call("missing required case rejected", "missing required case",
                     report_paths: [report1])
      extra_case = JSON.parse(JSON.generate(report2_doc))
      extra_case["checks"] << check.call("unexpected-probe", "PASS")
      fail_case.call("unexpected case rejected", "unexpected case",
                     report_paths: [report1, write_json.call("extra.json", extra_case)])
      dup_case = JSON.parse(JSON.generate(report2_doc))
      dup_case["checks"] << check.call("inspect", "PASS")
      fail_case.call("duplicate case rejected", "duplicate check",
                     report_paths: [report1, write_json.call("dup.json", dup_case)])
      failed_required = JSON.parse(JSON.generate(report1_doc))
      failed_required["checks"][1]["status"] = "FAIL"
      fail_case.call("required FAIL case rejected", "not PASS",
                     report_paths: [write_json.call("fail-req.json", failed_required), report2])
      notrun_required = JSON.parse(JSON.generate(report1_doc))
      notrun_required["checks"][1] = check.call("inspect", "NOT RUN", bound: false)
      fail_case.call("required NOT RUN case rejected", "not PASS",
                     report_paths: [write_json.call("notrun-req.json", notrun_required), report2])

      # Optional cases: allowed non-PASS in normal mode, rejected in --require.
      opt_skip = JSON.parse(JSON.generate(report2_doc))
      opt_skip["checks"] << check.call("optional-probe", "SKIPPED", bound: false)
      opt_path = write_json.call("opt-skip.json", opt_skip)
      ok_case.call("optional SKIPPED allowed without --require", report_paths: [report1, opt_path])
      fail_case.call("optional SKIPPED rejected with --require", "required mode",
                     report_paths: [report1, opt_path], require_mode: true)
      fail_case.call("missing optional rejected with --require", "missing expected case",
                     report_paths: [report1, report2], require_mode: true)
      skipped_required = JSON.parse(JSON.generate(report1_doc))
      skipped_required["checks"][1] = check.call("inspect", "SKIPPED", bound: false)
      fail_case.call("required SKIPPED case rejected", "not PASS",
                     report_paths: [write_json.call("skip-req.json", skipped_required), report2])
      fail_case.call("missing inventory rejected", "absent",
                     inventory_path: File.join(dir, "no-inventory.json"))

      # Empty checks report (malformed/incomplete).
      empty_checks = JSON.parse(JSON.generate(report2_doc))
      empty_checks["checks"] = []
      fail_case.call("report with empty checks rejected", "non-empty array",
                     report_paths: [report1, write_json.call("empty.json", empty_checks)])
    end

    puts "dist-evidence self-test: #{pass} ok / #{bad} bad"
    bad.zero?
  end
end

if __FILE__ == $PROGRAM_NAME
  exit DistEvidence.run_cli(ARGV.dup)
end
