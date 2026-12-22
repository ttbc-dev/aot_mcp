# frozen_string_literal: true

# Candidate manifest validation and immutable artifact binding (M3-C,
# issue #62; frozen contract docs/m3-distribution-contract.md).
#
# A candidate manifest is the external JSON record of one candidate
# artifact's identity (schema ruby-mcp-dist-manifest/1, kind
# "verification" or "candidate"): tarball/binary/source-tree SHA256,
# artifact source commit, version, platform and pins. Verification
# accepts it explicitly and refuses any archive whose actual identity
# differs — a modified tarball, swapped binary or foreign target can
# never be verified under another candidate's manifest.
#
#   ruby tools/dist_candidate_check.rb --phase pre|package \
#     --candidate MANIFEST.json --pins docs/pins/toolchain.json \
#     --version VERSION --system SYSTEM --machine MACHINE \
#     [--tarball-sha256 SHA --tarball-bytes N] \
#     [--binary-sha256 SHA --source-tree-sha256 SHA --source-git-commit SHA]
#
# --phase pre runs before extraction (manifest schema/inputs, tarball
# digest/bytes, platform, version, pins); --phase package runs after
# extraction (binary digest, source tree digest, artifact source
# commit). tools/dist_manifest_check.rb also uses this module to bind
# the package-internal manifest to the external candidate manifest.
# Parsed with the harness CRuby's JSON — never text matching.

require "json"

