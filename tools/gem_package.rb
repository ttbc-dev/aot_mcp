#!/usr/bin/env ruby
# frozen_string_literal: true

# Pure-Ruby gem packaging and fail-closed public-surface verification
# (issue #104). Builds aot_mcp-<version>.gem from a clean checkout of
# the exact reviewed source commit using the explicit allowlist in
# packaging/gem_files.txt, then verifies the actual built gem metadata,
# byte content, dependency metadata, license/notice inventory and
# package file set before any artifact is accepted.
#
#   ruby tools/gem_package.rb build --repo DIR --out DIR \
#     --version V --tag vV --source-commit SHA [--manifest PATH] \
#     [--allow-existing-tag-mismatch]
#   ruby tools/gem_package.rb verify GEM --repo DIR --version V \
#     [--source-commit SHA] [--manifest PATH] [--sha256 HEX] [--out PATH]
#
# Fail-closed negative checks: unexpected/missing files, forbidden
# allowlist entries, version/name/metadata/dependency mismatches,
# content/digest mismatches, missing or mutated license/notice files,
# non-plain package entries and dirty checkouts are all rejected with a
# nonzero exit. The build output and manifest are removed on failure so
# a stale PASS artifact cannot survive.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "time"
require "rubygems/package"

require_relative "release_build"
require_relative "m3_readiness_gate"
require_relative "notice_inventory"

