#!/usr/bin/env ruby
# frozen_string_literal: true

# Gem packaging positive and fail-closed negative controls (issue #104).
# Drives the real tools/gem_package.rb build/verify path against a scratch
# git fixture built from the current allowlisted public files and a
# fabricated .gem for unexpected-file checks. Plain-Ruby assertions; no
# network, credentials or RubyGems.org access.
#
# Prints "gem_packaging_test: PASS" only when every control holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
TOOL = File.join(ROOT, "tools", "gem_package.rb")
RUBY_BIN = RbConfig.ruby
GEM_BIN = File.join(File.dirname(RUBY_BIN), "gem")
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_tool(*args, chdir: ROOT)
  Open3.capture3({ "RUBY" => RUBY_BIN }, RUBY_BIN, TOOL, *args, chdir: chdir)
end

def run_gem_build(dir, out)
  Open3.capture3({ "RUBYOPT" => nil, "RUBYLIB" => nil },
                 RUBY_BIN, GEM_BIN, "build", "ruby-mcp.gemspec", "--output", out,
                 chdir: dir)
end

def copy_file(rel, dest_root)
  src = File.join(ROOT, rel)
  dest = File.join(dest_root, rel)
  FileUtils.mkdir_p(File.dirname(dest))
  FileUtils.cp(src, dest)
end

def create_fixture(dir, version: "0.0.0")
  repo = File.join(dir, "repo")
  allowlist = File.readlines(File.join(ROOT, "packaging/gem_files.txt"), chomp: true)
                  .map(&:strip).reject(&:empty?)
  allowlist.each { |rel| copy_file(rel, repo) }
  copy_file("packaging/gem_files.txt", repo)
  copy_file("ruby-mcp.gemspec", repo)
  copy_file("docs/pins/toolchain.json", repo)
  %w[
    examples/stdio_server.rb
    examples/stdio_server/session.jsonl
  ].each { |rel| copy_file(rel, repo) }
  Dir.glob(File.join(ROOT, "examples/stdio_server/tools/*.rb")).each do |src|
    dest = File.join(repo, "examples/stdio_server/tools", File.basename(src))
    FileUtils.mkdir_p(File.dirname(dest))
    FileUtils.cp(src, dest)
  end
  File.write(File.join(repo, "lib/ruby_mcp/version.rb"),
             "module RubyMCP\n  VERSION = \"#{version}\"\nend\n")
  git = ->(*args) do
    Open3.capture3("git", "-C", repo, "-c", "user.email=t@example.com",
                   "-c", "user.name=t", "-c", "commit.gpgsign=false", *args)
  end
  raise "fixture git init failed" unless git.call("init", "-q")[2].success?
  raise "fixture git add failed" unless git.call("add", "-A")[2].success?
  raise "fixture git commit failed" unless git.call("commit", "-q", "-m", "fixture")[2].success?
  commit = git.call("rev-parse", "HEAD")[0].strip
  raise "fixture tag failed" unless git.call("tag", "v#{version}", commit)[2].success?
  { repo: repo, commit: commit, version: version }
end

def commit_and_retag(repo, version)
  git = lambda do |*args|
    Open3.capture3("git", "-C", repo, "-c", "user.email=t@example.com",
                   "-c", "user.name=t", "-c", "commit.gpgsign=false", *args)
  end
  raise "git add failed" unless git.call("add", "-A")[2].success?
  raise "git commit failed" unless git.call("commit", "-q", "-m", "negative fixture")[2].success?
  commit = git.call("rev-parse", "HEAD")[0].strip
  raise "git tag failed" unless git.call("tag", "-f", "v#{version}", commit)[2].success?
  commit
end

def clone_dir(src, dest)
  FileUtils.mkdir_p(dest)
  Dir.children(src).each do |child|
    FileUtils.cp_r(File.join(src, child), File.join(dest, child))
  end
  dest
end

