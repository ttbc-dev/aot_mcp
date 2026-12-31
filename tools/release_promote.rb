# frozen_string_literal: true

# Fail-closed release promotion gate (M4-F, issue #72). Promotes the
# EXACT verified candidate archive bytes for the two required native
# targets into a release staging directory without rebuilding or
# substituting any asset, together with SHA256SUMS, the release manifest,
# approved license/notice texts and release notes.
#
#   ruby tools/release_promote.rb --repo DIR --version V --tag TAG \
#     --source-commit SHA --mode dry-run|release-draft \
#     --artifact TARGET=TARBALL --candidate TARGET=MANIFEST \
#     --verification TARGET=VERIFICATION_MANIFEST \
#     --aggregate TARGET=AGGREGATE --native-report TARGET=NATIVE_REPORT \
#     --readiness READINESS.json --inventory INVENTORY.json \
#     --staging DIR [--release-notes PATH] [--require-tag]
#
# Required targets are exactly darwin-arm64 and linux-x86_64. Promotion
# is refused (and any stale staging output removed) when:
#   - version/tag/source commit disagree with the checkout, existing tag
#     ref or candidate/verification/aggregate/readiness identities;
#   - either platform is missing/unknown/wrong, or an artifact name
#     encodes another version/platform;
#   - the archive bytes changed from the candidate manifest, binary or
#     source-tree binding, extracted package manifest or approved notice
#     inventory (manifest/hash substitution);
#   - verification checks or native product tests are absent, FAIL,
#     TIMEOUT, NOT RUN or SKIPPED, or the M3 readiness join is not PASS;
#   - evidence files disagree with the readiness report hashes;
#   - approved source notice texts are missing/mutated.
#
# The promoted tarballs are byte-for-byte copies of the verified inputs;
# their SHA256/bytes are rechecked after copying and against the final
# staging SHA256SUMS before the staging directory is moved into place.
# The verified candidate/verification/aggregate/native/readiness/inventory
# evidence is also staged (unpublished) with recorded hashes, and
# SHA256SUMS authenticates every release asset plus release-manifest.json.

require "digest"
require "fileutils"
require "json"
require "rbconfig"
require "time"
require_relative "release_build"
require_relative "dist_candidate_check"
require_relative "dist_evidence"
require_relative "m3_readiness_gate"
require_relative "notice_inventory"

