#!/usr/bin/env ruby
# frozen_string_literal: true

# Advisory Spinel upstream compatibility lane controls (issue #105).
# Plain-Ruby assertions driving tools/spinel_compat.rb against local git
# fixtures, fabricated PASS/FAIL observations and fake compilers (no
# network, no real Spinel toolchain) plus static checks on
# .github/workflows/spinel-compatibility.yml, the ledger and developer
# documentation. Prints "spinel_compat_test: PASS" only when every
# control holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require "yaml"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = ENV["RUBY"] && !ENV["RUBY"].empty? ? ENV["RUBY"] : RbConfig.ruby
TOOL = File.join(ROOT, "tools/spinel_compat.rb")
WORKFLOW = File.join(ROOT, ".github/workflows/spinel-compatibility.yml")
LEDGER = File.join(ROOT, "docs/compatibility/last-known-verified.json")
PINS = File.join(ROOT, "docs/pins/toolchain.json")
DOC = File.join(ROOT, "docs/spinel-compatibility.md")
FAILED = []
MASTER_CRON = "17 4 * * *"
STABLE_CRON = "43 6 * * 1"
SCHEMA_DISCOVERY = "ruby-mcp-spinel-compat-discovery/1"
SCHEMA_DECISION = "ruby-mcp-spinel-compat-decision/1"
SCHEMA_OBSERVATION = "ruby-mcp-spinel-compat-observation/1"
SCHEMA_SUMMARY = "ruby-mcp-spinel-compat-summary/1"
SCHEMA_LEDGER = "ruby-mcp-spinel-compatibility-ledger/1"

OUTCOME_ENV = {
  "architecture" => "SPINEL_COMPAT_OUTCOME_ARCHITECTURE",
  "fetch_upstream" => "SPINEL_COMPAT_OUTCOME_FETCH_UPSTREAM",
  "decide" => "SPINEL_COMPAT_OUTCOME_DECIDE",
  "build_deps" => "SPINEL_COMPAT_OUTCOME_BUILD_DEPS",
  "build_compile" => "SPINEL_COMPAT_OUTCOME_BUILD_COMPILE",
  "build_install" => "SPINEL_COMPAT_OUTCOME_BUILD_INSTALL",
  "spinel_version" => "SPINEL_COMPAT_OUTCOME_SPINEL_VERSION",
  "cruby_product" => "SPINEL_COMPAT_OUTCOME_CRUBY_PRODUCT",
  "cruby_oracle" => "SPINEL_COMPAT_OUTCOME_CRUBY_ORACLE",
  "native_product" => "SPINEL_COMPAT_OUTCOME_NATIVE_PRODUCT",
  "native_smoke" => "SPINEL_COMPAT_OUTCOME_NATIVE_SMOKE",
  "quickstart" => "SPINEL_COMPAT_OUTCOME_QUICKSTART",
  "wire" => "SPINEL_COMPAT_OUTCOME_WIRE",
  "standalone" => "SPINEL_COMPAT_OUTCOME_STANDALONE"
}.freeze

ALL_CHECKS = %w[
  architecture fetch_upstream decide build_deps build_compile build_install
  spinel_version cruby_matrix cruby_product cruby_oracle native_product
  native_smoke quickstart wire standalone
].freeze

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_tool(*args, env: {})
  Open3.capture3(env, RUBY_BIN, TOOL, *args, chdir: ROOT)
end

def read_json(path)
  JSON.parse(File.read(path))
end

def write_json(path, doc)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, JSON.pretty_generate(doc) + "\n")
  path
end

def git_run(repo, *args)
  out, err, status = Open3.capture3(
    "git", "-C", repo,
    "-c", "user.email=t@example.com", "-c", "user.name=t",
    "-c", "commit.gpgsign=false", *args
  )
  raise "git #{args.join(' ')} failed: #{err}" unless status.success?
  out.strip
end

def git_init(path, branch)
  FileUtils.mkdir_p(path)
  git_run(path, "init", "-q")
  git_run(path, "symbolic-ref", "HEAD", "refs/heads/#{branch}")
end

def commit_file(repo, rel, content, message)
  path = File.join(repo, rel)
  FileUtils.mkdir_p(File.dirname(path))
  File.write(path, content)
  git_run(repo, "add", rel)
  git_run(repo, "commit", "-qm", message)
  git_run(repo, "rev-parse", "HEAD")
end

def make_bare(work, bare)
  _out, err, status = Open3.capture3("git", "init", "-q", "--bare", bare)
  raise err unless status.success?
  git_run(work, "push", "-q", bare, "--all")
  git_run(work, "push", "-q", bare, "--tags")
  git_run(bare, "config", "uploadpack.allowAnySHA1InWant", "true")
end

