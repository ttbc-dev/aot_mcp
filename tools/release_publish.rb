# frozen_string_literal: true

# Release draft publication gate (M4-F, issue #72). The only tool that
# can invoke a GitHub release write operation, and only for an already
# promoted release-draft staging directory whose exact verified bytes,
# approved notices and release notes are re-verified here. It requires:
#   - a clean checkout at the exact reviewed source commit with an
#     existing operator-approved tag ref pointing at that commit;
#   - the staging manifest mode "release-draft" (dry-run staging can
#     never be published);
#   - exact explicit authorization text
#     "authorize-release <tag> <source_commit>";
#   - unchanged staged assets/SHA256SUMS/manifests and approved notice
#     inventories inside both archives;
#   - release-manifest.json authenticated by SHA256SUMS, staged release
#     notes bound to the approved repository docs/release-notes/<tag>.md,
#     and the staged candidate/verification/aggregate/native/readiness
#     evidence bundle revalidated against the archive, checkout source
#     tree, pins and commit.
#
#   ruby tools/release_publish.rb --staging DIR --repo DIR \
#     --version V --tag TAG --source-commit SHA \
#     --authorization "authorize-release <tag> <commit>" \
#     [--repository OWNER/REPO] [--gh PATH] [--execute]
#
# Without --execute the tool validates everything and prints a safe
# dry-run plan without calling gh. With --execute it invokes
# `gh release create ... --draft --verify-tag` with the exact staged
# asset files; it never publishes a release (no --draft flag removal)
# and requires GH_TOKEN in the environment.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require_relative "release_build"
require_relative "release_promote"
require_relative "m3_readiness_gate"
require_relative "dist_candidate_check"
require_relative "notice_inventory"

