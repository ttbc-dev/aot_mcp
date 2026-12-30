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

  metadata_rejections = [
    ["homepage", 'spec.homepage = "https://github.com/ttbc-dev/ruby-mcp"',
     'spec.homepage = "https://example.invalid/substituted"', "gem homepage"],
    ["summary", 'spec.summary = "Independent MCP 2025-11-25 stdio tools server library for Ruby"',
     'spec.summary = "Substituted summary"', "gem summary"]
  ]
  metadata_ok = true
  metadata_rejections.each do |name, from, to, needle_text|
    meta_dir = clone_dir(repo, File.join(tmp, "meta-#{name}-repo"))
    gemspec_path = File.join(meta_dir, "ruby-mcp.gemspec")
    text = File.read(gemspec_path)
    metadata_ok &&= text.include?(from)
    File.write(gemspec_path, text.sub(from, to))
    meta_gem = File.join(tmp, "meta-#{name}.gem")
    _o, _berr, bst = run_gem_build(meta_dir, meta_gem)
    if bst.success? && File.file?(meta_gem)
      _o, verr, vst = run_tool("verify", meta_gem, "--repo", repo, "--version", fx[:version])
      metadata_ok &&= !vst.success? && verr.include?(needle_text)
    else
      metadata_ok = false
    end
  end
  report("substituted homepage and summary rejected", metadata_ok)

  platform_manifest = File.join(tmp, "platform-manifest.json")
  platform_doc = JSON.parse(File.read(manifest_path))
  platform_doc["artifact"]["platform"] = "java"
  File.write(platform_manifest, JSON.pretty_generate(platform_doc) + "\n")
  _o, platform_err, platform_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", platform_manifest
  )
  platform_rejected = !platform_st.success? && platform_err.include?("gem manifest platform")

  bytes_manifest = File.join(tmp, "bytes-manifest.json")
  bytes_doc = JSON.parse(File.read(manifest_path))
  bytes_doc["artifact"]["bytes"] = bytes_doc["artifact"]["bytes"] + 1
  File.write(bytes_manifest, JSON.pretty_generate(bytes_doc) + "\n")
  _o, bytes_err, bytes_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", bytes_manifest
  )
  bytes_rejected = !bytes_st.success? && bytes_err.include?("gem manifest artifact metadata differs")
  report("manifest artifact bytes/platform tamper rejected",
         platform_rejected && bytes_rejected,
         "platform=#{platform_err.lines.first&.strip} bytes=#{bytes_err.lines.first&.strip}")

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

  pins_doc = JSON.parse(File.read(File.join(ROOT, "docs/pins/toolchain.json")))
  pin_patches = pins_doc.dig("cruby", "supported_series").map { |entry| entry["latest_patch"] }
  pin_dev = pins_doc.dig("cruby", "development", "version")
  pin_oracle = pins_doc.dig("cruby", "semantic_oracle", "version")
  contract_text = File.read(File.join(ROOT, "docs/m4-release-contract.md"))
  checklist_text = File.read(File.join(ROOT, "docs/m4-release-checklist.md"))
  pin_values = ([pin_dev] + pin_patches + [pin_oracle]).uniq
  contract_ok = [contract_text, checklist_text].all? do |text|
    pin_values.all? { |value| text.include?(value) }
  end
  stale_contract_markers = [
    "CRuby 4.0.10 development pin",
    "separate 4.0.10 frozen-string-literal oracle",
    "CRuby 3.4.x and 4.0.x (exact tested"
  ]
  report("release contract toolchain claims match current pins",
         contract_ok && stale_contract_markers.none? { |marker| contract_text.include?(marker) },
         "pins=#{pin_values.inspect}")

  evidence_root = File.join(ROOT, "docs/results/2026-12-30-rubygems-packaging")
  evidence_manifest_path = File.join(evidence_root, "gem-manifest.json")
  evidence_manifest = JSON.parse(File.read(evidence_manifest_path))
  expected_allowlist = File.readlines(File.join(ROOT, "packaging/gem_files.txt"), chomp: true)
                          .map(&:strip).reject(&:empty?)
  manifest_file_map = evidence_manifest["files"].to_h { |entry| [entry["path"], entry] }
  files_ok = evidence_manifest["files"].map { |entry| entry["path"] }.sort == expected_allowlist.sort &&
             expected_allowlist.all? do |rel|
               entry = manifest_file_map[rel]
               entry && entry["sha256"] == Digest::SHA256.file(File.join(ROOT, rel)).hexdigest &&
                 entry["bytes"] == File.size(File.join(ROOT, rel))
             end
  expected_pins = {
    "spinel_ref" => pins_doc.dig("spinel", "ref").to_s,
    "spinel_commit" => pins_doc.dig("spinel", "commit").to_s,
    "cruby_development" => pin_dev,
    "cruby_minimum_series" => pin_patches.min_by { |v| v.split(".").map(&:to_i) },
    "protocol_revision" => pins_doc["protocol_revision"].to_s
  }
  binding_text = File.read(File.join(evidence_root, "candidate-source-binding.txt"))
  source_commit = evidence_manifest.dig("source", "git_commit").to_s
  allowlist_sha = Digest::SHA256.file(File.join(ROOT, "packaging/gem_files.txt")).hexdigest
  gemspec_sha = Digest::SHA256.file(File.join(ROOT, "ruby-mcp.gemspec")).hexdigest
  binding_ok = source_commit.match?(/\A[0-9a-f]{40}\z/) &&
               evidence_manifest.dig("source", "allowlist_sha256") == allowlist_sha &&
               binding_text.include?("tested packaging source commit: #{source_commit}") &&
               binding_text.include?("source_tree_sha256: #{evidence_manifest.dig('source', 'source_tree_sha256')}") &&
               binding_text.include?("allowlist_sha256: #{allowlist_sha}") &&
               binding_text.include?("gemspec sha256: #{gemspec_sha}") &&
               binding_text.include?("package input diff #{source_commit[0, 7]}..working tree (allowlist files + gemspec/allowlist): (empty - PASS)") &&
               binding_text.include?("allowlisted package files match manifest: PASS (#{expected_allowlist.size} files)")
  check_logs_ok = pin_patches.all? do |version|
    path = File.join(evidence_root, "check-cruby-#{version}.txt")
    text = File.file?(path) ? File.read(path) : ""
    text.include?("check: all green") &&
      text.include?("PASS self-test tools/spinel_compat.rb --self-test") &&
      text.include?("PASS self-test test/cruby_only/spinel_compat_test.rb") &&
      text.include?("PASS spinel_pin.sh --bin == $HOME/.local/spinel-<ref>/bin/spinel") &&
      text.include?("PASS runtime is a supported CRuby series (3.4.x / 4.0.x / 4.1.x) — #{version}") &&
      !text.include?(Dir.home) && !text.match?(%r{/Users/})
  end
  release_manifest_path = File.join(evidence_root, "gem-release-manifest.json")
  release_manifest = JSON.parse(File.read(release_manifest_path))
  gem_sha = evidence_manifest.dig("artifact", "sha256")
  gem_bytes = evidence_manifest.dig("artifact", "bytes")
  formatted_bytes = gem_bytes.to_s.reverse.scan(/\d{1,3}/).join(",").reverse
  results_doc = File.read(File.join(ROOT, "docs/results/2026-12-30-rubygems-packaging.md"))
  approval_doc = File.read(File.join(ROOT, "docs/results/2026-12-30-v0.1.1-rubygems-approval-package.md"))
  docs_ok = [results_doc, approval_doc].all? do |text|
    text.include?(source_commit) && text.include?(gem_sha) && text.include?("#{formatted_bytes} bytes")
  end
  install_reports = release_manifest["install_reports"]
  reports_ok = install_reports.is_a?(Array) && install_reports.size == pin_patches.size &&
               install_reports.all? do |entry|
                 report_path = File.join(evidence_root, "install-report-cruby-#{entry['ruby_version']}.json")
                 if File.file?(report_path) && entry["sha256"] == Digest::SHA256.file(report_path).hexdigest &&
                    entry["bytes"] == File.size(report_path)
                   doc = JSON.parse(File.read(report_path))
                   doc.dig("details", "gem", "sha256") == gem_sha &&
                     doc.dig("details", "gem", "bytes") == gem_bytes &&
                     doc.dig("checks", "real_sdk_client") == "PASS" && doc["verdict"] == "PASS"
                 else
                   false
                 end
               end
  install_logs_ok = pin_patches.all? do |version|
    log_path = File.join(evidence_root, "install-cruby-#{version}.log")
    text = File.file?(log_path) ? File.read(log_path) : ""
    text.include?("PASS    real_sdk_client") &&
      text.include?("gem-install-test: PASS (14 checks; ruby #{version})") &&
      text.scan(/[0-9a-f]{64}/).empty?
  end
  release_ok = release_manifest.dig("pins") == expected_pins &&
               release_manifest.dig("source_git_commit") == source_commit &&
               release_manifest.dig("gem", "sha256") == gem_sha &&
               release_manifest.dig("gem", "bytes") == gem_bytes &&
               release_manifest.dig("candidate_manifest", "sha256") == Digest::SHA256.file(evidence_manifest_path).hexdigest &&
               release_manifest.dig("candidate_manifest", "bytes") == File.size(evidence_manifest_path) &&
               release_manifest["required_ruby_series"] ==
                 pins_doc.dig("cruby", "supported_series").map { |entry| entry["series"] }.sort
  checksum_map = File.readlines(File.join(evidence_root, "gem-staging-SHA256SUMS.txt"), chomp: true)
                     .map(&:strip).reject(&:empty?)
                     .to_h { |line| sha, name = line.split("  ", 2); [name, sha] }
  asset_map = Array(release_manifest["assets"]).to_h { |asset| [asset["name"], asset] }
  staging_ok = checksum_map["gem-release-manifest.json"] == Digest::SHA256.file(release_manifest_path).hexdigest &&
               checksum_map["gem-candidate-manifest.json"] == Digest::SHA256.file(evidence_manifest_path).hexdigest &&
               checksum_map["ruby-mcp-0.1.1.gem"] == gem_sha &&
               asset_map.dig("gem-candidate-manifest.json", "sha256") == Digest::SHA256.file(evidence_manifest_path).hexdigest &&
               asset_map.dig("gem-candidate-manifest.json", "bytes") == File.size(evidence_manifest_path) &&
               asset_map.dig("ruby-mcp-0.1.1.gem", "sha256") == gem_sha &&
               asset_map.dig("ruby-mcp-0.1.1.gem", "bytes") == gem_bytes &&
               install_reports.all? do |entry|
                 path = File.join(evidence_root, "install-report-cruby-#{entry['ruby_version']}.json")
                 checksum_map[entry["name"]] == entry["sha256"] &&
                   asset_map.dig(entry["name"], "sha256") == entry["sha256"] &&
                   asset_map.dig(entry["name"], "bytes") == File.size(path)
               end
  report("packaging evidence matches current allowlisted inputs and check tooling",
         files_ok && evidence_manifest["pins"] == expected_pins &&
         binding_ok && check_logs_ok && release_ok && docs_ok &&
         reports_ok && install_logs_ok && staging_ok,
         "files=#{files_ok} pins=#{evidence_manifest['pins'] == expected_pins} binding=#{binding_ok} " \
         "check_logs=#{check_logs_ok} release=#{release_ok} docs=#{docs_ok} reports=#{reports_ok} " \
         "install_logs=#{install_logs_ok} staging=#{staging_ok}")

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
