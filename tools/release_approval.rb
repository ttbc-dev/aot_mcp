# frozen_string_literal: true

# Shared byte-bound release approval package primitives (issue #126).
# Reads and authenticates the canonical release-candidate approval
# package produced by tools/release_candidate.rb; performs only
# pure/file-based checks (no network, no GitHub or RubyGems mutation).
#
# Package schema: aot_mcp-release-approval-package/1. The approval
# digest is SHA256 over the canonical (recursively key-sorted, compact)
# JSON of the package without its "approval_digest" member. Every
# channel artifact, checksum file, manifest, release-note digest and
# required verification result is bound by that digest.

require "digest"
require "json"
require "time"
require_relative "release_build"
require_relative "m3_readiness_gate"

module ReleaseApproval
  SCHEMA = "aot_mcp-release-approval-package/1"
  VERIFICATION_RECORD_SCHEMA = "aot_mcp-release-verification-record/1"
  REPOSITORY = "ttbc-dev/aot_mcp"
  CHANNELS = %w[github-release rubygems].freeze
  GITHUB_AUTHORIZATION_PREFIX = "authorize-release-draft"
  RUBYGEMS_AUTHORIZATION_PREFIX = "authorize-rubygems"
  DEFAULT_MAX_AGE_HOURS = 168.0
  SHA256_PATTERN = /\A[0-9a-f]{64}\z/
  COMMIT_PATTERN = /\A[0-9a-f]{40}\z/
  REPO_PATTERN = /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\z/

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  def sha256_file(path)
    Digest::SHA256.file(path).hexdigest
  end

  def sha256_hex(text)
    Digest::SHA256.hexdigest(text)
  end

  def canonical_json(value)
    JSON.generate(canonicalize(value))
  end

  def canonicalize(value)
    case value
    when Hash
      value.keys.map(&:to_s).sort.to_h do |key|
        raw = value.key?(key) ? value[key] : value[key.to_sym]
        [key, canonicalize(raw)]
      end
    when Array
      value.map { |entry| canonicalize(entry) }
    else
      value
    end
  end

  def compute_digest(package)
    fail!("approval package must be a JSON object") unless package.is_a?(Hash)
    copy = package.dup
    copy.delete("approval_digest")
    sha256_hex(canonical_json(copy))
  end

  def github_authorization(tag, source_commit, approval_digest)
    "#{GITHUB_AUTHORIZATION_PREFIX} #{tag} #{source_commit} #{approval_digest}"
  end

  def rubygems_authorization(tag, source_commit, approval_digest)
    "#{RUBYGEMS_AUTHORIZATION_PREFIX} #{tag} #{source_commit} #{approval_digest}"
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

  def parse_time(value, label)
    fail!("#{label} must be an RFC3339 UTC timestamp") unless value.is_a?(String) && !value.empty?
    Time.iso8601(value).utc
  rescue ArgumentError => e
    fail!("#{label} is not a valid timestamp (#{value.inspect}): #{e.message}")
  end

  def format_time(time)
    time.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
  end

  def now_time(now_arg = nil)
    return Time.now.utc if now_arg.nil? || now_arg.to_s.empty?
    parse_time(now_arg.to_s, "now")
  end

  def digest?(value)
    value.is_a?(String) && value.match?(SHA256_PATTERN)
  end

  def commit?(value)
    value.is_a?(String) && value.match?(COMMIT_PATTERN)
  end

  def relative_flat_or_nested?(path)
    return false unless path.is_a?(String) && !path.empty?
    return false if path.start_with?("/") || path.include?("\\")
    segments = path.split("/", -1)
    segments.none? { |seg| seg.empty? || seg == "." || seg == ".." }
  end

  def expected_native_archives(version)
    ReleaseBuild::TARGET_ORDER.map do |label|
      ReleaseBuild.expected_artifact_name(version, label)
    end.sort
  end

  def validate_source_binding!(package, repo:)
    root = File.expand_path(repo)
    source = package["source"]
    fail!("approval package source block malformed") unless source.is_a?(Hash)
    commit = package["source_git_commit"]
    unless commit?(commit) && source["commit"] == commit && source["tree_clean"] == true
      fail!("approval package source commit/tree_clean binding malformed")
    end
    tree = M3Readiness.source_tree_digest(root)
    unless package["source_tree_sha256"] == tree && source["source_tree_sha256"] == tree
      fail!("approval package source tree does not match checkout source tree")
    end
    head_out, _err, head_status = ReleaseBuild.git(root, "rev-parse", "HEAD")
    fail!("cannot resolve checkout HEAD in #{root}") unless head_status.success?
    unless head_out.strip == commit
      fail!("approval package source commit #{commit} != checkout HEAD #{head_out.strip}")
    end
    status_out, _serr, sstatus = ReleaseBuild.git(root, "status", "--porcelain")
    fail!("cannot read checkout status in #{root}") unless sstatus.success?
    fail!("dirty git tree in #{root}; approved source must be the exact clean reviewed commit") unless status_out.strip.empty?
    pins = ReleaseBuild.expected_pins(root)
    unless package["pins"] == pins && source["pins"] == pins
      fail!("approval package toolchain pins do not match docs/pins/toolchain.json")
    end
    toolchain_path = File.join(root, "docs", "pins", "toolchain.json")
    toolchain_sha = sha256_file(toolchain_path)
    unless source.dig("toolchain", "path") == "docs/pins/toolchain.json" &&
           source.dig("toolchain", "sha256") == toolchain_sha
      fail!("approval package toolchain digest does not match docs/pins/toolchain.json")
    end
    pins_doc = parse_json(toolchain_path, "toolchain pins")
    expected_versions = pins_doc.dig("cruby", "supported_series").map { |e| e["latest_patch"] }
                               .sort_by { |v| v.split(".").map(&:to_i) }
    oracle_version = pins_doc.dig("cruby", "semantic_oracle", "version").to_s
    ruby_block = source["ruby"]
    unless ruby_block.is_a?(Hash) &&
           ruby_block["required_versions"] == expected_versions &&
           ruby_block.dig("oracle", "version") == oracle_version &&
           ruby_block.dig("oracle", "flags").is_a?(Array) &&
           ruby_block.dig("oracle", "flags").include?("--enable-frozen-string-literal")
      fail!("approval package CRuby required versions/oracle do not match docs/pins/toolchain.json")
    end
    spinel_pin = source["spinel_pin"]
    unless spinel_pin.is_a?(Hash) &&
           spinel_pin["commit"] == pins["spinel_commit"] &&
           spinel_pin["ref"] == pins["spinel_ref"]
      fail!("approval package Spinel pin does not match docs/pins/toolchain.json")
    end
    notes_rel = "docs/release-notes/#{package['tag']}.md"
    notes_path = File.join(root, notes_rel)
    fail!("approved release notes absent: #{notes_rel}") unless File.file?(notes_path)
    notes_sha = sha256_file(notes_path)
    unless package.dig("release_notes", "path") == notes_rel &&
           package.dig("release_notes", "sha256") == notes_sha
      fail!("approval package release notes digest does not match #{notes_rel}")
    end
    unless package["repository"].is_a?(String) && package["repository"].match?(REPO_PATTERN)
      fail!("approval package repository invalid")
    end
    [pins, tree, notes_sha]
  end

  # Validate package-level shape, canonical digest, eligibility, expiry,
  # source binding and artifact metadata against the staging directory.
  # Does not perform the channel semantic revalidation (native evidence
  # / gem staging), which ReleaseCandidate.verify_staging! adds.
  def validate_package!(staging_dir, package_override: nil, repository: nil, version: nil, tag: nil,
                        source_commit: nil, require_publication_eligible: false,
                        expected_approval_digest: nil, expected_run_id: nil,
                        expected_artifact_name: nil, expected_channel: nil,
                        authorization: nil, now: nil, max_age_hours: nil,
                        require_source_binding: true, repo: nil)
    staging = File.expand_path(staging_dir)
    fail!("staging directory #{staging} absent") unless File.directory?(staging)
    entries = Dir.children(staging).sort
    allowed = %w[approval-package.json github rubygems verification verification-record.json].sort
    unless entries == allowed
      fail!("staging directory entries #{entries.inspect} != #{allowed.inspect} (unexpected or missing staging material)")
    end
    %w[github rubygems verification].each do |dir|
      fail!("staging #{dir} entry is not a plain directory") unless File.directory?(File.join(staging, dir)) && !File.symlink?(File.join(staging, dir))
    end
    package_path = File.join(staging, "approval-package.json")
    package = package_override || parse_json(package_path, "approval package")
    fail!("approval package schema #{package['schema'].inspect} != #{SCHEMA}") unless package["schema"] == SCHEMA
    unless package["kind"] == "release-approval-package" && package["package_version"] == 1
      fail!("approval package kind/package_version mismatch")
    end
    digest = compute_digest(package)
    fail!("approval package digest mismatch (expected #{digest}, recorded #{package['approval_digest'].inspect})") unless package["approval_digest"] == digest
    if expected_approval_digest && !expected_approval_digest.to_s.empty?
      unless expected_approval_digest.to_s == digest
        fail!("approval digest #{expected_approval_digest} != canonical package digest #{digest}")
      end
    end
    recorded = parse_time(package["recorded_at"], "recorded_at")
    expires = parse_time(package["expires_at"], "expires_at")
    fail!("approval package expires_at must be after recorded_at") unless expires > recorded
    current = ReleaseApproval.now_time(now)
    fail!("approval package expired at #{format_time(expires)} (now #{format_time(current)})") unless current <= expires
    if max_age_hours
      age = (current - recorded) / 3600.0
      if age > max_age_hours
        fail!("approval package is stale: age #{format_age(age)}h exceeds #{max_age_hours}h")
      end
      fail!("approval package recorded_at is future-dated") if age < -0.1
    end

    if version && package["version"] != version
      fail!("approval package version #{package['version'].inspect} != #{version.inspect}")
    end
    if tag && package["tag"] != tag
      fail!("approval package tag #{package['tag'].inspect} != #{tag.inspect}")
    end
    unless package["tag"] == "v#{package['version']}"
      fail!("approval package tag #{package['tag'].inspect} != v<version>")
    end
    if source_commit && package["source_git_commit"] != source_commit
      fail!("approval package source commit #{package['source_git_commit'].inspect} != #{source_commit.inspect}")
    end
    fail!("approval package source commit invalid") unless commit?(package["source_git_commit"])
    fail!("approval package source_tree_sha256 invalid") unless digest?(package["source_tree_sha256"])
    unless repository.nil? || package["repository"] == repository
      fail!("approval package repository #{package['repository'].inspect} != #{repository.inspect}")
    end
    fail!("approval package repository invalid") unless package["repository"].is_a?(String) && package["repository"].match?(REPO_PATTERN)
    eligible = package["publication_eligible"]
    unless eligible == true || eligible == false
      fail!("approval package publication_eligible must be boolean")
    end
    reasons = package["eligibility_reasons"]
    unless reasons.is_a?(Array) && reasons.all? { |r| r.is_a?(String) }
      fail!("approval package eligibility_reasons malformed")
    end
    provenance = package["provenance"]
    fail!("approval package provenance block missing") unless provenance.is_a?(Hash)
    run_id = provenance["run_id"]
    run_attempt = provenance["run_attempt"]
    artifact_name = provenance["candidate_artifact_name"]
    unless run_id.to_s.match?(/\A\d+\z/) && run_attempt.to_s.match?(/\A\d+\z/)
      fail!("approval package provenance run_id/run_attempt invalid")
    end
    unless artifact_name.is_a?(String) && artifact_name.match?(/\Arelease-candidate-\d+-\d+\z/)
      fail!("approval package candidate artifact name invalid: #{artifact_name.inspect}")
    end
    expected_artifact = "release-candidate-#{run_id}-#{run_attempt}"
    unless artifact_name == expected_artifact
      fail!("approval package candidate artifact name #{artifact_name.inspect} != #{expected_artifact.inspect}")
    end
    if expected_run_id && !expected_run_id.to_s.empty?
      unless run_id.to_s == expected_run_id.to_s
        fail!("staging run id #{run_id} != approved run id #{expected_run_id}")
      end
    end
    if expected_artifact_name && !expected_artifact_name.to_s.empty?
      unless artifact_name == expected_artifact_name
        fail!("staging artifact name #{artifact_name.inspect} != approved artifact name #{expected_artifact_name.inspect}")
      end
    end
    unless provenance["workflow"] == ".github/workflows/release-candidate.yml" &&
           provenance["event"] == "workflow_dispatch"
      fail!("approval package provenance is not a release-candidate workflow_dispatch run")
    end
    if provenance["candidate_override"] == true
      unless package["candidate_override"] == true &&
             provenance["ref"].is_a?(String) && provenance["ref"].start_with?("refs/heads/")
        fail!("candidate-override provenance/eligibility is inconsistent")
      end
    else
      unless provenance["ref"] == "refs/heads/main" && provenance["head_branch"] == "main"
        fail!("approval package provenance is not a trusted main workflow_dispatch candidate run")
      end
    end
    unless provenance["github_sha"] == package["source_git_commit"]
      fail!("approval package provenance github_sha does not equal source commit")
    end
    source_block = package["source"]
    unless source_block.is_a?(Hash) &&
           source_block["commit"] == package["source_git_commit"] &&
           source_block["source_tree_sha256"] == package["source_tree_sha256"] &&
           source_block["tree_clean"] == true
      fail!("approval package source block does not bind source commit/tree")
    end
    computed_eligible = package["candidate_override"] != true &&
                        provenance["candidate_override"] != true &&
                        provenance["ref"] == "refs/heads/main" &&
                        provenance["head_branch"] == "main" &&
                        provenance["github_sha"] == package["source_git_commit"] &&
                        package["repository"] == ReleaseApproval::REPOSITORY &&
                        reasons.empty?
    if eligible
      unless computed_eligible
        fail!("approval package claims publication eligibility but canonical repository/trusted-main/override checks fail")
      end
    elsif computed_eligible
      fail!("approval package is marked ineligible despite meeting publication eligibility conditions")
    end
    if require_publication_eligible && !eligible
      fail!("approval package is not publication eligible (reasons: #{reasons.join(', ')})")
    end

    channels = package["channels"]
    unless channels.is_a?(Hash) && channels.keys.sort == CHANNELS.sort
      fail!("approval package channels must be exactly #{CHANNELS.inspect}")
    end
    if expected_channel
      fail!("unknown expected channel #{expected_channel.inspect}") unless CHANNELS.include?(expected_channel)
      fail!("requested channel #{expected_channel} is not explicit in approval package") unless channels.key?(expected_channel)
    end
    validate_channel_identity!(channels["github-release"], "github-release", run_id, run_attempt, artifact_name, package)
    validate_channel_identity!(channels["rubygems"], "rubygems", run_id, run_attempt, artifact_name, package)

    if authorization
      action = expected_channel == "rubygems" ? RUBYGEMS_AUTHORIZATION_PREFIX : GITHUB_AUTHORIZATION_PREFIX
      expected_auth = "#{action} #{package['tag']} #{package['source_git_commit']} #{digest}"
      unless authorization.to_s == expected_auth
        fail!("authorization mismatch for channel #{expected_channel || 'github-release'}: expected #{expected_auth.inspect}")
      end
    end

    records = package["required_verifications"]
    unless records.is_a?(Array) && !records.empty?
      fail!("approval package required_verifications missing")
    end
    expected_verifications = expected_required_verifications(package)
    by_name = {}
    records.each do |entry|
      fail!("required verification entry malformed") unless entry.is_a?(Hash)
      name = entry["name"]
      fail!("required verification name malformed") unless name.is_a?(String) && !name.empty?
      fail!("duplicate required verification #{name}") if by_name.key?(name)
      by_name[name] = entry
      fail!("required verification #{name.inspect} status #{entry['status'].inspect} != PASS") unless entry["status"] == "PASS"
      fail!("required verification #{name.inspect} missing evidence digest") unless digest?(entry["evidence_sha256"])
      fail!("required verification #{name.inspect} missing evidence path") unless relative_flat_or_nested?(entry["evidence_path"])
      expected_path = expected_verifications[name]
      fail!("unexpected required verification #{name.inspect}") if expected_path.nil?
      unless entry["evidence_path"] == expected_path
        fail!("required verification #{name.inspect} evidence path #{entry['evidence_path'].inspect} != expected #{expected_path.inspect}")
      end
      evidence_path = File.join(staging, entry["evidence_path"])
      fail!("required verification evidence #{entry['evidence_path']} absent") unless File.file?(evidence_path)
      actual = sha256_file(evidence_path)
      unless actual == entry["evidence_sha256"]
        fail!("required verification evidence #{entry['evidence_path']} digest mismatch (package #{entry['evidence_sha256']} actual #{actual})")
      end
    end
    missing_verifications = expected_verifications.keys - by_name.keys
    unless missing_verifications.empty?
      fail!("approval package missing mandatory verification(s): #{missing_verifications.sort.join(', ')}")
    end
    validate_verification_records!(staging, package)

    vr = package["verification_record"]
    unless vr.is_a?(Hash) && vr["path"] == "verification-record.json" && digest?(vr["sha256"]) && vr["bytes"].is_a?(Integer)
      fail!("approval package verification_record block malformed")
    end
    vr_path = File.join(staging, "verification-record.json")
    fail!("verification-record.json absent") unless File.file?(vr_path)
    unless sha256_file(vr_path) == vr["sha256"] && File.size(vr_path) == vr["bytes"]
      fail!("verification-record.json digest/bytes mismatch")
    end
    vr_doc = parse_json(vr_path, "verification record")
    unless vr_doc["schema"] == VERIFICATION_RECORD_SCHEMA &&
           vr_doc["version"] == package["version"] &&
           vr_doc["tag"] == package["tag"] &&
           vr_doc["source_git_commit"] == package["source_git_commit"] &&
           vr_doc["source_tree_sha256"] == package["source_tree_sha256"]
      fail!("verification-record.json identity does not bind the approval package")
    end

    if require_source_binding
      fail!("--repo is required to bind the approval package to the checkout") if repo.nil? || repo.empty?
      validate_source_binding!(package, repo: repo)
    end

    validate_channel_files!(staging, package, channels["github-release"], channels["rubygems"])
    [package, digest]
  end

  def expected_required_verifications(package)
    ruby = package.dig("source", "ruby")
    fail!("approval package source.ruby block malformed") unless ruby.is_a?(Hash)
    versions = ruby["required_versions"]
    oracle = ruby.dig("oracle", "version")
    unless versions.is_a?(Array) && !versions.empty? &&
           versions.all? { |v| v.is_a?(String) && v.match?(/\A\d+\.\d+\.\d+\z/) } &&
           oracle.is_a?(String) && oracle.match?(/\A\d+\.\d+\.\d+\z/)
      fail!("approval package source.ruby versions/oracle malformed")
    end
    expected = {}
    versions.each { |v| expected["cruby-#{v}"] = "verification/cruby-#{v}.json" }
    expected["oracle-#{oracle}"] = "verification/oracle-#{oracle}.json"
    expected["gem-packaging-controls"] = "verification/gem-packaging-controls.json"
    expected["license-notice-provenance"] = "verification/cruby-#{versions.first}.json"
    native_files = {
      "verification-manifest" => "verification-manifest.json",
      "aggregate" => "aggregate.json",
      "native-report" => "native-report.json",
      "candidate-manifest" => "candidate-manifest.json"
    }
    ReleaseBuild::TARGET_ORDER.each do |label|
      native_files.each do |kind, filename|
        expected["native-#{label}-#{kind}"] = "github/evidence/#{label}/#{filename}"
      end
    end
    expected["m3-readiness"] = "github/evidence/m3-readiness-report.json"
    expected["evidence-inventory"] = "github/evidence/evidence-inventory.json"
    reports = package.dig("channels", "rubygems", "install_reports")
    fail!("approval package rubygems install_reports malformed") unless reports.is_a?(Array) && !reports.empty?
    report_versions = reports.map do |r|
      name = r.is_a?(Hash) ? r["name"].to_s : ""
      m = name.match(/\Ainstall-report-(\d+\.\d+\.\d+)\.json\z/)
      fail!("approval package install report name malformed: #{name.inspect}") unless m
      m[1]
    end
    unless report_versions.sort == versions.sort
      fail!("approval package install reports do not cover pinned CRuby versions #{versions.inspect}")
    end
    report_versions.each do |v|
      expected["rubygem-install-#{v}"] = "rubygems/install-report-#{v}.json"
    end
    expected["release-notes"] = "github/RELEASE_NOTES.md"
    expected
  end

  def validate_verification_records!(staging, package)
    ruby = package.dig("source", "ruby")
    versions = ruby["required_versions"]
    oracle = ruby.dig("oracle", "version")
    expected_files = versions.map { |v| "cruby-#{v}.json" } +
                      ["oracle-#{oracle}.json", "gem-packaging-controls.json"]
    dir = File.join(staging, "verification")
    actual = Dir.glob(File.join(dir, "**", "*"), File::FNM_DOTMATCH)
                 .select { |p| (File.lstat(p).file? rescue false) }
                 .map { |p| p.delete_prefix("#{dir}/") }
    non_plain = Dir.glob(File.join(dir, "**", "*"), File::FNM_DOTMATCH).reject do |p|
      base = File.basename(p)
      next true if base == "." || base == ".."
      stat = File.lstat(p)
      stat.file? || stat.directory?
    rescue Errno::ENOENT
      false
    end
    fail!("verification directory contains non-plain entry") unless non_plain.empty?
    unless actual.sort == expected_files.sort
      fail!("verification directory files #{actual.sort.inspect} != expected #{expected_files.sort.inspect}")
    end
    expected_files.each do |filename|
      doc = parse_json(File.join(dir, filename), "verification record #{filename}")
      fail!("verification record #{filename} schema mismatch") unless doc["schema"] == VERIFICATION_RECORD_SCHEMA
      unless doc["version"] == package["version"] &&
             doc["tag"] == package["tag"] &&
             doc["source_git_commit"] == package["source_git_commit"] &&
             doc["status"] == "PASS"
        fail!("verification record #{filename} identity/status mismatch")
      end
      if filename.start_with?("cruby-")
        expected_kind = "cruby-matrix"
        rv = filename[/\Acruby-(.+)\.json\z/, 1]
        fail!("cruby verification record #{filename} kind mismatch") unless doc["kind"] == expected_kind && doc["ruby_version"] == rv
        fail!("cruby verification record #{filename} check mismatch") unless doc["check"] == "tools/check.rb"
        includes = doc["includes"]
        unless includes.is_a?(Array) &&
               %w[license-notice-provenance release-automation product-tests].all? { |m| includes.include?(m) }
          fail!("cruby verification record #{filename} includes mismatch")
        end
      elsif filename.start_with?("oracle-")
        rv = filename[/\Aoracle-(.+)\.json\z/, 1]
        unless doc["kind"] == "frozen-string-literal-oracle" &&
               doc["ruby_version"] == rv &&
               doc["rubyopt"].to_s.include?("--enable-frozen-string-literal") &&
               doc["check"] == "tools/check.rb"
          fail!("oracle verification record #{filename} malformed")
        end
      elsif doc["kind"] == "gem-packaging-controls"
        check = doc["check"].to_s
        unless %w[gem_packaging_test.rb gem_release_test.rb release_candidate_test.rb].all? { |name| check.include?(name) }
          fail!("gem-packaging-controls verification record #{filename} missing required control suites")
        end
      else
        fail!("verification record #{filename} kind mismatch")
      end
    end
  end

  def format_age(age)
    format("%.2f", age)
  end

  def validate_channel_identity!(channel_doc, name, run_id, run_attempt, artifact_name, package)
    fail!("approval package channel #{name} missing") unless channel_doc.is_a?(Hash)
    unless channel_doc["channel"] == name && channel_doc["intended_action"].is_a?(String) && !channel_doc["intended_action"].empty?
      fail!("approval package channel #{name} identity/action malformed")
    end
    unless channel_doc["staging_run_id"].to_s == run_id.to_s &&
           channel_doc["staging_run_attempt"].to_s == run_attempt.to_s &&
           channel_doc["candidate_artifact_name"] == artifact_name
      fail!("approval package channel #{name} staging run/attempt/artifact identity mismatch")
    end
    input = channel_doc["input_artifact"]
    unless input.is_a?(Hash) && input["id"].to_s.match?(/\A\d+\z/) &&
           input["name"].is_a?(String) && !input["name"].empty? &&
           input["run_id"].to_s == run_id.to_s &&
           input["run_attempt"].to_s == run_attempt.to_s &&
           input["retention_days"].is_a?(Integer) && input["retention_days"].positive?
      fail!("approval package channel #{name} input artifact identity/retention malformed")
    end
    expected_input_name = if name == "github-release"
      "release-candidate-native-#{run_id}-#{run_attempt}"
    else
      "release-candidate-gem-#{run_id}-#{run_attempt}"
    end
    unless input["name"] == expected_input_name
      fail!("approval package channel #{name} input artifact name #{input['name'].inspect} != #{expected_input_name.inspect}")
    end
    unless channel_doc["retention_days"] == input["retention_days"]
      fail!("approval package channel #{name} retention_days disagrees with input artifact")
    end
    unless channel_doc["source_git_commit"] == package["source_git_commit"] &&
           channel_doc["version"] == package["version"] &&
           channel_doc["tag"] == package["tag"]
      fail!("approval package channel #{name} source/version/tag mismatch")
    end
    if name == "github-release" && channel_doc["intended_action"] != "create-draft-release-and-annotated-tag"
      fail!("approval package github-release intended_action invalid")
    end
    if name == "rubygems" && channel_doc["intended_action"] != "publish-exact-gem"
      fail!("approval package rubygems intended_action invalid")
    end
  end

  def validate_channel_files!(staging, package, github, rubygems)
    # GitHub channel: release_assets covers every file promoted to the
    # draft release (archives/notices/notes plus checksum + manifest).
    gh_dir = File.join(staging, "github")
    assets = github["release_assets"]
    unless assets.is_a?(Array) && !assets.empty?
      fail!("github-release channel has no release_assets")
    end
    seen = {}
    assets.each do |asset|
      fail!("github-release asset entry malformed") unless asset.is_a?(Hash)
      rel = asset["path"]
      name = asset["name"]
      unless rel.is_a?(String) && rel.start_with?("github/") &&
             name.is_a?(String) && !name.empty? && name == File.basename(name) &&
             rel == "github/#{name}"
        fail!("github-release asset path/name malformed: #{asset.inspect}")
      end
      fail!("duplicate github-release asset #{name}") if seen.key?(name)
      seen[name] = true
      kind = asset["kind"]
      unless %w[archive notice release-notes checksum manifest].include?(kind)
        fail!("github-release asset #{name} has unsupported kind #{kind.inspect}")
      end
      file = File.join(staging, rel)
      fail!("github-release asset #{rel} absent") unless File.file?(file) && !File.symlink?(file)
      unless File.size(file) == asset["bytes"] && sha256_file(file) == asset["sha256"]
        fail!("github-release asset #{rel} size/digest mismatch")
      end
    end
    expected_archives = expected_native_archives(package["version"])
    archive_names = assets.select { |a| a["kind"] == "archive" }.map { |a| a["name"] }.sort
    unless archive_names == expected_archives
      fail!("github-release archive assets #{archive_names.inspect} != expected #{expected_archives.inspect}")
    end
    release_notes = assets.select { |a| a["kind"] == "release-notes" }
    unless release_notes.size == 1 && release_notes[0]["name"] == "RELEASE_NOTES.md"
      fail!("github-release must have exactly one RELEASE_NOTES.md asset")
    end
    unless assets.any? { |a| a["kind"] == "checksum" && a["name"] == "SHA256SUMS" } &&
           assets.any? { |a| a["kind"] == "manifest" && a["name"] == "release-manifest.json" }
      fail!("github-release assets must include SHA256SUMS and release-manifest.json")
    end
    actual_gh_files = Dir.glob(File.join(gh_dir, "**", "*"), File::FNM_DOTMATCH)
                        .select { |p| (File.lstat(p).file? rescue false) }
                        .map { |p| p.delete_prefix("#{staging}/") }
    expected_gh_files = assets.map { |a| a["path"] } +
                        ["github/evidence/m3-readiness-report.json",
                         "github/evidence/evidence-inventory.json"] +
                        ReleaseBuild::TARGET_ORDER.flat_map do |label|
                          %w[verification-manifest.json aggregate.json native-report.json candidate-manifest.json]
                            .map { |f| "github/evidence/#{label}/#{f}" }
                        end
    unless actual_gh_files.sort == expected_gh_files.sort
      fail!("github staging files #{actual_gh_files.sort.inspect} != expected #{expected_gh_files.sort.inspect}")
    end
    non_plain_gh = Dir.glob(File.join(gh_dir, "**", "*"), File::FNM_DOTMATCH).reject do |p|
      base = File.basename(p)
      next true if base == "." || base == ".."
      stat = File.lstat(p)
      stat.file? || stat.directory?
    rescue Errno::ENOENT
      false
    end
    fail!("github staging contains non-plain entry") unless non_plain_gh.empty?
    manifest_file = File.join(gh_dir, "release-manifest.json")
    manifest = parse_json(manifest_file, "staged release manifest")
    unless manifest["schema"] == "aot_mcp-release-manifest/1" &&
           manifest["kind"] == "release-staging" &&
           manifest["mode"] == "release-draft" &&
           manifest["version"] == package["version"] &&
           manifest["tag"] == package["tag"] &&
           manifest["source_git_commit"] == package["source_git_commit"] &&
           manifest["source_tree_sha256"] == package["source_tree_sha256"]
      fail!("staged release-manifest.json differs from approval package identity")
    end
    manifest_asset = assets.find { |a| a["name"] == "release-manifest.json" }
    manifest_doc_asset = github["manifest"]
    unless manifest_doc_asset.is_a?(Hash) &&
           manifest_doc_asset["path"] == "github/release-manifest.json" &&
           manifest_doc_asset["sha256"] == manifest_asset["sha256"] &&
           manifest_doc_asset["bytes"] == manifest_asset["bytes"]
      fail!("github-release manifest block mismatch")
    end

    # RubyGems channel: exact gem bytes + staging manifest/checksum and
    # install reports remain staged for verification; only the gem is
    # ever pushed.
    gem_dir = File.join(staging, "rubygems")
    gem_doc = rubygems["gem"]
    fail!("rubygems channel gem block malformed") unless gem_doc.is_a?(Hash)
    expected_gem_name = "aot_mcp-#{package['version']}.gem"
    unless gem_doc["name"] == expected_gem_name &&
           gem_doc["path"] == "rubygems/#{expected_gem_name}" &&
           digest?(gem_doc["sha256"]) && gem_doc["bytes"].is_a?(Integer)
      fail!("rubygems gem block identity malformed")
    end
    gem_file = File.join(staging, gem_doc["path"])
    fail!("staged gem #{gem_doc['path']} absent") unless File.file?(gem_file) && !File.symlink?(gem_file)
    unless File.size(gem_file) == gem_doc["bytes"] && sha256_file(gem_file) == gem_doc["sha256"]
      fail!("staged gem size/digest mismatch")
    end
    manifest_gem_file = File.join(gem_dir, "gem-release-manifest.json")
    gem_manifest = parse_json(manifest_gem_file, "gem release manifest")
    unless gem_manifest["schema"] == "aot_mcp-gem-release-manifest/1" &&
           gem_manifest["kind"] == "gem-release-staging" &&
           gem_manifest["channel"] == "rubygems" &&
           gem_manifest["version"] == package["version"] &&
           gem_manifest["tag"] == package["tag"] &&
           gem_manifest["source_git_commit"] == package["source_git_commit"] &&
           gem_manifest["source_tree_sha256"] == package["source_tree_sha256"] &&
           gem_manifest.dig("gem", "filename") == expected_gem_name &&
           gem_manifest.dig("gem", "sha256") == gem_doc["sha256"] &&
           gem_manifest.dig("gem", "bytes") == gem_doc["bytes"]
      fail!("staged gem-release-manifest.json differs from approval package gem identity")
    end
    manifest_block = rubygems["manifest"]
    unless manifest_block.is_a?(Hash) && manifest_block["path"] == "rubygems/gem-release-manifest.json" &&
           manifest_block["sha256"] == sha256_file(manifest_gem_file) &&
           manifest_block["bytes"] == File.size(manifest_gem_file)
      fail!("rubygems manifest block mismatch")
    end
    checksums_block = rubygems["checksums"]
    checksum_path = File.join(gem_dir, "SHA256SUMS")
    unless checksums_block.is_a?(Hash) && checksums_block["path"] == "rubygems/SHA256SUMS" &&
           File.file?(checksum_path) &&
           checksums_block["sha256"] == sha256_file(checksum_path) &&
           checksums_block["bytes"] == File.size(checksum_path)
      fail!("rubygems checksums block mismatch")
    end
    reports = rubygems["install_reports"]
    unless reports.is_a?(Array) && !reports.empty?
      fail!("rubygems install_reports missing")
    end
    reports.each do |report|
      fail!("rubygems install report entry malformed") unless report.is_a?(Hash)
      path = report["path"]
      unless path.is_a?(String) && path.start_with?("rubygems/") &&
             report["name"] == File.basename(path) && report["name"].match?(/\Ainstall-report-\d+\.\d+\.\d+\.json\z/)
        fail!("rubygems install report path/name malformed: #{report.inspect}")
      end
      file = File.join(staging, path)
      fail!("rubygems install report #{path} absent") unless File.file?(file) && !File.symlink?(file)
      unless File.size(file) == report["bytes"] && sha256_file(file) == report["sha256"]
        fail!("rubygems install report #{path} size/digest mismatch")
      end
    end
    actual_gem_files = Dir.glob(File.join(gem_dir, "**", "*"), File::FNM_DOTMATCH)
                           .select { |p| (File.lstat(p).file? rescue false) }
                           .map { |p| p.delete_prefix("#{staging}/") }.sort
    gem_manifest_candidate = gem_manifest.dig("candidate_manifest", "name")
    unless gem_manifest_candidate.is_a?(String) && !gem_manifest_candidate.empty? && !gem_manifest_candidate.include?("/")
      fail!("rubygems gem release manifest candidate_manifest name malformed")
    end
    expected_gem_files = (["rubygems/SHA256SUMS", "rubygems/gem-release-manifest.json",
                           "rubygems/#{gem_manifest_candidate}", "rubygems/#{expected_gem_name}"] +
                          reports.map { |r| r["path"] }).sort
    unless actual_gem_files == expected_gem_files
      fail!("rubygems staging files #{actual_gem_files.inspect} != expected #{expected_gem_files.inspect}")
    end
    non_plain_gem = Dir.glob(File.join(gem_dir, "**", "*"), File::FNM_DOTMATCH).reject do |p|
      base = File.basename(p)
      next true if base == "." || base == ".."
      stat = File.lstat(p)
      stat.file? || stat.directory?
    rescue Errno::ENOENT
      false
    end
    fail!("rubygems staging contains non-plain entry") unless non_plain_gem.empty?
    checksum = File.readlines(checksum_path, chomp: true).reject(&:empty?)
    unless checksum.any? { |line| line == "#{gem_doc['sha256']}  #{expected_gem_name}" }
      fail!("rubygems SHA256SUMS does not authenticate exact staged gem bytes")
    end
    nil
  end
end