Dir.mktmpdir("spinel-compat-test") do |tmp|
  fresh_dir = lambda do |name|
    dir = File.join(tmp, name)
    FileUtils.rm_rf(dir)
    FileUtils.mkdir_p(dir)
    dir
  end

  # --- local git fixtures --------------------------------------------
  up_work = File.join(tmp, "upstream-work")
  git_init(up_work, "master")
  up_tag_sha = commit_file(up_work, "Makefile",
                           "PRISM_VERSION ?= 1.9.0\nRBS_VERSION ?= 4.0.1\n",
                           "stable release commit")
  git_run(up_work, "tag", "-a", "v2026.12.01", "-m", "release v2026.12.01")
  up_master_sha = commit_file(up_work, "Makefile",
                              "PRISM_VERSION ?= 1.9.1\nRBS_VERSION ?= 4.0.2\n",
                              "master head commit")
  up_bare = File.join(tmp, "upstream.git")
  make_bare(up_work, up_bare)

  up_src = File.join(tmp, "upstream-src")
  FileUtils.mkdir_p(up_src)
  File.write(File.join(up_src, "Makefile"),
             "PRISM_VERSION ?= 1.9.0\nRBS_VERSION ?= 4.0.1\n")

  src_work = File.join(tmp, "source-work")
  git_init(src_work, "main")
  src_main_sha = commit_file(src_work, "lib/a.rb", "a = 1\n", "main one")
  src_main_tree = git_run(src_work, "rev-parse", "HEAD^{tree}")
  git_run(src_work, "tag", "v0.1.0")
  git_run(src_work, "checkout", "-qb", "feature")
  src_feature_sha = commit_file(src_work, "lib/a.rb", "a = 2\n", "feature two")
  git_run(src_work, "tag", "v0.2.0")
  git_run(src_work, "checkout", "-q", "main")
  src_bare = File.join(tmp, "ruby-mcp.git")
  make_bare(src_work, src_bare)

  empty_bare = File.join(tmp, "empty.git")
  _o, _e, st = Open3.capture3("git", "init", "-q", "--bare", empty_bare)
  raise "empty bare repo init failed" unless st.success?

  no_tags_work = File.join(tmp, "notags-work")
  git_init(no_tags_work, "main")
  commit_file(no_tags_work, "lib/a.rb", "a = 1\n", "only main")
  no_tags_bare = File.join(tmp, "notags.git")
  make_bare(no_tags_work, no_tags_bare)

  releases_fixture = write_json(File.join(tmp, "releases.json"), {
    "id" => 12345,
    "name" => "Spinel v2026.12.01",
    "tag_name" => "v2026.12.01",
    "draft" => false,
    "prerelease" => false,
    "published_at" => "2026-12-01T00:00:00Z"
  })
  draft_fixture = write_json(File.join(tmp, "release-draft.json"), {
    "id" => 12346, "name" => "Draft", "tag_name" => "v9.9.9",
    "draft" => true, "prerelease" => false,
    "published_at" => "2026-12-02T00:00:00Z"
  })
  missing_tag_fixture = write_json(File.join(tmp, "release-missing.json"), {
    "id" => 12347, "name" => "Missing", "tag_name" => "v9.9.9",
    "draft" => false, "prerelease" => false,
    "published_at" => "2026-12-02T00:00:00Z"
  })
  bad_tag_fixture = write_json(File.join(tmp, "release-badtag.json"), {
    "id" => 12348, "name" => "Bad", "tag_name" => "../evil",
    "draft" => false, "prerelease" => false,
    "published_at" => "2026-12-02T00:00:00Z"
  })

  fake_ruby = lambda do |version|
    path = File.join(tmp, "fake-ruby-#{version}")
    File.write(path, "#!/bin/sh\necho \"ruby #{version} (fake) [arm64-darwin25]\"\n")
    File.chmod(0o755, path)
    path
  end
  ruby34 = fake_ruby.call("3.4.13")
  ruby40 = fake_ruby.call("4.0.10")
  ruby41 = fake_ruby.call("4.1.0")
  pins = read_json(PINS)
  pins_commit = pins.dig("spinel", "commit")

  # --- discover -------------------------------------------------------
  puts "== discover =="
  discovery_out = File.join(tmp, "discovery-main.json")
  gh_out = File.join(tmp, "discovery-gh.txt")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "main",
    "--out", discovery_out, "--github-output", gh_out
  )
  doc = File.file?(discovery_out) ? read_json(discovery_out) : {}
  gh_lines = File.file?(gh_out) ? File.read(gh_out).lines.to_h { |l| l.strip.split("=", 2) } : {}
  report("discover schedule master resolves source main and upstream master once",
         st.success? && doc["schema"] == SCHEMA_DISCOVERY && doc["status"] == "PASS" &&
         doc["event"] == "schedule" && doc["track"] == "master" &&
         doc.dig("source", "mode") == "main" && doc.dig("source", "sha") == src_main_sha &&
         doc.dig("source", "tree") == src_main_tree &&
         doc.dig("upstream", "resolution") == "git_ls_remote" &&
         doc.dig("upstream", "sha") == up_master_sha && doc.dig("upstream", "tag").nil? &&
         doc.dig("committed_pin_for_comparison", "commit") == pins_commit &&
         gh_lines["status"] == "PASS" && gh_lines["track"] == "master" &&
         gh_lines["source_sha"] == src_main_sha && gh_lines["upstream_sha"] == up_master_sha,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  stable_out = File.join(tmp, "discovery-stable.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", STABLE_CRON,
    "--source-mode", "main", "--releases-fixture", releases_fixture,
    "--out", stable_out
  )
  stable_doc = File.file?(stable_out) ? read_json(stable_out) : {}
  report("discover stable schedule peels latest release tag to exact commit",
         st.success? && stable_doc["track"] == "stable" &&
         stable_doc.dig("upstream", "resolution") == "github_release_api+git_ls_remote" &&
         stable_doc.dig("upstream", "tag") == "v2026.12.01" &&
         stable_doc.dig("upstream", "ref") == "refs/tags/v2026.12.01" &&
         stable_doc.dig("upstream", "sha") == up_tag_sha &&
         stable_doc.dig("upstream", "release", "tag_name") == "v2026.12.01",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  tag_out = File.join(tmp, "discovery-published-tag.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "published-tag", "--out", tag_out
  )
  tag_doc = File.file?(tag_out) ? read_json(tag_out) : {}
  report("discover published-tag selects latest semantic vX.Y.Z tag",
         st.success? && tag_doc.dig("source", "mode") == "published-tag" &&
         tag_doc.dig("source", "ref") == "v0.2.0" &&
         tag_doc.dig("source", "tag") == "v0.2.0" &&
         tag_doc.dig("source", "sha") == src_feature_sha,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  explicit_out = File.join(tmp, "discovery-explicit-branch.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "explicit", "--source-ref", "feature",
    "--out", explicit_out
  )
  explicit_doc = File.file?(explicit_out) ? read_json(explicit_out) : {}
  report("discover explicit branch resolves to exact source commit/tree",
         st.success? && explicit_doc.dig("source", "mode") == "explicit" &&
         explicit_doc.dig("source", "ref") == "feature" &&
         explicit_doc.dig("source", "sha") == src_feature_sha,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  explicit_sha_out = File.join(tmp, "discovery-explicit-sha.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "explicit", "--source-ref", src_main_sha,
    "--out", explicit_sha_out
  )
  explicit_sha_doc = File.file?(explicit_sha_out) ? read_json(explicit_sha_out) : {}
  report("discover explicit full SHA resolves to exact source commit/tree",
         st.success? && explicit_sha_doc.dig("source", "sha") == src_main_sha &&
         explicit_sha_doc.dig("source", "tree") == src_main_tree,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  manual_out = File.join(tmp, "discovery-manual-sha.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "workflow_dispatch", "--dispatch-track", "stable",
    "--source-mode", "main", "--upstream-sha", up_tag_sha,
    "--out", manual_out
  )
  manual_doc = File.file?(manual_out) ? read_json(manual_out) : {}
  report("discover manual full upstream SHA bypasses floating resolution",
         st.success? && manual_doc["track"] == "stable" &&
         manual_doc.dig("upstream", "resolution") == "manual_sha" &&
         manual_doc.dig("upstream", "sha") == up_tag_sha &&
         manual_doc.dig("upstream", "tag").nil?,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  # discover failure paths
  bad_sha_out = File.join(tmp, "discovery-bad-sha.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "workflow_dispatch", "--dispatch-track", "master",
    "--source-mode", "main", "--upstream-sha", "abc123",
    "--out", bad_sha_out
  )
  bad_sha_doc = File.file?(bad_sha_out) ? read_json(bad_sha_out) : {}
  report("discover rejects short manual upstream SHA with failure evidence",
         st.exitstatus == 2 && bad_sha_doc["status"] == "FAIL" &&
         bad_sha_doc["classification"] == "infrastructure_setup" &&
         bad_sha_doc["stage"] == "input_validation" &&
         bad_sha_doc.dig("failure", "message").to_s.include?("40-hex"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  ref_out = File.join(tmp, "discovery-bad-ref.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "main", "--source-ref", "feature",
    "--out", ref_out
  )
  ref_doc = File.file?(ref_out) ? read_json(ref_out) : {}
  report("discover rejects --source-ref outside explicit mode",
         st.exitstatus == 2 && ref_doc["status"] == "FAIL" &&
         ref_doc["stage"] == "input_validation",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  unsafe_out = File.join(tmp, "discovery-unsafe-ref.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "explicit", "--source-ref", "--upload-pack=evil",
    "--out", unsafe_out
  )
  unsafe_doc = File.file?(unsafe_out) ? read_json(unsafe_out) : {}
  report("discover rejects unsafe explicit refs",
         st.exitstatus == 2 && unsafe_doc["status"] == "FAIL" &&
         unsafe_doc["stage"] == "input_validation",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  sched_out = File.join(tmp, "discovery-bad-schedule.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", "0 0 * * *",
    "--source-mode", "main", "--out", sched_out
  )
  sched_doc = File.file?(sched_out) ? read_json(sched_out) : {}
  report("discover rejects unknown schedule values",
         st.exitstatus == 2 && sched_doc["status"] == "FAIL" &&
         sched_doc["stage"] == "input_validation",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  event_out = File.join(tmp, "discovery-bad-event.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "push", "--source-mode", "main", "--out", event_out
  )
  event_doc = File.file?(event_out) ? read_json(event_out) : {}
  report("discover rejects non-schedule/non-dispatch events",
         st.exitstatus == 2 && event_doc["status"] == "FAIL" &&
         event_doc["stage"] == "input_validation",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  missing_master_out = File.join(tmp, "discovery-no-master.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", empty_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "main", "--out", missing_master_out
  )
  missing_master_doc = File.file?(missing_master_out) ? read_json(missing_master_out) : {}
  report("discover fails closed with infrastructure_setup when upstream ref is absent",
         st.exitstatus == 3 && missing_master_doc["status"] == "FAIL" &&
         missing_master_doc["classification"] == "infrastructure_setup" &&
         missing_master_doc["stage"] == "upstream_discovery",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  draft_out = File.join(tmp, "discovery-draft.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", STABLE_CRON,
    "--source-mode", "main", "--releases-fixture", draft_fixture,
    "--out", draft_out
  )
  draft_doc = File.file?(draft_out) ? read_json(draft_out) : {}
  report("discover rejects draft/prerelease latest release fixture",
         st.exitstatus == 3 && draft_doc["status"] == "FAIL" &&
         draft_doc["classification"] == "infrastructure_setup" &&
         draft_doc.dig("failure", "message").to_s.include?("draft or prerelease"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  missing_tag_out = File.join(tmp, "discovery-missing-tag.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", STABLE_CRON,
    "--source-mode", "main", "--releases-fixture", missing_tag_fixture,
    "--out", missing_tag_out
  )
  missing_tag_doc = File.file?(missing_tag_out) ? read_json(missing_tag_out) : {}
  report("discover fails closed when release tag does not resolve",
         st.exitstatus == 3 && missing_tag_doc["status"] == "FAIL" &&
         missing_tag_doc["classification"] == "infrastructure_setup",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  bad_tag_out = File.join(tmp, "discovery-bad-tag.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", STABLE_CRON,
    "--source-mode", "main", "--releases-fixture", bad_tag_fixture,
    "--out", bad_tag_out
  )
  bad_tag_doc = File.file?(bad_tag_out) ? read_json(bad_tag_out) : {}
  report("discover rejects invalid release tag names",
         st.exitstatus == 3 && bad_tag_doc["status"] == "FAIL" &&
         bad_tag_doc["classification"] == "infrastructure_setup",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  no_tags_out = File.join(tmp, "discovery-no-tags.json")
  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", no_tags_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "published-tag", "--out", no_tags_out
  )
  no_tags_doc = File.file?(no_tags_out) ? read_json(no_tags_out) : {}
  report("discover published-tag fails closed when no vX.Y.Z tag exists",
         st.exitstatus == 3 && no_tags_doc["status"] == "FAIL" &&
         no_tags_doc["classification"] == "infrastructure_setup",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  _out, err, st = run_tool(
    "discover", "--repo", ROOT,
    "--upstream-url", up_bare, "--ruby-mcp-url", src_bare,
    "--event-name", "schedule", "--schedule", MASTER_CRON,
    "--source-mode", "main"
  )
  report("discover requires --out",
         st.exitstatus == 2 && err.include?("--out is required"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  # --- decide ---------------------------------------------------------
  puts "== decide =="
  source_sha = src_main_sha
  source_tree = src_main_tree
  up_sha = up_tag_sha
  decide_base = [
    "--repo", ROOT, "--track", "stable",
    "--upstream-sha", up_sha, "--upstream-tag", "v2026.12.01",
    "--upstream-ref", "refs/tags/v2026.12.01", "--upstream-repo", up_bare,
    "--source-ref", "main", "--source-sha", source_sha, "--source-tree", source_tree,
    "--upstream-src", up_src, "--cruby-supported", "3.4.13,4.0.10,4.1.0",
    "--cruby-build-host", "4.0.10",
    "--cruby-oracle", "4.1.0 --enable-frozen-string-literal"
  ]
  empty_ledger = File.join(tmp, "empty-ledger.json")
  dec_linux_out = File.join(tmp, "decide-linux.json")
  dec_linux_gh = File.join(tmp, "decide-linux-gh.txt")
  _out, err, st = run_tool(
    "decide", *decide_base, "--target", "linux-x86_64",
    "--ledger", empty_ledger, "--now", "2026-12-30T00:00:00Z",
    "--out", dec_linux_out, "--github-output", dec_linux_gh
  )
  dec_linux = File.file?(dec_linux_out) ? read_json(dec_linux_out) : {}
  dec_gh = File.file?(dec_linux_gh) ? File.read(dec_linux_gh).lines.to_h { |l| l.strip.split("=", 2) } : {}
  report("decide without evidence requests VERIFY and reports no last verified",
         st.success? && dec_linux["schema"] == SCHEMA_DECISION &&
         dec_linux["status"] == "VERIFY" && dec_linux["decision"] == "verify" &&
         dec_linux["skip"] == false && dec_linux["new_pass"] == false &&
         dec_linux["current_evidence"] == false && dec_linux["stale"] == true &&
         dec_linux["last_verified"].nil? && dec_linux["last_verified_stale"] == true &&
         dec_linux["upstream_changed_since_last_verified"] == true &&
         dec_linux["max_age_days"] == 30 &&
         dec_linux.dig("tuple", "compiler_deps") == { "prism" => "1.9.0", "rbs" => "4.0.1" } &&
         dec_linux.dig("tuple", "platform") == "linux-x86_64" &&
         dec_linux.dig("tuple", "cruby_supported") == %w[3.4.13 4.0.10 4.1.0] &&
         dec_linux.dig("tuple", "cruby_build_host") == "4.0.10" &&
         dec_linux.dig("tuple", "cruby_oracle").start_with?("4.1.0 ") &&
         dec_linux["tuple_sha256"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
         dec_gh["status"] == "VERIFY" && dec_gh["skip"] == "false" &&
         dec_gh["stale"] == "true" && dec_gh["tuple_sha256"] == dec_linux["tuple_sha256"] &&
         dec_gh["last_verified_upstream_sha"] == "",
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  dec_darwin_out = File.join(tmp, "decide-darwin.json")
  _out, err, st = run_tool(
    "decide", *decide_base, "--target", "darwin-arm64",
    "--ledger", empty_ledger, "--now", "2026-12-30T00:00:00Z",
    "--out", dec_darwin_out
  )
  dec_darwin = File.file?(dec_darwin_out) ? read_json(dec_darwin_out) : {}
  report("decide platform is part of the exact tuple",
         st.success? && dec_darwin["status"] == "VERIFY" &&
         dec_darwin.dig("tuple", "platform") == "darwin-arm64" &&
         dec_darwin["tuple_sha256"] != dec_linux["tuple_sha256"],
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  # decide input validation
  decide_bad = lambda do |name, overrides = {}, extra = []|
    out_path = File.join(tmp, "decide-bad-#{name}.json")
    args = decide_base.dup
    overrides.each do |flag, value|
      idx = args.index(flag)
      if value.nil?
        args.delete_at(idx)
        args.delete_at(idx)
      elsif idx
        args[idx + 1] = value
      else
        args += [flag, value]
      end
    end
    _o, e, s = run_tool("decide", *args, "--target", "linux-x86_64",
                        "--ledger", empty_ledger, "--out", out_path, *extra)
    [s, e, out_path]
  end
  st_bad, err_bad, _ = decide_bad.call("track", "--track" => "nightly")
  report("decide rejects invalid track",
         st_bad.exitstatus == 2 && err_bad.include?("invalid track"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")
  st_bad, err_bad, _ = decide_bad.call("sha", "--upstream-sha" => "abc")
  report("decide rejects non-40-hex upstream SHA",
         st_bad.exitstatus == 2 && err_bad.include?("40-hex"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")
  st_bad, err_bad, _ = decide_bad.call("src", "--upstream-src" => nil)
  report("decide requires upstream source for compiler dependency metadata",
         st_bad.exitstatus == 2 && err_bad.include?("--upstream-src required"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")
  st_bad, err_bad, _ = decide_bad.call("cruby", "--cruby-supported" => "")
  report("decide requires supported CRuby matrix input",
         st_bad.exitstatus == 2 && err_bad.include?("--cruby-supported required"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  no_makefile_src = fresh_dir.call("no-makefile-src")
  st_bad, err_bad, _ = decide_bad.call("makefile", "--upstream-src" => no_makefile_src)
  report("decide classifies missing upstream Makefile as compiler dependency failure",
         st_bad.exitstatus == 3 &&
         err_bad.include?("upstream_compiler_runtime_dependency"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")
  bad_makefile_src = fresh_dir.call("bad-makefile-src")
  File.write(File.join(bad_makefile_src, "Makefile"), "all:\n\techo hi\n")
  st_bad, err_bad, _ = decide_bad.call("deps", "--upstream-src" => bad_makefile_src)
  report("decide classifies unreadable PRISM/RBS versions as compiler dependency failure",
         st_bad.exitstatus == 3 &&
         err_bad.include?("PRISM_VERSION"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  malformed_ledger = write_json(File.join(tmp, "bad-ledger.json"), {
    "schema" => "wrong-schema"
  })
  st_bad, err_bad, _ = decide_bad.call("ledger", {}, ["--ledger", malformed_ledger])
  report("decide fails closed on malformed ledger schema",
         st_bad.exitstatus == 3 && err_bad.include?("ledger schema mismatch"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  # --- record ---------------------------------------------------------
  puts "== record =="
  record_env = lambda do |overrides = {}|
    base = {
      "RUBY_34" => nil, "RUBY_40" => nil, "RUBY_41" => nil,
      "SPINEL_COMPAT_TRACK" => "stable",
      "SPINEL_COMPAT_UPSTREAM_REPO" => up_bare,
      "SPINEL_COMPAT_UPSTREAM_SHA" => up_sha,
      "SPINEL_COMPAT_UPSTREAM_TAG" => "v2026.12.01",
      "SPINEL_COMPAT_UPSTREAM_REF" => "refs/tags/v2026.12.01",
      "SPINEL_COMPAT_SOURCE_MODE" => "main",
      "SPINEL_COMPAT_SOURCE_REF" => "main",
      "SPINEL_COMPAT_SOURCE_SHA" => source_sha,
      "SPINEL_COMPAT_SOURCE_TREE" => source_tree,
      "SPINEL_COMPAT_DISCOVERED_AT" => "2026-12-30T00:00:00Z",
      "SPINEL_COMPAT_RUNNER_LABEL" => "ubuntu-24.04",
      "SPINEL_COMPAT_SYSTEM" => "Linux",
      "SPINEL_COMPAT_MACHINE" => "x86_64",
      "SPINEL_COMPAT_CRUBY_PATHS" => "3.4.13=#{ruby34};4.0.10=#{ruby40};4.1.0=#{ruby41}",
      "SPINEL_COMPAT_STARTED_AT" => "2026-12-30T00:00:00Z",
      "SPINEL_COMPAT_RUN_URL" => "https://github.com/ttbc-dev/ruby-mcp/actions/runs/100",
      "SPINEL_COMPAT_DECISION" => nil
    }
    OUTCOME_ENV.each_value { |key| base[key] = "success" }
    base.merge(overrides)
  end

  # PASS observation for linux-x86_64 (with sanitization/truncation/budget fixtures)
  raw_l = fresh_dir.call("raw-linux")
  ev_l = fresh_dir.call("ev-linux")
  secret_text = "home=#{ENV['HOME']} repo=#{ROOT} token=ghp_#{'a' * 24} " \
                "auth=Bearer abc.def authorization: Basic zzz\n"
  File.write(File.join(raw_l, "build-deps.stdout.log"), secret_text)
  File.write(File.join(raw_l, "build-compile.stdout.log"), "x" * 20_000)
  File.write(File.join(raw_l, "spinel-version.stdout.log"),
             "spinel unreleased (22e95820) [fake cc]\n")
  40.times do |i|
    File.write(File.join(raw_l, format("extra-%02d.log", i)), "y" * 15_000)
  end
  obs_l_path = File.join(tmp, "obs-linux.json")
  _out, err, st = run_tool(
    "record", "--repo", ROOT, "--raw-dir", raw_l, "--evidence-dir", ev_l,
    "--decision", dec_linux_out, "--out", obs_l_path,
    env: record_env.call("SPINEL_COMPAT_TARGET" => "linux-x86_64")
  )
  obs_l = File.file?(obs_l_path) ? read_json(obs_l_path) : {}
  logs_l = obs_l["logs"].is_a?(Array) ? obs_l["logs"] : []
  build_deps_log = logs_l.find { |l| l["name"] == "build-deps.stdout.log" }
  build_compile_log = logs_l.find { |l| l["name"] == "build-compile.stdout.log" }
  omitted_logs = logs_l.select { |l| l["omitted"] }
  sanitized_build_deps = if build_deps_log && build_deps_log["path"]
                           File.read(File.join(ev_l, build_deps_log["path"]))
                         else
                           ""
                         end
  sanitized_compile = if build_compile_log && build_compile_log["path"]
                        File.read(File.join(ev_l, build_compile_log["path"]))
                      else
                        ""
                      end
  report("record writes PASS observation with all checks and exact tuple binding",
         st.success? && obs_l["schema"] == SCHEMA_OBSERVATION &&
         obs_l["status"] == "PASS" && obs_l["classification"].nil? &&
         obs_l["reason"].nil? && obs_l["track"] == "stable" &&
         obs_l["target"] == "linux-x86_64" &&
         obs_l.dig("source", "commit") == source_sha &&
         obs_l.dig("source", "tree") == source_tree &&
         obs_l.dig("upstream", "sha") == up_sha &&
         obs_l.dig("upstream", "tag") == "v2026.12.01" &&
         obs_l["tuple"] == dec_linux["tuple"] &&
         obs_l["tuple_sha256"] == dec_linux["tuple_sha256"] &&
         obs_l.dig("known_good_pin_comparison", "pinned_commit") == pins_commit &&
         obs_l.dig("known_good_pin_comparison", "same_as_pin") == false &&
         obs_l.dig("cruby", "pinned_supported") == %w[3.4.13 4.0.10 4.1.0] &&
         obs_l.dig("cruby", "provided_versions") == %w[3.4.13 4.0.10 4.1.0] &&
         obs_l.dig("cruby", "build_host_version") == "4.0.10" &&
         obs_l.dig("cruby", "oracle") == "4.1.0 --enable-frozen-string-literal" &&
         obs_l.dig("compiler", "version_output") == "spinel unreleased (22e95820) [fake cc]" &&
         ALL_CHECKS.all? { |c| obs_l.dig("checks", c, "status") == "PASS" } &&
         obs_l.dig("timestamps", "started_at") == "2026-12-30T00:00:00Z" &&
         obs_l["failure_summaries"] == [],
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip} status=#{obs_l['status']}")

  report("record sanitizes uploaded logs and redacts tokens/home/repo paths",
         build_deps_log && build_deps_log["path"] &&
         !sanitized_build_deps.include?(ENV["HOME"].to_s) &&
         !sanitized_build_deps.include?(ROOT) &&
         !sanitized_build_deps.include?("ghp_#{'a' * 24}") &&
         sanitized_build_deps.include?("[REDACTED_TOKEN]") &&
         sanitized_build_deps.include?("Bearer [REDACTED]"),
         "log=#{build_deps_log.inspect}")

  report("record bounds per-file logs with truncation counters",
         build_compile_log && build_compile_log["truncated"] == true &&
         build_compile_log["bytes_original"] == 20_000 &&
         build_compile_log["bytes_kept"] == sanitized_compile.bytesize &&
         build_compile_log["bytes_kept"] < 20_000 &&
         build_compile_log["bytes_kept"] <= 16_384 + 128,
         build_compile_log.inspect)

  kept_total = logs_l.sum { |l| l["bytes_kept"].to_i }
  report("record enforces the total evidence byte budget",
         !omitted_logs.empty? &&
         omitted_logs.all? { |l| l["path"].nil? && l["bytes_kept"] == 0 && l["truncated"] == true } &&
         kept_total <= 512 * 1024,
         "kept=#{kept_total} omitted=#{omitted_logs.size}")

  # PASS observation for darwin-arm64
  raw_d = fresh_dir.call("raw-darwin")
  ev_d = fresh_dir.call("ev-darwin")
  File.write(File.join(raw_d, "spinel-version.stdout.log"),
             "spinel unreleased (22e95820) [fake cc]\n")
  obs_d_path = File.join(tmp, "obs-darwin.json")
  _out, err, st = run_tool(
    "record", "--repo", ROOT, "--raw-dir", raw_d, "--evidence-dir", ev_d,
    "--decision", dec_darwin_out, "--out", obs_d_path,
    env: record_env.call(
      "SPINEL_COMPAT_TARGET" => "darwin-arm64",
      "SPINEL_COMPAT_RUNNER_LABEL" => "macos-15",
      "SPINEL_COMPAT_SYSTEM" => "Darwin",
      "SPINEL_COMPAT_MACHINE" => "arm64"
    )
  )
  obs_d = File.file?(obs_d_path) ? read_json(obs_d_path) : {}
  report("record writes PASS observation for darwin-arm64 target",
         st.success? && obs_d["status"] == "PASS" &&
         obs_d["target"] == "darwin-arm64" &&
         obs_d.dig("platform", "system") == "Darwin" &&
         obs_d.dig("platform", "machine") == "arm64" &&
         obs_d["tuple"] == dec_darwin["tuple"] &&
         obs_d["tuple_sha256"] == dec_darwin["tuple_sha256"],
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  record_case = lambda do |name, outcomes, logs: {}, env_extra: {}, decision: nil|
    raw = fresh_dir.call("raw-#{name}")
    ev = fresh_dir.call("ev-#{name}")
    logs.each do |fname, text|
      FileUtils.mkdir_p(File.dirname(File.join(raw, fname)))
      File.write(File.join(raw, fname), text)
    end
    out_path = File.join(tmp, "obs-#{name}.json")
    overrides = { "SPINEL_COMPAT_TARGET" => "linux-x86_64" }.merge(env_extra)
    outcomes.each { |check, value| overrides[OUTCOME_ENV.fetch(check)] = value }
    args = ["record", "--repo", ROOT, "--raw-dir", raw, "--evidence-dir", ev,
            "--out", out_path]
    args += ["--decision", decision] if decision
    _o, e, s = run_tool(*args, env: record_env.call(overrides))
    [s, File.file?(out_path) ? read_json(out_path) : {}, e]
  end

  failure_cases = [
    ["build_compile", { "build_compile" => "failure" },
     { "build-compile.stderr.log" => "error: invalid byte sequence\n" },
     "FAIL", "upstream_compiler_runtime_dependency"],
    ["build_deps_network", { "build_deps" => "failure" },
     { "build-deps.stderr.log" => "curl: (6) Could not resolve host: rubygems.org\n" },
     "FAIL", "runner_network_capacity_timeout"],
    ["build_deps_missing", { "build_deps" => "failure" },
     { "build-deps.stderr.log" => "404 Not Found\n" },
     "FAIL", "upstream_compiler_runtime_dependency"],
    ["cruby_product", { "cruby_product" => "failure" },
     { "cruby-product.stdout.log" => "Assertion failed: expected\n" },
     "FAIL", "ruby_mcp_or_tooling"],
    ["native_only", { "native_product" => "failure" },
     { "native-product.stderr.log" => "compile error\n" },
     "FAIL", "upstream_compiler_runtime_dependency"],
    ["wire_native_compile", { "wire" => "failure" },
     { "wire-4.0.10.stderr.log" => "wire native: COMPILE-FAIL\n" },
     "FAIL", "upstream_compiler_runtime_dependency"],
    ["fetch_network", { "fetch_upstream" => "failure" },
     { "fetch-upstream.stderr.log" => "fatal: unable to access: Could not resolve host: github.com\n" },
     "FAIL", "runner_network_capacity_timeout"],
    ["fetch_mismatch", { "fetch_upstream" => "failure" },
     { "fetch-upstream.stderr.log" => "resolved upstream SHA mismatch: abc != def\n" },
     "FAIL", "infrastructure_setup"],
    ["architecture", { "architecture" => "failure" }, {},
     "FAIL", "runner_network_capacity_timeout"],
    ["timeout_marker", { "build_compile" => "failure" },
     { "build-compile.timeout" => "timeout\n" },
     "TIMEOUT", "runner_network_capacity_timeout"],
    ["timeout_log", { "native_product" => "failure" },
     { "native-product.stderr.log" => "RUN-TIMEOUT (900s)\n" },
     "TIMEOUT", "runner_network_capacity_timeout"],
    ["cancelled", { "native_product" => "cancelled" }, {},
     "CANCELLED", nil]
  ]
  failure_cases.each do |name, outcomes, logs, want_status, want_class|
    st_case, obs, err_case = record_case.call(name, outcomes, logs: logs)
    first_check = ALL_CHECKS.find do |c|
      %w[FAIL TIMEOUT CANCELLED UNKNOWN].include?(obs.dig("checks", c, "status"))
    end
    summary_entry = Array(obs["failure_summaries"]).find { |f| f["check"] == first_check }
    ok = !st_case.success? &&
         obs["status"] == want_status &&
         obs["classification"] == want_class &&
         summary_entry && summary_entry["classification"] == want_class
    report("record classifies #{name} as #{want_status}/#{want_class || 'none'}", ok,
           "exit=#{st_case.exitstatus} status=#{obs['status'].inspect} " \
           "class=#{obs['classification'].inspect} err=#{err_case.lines.first&.strip}")
  end

  # native failure while CRuby also failed => ruby_mcp_or_tooling for native entry
  st_case, obs, _err = record_case.call(
    "native_with_cruby_fail",
    { "cruby_product" => "failure", "native_product" => "failure" },
    logs: { "cruby-product.stdout.log" => "cruby failed\n",
            "native-product.stderr.log" => "native failed\n" }
  )
  native_entry = Array(obs["failure_summaries"]).find { |f| f["check"] == "native_product" }
  cruby_entry = Array(obs["failure_summaries"]).find { |f| f["check"] == "cruby_product" }
  report("record attributes native failure to tooling when CRuby leg already failed",
         !st_case.success? && obs["classification"] == "ruby_mcp_or_tooling" &&
         cruby_entry && cruby_entry["classification"] == "ruby_mcp_or_tooling" &&
         native_entry && native_entry["classification"] == "ruby_mcp_or_tooling",
         "status=#{obs['status'].inspect} native=#{native_entry.inspect}")

  # missing outcome -> UNKNOWN, never silent PASS
  st_case, obs, _err = record_case.call(
    "missing_outcome", { "architecture" => "" }
  )
  report("record reports UNKNOWN/infrastructure_setup when a required check did not run",
         !st_case.success? && obs["status"] == "UNKNOWN" &&
         obs["classification"] == "infrastructure_setup" &&
         obs["reason"].to_s.include?("architecture"),
         "status=#{obs['status'].inspect} reason=#{obs['reason'].inspect}")

  # skip decision -> SKIPPED, never new PASS
  skip_decision = write_json(File.join(tmp, "decision-skip.json"), dec_linux.merge(
    "status" => "SKIPPED", "decision" => "skip", "skip" => true,
    "reason" => "current exact-tuple evidence verified at 2026-12-30T00:00:00Z"
  ))
  st_case, obs, _err = record_case.call(
    "skip", {}, decision: skip_decision
  )
  verify_checks = %w[build_deps build_compile build_install spinel_version cruby_matrix
                     cruby_product cruby_oracle native_product native_smoke quickstart
                     wire standalone]
  report("record marks skipped verification as SKIPPED (never a new PASS)",
         st_case.success? && obs["status"] == "SKIPPED" &&
         obs["classification"].nil? && obs["skip"].is_a?(Hash) &&
         obs["skip"]["reason"].include?("current exact-tuple evidence") &&
         verify_checks.all? { |c| obs.dig("checks", c, "status") == "SKIPPED" } &&
         obs.dig("checks", "architecture", "status") == "PASS",
         "exit=#{st_case.exitstatus} status=#{obs['status'].inspect}")

  # missing supported CRuby in matrix
  st_case, obs, _err = record_case.call(
    "missing_cruby", {},
    env_extra: { "SPINEL_COMPAT_CRUBY_PATHS" => "3.4.13=#{ruby34}" }
  )
  report("record fails closed when a pinned supported CRuby is missing from the probe",
         !st_case.success? && obs.dig("checks", "cruby_matrix", "status") == "FAIL" &&
         obs.dig("checks", "cruby_matrix", "detail").to_s.include?("4.0.10") &&
         obs.dig("checks", "cruby_matrix", "detail").to_s.include?("4.1.0") &&
         obs["classification"] == "ruby_mcp_or_tooling",
         "status=#{obs['status'].inspect} detail=#{obs.dig('checks', 'cruby_matrix', 'detail').inspect}")

  ["4.1.1", "4.1.0dev", "4.1.0p1"].each do |wrong_version|
    ruby41_wrong = fake_ruby.call(wrong_version)
    st_case, obs, _err = record_case.call(
      "cruby_mismatch_#{wrong_version}", {},
      env_extra: { "SPINEL_COMPAT_CRUBY_PATHS" => "3.4.13=#{ruby34};4.0.10=#{ruby40};4.1.0=#{ruby41_wrong}" }
    )
    expected_reported = wrong_version == "4.1.1" ? %q{"4.1.1"} : "nil"
    report("record fails closed when pinned CRuby reports #{wrong_version} instead of 4.1.0",
           !st_case.success? && obs.dig("checks", "cruby_matrix", "status") == "FAIL" &&
           obs.dig("checks", "cruby_matrix", "detail").to_s.include?("4.1.0") &&
           obs.dig("checks", "cruby_matrix", "detail").to_s.include?("4.1.0=#{expected_reported}") &&
           obs["classification"] == "ruby_mcp_or_tooling",
           "status=#{obs['status'].inspect} detail=#{obs.dig('checks', 'cruby_matrix', 'detail').inspect}")
  end

  # --- update-ledger and status --------------------------------------
  puts "== update-ledger and status =="
  ledger_path = File.join(tmp, "ledger.json")
  FileUtils.cp(LEDGER, ledger_path)
  pins_before = Digest::SHA256.file(PINS).hexdigest
  _out, err, st = run_tool(
    "update-ledger",
    "--ledger", ledger_path, "--track", "stable",
    "--run-url", "https://github.com/ttbc-dev/ruby-mcp/actions/runs/100",
    "--evidence-artifact", "spinel-compat-evidence-100",
    "--observation", "linux-x86_64=#{obs_l_path}",
    "--observation", "darwin-arm64=#{obs_d_path}",
    "--require-targets", "linux-x86_64,darwin-arm64",
    "--verified-at", "2026-12-30T00:00:00Z",
    "--now", "2026-12-30T00:05:00Z"
  )
  ledger_doc = File.file?(ledger_path) ? read_json(ledger_path) : {}
  last = ledger_doc.dig("tracks", "stable", "last_verified") || {}
  report("update-ledger records PASS evidence for both targets and leaves pins untouched",
         st.success? && ledger_doc["schema"] == SCHEMA_LEDGER &&
         ledger_doc["updated_at"].to_s.match?(/\A\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z\z/) &&
         last["upstream_sha"] == up_sha && last["upstream_tag"] == "v2026.12.01" &&
         last["source_commit"] == source_sha && last["source_tree"] == source_tree &&
         last["verified_at"] == "2026-12-30T00:00:00Z" &&
         last["run_url"] == "https://github.com/ttbc-dev/ruby-mcp/actions/runs/100" &&
         last["evidence_artifact"] == "spinel-compat-evidence-100" &&
         last["targets"] == %w[darwin-arm64 linux-x86_64] &&
         last.dig("compiler_deps", "prism") == "1.9.0" &&
         last["cruby_supported"] == %w[3.4.13 4.0.10 4.1.0] &&
         last["cruby_build_host"] == "4.0.10" &&
         last["cruby_oracle"] == "4.1.0 --enable-frozen-string-literal" &&
         last["tuple_sha256_by_target"].keys.sort == %w[darwin-arm64 linux-x86_64] &&
         ledger_doc["evidence"].size == 2 &&
         ledger_doc["evidence"].values.all? { |e| e["status"] == "PASS" && e["track"] == "stable" } &&
         ledger_doc["notes"].is_a?(Array) &&
         Digest::SHA256.file(PINS).hexdigest == pins_before,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  update_neg = lambda do |name, args, observations: nil, ledger: nil, track: "stable"|
    led = ledger || begin
      p = File.join(tmp, "ledger-neg-#{name}.json")
      FileUtils.cp(ledger_path, p)
      p
    end
    cmd = ["update-ledger", "--ledger", led, "--track", track,
           "--require-targets", "linux-x86_64,darwin-arm64"]
    if observations
      observations.each { |spec| cmd += ["--observation", spec] }
    end
    cmd += args
    _o, e, s = run_tool(*cmd)
    [s, e, led]
  end
  write_obs_variant = lambda do |name, source_path, mutate|
    doc = read_json(source_path)
    mutate.call(doc)
    write_json(File.join(tmp, "obs-var-#{name}.json"), doc)
  end

  fail_obs = write_obs_variant.call("fail", obs_l_path, lambda do |d|
    d["status"] = "FAIL"
    d["classification"] = "upstream_compiler_runtime_dependency"
  end)
  st_neg, err_neg, _ = update_neg.call("nonpass", [], observations: ["linux-x86_64=#{fail_obs}"])
  report("update-ledger refuses non-PASS observation",
         st_neg.exitstatus == 3 && err_neg.include?("only PASS"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call("missing", [], observations: ["linux-x86_64=#{obs_l_path}"])
  report("update-ledger refuses missing required target evidence",
         st_neg.exitstatus == 3 && err_neg.include?("missing required PASS target"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  bad_digest = write_obs_variant.call("digest", obs_l_path, lambda do |d|
    d["tuple_sha256"] = "0" * 64
  end)
  st_neg, err_neg, _ = update_neg.call("digest", [], observations: ["linux-x86_64=#{bad_digest}"])
  report("update-ledger refuses observation tuple digest mismatch",
         st_neg.exitstatus == 3 && err_neg.include?("tuple_sha256 mismatch"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call("target", [], observations: ["darwin-arm64=#{obs_l_path}"])
  report("update-ledger refuses observation target mismatch",
         st_neg.exitstatus == 3 && err_neg.include?("target mismatch"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call("track", [], observations: ["linux-x86_64=#{obs_l_path}"],
                                       track: "master")
  report("update-ledger refuses observation track mismatch",
         st_neg.exitstatus == 3 && err_neg.include?("track mismatch"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  bad_checks = write_obs_variant.call("checks", obs_l_path, lambda do |d|
    d["checks"]["wire"]["status"] = "FAIL"
  end)
  st_neg, err_neg, _ = update_neg.call("checks", [], observations: ["linux-x86_64=#{bad_checks}"])
  report("update-ledger refuses observation with non-PASS required checks",
         st_neg.exitstatus == 3 && err_neg.include?("does not contain PASS required checks"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  disagree = write_obs_variant.call("disagree", obs_d_path, lambda do |d|
    d["upstream"]["sha"] = up_master_sha
  end)
  st_neg, err_neg, _ = update_neg.call(
    "disagree", [],
    observations: ["linux-x86_64=#{obs_l_path}", "darwin-arm64=#{disagree}"]
  )
  report("update-ledger refuses observations disagreeing on upstream SHA",
         st_neg.exitstatus == 3 && err_neg.include?("disagree on upstream SHA"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call(
    "duplicate", [],
    observations: ["linux-x86_64=#{obs_l_path}", "linux-x86_64=#{obs_l_path}"]
  )
  report("update-ledger rejects duplicate observation targets",
         st_neg.exitstatus == 2 && err_neg.include?("duplicate observation target"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call("unknown", [], observations: ["solaris=#{obs_l_path}"])
  report("update-ledger rejects unknown target",
         st_neg.exitstatus == 2 && err_neg.include?("unknown target"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call("badtrack", [], observations: ["linux-x86_64=#{obs_l_path}"],
                                       track: "nightly")
  report("update-ledger rejects invalid track",
         st_neg.exitstatus == 2 && err_neg.include?("invalid track"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call(
    "pins", [], observations: ["linux-x86_64=#{obs_l_path}"],
    ledger: PINS
  )
  report("update-ledger refuses to treat docs/pins/toolchain.json as ledger",
         st_neg.exitstatus == 3 && err_neg.include?("refusing to use"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  bad_json_obs = File.join(tmp, "obs-bad-json.json")
  File.write(bad_json_obs, "{not json")
  st_neg, err_neg, _ = update_neg.call("badjson", [], observations: ["linux-x86_64=#{bad_json_obs}"])
  report("update-ledger fails closed on malformed observation JSON",
         st_neg.exitstatus == 3 && err_neg.include?("not valid JSON"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  missing_obs = File.join(tmp, "obs-absent.json")
  st_neg, err_neg, _ = update_neg.call("absent", [], observations: ["linux-x86_64=#{missing_obs}"])
  report("update-ledger fails closed on missing observation file",
         st_neg.exitstatus == 3 && err_neg.include?("absent"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  st_neg, err_neg, _ = update_neg.call(
    "verified_at", ["--verified-at", "not-a-time"],
    observations: ["linux-x86_64=#{obs_l_path}", "darwin-arm64=#{obs_d_path}"]
  )
  report("update-ledger validates explicit verified_at timestamp",
         st_neg.exitstatus == 3 && err_neg.include?("ISO8601"),
         "exit=#{st_neg.exitstatus} err=#{err_neg.lines.first&.strip}")

  # decide with current ledger
  dec_skip_out = File.join(tmp, "decide-skip.json")
  dec_skip_gh = File.join(tmp, "decide-skip-gh.txt")
  _out, err, st = run_tool(
    "decide", *decide_base, "--target", "linux-x86_64",
    "--ledger", ledger_path, "--now", "2026-12-30T12:00:00Z",
    "--out", dec_skip_out, "--github-output", dec_skip_gh
  )
  dec_skip = File.file?(dec_skip_out) ? read_json(dec_skip_out) : {}
  skip_gh = File.file?(dec_skip_gh) ? File.read(dec_skip_gh).lines.to_h { |l| l.strip.split("=", 2) } : {}
  report("decide skips current exact-tuple evidence without presenting a new PASS",
         st.success? && dec_skip["status"] == "SKIPPED" &&
         dec_skip["decision"] == "skip" && dec_skip["skip"] == true &&
         dec_skip["new_pass"] == false && dec_skip["current_evidence"] == true &&
         dec_skip["stale"] == false && dec_skip["matched_evidence"].is_a?(Hash) &&
         dec_skip.dig("last_verified", "upstream_sha") == up_sha &&
         dec_skip["last_verified_stale"] == false &&
         dec_skip["upstream_changed_since_last_verified"] == false &&
         dec_skip["reason"].to_s.include?("current exact-tuple evidence") &&
         skip_gh["status"] == "SKIPPED" && skip_gh["skip"] == "true" &&
         skip_gh["last_verified_upstream_sha"] == up_sha,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip} status=#{dec_skip['status'].inspect}")

  dec_force_out = File.join(tmp, "decide-force.json")
  _out, err, st = run_tool(
    "decide", *decide_base, "--target", "linux-x86_64", "--force",
    "--ledger", ledger_path, "--now", "2026-12-30T12:00:00Z",
    "--out", dec_force_out
  )
  dec_force = File.file?(dec_force_out) ? read_json(dec_force_out) : {}
  report("decide --force bypasses skip for manual re-verification",
         st.success? && dec_force["status"] == "VERIFY" &&
         dec_force["skip"] == false && dec_force["current_evidence"] == true &&
         dec_force["reason"].to_s.include?("manual force re-verification requested"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  dec_stale_out = File.join(tmp, "decide-stale.json")
  _out, err, st = run_tool(
    "decide", *decide_base, "--target", "linux-x86_64",
    "--ledger", ledger_path, "--now", "2027-02-05T00:00:00Z",
    "--out", dec_stale_out
  )
  dec_stale = File.file?(dec_stale_out) ? read_json(dec_stale_out) : {}
  report("decide re-verifies stale exact-tuple evidence and reports staleness",
         st.success? && dec_stale["status"] == "VERIFY" &&
         dec_stale["current_evidence"] == false && dec_stale["stale"] == true &&
         dec_stale["last_verified_stale"] == true &&
         dec_stale["stale_reason"].to_s.include?("stale exact-tuple evidence") &&
         dec_stale["stale_reason"].to_s.include?("> 30d"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip} reason=#{dec_stale['stale_reason'].inspect}")

  # master track max age 2 days (same tuple evidence re-labeled as master fixture)
  master_ledger = write_json(File.join(tmp, "ledger-master.json"),
                             read_json(ledger_path).tap do |l|
                               l["tracks"]["master"]["last_verified"] =
                                 l["tracks"]["stable"]["last_verified"].dup
                               l["tracks"]["stable"]["last_verified"] = nil
                               l["evidence"].each_value { |e| e["track"] = "master" }
                             end)
  dec_master_fresh = File.join(tmp, "decide-master-fresh.json")
  _out, err, st = run_tool(
    "decide", *(decide_base.map { |a| a == "stable" ? "master" : a }),
    "--target", "linux-x86_64", "--ledger", master_ledger,
    "--now", "2026-12-31T00:00:00Z", "--out", dec_master_fresh
  )
  dm_fresh = File.file?(dec_master_fresh) ? read_json(dec_master_fresh) : {}
  dec_master_stale = File.join(tmp, "decide-master-stale.json")
  _out2, err2, st2 = run_tool(
    "decide", *(decide_base.map { |a| a == "stable" ? "master" : a }),
    "--target", "linux-x86_64", "--ledger", master_ledger,
    "--now", "2027-01-02T00:00:00Z", "--out", dec_master_stale
  )
  dm_stale = File.file?(dec_master_stale) ? read_json(dec_master_stale) : {}
  report("decide applies master 2-day policy age separately from stable",
         st.success? && dm_fresh["status"] == "SKIPPED" &&
         dm_fresh["max_age_days"] == 2 &&
         st2.success? && dm_stale["status"] == "VERIFY" &&
         dm_stale["max_age_days"] == 2 &&
         dm_stale["last_verified_stale"] == true &&
         dm_stale["stale_reason"].to_s.include?("> 2d"),
         "fresh=#{dm_fresh['status'].inspect} stale=#{dm_stale['status'].inspect} " \
         "reason=#{dm_stale['stale_reason'].inspect} err=#{err.lines.first&.strip}")

  dec_changed_out = File.join(tmp, "decide-changed.json")
  changed_base = decide_base.map { |a| a == up_sha ? up_master_sha : a }
  _out, err, st = run_tool(
    "decide", *changed_base, "--target", "linux-x86_64",
    "--ledger", ledger_path, "--now", "2026-12-30T12:00:00Z",
    "--out", dec_changed_out
  )
  dec_changed = File.file?(dec_changed_out) ? read_json(dec_changed_out) : {}
  report("decide reports upstream revision change against last verified revision",
         st.success? && dec_changed["status"] == "VERIFY" &&
         dec_changed["current_evidence"] == false &&
         dec_changed["upstream_changed_since_last_verified"] == true &&
         dec_changed["last_verified_stale"] == false &&
         dec_changed["reason"].to_s.include?("upstream revision changed since last verified"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip} reason=#{dec_changed['reason'].inspect}")

  tampered_ledger = write_json(File.join(tmp, "ledger-tampered.json"),
                               read_json(ledger_path).tap do |l|
                                 l["evidence"].each_value { |e| e["tuple"]["platform"] = "tampered" }
                               end)
  st_bad, err_bad, _ = decide_bad.call("tampered", {}, ["--ledger", tampered_ledger])
  report("decide fails closed when ledger evidence tuple digest is tampered",
         st_bad.exitstatus == 3 && err_bad.include?("tuple digest mismatch"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  # status command
  status_out = File.join(tmp, "status-empty.json")
  _out, err, st = run_tool(
    "status", "--ledger", LEDGER, "--now", "2026-12-30T00:00:00Z",
    "--out", status_out
  )
  status_doc = File.file?(status_out) ? read_json(status_out) : {}
  report("status reports no known verified revision for empty committed ledger",
         st.success? && status_doc["schema"] == "ruby-mcp-spinel-compat-status/1" &&
         status_doc.dig("tracks", "master", "status") == "none" &&
         status_doc.dig("tracks", "stable", "status") == "none" &&
         status_doc.dig("tracks", "stable", "stale") == true &&
         status_doc["gap_policy"].to_s.include?("No continuous compatibility"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  _out, err, st = run_tool(
    "status", "--ledger", ledger_path, "--track", "stable",
    "--now", "2026-12-30T12:00:00Z"
  )
  status_now = begin
    JSON.parse(_out)
  rescue JSON::ParserError
    {}
  end
  report("status reports fresh last-known-verified stable revision and age",
         st.success? && status_now["tracks"].keys == ["stable"] &&
         status_now.dig("tracks", "stable", "upstream_sha") == up_sha &&
         status_now.dig("tracks", "stable", "upstream_tag") == "v2026.12.01" &&
         status_now.dig("tracks", "stable", "source_commit") == source_sha &&
         status_now.dig("tracks", "stable", "stale") == false &&
         status_now.dig("tracks", "stable", "max_age_days") == 30 &&
         status_now.dig("tracks", "stable", "verified_at") == "2026-12-30T00:00:00Z" &&
         status_now.dig("tracks", "stable", "run_url").to_s.include?("/runs/100"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  _out, err, st = run_tool(
    "status", "--ledger", ledger_path, "--track", "stable",
    "--now", "2027-02-05T00:00:00Z"
  )
  status_stale = begin
    JSON.parse(_out)
  rescue JSON::ParserError
    {}
  end
  report("status marks last-known-verified revision stale past policy age",
         st.success? && status_stale.dig("tracks", "stable", "stale") == true &&
         status_stale.dig("tracks", "stable", "age_days").to_f > 30,
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  _o, err_bad, st_bad = run_tool("status", "--ledger", malformed_ledger)
  report("status fails closed on malformed ledger",
         st_bad.exitstatus == 3 && err_bad.include?("ledger schema mismatch"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  _o, err_bad, st_bad = run_tool("status", "--bogus")
  report("status rejects unknown option",
         st_bad.exitstatus == 2 && err_bad.include?("unknown status option"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  # --- summary --------------------------------------------------------
  puts "== summary =="
  summary_case = lambda do |name, observations:, ledger: ledger_path,
                            discover_result: "success", probe_result: "success",
                            upstream_sha: up_sha, now: "2026-12-30T12:00:00Z",
                            discovery_doc: nil|
    root = fresh_dir.call("summary-#{name}")
    observations.each do |target, obs|
      write_json(File.join(root, target, "observation.json"), obs) if obs
    end
    write_json(File.join(root, "discovery", "discovery.json"), discovery_doc) if discovery_doc
    out_path = File.join(tmp, "summary-#{name}.json")
    md_path = File.join(tmp, "summary-#{name}.md")
    args = [
      "summary", "--track", "stable", "--evidence-root", root,
      "--ledger", ledger, "--upstream-sha", upstream_sha,
      "--upstream-tag", "v2026.12.01", "--source-ref", "main",
      "--source-commit", source_sha, "--source-tree", source_tree,
      "--discover-result", discover_result, "--probe-result", probe_result,
      "--now", now, "--run-url", "https://github.com/ttbc-dev/ruby-mcp/actions/runs/100",
      "--out", out_path, "--markdown-out", md_path
    ]
    _o, e, s = run_tool(*args)
    doc = File.file?(out_path) ? read_json(out_path) : {}
    md = File.file?(md_path) ? File.read(md_path) : ""
    [s, doc, md, e]
  end

  st_sum, sum_pass, md_pass, err_sum = summary_case.call(
    "pass", observations: { "linux-x86_64" => obs_l, "darwin-arm64" => obs_d }
  )
  report("summary joins PASS observations and reports fresh verified revision without gap",
         st_sum.success? && sum_pass["schema"] == SCHEMA_SUMMARY &&
         sum_pass["status"] == "PASS" && sum_pass["classification"].nil? &&
         sum_pass["target_statuses"].values.all? { |v| v["status"] == "PASS" } &&
         sum_pass.dig("ledger", "last_known_verified", "upstream_sha") == up_sha &&
         sum_pass.dig("ledger", "last_verified_stale") == false &&
         sum_pass.dig("ledger", "gap_since_last_verified") == false &&
         md_pass.include?("## Spinel upstream compatibility — stable (PASS)") &&
         md_pass.include?("| linux-x86_64 | PASS |") &&
         md_pass.include?("| darwin-arm64 | PASS |") &&
         md_pass.include?("Gap since last verified: **NO**") &&
         md_pass.include?("Advisory lane only") &&
         !md_pass.include?("Skipped checks are not new PASS results"),
         "exit=#{st_sum.exitstatus} err=#{err_sum.lines.first&.strip} status=#{sum_pass['status'].inspect}")

  partial_d = read_json(obs_d_path).merge(
    "status" => "SKIPPED", "classification" => nil, "reason" => "skipped on current evidence"
  )
  st_sum, sum_partial, md_partial, _err = summary_case.call(
    "partial", observations: { "linux-x86_64" => obs_l, "darwin-arm64" => partial_d }
  )
  report("summary reports PARTIAL when one target is skipped and another verified",
         st_sum.success? && sum_partial["status"] == "PARTIAL" &&
         sum_partial["classification"].nil? &&
         sum_partial.dig("target_statuses", "darwin-arm64", "status") == "SKIPPED" &&
         md_partial.include?("Skipped checks are not new PASS results") &&
         md_partial.include?("not a full PASS"),
         "exit=#{st_sum.exitstatus} status=#{sum_partial['status'].inspect}")

  skip_l = read_json(obs_l_path).merge("status" => "SKIPPED", "classification" => nil)
  skip_d = read_json(obs_d_path).merge("status" => "SKIPPED", "classification" => nil)
  st_sum, sum_skip, md_skip, _err = summary_case.call(
    "skipped", observations: { "linux-x86_64" => skip_l, "darwin-arm64" => skip_d }
  )
  report("summary reports SKIPPED when all targets reused current evidence",
         st_sum.success? && sum_skip["status"] == "SKIPPED" &&
         md_skip.include?("Skipped checks are not new PASS results"),
         "exit=#{st_sum.exitstatus} status=#{sum_skip['status'].inspect}")

  fail_d = read_json(obs_d_path).merge(
    "status" => "FAIL", "classification" => "upstream_compiler_runtime_dependency",
    "reason" => "native_product FAIL",
    "failure_summaries" => [{ "check" => "native_product", "status" => "FAIL",
                              "classification" => "upstream_compiler_runtime_dependency" }]
  )
  st_sum, sum_fail, _md, _err = summary_case.call(
    "fail", observations: { "linux-x86_64" => obs_l, "darwin-arm64" => fail_d }
  )
  report("summary fails run on target FAIL with preserved classification",
         st_sum.exitstatus == 1 && sum_fail["status"] == "FAIL" &&
         sum_fail["classification"] == "upstream_compiler_runtime_dependency" &&
         sum_fail["reason"].to_s.include?("target darwin-arm64"),
         "exit=#{st_sum.exitstatus} status=#{sum_fail['status'].inspect}")

  st_sum, sum_missing, md_missing, _err = summary_case.call(
    "missing", observations: {}
  )
  report("summary reports UNKNOWN and fails when target artifacts are missing",
         st_sum.exitstatus == 1 && sum_missing["status"] == "UNKNOWN" &&
         sum_missing["classification"] == "infrastructure_setup" &&
         sum_missing.dig("target_statuses", "linux-x86_64", "status") == "MISSING" &&
         md_missing.include?("UNKNOWN"),
         "exit=#{st_sum.exitstatus} status=#{sum_missing['status'].inspect}")

  st_sum, sum_probe_fail, _md, _err = summary_case.call(
    "probe-fail", observations: {}, probe_result: "failure"
  )
  report("summary distinguishes failed probe without artifacts as UNKNOWN/infrastructure_setup",
         st_sum.exitstatus == 1 && sum_probe_fail["status"] == "UNKNOWN" &&
         sum_probe_fail["classification"] == "infrastructure_setup" &&
         sum_probe_fail["reason"].to_s.include?("without a target observation artifact"),
         "exit=#{st_sum.exitstatus} reason=#{sum_probe_fail['reason'].inspect}")

  discovery_failure_doc = {
    "schema" => SCHEMA_DISCOVERY, "status" => "FAIL",
    "stage" => "upstream_discovery", "classification" => "infrastructure_setup",
    "failure" => { "classification" => "infrastructure_setup",
                   "stage" => "upstream_discovery",
                   "message" => "upstream master ref not found" }
  }
  st_sum, sum_disc_fail, _md, _err = summary_case.call(
    "discover-fail", observations: {}, discover_result: "failure",
    discovery_doc: discovery_failure_doc
  )
  report("summary reports discovery failure distinctly and fails the run",
         st_sum.exitstatus == 1 && sum_disc_fail["status"] == "FAIL" &&
         sum_disc_fail["classification"] == "infrastructure_setup" &&
         sum_disc_fail.dig("discovery_failure", "message").to_s.include?("upstream master ref not found"),
         "exit=#{st_sum.exitstatus} status=#{sum_disc_fail['status'].inspect}")

  st_sum, sum_disc_cancel, _md, _err = summary_case.call(
    "discover-cancel", observations: {}, discover_result: "cancelled"
  )
  report("summary reports cancelled discovery as CANCELLED, not a test failure",
         st_sum.success? && sum_disc_cancel["status"] == "CANCELLED" &&
         sum_disc_cancel["classification"].nil?,
         "exit=#{st_sum.exitstatus} status=#{sum_disc_cancel['status'].inspect}")

  st_sum, sum_cancel, _md, _err = summary_case.call(
    "probe-cancel", observations: {}, probe_result: "cancelled"
  )
  report("summary reports cancelled probe/macOS runner acquisition as CANCELLED",
         st_sum.success? && sum_cancel["status"] == "CANCELLED" &&
         sum_cancel["classification"].nil? &&
         sum_cancel["reason"].to_s.include?("not a test failure"),
         "exit=#{st_sum.exitstatus} status=#{sum_cancel['status'].inspect}")

  st_sum, sum_probe_skip, _md, _err = summary_case.call(
    "probe-skip", observations: {}, probe_result: "skipped"
  )
  report("summary reports skipped probe as SKIPPED",
         st_sum.success? && sum_probe_skip["status"] == "SKIPPED" &&
         sum_probe_skip["classification"].nil?,
         "exit=#{st_sum.exitstatus} status=#{sum_probe_skip['status'].inspect}")

  st_sum, sum_unknown_disc, _md, _err = summary_case.call(
    "discover-unknown", observations: {}, discover_result: ""
  )
  report("summary reports missing discovery result as UNKNOWN/infrastructure_setup",
         st_sum.exitstatus == 1 && sum_unknown_disc["status"] == "UNKNOWN" &&
         sum_unknown_disc["classification"] == "infrastructure_setup",
         "exit=#{st_sum.exitstatus} status=#{sum_unknown_disc['status'].inspect}")

  st_sum, sum_no_ledger, md_no_ledger, _err = summary_case.call(
    "no-ledger", observations: { "linux-x86_64" => obs_l, "darwin-arm64" => obs_d },
    ledger: LEDGER
  )
  report("summary explicitly reports no known verified revision and a gap",
         st_sum.success? && sum_no_ledger.dig("ledger", "last_known_verified").nil? &&
         sum_no_ledger.dig("ledger", "last_verified_stale") == true &&
         sum_no_ledger.dig("ledger", "gap_since_last_verified") == true &&
         md_no_ledger.include?("**none recorded**"),
         "exit=#{st_sum.exitstatus} ledger=#{sum_no_ledger['ledger'].inspect[0, 200]}")

  stale_ledger = write_json(File.join(tmp, "ledger-stale.json"),
                            read_json(ledger_path).tap do |l|
                              l["tracks"]["stable"]["last_verified"]["verified_at"] =
                                "2026-01-01T00:00:00Z"
                            end)
  st_sum, sum_stale, md_stale, _err = summary_case.call(
    "stale-ledger",
    observations: { "linux-x86_64" => obs_l, "darwin-arm64" => obs_d },
    ledger: stale_ledger, now: "2026-03-01T00:00:00Z"
  )
  report("summary flags stale last-known-verified revision in JSON and markdown",
         st_sum.success? && sum_stale.dig("ledger", "last_verified_stale") == true &&
         sum_stale.dig("ledger", "last_known_verified", "stale") == true &&
         md_stale.include?("**STALE**"),
         "exit=#{st_sum.exitstatus} stale=#{sum_stale.dig('ledger', 'last_verified_stale').inspect}")

  st_sum, sum_gap, md_gap, _err = summary_case.call(
    "gap", observations: { "linux-x86_64" => obs_l, "darwin-arm64" => obs_d },
    upstream_sha: up_master_sha
  )
  report("summary reports upstream gap when current upstream differs from last verified",
         st_sum.success? && sum_gap.dig("ledger", "gap_since_last_verified") == true &&
         sum_gap.dig("ledger", "gap_note").to_s.include?("no continuous compatibility") &&
         md_gap.include?("Gap since last verified: **YES**"),
         "exit=#{st_sum.exitstatus} gap=#{sum_gap.dig('ledger', 'gap_since_last_verified').inspect}")

  bad_obs_root = fresh_dir.call("summary-bad-obs")
  FileUtils.mkdir_p(File.join(bad_obs_root, "linux-x86_64"))
  File.write(File.join(bad_obs_root, "linux-x86_64", "observation.json"), "{not json")
  _o, err_sum, st_sum = run_tool(
    "summary", "--track", "stable", "--evidence-root", bad_obs_root,
    "--ledger", ledger_path, "--upstream-sha", up_sha,
    "--discover-result", "success", "--probe-result", "success",
    "--out", File.join(tmp, "summary-bad-obs.json")
  )
  report("summary fails closed on malformed observation JSON",
         st_sum.exitstatus == 3 && err_sum.include?("not valid JSON"),
         "exit=#{st_sum.exitstatus} err=#{err_sum.lines.first&.strip}")

  _o, err_sum, st_sum = run_tool(
    "summary", "--track", "nightly", "--evidence-root", bad_obs_root,
    "--ledger", ledger_path, "--out", File.join(tmp, "summary-bad-track.json")
  )
  report("summary rejects invalid track",
         st_sum.exitstatus == 2 && err_sum.include?("invalid track"),
         "exit=#{st_sum.exitstatus} err=#{err_sum.lines.first&.strip}")

  _o, err_sum, st_sum = run_tool(
    "summary", "--track", "stable", "--evidence-root", bad_obs_root
  )
  report("summary requires --out",
         st_sum.exitstatus == 2 && err_sum.include?("--out is required"),
         "exit=#{st_sum.exitstatus} err=#{err_sum.lines.first&.strip}")

  # --- standalone -----------------------------------------------------
  puts "== standalone =="
  write_compiler = lambda do |name, body|
    path = File.join(tmp, "fake-spinel-#{name}")
    File.write(path, body)
    File.chmod(0o755, path)
    path
  end
  pass_compiler = write_compiler.call("pass", <<~SH)
    #!/bin/sh
    out=""
    src=""
    while [ $# -gt 0 ]; do
      case "$1" in
        -o) out="$2"; shift 2 ;;
        -I) shift 2 ;;
        *) src="$1"; shift ;;
      esac
    done
    printf '#!/bin/sh\\nexec "%s" "%s"\\n' "#{RUBY_BIN}" "$src" > "$out"
    chmod +x "$out"
  SH
  standalone_out = fresh_dir.call("standalone-out")
  _out, err, st = run_tool(
    "standalone", "--root", ROOT, "--spinel", pass_compiler,
    "--out-dir", standalone_out
  )
  responses_path = File.join(standalone_out, "standalone-responses.jsonl")
  standalone_log = File.join(standalone_out, "standalone.log")
  responses = File.file?(responses_path) ? File.read(responses_path).lines.map { |l| JSON.parse(l) } : []
  report("standalone compiles and runs reference example with empty PATH/env and verifies MCP semantics",
         st.success? && _out.include?("standalone PASS") &&
         responses.length == 5 &&
         responses[1].dig("result", "tools").map { |t| t["name"] } == %w[echo status word_count] &&
         File.file?(standalone_log) &&
         File.read(standalone_log).include?("standalone PASS"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  compile_fail_compiler = write_compiler.call("compile-fail", <<~SH)
    #!/bin/sh
    echo "compiler exploded" >&2
    exit 1
  SH
  _out, err, st = run_tool("standalone", "--root", ROOT, "--spinel", compile_fail_compiler)
  report("standalone reports COMPILE-FAIL with sanitized compiler diagnostics",
         st.exitstatus == 1 && err.include?("standalone COMPILE-FAIL") &&
         err.include?("compiler exploded"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  write_bin_compiler = lambda do |name, bin_body|
    script = "#!/bin/sh\n" \
             "out=\"\"\n" \
             "while [ $# -gt 0 ]; do\n" \
             "  if [ \"$1\" = \"-o\" ]; then out=\"$2\"; shift 2; else shift; fi\n" \
             "done\n" \
             "cat > \"$out\" <<'BIN_EOF'\n" \
             "#{bin_body}\n" \
             "BIN_EOF\n" \
             "chmod +x \"$out\"\n"
    write_compiler.call(name, script)
  end
  run_fail_compiler = write_bin_compiler.call("run-fail", "#!/bin/sh\nexit 1\n")
  _out, err, st = run_tool("standalone", "--root", ROOT, "--spinel", run_fail_compiler)
  report("standalone reports native run failure",
         st.exitstatus == 1 && err.include?("standalone FAIL (exit 1)"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  example_path = File.join(ROOT, "examples/stdio_server.rb")
  stderr_compiler = write_bin_compiler.call(
    "stderr",
    "#!/bin/sh\necho noise >&2\nexec #{Shellwords.escape(RUBY_BIN)} #{Shellwords.escape(example_path)}\n"
  )
  _out, err, st = run_tool("standalone", "--root", ROOT, "--spinel", stderr_compiler)
  report("standalone fails when native binary writes stderr",
         st.exitstatus == 1 && err.include?("wrote stderr"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  invalid_output_compiler = write_bin_compiler.call(
    "invalid-output", "#!/bin/sh\necho 'not json'\n"
  )
  _out, err, st = run_tool("standalone", "--root", ROOT, "--spinel", invalid_output_compiler)
  report("standalone fails when semantic verifier rejects output",
         st.exitstatus == 1 && err.include?("semantic verifier rejected output"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  hang_compiler = write_bin_compiler.call("hang", "#!/bin/sh\n/bin/sleep 30\n")
  _out, err, st = run_tool(
    "standalone", "--root", ROOT, "--spinel", hang_compiler, "--deadline", "1"
  )
  report("standalone enforces bounded runtime deadline",
         st.exitstatus == 1 && err.include?("RUN-TIMEOUT (1s)"),
         "exit=#{st.exitstatus} err=#{err.lines.first&.strip}")

  _o, err_bad, st_bad = run_tool("standalone", "--root", ROOT)
  report("standalone requires --spinel",
         st_bad.exitstatus == 2 && err_bad.include?("--spinel is required"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")

  _o, err_bad, st_bad = run_tool(
    "standalone", "--root", ROOT, "--spinel", File.join(tmp, "missing-spinel")
  )
  report("standalone rejects non-executable compiler path",
         st_bad.exitstatus == 3 && err_bad.include?("not executable"),
         "exit=#{st_bad.exitstatus} err=#{err_bad.lines.first&.strip}")
end

# --- workflow static controls -----------------------------------------
puts "== workflow static controls =="
workflow_text = File.read(WORKFLOW)
workflow_doc = YAML.safe_load(workflow_text, aliases: true)
on_section = workflow_doc["on"] || workflow_doc[true]
report("workflow triggers only staggered schedule and manual dispatch",
       on_section.is_a?(Hash) &&
       on_section.keys.sort == %w[schedule workflow_dispatch] &&
       on_section["schedule"].map { |e| e["cron"] }.sort == [MASTER_CRON, STABLE_CRON].sort &&
       !on_section.key?("push") && !on_section.key?("pull_request") &&
       !on_section.key?("pull_request_target") &&
       !workflow_text.match?(/^\s*push:/) &&
       !workflow_text.include?("pull_request"),
       "keys=#{on_section.is_a?(Hash) ? on_section.keys.inspect : on_section.inspect}")

inputs = on_section.is_a?(Hash) ? on_section.dig("workflow_dispatch", "inputs") || {} : {}
track_input = inputs["track"] || {}
source_input = inputs["source_mode"] || {}
report("workflow dispatch inputs constrain track/source/upstream selection",
       track_input["type"] == "choice" && track_input["required"] == true &&
       track_input["default"] == "master" &&
       (track_input["options"] || []).sort == %w[master stable] &&
       source_input["type"] == "choice" && source_input["required"] == true &&
       source_input["default"] == "main" &&
       (source_input["options"] || []).sort == %w[explicit main published-tag] &&
       inputs["source_ref"].is_a?(Hash) && inputs["source_ref"]["required"] == false &&
       inputs["upstream_sha"].is_a?(Hash) && inputs["upstream_sha"]["required"] == false &&
       inputs["force_verify"].is_a?(Hash) && inputs["force_verify"]["type"] == "boolean" &&
       inputs["force_verify"]["default"] == false)

concurrency = workflow_doc["concurrency"]
report("workflow serializes runs without cancelling evidence mid-run",
       concurrency.is_a?(Hash) &&
       concurrency["group"].to_s.include?("github.workflow") &&
       concurrency["cancel-in-progress"] == false)

jobs = workflow_doc["jobs"] || {}
report("workflow uses read-only permissions, no secrets/environments and no write path",
       workflow_doc["permissions"] == { "contents" => "read" } &&
       jobs.values.all? do |job|
         job.is_a?(Hash) && (job["permissions"] || workflow_doc["permissions"]) == { "contents" => "read" }
       end &&
       !workflow_text.include?("secrets.") &&
       !workflow_text.match?(/^\s*environment:/m) &&
       !workflow_text.include?("contents: write") &&
       !workflow_text.include?("GITHUB_TOKEN") &&
       !workflow_text.match?(/\bgit push\b/) &&
       !workflow_text.match?(/\bgh release\b/) &&
       !workflow_text.include?("release_publish") &&
       !workflow_text.include?("rubygems") &&
       !workflow_text.match?(/\bgem push\b/) &&
       !workflow_text.include?("upload-release-asset"))

action_refs = jobs.values.flat_map do |job|
  Array(job.is_a?(Hash) ? job["steps"] : []).filter_map do |step|
    step.is_a?(Hash) && step.key?("uses") ? step["uses"] : nil
  end
end
allowed_actions = %w[
  actions/checkout actions/setup-node actions/upload-artifact
  actions/download-artifact ruby/setup-ruby
].freeze
report("workflow actions are full-SHA pinned and use no dependency cache",
       !action_refs.empty? &&
       action_refs.all? do |ref|
         ref.is_a?(String) &&
           ref.match?(/\A[^@]+@[0-9a-f]{40}\z/) &&
           allowed_actions.include?(ref.split("@", 2).first)
       end &&
       !workflow_text.include?("actions/cache") &&
       !workflow_text.match?(/^\s*cache:/),
       action_refs.uniq.join(", "))

runs_on = jobs.values.filter_map { |j| j.is_a?(Hash) ? j["runs-on"] : nil }
matrix_entries = jobs.dig("probe", "strategy", "matrix", "include") || []
report("workflow runs only standard ephemeral GitHub-hosted runners for both targets",
       runs_on.all? { |r| r == "ubuntu-24.04" || r == "${{ matrix.os }}" } &&
       matrix_entries.map { |e| [e["target"], e["os"], e["system"], e["machine"]] }.sort == [
         ["darwin-arm64", "macos-15", "Darwin", "arm64"],
         ["linux-x86_64", "ubuntu-24.04", "Linux", "x86_64"]
       ] &&
       !workflow_text.match?(/self-hosted|blacksmith|macos-15-large|macos-15-xlarge/i),
       "runs-on=#{runs_on.inspect}")

upload_steps = jobs.values.flat_map do |job|
  Array(job.is_a?(Hash) ? job["steps"] : []).select do |step|
    step.is_a?(Hash) && step["uses"].to_s.start_with?("actions/upload-artifact@")
  end
end
report("workflow jobs have bounded timeouts and 14-day sanitized evidence retention",
       jobs.keys.sort == %w[discover probe summary] &&
       jobs["discover"]["timeout-minutes"] == 10 &&
       jobs["probe"]["timeout-minutes"] == 60 &&
       jobs["summary"]["timeout-minutes"] == 10 &&
       upload_steps.size == 3 &&
       upload_steps.all? { |s| s.dig("with", "retention-days") == 14 } &&
       upload_steps.all? { |s| s["if"] == "always()" } &&
       workflow_text.include?("spinel-compat-evidence-${{ matrix.target }}") &&
       workflow_text.include?("spinel-compat-discovery") &&
       workflow_text.include?("spinel-compat-summary"),
       "uploads=#{upload_steps.size} retention=#{upload_steps.map { |s| s.dig('with', 'retention-days') }.inspect}")

discover_outputs = jobs.dig("discover", "outputs") || {}
expected_outputs = %w[
  status track upstream_sha upstream_tag upstream_ref upstream_repository
  source_mode source_ref source_sha source_tree discovered_at
]
report("discovery resolves source/upstream once and shares exact SHAs with probe",
       discover_outputs.keys.sort == expected_outputs.sort &&
       workflow_text.include?("git -C \"$SRC\" fetch --depth 1 origin \"$UPSTREAM_SHA\"") &&
       workflow_text.include?("actual=$(git -C \"$SRC\" rev-parse HEAD)") &&
       workflow_text.include?("test \"$actual\" = \"$UPSTREAM_SHA\"") &&
       workflow_text.include?("ref: ${{ needs.discover.outputs.source_sha }}") &&
       !workflow_text.match?(/^\s*ref:\s*\$\{\{\s*inputs\./),
       "outputs=#{discover_outputs.keys.sort.inspect}")

summary_job = jobs["summary"] || {}
report("summary always runs and joins both target artifacts",
       Array(summary_job["needs"]).sort == %w[discover probe] &&
       summary_job["if"] == "always()" &&
       Array(summary_job["steps"]).any? do |step|
         step.is_a?(Hash) && step["run"].to_s.include?("tools/spinel_compat.rb summary") &&
           step["run"].to_s.include?("--evidence-root .tmp/summary") &&
           step["run"].to_s.include?("--markdown-out .tmp/summary/summary.md")
       end &&
       Array(summary_job["steps"]).count do |step|
         step.is_a?(Hash) && step["uses"].to_s.start_with?("actions/download-artifact@")
       end == 3 &&
       workflow_text.include?("$GITHUB_STEP_SUMMARY"),
       "needs=#{summary_job['needs'].inspect} if=#{summary_job['if'].inspect}")

probe_steps = Array(jobs.dig("probe", "steps"))
find_step = lambda do |id|
  probe_steps.find { |s| s.is_a?(Hash) && s["id"] == id }
end
decide_step = find_step.call("decide") || {}
decide_run = decide_step["run"].to_s
verify_ids = %w[build_deps build_compile build_install spinel_version cruby_product
                cruby_oracle native_product native_smoke quickstart wire standalone]
report("probe decides exact-tuple skip/verify and gates verification on skip/force",
       decide_run.include?("tools/spinel_compat.rb decide") &&
       decide_run.include?("--ledger docs/compatibility/last-known-verified.json") &&
       decide_run.include?("--force") &&
       decide_step.dig("env", "FORCE_VERIFY").to_s.include?("inputs.force_verify") &&
       verify_ids.all? do |id|
         step = find_step.call(id)
         step && step["if"] == "success() && steps.decide.outputs.skip != 'true'"
       end,
       "missing=#{verify_ids.reject { |id| find_step.call(id) && find_step.call(id)['if'] == "success() && steps.decide.outputs.skip != 'true'" }.inspect}")

build_host_steps = %w[build_deps build_compile build_install].map { |id| find_step.call(id) }
report("workflow Spinel build steps isolate and fail closed on the CRuby 4.0.10 build host",
       build_host_steps.size == 3 && build_host_steps.all? do |step|
         step.is_a?(Hash) &&
           step["run"].to_s.include?('[ -n "$RUBY_40" ] || { echo "CRuby 4.0.10 build-host path is empty" >&2; exit 1; }') &&
           step["run"].to_s.include?('env -u GEM_HOME -u GEM_PATH "PATH=$(dirname "$RUBY_40"):$PATH"') &&
           step["run"].to_s.include?(%q{ruby -e 'abort "Spinel build host is #{RUBY_VERSION}, expected 4.0.10" unless RUBY_VERSION == "4.0.10"'}) &&
           step["run"].to_s.match?(/env -u GEM_HOME -u GEM_PATH "PATH=\$\(dirname "\$RUBY_40"\):\$PATH" make/)
       end,
       "steps=#{build_host_steps.compact.map { |s| s['id'] }.inspect}")

record_step = find_step.call("record") || {}
record_env = record_step["env"].is_a?(Hash) ? record_step["env"] : {}
report("probe records classified sanitized evidence even on failure",
       record_step["if"] == "always()" &&
       record_step["run"].to_s.include?("tools/spinel_compat.rb record") &&
       record_step["run"].to_s.include?("--evidence-dir \"$SPINEL_COMPAT_EVIDENCE\"") &&
       record_env.keys.any? { |k| k.start_with?("SPINEL_COMPAT_OUTCOME_") } &&
       record_env.values.any? { |v| v.to_s.include?("steps.decide.outcome") } &&
       record_env.values.any? { |v| v.to_s.include?("steps.build_compile.outcome") },
       "if=#{record_step['if'].inspect}")

report("workflow provisions and probes every pinned supported CRuby patch with the pinned build host/oracle",
       workflow_text.include?("ruby-version: '3.4.13'") &&
       workflow_text.include?("ruby-version: '4.0.10'") &&
       workflow_text.include?("ruby-version: '4.1.0'") &&
       workflow_text.include?("RUBY_34=$(which ruby)") &&
       workflow_text.include?("RUBY_40=$(which ruby)") &&
       workflow_text.include?("RUBY_41=$(which ruby)") &&
       workflow_text.include?("SPINEL_COMPAT_CRUBY_PATHS=3.4.13=$RUBY_34;4.0.10=$RUBY_40;4.1.0=$RUBY_41") &&
       workflow_text.include?("--cruby-supported \"3.4.13,4.0.10,4.1.0\"") &&
       workflow_text.include?("--cruby-build-host \"4.0.10\"") &&
       workflow_text.include?("--cruby-oracle \"4.1.0 --enable-frozen-string-literal\"") &&
       workflow_text.include?("for spec in \"3.4.13=$RUBY_34\" \"4.0.10=$RUBY_40\" \"4.1.0=$RUBY_41\"; do") &&
       workflow_text.include?("env \"RUBYOPT=--enable-frozen-string-literal\" \"$RUBY_41\" tools/product_test.rb"),
       "missing pinned CRuby matrix provisioning/decide/oracle arguments")

report("advisory lane never edits pins, mandatory gates or publishes artifacts",
       workflow_text.lines.none? do |line|
         line.include?("docs/pins/toolchain.json") && !line.lstrip.start_with?("#")
       end &&
       !workflow_text.include?("make dist") &&
       !workflow_text.include?("release.yml") &&
       !workflow_text.include?("native.yml") &&
       !workflow_text.include?("spinel_pin.sh") &&
       workflow_text.include?("make native-smoke SPINEL=\"$SPINEL_COMPAT_BIN\"") &&
       workflow_text.include?("tools/native_test.rb --require") &&
       workflow_text.include?("tools/native_quickstart_check.rb --require") &&
       workflow_text.include?("tools/spinel_compat.rb standalone"))

# --- ledger and developer documentation -------------------------------
puts "== ledger and docs =="
ledger_doc = read_json(LEDGER)
report("committed compatibility ledger is a valid empty initial ledger with policy ages",
       ledger_doc["schema"] == SCHEMA_LEDGER &&
       ledger_doc.dig("policy", "master_max_age_days") == 2 &&
       ledger_doc.dig("policy", "stable_max_age_days") == 30 &&
       ledger_doc.dig("tracks", "master", "last_verified").nil? &&
       ledger_doc.dig("tracks", "stable", "last_verified").nil? &&
       ledger_doc["evidence"] == {} &&
       ledger_doc["notes"].is_a?(Array) && !ledger_doc["notes"].empty?,
       "schema=#{ledger_doc['schema'].inspect}")

doc = File.read(DOC)
doc_markers = [
  "Status: advisory compatibility verification lane",
  "| Pinned (existing, mandatory) |",
  "| Upstream master (advisory) |",
  "| Upstream stable release (advisory) |",
  "| Published-tag probe (manual, advisory) |",
  MASTER_CRON, STABLE_CRON, "workflow_dispatch",
  "cancel-in-progress: false",
  "### Upstream resolution and no fallback",
  "## Triage procedure",
  "known-good committed pin",
  "bisect",
  "minimal reproducer",
  "propose a new upstream issue",
  "## Manual pin promotion path",
  "update-ledger",
  "make dist",
  "## Manual reproduction commands",
  "## Security controls for moving upstream source",
  "ephemeral standard GitHub-hosted runners",
  "contents: read",
  "No repository/environment secrets are used.",
  "never promoted directly to a release",
  "14-day retention",
  "16 KiB",
  "512 KiB",
  "upstream_compiler_runtime_dependency",
  "ruby_mcp_or_tooling",
  "runner_network_capacity_timeout",
  "infrastructure_setup",
  "is never presented as a new",
  "docs/pins/toolchain.json",
  'prepends `dirname "$RUBY_40"` to PATH',
  'asserts `RUBY_VERSION == "4.0.10"` before',
  "The build host must also provide a C compiler"
]
missing_markers = doc_markers.reject { |m| doc.include?(m) }
report("developer docs cover policy, tracks, triage, promotion, security and evidence",
       missing_markers.empty?,
       "missing=#{missing_markers.inspect}")
local_repro = doc[/Local reproduction of the full probe.*?^```sh\n(.*?)^```/m, 1].to_s
repro_lines = local_repro.lines
assert_line = repro_lines.index do |line|
  line.include?(%q{ruby -e 'abort "Spinel build host is #{RUBY_VERSION}, expected 4.0.10" unless RUBY_VERSION == "4.0.10"'})
end
make_line = repro_lines.index { |line| line.strip == "make deps" }
report("documented local full-probe reproduction isolates the CRuby 4.0.10 build host",
       !local_repro.empty? &&
       local_repro.lines.first.to_s.strip == "set -eu" &&
       local_repro.include?('RUBY_40=${RUBY_40-$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby}') &&
       local_repro.include?('[ -n "$RUBY_40" ] || { echo "CRuby 4.0.10 build-host path is empty" >&2; exit 1; }') &&
       local_repro.include?("unset GEM_HOME GEM_PATH") &&
       local_repro.include?('export PATH="$(dirname "$RUBY_40"):$PATH"') &&
       !assert_line.nil? && !make_line.nil? && assert_line < make_line &&
       local_repro.scan("set -eu").size >= 2 &&
       local_repro.include?(") || exit 1") &&
       !local_repro.match?(/\(cd "\$SRC" && make deps/),
       "assert_line=#{assert_line.inspect} make_line=#{make_line.inspect} repro_lines=#{repro_lines.size}")

report("compatibility docs and workflow are tracked files with resolving local links",
       File.file?(DOC) && File.file?(WORKFLOW) &&
       File.file?(File.join(ROOT, "docs/compatibility/last-known-verified.json")) &&
       File.file?(File.join(ROOT, "docs/pins/toolchain.json")))

puts
if FAILED.empty?
  puts "spinel_compat_test: PASS"
else
  puts "spinel_compat_test: #{FAILED.length} failure(s)"
  FAILED.each { |f| puts "  - #{f}" }
  exit 1
end