module ReleasePublish
  MANIFEST_SCHEMA = "aot_mcp-release-manifest/1"
  TARGETS = ReleaseBuild::TARGETS
  TARGET_ORDER = ReleaseBuild::TARGET_ORDER
  REPO_SLUG_PATTERN = /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\z/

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

  def expected_authorization(tag, source_commit)
    "authorize-release #{tag} #{source_commit}"
  end

  def validate_staging(opts)
    staging = File.expand_path(opts.fetch(:staging))
    fail!("staging directory #{staging} absent") unless File.directory?(staging)
    required_auth = expected_authorization(opts.fetch(:tag), opts.fetch(:source_commit))
    unless opts.fetch(:authorization).to_s == required_auth
      fail!("authorization does not match exact approved tag/commit (expected #{required_auth.inspect})")
    end
    validate_staging_content(opts)
  end

  # Validate a native release-staging directory without requiring the
  # legacy same-run authorization string or an already-created tag.
  # Used by the byte-bound candidate package verifier (issue #126).
  def validate_staging_content(opts)
    staging = File.expand_path(opts.fetch(:staging))
    root = File.expand_path(opts.fetch(:repo))
    version = opts.fetch(:version)
    tag = opts.fetch(:tag)
    source_commit = opts.fetch(:source_commit)
    require_tag = opts.key?(:require_tag) ? opts[:require_tag] : true
    ignore_existing_tag = opts[:ignore_existing_tag] == true

    fail!("staging directory #{staging} absent") unless File.directory?(staging)

    inputs = ReleaseBuild.validate_common_inputs(
      repo: root, version: version, tag: tag,
      source_commit: source_commit, require_tag: require_tag,
      ignore_existing_tag: ignore_existing_tag
    )
    pins = inputs["pins"]
    repo_tree = M3Readiness.source_tree_digest(root)

    manifest = parse_json(File.join(staging, "release-manifest.json"), "release manifest")
    unless manifest["schema"] == MANIFEST_SCHEMA && manifest["kind"] == "release-staging"
      fail!("staging manifest schema/kind is not #{MANIFEST_SCHEMA} release-staging")
    end
    unless manifest["mode"] == "release-draft"
      fail!("staging mode #{manifest['mode'].inspect} != \"release-draft\" — dry-run staging cannot be published")
    end
    unless manifest["version"] == version && manifest["tag"] == tag &&
           manifest["source_git_commit"] == source_commit
      fail!("staging manifest version/tag/commit mismatch with requested release")
    end
    unless manifest["source_tree_sha256"] == repo_tree
      fail!("staging manifest source tree does not match checkout source tree")
    end
    unless manifest["pins"] == pins
      fail!("staging manifest pins != docs/pins/toolchain.json")
    end
    unless manifest["required_targets"] == TARGET_ORDER
      fail!("staging manifest required_targets != #{TARGET_ORDER.inspect}")
    end
    targets = manifest["targets"]
    unless targets.is_a?(Hash) && targets.keys.sort == TARGET_ORDER.sort
      fail!("staging manifest targets must cover both required native targets")
    end
    assets = manifest["assets"]
    unless assets.is_a?(Array) && !assets.empty?
      fail!("staging manifest has no assets")
    end
    unless assets.all? { |a| a.is_a?(Hash) && a["name"].is_a?(String) && !a["name"].empty? && !a["name"].include?("/") }
      fail!("staging manifest contains malformed/non-flat asset entry; GitHub release assets upload by basename")
    end

    ReleasePromote.verify_staged_staging(staging, manifest)

    notice_paths = ReleasePromote.check_approved_source_notices(root)
    allowed_asset_kinds = %w[archive notice release-notes]
    unless assets.all? { |a| allowed_asset_kinds.include?(a["kind"]) }
      fail!("staging manifest contains asset(s) with missing/unsupported kind; expected #{allowed_asset_kinds.join(', ')}")
    end
    asset_names = assets.map { |a| a["name"] }.sort
    expected_notices = notice_paths.map { |rel| ReleasePromote.staged_notice_name(rel) }.sort
    notice_assets = assets.select { |a| a["kind"] == "notice" }
    notice_names = notice_assets.map { |a| a["name"] }.sort
    unless notice_names == expected_notices
      fail!("staging manifest notices #{notice_names.inspect} != approved notices #{expected_notices.inspect}")
    end
    unless notice_assets.map { |a| a["source_path"] }.sort == notice_paths.sort
      fail!("staging manifest notice source_path values do not cover approved notice sources")
    end
    unless manifest["approved_notices"].is_a?(Array) && manifest["approved_notices"].sort == expected_notices
      fail!("staging manifest approved_notices #{manifest['approved_notices'].inspect} != #{expected_notices.inspect}")
    end
    notice_paths.each do |rel|
      asset_name = ReleasePromote.staged_notice_name(rel)
      entry = notice_assets.find { |a| a["source_path"] == rel }
      unless entry && entry["name"] == asset_name
        fail!("staging manifest notice entry for #{rel} missing or not named #{asset_name.inspect}")
      end
      staged = File.join(staging, asset_name)
      src = File.join(root, rel)
      fail!("staged approved notice #{asset_name} absent") unless File.file?(staged)
      unless sha256_file(staged) == sha256_file(src) && File.size(staged) == File.size(src)
        fail!("staged approved notice #{asset_name} differs from approved source notice #{rel}")
      end
      unless entry["sha256"] == sha256_file(staged) && entry["bytes"] == File.size(staged)
        fail!("staging manifest notice entry for #{asset_name} digest/bytes mismatch")
      end
    end
    notes = manifest["release_notes"]
    expected_notes_rel = ReleasePromote.notes_source_rel(tag)
    expected_notes_path = File.join(root, expected_notes_rel)
    unless notes.is_a?(Hash) && notes["name"] == ReleasePromote::RELEASE_NOTES_NAME
      fail!("release-draft staging is missing approved release notes")
    end
    unless notes["source_path"] == expected_notes_rel
      fail!("staging manifest release_notes source_path #{notes['source_path'].inspect} != approved #{expected_notes_rel.inspect}")
    end
    notes_path = File.join(staging, ReleasePromote::RELEASE_NOTES_NAME)
    fail!("staged RELEASE_NOTES.md absent") unless File.file?(notes_path)
    fail!("approved repository release notes absent: #{expected_notes_path}") unless File.file?(expected_notes_path)
    unless sha256_file(notes_path) == notes["sha256"] && File.size(notes_path) == notes["bytes"]
      fail!("staged RELEASE_NOTES.md digest/bytes mismatch")
    end
    unless sha256_file(notes_path) == sha256_file(expected_notes_path) &&
           File.size(notes_path) == File.size(expected_notes_path)
      fail!("staged RELEASE_NOTES.md differs from approved repository release notes #{expected_notes_rel}")
    end
    release_notes_assets = assets.select { |a| a["kind"] == "release-notes" }
    unless release_notes_assets.size == 1 && release_notes_assets[0]["name"] == notes["name"]
      fail!("staging manifest release-notes asset must be exactly #{notes['name'].inspect}")
    end
    unless release_notes_assets[0]["source_path"] == expected_notes_rel &&
           release_notes_assets[0]["sha256"] == notes["sha256"] &&
           release_notes_assets[0]["bytes"] == notes["bytes"]
      fail!("staging manifest release-notes asset source/digest/bytes disagree with release_notes block")
    end

    archive_assets = assets.select { |a| a["kind"] == "archive" }.map { |a| a["name"] }.sort
    expected_archives = TARGET_ORDER.map { |label| ReleaseBuild.expected_artifact_name(version, label) }.sort
    unless archive_assets == expected_archives
      fail!("staging manifest archive assets #{archive_assets.inspect} != #{expected_archives.inspect}")
    end
    expected_asset_names = (expected_archives + expected_notices + [notes["name"]]).sort
    unless asset_names == expected_asset_names
      fail!("staging manifest asset set #{asset_names.inspect} != expected release assets #{expected_asset_names.inspect} — unexpected or missing asset")
    end
    pins_path = File.join(root, "docs", "pins", "toolchain.json")
    evidence_dir = File.join(staging, "evidence")
    targets_info = {}
    TARGET_ORDER.each do |label|
      spec = TARGETS[label]
      target = targets[label]
      unless target.is_a?(Hash) &&
             target["platform"] == { "system" => spec["system"], "machine" => spec["machine"] } &&
             target["artifact"].is_a?(Hash)
        fail!("staging manifest target #{label} malformed")
      end
      expected_name = ReleaseBuild.expected_artifact_name(version, label)
      artifact = target["artifact"]
      unless artifact["name"] == expected_name
        fail!("staging manifest target #{label} artifact name #{artifact['name'].inspect} != #{expected_name.inspect}")
      end
      staged = File.join(staging, expected_name)
      fail!("staged archive #{expected_name} absent") unless File.file?(staged)
      label_evidence = File.join(evidence_dir, label)
      paths = {
        artifact: staged,
        candidate: File.join(label_evidence, "candidate-manifest.json"),
        verification: File.join(label_evidence, "verification-manifest.json"),
        aggregate: File.join(label_evidence, "aggregate.json"),
        native_report: File.join(label_evidence, "native-report.json")
      }
      info = ReleasePromote.validate_pair!(
        label, spec, paths,
        repo: root, version: version, source_commit: source_commit,
        pins: pins, pins_path: pins_path, repo_tree: repo_tree
      )
      unless info["tarball_sha256"] == artifact["sha256"] &&
             info["tarball_bytes"] == artifact["bytes"] &&
             info["binary_sha256"] == artifact["binary_sha256"] &&
             info["binary_bytes"] == artifact["binary_bytes"] &&
             info["source_tree_sha256"] == manifest["source_tree_sha256"] &&
             info["build_command"] == target["build_command"] &&
             info["candidate_sha256"] == target["candidate_manifest_sha256"] &&
             info["verification_sha256"] == target["verification_manifest_sha256"] &&
             info["aggregate_sha256"] == target["aggregate_sha256"] &&
             info["native_report_sha256"] == target["native_report_sha256"]
        fail!("staged archive/evidence identity for #{label} differs from staged release manifest")
      end
      staged_verification = ReleasePromote.parse_json(paths[:verification], "staged verification manifest #{label}")
      unless staged_verification["build_command"] == info["build_command"]
        fail!("staged verification manifest #{label} build_command #{staged_verification['build_command'].inspect} is not the portable expected #{info['build_command'].inspect}")
      end
      targets_info[label] = info
    end

    gate_targets = TARGET_ORDER.to_h do |label|
      label_evidence = File.join(evidence_dir, label)
      [label, {
        aggregate: File.join(label_evidence, "aggregate.json"),
        native_report: File.join(label_evidence, "native-report.json")
      }]
    end
    readiness_path = File.join(staging, ReleasePromote::READINESS_EVIDENCE)
    inventory_path = File.join(staging, ReleasePromote::INVENTORY_EVIDENCE)
    begin
      joined = M3Readiness.validate(
        { repo: root, inventory: inventory_path, targets: gate_targets },
        require_mode: true
      )
    rescue M3Readiness::Error, DistEvidence::Error, DistCandidate::Error => e
      fail!("staged M3 readiness revalidation failed: #{e.message}")
    end
    unless joined[:status] == "PASS" && joined[:report].is_a?(Hash)
      fail!("staged M3 readiness revalidation did not PASS (status #{joined[:status].inspect})")
    end
    ReleasePromote.validate_readiness!(
      readiness_path, joined[:report], targets_info,
      inventory_path, repo_tree, source_commit
    )
    { "staging" => staging, "manifest" => manifest, "assets" => asset_names }
  end

  def parse_args(argv)
    opts = {
      staging: nil, repo: File.expand_path("..", __dir__),
      version: nil, tag: nil, source_commit: nil,
      authorization: nil, repository: ENV["GITHUB_REPOSITORY"],
      gh: "gh", execute: false
    }
    value_flags = {
      "--staging" => :staging, "--repo" => :repo,
      "--version" => :version, "--tag" => :tag,
      "--source-commit" => :source_commit,
      "--authorization" => :authorization,
      "--repository" => :repository, "--gh" => :gh
    }
    i = 0
    while i < argv.length
      arg = argv[i]
      if arg == "--execute"
        opts[:execute] = true
        i += 1
      elsif value_flags.key?(arg)
        value = argv[i + 1]
        if value.nil? || value.empty? || value.start_with?("--")
          raise ArgumentError, "#{arg} requires a value"
        end
        opts[value_flags[arg]] = value
        i += 2
      else
        raise ArgumentError, "unknown argument #{arg}"
      end
    end
    opts
  end

  def run_cli(argv)
    opts = parse_args(argv)
    %i[staging version tag source_commit].each do |key|
      raise ArgumentError, "--#{key.to_s.tr('_', '-')} is required" if opts[key].nil?
    end
    validation = validate_staging(opts)
    manifest = validation["manifest"]
    auth = expected_authorization(opts[:tag], opts[:source_commit])

    unless opts[:execute]
      puts "release-publish: PASS (legacy dry-run validation only; use tools/release_candidate.rb publish-draft for byte-bound promotion)"
      return 0
    end
    fail!("legacy release_publish --execute path is disabled; use tools/release_candidate.rb publish-draft with a byte-bound approval package and channel authorization")

    repository = opts[:repository].to_s
    unless repository.match?(REPO_SLUG_PATTERN)
      raise ArgumentError, "--repository OWNER/REPO (or GITHUB_REPOSITORY) is required for --execute"
    end
    token = ENV["GH_TOKEN"].to_s
    fail!("GH_TOKEN is required for --execute") if token.empty?

    staging = validation["staging"]
    notes_file = File.join(staging, "RELEASE_NOTES.md")
    assets = validation["assets"]
    asset_paths = (assets + ["SHA256SUMS", "release-manifest.json"]).uniq.sort.map do |name|
      path = File.join(staging, name)
      fail!("staged asset #{name} absent") unless File.file?(path)
      path
    end
    gh = opts[:gh].to_s
    fail!("gh executable is empty") if gh.empty?
    gh_args = [
      "release", "create", opts[:tag],
      "--repo", repository,
      "--draft",
      "--verify-tag",
      "--title", "aot_mcp #{opts[:tag]}",
      "--notes-file", notes_file,
      *asset_paths
    ]
    out, err, status = Open3.capture3({ "GH_TOKEN" => token }, gh, *gh_args)
    unless status.success?
      fail!("gh release create failed (exit #{status.exitstatus}): #{(err + out).strip}")
    end
    puts "release-publish: PASS (draft release #{opts[:tag]} created from verified staged bytes; authorization #{auth.inspect})"
    0
  rescue ArgumentError => e
    warn "release-publish: FAIL - #{e.message}"
    2
  rescue Error, ReleaseBuild::Error, ReleasePromote::Error, DistCandidate::Error,
         M3Readiness::Error, DistEvidence::Error => e
    warn "release-publish: FAIL - #{e.message}"
    1
  end
end

if __FILE__ == $PROGRAM_NAME
  exit ReleasePublish.run_cli(ARGV.dup)
end
