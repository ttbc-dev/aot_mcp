#!/usr/bin/env ruby
# frozen_string_literal: true

# Fail-closed RubyGems staging and publication gate (issue #104).
#
#   ruby tools/gem_release.rb stage --repo DIR --gem PATH --manifest PATH \
#     --version V --tag vV --source-commit SHA \
#     --install-report REPORT.json [--install-report REPORT.json ...] \
#     --out STAGING_DIR
#   ruby tools/gem_release.rb publish --staging DIR --repo DIR \
#     --version V --tag vV --source-commit SHA \
#     --authorization "authorize-rubygems vV SHA" \
#     [--gem-bin PATH] [--execute]
#
# `stage` binds the exact built .gem, its candidate manifest and isolated
# install/wire verification reports (one per pinned supported CRuby
# patch from docs/pins/toolchain.json) to
# the exact reviewed source commit/version/tag/tree, writes a flat
# staging directory with SHA256SUMS and a release manifest, and removes
# stale staging before any validation. `publish` revalidates everything
# before calling `gem push` for the exact staged gem bytes only, requires
# exact explicit authorization text and an existing matching tag, never
# rebuilds/substitutes the gem, and never accepts a tag/push trigger.
# Without --execute it prints a dry-run plan and performs no network call.
# A RubyGems version is non-overwritable: this tool never yanks, retags
# or republishes.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "time"
require_relative "gem_package"
require_relative "release_build"
require_relative "m3_readiness_gate"
require_relative "release_promote"