Dir.mktmpdir("gem-packaging-test") do |tmp|
  fx = create_fixture(tmp)
  repo = fx[:repo]
  out_dir = File.join(tmp, "out")
  out, err, st = run_tool(
    "build", "--repo", repo, "--out", out_dir,
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", fx[:commit]
  )
  gem_path = File.join(out_dir, "ruby-mcp-#{fx[:version]}.gem")
  manifest_path = File.join(out_dir, "ruby-mcp-#{fx[:version]}.manifest.json")
  report("positive build emits gem and manifest from clean fixture",
         st.success? && File.file?(gem_path) && File.file?(manifest_path),
         (err + out).lines.first&.strip)

  manifest = File.file?(manifest_path) ? JSON.parse(File.read(manifest_path)) : nil
  gem_sha = File.file?(gem_path) ? Digest::SHA256.file(gem_path).hexdigest : nil
  report("manifest binds exact gem name/version/digest/source/pins",
         manifest.is_a?(Hash) &&
         manifest["schema"] == "ruby-mcp-gem-manifest/1" &&
         manifest["kind"] == "candidate" &&
         manifest.dig("artifact", "name") == "ruby-mcp" &&
         manifest.dig("artifact", "version") == fx[:version] &&
         manifest.dig("artifact", "filename") == "ruby-mcp-#{fx[:version]}.gem" &&
         manifest.dig("artifact", "sha256") == gem_sha &&
         manifest.dig("artifact", "bytes") == File.size(gem_path) &&
         manifest.dig("source", "git_commit") == fx[:commit] &&
         manifest.dig("source", "source_tree_sha256").to_s.match?(/\A[0-9a-f]{64}\z/) &&
         manifest.dig("source", "allowlist_sha256") ==
           Digest::SHA256.file(File.join(repo, "packaging/gem_files.txt")).hexdigest &&
         manifest["pins"].is_a?(Hash) && manifest["pins"].size == 5,
         manifest.inspect[0, 120])

  report("gemspec metadata is exact: name, version, lib path, Ruby floor, dual license, TTBC, metadata, zero deps",
         manifest.is_a?(Hash) &&
         manifest.dig("gemspec", "name") == "ruby-mcp" &&
         manifest.dig("gemspec", "version") == fx[:version] &&
         manifest.dig("gemspec", "platform") == "ruby" &&
         manifest.dig("gemspec", "require_paths") == ["lib"] &&
         manifest.dig("gemspec", "required_ruby_version") == ">= 3.4" &&
         manifest.dig("gemspec", "licenses").sort == %w[Apache-2.0 MIT] &&
         manifest.dig("gemspec", "authors") == ["TTBC"] &&
         manifest.dig("gemspec", "homepage") == "https://github.com/ttbc-dev/ruby-mcp" &&
         manifest.dig("gemspec", "runtime_dependencies") == [] &&
         manifest.dig("gemspec", "development_dependencies") == [] &&
         %w[source_code_uri changelog_uri documentation_uri bug_tracker_uri security_policy_uri rubygems_mfa_required allowed_push_host].all? do |key|
           manifest.dig("gemspec", "metadata", key).is_a?(String) && !manifest.dig("gemspec", "metadata", key).empty?
         end &&
         manifest.dig("gemspec", "metadata", "rubygems_mfa_required") == "true" &&
         manifest.dig("gemspec", "metadata", "allowed_push_host") == "https://rubygems.org")

  files = manifest.is_a?(Hash) ? manifest["files"].map { |f| f["path"] } : []
  allowlist = File.readlines(File.join(repo, "packaging/gem_files.txt"), chomp: true)
                  .map(&:strip).reject(&:empty?)
  report("allowlist packaging contains public library/docs/licenses and excludes tests/probes/tools/private material",
         files == allowlist &&
         files.include?("lib/ruby_mcp.rb") &&
         %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.md CHANGELOG.md SECURITY.md
            docs/api-reference.md docs/licensing.md].all? { |f| files.include?(f) } &&
         !files.include?("docs/provenance-audit.md") &&
         %w[licenses/spinel-MIT.txt licenses/mruby-MIT.txt licenses/ruby-json-COPYING.txt
            licenses/ruby-json-BSDL.txt licenses/ruby-json-LEGAL.txt].all? { |f| files.include?(f) } &&
         files.none? { |f| f.start_with?("test/", "probes/", "experiments/", "tools/", "packaging/", ".github/", "docs/results/") } &&
         files.none? { |f| f.end_with?(".gem", ".o", ".a", ".so", ".dylib") },
         files.join(","))

  out, err, st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--source-commit", fx[:commit], "--manifest", manifest_path,
    "--sha256", gem_sha.to_s
  )
  report("verify accepts exact built gem against manifest/source/digest",
         st.success? && out.include?("gem-package: PASS"), (err + out).lines.first&.strip)

  # Negative controls -------------------------------------------------
  _o, err, st = run_tool("verify", gem_path, "--repo", repo, "--version", "9.9.9")
  report("version mismatch rejected by verify",
         !st.success? && err.include?("!= repository RubyMCP::VERSION"), err.lines.first&.strip)

  version_repo = clone_dir(repo, File.join(tmp, "version-repo"))
  File.write(File.join(version_repo, "lib/ruby_mcp/version.rb"),
             "module RubyMCP\n  VERSION = \"1.2.3\"\nend\n")
  _o, err, st = run_tool("verify", gem_path, "--repo", version_repo, "--version", fx[:version])
  report("verify rejects gem version that differs from repository RubyMCP::VERSION",
         !st.success? && err.include?("repository RubyMCP::VERSION 1.2.3"),
         err.lines.first&.strip)

  dirty = clone_dir(repo, File.join(tmp, "dirty-repo"))
  File.write(File.join(dirty, "lib/ruby_mcp.rb"), "# dirty\n")
  dirty_out = File.join(tmp, "dirty-out")
  FileUtils.mkdir_p(dirty_out)
  stale_gem = File.join(dirty_out, "ruby-mcp-#{fx[:version]}.gem")
  stale_manifest = File.join(dirty_out, "ruby-mcp-#{fx[:version]}.manifest.json")
  File.write(stale_gem, "stale gem\n")
  File.write(stale_manifest, "{\"stale\":true}\n")
  _o, err, st = run_tool(
    "build", "--repo", dirty, "--out", dirty_out,
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", fx[:commit]
  )
  report("dirty checkout rejected by build and removes stale gem/manifest outputs",
         !st.success? && err.include?("dirty git tree") &&
         !File.exist?(stale_gem) && !File.exist?(stale_manifest),
         err.lines.first&.strip)

  mismatch_out = File.join(tmp, "mismatch-out")
  FileUtils.mkdir_p(mismatch_out)
  stale_mismatch_gem = File.join(mismatch_out, "ruby-mcp-9.9.9.gem")
  stale_mismatch_manifest = File.join(mismatch_out, "ruby-mcp-9.9.9.manifest.json")
  File.write(stale_mismatch_gem, "stale\n")
  File.write(stale_mismatch_manifest, "{\"stale\":true}\n")
  _o, err, st = run_tool(
    "build", "--repo", repo, "--out", mismatch_out,
    "--version", "9.9.9", "--tag", "v9.9.9", "--source-commit", fx[:commit]
  )
  report("version/tag mismatch rejected early and removes stale gem/manifest outputs",
         !st.success? && !File.exist?(stale_mismatch_gem) && !File.exist?(stale_mismatch_manifest),
         err.lines.first&.strip)

  _o, err, st = run_tool("verify", gem_path, "--repo", repo, "--version", fx[:version],
                         "--sha256", "0" * 64)
  report("wrong expected SHA256 rejected",
         !st.success? && err.include?("!= expected"), err.lines.first&.strip)

  tampered_gem = File.join(tmp, "tampered.gem")
  FileUtils.cp(gem_path, tampered_gem)
  File.truncate(tampered_gem, File.size(tampered_gem) / 2)
  _o, err, st = run_tool("verify", tampered_gem, "--repo", repo, "--version", fx[:version])
  report("tampered gem digest/package rejected by verify",
         !st.success?, err.lines.first&.strip)
  _o, err, st = run_tool("verify", gem_path, "--repo", repo, "--version", fx[:version],
                         "--sha256", "f" * 64)
  report("tampered bytes with mismatched expected digest rejected",
         !st.success? && err.include?("!= expected"), err.lines.first&.strip)

  mutated_repo = clone_dir(repo, File.join(tmp, "mutated-repo"))
  File.write(File.join(mutated_repo, "README.md"),
             File.read(File.join(mutated_repo, "README.md")) + "\nmutated\n")
  _o, err, st = run_tool("verify", gem_path, "--repo", mutated_repo, "--version", fx[:version])
  report("content drift between gem and approved repository rejected",
         !st.success? && err.include?("differs from approved repository file README.md"),
         err.lines.first&.strip)

  notice_repo = clone_dir(repo, File.join(tmp, "notice-repo"))
  File.write(File.join(notice_repo, "LICENSE-MIT"),
             File.read(File.join(notice_repo, "LICENSE-MIT")) + "\nmutated notice\n")
  _o, err, st = run_tool("verify", gem_path, "--repo", notice_repo, "--version", fx[:version])
  report("mutated license/notice rejected",
         !st.success? && (err.include?("LICENSE-MIT") || err.include?("differs")),
         err.lines.first&.strip)

  bad_manifest = File.join(tmp, "bad-manifest.json")
  mutated_manifest = JSON.parse(File.read(manifest_path))
  mutated_manifest["artifact"]["version"] = "9.9.9"
  File.write(bad_manifest, JSON.pretty_generate(mutated_manifest) + "\n")
  _o, err, st = run_tool("verify", gem_path, "--repo", repo, "--version", fx[:version],
                         "--manifest", bad_manifest)
  report("manifest version/digest substitution rejected",
         !st.success? && err.include?("gem manifest"), err.lines.first&.strip)

  # Dependency metadata mismatch: externally built gem with a runtime dep.
  dep_dir = clone_dir(repo, File.join(tmp, "dep-repo"))
  gemspec = File.read(File.join(dep_dir, "ruby-mcp.gemspec"))
                .sub('spec.required_ruby_version = ">= 3.4"',
                     "spec.required_ruby_version = \">= 3.4\"\n  spec.add_runtime_dependency \"json\", \">= 2.0\"")
  File.write(File.join(dep_dir, "ruby-mcp.gemspec"), gemspec)
  dep_gem = File.join(tmp, "dep.gem")
  _o, derr, dst = run_gem_build(dep_dir, dep_gem)
  ok = dst.success? && File.file?(dep_gem)
  if ok
    _o, err, st = run_tool("verify", dep_gem, "--repo", repo, "--version", fx[:version])
    ok = !st.success? && err.include?("unexpected runtime dependencies")
  end
  report("dependency metadata mismatch rejected",
         ok, (dst.success? ? err : derr).lines.first&.strip)

  # Unexpected file in an externally built gem.
  extra_dir = clone_dir(repo, File.join(tmp, "extra-repo"))
  extra_allow = allowlist.dup
  extra_allow << "extra.txt"
  extra_allow.sort!
  File.write(File.join(extra_dir, "packaging/gem_files.txt"), extra_allow.join("\n") + "\n")
  File.write(File.join(extra_dir, "extra.txt"), "unexpected\n")
  extra_gem = File.join(tmp, "extra.gem")
  _o, xerr, xst = run_gem_build(extra_dir, extra_gem)
  ok = xst.success? && File.file?(extra_gem)
  if ok
    _o, err, st = run_tool("verify", extra_gem, "--repo", repo, "--version", fx[:version])
    ok = !st.success? && err.include?("unexpected file(s) in built gem: extra.txt")
  end
  report("unexpected file in built gem rejected",
         ok, (xst.success? ? err : xerr).lines.first&.strip)

  # Forbidden allowlist entry (tests/private path) rejected before build.
  forbid_dir = clone_dir(repo, File.join(tmp, "forbid-repo"))
  forbid_allow = allowlist.dup
  forbid_allow << "test/extra_test.rb"
  forbid_allow.sort!
  FileUtils.mkdir_p(File.join(forbid_dir, "test"))
  File.write(File.join(forbid_dir, "test/extra_test.rb"), "# test\n")
  File.write(File.join(forbid_dir, "packaging/gem_files.txt"), forbid_allow.join("\n") + "\n")
  forbid_commit = commit_and_retag(forbid_dir, fx[:version])
  _o, err, st = run_tool(
    "build", "--repo", forbid_dir, "--out", File.join(tmp, "forbid-out"),
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", forbid_commit
  )
  report("forbidden allowlist entry rejected",
         !st.success? && err.include?("forbidden package allowlist entry"), err.lines.first&.strip)

  missing_dir = clone_dir(repo, File.join(tmp, "missing-repo"))
  missing_allow = allowlist.reject { |rel| rel == "LICENSE-MIT" }
  FileUtils.rm_f(File.join(missing_dir, "LICENSE-MIT"))
  File.write(File.join(missing_dir, "packaging/gem_files.txt"), missing_allow.join("\n") + "\n")
  missing_commit = commit_and_retag(missing_dir, fx[:version])
  _o, err, st = run_tool(
    "build", "--repo", missing_dir, "--out", File.join(tmp, "missing-out"),
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", missing_commit
  )
  report("missing required package license rejected",
         !st.success? && err.include?("required package files missing from allowlist: LICENSE-MIT"),
         err.lines.first&.strip)

  # Dangling relative links inside packaged documentation fail closed.
  link_dir = clone_dir(repo, File.join(tmp, "link-repo"))
  File.write(File.join(link_dir, "CHANGELOG.md"),
             File.read(File.join(link_dir, "CHANGELOG.md")) + "\n[missing](docs/not-packaged.md)\n")
  link_commit = commit_and_retag(link_dir, fx[:version])
  _o, err, st = run_tool(
    "build", "--repo", link_dir, "--out", File.join(tmp, "link-out"),
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", link_commit
  )
  report("dangling relative link in packaged doc rejected",
         !st.success? && err.include?("dangling relative link in packaged doc CHANGELOG.md"),
         err.lines.first&.strip)

  # Install verification must accept/fail an explicit expected SHA256.
  _o, err, st = Open3.capture3(
    { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", repo, "--version", fx[:version],
    "--sha256", "0" * 64, chdir: ROOT
  )
  report("gem install verification rejects mismatched --sha256 before install",
         !st.success? && (err + _o).include?("gem sha256"), err.lines.first&.strip)

  # Frozen v0.1.0 release record remains byte-identical.
  v010_notes_sha = Digest::SHA256.file(File.join(ROOT, "docs/release-notes/v0.1.0.md")).hexdigest
  v010_pub_sha = Digest::SHA256.file(File.join(ROOT, "docs/results/2026-12-29-m4-g-release-publication.md")).hexdigest
  report("frozen v0.1.0 release notes and publication record unchanged",
         v010_notes_sha == "0183e3e9a698a0fa10764da2056ac20c0f987278dabed975c518bf193695caf4" &&
         v010_pub_sha == "509f87639886ad713b64915cf190b888ca836ecda9264cd4987a77c9ec660443",
         "#{v010_notes_sha} / #{v010_pub_sha}")

  # Public v0.1.1 docs must retain non-availability disclaimers and never
  # make an unqualified published/available claim.
  disclaimer_markers = ["not published", "not yet published", "not available",
                        "not been performed", "pending maintainer approval",
                        "pending publication", "draft"]
  forbidden_claims = [
    /v0\.1\.1\s+(?:is|has been)\s+(?:published|released|available)/i,
    /ruby-mcp\s+(?:is|has been)\s+(?:published|available)\s+on\s+rubygems/i
  ]
  docs_to_check = %w[README.md CHANGELOG.md docs/installation.md docs/release-notes/v0.1.1.md]
  doc_texts = docs_to_check.to_h { |rel| [rel, File.read(File.join(ROOT, rel))] }
  docs_ok = doc_texts.all? do |rel, text|
    disclaimer_markers.any? { |m| text.downcase.include?(m) } &&
      forbidden_claims.none? { |re| text.match?(re) }
  end
  bad_sample = "v0.1.1 is published on RubyGems.org and ruby-mcp is available on RubyGems."
  checker = lambda do |text|
    disclaimer_markers.any? { |m| text.downcase.include?(m) } &&
      forbidden_claims.none? { |re| text.match?(re) }
  end
  report("public v0.1.1 docs retain publication-pending disclaimers and reject unqualified availability claims",
         docs_ok && !checker.call(bad_sample) &&
         checker.call("v0.1.1 is not published; pending maintainer approval."),
         docs_to_check.reject { |rel| doc_texts[rel].downcase.include?("not published") || doc_texts[rel].downcase.include?("draft") || doc_texts[rel].downcase.include?("pending") }.join(", "))

  # Private references inside packaged docs fail closed.
  private_dir = clone_dir(repo, File.join(tmp, "private-repo"))
  File.write(File.join(private_dir, "CHANGELOG.md"),
             File.read(File.join(private_dir, "CHANGELOG.md")) + "\nprivate ref shimpeiws/hidden\n")
  private_commit = commit_and_retag(private_dir, fx[:version])
  _o, err, st = run_tool(
    "build", "--repo", private_dir, "--out", File.join(tmp, "private-out"),
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", private_commit
  )
  report("private reference in packaged doc rejected",
         !st.success? && err.include?("private reference"), err.lines.first&.strip)

  report("dist wire driver default version follows RubyMCP::VERSION",
         File.read(File.join(ROOT, "tools", "dist_wire_driver.rb")).include?('require_relative "../lib/ruby_mcp/version"') &&
         File.read(File.join(ROOT, "tools", "dist_wire_driver.rb")).include?("version: RubyMCP::VERSION"))

  # Native path independence: packaging/native tooling must not require
  # RubyGems or an installed ruby-mcp gem.
  package_sh = File.read(File.join(ROOT, "tools/package.sh"))
  native_yml = File.read(File.join(ROOT, ".github/workflows/native.yml"))
  native_independent = !package_sh.match?(/gem\s+(install|push)|rubygems|ruby-mcp\.gemspec/i) &&
                       !native_yml.match?(/gem\s+install\s+["']?ruby-mcp|ruby-mcp\.gemspec|bundle\s+install/i)
  report("native packaging/CI path remains independent of RubyGems", native_independent)
end

if FAILED.empty?
  puts "gem_packaging_test: PASS"
  exit 0
else
  puts "gem_packaging_test: FAIL (#{FAILED.length})"
  exit 1
end