module DistCandidate
  SCHEMA = "ruby-mcp-dist-manifest/1"
  KIND_ALLOWED = %w[verification candidate].freeze
  TOP_KEYS = %w[
    schema kind recorded_at platform version pins build_command
    source_git_commit artifact_source_git_commit artifact_source_tree_sha256
    artifact integrity checks required candidate_manifest
  ].freeze
  ARTIFACT_KEYS = %w[tarball tarball_sha256 tarball_bytes binary_sha256 binary_bytes].freeze
  PIN_KEYS = %w[
    spinel_ref spinel_commit cruby_development cruby_minimum_series protocol_revision
  ].freeze
  CHECK_STATUSES = ["PASS", "FAIL", "SKIPPED", "NOT RUN", "TIMEOUT", "COMPILE-FAIL", "ERROR"].freeze

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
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

  def sha256?(value)
    value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
  end

  def commit_sha?(value)
    value.is_a?(String) && value.match?(/\A[0-9a-f]{40}\z/)
  end

  # Expected pin values from docs/pins/toolchain.json, keyed the same way
  # the verification manifest records them.
  def expected_pins(pins_path)
    pins = parse_json(pins_path, "pins file")
    series = (pins.dig("cruby", "supported_series") || [])
             .map { |s| s.is_a?(Hash) ? s["latest_patch"].to_s : "" }
    min = series.reject(&:empty?).min_by { |v| v.split(".").map(&:to_i) }.to_s
    out = {
      "spinel_ref" => pins.dig("spinel", "ref").to_s,
      "spinel_commit" => pins.dig("spinel", "commit").to_s,
      "cruby_development" => pins.dig("cruby", "development", "version").to_s,
      "cruby_minimum_series" => min,
      "protocol_revision" => pins["protocol_revision"].to_s
    }
    out.each do |key, value|
      fail!("empty pin value #{key} in #{pins_path}") if value.empty?
    end
    out
  end

  BINDING_KEYS = %w[
    verified_tarball_sha256 verified_binary_sha256
    verified_source_tree_sha256 verified_source_git_commit
  ].freeze

  def validate_checks_format(doc)
    checks = doc["checks"]
    fail!("candidate manifest checks must be an array") unless checks.is_a?(Array)
    artifact = doc["artifact"]
    checks.each_with_index do |check, i|
      fail!("candidate manifest check #{i + 1} is not an object") unless check.is_a?(Hash)
      fail!("candidate manifest check #{i + 1} has no name") unless check["name"].is_a?(String) && !check["name"].empty?
      unless CHECK_STATUSES.include?(check["status"])
        fail!("candidate manifest check #{check['name']} has unknown status #{check['status'].inspect}")
      end
      BINDING_KEYS.each do |key|
        fail!("candidate manifest check #{check['name']} missing binding field #{key}") unless check.key?(key)
      end
      if check["status"] == "SKIPPED" || check["status"] == "NOT RUN"
        BINDING_KEYS.each do |key|
          unless check[key].nil?
            fail!("candidate manifest check #{check['name']} is #{check['status']} but carries a non-null #{key} binding")
          end
        end
      else
        expected = {
          "verified_tarball_sha256" => artifact["tarball_sha256"],
          "verified_binary_sha256" => artifact["binary_sha256"],
          "verified_source_tree_sha256" => doc["artifact_source_tree_sha256"],
          "verified_source_git_commit" => doc["artifact_source_git_commit"]
        }
        expected.each do |key, want|
          unless check[key] == want
            fail!("candidate manifest check #{check['name']} #{key} does not match candidate identity")
          end
        end
      end
    end
  end

  # Validate the manifest document structure, schema, inputs, integrity
  # block and checks[] binding format (no host/pins-file comparison yet).
  def validate_structure(doc, label)
    unknown = doc.keys - TOP_KEYS
    fail!("#{label} has unexpected field(s): #{unknown.sort.join(', ')}") unless unknown.empty?

    fail!("#{label} schema #{doc['schema'].inspect} is not #{SCHEMA}") unless doc["schema"] == SCHEMA
    unless KIND_ALLOWED.include?(doc["kind"])
      fail!("#{label} kind #{doc['kind'].inspect} is not one of #{KIND_ALLOWED.inspect}")
    end
    if doc.key?("recorded_at") && !doc["recorded_at"].is_a?(String)
      fail!("#{label} recorded_at must be a string")
    end

    artifact = doc["artifact"]
    fail!("#{label} artifact must be an object") unless artifact.is_a?(Hash)
    missing_artifact = ARTIFACT_KEYS - artifact.keys
    fail!("#{label} artifact missing field(s): #{missing_artifact.join(', ')}") unless missing_artifact.empty?
    extra_artifact = artifact.keys - ARTIFACT_KEYS
    fail!("#{label} artifact has unexpected field(s): #{extra_artifact.sort.join(', ')}") unless extra_artifact.empty?
    fail!("#{label} artifact.tarball must be a non-empty string") unless artifact["tarball"].is_a?(String) && !artifact["tarball"].empty?
    fail!("#{label} artifact.tarball_sha256 is not a 64-hex SHA256") unless sha256?(artifact["tarball_sha256"])
    fail!("#{label} artifact.tarball_bytes must be a non-negative integer") unless artifact["tarball_bytes"].is_a?(Integer) && artifact["tarball_bytes"] >= 0
    fail!("#{label} artifact.binary_sha256 is not a 64-hex SHA256") unless sha256?(artifact["binary_sha256"])
    fail!("#{label} artifact.binary_bytes must be a non-negative integer") unless artifact["binary_bytes"].is_a?(Integer) && artifact["binary_bytes"] >= 0

    unless commit_sha?(doc["artifact_source_git_commit"])
      fail!("#{label} artifact_source_git_commit is missing or not a 40-hex commit")
    end
    unless sha256?(doc["artifact_source_tree_sha256"])
      fail!("#{label} artifact_source_tree_sha256 is missing or not a 64-hex SHA256")
    end
    if doc.key?("source_git_commit") && !commit_sha?(doc["source_git_commit"])
      fail!("#{label} source_git_commit is not a 40-hex commit")
    end

    fail!("#{label} version must be a non-empty string") unless doc["version"].is_a?(String) && !doc["version"].empty?

    platform = doc["platform"]
    fail!("#{label} platform must be an object") unless platform.is_a?(Hash)
    %w[system machine].each do |key|
      unless platform[key].is_a?(String) && !platform[key].empty?
        fail!("#{label} platform.#{key} must be a non-empty string")
      end
    end

    pins = doc["pins"]
    fail!("#{label} pins must be an object") unless pins.is_a?(Hash)
    fail!("#{label} pins keys #{pins.keys.sort.inspect} != #{PIN_KEYS.sort.inspect}") unless pins.keys.sort == PIN_KEYS.sort
    PIN_KEYS.each do |key|
      fail!("#{label} pins.#{key} must be a non-empty string") unless pins[key].is_a?(String) && !pins[key].empty?
    end

    if doc.key?("integrity") || doc["kind"] == "verification"
      integ = doc["integrity"]
      fail!("#{label} integrity block missing — verification manifest requires before/after hashes") if integ.nil?
      fail!("#{label} integrity must be an object") unless integ.is_a?(Hash)
      fail!("#{label} integrity.unchanged is false or missing — artifact changed during verification") unless integ["unchanged"] == true
      {
        "tarball_sha256_before" => artifact["tarball_sha256"],
        "tarball_sha256_after" => artifact["tarball_sha256"],
        "binary_sha256_before" => artifact["binary_sha256"],
        "binary_sha256_after" => artifact["binary_sha256"],
        "source_tree_sha256_before" => doc["artifact_source_tree_sha256"],
        "source_tree_sha256_after" => doc["artifact_source_tree_sha256"]
      }.each do |key, want|
        fail!("#{label} integrity missing #{key}") unless integ.key?(key)
        fail!("#{label} integrity.#{key} does not match artifact identity") unless integ[key] == want
      end
    end

    if doc.key?("checks")
      validate_checks_format(doc)
    end
    doc
  end

  # Validate a candidate manifest and compare it against the actual
  # artifact/host identity supplied by the caller. Returns the parsed
  # document. Raises Error with a named reason on any mismatch.
  def validate_manifest(path, pins_path, version:, system:, machine:,
                        tarball_sha256: nil, tarball_bytes: nil,
                        binary_sha256: nil, source_tree_sha256: nil,
                        source_git_commit: nil)
    doc = parse_json(path, "candidate manifest")
    validate_structure(doc, "candidate manifest")

    artifact = doc["artifact"]
    if version && doc["version"] != version
      fail!("candidate manifest version #{doc['version'].inspect} != artifact version #{version.inspect}")
    end

    platform = doc["platform"]
    fail!("candidate manifest platform.system #{platform['system'].inspect} != host #{system.inspect}") unless platform["system"] == system
    fail!("candidate manifest platform.machine #{platform['machine'].inspect} != host #{machine.inspect}") unless platform["machine"] == machine

    expected_pin_values = expected_pins(pins_path)
    pins = doc["pins"]
    expected_pin_values.each do |key, want|
      fail!("candidate manifest pins.#{key} #{pins[key].inspect} != pins file #{want.inspect}") unless pins[key] == want
    end

    if tarball_sha256 && artifact["tarball_sha256"] != tarball_sha256
      fail!("tarball sha256 #{tarball_sha256} differs from manifest artifact.tarball_sha256 #{artifact['tarball_sha256']} — modified or substituted artifact")
    end
    if tarball_bytes && artifact["tarball_bytes"] != tarball_bytes
      fail!("tarball bytes #{tarball_bytes} differs from manifest artifact.tarball_bytes #{artifact['tarball_bytes']} — modified or substituted artifact")
    end
    if binary_sha256 && artifact["binary_sha256"] != binary_sha256
      fail!("binary sha256 #{binary_sha256} differs from manifest artifact.binary_sha256 #{artifact['binary_sha256']} — swapped binary")
    end
    if source_tree_sha256 && doc["artifact_source_tree_sha256"] != source_tree_sha256
      fail!("source tree sha256 #{source_tree_sha256} differs from manifest artifact_source_tree_sha256 #{doc['artifact_source_tree_sha256']} — substituted source")
    end
    if source_git_commit && doc["artifact_source_git_commit"] != source_git_commit
      fail!("source git commit #{source_git_commit} differs from manifest artifact_source_git_commit #{doc['artifact_source_git_commit']} — different source revision")
    end

    doc
  end