module GemRelease
  SCHEMA = "aot_mcp-gem-release-manifest/1"
  RELEASE_MANIFEST_NAME = "gem-release-manifest.json"
  CHECKSUMS_NAME = "SHA256SUMS"
  PUBLISH_HOST = "https://rubygems.org"
  REQUIRED_CHECKS = %w[
    supported_cruby_series gem_package_verify isolated_install
    require_installed_gem installed_metadata unrelated_ruby_mcp_coexistence
    minimal_stdio_server wire_contract_oracle real_sdk_client uninstall
    require_fails_after_uninstall reinstall bundler_local_index
    bundler_install bundler_require
  ].freeze
  SHA256_PATTERN = /\A[0-9a-f]{64}\z/

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  def sha256_file(path)
    GemPackage.sha256_file(path)
  end

  def expected_authorization(tag, source_commit)
    "authorize-rubygems #{tag} #{source_commit}"
  end

  def parse_json(path, label)
    fail!("#{label} #{path} absent") unless path && File.file?(path)
    doc = JSON.parse(File.read(path))
    fail!("#{label} #{path} is not a JSON object") unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    fail!("#{label} #{path} is not valid JSON: #{e.message.lines.first&.strip}")
  end

  def read_json(repo, rel)
    path = File.join(repo, rel)
    JSON.parse(File.read(path))
  rescue JSON::ParserError, SystemCallError => e
    fail!("cannot read #{rel}: #{e.message}")
  end

  def required_ruby_versions(repo)
    pins = read_json(repo, "docs/pins/toolchain.json")
    entries = pins.dig("cruby", "supported_series")
    fail!("cannot determine pinned supported Ruby versions from docs/pins/toolchain.json") unless entries.is_a?(Array) && !entries.empty?
    pairs = entries.map do |entry|
      fail!("malformed cruby.supported_series entry in docs/pins/toolchain.json") unless entry.is_a?(Hash)
      series = entry["series"].to_s
      patch = entry["latest_patch"].to_s
      unless series.match?(/\A\d+\.\d+\z/) && patch.match?(/\A\d+\.\d+\.\d+\z/) && patch.start_with?("#{series}.")
        fail!("malformed cruby supported series/patch pin #{series.inspect}/#{patch.inspect}")
      end
      [series, patch]
    end
    fail!("duplicate Ruby series in docs/pins/toolchain.json") unless pairs.map(&:first).uniq.size == pairs.size
    fail!("duplicate Ruby patch in docs/pins/toolchain.json") unless pairs.map(&:last).uniq.size == pairs.size
    pairs.map(&:last).sort_by { |v| v.split(".").map(&:to_i) }
  end

  def expected_filename(version)
    "aot_mcp-#{version}.gem"
  end

  def verify_install_report(path, required_version:, gem_sha256:, gem_filename:, gem_bytes:, required_ruby_versions:)
    doc = parse_json(path, "install report")
    fail!("install report #{path} schema #{doc['schema'].inspect} != #{GemInstallTest::SCHEMA rescue 'aot_mcp-gem-install-report/1'}") unless doc["schema"] == "aot_mcp-gem-install-report/1"
    fail!("install report #{path} kind #{doc['kind'].inspect} != \"verification\"") unless doc["kind"] == "verification"
    fail!("install report #{path} verdict #{doc['verdict'].inspect} != \"PASS\"") unless doc["verdict"] == "PASS"
    details = doc["details"]
    fail!("install report #{path} details missing") unless details.is_a?(Hash)
    gem = details["gem"]
    fail!("install report #{path} gem identity missing") unless gem.is_a?(Hash)
    fail!("install report #{path} version #{gem['version'].inspect} != #{required_version}") unless gem["version"] == required_version
    fail!("install report #{path} gem sha256 #{gem['sha256'].inspect} != #{gem_sha256}") unless gem["sha256"] == gem_sha256
    fail!("install report #{path} gem filename #{gem['filename'].inspect} != #{gem_filename}") unless gem["filename"] == gem_filename
    unless gem["bytes"].is_a?(Integer) && gem["bytes"] == gem_bytes
      fail!("install report #{path} gem bytes #{gem['bytes'].inspect} != #{gem_bytes}")
    end
    ruby = details["ruby"]
    fail!("install report #{path} ruby block missing") unless ruby.is_a?(Hash) && ruby["version"].is_a?(String)
    ruby_version = ruby["version"]
    version_match = ruby_version.match(/\A(\d+\.\d+)\.\d+\z/)
    series = version_match && version_match[1]
    unless series && required_ruby_versions.include?(ruby_version)
      fail!("install report #{path} ruby #{ruby_version.inspect} is not a pinned supported patch #{required_ruby_versions.inspect}")
    end
    checks = doc["checks"]
    fail!("install report #{path} checks missing") unless checks.is_a?(Hash)
    REQUIRED_CHECKS.each do |name|
      fail!("install report #{path} required check #{name} is #{checks[name].inspect} (expected PASS)") unless checks[name] == "PASS"
    end
    { "ruby_version" => ruby_version, "series" => series, "report" => doc }
  end

  def safe_staging_path!(path, repo)
    ReleasePromote.safe_staging_path!(File.expand_path(path), File.expand_path(repo))
  end

  def clear_stale!(staging)
    return unless File.exist?(staging) || File.symlink?(staging)
    FileUtils.rm_rf(staging)
  end

  def write_atomic(path, content)
    FileUtils.mkdir_p(File.dirname(File.expand_path(path)))
    tmp = "#{path}.tmp.#{Process.pid}"
    File.write(tmp, content)
    File.rename(tmp, path)
  ensure
    FileUtils.rm_f(tmp) if defined?(tmp) && tmp && File.exist?(tmp)
  end

  def stage(opts)
    repo = File.expand_path(opts.fetch(:repo))
    staging = safe_staging_path!(opts.fetch(:staging), repo)
    clear_stale!(staging)
    version = opts.fetch(:version)
    tag = opts.fetch(:tag)
    source_commit = opts.fetch(:source_commit)
    gem_path = File.expand_path(opts.fetch(:gem))
    manifest_path = File.expand_path(opts.fetch(:manifest))
    report_paths = Array(opts.fetch(:install_reports)).map { |p| File.expand_path(p) }
    fail!("--install-report is required at least once") if report_paths.empty?
    fail!("gem #{gem_path} absent") unless File.file?(gem_path)
    fail!("gem manifest #{manifest_path} absent") unless File.file?(manifest_path)

    inputs = ReleaseBuild.validate_common_inputs(
      repo: repo, version: version, tag: tag, source_commit: source_commit
    )
    GemPackage.clean_checkout_commit!(repo, source_commit)
    expected_name = expected_filename(version)
    fail!("gem filename #{File.basename(gem_path)} != #{expected_name}") unless File.basename(gem_path) == expected_name

    manifest = GemPackage.validate_manifest!(
      manifest_path, repo: repo, expected_version: version,
      expected_source_commit: source_commit
    )
    info = GemPackage.verify_gem(gem_path, repo: repo, expected_version: version)
    gem_sha = info.dig("artifact", "sha256")
    unless manifest["artifact"] == info["artifact"] &&
           manifest.dig("artifact", "sha256") == gem_sha &&
           manifest.dig("artifact", "filename") == expected_name &&
           manifest["files"] == info["files"] &&
           manifest["gemspec"] == info["gemspec"] &&
           manifest["public_surface"] == info["public_surface"]
      fail!("gem manifest does not match the actual built gem contents/metadata")
    end
    unless manifest.dig("source", "git_commit") == source_commit &&
           manifest.dig("source", "source_tree_sha256") == M3Readiness.source_tree_digest(repo) &&
           manifest["pins"] == inputs["pins"]
      fail!("gem manifest source/pins binding does not match the reviewed checkout")
    end

    required_versions = required_ruby_versions(repo)
    reports_by_version = {}
    reports_by_series = {}
    report_entries = []
    report_paths.each do |path|
      verified = verify_install_report(
        path, required_version: version, gem_sha256: gem_sha,
        gem_filename: expected_name, gem_bytes: info.dig("artifact", "bytes"),
        required_ruby_versions: required_versions
      )
      ruby_version = verified["ruby_version"]
      series = verified["series"]
      if reports_by_version.key?(ruby_version)
        fail!("duplicate install report for pinned Ruby patch #{ruby_version}")
      end
      if reports_by_series.key?(series)
        fail!("duplicate install report for Ruby series #{series}")
      end
      reports_by_version[ruby_version] = verified
      reports_by_series[series] = verified
      staged_name = "install-report-#{ruby_version}.json"
      unless staged_name.match?(/\Ainstall-report-\d+\.\d+\.\d+\.json\z/)
        fail!("install report #{path} produced an unsafe staged asset name")
      end
      report_entries << {
        "path" => path,
        "name" => staged_name,
        "ruby_version" => ruby_version,
        "series" => series,
        "sha256" => sha256_file(path),
        "bytes" => File.size(path)
      }
    end
    missing_versions = required_versions - reports_by_version.keys
    unless missing_versions.empty?
      fail!("missing install verification report(s) for pinned Ruby version(s): #{missing_versions.join(', ')}")
    end

    staging_parent = File.dirname(staging)
    FileUtils.mkdir_p(staging_parent)
    tmp = "#{staging}.tmp.#{Process.pid}"
    FileUtils.rm_rf(tmp)
    FileUtils.mkdir_p(tmp)
    done = false
    begin
      staged_gem = File.join(tmp, expected_name)
      FileUtils.cp(gem_path, staged_gem)
      File.chmod(0o644, staged_gem)
      unless sha256_file(staged_gem) == gem_sha && File.size(staged_gem) == info.dig("artifact", "bytes")
        fail!("staged gem copy does not match verified gem bytes")
      end
      staged_manifest_name = "gem-candidate-manifest.json"
      staged_manifest = File.join(tmp, staged_manifest_name)
      FileUtils.cp(manifest_path, staged_manifest)
      File.chmod(0o644, staged_manifest)
      manifest_sha = sha256_file(staged_manifest)
      unless manifest_sha == sha256_file(manifest_path)
        fail!("staged gem manifest copy digest mismatch")
      end

      staged_reports = report_entries.map do |entry|
        staged = File.join(tmp, entry["name"])
        FileUtils.cp(entry["path"], staged)
        File.chmod(0o644, staged)
        unless sha256_file(staged) == entry["sha256"] && File.size(staged) == entry["bytes"]
          fail!("staged install report #{entry['name']} digest/bytes mismatch")
        end
        entry.merge("path" => staged)
      end.sort_by { |e| e["name"] }
      unless staged_reports.map { |e| e["name"] }.uniq.size == staged_reports.size
        fail!("install report asset names are not unique")
      end

      assets = [
        { "name" => expected_name, "kind" => "rubygem",
          "sha256" => gem_sha, "bytes" => info.dig("artifact", "bytes") },
        { "name" => staged_manifest_name, "kind" => "gem-candidate-manifest",
          "sha256" => manifest_sha, "bytes" => File.size(staged_manifest) }
      ] + staged_reports.map do |e|
        { "name" => e["name"], "kind" => "install-report",
          "sha256" => e["sha256"], "bytes" => e["bytes"], "ruby_version" => e["ruby_version"], "series" => e["series"] }
      end
      assets = assets.sort_by { |a| a["name"] }

      manifest_doc = {
        "schema" => SCHEMA,
        "kind" => "gem-release-staging",
        "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "channel" => "rubygems",
        "publish_host" => PUBLISH_HOST,
        "version" => version,
        "tag" => tag,
        "source_git_commit" => source_commit,
        "source_tree_sha256" => M3Readiness.source_tree_digest(repo),
        "pins" => inputs["pins"],
        "gem" => {
          "name" => "aot_mcp",
          "version" => version,
          "filename" => expected_name,
          "sha256" => gem_sha,
          "bytes" => info.dig("artifact", "bytes")
        },
        "candidate_manifest" => {
          "name" => staged_manifest_name,
          "sha256" => manifest_sha,
          "bytes" => File.size(staged_manifest)
        },
        "install_reports" => staged_reports.map do |e|
          { "name" => e["name"], "ruby_version" => e["ruby_version"],
            "series" => e["series"], "sha256" => e["sha256"], "bytes" => e["bytes"] }
        end,
        "required_ruby_versions" => required_versions,
        "verified_ruby_versions" => staged_reports.map { |e| e["ruby_version"] }.uniq.sort,
        "required_checks" => REQUIRED_CHECKS,
        "assets" => assets
      }
      manifest_doc_path = File.join(tmp, RELEASE_MANIFEST_NAME)
      File.write(manifest_doc_path, JSON.pretty_generate(manifest_doc) + "\n")
      File.chmod(0o644, manifest_doc_path)
      checksum_entries = assets.map { |a| [a["name"], a["sha256"]] }
      checksum_entries << [RELEASE_MANIFEST_NAME, sha256_file(manifest_doc_path)]
      File.write(File.join(tmp, CHECKSUMS_NAME),
                 checksum_entries.sort_by { |name, _| name }.map { |name, sha| "#{sha}  #{name}\n" }.join)
      File.chmod(0o644, File.join(tmp, CHECKSUMS_NAME))

      verify_staging_dir!(tmp, repo: repo, version: version, tag: tag,
                          source_commit: source_commit, require_current_checks: false)
      fail!("staging path #{staging} unexpectedly exists") if File.exist?(staging)
      File.rename(tmp, staging)
      done = true
      { "staging" => staging, "manifest" => manifest_doc }
    ensure
      FileUtils.rm_rf(tmp) unless done
      clear_stale!(staging) unless done
    end
  end

  def verify_staging_dir!(staging, repo:, version:, tag:, source_commit:, require_current_checks: false)
    staging = File.expand_path(staging)
    repo = File.expand_path(repo)
    fail!("gem staging directory #{staging} absent") unless File.directory?(staging)
    doc = parse_json(File.join(staging, RELEASE_MANIFEST_NAME), "gem release manifest")
    fail!("gem release manifest schema #{doc['schema'].inspect} != #{SCHEMA}") unless doc["schema"] == SCHEMA
    fail!("gem release manifest kind #{doc['kind'].inspect} != \"gem-release-staging\"") unless doc["kind"] == "gem-release-staging"
    fail!("gem release manifest channel #{doc['channel'].inspect} != \"rubygems\"") unless doc["channel"] == "rubygems"
    fail!("gem release manifest publish_host #{doc['publish_host'].inspect} != #{PUBLISH_HOST.inspect}") unless doc["publish_host"] == PUBLISH_HOST
    unless doc["version"] == version && doc["tag"] == tag && doc["source_git_commit"] == source_commit
      fail!("gem release manifest version/tag/commit mismatch with requested release")
    end
    inputs = ReleaseBuild.validate_common_inputs(
      repo: repo, version: version, tag: tag, source_commit: source_commit,
      require_tag: require_current_checks
    )
    unless doc["pins"] == inputs["pins"]
      fail!("gem release manifest pins != docs/pins/toolchain.json")
    end
    tree = M3Readiness.source_tree_digest(repo)
    unless doc["source_tree_sha256"] == tree
      fail!("gem release manifest source tree differs from checkout source tree")
    end
    required_versions = required_ruby_versions(repo)
    unless doc["required_ruby_versions"] == required_versions
      fail!("gem release manifest required_ruby_versions != #{required_versions.inspect}")
    end
    known_top = doc["verified_ruby_versions"]
    unless known_top.is_a?(Array) && known_top.all? { |v| required_versions.include?(v) } && known_top == known_top.uniq.sort
      fail!("gem release manifest verified_ruby_versions malformed")
    end
    fail!("gem release manifest required_checks mismatch") unless doc["required_checks"] == REQUIRED_CHECKS

    gem = doc["gem"]
    fail!("gem release manifest gem block malformed") unless gem.is_a?(Hash)
    expected_name = expected_filename(version)
    unless gem["name"] == "aot_mcp" && gem["version"] == version && gem["filename"] == expected_name &&
           gem["sha256"].to_s.match?(SHA256_PATTERN) && gem["bytes"].is_a?(Integer)
      fail!("gem release manifest gem identity malformed")
    end
    gem_path = File.join(staging, expected_name)
    fail!("staged gem #{expected_name} absent") unless File.file?(gem_path)
    unless sha256_file(gem_path) == gem["sha256"] && File.size(gem_path) == gem["bytes"]
      fail!("staged gem digest/bytes mismatch")
    end
    info = GemPackage.verify_gem(gem_path, repo: repo, expected_version: version,
                                 expected_sha256: gem["sha256"])
    unless info["files"].is_a?(Array) && info.dig("artifact", "filename") == expected_name
      fail!("staged gem public surface verification failed")
    end

    candidate = doc["candidate_manifest"]
    fail!("gem release manifest candidate_manifest block malformed") unless candidate.is_a?(Hash)
    candidate_name = candidate["name"]
    unless candidate_name.is_a?(String) && !candidate_name.empty? && !candidate_name.include?("/")
      fail!("candidate manifest asset name malformed")
    end
    candidate_path = File.join(staging, candidate_name)
    fail!("staged candidate manifest absent") unless File.file?(candidate_path)
    unless sha256_file(candidate_path) == candidate["sha256"] && File.size(candidate_path) == candidate["bytes"]
      fail!("staged candidate manifest digest/bytes mismatch")
    end
    candidate_doc = GemPackage.validate_manifest!(
      candidate_path, repo: repo, expected_version: version,
      expected_source_commit: source_commit, expected_sha256: gem["sha256"]
    )
    unless candidate_doc["artifact"] == info["artifact"] &&
           candidate_doc["files"] == info["files"] &&
           candidate_doc["gemspec"] == info["gemspec"] &&
           candidate_doc["public_surface"] == info["public_surface"]
      fail!("staged candidate manifest differs from actual staged gem")
    end

    reports = doc["install_reports"]
    fail!("gem release manifest install_reports malformed") unless reports.is_a?(Array) && !reports.empty?
    seen_versions = []
    seen_series = []
    reports.each do |entry|
      fail!("install report entry malformed") unless entry.is_a?(Hash) &&
                                                     entry["name"].is_a?(String) && !entry["name"].include?("/") &&
                                                     entry["sha256"].to_s.match?(SHA256_PATTERN) &&
                                                     entry["bytes"].is_a?(Integer)
      path = File.join(staging, entry["name"])
      fail!("staged install report #{entry['name']} absent") unless File.file?(path)
      unless sha256_file(path) == entry["sha256"] && File.size(path) == entry["bytes"]
        fail!("staged install report #{entry['name']} digest/bytes mismatch")
      end
      verified = verify_install_report(
        path, required_version: version, gem_sha256: gem["sha256"],
        gem_filename: expected_name, gem_bytes: gem["bytes"],
        required_ruby_versions: required_versions
      )
      unless verified["ruby_version"] == entry["ruby_version"] && verified["series"] == entry["series"]
        fail!("staged install report #{entry['name']} version/series identity mismatch")
      end
      fail!("duplicate install report patch #{entry['ruby_version']}") if seen_versions.include?(entry["ruby_version"])
      fail!("duplicate install report series #{entry['series']}") if seen_series.include?(entry["series"])
      seen_versions << entry["ruby_version"]
      seen_series << entry["series"]
    end
    missing = required_versions - seen_versions
    fail!("gem staging missing install verification for pinned Ruby version(s): #{missing.join(', ')}") unless missing.empty?
    unless known_top == seen_versions.sort
      fail!("gem release manifest verified_ruby_versions does not match staged install reports")
    end

    assets = doc["assets"]
    fail!("gem release manifest assets malformed") unless assets.is_a?(Array)
    asset_names = assets.map { |a| a.is_a?(Hash) ? a["name"] : nil }
    fail!("gem release manifest assets have duplicate/malformed names") unless
      asset_names.all? { |n| n.is_a?(String) && !n.empty? && !n.include?("/") } &&
      asset_names.uniq.size == asset_names.size
    expected_assets = [
      { "name" => expected_name, "kind" => "rubygem",
        "sha256" => gem["sha256"], "bytes" => gem["bytes"] },
      { "name" => candidate_name, "kind" => "gem-candidate-manifest",
        "sha256" => candidate["sha256"], "bytes" => candidate["bytes"] }
    ] + reports.map do |r|
      { "name" => r["name"], "kind" => "install-report",
        "sha256" => r["sha256"], "bytes" => r["bytes"],
        "ruby_version" => r["ruby_version"], "series" => r["series"] }
    end
    expected_asset_names = expected_assets.map { |a| a["name"] }.sort
    fail!("gem release manifest asset set mismatch") unless asset_names.sort == expected_asset_names
    unless assets.sort_by { |a| a["name"].to_s } == expected_assets.sort_by { |a| a["name"] }
      fail!("gem release manifest assets metadata mismatch (kind/sha256/bytes/series against staged verified artifacts)")
    end

    checksums_path = File.join(staging, CHECKSUMS_NAME)
    fail!("staged SHA256SUMS absent") unless File.file?(checksums_path)
    listed = {}
    File.readlines(checksums_path, chomp: true).each do |line|
      next if line.empty?
      match = line.match(/\A([0-9a-f]{64})  (.+)\z/)
      fail!("malformed SHA256SUMS line #{line.inspect}") unless match
      name = match[2]
      unless name == File.basename(name) && !name.empty? && !name.include?("\\")
        fail!("invalid SHA256SUMS entry name #{name.inspect}")
      end
      fail!("duplicate SHA256SUMS entry #{name}") if listed.key?(name)
      path = File.join(staging, name)
      fail!("SHA256SUMS entry #{name} absent") unless File.file?(path)
      actual = sha256_file(path)
      fail!("SHA256SUMS mismatch for #{name}") unless actual == match[1]
      listed[name] = actual
    end
    expected_checksum_names = (asset_names + [RELEASE_MANIFEST_NAME]).sort
    unless listed.keys.sort == expected_checksum_names
      fail!("SHA256SUMS entries do not match staged assets")
    end
    actual_files = []
    Dir.glob(File.join(staging, "**", "*"), File::FNM_DOTMATCH).each do |entry|
      base = File.basename(entry)
      next if base == "." || base == ".."
      stat = File.lstat(entry)
      rel = entry.delete_prefix("#{staging}/")
      fail!("non-plain entry in gem staging: #{rel}") unless stat.file?
      actual_files << rel
    end
    actual_files.sort!
    expected_files = (expected_checksum_names + [CHECKSUMS_NAME]).sort
    unless actual_files == expected_files
      fail!("unexpected/missing staged gem file(s): expected #{expected_files.inspect}, found #{actual_files.inspect}")
    end
    { "staging" => staging, "manifest" => doc, "gem_path" => gem_path }
  end

  def redact(text)
    out = text.to_s.dup
    ENV.each do |key, value|
      next unless key.match?(/KEY|TOKEN|PASSWORD|SECRET|CREDENTIAL/i)
      next if value.nil? || value.empty?
      out = out.gsub(value, "[REDACTED]")
    end
    out
  end

  def push_gem(gem_path, gem_bin:)
    gem_script = gem_bin || File.join(File.dirname(RbConfig.ruby), "gem")
    fail!("RubyGems gem executable absent: #{gem_script}") unless File.file?(gem_script)
    argv = [RbConfig.ruby, gem_script, "push", "--host", PUBLISH_HOST, gem_path]
    Dir.mktmpdir("gem-push") do |dir|
      out_path = File.join(dir, "out")
      err_path = File.join(dir, "err")
      pid = Process.spawn(*argv, out: out_path, err: err_path, pgroup: true)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      status = nil
      running = true
      timed_out = false
      begin
        loop do
          done = Process.waitpid2(pid, Process::WNOHANG)
          if done
            status = done[1]
            running = false
            break
          end
          if Process.clock_gettime(Process::CLOCK_MONOTONIC) - started >= 120
            timed_out = true
            begin
              Process.kill("KILL", -pid)
            rescue Errno::ESRCH, Errno::EPERM
              nil
            end
            status = Process.waitpid2(pid)[1]
            running = false
            break
          end
          sleep 0.05
        end
      ensure
        if running
          begin
            Process.kill("KILL", -pid)
          rescue Errno::ESRCH, Errno::EPERM
            nil
          end
          begin
            Process.waitpid2(pid)
          rescue Errno::ECHILD
            nil
          end
        end
      end
      out = File.file?(out_path) ? File.read(out_path) : ""
      err = File.file?(err_path) ? File.read(err_path) : ""
      if timed_out || !status.success?
        fail!("gem push failed (timeout=#{timed_out} exit=#{status.exitstatus}): #{redact((err + out).lines.first(4).join(' ').strip)}")
      end
      [redact(out), redact(err)]
    end
  end

  def publish(opts)
    repo = File.expand_path(opts.fetch(:repo))
    version = opts.fetch(:version)
    tag = opts.fetch(:tag)
    source_commit = opts.fetch(:source_commit)
    authorization = opts.fetch(:authorization).to_s
    required_auth = expected_authorization(tag, source_commit)
    unless authorization == required_auth
      fail!("authorization does not match exact approved tag/commit (expected #{required_auth.inspect})")
    end
    validated = verify_staging_dir!(
      opts.fetch(:staging), repo: repo, version: version, tag: tag,
      source_commit: source_commit, require_current_checks: true
    )
    gem_path = validated["gem_path"]
    gem_doc = validated["manifest"]["gem"]
    before_sha = sha256_file(gem_path)
    unless before_sha == gem_doc["sha256"]
      fail!("staged gem digest changed before publication")
    end
    unless opts[:execute]
      puts "gem-publish: PASS (dry-run; validated staged gem #{gem_doc['filename']} " \
           "sha256=#{gem_doc['sha256']} bytes=#{gem_doc['bytes']} for #{tag} @ #{source_commit[0, 12]}; no upload performed)"
      return 0
    end
    credential_file = File.join(Dir.home, ".gem", "credentials")
    unless ENV["GEM_HOST_API_KEY"].to_s != "" || ENV["RUBYGEMS_API_KEY"].to_s != "" || File.file?(credential_file)
      fail!("RubyGems credentials not configured; use Trusted Publishing OIDC (configure-rubygems-credentials) with a protected environment")
    end
    out, _err = push_gem(gem_path, gem_bin: opts[:gem_bin])
    after_sha = sha256_file(gem_path)
    unless after_sha == before_sha
      fail!("staged gem digest changed during publication")
    end
    puts redact("gem-publish: PASS (pushed exact staged #{gem_doc['filename']} sha256=#{gem_doc['sha256']} " \
                "bytes=#{gem_doc['bytes']} to #{PUBLISH_HOST} for tag #{tag})")
    0
  end

  def parse_cli(argv)
    command = argv.shift
    opts = { repo: File.expand_path("..", __dir__), gem_bin: nil, execute: false, install_reports: [] }
    value_flags = {
      "--repo" => :repo, "--gem" => :gem, "--manifest" => :manifest,
      "--version" => :version, "--tag" => :tag,
      "--source-commit" => :source_commit, "--install-report" => :install_report,
      "--out" => :out, "--staging" => :staging,
      "--authorization" => :authorization, "--gem-bin" => :gem_bin
    }
    i = 0
    while i < argv.length
      arg = argv[i]
      if arg == "--execute"
        opts[:execute] = true
        i += 1
      elsif value_flags.key?(arg)
        value = argv[i + 1]
        raise ArgumentError, "#{arg} requires a value" if value.nil? || value.empty? || value.start_with?("--")
        if arg == "--install-report"
          opts[:install_reports] << value
        else
          opts[value_flags[arg]] = value
        end
        i += 2
      else
        raise ArgumentError, "unknown argument #{arg}"
      end
    end
    [command, opts]
  end

  def run_cli(argv)
    command, opts = parse_cli(argv.dup)
    case command
    when "stage"
      %i[gem manifest version tag source_commit out].each do |key|
        raise ArgumentError, "--#{key.to_s.tr('_', '-')} is required" if opts[key].nil?
      end
      result = stage(
        repo: opts[:repo], gem: opts[:gem], manifest: opts[:manifest],
        version: opts[:version], tag: opts[:tag], source_commit: opts[:source_commit],
        install_reports: opts[:install_reports], staging: opts[:out]
      )
      doc = result["manifest"]
      puts "gem-stage: PASS (#{result['staging']}; gem=#{doc.dig('gem', 'filename')} " \
           "sha256=#{doc.dig('gem', 'sha256')} ruby=#{doc['required_ruby_versions'].join(',')})"
      0
    when "publish"
      %i[staging version tag source_commit authorization].each do |key|
        raise ArgumentError, "--#{key.to_s.tr('_', '-')} is required" if opts[key].nil?
      end
      publish(opts)
    else
      raise ArgumentError, "usage: gem_release.rb stage|publish ..."
    end
  rescue ArgumentError => e
    warn "gem-release: FAIL - #{e.message}"
    2
  rescue Error, GemPackage::Error, ReleaseBuild::Error, ReleasePromote::Error,
         M3Readiness::Error, DistCandidate::Error => e
    warn "gem-release: FAIL - #{e.message}"
    1
  end
end

if __FILE__ == $PROGRAM_NAME
  exit GemRelease.run_cli(ARGV.dup)
end
