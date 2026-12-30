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
require "rubygems"
require "tmpdir"

require_relative "../../tools/m3_readiness_gate"

Encoding.default_external = Encoding::UTF_8

TEST_ROOT = File.expand_path("../..", __dir__)
TOOL = File.join(TEST_ROOT, "tools", "gem_package.rb")
RUBY_BIN = RbConfig.ruby
GEM_BIN = File.join(File.dirname(RUBY_BIN), "gem")
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_tool(*args, chdir: TEST_ROOT)
  Open3.capture3({ "RUBY" => RUBY_BIN }, RUBY_BIN, TOOL, *args, chdir: chdir)
end

def run_gem_build(dir, out)
  Open3.capture3({ "RUBYOPT" => nil, "RUBYLIB" => nil },
                 RUBY_BIN, GEM_BIN, "build", "ruby-mcp.gemspec", "--output", out,
                 chdir: dir)
end

def evidence_source_fresh?(repo, manifest, binding_text)
  recorded = manifest.dig("source", "source_tree_sha256")
  digest = M3Readiness.source_tree_digest(repo)
  recorded.is_a?(String) && recorded.match?(/\A[0-9a-f]{64}\z/) &&
    recorded == digest && binding_text.include?("source_tree_sha256: #{digest}")
end

def copy_file(rel, dest_root)
  src = File.join(TEST_ROOT, rel)
  dest = File.join(dest_root, rel)
  FileUtils.mkdir_p(File.dirname(dest))
  FileUtils.cp(src, dest)
end