end

if __FILE__ == $PROGRAM_NAME
  def take_flag(argv, flag)
    i = argv.index(flag)
    return nil unless i
    value = argv[i + 1]
    if value.nil?
      warn "dist-candidate-check: FAIL - #{flag} requires a value"
      exit 2
    end
    argv.slice!(i, 2)
    value
  end

  argv = ARGV.dup
  phase = take_flag(argv, "--phase")
  candidate = take_flag(argv, "--candidate")
  pins = take_flag(argv, "--pins")
  version = take_flag(argv, "--version")
  system = take_flag(argv, "--system")
  machine = take_flag(argv, "--machine")
  tar_sha = take_flag(argv, "--tarball-sha256")
  tar_bytes_raw = take_flag(argv, "--tarball-bytes")
  bin_sha = take_flag(argv, "--binary-sha256")
  tree_sha = take_flag(argv, "--source-tree-sha256")
  commit = take_flag(argv, "--source-git-commit")

  unless %w[pre package].include?(phase) && candidate && pins && version && system && machine && argv.empty?
    warn "usage: dist_candidate_check.rb --phase pre|package --candidate PATH --pins PATH " \
         "--version V --system S --machine M [--tarball-sha256 SHA --tarball-bytes N] " \
         "[--binary-sha256 SHA --source-tree-sha256 SHA --source-git-commit SHA]"
    exit 2
  end
  if tar_bytes_raw && !tar_bytes_raw.match?(/\A\d+\z/)
    warn "dist-candidate-check: FAIL - --tarball-bytes must be a non-negative integer"
    exit 2
  end

  begin
    if phase == "pre"
      unless tar_sha && tar_bytes_raw
        warn "dist-candidate-check: FAIL - --phase pre requires --tarball-sha256 and --tarball-bytes"
        exit 2
      end
      DistCandidate.validate_manifest(
        candidate, pins, version: version, system: system, machine: machine,
        tarball_sha256: tar_sha, tarball_bytes: tar_bytes_raw.to_i
      )
      puts "dist-candidate-check: PASS (pre: tarball #{tar_sha[0, 12]}… bound to candidate manifest)"
    else
      unless bin_sha && tree_sha && commit
        warn "dist-candidate-check: FAIL - --phase package requires --binary-sha256, --source-tree-sha256 and --source-git-commit"
        exit 2
      end
      DistCandidate.validate_manifest(
        candidate, pins, version: version, system: system, machine: machine,
        binary_sha256: bin_sha, source_tree_sha256: tree_sha, source_git_commit: commit
      )
      puts "dist-candidate-check: PASS (package: binary #{bin_sha[0, 12]}… / source tree #{tree_sha[0, 12]}… bound to candidate manifest)"
    end
  rescue DistCandidate::Error => e
    warn "dist-candidate-check: FAIL - #{e.message}"
    exit 1
  end
end
