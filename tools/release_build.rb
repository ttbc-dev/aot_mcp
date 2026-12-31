# frozen_string_literal: true

# Release candidate input validation and candidate manifest builder
# (M4-F, issue #72). Builds the external candidate manifest for one
# native target archive that the M3 immutable-binding suite verifies
# against, from an exact reviewed source commit/version/tag and the
# clean-tree archive produced by tools/package.sh.
#
#   ruby tools/release_build.rb --validate-only --repo DIR \
#     --version V --tag TAG --source-commit SHA
#   ruby tools/release_build.rb --repo DIR --tarball PATH \
#     --version V --tag TAG --source-commit SHA \
#     --target darwin-arm64|linux-x86_64 \
#     --out CANDIDATE_MANIFEST.json [--checksums-out SHA256SUMS]
#
# Fail-closed checks before any verification or promotion:
#   - exact version matches lib/aot_mcp/version.rb (AotMCP::VERSION);
#   - tag is exactly v<version>; if the tag ref already exists it must
#     point at the exact source commit (no mismatched tag/commit);
#   - checkout HEAD is the exact reviewed 40-hex source commit and the
#     working tree is clean;
#   - the requested target matches the actual host architecture
#     (`uname -s`/`uname -m`), never assumed from a runner label;
#   - the archive name matches version/target, archive members are safe
#     plain entries under one top-level directory, and the packaged
#     manifest/binary/source tree bind to the reviewed commit, pins and
#     expected version;
#   - approved license/notice texts are present in the archive with
#     their pinned digests (tools/notice_inventory.rb package gate).
#
# The emitted candidate manifest uses schema aot_mcp-dist-manifest/1
# kind "candidate", accepted by tools/dist_verify.sh --manifest. It is
# recorded as an output only after all checks pass; a failed invocation
# removes any pre-existing output so a stale PASS manifest never
# survives.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "time"
require_relative "dist_candidate_check"
require_relative "m3_readiness_gate"
require_relative "notice_inventory"