module ReleasePromote
  MANIFEST_SCHEMA = "aot_mcp-release-manifest/1"
  RELEASE_MANIFEST_NAME = "release-manifest.json"
  CHECKSUMS_NAME = "SHA256SUMS"
  RELEASE_NOTES_NAME = "RELEASE_NOTES.md"
  READINESS_EVIDENCE = "evidence/m3-readiness-report.json"
  INVENTORY_EVIDENCE = "evidence/evidence-inventory.json"
  TARGET_EVIDENCE_FILES = {
    "candidate_manifest_sha256" => "candidate-manifest.json",
    "verification_manifest_sha256" => "verification-manifest.json",
    "aggregate_sha256" => "aggregate.json",
    "native_report_sha256" => "native-report.json"
  }.freeze
  REQUIRED_VERIFICATION_CHECKS = %w[
    build-manifest inspect clean-smoke cruby-source
    clean-runtime wire-parity measurement
  ].freeze
  MODES = %w[dry-run release-draft].freeze
  TARGETS = ReleaseBuild::TARGETS
  TARGET_ORDER = ReleaseBuild::TARGET_ORDER
  CLI_FLAG_ONLY = {
    "--require-tag" => :require_tag,
    "--allow-existing-tag-mismatch" => :ignore_existing_tag
  }.freeze
  CLI_VALUE_FLAGS = {
    "--repo" => :repo, "--version" => :version, "--tag" => :tag,
    "--source-commit" => :source_commit, "--mode" => :mode,
    "--readiness" => :readiness, "--inventory" => :inventory,
    "--release-notes" => :release_notes, "--staging" => :staging
  }.freeze
  CLI_TARGET_FLAGS = {
    "--artifact" => :artifact, "--candidate" => :candidate,
    "--verification" => :verification, "--aggregate" => :aggregate,
    "--native-report" => :native_report
  }.freeze
  TARGET_FLAG_KEYS = CLI_TARGET_FLAGS.values.freeze

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  def sha256_file(path)
    Digest::SHA256.file(path).hexdigest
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

  def portable_evidence_path(path, root)
    return path unless path.is_a?(String) && !path.empty?
    return path unless path.start_with?("/") || path.match?(/\A[A-Za-z]:[\\\/]/)

    root_abs = File.expand_path(root)
    expanded = File.expand_path(path)
    if expanded == root_abs
      "."
    elsif expanded.start_with?("#{root_abs}/")
      expanded.delete_prefix("#{root_abs}/")
    else
      File.basename(expanded)
    end
  end

  def stage_readiness_evidence(src, dest, root)
    doc = parse_json(src, "M3 readiness report")
    normalized = JSON.parse(JSON.generate(doc))
    inventory = normalized["inventory"]
    if inventory.is_a?(Hash) && inventory.key?("path")
      inventory["path"] = portable_evidence_path(inventory["path"], root)
    end
    artifacts = normalized["artifacts"]
    if artifacts.is_a?(Hash)
      artifacts.each_value do |block|
        next unless block.is_a?(Hash)
        %w[aggregate native_report].each do |kind|
          entry = block[kind]
          next unless entry.is_a?(Hash) && entry.key?("path")
          entry["path"] = portable_evidence_path(entry["path"], root)
        end
      end
    end
    changed = normalized != doc
    if changed
      File.write(dest, JSON.pretty_generate(normalized) + "\n")
    else
      FileUtils.cp(src, dest)
    end
    File.chmod(0o644, dest)
    changed
  end

  def stage_verification_evidence(src, dest, expected_build_command, label)
    doc = parse_json(src, "verification manifest #{label}")
    raw = doc["build_command"]
    fail!("target #{label} verification manifest build_command missing") unless raw.is_a?(String) && !raw.empty?
    portable = ReleaseBuild.portable_build_command(raw)
    unless portable == expected_build_command
      fail!("target #{label} verification manifest build_command #{raw.inspect} normalizes to #{portable.inspect}, not expected #{expected_build_command.inspect}")
    end
    changed = raw != portable
    if changed
      doc["build_command"] = portable
      File.write(dest, JSON.pretty_generate(doc) + "\n")
    else
      FileUtils.cp(src, dest)
    end
    File.chmod(0o644, dest)
    changed
  end

  def approved_notice_paths
    %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md] + ::EXPECTED_LICENSE_FILES.keys.sort
  end

  # GitHub release assets are uploaded by basename (no nested paths).
  # Stage license texts at the top level with unique flat names so
  # SHA256SUMS, the release manifest and the published asset names match.
  def staged_notice_name(rel)
    rel.start_with?("licenses/") ? File.basename(rel) : rel
  end

  # Never recursively delete an arbitrary path from argv. Staging output
  # must stay under the repository .tmp tree or the system temp root,
  # must be a non-empty child path, and must not traverse symlinks.
  def safe_staging_path!(staging_abs, repo)
    repo_abs = File.expand_path(repo)
    tmp_abs = File.expand_path(Dir.tmpdir)
    roots = [File.join(repo_abs, ".tmp"), tmp_abs]
    begin
      roots << File.join(File.realpath(repo_abs), ".tmp")
    rescue SystemCallError
      # ignore non-realpathable repo; expanded root remains checked below
    end
    begin
      roots << File.realpath(tmp_abs)
    rescue SystemCallError
      # ignore non-realpathable temp dir; expanded root remains checked below
    end
    roots = roots.compact.map { |r| r.sub(%r{/+\z}, "") }.reject { |r| r.empty? || r == "/" }.uniq
    roots.each do |root|
      next unless staging_abs.start_with?("#{root}/")
      if File.symlink?(root)
        fail!("refusing unsafe --staging path #{staging_abs.inspect}: symlink component #{root}")
      end
      if File.exist?(root) && !File.directory?(root)
        fail!("refusing unsafe --staging path #{staging_abs.inspect}: allowed root #{root} is not a directory")
      end
      rel = staging_abs.delete_prefix("#{root}/")
      fail!("unsafe --staging path #{staging_abs.inspect}: must be a non-empty child of #{root}/") if rel.empty?
      current = root
      rel.split("/").each do |part|
        current = File.join(current, part)
        next unless File.exist?(current) || File.symlink?(current)
        if File.symlink?(current)
          fail!("refusing unsafe --staging path #{staging_abs.inspect}: symlink component #{current}")
        end
      end
      return staging_abs
    end
    fail!("refusing unsafe --staging path #{staging_abs.inspect}; must be under <repo>/.tmp/ or #{tmp_abs}/ and contain no symlinks")
  end

  def check_approved_source_notices(repo)
    checker = ::Checker.new
    checker.check_project_licenses(repo)
    checker.check_license_texts(repo)
    checker.check_notice(repo)
    checker.check_pinned_notice_file(repo, "THIRD_PARTY.md", ::THIRD_PARTY_MARKERS)
    checker.check_private_references(repo, %w[NOTICE THIRD_PARTY.md])
    checker.check_no_repo_doc_references(repo, %w[NOTICE THIRD_PARTY.md])
    unless checker.failures.empty?
      fail!("approved source notice inventory failed: #{checker.failures.join('; ')}")
    end
    approved_notice_paths
  end

  def notes_source_rel(tag)
    "docs/release-notes/#{tag}.md"
  end

  def resolve_release_notes(repo, tag, mode, explicit)
    default = File.join(repo, notes_source_rel(tag))
    if explicit
      path = File.expand_path(explicit)
      fail!("release notes #{path} absent") unless File.file?(path)
      if mode == "release-draft"
        fail!("approved repository release notes absent (#{default})") unless File.file?(default)
        unless sha256_file(path) == sha256_file(default) && File.size(path) == File.size(default)
          fail!("release notes #{path} differ from approved repository release notes #{default}")
        end
      end
      return path
    end
    return default if File.file?(default)
    return nil if mode == "dry-run"

    fail!("release notes for #{tag} absent (#{default}); release-draft promotion requires approved release notes")
  end

  def validate_pair!(label, spec, paths, repo:, version:, source_commit:, pins:, pins_path:, repo_tree:)
    artifact = File.expand_path(paths.fetch(:artifact))
    candidate_path = File.expand_path(paths.fetch(:candidate))
    verification_path = File.expand_path(paths.fetch(:verification))
    aggregate_path = File.expand_path(paths.fetch(:aggregate))
    native_path = File.expand_path(paths.fetch(:native_report))

    fail!("target #{label} artifact #{artifact} absent") unless File.file?(artifact)
    expected_name = ReleaseBuild.expected_artifact_name(version, label)
    actual_name = File.basename(artifact)
    unless actual_name == expected_name
      fail!("target #{label} artifact name #{actual_name.inspect} != expected #{expected_name.inspect} — wrong/missing platform or version")
    end

    tar_sha_before = sha256_file(artifact)
    tar_bytes_before = File.size(artifact)
    candidate = parse_json(candidate_path, "candidate manifest #{label}")
    candidate_sha = sha256_file(candidate_path)
    begin
      DistCandidate.validate_structure(candidate, "candidate manifest #{label}")
      unless candidate["kind"] == "candidate"
        fail!("candidate manifest #{label} kind #{candidate['kind'].inspect} != \"candidate\"")
      end
      DistCandidate.validate_manifest(
        candidate_path, pins_path,
        version: version, system: spec["system"], machine: spec["machine"],
        tarball_sha256: tar_sha_before, tarball_bytes: tar_bytes_before
      )
    rescue DistCandidate::Error => e
      fail!("target #{label} candidate manifest binding failed: #{e.message}")
    end
    unless candidate["source_git_commit"] == source_commit
      fail!("target #{label} candidate manifest source_git_commit #{candidate['source_git_commit'].inspect} != #{source_commit}")
    end
    unless candidate["artifact_source_git_commit"] == source_commit
      fail!("target #{label} candidate manifest artifact commit #{candidate['artifact_source_git_commit'].inspect} != #{source_commit}")
    end
    unless candidate["pins"] == pins
      fail!("target #{label} candidate manifest pins != docs/pins/toolchain.json")
    end
    unless candidate.dig("artifact", "tarball") == expected_name
      fail!("target #{label} candidate manifest artifact.tarball #{candidate.dig('artifact', 'tarball').inspect} != #{expected_name.inspect}")
    end

    verification = parse_json(verification_path, "verification manifest #{label}")
    begin
      DistCandidate.validate_structure(verification, "verification manifest #{label}")
      unless verification["kind"] == "verification"
        fail!("verification manifest #{label} kind #{verification['kind'].inspect} != \"verification\"")
      end
      DistCandidate.validate_manifest(
        verification_path, pins_path,
        version: version, system: spec["system"], machine: spec["machine"],
        tarball_sha256: tar_sha_before, tarball_bytes: tar_bytes_before
      )
    rescue DistCandidate::Error => e
      fail!("target #{label} verification manifest binding failed: #{e.message}")
    end
    unless verification["source_git_commit"] == source_commit
      fail!("target #{label} verification manifest source_git_commit #{verification['source_git_commit'].inspect} != #{source_commit}")
    end
    unless verification["required"] == true
      fail!("target #{label} verification manifest is not required-mode (required must be true)")
    end
    integ = verification["integrity"]
    unless integ.is_a?(Hash) && integ["unchanged"] == true
      fail!("target #{label} verification integrity.unchanged is not true")
    end
    cm = verification["candidate_manifest"]
    unless cm.is_a?(Hash) && cm["sha256"].is_a?(String)
      fail!("target #{label} verification manifest missing candidate_manifest sha256 binding")
    end
    unless cm["sha256"] == candidate_sha
      fail!("target #{label} verification manifest candidate_manifest sha256 #{cm['sha256']} != supplied candidate manifest #{candidate_sha} — manifest substitution")
    end
    checks = verification["checks"]
    unless checks.is_a?(Array) && !checks.empty?
      fail!("target #{label} verification manifest checks absent")
    end
    by_name = {}
    checks.each do |check|
      name = check["name"]
      fail!("target #{label} verification check name missing") unless name.is_a?(String) && !name.empty?
      fail!("target #{label} duplicate verification check #{name.inspect}") if by_name.key?(name)
      by_name[name] = check
      status = check["status"]
      unless status == "PASS"
        fail!("target #{label} verification check #{name} status #{status.inspect} != PASS — failed/absent/timeout evidence blocks promotion")
      end
    end
    REQUIRED_VERIFICATION_CHECKS.each do |required|
      check = by_name[required]
      fail!("target #{label} verification missing required check #{required}") if check.nil?
      fail!("target #{label} verification check #{required} is not PASS") unless check["status"] == "PASS"
    end
    verification_sha = sha256_file(verification_path)

    # Structural/identity gates above run before any archive extraction or
    # package execution: a modified tarball or substituted manifest is
    # rejected by digest/binding before tar/tooling sees its bytes.
    info = ReleaseBuild.inspect_package_archive(
      tarball: artifact, name: actual_name, version: version,
      target: label, repo: repo, expected_commit: source_commit
    )
    tar_sha_after = sha256_file(artifact)
    unless tar_sha_before == tar_sha_after && File.size(artifact) == tar_bytes_before
      fail!("target #{label} artifact changed while verifying: before #{tar_sha_before} after #{tar_sha_after}")
    end
    unless info["source_git_commit"] == source_commit
      fail!("target #{label} package commit #{info['source_git_commit']} != source commit #{source_commit}")
    end
    unless info["source_tree_sha256"] == repo_tree
      fail!("target #{label} package source tree #{info['source_tree_sha256']} != checkout source tree #{repo_tree} — stale or substituted source")
    end
    begin
      DistCandidate.validate_manifest(
        candidate_path, pins_path,
        version: version, system: spec["system"], machine: spec["machine"],
        tarball_sha256: tar_sha_before, tarball_bytes: tar_bytes_before,
        binary_sha256: info["binary_sha256"],
        source_tree_sha256: info["source_tree_sha256"],
        source_git_commit: source_commit
      )
      DistCandidate.validate_manifest(
        verification_path, pins_path,
        version: version, system: spec["system"], machine: spec["machine"],
        tarball_sha256: tar_sha_before, tarball_bytes: tar_bytes_before,
        binary_sha256: info["binary_sha256"],
        source_tree_sha256: info["source_tree_sha256"],
        source_git_commit: source_commit
      )
    rescue DistCandidate::Error => e
      fail!("target #{label} manifest package binding failed: #{e.message}")
    end
    unless candidate["artifact_source_tree_sha256"] == info["source_tree_sha256"]
      fail!("target #{label} candidate manifest source tree does not match extracted package")
    end
    unless candidate["build_command"] == info["build_command"]
      fail!("target #{label} candidate manifest build_command does not match packaged manifest")
    end
    verification_command = verification["build_command"]
    unless verification_command.is_a?(String) && !verification_command.empty?
      fail!("target #{label} verification manifest build_command missing")
    end
    portable_verification_command = begin
      ReleaseBuild.portable_build_command(verification_command)
    rescue ReleaseBuild::Error => e
      fail!("target #{label} verification manifest build_command invalid: #{e.message}")
    end
    unless portable_verification_command == info["build_command"]
      fail!("target #{label} verification manifest build_command #{verification_command.inspect} does not normalize to packaged build_command #{info['build_command'].inspect}")
    end

    fail!("target #{label} aggregate #{aggregate_path} absent") unless File.file?(aggregate_path)
    fail!("target #{label} native report #{native_path} absent") unless File.file?(native_path)
    aggregate = parse_json(aggregate_path, "aggregate #{label}")
    aggregate_candidate = aggregate["candidate"]
    unless aggregate_candidate.is_a?(Hash)
      fail!("target #{label} aggregate candidate block missing")
    end
    expected_candidate = {
      "tarball_sha256" => tar_sha_before,
      "binary_sha256" => info["binary_sha256"],
      "source_tree_sha256" => info["source_tree_sha256"],
      "artifact_source_git_commit" => source_commit,
      "version" => version,
      "platform_system" => spec["system"],
      "platform_machine" => spec["machine"],
      "pins" => pins
    }
    unless aggregate_candidate == expected_candidate
      differing = expected_candidate.keys.reject { |k| aggregate_candidate[k] == expected_candidate[k] }
      fail!("target #{label} aggregate candidate identity mismatch on #{differing.sort.join(', ')} — cross-candidate evidence")
    end

    {
      "label" => label,
      "artifact_path" => artifact,
      "artifact_name" => expected_name,
      "tarball_sha256" => tar_sha_before,
      "tarball_bytes" => tar_bytes_before,
      "binary_sha256" => info["binary_sha256"],
      "binary_bytes" => info["binary_bytes"],
      "source_tree_sha256" => info["source_tree_sha256"],
      "build_command" => info["build_command"],
      "candidate_path" => candidate_path,
      "candidate_sha256" => candidate_sha,
      "verification_path" => verification_path,
      "verification_sha256" => verification_sha,
      "aggregate_path" => aggregate_path,
      "aggregate_sha256" => sha256_file(aggregate_path),
      "native_report_path" => native_path,
      "native_report_sha256" => sha256_file(native_path)
    }
  end

  def validate_readiness!(readiness_path, computed, targets_info, inventory_path, repo_tree, source_commit)
    doc = parse_json(readiness_path, "M3 readiness report")
    {
      "schema" => computed["schema"],
      "kind" => computed["kind"],
      "status" => computed["status"],
      "verdict" => computed["verdict"],
      "version" => computed["version"],
      "source_tree_sha256" => computed["source_tree_sha256"],
      "pins" => computed["pins"],
      "required_targets" => computed["required_targets"],
      "artifact_source_git_commit" => computed["artifact_source_git_commit"],
      "repo_git_commit" => computed["repo_git_commit"],
      "targets" => computed["targets"],
      "checks" => computed["checks"],
      "findings" => computed["findings"]
    }.each do |key, want|
      unless doc[key] == want
        fail!("M3 readiness report #{key} does not match recomputed M3 gate evidence — stale/substituted report")
      end
    end
    unless doc["status"] == "PASS" && doc["verdict"] == "PASS"
      fail!("M3 readiness report is not PASS")
    end
    unless doc["artifact_source_git_commit"] == source_commit && doc["repo_git_commit"] == source_commit
      fail!("M3 readiness report commit mismatch: artifact #{doc['artifact_source_git_commit'].inspect}, repo #{doc['repo_git_commit'].inspect}, expected #{source_commit}")
    end
    unless doc["source_tree_sha256"] == repo_tree
      fail!("M3 readiness report source tree mismatch")
    end
    inv = doc["inventory"]
    unless inv.is_a?(Hash) && inv["sha256"] == sha256_file(inventory_path)
      fail!("M3 readiness report inventory sha256 does not match supplied inventory")
    end
    arts = doc["artifacts"]
    unless arts.is_a?(Hash) && arts.keys.sort == TARGET_ORDER.sort
      fail!("M3 readiness report artifacts must cover both required targets")
    end
    TARGET_ORDER.each do |label|
      info = targets_info.fetch(label)
      expected_art = {
        "aggregate" => { "sha256" => info["aggregate_sha256"] },
        "native_report" => { "sha256" => info["native_report_sha256"] }
      }
      block = arts[label]
      unless block.is_a?(Hash) && block["aggregate"].is_a?(Hash) && block["native_report"].is_a?(Hash)
        fail!("M3 readiness report artifacts.#{label} malformed")
      end
      unless block["aggregate"]["sha256"] == expected_art["aggregate"]["sha256"]
        fail!("M3 readiness report aggregate digest for #{label} does not match supplied aggregate")
      end
      unless block["native_report"]["sha256"] == expected_art["native_report"]["sha256"]
        fail!("M3 readiness report native report digest for #{label} does not match supplied native report")
      end
    end
    doc
  end

  def verify_staged_staging(staging, manifest_doc)
    manifest_path = File.join(staging, RELEASE_MANIFEST_NAME)
    fail!("staged release manifest absent: #{manifest_path}") unless File.file?(manifest_path)
    parsed = parse_json(manifest_path, "release manifest")
    unless parsed == manifest_doc
      fail!("staged release manifest does not match generated manifest")
    end
    checksums_path = File.join(staging, CHECKSUMS_NAME)
    fail!("staged SHA256SUMS absent") unless File.file?(checksums_path)
    listed = {}
    File.readlines(checksums_path, chomp: true).each do |line|
      next if line.empty?
      match = line.match(/\A([0-9a-f]{64})  (.+)\z/)
      fail!("malformed SHA256SUMS line: #{line.inspect}") unless match
      name = match[2]
      unless name == File.basename(name) && !name.empty? &&
             name != "." && name != ".." && !name.include?("\\")
        fail!("non-flat/invalid SHA256SUMS entry name: #{name.inspect}")
      end
      fail!("duplicate SHA256SUMS entry #{name}") if listed.key?(name)
      path = File.join(staging, name)
      fail!("SHA256SUMS entry #{name} absent from staging") unless File.file?(path)
      actual = sha256_file(path)
      unless actual == match[1]
        fail!("SHA256SUMS mismatch for #{name}: expected #{match[1]} actual #{actual}")
      end
      listed[name] = actual
    end
    manifest_assets = manifest_doc["assets"]
    unless manifest_assets.is_a?(Array)
      fail!("release manifest assets must be an array")
    end
    unless manifest_assets.all? { |a| a.is_a?(Hash) && a["name"].is_a?(String) && !a["name"].empty? }
      fail!("release manifest contains malformed asset entry")
    end
    expected_names = manifest_assets.map { |a| a["name"] }.sort
    expected_checksum_names = (expected_names + [RELEASE_MANIFEST_NAME]).sort
    unless listed.keys.sort == expected_checksum_names
      fail!("SHA256SUMS entries #{listed.keys.sort.inspect} != release assets + #{RELEASE_MANIFEST_NAME} #{expected_checksum_names.inspect}")
    end
    actual_manifest_sha = sha256_file(manifest_path)
    unless listed[RELEASE_MANIFEST_NAME] == actual_manifest_sha
      fail!("SHA256SUMS does not authenticate #{RELEASE_MANIFEST_NAME}: expected #{listed[RELEASE_MANIFEST_NAME]} actual #{actual_manifest_sha}")
    end
    manifest_assets.each do |asset|
      name = asset["name"]
      path = File.join(staging, name)
      fail!("manifest asset #{name} absent from staging") unless File.file?(path)
      unless sha256_file(path) == asset["sha256"] && File.size(path) == asset["bytes"]
        fail!("manifest asset #{name} digest/bytes mismatch in staging")
      end
    end

    evidence_files = []
    {
      "readiness" => READINESS_EVIDENCE,
      "inventory" => INVENTORY_EVIDENCE
    }.each do |key, rel|
      block = manifest_doc[key]
      unless block.is_a?(Hash) && block["name"] == rel &&
             block["sha256"].is_a?(String) && block["bytes"].is_a?(Integer)
        fail!("release manifest #{key} evidence block must name #{rel} with sha256/bytes")
      end
      path = File.join(staging, rel)
      fail!("staged #{key} evidence #{rel} absent") unless File.file?(path)
      unless sha256_file(path) == block["sha256"] && File.size(path) == block["bytes"]
        fail!("staged #{key} evidence #{rel} digest/bytes mismatch")
      end
      evidence_files << rel
    end
    TARGET_ORDER.each do |label|
      target = manifest_doc.dig("targets", label)
      fail!("release manifest target #{label} missing for evidence verification") unless target.is_a?(Hash)
      TARGET_EVIDENCE_FILES.each do |field, filename|
        want = target[field]
        unless want.is_a?(String) && want.match?(/\A[0-9a-f]{64}\z/)
          fail!("release manifest target #{label} #{field} missing/malformed")
        end
        rel = "evidence/#{label}/#{filename}"
        path = File.join(staging, rel)
        fail!("staged evidence #{rel} absent") unless File.file?(path)
        actual = sha256_file(path)
        unless actual == want
          fail!("staged evidence #{rel} hash mismatch: manifest #{want} actual #{actual}")
        end
        evidence_files << rel
      end
    end
    expected_files = (expected_checksum_names + [CHECKSUMS_NAME] + evidence_files).sort
    actual_files = Dir.glob(File.join(staging, "**", "*"), File::FNM_DOTMATCH)
                    .select { |p| (File.lstat(p).file? rescue false) }
                    .map { |p| p.delete_prefix("#{staging}/") }
                    .sort
    unless actual_files == expected_files
      fail!("unexpected/missing staged file(s): expected #{expected_files.inspect}, found #{actual_files.inspect}")
    end
    parsed
  end

  def promote(opts)
    root = File.expand_path(opts.fetch(:repo))
    staging_abs = safe_staging_path!(File.expand_path(opts.fetch(:staging)), root)
    # Safe staging only: clear stale staging output before any validation
    # can fail so a previous PASS staging directory never survives.
    remove_stale_tree!(staging_abs, "stale staging")
    version = opts.fetch(:version)
    tag = opts.fetch(:tag)
    source_commit = opts.fetch(:source_commit)
    mode = opts.fetch(:mode)
    fail!("mode #{mode.inspect} is not one of #{MODES.inspect}") unless MODES.include?(mode)

    inputs = ReleaseBuild.validate_common_inputs(
      repo: root, version: version, tag: tag,
      source_commit: source_commit, require_tag: opts[:require_tag] || false,
      ignore_existing_tag: opts[:ignore_existing_tag] == true
    )
    pins = inputs["pins"]
    pins_path = File.join(root, "docs", "pins", "toolchain.json")
    repo_tree = M3Readiness.source_tree_digest(root)
    inventory_path = File.expand_path(opts.fetch(:inventory))
    fail!("inventory #{inventory_path} absent") unless File.file?(inventory_path)
    readiness_path = File.expand_path(opts.fetch(:readiness))
    fail!("M3 readiness report #{readiness_path} absent") unless File.file?(readiness_path)

    maps = %i[artifact candidate verification aggregate native_report]
    target_inputs = {}
    TARGET_ORDER.each do |label|
      target_inputs[label] = {}
      maps.each do |kind|
        supplied = opts.fetch(kind)
        fail!("missing required target #{label} for --#{kind.to_s.tr('_', '-')}") unless supplied.key?(label)
        target_inputs[label][kind] = supplied[label]
      end
    end
    known = TARGET_ORDER
    maps.each do |kind|
      unknown = opts.fetch(kind).keys - known
      unless unknown.empty?
        fail!("unknown target label(s) for --#{kind.to_s.tr('_', '-')}: #{unknown.sort.join(', ')} (expected #{TARGET_ORDER.join(', ')})")
      end
    end

    targets_info = {}
    TARGET_ORDER.each do |label|
      paths = target_inputs[label]
      targets_info[label] = validate_pair!(
        label, TARGETS[label], paths,
        repo: root, version: version, source_commit: source_commit,
        pins: pins, pins_path: pins_path, repo_tree: repo_tree
      )
    end

    gate_targets = {}
    TARGET_ORDER.each do |label|
      gate_targets[label] = {
        aggregate: targets_info[label]["aggregate_path"],
        native_report: targets_info[label]["native_report_path"]
      }
    end
    begin
      joined = M3Readiness.validate(
        { repo: root, inventory: inventory_path, targets: gate_targets },
        require_mode: true
      )
    rescue M3Readiness::Error, DistEvidence::Error, DistCandidate::Error => e
      fail!("M3 readiness revalidation failed: #{e.message}")
    end
    unless joined[:status] == "PASS" && joined[:report].is_a?(Hash)
      fail!("M3 readiness revalidation did not PASS (status #{joined[:status].inspect})")
    end
    computed = joined[:report]
    readiness_doc = validate_readiness!(readiness_path, computed, targets_info,
                                        inventory_path, repo_tree, source_commit)

    notice_paths = check_approved_source_notices(root)
    release_notes_path = resolve_release_notes(root, tag, mode, opts[:release_notes])

    staging_parent = File.dirname(staging_abs)
    FileUtils.mkdir_p(staging_parent)
    tmp = "#{staging_abs}.tmp.#{Process.pid}"
    FileUtils.rm_rf(tmp)
    FileUtils.mkdir_p(tmp)
    done = false
    begin
      assets = []
      TARGET_ORDER.each do |label|
        info = targets_info[label]
        dest = File.join(tmp, info["artifact_name"])
        FileUtils.cp(info["artifact_path"], dest)
        File.chmod(0o644, dest)
        unless sha256_file(dest) == info["tarball_sha256"] && File.size(dest) == info["tarball_bytes"]
          fail!("copied artifact #{info['artifact_name']} no longer matches verified bytes")
        end
        assets << {
          "name" => info["artifact_name"],
          "sha256" => info["tarball_sha256"],
          "bytes" => info["tarball_bytes"],
          "kind" => "archive"
        }
      end

      notice_names = notice_paths.map { |rel| staged_notice_name(rel) }
      unless notice_names.uniq.size == notice_names.size
        fail!("approved notice flat asset names collide: #{notice_names.inspect}")
      end
      notice_paths.each do |rel|
        asset_name = staged_notice_name(rel)
        fail!("staged notice name #{asset_name.inspect} is not a flat asset name") if asset_name.include?("/")
        src = File.join(root, rel)
        fail!("approved notice #{rel} absent") unless File.file?(src)
        dest = File.join(tmp, asset_name)
        FileUtils.cp(src, dest)
        File.chmod(0o644, dest)
        sha = sha256_file(src)
        unless sha256_file(dest) == sha
          fail!("copied notice #{rel} digest mismatch")
        end
        assets << {
          "name" => asset_name,
          "source_path" => rel,
          "sha256" => sha,
          "bytes" => File.size(src),
          "kind" => "notice"
        }
      end

      release_notes_asset = nil
      notes_source = nil
      if release_notes_path
        canonical_rel = notes_source_rel(tag)
        canonical_path = File.join(root, canonical_rel)
        if File.file?(canonical_path) &&
           sha256_file(canonical_path) == sha256_file(release_notes_path) &&
           File.size(canonical_path) == File.size(release_notes_path)
          notes_source = canonical_rel
        elsif mode == "release-draft"
          fail!("release notes #{release_notes_path} differ from approved repository release notes #{canonical_path}")
        end
        dest = File.join(tmp, RELEASE_NOTES_NAME)
        FileUtils.cp(release_notes_path, dest)
        File.chmod(0o644, dest)
        sha = sha256_file(dest)
        assets << {
          "name" => RELEASE_NOTES_NAME,
          "source_path" => notes_source,
          "sha256" => sha,
          "bytes" => File.size(dest),
          "kind" => "release-notes"
        }
        release_notes_asset = {
          "name" => RELEASE_NOTES_NAME,
          "source_path" => notes_source,
          "sha256" => sha,
          "bytes" => File.size(dest)
        }
      end

      assets = assets.sort_by { |a| a["name"] }
      unless assets.map { |a| a["name"] }.uniq.size == assets.size
        fail!("staged asset names are not unique: #{assets.map { |a| a['name'] }.inspect}")
      end
      unless assets.all? { |a| !a["name"].include?("/") }
        fail!("staged asset names must be flat (GitHub release assets upload by basename)")
      end

      FileUtils.mkdir_p(File.join(tmp, "evidence"))
      readiness_sha = sha256_file(readiness_path)
      readiness_dest = File.join(tmp, READINESS_EVIDENCE)
      readiness_changed = stage_readiness_evidence(readiness_path, readiness_dest, root)
      if !readiness_changed && sha256_file(readiness_dest) != readiness_sha
        fail!("copied readiness report digest mismatch")
      end
      readiness_asset = {
        "name" => READINESS_EVIDENCE,
        "sha256" => sha256_file(readiness_dest),
        "bytes" => File.size(readiness_dest)
      }

      inventory_sha = sha256_file(inventory_path)
      inventory_dest = File.join(tmp, INVENTORY_EVIDENCE)
      FileUtils.cp(inventory_path, inventory_dest)
      File.chmod(0o644, inventory_dest)
      unless sha256_file(inventory_dest) == inventory_sha
        fail!("copied inventory digest mismatch")
      end
      inventory_asset = {
        "name" => INVENTORY_EVIDENCE,
        "sha256" => sha256_file(inventory_dest),
        "bytes" => File.size(inventory_dest)
      }

      staged_evidence_hashes = {}
      TARGET_ORDER.each do |label|
        info = targets_info[label]
        staged_evidence_hashes[label] = {}
        label_rel = "evidence/#{label}"
        FileUtils.mkdir_p(File.join(tmp, label_rel))
        TARGET_EVIDENCE_FILES.each do |field, filename|
          source_key = {
            "candidate_manifest_sha256" => :candidate,
            "verification_manifest_sha256" => :verification,
            "aggregate_sha256" => :aggregate,
            "native_report_sha256" => :native_report
          }.fetch(field)
          src = info.fetch("#{source_key}_path")
          want = info.fetch("#{source_key}_sha256")
          rel = "#{label_rel}/#{filename}"
          dest = File.join(tmp, rel)
          changed = if source_key == :verification
            stage_verification_evidence(src, dest, info["build_command"], label)
          else
            FileUtils.cp(src, dest)
            File.chmod(0o644, dest)
            false
          end
          actual = sha256_file(dest)
          if !changed && actual != want
            fail!("copied evidence #{rel} digest mismatch")
          end
          staged_evidence_hashes[label][field] = actual
        end
      end

      target_manifest = {}
      TARGET_ORDER.each do |label|
        info = targets_info[label]
        spec = TARGETS[label]
        target_manifest[label] = {
          "platform" => { "system" => spec["system"], "machine" => spec["machine"] },
          "artifact" => {
            "name" => info["artifact_name"],
            "sha256" => info["tarball_sha256"],
            "bytes" => info["tarball_bytes"],
            "binary_sha256" => info["binary_sha256"],
            "binary_bytes" => info["binary_bytes"]
          },
          "build_command" => info["build_command"],
          "candidate_manifest_sha256" => staged_evidence_hashes[label]["candidate_manifest_sha256"],
          "verification_manifest_sha256" => staged_evidence_hashes[label]["verification_manifest_sha256"],
          "aggregate_sha256" => staged_evidence_hashes[label]["aggregate_sha256"],
          "native_report_sha256" => staged_evidence_hashes[label]["native_report_sha256"]
        }
      end
      manifest_doc = {
        "schema" => MANIFEST_SCHEMA,
        "kind" => "release-staging",
        "mode" => mode,
        "version" => version,
        "tag" => tag,
        "source_git_commit" => source_commit,
        "source_tree_sha256" => repo_tree,
        "pins" => pins,
        "required_targets" => TARGET_ORDER,
        "targets" => target_manifest,
        "readiness" => readiness_asset,
        "inventory" => inventory_asset,
        "assets" => assets,
        "release_notes" => release_notes_asset,
        "approved_notices" => assets.select { |a| a["kind"] == "notice" }.map { |a| a["name"] }.sort
      }
      manifest_path = File.join(tmp, RELEASE_MANIFEST_NAME)
      File.write(manifest_path, JSON.pretty_generate(manifest_doc) + "\n")
      File.chmod(0o644, manifest_path)
      checksum_entries = assets.map { |a| [a["name"], a["sha256"]] }
      checksum_entries << [RELEASE_MANIFEST_NAME, sha256_file(manifest_path)]
      checksums_text = checksum_entries.sort_by { |name, _sha| name }
                                       .map { |name, sha| "#{sha}  #{name}\n" }.join
      checksums_path = File.join(tmp, CHECKSUMS_NAME)
      File.write(checksums_path, checksums_text)
      File.chmod(0o644, checksums_path)
      verify_staged_staging(tmp, manifest_doc)

      fail!("staging path #{staging_abs} unexpectedly exists") if File.exist?(staging_abs)
      File.rename(tmp, staging_abs)
      done = true
      {
        "staging" => staging_abs,
        "manifest" => manifest_doc,
        "readiness" => readiness_doc
      }
    ensure
      FileUtils.rm_rf(tmp) unless done
      FileUtils.rm_rf(staging_abs) unless done
    end
  end

  def remove_stale_tree!(path, label)
    return unless File.exist?(path) || File.symlink?(path)
    FileUtils.rm_r(path, force: false)
  rescue Errno::ENOENT
    nil
  rescue SystemCallError => e
    fail!("cannot remove #{label} #{path}: #{e.message}")
  end

  def clear_stale_staging_from_argv(argv)
    repo = File.expand_path("..", __dir__)
    staging_values = []
    seen_targets = Hash.new { |h, k| h[k] = {} }
    i = 0
    while i < argv.length
      arg = argv[i]
      if CLI_FLAG_ONLY.key?(arg)
        i += 1
      elsif CLI_VALUE_FLAGS.key?(arg)
        value = argv[i + 1]
        break if value.nil? || value.empty? || value.start_with?("--")
        if arg == "--repo"
          repo = File.expand_path(value)
        elsif arg == "--staging"
          staging_values << value
        end
        i += 2
      elsif CLI_TARGET_FLAGS.key?(arg)
        spec = argv[i + 1]
        break if spec.nil? || spec.empty? || spec.start_with?("--")
        label, path = spec.split("=", 2)
        break if label.to_s.empty? || path.to_s.empty?
        break if seen_targets[arg].key?(label)
        seen_targets[arg][label] = true
        i += 2
      else
        break
      end
    end
    first_error = nil
    staging_values.each do |staging|
      staging_abs = nil
      begin
        staging_abs = safe_staging_path!(File.expand_path(staging), repo)
        remove_stale_tree!(staging_abs, "stale staging")
      rescue Error => e
        first_error ||= e
      rescue SystemCallError => e
        first_error ||= Error.new("cannot remove stale staging #{staging_abs || staging}: #{e.message}")
      end
    end
    raise first_error if first_error
  end

  def parse_args(argv)
    opts = {
      repo: File.expand_path("..", __dir__),
      version: nil, tag: nil, source_commit: nil,
      mode: "dry-run", readiness: nil, inventory: nil,
      release_notes: nil, staging: nil, require_tag: false,
      ignore_existing_tag: false,
      artifact: {}, candidate: {}, verification: {},
      aggregate: {}, native_report: {}
    }
    i = 0
    while i < argv.length
      arg = argv[i]
      if CLI_FLAG_ONLY.key?(arg)
        opts[CLI_FLAG_ONLY[arg]] = true
        i += 1
      elsif CLI_VALUE_FLAGS.key?(arg)
        value = argv[i + 1]
        if value.nil? || value.empty? || value.start_with?("--")
          raise ArgumentError, "#{arg} requires a value"
        end
        opts[CLI_VALUE_FLAGS[arg]] = value
        i += 2
      elsif CLI_TARGET_FLAGS.key?(arg)
        spec = argv[i + 1]
        if spec.nil? || spec.empty? || spec.start_with?("--")
          raise ArgumentError, "#{arg} requires TARGET=PATH"
        end
        label, path = spec.split("=", 2)
        if label.to_s.empty? || path.to_s.empty?
          raise ArgumentError, "#{arg} expects TARGET=PATH: #{spec}"
        end
        key = CLI_TARGET_FLAGS[arg]
        if TARGET_FLAG_KEYS.include?(key) && opts[key].key?(label)
          raise ArgumentError, "duplicate #{arg} for target #{label}"
        end
        opts[key][label] = path
        i += 2
      else
        raise ArgumentError, "unknown argument #{arg}"
      end
    end
    opts
  end

  def run_cli(argv)
    clear_stale_staging_from_argv(argv)
    opts = parse_args(argv)
    %i[version tag source_commit staging].each do |key|
      raise ArgumentError, "--#{key.to_s.tr('_', '-')} is required" if opts[key].nil?
    end
    opts[:readiness] = nil if opts[:readiness] == ""
    raise ArgumentError, "--readiness is required" if opts[:readiness].nil?
    opts[:inventory] ||= File.join(opts[:repo], "docs/results/2026-12-30-aot-mcp-rename/evidence-inventory.json")
    result = promote(opts)
    m = result["manifest"]
    puts "release-promote: PASS (mode #{m['mode']}, #{m['tag']} @ #{m['source_git_commit'][0, 12]}, #{m['targets'].size} targets, staging #{result['staging']})"
    0
  rescue ArgumentError => e
    warn "release-promote: FAIL - #{e.message}"
    2
  rescue Error, ReleaseBuild::Error, DistCandidate::Error, DistEvidence::Error, M3Readiness::Error => e
    warn "release-promote: FAIL - #{e.message}"
    1
  end
end

if __FILE__ == $PROGRAM_NAME
  exit ReleasePromote.run_cli(ARGV.dup)
end