def create_fixture(dir, version: "0.0.0")
  repo = File.join(dir, "repo")
  allowlist = File.readlines(File.join(TEST_ROOT, "packaging/gem_files.txt"), chomp: true)
                  .map(&:strip).reject(&:empty?)
  allowlist.each { |rel| copy_file(rel, repo) }
  copy_file("packaging/gem_files.txt", repo)
  copy_file("ruby-mcp.gemspec", repo)
  copy_file("docs/pins/toolchain.json", repo)
  %w[
    examples/stdio_server.rb
    examples/stdio_server/session.jsonl
    tools/verify_session.rb
    test/cruby_only/sdk_client_smoke.rb
  ].each { |rel| copy_file(rel, repo) }
  Dir.glob(File.join(TEST_ROOT, "examples/stdio_server/tools/*.rb")).each do |src|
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

  collision_out = File.join(tmp, "collision-out")
  FileUtils.mkdir_p(collision_out)
  collision_gem = File.join(collision_out, "ruby-mcp-#{fx[:version]}.gem")
  File.write(collision_gem, "stale gem bytes\n")
  _o, err, st = run_tool(
    "build", "--repo", repo, "--out", collision_out,
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", fx[:commit], "--manifest", collision_gem
  )
  collision_rejected = !st.success? && err.include?("must not equal gem output") &&
                       File.read(collision_gem) == "stale gem bytes\n"
  unrelated_manifest = File.join(tmp, "unrelated-manifest.json")
  File.write(unrelated_manifest, "{\"keep\":true}\n")
  _o, _err, ust = run_tool(
    "build", "--repo", repo, "--out", File.join(tmp, "unrelated-manifest-out"),
    "--version", "9.9.9", "--tag", "v9.9.9",
    "--source-commit", fx[:commit], "--manifest", unrelated_manifest
  )
  unrelated_preserved = !ust.success? && File.file?(unrelated_manifest) &&
                        File.read(unrelated_manifest) == "{\"keep\":true}\n"
  report("build rejects manifest/gem output collision and preserves unrelated manifest paths on failure",
         collision_rejected && unrelated_preserved,
         "collision=#{collision_rejected} unrelated=#{unrelated_preserved}")

  post_tag_dir = clone_dir(repo, File.join(tmp, "post-tag-repo"))
  File.write(File.join(post_tag_dir, "post-tag-note.txt"), "post-release commit\n")
  post_git = lambda do |*args|
    Open3.capture3("git", "-C", post_tag_dir, "-c", "user.email=t@example.com",
                   "-c", "user.name=t", "-c", "commit.gpgsign=false", *args)
  end
  post_commit_ok = post_git.call("add", "-A")[2].success? &&
                   post_git.call("commit", "-q", "-m", "post release commit")[2].success?
  post_commit = post_commit_ok ? post_git.call("rev-parse", "HEAD")[0].strip : ""
  _o, post_err, post_st = run_tool(
    "build", "--repo", post_tag_dir, "--out", File.join(tmp, "post-tag-out-default"),
    "--version", fx[:version], "--tag", "v#{fx[:version]}", "--source-commit", post_commit
  )
  post_out_dir = File.join(tmp, "post-tag-out-allowed")
  _o, post_allow_err, post_allow_st = run_tool(
    "build", "--repo", post_tag_dir, "--out", post_out_dir,
    "--version", fx[:version], "--tag", "v#{fx[:version]}", "--source-commit", post_commit,
    "--allow-existing-tag-mismatch"
  )
  post_manifest = File.join(post_out_dir, "ruby-mcp-#{fx[:version]}.manifest.json")
  post_doc = File.file?(post_manifest) ? JSON.parse(File.read(post_manifest)) : {}
  report("post-release same-version build default rejects tag mismatch and explicit non-release option builds HEAD",
         post_commit_ok &&
         !post_st.success? && post_err.include?("existing tag v#{fx[:version]} points to") &&
         post_allow_st.success? && post_doc.dig("source", "git_commit") == post_commit,
         "default=#{post_err.lines.first&.strip} allowed=#{post_allow_err.lines.first&.strip}")

  rel_root = File.join(tmp, "relative-out-root")
  rel_out_parent = File.join(tmp, "rel-parent")
  FileUtils.mkdir_p(File.join(tmp, "rel-work"))
  rel_collision_out = File.join(tmp, "rel-work", "rel-out")
  FileUtils.mkdir_p(rel_collision_out)
  rel_collision_gem = File.join(rel_collision_out, "ruby-mcp-#{fx[:version]}.gem")
  File.write(rel_collision_gem, "stale relative gem\n")
  _o, rel_collision_err, rel_collision_st = run_tool(
    "build", "--repo", repo, "--out", "rel-out",
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", fx[:commit], "--manifest", "rel-out/ruby-mcp-#{fx[:version]}.gem",
    chdir: File.join(tmp, "rel-work")
  )
  rel_collision_ok = !rel_collision_st.success? &&
                     rel_collision_err.include?("must not equal gem output") &&
                     File.read(rel_collision_gem) == "stale relative gem\n"
  rel_dirty = clone_dir(repo, File.join(tmp, "rel-dirty-repo"))
  File.write(File.join(rel_dirty, "lib/ruby_mcp.rb"), "# dirty\n")
  rel_cleanup_out = File.join(tmp, "rel-work", "rel-cleanup-out")
  FileUtils.mkdir_p(rel_cleanup_out)
  rel_stale_gem = File.join(rel_cleanup_out, "ruby-mcp-#{fx[:version]}.gem")
  rel_stale_manifest = File.join(rel_cleanup_out, "ruby-mcp-#{fx[:version]}.manifest.json")
  File.write(rel_stale_gem, "rel stale gem\n")
  File.write(rel_stale_manifest, "{\"stale\":true}\n")
  _o, rel_cleanup_err, rel_cleanup_st = run_tool(
    "build", "--repo", rel_dirty, "--out", "rel-cleanup-out",
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", fx[:commit], chdir: File.join(tmp, "rel-work")
  )
  rel_cleanup_ok = !rel_cleanup_st.success? && rel_cleanup_err.include?("dirty git tree") &&
                   !File.exist?(rel_stale_gem) && !File.exist?(rel_stale_manifest)
  report("build normalizes relative --out for manifest collision and stale cleanup",
         rel_collision_ok && rel_cleanup_ok,
         "collision=#{rel_collision_ok} cleanup=#{rel_cleanup_ok}")

  traversal_base = File.join(tmp, "version-traversal")
  traversal_out = File.join(traversal_base, "out")
  FileUtils.mkdir_p(File.join(traversal_out, "ruby-mcp-0.0.0"))
  traversal_victim = File.join(traversal_base, "victim.gem")
  File.write(traversal_victim, "do not delete\n")
  bad_version = "0.0.0/../../victim"
  _o, traversal_err, traversal_st = run_tool(
    "build", "--repo", repo, "--out", traversal_out,
    "--version", bad_version, "--tag", "v#{bad_version}",
    "--source-commit", fx[:commit]
  )
  report("build rejects unsafe version before any output cleanup",
         !traversal_st.success? && traversal_err.include?("unsafe gem version") &&
         File.file?(traversal_victim) && File.read(traversal_victim) == "do not delete\n",
         traversal_err.lines.first&.strip)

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

  exact_metadata_variants = [
    ["description", 'spec.description = spec.description + " Substituted."', "gem description"],
    ["extra-metadata", 'spec.metadata["extra_key"] = "unexpected"', "gem metadata keys"],
    ["email", 'spec.email = "tampered@example.invalid"', "gem email"],
    ["post-install", 'spec.post_install_message = "tampered"', "gem post_install_message"]
  ]
  exact_metadata_ok = true
  exact_metadata_details = []
  exact_metadata_variants.each do |name, injected, needle_text|
    variant_dir = clone_dir(repo, File.join(tmp, "exact-meta-#{name}-repo"))
    gemspec_path = File.join(variant_dir, "ruby-mcp.gemspec")
    marker = "  # No runtime or development gem dependencies"
    text = File.read(gemspec_path)
    variant_ok = text.include?(marker)
    File.write(gemspec_path, text.sub(marker, "  #{injected}\n\n#{marker}")) if variant_ok
    variant_gem = File.join(tmp, "exact-meta-#{name}.gem")
    _o, _berr, bst = run_gem_build(variant_dir, variant_gem)
    if variant_ok && bst.success? && File.file?(variant_gem)
      _o, verr, vst = run_tool("verify", variant_gem, "--repo", repo, "--version", fx[:version])
      variant_ok &&= !vst.success? && verr.include?(needle_text)
    else
      variant_ok = false
    end
    exact_metadata_ok &&= variant_ok
    exact_metadata_details << "#{name}=#{variant_ok}"
  end
  report("substituted description/extra metadata/unrecorded gemspec fields rejected",
         exact_metadata_ok, exact_metadata_details.join(" "))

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

  missing_commit_manifest = File.join(tmp, "missing-commit-manifest.json")
  missing_commit_doc = JSON.parse(File.read(manifest_path))
  missing_commit_doc["source"].delete("git_commit")
  File.write(missing_commit_manifest, JSON.pretty_generate(missing_commit_doc) + "\n")
  _o, missing_commit_err, missing_commit_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", missing_commit_manifest
  )
  null_commit_manifest = File.join(tmp, "null-commit-manifest.json")
  null_commit_doc = JSON.parse(File.read(manifest_path))
  null_commit_doc["source"]["git_commit"] = nil
  File.write(null_commit_manifest, JSON.pretty_generate(null_commit_doc) + "\n")
  _o, null_commit_err, null_commit_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", null_commit_manifest
  )
  bad_commit_manifest = File.join(tmp, "bad-commit-manifest.json")
  bad_commit_doc = JSON.parse(File.read(manifest_path))
  bad_commit_doc["source"]["git_commit"] = "abc"
  File.write(bad_commit_manifest, JSON.pretty_generate(bad_commit_doc) + "\n")
  _o, bad_commit_err, bad_commit_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", bad_commit_manifest
  )
  report("manifest missing/null/non-hex source commit rejected by verify",
         !missing_commit_st.success? && missing_commit_err.include?("source git_commit") &&
         !null_commit_st.success? && null_commit_err.include?("source git_commit") &&
         !bad_commit_st.success? && bad_commit_err.include?("source git_commit"),
         [missing_commit_err, null_commit_err, bad_commit_err].map { |e| e.lines.first&.strip }.join(" | "))
  wrong_commit_manifest = File.join(tmp, "wrong-commit-manifest.json")
  wrong_commit_doc = JSON.parse(File.read(manifest_path))
  wrong_commit_doc["source"]["git_commit"] = "0" * 40
  File.write(wrong_commit_manifest, JSON.pretty_generate(wrong_commit_doc) + "\n")
  _o, wrong_commit_err, wrong_commit_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", wrong_commit_manifest
  )
  report("manifest valid 40-hex commit differing from checkout HEAD rejected by verify --manifest",
         !wrong_commit_st.success? && wrong_commit_err.include?("checkout HEAD") &&
         wrong_commit_err.include?("source commit #{'0' * 40}") &&
         wrong_commit_err.include?("mismatched candidate"),
         wrong_commit_err.lines.first&.strip)

  # Stale/recomputed source-tree freshness must fail closed even when the
  # manifest carries a valid digest computed from drifted packaged examples.
  freshness_repo = clone_dir(repo, File.join(tmp, "freshness-repo"))
  session_rel = "examples/stdio_server/session.jsonl"
  File.write(File.join(freshness_repo, session_rel),
             File.read(File.join(freshness_repo, session_rel)) + "\n")
  original_tree_digest = M3Readiness.source_tree_digest(repo)
  recomputed_tree_digest = M3Readiness.source_tree_digest(freshness_repo)
  freshness_manifest = File.join(tmp, "stale-freshness-manifest.json")
  freshness_doc = JSON.parse(File.read(manifest_path))
  freshness_doc["source"]["source_tree_sha256"] = recomputed_tree_digest
  File.write(freshness_manifest, JSON.pretty_generate(freshness_doc) + "\n")
  _o, freshness_err, freshness_st = run_tool(
    "verify", gem_path, "--repo", repo, "--version", fx[:version],
    "--manifest", freshness_manifest
  )
  report("stale/recomputed source-tree freshness rejected by verify and evidence freshness check",
         recomputed_tree_digest != original_tree_digest &&
         !freshness_st.success? && freshness_err.include?("source_tree_sha256") &&
         !evidence_source_fresh?(repo, freshness_doc, "source_tree_sha256: #{recomputed_tree_digest}") &&
         !evidence_source_fresh?(freshness_repo, JSON.parse(File.read(manifest_path)),
                                 "source_tree_sha256: #{original_tree_digest}"),
         freshness_err.lines.first&.strip)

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

  credential_entries = [
    ".git/config", ".gem/credentials", ".netrc", ".env.local",
    ".GIT/config", ".GEM/credentials", ".NETRC", ".ENV", ".Env.local"
  ]
  credential_ok = true
  credential_details = []
  credential_entries.each_with_index do |entry, idx|
    cred_dir = clone_dir(repo, File.join(tmp, "credential-repo-#{idx}"))
    cred_allow = allowlist.dup << entry
    cred_allow.sort!
    # Forbidden-entry validation runs before file existence checks. Mixed-case
    # variants are not materialized in the fixture because case-insensitive
    # Git protection on some platforms rejects committing paths like .GIT/...
    if entry == entry.downcase
      file_path = File.join(cred_dir, entry)
      FileUtils.mkdir_p(File.dirname(file_path))
      File.write(file_path, "fixture\n") unless File.file?(file_path)
    end
    File.write(File.join(cred_dir, "packaging/gem_files.txt"), cred_allow.join("\n") + "\n")
    cred_commit = commit_and_retag(cred_dir, fx[:version])
    _o, cerr, cst = run_tool(
      "build", "--repo", cred_dir, "--out", File.join(tmp, "credential-out-#{idx}"),
      "--version", fx[:version], "--tag", "v#{fx[:version]}",
      "--source-commit", cred_commit
    )
    ok = !cst.success? && cerr.include?("forbidden package allowlist entry #{entry.inspect}")
    credential_ok &&= ok
    credential_details << "#{entry}=#{ok}"
  end
  report("credential/git metadata allowlist entries rejected",
         credential_ok, credential_details.join(" "))

  gemspec_direct_ok = true
  gemspec_details = []
  credential_entries.each_with_index do |entry, idx|
    direct_dir = clone_dir(repo, File.join(tmp, "gemspec-direct-#{idx}"))
    direct_allow = allowlist.dup << entry
    direct_allow.sort!
    File.write(File.join(direct_dir, "packaging/gem_files.txt"), direct_allow.join("\n") + "\n")
    if entry == entry.downcase
      direct_path = File.join(direct_dir, entry)
      FileUtils.mkdir_p(File.dirname(direct_path))
      File.write(direct_path, "fixture\n") unless File.file?(direct_path)
    end
    _o, gerr, gst = Open3.capture3(
      { "RUBYOPT" => nil, "RUBYLIB" => nil }, RUBY_BIN,
      File.join(direct_dir, "ruby-mcp.gemspec"), chdir: direct_dir
    )
    ok = !gst.success? && gerr.include?("forbidden package allowlist entry #{entry.inspect}")
    gemspec_direct_ok &&= ok
    gemspec_details << "#{entry}=#{ok}"
  end
  report("gemspec directly rejects credential/git metadata allowlist entries",
         gemspec_direct_ok, gemspec_details.join(" "))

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

  # verify --manifest / --source-commit must reject a dirty checkout.
  dirty_verify = clone_dir(repo, File.join(tmp, "dirty-verify-repo"))
  File.write(File.join(dirty_verify, "README.md"),
             File.read(File.join(dirty_verify, "README.md")) + "\ndirty\n")
  _o, dirty_verify_err, dirty_verify_st = run_tool(
    "verify", gem_path, "--repo", dirty_verify, "--version", fx[:version],
    "--source-commit", fx[:commit], "--manifest", manifest_path
  )
  report("verify with manifest/source-commit rejects dirty checkout",
         !dirty_verify_st.success? && dirty_verify_err.include?("dirty git tree"),
         dirty_verify_err.lines.first&.strip)

  # Markdown relative link variants all fail closed (title, angle, reference definition).
  link_variants = [
    ["title", "[missing](docs/not-packaged.md \"Title\")"],
    ["angle", "[missing](<docs/not-packaged.md>)"],
    ["reference", "[missing]: docs/not-packaged.md \"Title\""],
    ["reference-angle", "[missing]: <docs/not-packaged.md>"]
  ]
  variant_ok = true
  variant_details = []
  link_variants.each do |name, markdown|
    variant_dir = clone_dir(repo, File.join(tmp, "link-variant-#{name}"))
    File.write(File.join(variant_dir, "CHANGELOG.md"),
               File.read(File.join(variant_dir, "CHANGELOG.md")) + "\n#{markdown}\n")
    variant_commit = commit_and_retag(variant_dir, fx[:version])
    _o, verr, vst = run_tool(
      "build", "--repo", variant_dir, "--out", File.join(tmp, "link-variant-#{name}-out"),
      "--version", fx[:version], "--tag", "v#{fx[:version]}",
      "--source-commit", variant_commit
    )
    ok = !vst.success? && verr.include?("dangling relative link in packaged doc CHANGELOG.md")
    variant_ok &&= ok
    variant_details << "#{name}=#{ok}"
  end
  report("dangling relative link variants (title/angle/reference) rejected",
         variant_ok, variant_details.join(" "))

  valid_link_dir = clone_dir(repo, File.join(tmp, "valid-link-variants-repo"))
  File.write(File.join(valid_link_dir, "CHANGELOG.md"),
             File.read(File.join(valid_link_dir, "CHANGELOG.md")) + "\n" \
             "[ok](LICENSE-MIT \"Title\")\n" \
             "[ok](<README.md>)\n" \
             "[ok]: docs/licensing.md \"Title\"\n")
  valid_link_commit = commit_and_retag(valid_link_dir, fx[:version])
  _o, valid_link_err, valid_link_st = run_tool(
    "build", "--repo", valid_link_dir, "--out", File.join(tmp, "valid-link-variants-out"),
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", valid_link_commit
  )
  report("valid title/angle/reference relative links in packaged doc accepted",
         valid_link_st.success?, valid_link_err.lines.first&.strip)

  # Install verification must accept/fail an explicit expected SHA256.
  _o, err, st = Open3.capture3(
    { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", repo, "--version", fx[:version],
    "--sha256", "0" * 64, chdir: TEST_ROOT
  )
  report("gem install verification rejects mismatched --sha256 before install",
         !st.success? && (err + _o).include?("gem sha256"), err.lines.first&.strip)

  missing_gem_cases = [
    ["missing", File.join(tmp, "missing-gem", "ruby-mcp-#{fx[:version]}.gem"), ->(path) { FileUtils.mkdir_p(File.dirname(path)) }],
    ["directory", File.join(tmp, "directory-gem", "ruby-mcp-#{fx[:version]}.gem"), ->(path) { FileUtils.mkdir_p(path) }]
  ]
  missing_gem_ok = true
  missing_gem_details = []
  missing_gem_cases.each do |name, bad_gem, prepare|
    prepare.call(bad_gem)
    bad_report = File.join(tmp, "install-report-bad-gem-#{name}.json")
    bad_out, bad_err, bad_st = Open3.capture3(
      { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
      "--gem", bad_gem, "--repo", repo, "--version", fx[:version],
      "--out", bad_report, chdir: TEST_ROOT
    )
    bad_doc = File.file?(bad_report) ? JSON.parse(File.read(bad_report)) : {}
    ok = !bad_st.success? &&
         !(bad_err + bad_out).include?("Errno::") &&
         !(bad_err + bad_out).include?("Traceback") &&
         bad_doc.dig("checks", "gem_package_verify") == "FAIL" &&
         bad_doc["verdict"] == "FAIL" &&
         bad_out.include?("gem-install-test: FAIL")
    missing_gem_ok &&= ok
    missing_gem_details << "#{name}=#{ok}"
  end
  report("gem install verification reports clean FAIL for missing/directory --gem and writes --out",
         missing_gem_ok, missing_gem_details.join(" "))

  no_sdk_report = File.join(tmp, "install-report-no-sdk.json")
  no_sdk_out, no_sdk_err, no_sdk_st = Open3.capture3(
    { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", repo, "--version", fx[:version],
    "--out", no_sdk_report, chdir: TEST_ROOT
  )
  no_sdk_doc = File.file?(no_sdk_report) ? JSON.parse(File.read(no_sdk_report)) : {}
  allow_sdk_report = File.join(tmp, "install-report-no-sdk-allowed.json")
  allow_sdk_out, allow_sdk_err, allow_sdk_st = Open3.capture3(
    { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", repo, "--version", fx[:version],
    "--allow-incomplete", "--out", allow_sdk_report, chdir: TEST_ROOT
  )
  allow_sdk_doc = File.file?(allow_sdk_report) ? JSON.parse(File.read(allow_sdk_report)) : {}
  report("gem install test reports NOT RUN SDK honestly instead of PASS",
         !no_sdk_st.success? &&
         no_sdk_doc.dig("checks", "real_sdk_client") == "NOT RUN" &&
         no_sdk_doc["verdict"] == "INCOMPLETE" &&
         no_sdk_out.include?("gem-install-test: INCOMPLETE") &&
         no_sdk_out.include?("NOT RUN: real_sdk_client") &&
         !no_sdk_out.include?("gem-install-test: PASS") &&
         allow_sdk_st.success? &&
         allow_sdk_doc["verdict"] == "INCOMPLETE" &&
         allow_sdk_out.include?("gem-install-test: INCOMPLETE"),
         (no_sdk_err + no_sdk_out).lines.grep(/FAIL -|: FAIL/).first&.strip || (no_sdk_err + no_sdk_out).lines.last&.strip)

  # SDK harness dependency installed into the real user gem area
  # (`gem install --user-install`) under a separate user HOME. The isolated
  # install must not see that area, while the real-SDK smoke must find the
  # harness gem there through the target Ruby's host Gem.path.
  sdk_repo = clone_dir(repo, File.join(tmp, "sdk-stub-repo"))
  fake_sdk_lib = File.join(tmp, "fake-sdk-lib")
  FileUtils.mkdir_p(fake_sdk_lib)
  fake_user_home = File.join(tmp, "sdk-user-home")
  FileUtils.mkdir_p(fake_user_home)
  fake_user_home_real = File.realpath(fake_user_home)
  harness_src = File.join(tmp, "fake-harness-src")
  FileUtils.mkdir_p(File.join(harness_src, "lib"))
  File.write(File.join(harness_src, "lib", "fake_harness.rb"), "FAKE_HARNESS = true\n")
  File.write(File.join(harness_src, "fake_harness.gemspec"), <<~GEMSPEC)
    Gem::Specification.new do |s|
      s.name = "fake_harness"
      s.version = "1.0.0"
      s.summary = "fixture"
      s.authors = ["fixture"]
      s.files = ["lib/fake_harness.rb"]
      s.require_paths = ["lib"]
    end
  GEMSPEC
  harness_gem = File.join(tmp, "fake_harness-1.0.0.gem")
  harness_out, harness_err, harness_st = Open3.capture3(
    { "RUBYOPT" => nil, "RUBYLIB" => nil },
    RUBY_BIN, GEM_BIN, "build", "fake_harness.gemspec", "--output", harness_gem,
    chdir: harness_src
  )
  user_env = {
    "HOME" => fake_user_home,
    "GEM_HOME" => nil, "GEM_PATH" => nil,
    "RUBYOPT" => nil, "RUBYLIB" => nil,
    "PATH" => "#{File.dirname(RUBY_BIN)}:#{ENV.fetch('PATH', '')}"
  }
  install_out, install_err, install_st = Open3.capture3(
    user_env, RUBY_BIN, GEM_BIN, "install", "--local", "--user-install",
    "--no-document", harness_gem, chdir: tmp
  )
  host_path_out, host_path_err, host_path_st = Open3.capture3(
    user_env, RUBY_BIN, "-e", 'print Gem.path.join(File::PATH_SEPARATOR)', chdir: tmp
  )
  expected_host_paths = host_path_out.split(File::PATH_SEPARATOR).reject(&:empty?).uniq
  user_install_present = expected_host_paths.any? do |dir|
    File.file?(File.join(dir, "specifications", "fake_harness-1.0.0.gemspec"))
  end
  decoy_gem_path = File.join(tmp, "other-ruby-gem-path")
  FileUtils.mkdir_p(File.join(decoy_gem_path, "lib"))
  File.write(File.join(decoy_gem_path, "lib", "fake_harness.rb"),
             "raise 'wrong Ruby version gem path mixed into SDK smoke'\n")
  sdk_marker = File.join(tmp, "sdk-stub-called")
  stub_smoke = <<~RUBY
    #!/usr/bin/env ruby
    gem_home = ENV.fetch("GEM_HOME")
    paths = ENV.fetch("GEM_PATH").to_s.split(File::PATH_SEPARATOR)
    raise "isolated gem_home not first" unless paths.first == gem_home
    host_paths = paths.drop(1)
    user_home = ENV.fetch("EXPECTED_SDK_USER_HOME")
    raise "host paths missing user install" unless host_paths.any? { |p| p.start_with?(user_home + File::SEPARATOR) }
    raise "isolated temp HOME leaked into host paths" if host_paths.any? { |p| p.start_with?(ENV.fetch("HOME") + File::SEPARATOR) }
    gem "fake_harness", "= 1.0.0"
    require "fake_harness"
    raise "fake harness not resolved" unless defined?(FAKE_HARNESS)
    require "ruby_mcp"
    spec = Gem.loaded_specs["ruby-mcp"]
    raise "ruby-mcp not loaded from isolated GEM_HOME" unless spec && File.realpath(spec.full_gem_path).start_with?(File.realpath(gem_home))
    File.write(#{sdk_marker.inspect}, "called")
    puts '{"status":"PASS"}'
  RUBY
  File.write(File.join(sdk_repo, "test/cruby_only/sdk_client_smoke.rb"), stub_smoke)
  sdk_report_path = File.join(tmp, "install-report-with-sdk.json")
  sdk_out, sdk_err, sdk_st = Open3.capture3(
    { "RUBY" => RUBY_BIN, "HOME" => fake_user_home,
      "EXPECTED_SDK_USER_HOME" => fake_user_home_real,
      "GEM_HOME" => File.join(tmp, "ambient-gem-home"),
      "GEM_PATH" => decoy_gem_path },
    RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", sdk_repo, "--version", fx[:version],
    "--sdk-lib", fake_sdk_lib, "--out", sdk_report_path, chdir: TEST_ROOT
  )
  sdk_report_doc = File.file?(sdk_report_path) ? JSON.parse(File.read(sdk_report_path)) : {}
  report("gem install test SDK branch finds user-installed harness gem under host HOME and reports PASS",
         harness_st.success? && File.file?(harness_gem) &&
         install_st.success? && host_path_st.success? && user_install_present &&
         sdk_st.success? && File.file?(sdk_marker) &&
         sdk_report_doc.dig("checks", "real_sdk_client") == "PASS" &&
         sdk_report_doc["verdict"] == "PASS" &&
         sdk_out.include?("gem-install-test: PASS (14 checks"),
         "build=#{harness_st.exitstatus} install=#{install_st.exitstatus} " \
         "user_install=#{user_install_present} sdk=#{sdk_st.exitstatus} " \
         "#{(harness_err + install_err + host_path_err + sdk_err + sdk_out).lines.grep(/FAIL|error|Error/).first&.strip}")

  missing_sdk_repo = clone_dir(repo, File.join(tmp, "sdk-missing-dep-repo"))
  File.write(File.join(missing_sdk_repo, "test/cruby_only/sdk_client_smoke.rb"),
             "#!/usr/bin/env ruby\nrequire \"definitely_missing_sdk_harness\"\nputs '{\"status\":\"PASS\"}'\n")
  missing_sdk_report = File.join(tmp, "install-report-missing-sdk-dep.json")
  missing_sdk_out, missing_sdk_err, missing_sdk_st = Open3.capture3(
    { "RUBY" => RUBY_BIN, "HOME" => fake_user_home },
    RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", missing_sdk_repo, "--version", fx[:version],
    "--sdk-lib", fake_sdk_lib, "--allow-incomplete", "--out", missing_sdk_report,
    chdir: TEST_ROOT
  )
  missing_sdk_doc = File.file?(missing_sdk_report) ? JSON.parse(File.read(missing_sdk_report)) : {}
  report("gem install test fails closed when SDK harness dependency is missing",
         !missing_sdk_st.success? &&
         missing_sdk_doc.dig("checks", "real_sdk_client") == "FAIL" &&
         missing_sdk_doc["verdict"] == "FAIL" &&
         !missing_sdk_out.include?("gem-install-test: PASS") &&
         !missing_sdk_out.include?("gem-install-test: INCOMPLETE"),
         (missing_sdk_err + missing_sdk_out).lines.grep(/FAIL -|: FAIL/).first&.strip ||
           (missing_sdk_err + missing_sdk_out).lines.last&.strip)

  invalid_sdk_lib_cases = [
    ["missing", File.join(tmp, "missing-sdk-lib")],
    ["file", File.join(tmp, "file-sdk-lib")]
  ]
  File.write(File.join(tmp, "file-sdk-lib"), "not a directory\n")
  invalid_sdk_lib_ok = true
  invalid_sdk_lib_details = []
  invalid_sdk_lib_cases.each do |name, bad_sdk_lib|
    bad_sdk_report = File.join(tmp, "install-report-invalid-sdk-lib-#{name}.json")
    bad_sdk_out, bad_sdk_err, bad_sdk_st = Open3.capture3(
      { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
      "--gem", gem_path, "--repo", repo, "--version", fx[:version],
      "--sdk-lib", bad_sdk_lib, "--allow-incomplete", "--out", bad_sdk_report,
      chdir: TEST_ROOT
    )
    bad_sdk_doc = File.file?(bad_sdk_report) ? JSON.parse(File.read(bad_sdk_report)) : {}
    ok = !bad_sdk_st.success? &&
         bad_sdk_doc.dig("checks", "real_sdk_client") == "FAIL" &&
         bad_sdk_doc["verdict"] == "FAIL" &&
         bad_sdk_out.include?("gem-install-test: FAIL") &&
         !bad_sdk_out.include?("gem-install-test: INCOMPLETE") &&
         !bad_sdk_out.include?("gem-install-test: PASS")
    invalid_sdk_lib_ok &&= ok
    invalid_sdk_lib_details << "#{name}=#{ok}"
  end
  report("gem install test fails closed when supplied --sdk-lib is missing or not a directory",
         invalid_sdk_lib_ok, invalid_sdk_lib_details.join(" "))

  wrapper_bin = File.join(tmp, "wrapper-ruby-bin")
  FileUtils.mkdir_p(wrapper_bin)
  wrapper_marker = File.join(tmp, "wrapper-ruby.log")
  wrapper_ruby = File.join(wrapper_bin, "ruby")
  real_ruby_dir = File.dirname(RUBY_BIN)
  File.write(wrapper_ruby, "#!/bin/sh\nprintf '%s\\n' \"$*\" >> #{wrapper_marker.inspect}\nexec #{RUBY_BIN.inspect} \"$@\"\n")
  File.chmod(0o755, wrapper_ruby)
  File.symlink(File.join(real_ruby_dir, "gem"), File.join(wrapper_bin, "gem"))
  File.symlink(File.join(real_ruby_dir, "bundle"), File.join(wrapper_bin, "bundle"))
  wrapper_report = File.join(tmp, "install-report-wrapper.json")
  wrapper_out, wrapper_err, wrapper_st = Open3.capture3(
    { "RUBY" => RUBY_BIN }, RUBY_BIN, File.join(TEST_ROOT, "tools/gem_install_test.rb"),
    "--gem", gem_path, "--repo", repo, "--version", fx[:version],
    "--ruby", wrapper_ruby, "--allow-incomplete", "--out", wrapper_report, chdir: TEST_ROOT
  )
  wrapper_doc = File.file?(wrapper_report) ? JSON.parse(File.read(wrapper_report)) : {}
  marker_text = File.file?(wrapper_marker) ? File.read(wrapper_marker) : ""
  report("gem install test runs wire oracle with target --ruby interpreter",
         wrapper_st.success? &&
         wrapper_doc.dig("checks", "wire_contract_oracle") == "PASS" &&
         marker_text.include?("verify_session.rb"),
         (wrapper_err + wrapper_out).lines.grep(/FAIL -|: FAIL/).first&.strip || "marker_missing")

  # Frozen v0.1.0 release record remains byte-identical.
  v010_notes_sha = Digest::SHA256.file(File.join(TEST_ROOT, "docs/release-notes/v0.1.0.md")).hexdigest
  v010_pub_sha = Digest::SHA256.file(File.join(TEST_ROOT, "docs/results/2026-12-29-m4-g-release-publication.md")).hexdigest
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
  doc_texts = docs_to_check.to_h { |rel| [rel, File.read(File.join(TEST_ROOT, rel))] }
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
         File.read(File.join(TEST_ROOT, "tools", "dist_wire_driver.rb")).include?('require_relative "../lib/ruby_mcp/version"') &&
         File.read(File.join(TEST_ROOT, "tools", "dist_wire_driver.rb")).include?("version: RubyMCP::VERSION"))

  pins_doc = JSON.parse(File.read(File.join(TEST_ROOT, "docs/pins/toolchain.json")))
  pin_patches = pins_doc.dig("cruby", "supported_series").map { |entry| entry["latest_patch"] }
  pin_dev = pins_doc.dig("cruby", "development", "version")
  pin_oracle = pins_doc.dig("cruby", "semantic_oracle", "version")
  contract_text = File.read(File.join(TEST_ROOT, "docs/m4-release-contract.md"))
  checklist_text = File.read(File.join(TEST_ROOT, "docs/m4-release-checklist.md"))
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

  evidence_root = File.join(TEST_ROOT, "docs/results/2026-12-30-rubygems-packaging")
  evidence_manifest_path = File.join(evidence_root, "gem-manifest.json")
  evidence_manifest = JSON.parse(File.read(evidence_manifest_path))
  expected_allowlist = File.readlines(File.join(TEST_ROOT, "packaging/gem_files.txt"), chomp: true)
                          .map(&:strip).reject(&:empty?)
  manifest_file_map = evidence_manifest["files"].to_h { |entry| [entry["path"], entry] }
  files_ok = evidence_manifest["files"].map { |entry| entry["path"] }.sort == expected_allowlist.sort &&
             expected_allowlist.all? do |rel|
               entry = manifest_file_map[rel]
               entry && entry["sha256"] == Digest::SHA256.file(File.join(TEST_ROOT, rel)).hexdigest &&
                 entry["bytes"] == File.size(File.join(TEST_ROOT, rel))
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
  allowlist_sha = Digest::SHA256.file(File.join(TEST_ROOT, "packaging/gem_files.txt")).hexdigest
  gemspec_sha = Digest::SHA256.file(File.join(TEST_ROOT, "ruby-mcp.gemspec")).hexdigest
  current_spec = Gem::Specification.load(File.join(TEST_ROOT, "ruby-mcp.gemspec"))
  current_gemspec = current_spec && {
    "name" => current_spec.name,
    "version" => current_spec.version.to_s,
    "platform" => current_spec.platform.to_s,
    "require_paths" => current_spec.require_paths,
    "required_ruby_version" => current_spec.required_ruby_version.to_s,
    "required_rubygems_version" => current_spec.required_rubygems_version.to_s,
    "licenses" => current_spec.licenses,
    "authors" => current_spec.authors,
    "email" => Array(current_spec.email),
    "homepage" => current_spec.homepage,
    "summary" => current_spec.summary,
    "description" => current_spec.description,
    "metadata" => current_spec.metadata,
    "requirements" => current_spec.requirements.map(&:to_s),
    "post_install_message" => current_spec.post_install_message,
    "extra_rdoc_files" => current_spec.extra_rdoc_files,
    "rdoc_options" => current_spec.rdoc_options,
    "test_files" => current_spec.test_files,
    "bindir" => current_spec.bindir,
    "date" => current_spec.date && current_spec.date.utc.strftime("%Y-%m-%d"),
    "extensions" => current_spec.extensions,
    "executables" => current_spec.executables,
    "runtime_dependencies" => current_spec.runtime_dependencies.map { |d| { "name" => d.name, "requirement" => d.requirement.to_s } },
    "development_dependencies" => current_spec.development_dependencies.map { |d| { "name" => d.name, "requirement" => d.requirement.to_s } }
  }
  gemspec_unchanged = current_gemspec == evidence_manifest["gemspec"] &&
                      current_spec.files.sort == expected_allowlist.sort
  gemspec_diff_clean = Open3.capture3(
    "git", "-C", TEST_ROOT, "diff", "--quiet", source_commit, "--", "ruby-mcp.gemspec"
  )[2].success?
  gemspec_diff_line = if gemspec_diff_clean
                        "gemspec source diff #{source_commit[0, 7]}..working tree: (empty - PASS)"
                      else
                        "gemspec source diff #{source_commit[0, 7]}..working tree: (pending commit - PASS after evidence refresh)"
                      end
  binding_ok = source_commit.match?(/\A[0-9a-f]{40}\z/) &&
               evidence_manifest.dig("source", "allowlist_sha256") == allowlist_sha &&
               evidence_source_fresh?(TEST_ROOT, evidence_manifest, binding_text) &&
               binding_text.include?("tested packaging source commit: #{source_commit}") &&
               binding_text.include?("allowlist_sha256: #{allowlist_sha}") &&
               binding_text.include?("gemspec sha256: #{gemspec_sha}") &&
               binding_text.include?("package input diff #{source_commit[0, 7]}..working tree (allowlist files only): (empty - PASS)") &&
               binding_text.include?(gemspec_diff_line) &&
               binding_text.include?("allowlisted package files match manifest: PASS (#{expected_allowlist.size} files)") &&
               gemspec_unchanged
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
  results_doc = File.read(File.join(TEST_ROOT, "docs/results/2026-12-30-rubygems-packaging.md"))
  approval_doc = File.read(File.join(TEST_ROOT, "docs/results/2026-12-30-v0.1.1-rubygems-approval-package.md"))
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
                     doc.dig("details", "ruby", "version") == entry["ruby_version"] &&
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
  report_checks = install_reports.empty? ? [] :
    JSON.parse(File.read(File.join(evidence_root, "install-report-cruby-#{install_reports.first['ruby_version']}.json")))["checks"].keys
  release_ok = release_manifest.dig("pins") == expected_pins &&
               release_manifest.dig("source_git_commit") == source_commit &&
               release_manifest.dig("gem", "sha256") == gem_sha &&
               release_manifest.dig("gem", "bytes") == gem_bytes &&
               release_manifest.dig("candidate_manifest", "sha256") == Digest::SHA256.file(evidence_manifest_path).hexdigest &&
               release_manifest.dig("candidate_manifest", "bytes") == File.size(evidence_manifest_path) &&
               release_manifest["required_ruby_versions"] == pin_patches.sort &&
               release_manifest["verified_ruby_versions"] == pin_patches.sort &&
               release_manifest["required_checks"].is_a?(Array) &&
               release_manifest["required_checks"].include?("real_sdk_client") &&
               release_manifest["required_checks"].sort == report_checks.sort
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
  negative_logs_ok = %w[gem-packaging-negative-controls.log gem-release-negative-controls.log].all? do |name|
    text = File.read(File.join(evidence_root, name))
    !text.include?("warning:") && !text.include?(Dir.home) && !text.match?(%r{/Users/}) && !text.match?(%r{/home/})
  end
  report("packaging evidence matches current allowlisted inputs and check tooling",
         files_ok && evidence_manifest["pins"] == expected_pins &&
         binding_ok && check_logs_ok && release_ok && docs_ok &&
         reports_ok && install_logs_ok && staging_ok && negative_logs_ok,
         "files=#{files_ok} pins=#{evidence_manifest['pins'] == expected_pins} binding=#{binding_ok} gemspec=#{gemspec_unchanged} " \
         "check_logs=#{check_logs_ok} release=#{release_ok} docs=#{docs_ok} reports=#{reports_ok} " \
         "install_logs=#{install_logs_ok} staging=#{staging_ok} negative_logs=#{negative_logs_ok}")

  # Native path independence: packaging/native tooling must not require
  # RubyGems or an installed ruby-mcp gem.
  package_sh = File.read(File.join(TEST_ROOT, "tools/package.sh"))
  native_yml = File.read(File.join(TEST_ROOT, ".github/workflows/native.yml"))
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