module ReleaseBuild
  TARGETS = {
    "darwin-arm64" => {
      "system" => "Darwin", "machine" => "arm64",
      "os" => "darwin", "arch" => "arm64"
    },
    "linux-x86_64" => {
      "system" => "Linux", "machine" => "x86_64",
      "os" => "linux", "arch" => "x86_64"
    }
  }.freeze
  TARGET_ORDER = %w[darwin-arm64 linux-x86_64].freeze
  CANONICAL_PACKAGE_DIRS = %w[
    bin/ lib/ examples/ examples/stdio_server/
    examples/stdio_server/tools/ licenses/
  ].freeze
  CANONICAL_PACKAGE_REQUIRED_FILES = %w[
    bin/mcp-example-server lib/aot_mcp.rb lib/aot_mcp/version.rb
    examples/stdio_server.rb examples/session.jsonl
    README.txt manifest.json LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md
    licenses/spinel-MIT.txt licenses/mruby-MIT.txt
    licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
    licenses/ruby-json-LEGAL.txt
  ].freeze
  COMMIT_PATTERN = /\A[0-9a-f]{40}\z/
  SHA256_PATTERN = /\A[0-9a-f]{64}\z/
  CLI_FLAG_ONLY = {
    "--validate-only" => :validate_only, "--require-tag" => :require_tag,
    "--allow-existing-tag-mismatch" => :allow_existing_tag_mismatch
  }.freeze
  CLI_VALUE_FLAGS = {
    "--repo" => :repo, "--version" => :version, "--tag" => :tag,
    "--source-commit" => :source_commit, "--target" => :target,
    "--tarball" => :tarball, "--out" => :out,
    "--checksums-out" => :checksums_out
  }.freeze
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

  def commit?(value)
    value.is_a?(String) && value.match?(COMMIT_PATTERN)
  end

  def read_json(path, label)
    fail!("#{label} #{path} absent") unless path && File.file?(path)
    doc = JSON.parse(File.read(path))
    fail!("#{label} #{path} is not a JSON object") unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    fail!("#{label} #{path} is not valid JSON: #{e.message.lines.first&.strip}")
  rescue SystemCallError => e
    fail!("cannot read #{label} #{path}: #{e.message}")
  end

  def read_version(repo)
    path = File.join(repo, "lib", "aot_mcp", "version.rb")
    fail!("version source #{path} absent") unless File.file?(path)
    match = File.read(path).match(/^[[:space:]]*VERSION = "([^"]+)"/)
    fail!("cannot read AotMCP::VERSION from #{path}") unless match
    match[1]
  end

  def expected_pins(repo)
    path = File.join(repo, "docs", "pins", "toolchain.json")
    DistCandidate.expected_pins(path)
  rescue DistCandidate::Error => e
    fail!("cannot read pins: #{e.message}")
  end

  def git(repo, *args)
    out, err, status = Open3.capture3("git", "-C", repo, *args)
    [out, err, status]
  rescue SystemCallError => e
    fail!("cannot execute git: #{e.message}")
  end

  def host_platform
    out, err, status = Open3.capture3("uname", "-s", "-m")
    fail!("cannot resolve host platform: #{err.strip}") unless status.success?
    system_name, machine = out.strip.split(/\s+/, 2)
    fail!("cannot resolve host platform from uname: #{out.inspect}") if system_name.to_s.empty? || machine.to_s.empty?
    { "system" => system_name, "machine" => machine }
  rescue SystemCallError => e
    fail!("cannot execute uname: #{e.message}")
  end

  def target_for_host(host)
    found = TARGETS.find do |_label, spec|
      spec["system"] == host["system"] && spec["machine"] == host["machine"]
    end
    return found.first unless found.nil?

    fail!("unsupported host platform #{host['system']}/#{host['machine']} (supported targets: #{TARGET_ORDER.join(', ')})")
  end

  def validate_target!(target)
    fail!("unknown target #{target.inspect} (expected #{TARGET_ORDER.join(', ')})") unless TARGETS.key?(target)
    host = host_platform
    actual = target_for_host(host)
    unless actual == target
      fail!("target #{target} does not match actual host architecture #{host['system']}/#{host['machine']} (host target #{actual}) — wrong/missing platform")
    end
    TARGETS[target]
  end

  # Validate the exact reviewed inputs (version/tag/source commit, clean
  # checkout, existing tag target when present, and optional host target
  # match). Returns a summary hash; raises Error on any mismatch.
  def validate_common_inputs(repo:, version:, tag:, source_commit:, target: nil, require_tag: false, ignore_existing_tag: false)
    root = File.expand_path(repo)
    fail!("repo #{root} is not a directory") unless File.directory?(root)
    fail!("version must be a non-empty string") unless version.is_a?(String) && !version.empty?
    fail!("tag must be a non-empty string") unless tag.is_a?(String) && !tag.empty?
    unless source_commit.is_a?(String) && source_commit.match?(COMMIT_PATTERN)
      fail!("source commit #{source_commit.inspect} is not a full 40-hex commit")
    end

    repo_version = read_version(root)
    unless repo_version == version
      fail!("version #{version.inspect} != lib/aot_mcp/version.rb AotMCP::VERSION #{repo_version.inspect}")
    end
    expected_tag = "v#{version}"
    unless tag == expected_tag
      fail!("tag #{tag.inspect} != expected #{expected_tag.inspect} for version #{version} — mismatched tag/version")
    end

    head_out, _err, head_status = git(root, "rev-parse", "HEAD")
    fail!("cannot resolve checkout HEAD in #{root}") unless head_status.success?
    head = head_out.strip
    unless head == source_commit
      fail!("source commit #{source_commit} != checkout HEAD #{head} — mismatched tag/commit")
    end

    status_out, _serr, sstatus = git(root, "status", "--porcelain")
    fail!("cannot read checkout status in #{root}") unless sstatus.success?
    unless status_out.strip.empty?
      fail!("dirty git tree in #{root}; release builds require the exact reviewed clean commit")
    end

    tag_out, _terr, tstatus = git(root, "rev-parse", "--verify", "refs/tags/#{tag}^{commit}")
    tag_present = tstatus.success?
    if tag_present
      tag_commit = tag_out.strip
      unless tag_commit == source_commit || ignore_existing_tag
        fail!("existing tag #{tag} points to #{tag_commit}, not source commit #{source_commit} — mismatched tag/commit")
      end
    elsif require_tag
      fail!("tag #{tag} is absent; an operator-approved existing tag is required")
    end

    target_spec = nil
    unless target.nil?
      target_spec = validate_target!(target)
    end

    {
      "repo" => root,
      "version" => version,
      "tag" => tag,
      "source_commit" => source_commit,
      "tag_present" => tag_present,
      "pins" => expected_pins(root),
      "target" => target,
      "platform" => target_spec && { "system" => target_spec["system"], "machine" => target_spec["machine"] },
      "host" => host_platform
    }
  end

  def expected_artifact_name(version, target)
    spec = TARGETS[target]
    fail!("unknown target #{target.inspect}") if spec.nil?
    "mcp-example-server-#{version}-#{spec['os']}-#{spec['arch']}.tar.gz"
  end

  def unsafe_member?(entry)
    return true if entry.empty? || entry.start_with?("/") || entry.include?("//")

    rest = entry
    until rest.empty?
      slash = rest.index("/")
      part = slash ? rest[0...slash] : rest
      return true if part.empty? || part == "." || part == ".."
      rest = slash ? rest[(slash + 1)..] : ""
    end
    false
  end

  def safe_extract(tarball, dest, expected_name)
    list_out, list_err, list_status = Open3.capture3("tar", "-tzf", tarball)
    fail!("cannot list archive members: #{list_err.strip}") unless list_status.success?
    entries = list_out.lines.map(&:chomp).reject(&:empty?)
    fail!("archive has no members") if entries.empty?
    entries.each do |entry|
      fail!("unsafe archive member: #{entry.inspect}") if unsafe_member?(entry)
      unless entry == expected_name || entry.start_with?("#{expected_name}/")
        fail!("archive member outside expected top-level #{expected_name}: #{entry.inspect}")
      end
    end
    validate_package_listing!(entries, expected_name)
    verbose_out, verbose_err, verbose_status = Open3.capture3("tar", "-tvzf", tarball)
    fail!("cannot inspect archive member types: #{verbose_err.strip}") unless verbose_status.success?
    verbose_out.each_line do |line|
      type = line.to_s[0]
      fail!("unsafe archive member type in listing: #{line.strip}") unless type == "-" || type == "d"
    end
    extract_out, extract_err, extract_status = Open3.capture3("tar", "-xzf", tarball, "-C", dest)
    unless extract_status.success?
      fail!("cannot extract archive: #{(extract_err + extract_out).strip}")
    end
  rescue SystemCallError => e
    fail!("cannot extract archive: #{e.message}")
  end

  # Mirror the canonical product contents whitelist in
  # tools/inspect_package.sh: anchored at the expected top-level
  # directory, only canonical directories/files plus lib/** and
  # examples/stdio_server/tools/** are allowed, and every required
  # product member must be present. Unexpected members fail closed
  # before extraction.
  def validate_package_listing!(entries, top)
    allowed_dirs = ["#{top}/"] + CANONICAL_PACKAGE_DIRS.map { |rel| "#{top}/#{rel}" }
    required = CANONICAL_PACKAGE_REQUIRED_FILES
    allowed_files = required.map { |rel| "#{top}/#{rel}" }
    allowed_prefixes = ["#{top}/lib/", "#{top}/examples/stdio_server/tools/"]
    seen = {}
    entries.each do |entry|
      if allowed_dirs.include?(entry) || allowed_files.include?(entry)
        seen[entry] = true
      elsif allowed_prefixes.any? { |prefix| entry.start_with?(prefix) && entry.length > prefix.length }
        next
      else
        fail!("canonical package contents whitelist failed: unexpected package entry #{entry.inspect}")
      end
    end
    required.each do |rel|
      next if seen["#{top}/#{rel}"]
      if rel.start_with?("licenses/") || %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md].include?(rel)
        fail!("approved notice inventory failed: canonical package contents whitelist missing required member #{rel}")
      else
        fail!("canonical package contents whitelist failed: missing required package member #{rel}")
      end
    end
  end

  def plain_entries!(top)
    stray = Dir.glob(File.join(top, "**", "*"), File::FNM_DOTMATCH).find do |path|
      base = File.basename(path)
      next false if base == "." || base == ".."
      stat = File.lstat(path)
      !(stat.directory? || stat.file?)
    rescue Errno::ENOENT
      false
    end
    fail!("non-plain entry in extracted package: #{stray}") if stray
  end

  # Deterministic SHA256 over the packaged Ruby source closure:
  # lib/** + examples/** (the same mapping as tools/dist_verify.sh).
  def source_tree_sha256(top)
    files = Dir.chdir(top) do
      Dir.glob("{lib,examples}/**/*", File::FNM_DOTMATCH)
         .select { |rel| (File.lstat(rel).file? rescue false) }
         .sort
    end
    listing = files.map do |rel|
      "#{sha256_file(File.join(top, rel))}  #{rel}\n"
    end.join
    Digest::SHA256.hexdigest(listing)
  end

  PACKAGE_SERVER_ARGUMENT_MARKER = " examples/stdio_server.rb"
  SINGLE_LETTER_PATH_OPTIONS = %w[I L B F D U o l x M T J].freeze
  HOST_ABSOLUTE_EMBEDDED_PATTERN = %r@
    (?:\A|[^A-Za-z0-9._-])
    (?:
      /(?!/)
      | [A-Za-z]:[\\/]
      | \$(?:\{HOME\}|HOME)(?:[\\/]|\z)
      | ~[A-Za-z0-9._-]*(?:[\\/]|\z)
      | %USERPROFILE%(?:[\\/]|\z)
    )
  @xi

  # Inside a single pre-marker compiler path token, a delimiter character
  # (=, :, @) immediately followed by a path separator starts another
  # absolute path and fails closed, except the narrow documented
  # directory-name allowance for the tools=/bin/<compiler> positive case.
  # Legitimate @scope/ and similar delimiter-named segments without an
  # immediately following path separator remain accepted.
  COMPILER_DELIMITER_SEPARATOR_PATTERN = %r{[=:@]([\\/])}
  ALLOWED_DELIMITER_COMPILER_PATH_PATTERN = %r{\Abin/(?!\.+\z)[A-Za-z0-9._-]+\z}
  PREFIX_EMBEDDED_ABSOLUTE_PATTERN = %r@
    (?<![A-Za-z0-9._-])
    (?:
      [A-Za-z]:[\\/]
      | \$(?:\{HOME\}|HOME)(?:[\\/]|\z)
      | ~[A-Za-z0-9._-]*(?:[\\/]|\z)
      | %USERPROFILE%(?:[\\/]|\z)
      | \\\\
    )
  @xi

  def host_path_prefix?(value)
    return false unless value.is_a?(String)
    value.start_with?("/") ||
      value.start_with?("\\\\") ||
      value.match?(/\A[A-Za-z]:[\\\/]/) ||
      value.match?(/\A(?:\$(?:\{HOME\}|HOME)|~[A-Za-z0-9._-]*|%USERPROFILE%)(?:[\\\/]|\z)/i)
  end

  def unquote_token(value)
    text = value.to_s
    if text.length >= 2
      if (text.start_with?('"') && text.end_with?('"')) ||
         (text.start_with?("'") && text.end_with?("'"))
        return text[1...-1]
      end
    end
    text
  end

  def host_absolute_segments?(value)
    text = unquote_token(value.to_s)
    return true if host_path_prefix?(text)
    return true if text.match?(HOST_ABSOLUTE_EMBEDDED_PATTERN)
    i = 0
    while i < text.length
      if "=,;:".include?(text[i])
        rest = text[(i + 1)..].to_s
        return true if host_absolute_segments?(rest)
      end
      i += 1
    end
    false
  end

  def host_absolute_token?(token)
    text = unquote_token(token)
    return true if host_absolute_segments?(text)
    if text.start_with?("--")
      remainder = text.sub(/\A--[A-Za-z0-9-]+/, "")
      return true if remainder != text && host_absolute_segments?(remainder)
    elsif text.start_with?("-")
      rest = text[1..].to_s
      if SINGLE_LETTER_PATH_OPTIONS.include?(rest[0].to_s)
        remainder = rest[1..].to_s
        return true if host_absolute_segments?(remainder)
      else
        remainder = rest.sub(/\A[A-Za-z0-9-]+/, "")
        return true if remainder != rest && host_absolute_segments?(remainder)
      end
    end
    false
  end

  def host_absolute_path?(text)
    text.is_a?(String) && text.split(/\s+/).any? { |token| host_absolute_token?(token) }
  end

  def shell_arguments(arguments)
    Shellwords.shellsplit(arguments)
  rescue ArgumentError => e
    fail!("packaged manifest build_command has invalid shell quoting: #{e.message}")
  end

  # Package manifests may record the compiler's absolute path (e.g. a CI
  # HOME or toolchain prefix, possibly containing spaces). Release
  # manifests are published assets, so normalize only the compiler
  # prefix to its portable basename and fail closed if any
  # absolute/home path remains in the fixed server arguments.
  def embedded_host_prefix_in_compiler_token?(prefix)
    prefix.enum_for(:scan, PREFIX_EMBEDDED_ABSOLUTE_PATTERN)
          .map { Regexp.last_match.begin(0) }
          .any? { |offset| offset > 0 }
  end

  def delimiter_prefixed_path_in_compiler_token?(prefix)
    prefix.enum_for(:scan, COMPILER_DELIMITER_SEPARATOR_PATTERN).any? do
      match = Regexp.last_match
      separator = match[1]
      suffix = prefix[match.end(0)..].to_s
      !(separator == "/" && suffix.match?(ALLOWED_DELIMITER_COMPILER_PATH_PATTERN))
    end
  end

  def multiple_host_path_starts?(prefix)
    embedded_host_prefix_in_compiler_token?(prefix) ||
      delimiter_prefixed_path_in_compiler_token?(prefix)
  end

  def unsafe_compiler_prefix_segments?(prefix)
    body = prefix
    # Preserve a Windows drive designator while examining the rest of
    # the path for empty/dot/dot-dot segments, including segments after
    # embedded separators (=, :, @) and delimiter-adjacent path starts.
    body = body[2..].to_s if body.match?(/\A[A-Za-z]:[\\\/]/)
    if body.start_with?("\\\\") || body.start_with?("//")
      body = body[2..].to_s
    elsif body.start_with?("/", "\\")
      body = body[1..].to_s
    end
    if body.split(%r{[\\/]}, -1).any? { |segment| segment.empty? || segment == "." || segment == ".." }
      return true
    end
    # Delimiter characters are valid inside directory names (for example
    # @scope or tools=); only reject them when they are immediately
    # followed by a . or .. traversal segment.
    body.match?(%r{(?:[:@=])(?:\.|\.\.)(?=[\\/]|\z)})
  end

  def normalize_compiler_prefix(prefix, raw_prefix)
    if prefix.start_with?("-")
      fail!("packaged manifest build_command compiler prefix starts with an option: #{raw_prefix.inspect}")
    end
    if prefix.match?(/\s/)
      unless host_path_prefix?(prefix)
        fail!("packaged manifest build_command compiler prefix contains whitespace but is not a host-absolute path: #{raw_prefix.inspect}")
      end
      tokens = prefix.split(/\s+/)
      tokens[1..].to_a.each do |token|
        if token.start_with?("-") || host_path_prefix?(token) ||
           host_absolute_token?(token) || !token.match?(%r{[\\/]})
          fail!("packaged manifest build_command compiler prefix contains extra/unsafe token #{token.inspect}: #{raw_prefix.inspect}")
        end
      end
    elsif host_absolute_path?(prefix) && !host_path_prefix?(prefix)
      fail!("packaged manifest build_command compiler prefix is not a single compiler path: #{raw_prefix.inspect}")
    end
    if host_absolute_path?(prefix)
      if multiple_host_path_starts?(prefix)
        fail!("packaged manifest build_command compiler prefix contains multiple host-absolute paths: #{raw_prefix.inspect}")
      end
      if unsafe_compiler_prefix_segments?(prefix)
        fail!("packaged manifest build_command compiler prefix contains unsafe path segment: #{raw_prefix.inspect}")
      end
      name = prefix.split(%r{[\\/]}).reject(&:empty?).last
      if name.nil? || name.empty? || name == "~" || name == "." || name == ".." ||
         name.start_with?("-") || name.start_with?("$") || name.start_with?("%") ||
         !name.match?(/\A[A-Za-z0-9._-]+\z/)
        fail!("packaged manifest build_command compiler token #{raw_prefix.inspect} has no portable basename")
      end
      name
    else
      prefix
    end
  end

  def portable_build_command(command)
    text = command.to_s.strip
    fail!("packaged manifest build_command is empty") if text.empty?
    marker_index = text.rindex(PACKAGE_SERVER_ARGUMENT_MARKER)
    if marker_index.nil? || marker_index <= 0
      fail!("packaged manifest build_command has unrecognized argument shape: #{text.inspect}")
    end
    raw_prefix = text[0...marker_index].strip
    arguments = text[(marker_index + 1)..].to_s.strip
    if raw_prefix.empty? || arguments.empty? ||
       !arguments.start_with?("examples/stdio_server.rb")
      fail!("packaged manifest build_command has unrecognized argument shape: #{text.inspect}")
    end
    argument_tokens = shell_arguments(arguments)
    prefix = raw_prefix
    if prefix.length >= 2
      if (prefix.start_with?('"') && prefix.end_with?('"')) ||
         (prefix.start_with?("'") && prefix.end_with?("'"))
        prefix = prefix[1...-1]
      end
    end
    if prefix.include?('"') || prefix.include?("'")
      fail!("packaged manifest build_command compiler prefix has unbalanced quote: #{raw_prefix.inspect}")
    end
    portable_bin = normalize_compiler_prefix(prefix, raw_prefix)
    if argument_tokens.any? { |token| host_absolute_token?(token) }
      fail!("packaged manifest build_command contains a host-absolute path outside the compiler prefix: #{text.inspect}")
    end
    "#{portable_bin} #{arguments}"
  end

  # Inspect one extracted candidate archive through the same package
  # manifest and approved-notice gates used by distribution verification.
  # Returns the extracted identity needed to emit/bind a candidate
  # manifest. Never executes the packaged binary.
  def inspect_package_archive(tarball:, name:, version:, target:, repo:, expected_commit:)
    spec = TARGETS[target]
    fail!("unknown target #{target.inspect}") if spec.nil?
    fail!("archive #{tarball} absent") unless File.file?(tarball)
    expected = expected_artifact_name(version, target)
    unless name == expected
      fail!("artifact name #{name.inspect} != expected #{expected.inspect} — wrong version/platform")
    end
    top_expected = File.basename(expected, ".tar.gz")
    pins_path = File.join(repo, "docs", "pins", "toolchain.json")

    Dir.mktmpdir("release-build-extract-") do |dir|
      safe_extract(tarball, dir, top_expected)
      entries = Dir.children(dir)
      unless entries.size == 1 && File.directory?(File.join(dir, entries.first)) && !File.symlink?(File.join(dir, entries.first))
        fail!("non-canonical package layout: expected exactly one top-level directory")
      end
      top = File.join(dir, entries.first)
      fail!("top-level directory #{entries.first.inspect} != #{top_expected.inspect}") unless entries.first == top_expected
      plain_entries!(top)

      bin = File.join(top, "bin", "mcp-example-server")
      fail!("extracted package missing executable bin/mcp-example-server") unless File.file?(bin) && File.executable?(bin)
      manifest_path = File.join(top, "manifest.json")
      fail!("extracted package missing manifest.json") unless File.file?(manifest_path)
      manifest = read_json(manifest_path, "package manifest")
      bin_sha = sha256_file(bin)
      bin_bytes = File.size(bin)
      tree_sha = source_tree_sha256(top)
      actual_name = File.basename(expected, ".tar.gz")

      check_out, check_err, check_status = Open3.capture3(
        RbConfig.ruby, File.expand_path("dist_manifest_check.rb", __dir__),
        "--package-manifest", manifest_path,
        "--artifact-name", actual_name,
        "--binary-sha256", bin_sha,
        "--source-tree-sha256", tree_sha,
        "--os", spec["os"],
        "--arch", spec["arch"],
        "--pins", pins_path,
        "--expected-version", version,
        "--expected-commit", expected_commit
      )
      unless check_status.success?
        detail = (check_err + check_out).lines.last&.strip || "package manifest binding failed"
        fail!(detail.sub(/\Adist-manifest-check: FAIL - /, ""))
      end

      checker = Checker.new
      checker.check_package(top)
      unless checker.failures.empty?
        fail!("approved notice inventory failed: #{checker.failures.join('; ')}")
      end

      {
        "package_manifest" => manifest,
        "binary_sha256" => bin_sha,
        "binary_bytes" => bin_bytes,
        "source_tree_sha256" => tree_sha,
        "source_git_commit" => manifest.dig("source", "git_commit").to_s,
        "build_command" => portable_build_command(manifest.dig("toolchain", "compile_command"))
      }
    end
  end

  def write_atomic(path, content)
    FileUtils.mkdir_p(File.dirname(File.expand_path(path)))
    tmp = "#{path}.tmp.#{Process.pid}"
    File.write(tmp, content)
    File.rename(tmp, path)
  ensure
    FileUtils.rm_f(tmp) if defined?(tmp) && tmp && File.exist?(tmp)
  end

  def validate_cli_inputs(repo:, version:, tag:, source_commit:, ignore_existing_tag: false)
    validate_common_inputs(repo: repo, version: version, tag: tag,
                           source_commit: source_commit,
                           ignore_existing_tag: ignore_existing_tag)
  end

  def build_candidate_manifest(repo:, tarball:, version:, tag:, source_commit:, target:, out:, checksums_out: nil, require_tag: false, ignore_existing_tag: false)
    root = File.expand_path(repo)
    inputs = validate_common_inputs(repo: root,
                                    version: version, tag: tag,
                                    source_commit: source_commit, target: target,
                                    require_tag: require_tag,
                                    ignore_existing_tag: ignore_existing_tag)
    tarball_abs = File.expand_path(tarball)
    fail!("archive #{tarball_abs} absent") unless File.file?(tarball_abs)
    expected = expected_artifact_name(version, target)
    actual_name = File.basename(tarball_abs)
    unless actual_name == expected
      fail!("artifact name #{actual_name.inspect} != expected #{expected.inspect} — wrong version/platform")
    end

    tar_sha_before = sha256_file(tarball_abs)
    tar_bytes = File.size(tarball_abs)
    info = inspect_package_archive(
      tarball: tarball_abs, name: actual_name, version: version,
      target: target, repo: root, expected_commit: source_commit
    )
    tar_sha_after = sha256_file(tarball_abs)
    unless tar_sha_before == tar_sha_after && File.size(tarball_abs) == tar_bytes
      fail!("archive changed while reading: before #{tar_sha_before} after #{tar_sha_after}")
    end
    unless info["source_git_commit"] == source_commit
      fail!("package source commit #{info['source_git_commit']} != reviewed commit #{source_commit}")
    end
    repo_tree = M3Readiness.source_tree_digest(root)
    unless info["source_tree_sha256"] == repo_tree
      fail!("package source tree #{info['source_tree_sha256']} != checkout source tree #{repo_tree} — stale or substituted source")
    end

    spec = TARGETS[target]
    doc = {
      "schema" => DistCandidate::SCHEMA,
      "kind" => "candidate",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "platform" => { "system" => spec["system"], "machine" => spec["machine"] },
      "version" => version,
      "pins" => inputs["pins"],
      "build_command" => info["build_command"],
      "source_git_commit" => source_commit,
      "artifact_source_git_commit" => info["source_git_commit"],
      "artifact_source_tree_sha256" => info["source_tree_sha256"],
      "artifact" => {
        "tarball" => actual_name,
        "tarball_sha256" => tar_sha_before,
        "tarball_bytes" => tar_bytes,
        "binary_sha256" => info["binary_sha256"],
        "binary_bytes" => info["binary_bytes"]
      }
    }
    begin
      DistCandidate.validate_structure(doc, "release candidate manifest")
    rescue DistCandidate::Error => e
      fail!(e.message)
    end
    write_atomic(out, JSON.pretty_generate(doc) + "\n")
    if checksums_out
      write_atomic(checksums_out, "#{tar_sha_before}  #{actual_name}\n")
    end
    {
      "manifest" => doc,
      "tarball_sha256" => tar_sha_before,
      "tarball_bytes" => tar_bytes,
      "binary_sha256" => info["binary_sha256"],
      "artifact" => actual_name
    }
  end

  def parse_args(argv)
    opts = {
      repo: File.expand_path("..", __dir__), version: nil, tag: nil,
      source_commit: nil, target: nil, tarball: nil, out: nil,
      checksums_out: nil, validate_only: false, require_tag: false,
      allow_existing_tag_mismatch: false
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
      else
        raise ArgumentError, "unknown argument #{arg}"
      end
    end
    opts
  end

  def remove_stale_file!(path)
    return if path.nil? || path.empty?
    File.unlink(path)
  rescue Errno::ENOENT
    nil
  rescue SystemCallError => e
    fail!("cannot remove stale output #{path}: #{e.message}")
  end

  def cleanup_outputs!(opts)
    first_error = nil
    return unless opts
    [opts[:out], opts[:checksums_out]].compact.each do |path|
      begin
        remove_stale_file!(path)
      rescue Error => e
        first_error ||= e
      end
    end
    raise first_error if first_error
  end

  def clear_stale_outputs_from_argv(argv)
    first_error = nil
    i = 0
    while i < argv.length
      arg = argv[i]
      if CLI_FLAG_ONLY.key?(arg)
        i += 1
      elsif CLI_VALUE_FLAGS.key?(arg)
        value = argv[i + 1]
        break if value.nil? || value.empty? || value.start_with?("--")
        if arg == "--out" || arg == "--checksums-out"
          begin
            remove_stale_file!(value)
          rescue Error => e
            first_error ||= e
          end
        end
        i += 2
      else
        break
      end
    end
    raise first_error if first_error
  end

  def run_cli(argv)
    clear_stale_outputs_from_argv(argv)
    opts = parse_args(argv)
    cleanup_outputs!(opts)
    %i[version tag source_commit].each do |key|
      raise ArgumentError, "--#{key.to_s.tr('_', '-')} is required" if opts[key].nil?
    end
    if opts[:validate_only]
      inputs = validate_cli_inputs(repo: opts[:repo], version: opts[:version],
                                   tag: opts[:tag], source_commit: opts[:source_commit],
                                   ignore_existing_tag: opts[:allow_existing_tag_mismatch] == true)
      puts "release-build: PASS (inputs commit #{inputs['source_commit'][0, 12]}, version #{inputs['version']}, tag #{inputs['tag']})"
      return 0
    end
    %i[target tarball out].each do |key|
      raise ArgumentError, "--#{key.to_s.tr('_', '-')} is required" if opts[key].nil?
    end
    result = build_candidate_manifest(
      repo: opts[:repo], tarball: opts[:tarball], version: opts[:version],
      tag: opts[:tag], source_commit: opts[:source_commit],
      target: opts[:target], out: opts[:out],
      checksums_out: opts[:checksums_out], require_tag: opts[:require_tag],
      ignore_existing_tag: opts[:allow_existing_tag_mismatch] == true
    )
    puts "release-build: PASS (#{result['artifact']} tarball #{result['tarball_sha256'][0, 12]}…; candidate manifest #{opts[:out]})"
    0
  rescue ArgumentError => e
    cleanup_error = begin
      cleanup_outputs!(opts) if defined?(opts) && opts
      nil
    rescue Error => ce
      ce
    end
    message = if cleanup_error && cleanup_error.message != e.message
                "#{e.message}; cleanup failed: #{cleanup_error.message}"
              else
                e.message
              end
    warn "release-build: FAIL - #{message}"
    2
  rescue Error, DistCandidate::Error => e
    cleanup_error = begin
      cleanup_outputs!(opts) if defined?(opts) && opts
      nil
    rescue Error => ce
      ce
    end
    message = if cleanup_error && cleanup_error.message != e.message
                "#{e.message}; cleanup failed: #{cleanup_error.message}"
              else
                e.message
              end
    warn "release-build: FAIL - #{message}"
    1
  end
end

if __FILE__ == $PROGRAM_NAME
  exit ReleaseBuild.run_cli(ARGV.dup)
end
