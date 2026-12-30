# frozen_string_literal: true

# ruby-mcp RubyGem specification (issue #104).
#
# The package file list is an explicit, deterministic allowlist in
# packaging/gem_files.txt — never a repository glob. The version is read
# from the single authoritative source lib/ruby_mcp/version.rb without
# loading application code. Public documentation, license/notice texts
# and the pure-Ruby library source are packaged; tests, probes,
# experiments, internal tooling, audit material, generated binaries,
# build caches and credentials are excluded.

version_source = File.expand_path("lib/ruby_mcp/version.rb", __dir__)
version_match = File.read(version_source).match(/^[[:space:]]*VERSION = "([^"]+)"[[:space:]]*$/)
raise "ruby-mcp.gemspec: cannot read RubyMCP::VERSION from #{version_source}" unless version_match

allowlist_path = File.expand_path("packaging/gem_files.txt", __dir__)
allowlist = File.readlines(allowlist_path, chomp: true)
                  .map(&:strip)
                  .reject { |line| line.empty? || line.start_with?("#") }

FORBIDDEN_PACKAGE_PREFIXES = %w[
  .gem/ .github/ .git/ .tmp/ Gemfile build/ docs/decisions/ docs/pins/
  docs/results/ experiments/ packaging/ probes/ test/ tools/ vendor/
].freeze
FORBIDDEN_PACKAGE_BASENAMES = %w[
  .env .gem .git .netrc .ruby-version Gemfile Gemfile.lock
  ruby-mcp.gemspec
].freeze
FORBIDDEN_PACKAGE_SUFFIXES = %w[.a .gem .o .pem .so .dylib .pyc .key].freeze

unless allowlist == allowlist.sort.uniq
  raise "ruby-mcp.gemspec: packaging/gem_files.txt must be sorted and unique"
end

allowlist.each do |rel|
  if rel.empty? || rel.start_with?("/") || rel.include?("\\") || rel.include?("..") ||
     rel.split("/").any? { |segment| segment.empty? || segment == "." || segment == ".." }
    raise "ruby-mcp.gemspec: unsafe allowlist entry #{rel.inspect}"
  end
  normalized_rel = rel.downcase
  if FORBIDDEN_PACKAGE_PREFIXES.any? { |prefix| normalized_rel.start_with?(prefix.downcase) } ||
     normalized_rel.split("/").any? do |segment|
       FORBIDDEN_PACKAGE_BASENAMES.any? { |name| segment == name.downcase } ||
         segment.start_with?(".env.")
     end ||
     FORBIDDEN_PACKAGE_SUFFIXES.any? { |suffix| normalized_rel.end_with?(suffix.downcase) }
    raise "ruby-mcp.gemspec: forbidden package allowlist entry #{rel.inspect}"
  end
  path = File.join(__dir__, rel)
  unless File.file?(path) && !File.symlink?(path)
    raise "ruby-mcp.gemspec: allowlisted package file missing or non-regular: #{rel}"
  end
end

library_files = Dir.glob("lib/**/*.rb", base: __dir__).sort
allowed_library_files = allowlist.select { |rel| rel.start_with?("lib/") }
unless allowed_library_files == library_files
  missing = library_files - allowed_library_files
  extra = allowed_library_files - library_files
  raise "ruby-mcp.gemspec: packaging/gem_files.txt lib/ mismatch (missing=#{missing.inspect}, extra=#{extra.inspect})"
end

required_notice_files = %w[
  LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.md CHANGELOG.md
  SECURITY.md docs/api-reference.md docs/licensing.md
  licenses/spinel-MIT.txt licenses/mruby-MIT.txt licenses/ruby-json-COPYING.txt
  licenses/ruby-json-BSDL.txt licenses/ruby-json-LEGAL.txt
]
required_notice_files.each do |rel|
  raise "ruby-mcp.gemspec: required package file missing from allowlist: #{rel}" unless allowlist.include?(rel)
end

Gem::Specification.new do |spec|
  spec.name = "ruby-mcp"
  spec.version = version_match[1]
  spec.authors = ["TTBC"]
  spec.summary = "Independent MCP 2025-11-25 stdio tools server library for Ruby"
  spec.description =
    "An independent, pure-Ruby implementation of the MCP 2025-11-25 stdio " \
    "tools server protocol with static tool registration, bounded JSON " \
    "Schema validation and zero external runtime gem dependencies. This is " \
    "not the official Model Context Protocol Ruby SDK and is not affiliated " \
    "with or endorsed by the MCP project."
  spec.homepage = "https://github.com/ttbc-dev/ruby-mcp"
  spec.licenses = ["MIT", "Apache-2.0"]
  spec.required_ruby_version = ">= 3.4"
  spec.require_paths = ["lib"]
  spec.files = allowlist
  spec.metadata = {
    "source_code_uri" => "https://github.com/ttbc-dev/ruby-mcp",
    "changelog_uri" => "https://github.com/ttbc-dev/ruby-mcp/blob/main/CHANGELOG.md",
    "documentation_uri" => "https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/api-reference.md",
    "bug_tracker_uri" => "https://github.com/ttbc-dev/ruby-mcp/issues",
    "security_policy_uri" => "https://github.com/ttbc-dev/ruby-mcp/blob/main/SECURITY.md",
    "rubygems_mfa_required" => "true",
    "allowed_push_host" => "https://rubygems.org"
  }
  # No runtime or development gem dependencies: the library uses only the
  # Ruby standard library `json` default gem (see docs/api-reference.md).
end
