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
require_relative "../../tools/dist_candidate_check"
require_relative "../../tools/gem_install_test"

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
                 RUBY_BIN, GEM_BIN, "build", "aot_mcp.gemspec", "--output", out,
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
  copy_file("aot_mcp.gemspec", repo)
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
  File.write(File.join(repo, "lib/aot_mcp/version.rb"),
             "module AotMCP\n  VERSION = \"#{version}\"\nend\n")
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
  gem_path = File.join(out_dir, "aot_mcp-#{fx[:version]}.gem")
  manifest_path = File.join(out_dir, "aot_mcp-#{fx[:version]}.manifest.json")
  report("positive build emits gem and manifest from clean fixture",
         st.success? && File.file?(gem_path) && File.file?(manifest_path),
         (err + out).lines.first&.strip)

  manifest = File.file?(manifest_path) ? JSON.parse(File.read(manifest_path)) : nil
  gem_sha = File.file?(gem_path) ? Digest::SHA256.file(gem_path).hexdigest : nil
  report("manifest binds exact gem name/version/digest/source/pins",
         manifest.is_a?(Hash) &&
         manifest["schema"] == "aot_mcp-gem-manifest/1" &&
         manifest["kind"] == "candidate" &&
         manifest.dig("artifact", "name") == "aot_mcp" &&
         manifest.dig("artifact", "version") == fx[:version] &&
         manifest.dig("artifact", "filename") == "aot_mcp-#{fx[:version]}.gem" &&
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
         manifest.dig("gemspec", "name") == "aot_mcp" &&
         manifest.dig("gemspec", "version") == fx[:version] &&
         manifest.dig("gemspec", "platform") == "ruby" &&
         manifest.dig("gemspec", "require_paths") == ["lib"] &&
         manifest.dig("gemspec", "required_ruby_version") == ">= 3.4" &&
         manifest.dig("gemspec", "licenses").sort == %w[Apache-2.0 MIT] &&
         manifest.dig("gemspec", "authors") == ["TTBC"] &&
         manifest.dig("gemspec", "homepage") == "https://github.com/ttbc-dev/aot_mcp" &&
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
         files.include?("lib/aot_mcp.rb") &&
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
         !st.success? && err.include?("!= repository AotMCP::VERSION"), err.lines.first&.strip)

  version_repo = clone_dir(repo, File.join(tmp, "version-repo"))
  File.write(File.join(version_repo, "lib/aot_mcp/version.rb"),
             "module AotMCP\n  VERSION = \"1.2.3\"\nend\n")
  _o, err, st = run_tool("verify", gem_path, "--repo", version_repo, "--version", fx[:version])
  report("verify rejects gem version that differs from repository AotMCP::VERSION",
         !st.success? && err.include?("repository AotMCP::VERSION 1.2.3"),
         err.lines.first&.strip)

  dirty = clone_dir(repo, File.join(tmp, "dirty-repo"))
  File.write(File.join(dirty, "lib/aot_mcp.rb"), "# dirty\n")
  dirty_out = File.join(tmp, "dirty-out")
  FileUtils.mkdir_p(dirty_out)
  stale_gem = File.join(dirty_out, "aot_mcp-#{fx[:version]}.gem")
  stale_manifest = File.join(dirty_out, "aot_mcp-#{fx[:version]}.manifest.json")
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
  stale_mismatch_gem = File.join(mismatch_out, "aot_mcp-9.9.9.gem")
  stale_mismatch_manifest = File.join(mismatch_out, "aot_mcp-9.9.9.manifest.json")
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
  collision_gem = File.join(collision_out, "aot_mcp-#{fx[:version]}.gem")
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
  post_manifest = File.join(post_out_dir, "aot_mcp-#{fx[:version]}.manifest.json")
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
  rel_collision_gem = File.join(rel_collision_out, "aot_mcp-#{fx[:version]}.gem")
  File.write(rel_collision_gem, "stale relative gem\n")
  _o, rel_collision_err, rel_collision_st = run_tool(
    "build", "--repo", repo, "--out", "rel-out",
    "--version", fx[:version], "--tag", "v#{fx[:version]}",
    "--source-commit", fx[:commit], "--manifest", "rel-out/aot_mcp-#{fx[:version]}.gem",
    chdir: File.join(tmp, "rel-work")
  )
  rel_collision_ok = !rel_collision_st.success? &&
                     rel_collision_err.include?("must not equal gem output") &&
                     File.read(rel_collision_gem) == "stale relative gem\n"
  rel_dirty = clone_dir(repo, File.join(tmp, "rel-dirty-repo"))
  File.write(File.join(rel_dirty, "lib/aot_mcp.rb"), "# dirty\n")
  rel_cleanup_out = File.join(tmp, "rel-work", "rel-cleanup-out")
  FileUtils.mkdir_p(rel_cleanup_out)
  rel_stale_gem = File.join(rel_cleanup_out, "aot_mcp-#{fx[:version]}.gem")
  rel_stale_manifest = File.join(rel_cleanup_out, "aot_mcp-#{fx[:version]}.manifest.json")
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
  FileUtils.mkdir_p(File.join(traversal_out, "aot_mcp-0.0.0"))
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
    ["homepage", 'spec.homepage = "https://github.com/ttbc-dev/aot_mcp"',
     'spec.homepage = "https://example.invalid/substituted"', "gem homepage"],
    ["summary", 'spec.summary = "AOT-first MCP 2025-11-25 stdio tools server library for Ruby"',
     'spec.summary = "Substituted summary"', "gem summary"]
  ]
  metadata_ok = true
  metadata_rejections.each do |name, from, to, needle_text|
    meta_dir = clone_dir(repo, File.join(tmp, "meta-#{name}-repo"))
    gemspec_path = File.join(meta_dir, "aot_mcp.gemspec")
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
    gemspec_path = File.join(variant_dir, "aot_mcp.gemspec")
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
  gemspec = File.read(File.join(dep_dir, "aot_mcp.gemspec"))
                .sub('spec.required_ruby_version = ">= 3.4"',
                     "spec.required_ruby_version = \">= 3.4\"\n  spec.add_runtime_dependency \"json\", \">= 2.0\"")
  File.write(File.join(dep_dir, "aot_mcp.gemspec"), gemspec)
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
      File.join(direct_dir, "aot_mcp.gemspec"), chdir: direct_dir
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
    ["missing", File.join(tmp, "missing-gem", "aot_mcp-#{fx[:version]}.gem"), ->(path) { FileUtils.mkdir_p(File.dirname(path)) }],
    ["directory", File.join(tmp, "directory-gem", "aot_mcp-#{fx[:version]}.gem"), ->(path) { FileUtils.mkdir_p(path) }]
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
    require "aot_mcp"
    spec = Gem.loaded_specs["aot_mcp"]
    raise "aot_mcp not loaded from isolated GEM_HOME" unless spec && File.realpath(spec.full_gem_path).start_with?(File.realpath(gem_home))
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
         sdk_out.include?("gem-install-test: PASS (15 checks"),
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
    /aot_mcp\s+(?:is|has been)\s+(?:published|available)\s+on\s+rubygems/i
  ]
  docs_to_check = %w[README.md CHANGELOG.md docs/installation.md docs/release-notes/v0.1.1.md]
  doc_texts = docs_to_check.to_h { |rel| [rel, File.read(File.join(TEST_ROOT, rel))] }
  docs_ok = doc_texts.all? do |rel, text|
    disclaimer_markers.any? { |m| text.downcase.include?(m) } &&
      forbidden_claims.none? { |re| text.match?(re) }
  end
  bad_sample = "v0.1.1 is published on RubyGems.org and aot_mcp is available on RubyGems."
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

  report("dist wire driver default version follows AotMCP::VERSION",
         File.read(File.join(TEST_ROOT, "tools", "dist_wire_driver.rb")).include?('require_relative "../lib/aot_mcp/version"') &&
         File.read(File.join(TEST_ROOT, "tools", "dist_wire_driver.rb")).include?("version: AotMCP::VERSION"))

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

  # Historical pre-rename #104 packaging evidence is retained byte-identical.
  # Pin exact SHA256 digests so the historical record cannot drift silently.
  historical_root = File.join(TEST_ROOT, "docs/results/2026-12-30-rubygems-packaging")
  historical_expected = {
    "candidate-source-binding.txt" => "5fabe7f6c767c498700895b81b990639d545ad9ccd25087c457109d0d780a336",
    "check-cruby-3.4.13.txt" => "3dc2a8b6cf7afdcb7d0eb553cf3c78fc02cd0e2a32263aa27ca80c1061f6e85a",
    "check-cruby-4.0.10.txt" => "87b2361da81aa694e5d3e2bbd9457956e8797c9dd9c469ba8906386035908b18",
    "check-cruby-4.1.0.txt" => "ce875f83327128cce62e068b5f37fb2370665708f5ce04428922f83ea432fa49",
    "frozen-oracle-4.1.0.log" => "9fa423b70cac19c7b211946baf7ec14e4efe91df93e1f45018d00ed9fbf5055e",
    "gem-build.log" => "a89799b08004cc8ae118cb85081900cf195d1db08a35b5a5390fe0352bff5dfb",
    "gem-manifest.json" => "66ac5d6ebaa3c18c73f5dd8ed19e4dc0275b9f27c01c1154c25f7c0a81892cd0",
    "gem-packaging-negative-controls.log" => "0e83ebf59ea39f3b3cbbe04625c75679dcec5db179e76485288ba893b639005e",
    "gem-release-manifest.json" => "298780a3d1aad9c8c91666b412d3fde3df5e1531d9bcb26aa06b2e09f86fc6ca",
    "gem-release-negative-controls.log" => "6fcbf9e2d20dfec0564874c5805e19ee89c4242a46d6fd094c0c7d45e05aa026",
    "gem-staging-SHA256SUMS.txt" => "b088d2cd057516a0a9028a1842f9edf83a7f039d9b3518275c6e41fd1b943b68",
    "gem-verify.log" => "bbe651967502ecacb956fd6989cd61aa959c2f91b376e63426406eb82a656ec6",
    "install-cruby-3.4.13.log" => "55a8d833431df11d2eba0c4d943a4a9426f39f70f4d1801ab9630022e632e3d6",
    "install-cruby-4.0.10.log" => "fca74c2d4d8d49736dc7da9e0e0a9c8b13bddf51a7d42addee02870cd710750e",
    "install-cruby-4.1.0.log" => "d639b2e080672d9c6d1ec32108e21ad4faaf632c4c6250f0d887e40db0c70aa3",
    "install-report-cruby-3.4.13.json" => "c85867bc9e7e4e5731d55ab7462c9f8dbecfae28e403ba815786b8d08ee6df68",
    "install-report-cruby-4.0.10.json" => "18afc2b8bf96cd798c074414006d37bdf633088bf6c8d2307b3f3b04d436fc1d",
    "install-report-cruby-4.1.0.json" => "e5b07326f3fe29f7deb1510b661c5fa9f63f8ddb1b842c8ef9e142b3d11cebd6",
    "publish-dry-run-no-tag.log" => "0989451ed24f9682acf7a324a345c89506a0ee3156243e9b384cf3bc23b9fd1f",
    "rubygems-identity.txt" => "31866c9f61bbf6ec8431a6992ac622ca4f806b4160fd776e43404d425279acdd",
    "stage.log" => "42f79320660f9ab8251eac1320386ab685e1f1f13e6a308512f60de5c8715320",
  }
  historical_dir_entries = Dir.children(historical_root).sort
  historical_sha_ok = historical_dir_entries == historical_expected.keys.sort &&
                      historical_expected.all? do |name, sha|
                        path = File.join(historical_root, name)
                        File.file?(path) && !File.symlink?(path) &&
                          Digest::SHA256.file(path).hexdigest == sha
                      end
  historical_doc = File.read(File.join(TEST_ROOT, "docs/results/2026-12-30-rubygems-packaging.md"))
  historical_ok = historical_sha_ok &&
                  historical_doc.include?("gem-manifest.json") &&
                  historical_doc.include?("ruby-mcp-0.1.1.gem")
  historical_doc_expected = {
    "docs/results/2026-12-30-rubygems-packaging.md" => "049f0f9c94b0ef52c2a06fc952a59c409e8ff4e2553fe4248ec634e391dbfec8",
    "docs/results/2026-12-30-v0.1.1-rubygems-approval-package.md" => "81fada0d5343511a4494758d515766ef9cde190f6e2a56814b4882bedabaa6e0"
  }
  historical_ok &&= historical_doc_expected.all? do |rel, sha|
    path = File.join(TEST_ROOT, rel)
    File.file?(path) && Digest::SHA256.file(path).hexdigest == sha
  end
  report("historical #104 pre-rename packaging evidence remains bit-identical",
         historical_ok, "pinned SHA256 mismatch or historical record drift")

  # The rename evidence manifest is validated against its recorded source
  # commit snapshot (not live checkout files), so later valid edits/version
  # or pin bumps do not break this historical verification gate.
  rename_root = File.join(TEST_ROOT, "docs/results/2026-12-30-aot-mcp-rename")
  rename_manifest_path = File.join(rename_root, "gem-manifest.json")
  rename_manifest = File.file?(rename_manifest_path) ? JSON.parse(File.read(rename_manifest_path)) : nil
  rename_release_path = File.join(rename_root, "gem-release-manifest.json")
  rename_release = File.file?(rename_release_path) ? JSON.parse(File.read(rename_release_path)) : nil
  rename_sums_path = File.join(rename_root, "gem-staging-SHA256SUMS.txt")
  rename_sums = File.file?(rename_sums_path) ? File.readlines(rename_sums_path, chomp: true).to_h do |line|
    sha, name = line.split(/\s+/, 2)
    [name, sha]
  end : {}
  pin_keys = %w[spinel_ref spinel_commit cruby_development cruby_minimum_series protocol_revision].sort
  rename_structure_ok = rename_manifest.is_a?(Hash) &&
                        rename_manifest["schema"] == "aot_mcp-gem-manifest/1" &&
                        rename_manifest.dig("artifact", "name") == "aot_mcp" &&
                        rename_manifest.dig("artifact", "filename") == "aot_mcp-#{rename_manifest.dig('artifact', 'version')}.gem" &&
                        rename_manifest.dig("source", "version_source") == "lib/aot_mcp/version.rb AotMCP::VERSION" &&
                        rename_manifest.dig("source", "tree_clean") == true &&
                        rename_manifest.dig("source", "git_commit").to_s.match?(/\A[0-9a-f]{40}\z/) &&
                        rename_manifest["pins"].is_a?(Hash) &&
                        rename_manifest["pins"].keys.sort == pin_keys &&
                        rename_manifest["pins"].values.all? { |v| v.is_a?(String) && !v.empty? } &&
                        rename_manifest.dig("gemspec", "name") == "aot_mcp" &&
                        rename_manifest.dig("gemspec", "homepage") == "https://github.com/ttbc-dev/aot_mcp" &&
                        rename_manifest["files"].is_a?(Array) && !rename_manifest["files"].empty?
  recorded_commit = rename_manifest.is_a?(Hash) ? rename_manifest.dig("source", "git_commit").to_s : ""
  git_commit_available = !recorded_commit.empty? &&
                         Open3.capture3("git", "-C", TEST_ROOT, "cat-file", "-e", "#{recorded_commit}^{commit}")[2].success?
  git_blob = lambda do |rel |
    out, err, st = Open3.capture3("git", "-C", TEST_ROOT, "show", "#{recorded_commit}:#{rel}")
    raise "git show failed: #{err.strip}" unless st.success?
    out.b
  end
  snapshot_files_ok = true
  snapshot_tree_ok = true
  snapshot_pins_ok = true
  snapshot_allowlist_ok = true
  if rename_structure_ok && git_commit_available
    allowlist_snapshot = git_blob.call("packaging/gem_files.txt").force_encoding("UTF-8")
                                                              .lines.map(&:strip).reject(&:empty?)
    snapshot_allowlist_ok = rename_manifest.dig("source", "allowlist_sha256") ==
                              Digest::SHA256.hexdigest(git_blob.call("packaging/gem_files.txt")) &&
                            rename_manifest["files"].map { |e| e["path"] }.sort == allowlist_snapshot.sort
    snapshot_files_ok = rename_manifest["files"].all? do |entry|
      blob = git_blob.call(entry["path"])
      entry["sha256"] == Digest::SHA256.hexdigest(blob) && entry["bytes"] == blob.bytesize
    rescue StandardError
      false
    end
    begin
      libs, _e, st = Open3.capture3("git", "-C", TEST_ROOT, "ls-tree", "-r", "--name-only",
                                    recorded_commit, "--", "lib")
      pairs = st.success? ? libs.lines.map(&:strip).reject(&:empty?).sort.map { |p| [p, p] } : []
      %w[examples/stdio_server.rb].each do |p|
        exists = Open3.capture3("git", "-C", TEST_ROOT, "cat-file", "-e", "#{recorded_commit}:#{p}")[2].success?
        pairs << [p, p] if exists
      end
      tool_list, _e2, tst = Open3.capture3("git", "-C", TEST_ROOT, "ls-tree", "-r", "--name-only",
                                           recorded_commit, "--", "examples/stdio_server/tools")
      if tst.success?
        tool_list.lines.map(&:strip).reject(&:empty?).sort.each do |p|
          pairs << [p, p] if p.end_with?(".rb")
        end
      end
      session = "examples/stdio_server/session.jsonl"
      if Open3.capture3("git", "-C", TEST_ROOT, "cat-file", "-e", "#{recorded_commit}:#{session}")[2].success?
        pairs << ["examples/session.jsonl", session]
      end
      listing = pairs.sort_by(&:first).map do |packaged, source|
        "#{Digest::SHA256.hexdigest(git_blob.call(source))}  #{packaged}\n"
      end.join
      snapshot_tree_ok = rename_manifest.dig("source", "source_tree_sha256") == Digest::SHA256.hexdigest(listing)
    rescue StandardError
      snapshot_tree_ok = false
    end
    begin
      pins_snapshot = JSON.parse(git_blob.call("docs/pins/toolchain.json"))
      series = (pins_snapshot.dig("cruby", "supported_series") || []).map { |s| s["latest_patch"].to_s }.reject(&:empty?)
      expected_pins_snapshot = {
        "spinel_ref" => pins_snapshot.dig("spinel", "ref").to_s,
        "spinel_commit" => pins_snapshot.dig("spinel", "commit").to_s,
        "cruby_development" => pins_snapshot.dig("cruby", "development", "version").to_s,
        "cruby_minimum_series" => series.min_by { |v| v.split(".").map(&:to_i) }.to_s,
        "protocol_revision" => pins_snapshot["protocol_revision"].to_s
      }
      snapshot_pins_ok = rename_manifest["pins"] == expected_pins_snapshot
    rescue StandardError
      snapshot_pins_ok = false
    end
  end
  rename_pinned_ok = rename_manifest.is_a?(Hash) && rename_release.is_a?(Hash) &&
                     Digest::SHA256.file(rename_manifest_path).hexdigest ==
                       "fc0281d40abd236f64413dfcc90bf5397ce429800baa8f6e12d884d3883fe27b" &&
                     Digest::SHA256.file(rename_release_path).hexdigest ==
                       "0dc803cb0d66ed87fcb1215792e2cb695aff17530e59b3865ed661c40ec36ad0"
  snapshot_ok = rename_structure_ok && rename_pinned_ok &&
                (!git_commit_available || (snapshot_files_ok && snapshot_tree_ok && snapshot_pins_ok && snapshot_allowlist_ok))
  report("rename packaging evidence manifest matches its recorded source commit snapshot",
         snapshot_ok,
         "pinned=#{rename_pinned_ok} commit_available=#{git_commit_available} structure=#{rename_structure_ok} files=#{snapshot_files_ok} tree=#{snapshot_tree_ok} pins=#{snapshot_pins_ok} allowlist=#{snapshot_allowlist_ok}")

  # Cross-validate the rename release manifest, install reports, staging
  # checksums and check logs against that same recorded gem identity.
  rename_release_ok = rename_structure_ok && rename_release.is_a?(Hash) &&
                      rename_release["schema"] == "aot_mcp-gem-release-manifest/1" &&
                      rename_release.dig("gem", "name") == "aot_mcp" &&
                      rename_release.dig("gem", "version") == rename_manifest.dig("artifact", "version") &&
                      rename_release.dig("gem", "filename") == rename_manifest.dig("artifact", "filename") &&
                      rename_release.dig("gem", "sha256") == rename_manifest.dig("artifact", "sha256") &&
                      rename_release.dig("gem", "bytes") == rename_manifest.dig("artifact", "bytes") &&
                      rename_release.dig("candidate_manifest", "sha256") == Digest::SHA256.file(rename_manifest_path).hexdigest &&
                      rename_release.dig("candidate_manifest", "bytes") == File.size(rename_manifest_path) &&
                      rename_release["source_git_commit"] == recorded_commit &&
                      rename_release["source_tree_sha256"] == rename_manifest.dig("source", "source_tree_sha256") &&
                      rename_release["pins"] == rename_manifest["pins"] &&
                      rename_release["required_checks"].is_a?(Array) &&
                      rename_release["required_checks"].include?("unrelated_ruby_mcp_coexistence") &&
                      rename_release["verified_ruby_versions"] == %w[3.4.13 4.0.10 4.1.0] &&
                      rename_release["required_ruby_versions"] == %w[3.4.13 4.0.10 4.1.0]
  rename_reports_ok = rename_release_ok && %w[3.4.13 4.0.10 4.1.0].all? do |version|
    name = "install-report-#{version}.json"
    path = File.join(rename_root, "install-report-cruby-#{version}.json")
    next false unless File.file?(path)
    doc = JSON.parse(File.read(path))
    entry = rename_release["install_reports"].find { |r| r["name"] == name }
    entry && entry["ruby_version"] == version &&
      entry["sha256"] == Digest::SHA256.file(path).hexdigest &&
      entry["bytes"] == File.size(path) &&
      doc["schema"] == "aot_mcp-gem-install-report/1" &&
      doc["verdict"] == "PASS" &&
      doc.dig("details", "gem", "filename") == rename_manifest.dig("artifact", "filename") &&
      doc.dig("details", "gem", "sha256") == rename_manifest.dig("artifact", "sha256") &&
      doc.dig("details", "gem", "bytes") == rename_manifest.dig("artifact", "bytes") &&
      doc.dig("details", "ruby", "version") == version &&
      doc["checks"] == rename_release["required_checks"].to_h { |c| [c, "PASS"] }
  end
  rename_checksums_ok = rename_release_ok && begin
    expected = (rename_release["assets"].map { |a| a["name"] } + ["gem-release-manifest.json"]).sort
    rename_sums.keys.sort == expected &&
      rename_sums[rename_manifest.dig("artifact", "filename")] == rename_manifest.dig("artifact", "sha256") &&
      rename_sums["gem-candidate-manifest.json"] == Digest::SHA256.file(rename_manifest_path).hexdigest &&
      rename_sums["gem-release-manifest.json"] == Digest::SHA256.file(rename_release_path).hexdigest &&
      rename_release["install_reports"].all? do |r|
        rename_sums[r["name"]] == r["sha256"] &&
          File.size(File.join(rename_root, "install-report-cruby-#{r['ruby_version']}.json")) == r["bytes"]
      end
  end
  # These hashes pin the committed local macOS arm64 evidence snapshot bytes
  # (not cross-platform byte reproducibility); refresh evidence explicitly
  # rather than regenerating logs in place.
  check_log_expected_sha = {
    "3.4.13" => "dd42f17931e1f131ffbfe7920ea9e72167a73a82ea4be1db4ebfaa684c2934c9",
    "4.0.10" => "79d61584a1e574f6508bbd6f2625e9a3bc63f79401868f66cca731f0e3a578e0",
    "4.1.0" => "9304ac29b723491caaae93b48a63bf68b1873624a2369f283707018ab06176dd"
  }
  rename_check_logs_ok = %w[3.4.13 4.0.10 4.1.0].all? do |version|
    path = File.join(rename_root, "check-cruby-#{version}.txt")
    next false unless File.file?(path)
    text = File.read(path)
    Digest::SHA256.file(path).hexdigest == check_log_expected_sha.fetch(version) &&
      text.include?("PASS runtime is a supported CRuby series (3.4.x / 4.0.x / 4.1.x) — #{version}") &&
      text.include?("PASS gemspec version/allowlist/metadata") &&
      text.include?("PASS self-test test/cruby_only/aot_mcp_isolation_test.rb") &&
      text.include?("PASS self-test test/cruby_only/gem_packaging_test.rb") &&
      text.include?("PASS self-test test/cruby_only/release_automation_test.rb") &&
      text.include?("PASS doc links") &&
      text.include?("check: all green")
  end
  report("rename evidence release manifest, install reports, staging checksums and check logs are bound",
         rename_release_ok && rename_reports_ok && rename_checksums_ok && rename_check_logs_ok,
         "release=#{rename_release_ok} reports=#{rename_reports_ok} checksums=#{rename_checksums_ok} check_logs=#{rename_check_logs_ok}")

  source_guard_ok = GemInstallTest.source_checkout_path?(TEST_ROOT, TEST_ROOT) &&
                    GemInstallTest.source_checkout_path?(File.join(TEST_ROOT, "lib"), TEST_ROOT) &&
                    !GemInstallTest.source_checkout_path?(File.join(TEST_ROOT, ".tmp", "vendored"), TEST_ROOT) &&
                    !GemInstallTest.source_checkout_path?(File.join(TEST_ROOT, "vendor", "bundle", "ruby", "3.4.0", "gems", "aot_mcp-0.1.1"), TEST_ROOT)
  Dir.mktmpdir("aot-source-guard-symlink") do |dir|
    link = File.join(dir, "repo-link")
    File.symlink(TEST_ROOT, link)
    source_guard_ok &&= GemInstallTest.source_checkout_path?(TEST_ROOT, link) &&
                        GemInstallTest.source_checkout_path?(link, TEST_ROOT) &&
                        GemInstallTest.source_checkout_path?(File.join(link, "lib"), TEST_ROOT)
  end
  report("Bundler source-checkout guard rejects repo root/lib (including symlinks) while allowing vendored/temp paths",
         source_guard_ok)

  # Native path independence: packaging/native tooling must not require
  # RubyGems or an installed aot_mcp gem.
  package_sh = File.read(File.join(TEST_ROOT, "tools/package.sh"))
  native_yml = File.read(File.join(TEST_ROOT, ".github/workflows/native.yml"))
  native_independent = !package_sh.match?(/gem\s+(install|push)|rubygems|aot_mcp\.gemspec/i) &&
                       !native_yml.match?(/gem\s+install\s+["']?aot_mcp|aot_mcp\.gemspec|bundle\s+install/i)
  report("native packaging/CI path remains independent of RubyGems", native_independent)
end

if FAILED.empty?
  puts "gem_packaging_test: PASS"
  exit 0
else
  puts "gem_packaging_test: FAIL (#{FAILED.length})"
  exit 1
end