module GemPackage
  SCHEMA = "aot_mcp-gem-manifest/1"
  NAME = "aot_mcp"
  ALLOWLIST_REL = "packaging/gem_files.txt"
  FORBIDDEN_PREFIXES = %w[
    .gem/ .github/ .git/ .tmp/ Gemfile build/ docs/decisions/ docs/pins/
    docs/results/ experiments/ packaging/ probes/ test/ tools/ vendor/
  ].freeze
  FORBIDDEN_BASENAMES = %w[
    .env .gem .git .netrc .ruby-version Gemfile Gemfile.lock
    aot_mcp.gemspec
  ].freeze
  FORBIDDEN_SUFFIXES = %w[.a .gem .o .pem .so .dylib .pyc .key].freeze
  REQUIRED_FILES = %w[
    CHANGELOG.md LICENSE-APACHE LICENSE-MIT NOTICE README.md SECURITY.md
    THIRD_PARTY.md docs/api-reference.md docs/licensing.md
    lib/aot_mcp.rb lib/aot_mcp/version.rb
    licenses/spinel-MIT.txt licenses/mruby-MIT.txt
    licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
    licenses/ruby-json-LEGAL.txt
  ].freeze
  REQUIRED_METADATA = {
    "source_code_uri" => "https://github.com/ttbc-dev/aot_mcp",
    "changelog_uri" => "https://github.com/ttbc-dev/aot_mcp/blob/main/CHANGELOG.md",
    "documentation_uri" => "https://github.com/ttbc-dev/aot_mcp/blob/main/docs/api-reference.md",
    "bug_tracker_uri" => "https://github.com/ttbc-dev/aot_mcp/issues",
    "security_policy_uri" => "https://github.com/ttbc-dev/aot_mcp/blob/main/SECURITY.md",
    "rubygems_mfa_required" => "true",
    "allowed_push_host" => "https://rubygems.org"
  }.freeze
  REQUIRED_LICENSES = %w[MIT Apache-2.0].freeze
  REQUIRED_HOMEPAGE = "https://github.com/ttbc-dev/aot_mcp"
  REQUIRED_SUMMARY = "AOT-first MCP 2025-11-25 stdio tools server library for Ruby"
  REQUIRED_DESCRIPTION =
    "An independent, AOT-first, pure-Ruby implementation of the MCP " \
    "2025-11-25 stdio tools server protocol with static tool registration, " \
    "bounded JSON Schema validation and zero external runtime gem " \
    "dependencies. One Ruby source runs on stock CRuby and compiles to " \
    "standalone native binaries with the pinned Spinel toolchain. This is " \
    "not the official Model Context Protocol Ruby SDK and is not affiliated " \
    "with or endorsed by the MCP project."
  REQUIRED_RUBY = ">= 3.4"
  SHA256_PATTERN = /\A[0-9a-f]{64}\z/
  COMMIT_PATTERN = /\A[0-9a-f]{40}\z/

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  def sha256_file(path)
    Digest::SHA256.file(path).hexdigest
  end

  def sha256?(value)
    value.is_a?(String) && value.match?(SHA256_PATTERN)
  end

  def read_version(repo)
    path = File.join(repo, "lib", "aot_mcp", "version.rb")
    fail!("version source #{path} absent") unless File.file?(path)
    match = File.read(path).match(/^[[:space:]]*VERSION = "([^"]+)"[[:space:]]*$/)
    fail!("cannot read AotMCP::VERSION from #{path}") unless match
    match[1]
  end

  def safe_relative?(rel)
    rel.is_a?(String) && !rel.empty? && !rel.start_with?("/") &&
      !rel.include?("\\") && !rel.include?("..") &&
      rel.split("/").none? { |seg| seg.empty? || seg == "." || seg == ".." }
  end

  def forbidden_entry?(rel)
    normalized = rel.to_s.downcase
    FORBIDDEN_PREFIXES.any? { |prefix| normalized.start_with?(prefix.downcase) } ||
      normalized.split("/").any? do |segment|
        FORBIDDEN_BASENAMES.any? { |name| segment == name.downcase } ||
          segment.start_with?(".env.")
      end ||
      FORBIDDEN_SUFFIXES.any? { |suffix| normalized.end_with?(suffix.downcase) }
  end

  def safe_version?(version)
    version.is_a?(String) && !version.empty? &&
      version.match?(/\A[0-9A-Za-z][0-9A-Za-z._+-]*\z/) &&
      !version.include?("..")
  end

  def read_allowlist(repo)
    path = File.join(repo, ALLOWLIST_REL)
    fail!("package allowlist #{ALLOWLIST_REL} absent") unless File.file?(path)
    entries = File.readlines(path, chomp: true).map(&:strip)
                  .reject { |line| line.empty? || line.start_with?("#") }
    fail!("package allowlist #{ALLOWLIST_REL} must be sorted and unique") unless entries == entries.sort.uniq
    entries.each do |rel|
      fail!("unsafe package allowlist entry #{rel.inspect}") unless safe_relative?(rel)
      fail!("forbidden package allowlist entry #{rel.inspect}") if forbidden_entry?(rel)
      path = File.join(repo, rel)
      unless File.file?(path) && !File.symlink?(path)
        fail!("allowlisted package file #{rel} missing or non-regular in #{repo}")
      end
    end
    missing = REQUIRED_FILES - entries
    fail!("required package files missing from allowlist: #{missing.join(', ')}") unless missing.empty?
    library_files = Dir.glob("lib/**/*.rb", base: repo).sort
    allowed_library = entries.select { |rel| rel.start_with?("lib/") }
    unless allowed_library == library_files
      missing_lib = library_files - allowed_library
      extra_lib = allowed_library - library_files
      fail!("package allowlist lib/ mismatch: missing=#{missing_lib.inspect} extra=#{extra_lib.inspect}")
    end
    entries
  end

  def clean_checkout_commit!(repo, expected_commit)
    out, err, status = Open3.capture3("git", "-C", repo, "rev-parse", "HEAD")
    fail!("cannot resolve checkout HEAD: #{err.strip}") unless status.success?
    head = out.strip
    unless head == expected_commit
      fail!("source commit #{expected_commit} != checkout HEAD #{head} — mismatched candidate")
    end
    status_out, serr, sstatus = Open3.capture3("git", "-C", repo, "status", "--porcelain")
    fail!("cannot read checkout status: #{serr.strip}") unless sstatus.success?
    unless status_out.strip.empty?
      fail!("dirty git tree in #{repo}; gem builds require the exact reviewed clean commit")
    end
    head
  end

  def expected_filename(version)
    "#{NAME}-#{version}.gem"
  end

  def metadata_expected
    REQUIRED_METADATA
  end

  def validate_spec!(spec, expected_version:, require_dependencies_empty: true)
    fail!("gem spec missing") unless spec
    fail!("gem name #{spec.name.inspect} != #{NAME.inspect}") unless spec.name == NAME
    fail!("gem version #{spec.version} != expected #{expected_version}") unless spec.version.to_s == expected_version
    fail!("gem platform #{spec.platform.to_s.inspect} != \"ruby\"") unless spec.platform.to_s == "ruby"
    fail!("require_paths #{spec.require_paths.inspect} != [\"lib\"]") unless spec.require_paths == ["lib"]
    unless spec.required_ruby_version == Gem::Requirement.new(REQUIRED_RUBY)
      fail!("required_ruby_version #{spec.required_ruby_version} != #{REQUIRED_RUBY}")
    end
    fail!("licenses #{spec.licenses.inspect} != #{REQUIRED_LICENSES.inspect}") unless spec.licenses.sort == REQUIRED_LICENSES.sort
    fail!("authors #{spec.authors.inspect} != [\"TTBC\"]") unless spec.authors == ["TTBC"]
    fail!("gem homepage #{spec.homepage.inspect} != #{REQUIRED_HOMEPAGE.inspect}") unless spec.homepage == REQUIRED_HOMEPAGE
    fail!("gem summary #{spec.summary.inspect} != #{REQUIRED_SUMMARY.inspect}") unless spec.summary == REQUIRED_SUMMARY
    unless spec.description == REQUIRED_DESCRIPTION
      fail!("gem description #{spec.description.inspect} != reviewed description")
    end
    metadata = spec.metadata || {}
    unless metadata.is_a?(Hash) && metadata.keys.sort == REQUIRED_METADATA.keys.sort
      fail!("gem metadata keys #{metadata.is_a?(Hash) ? metadata.keys.sort.inspect : metadata.inspect} != #{REQUIRED_METADATA.keys.sort.inspect}")
    end
    metadata_expected.each do |key, want|
      fail!("metadata[#{key.inspect}] #{metadata[key].inspect} != #{want.inspect}") unless metadata[key] == want
    end
    fail!("gem email must be empty") unless Array(spec.email).empty?
    fail!("gem requirements must be empty") unless spec.requirements.empty?
    fail!("gem post_install_message must be empty") unless spec.post_install_message.nil? || spec.post_install_message.to_s.empty?
    fail!("gem extra_rdoc_files must be empty") unless spec.extra_rdoc_files.empty?
    fail!("gem rdoc_options must be empty") unless spec.rdoc_options.empty?
    fail!("gem test_files must be empty") unless spec.test_files.empty?
    fail!("gem signing_key must be empty") unless spec.signing_key.nil?
    fail!("gem required_rubygems_version #{spec.required_rubygems_version} != >= 0") unless spec.required_rubygems_version == Gem::Requirement.new(">= 0")
    fail!("gem bindir #{spec.bindir.inspect} != \"bin\"") unless spec.bindir == "bin"
    if require_dependencies_empty
      runtime = spec.runtime_dependencies.map { |d| "#{d.name} #{d.requirement}" }.sort
      development = (spec.development_dependencies || []).map { |d| "#{d.name} #{d.requirement}" }.sort
      fail!("unexpected runtime dependencies: #{runtime.join(', ')}") unless runtime.empty?
      fail!("unexpected development dependencies: #{development.join(', ')}") unless development.empty?
    end
    fail!("gem extensions must be empty") unless spec.extensions.empty?
    fail!("gem executables must be empty") unless spec.executables.empty?
    spec
  end

  def verify_notices!(dir, allowlist)
    checker = ::Checker.new
    checker.check_project_licenses(dir)
    checker.check_license_texts(dir)
    checker.check_notice(dir)
    checker.check_pinned_notice_file(dir, "THIRD_PARTY.md", ::THIRD_PARTY_MARKERS)
    checker.check_forbidden(dir, "THIRD_PARTY.md")
    checker.check_pinned_notice_file(dir, "README.md", ::README_MARKERS)
    checker.check_forbidden(dir, "README.md")
    checker.check_pinned_notice_file(dir, "docs/licensing.md", ::LICENSING_MARKERS)
    checker.check_private_references(dir, allowlist)
    unless checker.failures.empty?
      fail!("gem license/notice inventory failed: #{checker.failures.join('; ')}")
    end
  end

  def packaged_markdown_links(text)
    links = []
    text.each_line do |line|
      line.scan(/!?\[[^\]]*\]\(\s*(?:<([^>\n]+)>|([^\s)]+))(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*\)/) do |angle, plain|
        links << (angle || plain)
      end
      if line =~ /\A\s{0,3}\[[^\]]+\]:\s*(?:<([^>\n]+)>|(\S+))(?:\s+(?:"[^"]*"|'[^']*'|\([^)]*\)))?\s*\z/
        links << ($1 || $2)
      end
    end
    links
  end

  def verify_packaged_links!(dir, allowlist)
    allowset = allowlist.to_h { |rel| [rel, true] }
    allowlist.each do |rel|
      next unless rel.end_with?(".md")
      path = File.join(dir, rel)
      next unless File.file?(path)
      packaged_markdown_links(File.read(path)).each do |raw_link|
        link = raw_link.to_s.strip
        next if link.empty? || link.match?(%r{\A[a-z][a-z0-9+.-]*://}i) || link.start_with?("mailto:", "#")
        link = link.split("#", 2).first.to_s
        next if link.empty?
        target = File.expand_path(link, File.dirname(File.join(dir, rel)))
        unless target.start_with?("#{dir}/")
          fail!("dangling relative link in packaged doc #{rel}: #{link} escapes package root")
        end
        target_rel = target.delete_prefix("#{dir}/")
        unless allowset[target_rel]
          fail!("dangling relative link in packaged doc #{rel}: #{link} -> #{target_rel} is not packaged")
        end
      end
    end
  end

  def verify_gem(gem_path, repo:, expected_version: nil, expected_sha256: nil)
    gem_path = File.expand_path(gem_path)
    repo = File.expand_path(repo)
    fail!("gem #{gem_path} absent") unless File.file?(gem_path)
    actual_sha = sha256_file(gem_path)
    if expected_sha256 && !expected_sha256.empty?
      unless expected_sha256.match?(SHA256_PATTERN) && actual_sha == expected_sha256
        fail!("gem sha256 #{actual_sha} != expected #{expected_sha256}")
      end
    end
    allowlist = read_allowlist(repo)
    repo_version = read_version(repo)
    version = expected_version && !expected_version.empty? ? expected_version : repo_version
    unless version == repo_version
      fail!("expected version #{version} != repository AotMCP::VERSION #{repo_version}")
    end

    package = begin
      Gem::Package.new(gem_path)
    rescue StandardError => e
      fail!("cannot read gem package: #{e.message}")
    end
    spec = begin
      package.spec
    rescue StandardError => e
      fail!("cannot read gem specification: #{e.message}")
    end
    validate_spec!(spec, expected_version: version)

    contents = package.contents.sort
    unexpected = contents - allowlist
    missing = allowlist - contents
    unless unexpected.empty?
      fail!("unexpected file(s) in built gem: #{unexpected.join(', ')}")
    end
    unless missing.empty?
      fail!("missing allowlisted file(s) in built gem: #{missing.join(', ')}")
    end
    fail!("gem files differ from spec.files") unless spec.files.sort == contents

    Dir.mktmpdir("gem-package-verify") do |tmp|
      begin
        package.extract_files(tmp)
      rescue StandardError => e
        fail!("cannot extract gem package: #{e.message}")
      end
      extracted = Dir.glob(File.join(tmp, "**", "*"), File::FNM_DOTMATCH)
                     .reject { |p| File.directory?(p) }
                     .map { |p| p.delete_prefix("#{tmp}/") }
                     .sort
      stray = Dir.glob(File.join(tmp, "**", "*"), File::FNM_DOTMATCH).find do |p|
        base = File.basename(p)
        next false if base == "." || base == ".."
        stat = File.lstat(p)
        !(stat.directory? || stat.file?)
      rescue Errno::ENOENT
        false
      end
      fail!("non-plain entry in extracted gem: #{stray}") if stray
      unless extracted == allowlist
        fail!("extracted gem file set differs from allowlist")
      end

      file_entries = []
      allowlist.each do |rel|
        src = File.join(repo, rel)
        got = File.join(tmp, rel)
        fail!("allowlisted repository file missing: #{rel}") unless File.file?(src)
        fail!("extracted gem file missing: #{rel}") unless File.file?(got)
        src_sha = sha256_file(src)
        got_sha = sha256_file(got)
        unless src_sha == got_sha && File.size(src) == File.size(got)
          fail!("gem content differs from approved repository file #{rel}")
        end
        file_entries << { "path" => rel, "sha256" => got_sha, "bytes" => File.size(got) }
      end

      verify_notices!(tmp, allowlist)
      verify_packaged_links!(tmp, allowlist)

      info = {
        "schema" => SCHEMA,
        "kind" => "verification",
        "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "artifact" => {
          "name" => NAME,
          "version" => version,
          "filename" => File.basename(gem_path),
          "sha256" => actual_sha,
          "bytes" => File.size(gem_path),
          "platform" => spec.platform.to_s
        },
        "gemspec" => {
          "name" => spec.name,
          "version" => spec.version.to_s,
          "platform" => spec.platform.to_s,
          "require_paths" => spec.require_paths,
          "required_ruby_version" => spec.required_ruby_version.to_s,
          "required_rubygems_version" => spec.required_rubygems_version.to_s,
          "licenses" => spec.licenses,
          "authors" => spec.authors,
          "email" => Array(spec.email),
          "homepage" => spec.homepage,
          "summary" => spec.summary,
          "description" => spec.description,
          "metadata" => spec.metadata,
          "requirements" => spec.requirements.map(&:to_s),
          "post_install_message" => spec.post_install_message,
          "extra_rdoc_files" => spec.extra_rdoc_files,
          "rdoc_options" => spec.rdoc_options,
          "test_files" => spec.test_files,
          "bindir" => spec.bindir,
          "date" => spec.date && spec.date.utc.strftime("%Y-%m-%d"),
          "extensions" => spec.extensions,
          "executables" => spec.executables,
          "runtime_dependencies" => spec.runtime_dependencies.map { |d| { "name" => d.name, "requirement" => d.requirement.to_s } },
          "development_dependencies" => spec.development_dependencies.map { |d| { "name" => d.name, "requirement" => d.requirement.to_s } }
        },
        "files" => file_entries,
        "allowlist" => {
          "path" => ALLOWLIST_REL,
          "sha256" => sha256_file(File.join(repo, ALLOWLIST_REL))
        },
        "public_surface" => {
          "allowlist_exact_match" => true,
          "forbidden_absent" => true,
          "relative_links_valid" => true,
          "library_files" => file_entries.select { |e| e["path"].start_with?("lib/") }.map { |e| e["path"] },
          "non_library_files" => file_entries.reject { |e| e["path"].start_with?("lib/") }.map { |e| e["path"] }
        },
        "repo" => repo
      }
      info
    end
  end

  def read_json(path, label)
    fail!("#{label} #{path} absent") unless path && File.file?(path)
    doc = JSON.parse(File.read(path))
    fail!("#{label} #{path} is not a JSON object") unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    fail!("#{label} #{path} is not valid JSON: #{e.message.lines.first&.strip}")
  end

  def write_json_atomic(path, doc)
    FileUtils.mkdir_p(File.dirname(File.expand_path(path)))
    tmp = "#{path}.tmp.#{Process.pid}"
    File.write(tmp, JSON.pretty_generate(doc) + "\n")
    File.rename(tmp, path)
  ensure
    FileUtils.rm_f(tmp) if defined?(tmp) && tmp && File.exist?(tmp)
  end

  def manifest_for(info, repo:, source_commit:, pins:)
    {
      "schema" => SCHEMA,
      "kind" => "candidate",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "artifact" => info["artifact"],
      "source" => {
        "git_commit" => source_commit,
        "tree_clean" => true,
        "version_source" => "lib/aot_mcp/version.rb AotMCP::VERSION",
        "source_tree_sha256" => M3Readiness.source_tree_digest(repo),
        "allowlist_path" => ALLOWLIST_REL,
        "allowlist_sha256" => info.dig("allowlist", "sha256")
      },
      "pins" => pins,
      "gemspec" => info["gemspec"],
      "files" => info["files"],
      "public_surface" => info["public_surface"]
    }
  end

  def validate_manifest!(manifest_path, repo:, expected_version:, expected_source_commit:, expected_sha256: nil)
    repo = File.expand_path(repo)
    manifest = read_json(manifest_path, "gem manifest")
    fail!("gem manifest schema #{manifest['schema'].inspect} != #{SCHEMA}") unless manifest["schema"] == SCHEMA
    fail!("gem manifest kind #{manifest['kind'].inspect} != \"candidate\"") unless manifest["kind"] == "candidate"
    artifact = manifest["artifact"]
    fail!("gem manifest artifact block malformed") unless artifact.is_a?(Hash)
    fail!("gem manifest name #{artifact['name'].inspect} != #{NAME.inspect}") unless artifact["name"] == NAME
    fail!("gem manifest version #{artifact['version'].inspect} != #{expected_version.inspect}") unless artifact["version"] == expected_version
    filename = expected_filename(expected_version)
    fail!("gem manifest filename #{artifact['filename'].inspect} != #{filename.inspect}") unless artifact["filename"] == filename
    fail!("gem manifest platform #{artifact['platform'].inspect} != \"ruby\"") unless artifact["platform"] == "ruby"
    fail!("gem manifest bytes malformed") unless artifact["bytes"].is_a?(Integer) && artifact["bytes"].positive?
    fail!("gem manifest sha256 malformed") unless sha256?(artifact["sha256"])
    if expected_sha256 && !expected_sha256.empty?
      unless sha256?(expected_sha256) && artifact["sha256"] == expected_sha256
        fail!("gem manifest sha256 #{artifact['sha256']} != expected #{expected_sha256}")
      end
    end
    unless expected_source_commit.is_a?(String) && expected_source_commit.match?(COMMIT_PATTERN)
      fail!("expected source commit #{expected_source_commit.inspect} is not a full 40-hex commit")
    end
    source = manifest["source"]
    fail!("gem manifest source block malformed") unless source.is_a?(Hash)
    unless source["git_commit"].is_a?(String) && source["git_commit"].match?(COMMIT_PATTERN)
      fail!("gem manifest source git_commit #{source['git_commit'].inspect} is missing or not a full 40-hex commit")
    end
    unless source["git_commit"] == expected_source_commit && source["tree_clean"] == true
      fail!("gem manifest source commit #{source['git_commit'].inspect} != #{expected_source_commit} or tree not clean")
    end
    expected_tree = M3Readiness.source_tree_digest(repo)
    unless source["source_tree_sha256"] == expected_tree
      fail!("gem manifest source_tree_sha256 #{source['source_tree_sha256'].inspect} != checkout source tree #{expected_tree}")
    end
    allowlist_sha = sha256_file(File.join(repo, ALLOWLIST_REL))
    unless source["allowlist_path"] == ALLOWLIST_REL && source["allowlist_sha256"] == allowlist_sha
      fail!("gem manifest allowlist binding mismatch")
    end
    fail!("gem manifest pins != docs/pins/toolchain.json") unless manifest["pins"] == ReleaseBuild.expected_pins(repo)
    manifest
  end

  def build(repo:, out_dir:, version:, tag:, source_commit:, manifest_path: nil, ignore_existing_tag: false)
    repo = File.expand_path(repo)
    out_dir = File.expand_path(out_dir)
    fail!("unsafe gem version #{version.inspect}") unless safe_version?(version)
    filename = expected_filename(version)
    gem_out = File.expand_path(File.join(out_dir, filename))
    unless gem_out.start_with?("#{out_dir}#{File::SEPARATOR}")
      fail!("gem output path #{gem_out} escapes output directory #{out_dir}")
    end
    manifest_path = File.expand_path(manifest_path || File.join(out_dir, "#{NAME}-#{version}.manifest.json"))
    fail!("gem manifest path #{manifest_path} must not equal gem output #{gem_out}") if manifest_path == gem_out
    manifest_owned = manifest_path == out_dir ||
                     manifest_path.start_with?("#{out_dir}#{File::SEPARATOR}")
    cleanup_outputs = lambda do
      FileUtils.rm_f(gem_out)
      FileUtils.rm_f(manifest_path) if manifest_owned
    end
    tmpdir = nil
    begin
      # Fail-closed cleanup: stale outputs are removed before any
      # validation can fail so a previous PASS artifact never survives
      # a dirty tree, version/tag/commit mismatch or invalid allowlist.
      # An externally supplied manifest path is never deleted on failure.
      cleanup_outputs.call()
      inputs = ReleaseBuild.validate_common_inputs(
        repo: repo, version: version, tag: tag, source_commit: source_commit,
        ignore_existing_tag: ignore_existing_tag
      )
      fail!("gem version #{version.inspect} != AotMCP::VERSION #{read_version(repo).inspect}") unless version == read_version(repo)
      read_allowlist(repo)
      clean_checkout_commit!(repo, source_commit)
      FileUtils.mkdir_p(out_dir)
      tmpdir = Dir.mktmpdir("gem-package-build")
      tmp_gem = File.join(tmpdir, filename)
      env = { "RUBYOPT" => nil, "RUBYLIB" => nil }
      out, err, status = Open3.capture3(
        env, RbConfig.ruby, "-S", "gem", "build", "aot_mcp.gemspec",
        "--output", tmp_gem, chdir: repo
      )
      unless status.success? && File.file?(tmp_gem) && File.size(tmp_gem).positive?
        detail = (err + out).lines.first(4).join(" ").strip
        fail!("gem build failed (exit #{status.exitstatus}): #{detail}")
      end
      FileUtils.mv(tmp_gem, gem_out)
      info = verify_gem(gem_out, repo: repo, expected_version: version)
      manifest = manifest_for(info, repo: repo, source_commit: source_commit, pins: inputs["pins"])
      write_json_atomic(manifest_path, manifest)
      validate_manifest!(manifest_path, repo: repo, expected_version: version,
                         expected_source_commit: source_commit, expected_sha256: info.dig("artifact", "sha256"))
      {
        "gem" => gem_out,
        "manifest" => manifest_path,
        "info" => info,
        "manifest_doc" => manifest
      }
    rescue StandardError
      cleanup_outputs.call()
      raise
    ensure
      FileUtils.rm_rf(tmpdir) if tmpdir
    end
  end

  def parse_cli(argv)
    command = argv.shift
    opts = {}
    value_flags = {
      "--repo" => :repo, "--out" => :out, "--version" => :version,
      "--tag" => :tag, "--source-commit" => :source_commit,
      "--manifest" => :manifest, "--sha256" => :sha256,
      "--gem" => :gem
    }
    positional = []
    i = 0
    while i < argv.length
      arg = argv[i]
      if arg == "--allow-existing-tag-mismatch"
        opts[:allow_existing_tag_mismatch] = true
        i += 1
      elsif value_flags.key?(arg)
        value = argv[i + 1]
        raise ArgumentError, "#{arg} requires a value" if value.nil? || value.empty? || value.start_with?("--")
        opts[value_flags[arg]] = value
        i += 2
      elsif arg.start_with?("--")
        raise ArgumentError, "unknown argument #{arg}"
      else
        positional << arg
        i += 1
      end
    end
    [command, opts, positional]
  end

  def run_cli(argv)
    command, opts, positional = parse_cli(argv.dup)
    case command
    when "build"
      repo = opts[:repo] || File.expand_path("..", __dir__)
      version = opts[:version] || read_version(File.expand_path(repo))
      tag = opts[:tag] || "v#{version}"
      source_commit = opts[:source_commit] || begin
        out, err, st = Open3.capture3("git", "-C", File.expand_path(repo), "rev-parse", "HEAD")
        raise Error, "cannot resolve HEAD: #{err.strip}" unless st.success?
        out.strip
      end
      out_dir = opts[:out] || File.join(repo, "build", "gems")
      result = build(repo: repo, out_dir: out_dir, version: version, tag: tag,
                     source_commit: source_commit, manifest_path: opts[:manifest],
                     ignore_existing_tag: opts[:allow_existing_tag_mismatch] == true)
      info = result["info"]
      puts "gem-package: PASS (built #{result['gem']}; version=#{info.dig('artifact', 'version')} " \
           "sha256=#{info.dig('artifact', 'sha256')} bytes=#{info.dig('artifact', 'bytes')} " \
           "files=#{info['files'].size})"
      0
    when "verify"
      gem_path = positional.first || opts[:gem]
      raise ArgumentError, "verify requires a .gem path" unless gem_path
      repo = File.expand_path(opts[:repo] || File.expand_path("..", __dir__))
      expected_sha = opts[:sha256]
      manifest_doc = nil
      expected_commit = opts[:source_commit]
      if opts[:manifest]
        manifest_preview = read_json(File.expand_path(opts[:manifest]), "gem manifest")
        expected_commit ||= manifest_preview.dig("source", "git_commit")
        expected_sha ||= manifest_preview.dig("artifact", "sha256")
        unless expected_commit.is_a?(String) && expected_commit.match?(COMMIT_PATTERN)
          fail!("gem manifest source git_commit #{expected_commit.inspect} is missing or not a full 40-hex commit")
        end
        manifest_doc = validate_manifest!(
          File.expand_path(opts[:manifest]), repo: repo,
          expected_version: opts[:version] || read_version(repo),
          expected_source_commit: expected_commit, expected_sha256: expected_sha
        )
      end
      if expected_commit
        clean_checkout_commit!(repo, expected_commit)
        tree = M3Readiness.source_tree_digest(repo)
        if manifest_doc
          unless manifest_doc.dig("source", "source_tree_sha256") == tree
            fail!("manifest source tree != checkout source tree")
          end
        end
      end
      version = opts[:version] || (manifest_doc && manifest_doc.dig("artifact", "version")) || read_version(repo)
      info = verify_gem(gem_path, repo: repo, expected_version: version, expected_sha256: expected_sha)
      if manifest_doc
        unless manifest_doc["artifact"] == info["artifact"]
          fail!("gem manifest artifact metadata differs from actual gem")
        end
        expected_files = manifest_doc["files"]
        unless expected_files == info["files"]
          fail!("gem manifest file digests differ from actual gem contents")
        end
        unless manifest_doc["gemspec"] == info["gemspec"]
          fail!("gem manifest gemspec metadata differs from actual gem")
        end
        unless manifest_doc["public_surface"] == info["public_surface"]
          fail!("gem manifest public surface differs from actual gem")
        end
      end
      if opts[:out]
        write_json_atomic(File.expand_path(opts[:out]), info)
      end
      puts "gem-package: PASS (verified #{File.expand_path(gem_path)}; version=#{info.dig('artifact', 'version')} " \
           "sha256=#{info.dig('artifact', 'sha256')} bytes=#{info.dig('artifact', 'bytes')})"
      0
    else
      raise ArgumentError, "usage: gem_package.rb build|verify ..."
    end
  rescue ArgumentError => e
    warn "gem-package: FAIL - #{e.message}"
    2
  rescue Error, ReleaseBuild::Error, M3Readiness::Error, DistCandidate::Error => e
    warn "gem-package: FAIL - #{e.message}"
    1
  end
end

if __FILE__ == $PROGRAM_NAME
  exit GemPackage.run_cli(ARGV.dup)
end
