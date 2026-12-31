#!/usr/bin/env ruby
# frozen_string_literal: true

# Fail-closed RubyGems staging and publication gate controls (issue
# #104). Builds a real fixture gem from a scratch repo, stages it with
# fabricated install reports and exercises tools/gem_release.rb stage and
# publish (dry-run, exact-authorization, credential/redaction, tamper,
# substitution, missing-report and negative controls). A fake `gem`
# executable captures push arguments; no network or RubyGems.org access
# occurs and no token is printed.
#
# Prints "gem_release_test: PASS" only when every control holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../tools/gem_package"
require_relative "../../tools/m3_readiness_gate"
require_relative "../../tools/gem_release"

Encoding.default_external = Encoding::UTF_8

TEST_ROOT = File.expand_path("../..", __dir__)
TOOL = File.join(TEST_ROOT, "tools", "gem_release.rb")
RUBY_BIN = RbConfig.ruby
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_tool(*args, env: {}, chdir: TEST_ROOT)
  Open3.capture3({ "RUBY" => RUBY_BIN }.merge(env), RUBY_BIN, TOOL, *args, chdir: chdir)
end

def sha256_file(path)
  Digest::SHA256.file(path).hexdigest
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
  %w[examples/stdio_server.rb examples/stdio_server/session.jsonl].each { |rel| copy_file(rel, repo) }
  Dir.glob(File.join(TEST_ROOT, "examples/stdio_server/tools/*.rb")).each do |src|
    dest = File.join(repo, "examples/stdio_server/tools", File.basename(src))
    FileUtils.mkdir_p(File.dirname(dest))
    FileUtils.cp(src, dest)
  end
  File.write(File.join(repo, "lib/aot_mcp/version.rb"),
             "module AotMCP\n  VERSION = \"#{version}\"\nend\n")
  git = lambda do |*args|
    Open3.capture3("git", "-C", repo, "-c", "user.email=t@example.com",
                   "-c", "user.name=t", "-c", "commit.gpgsign=false", *args)
  end
  raise "fixture git init failed" unless git.call("init", "-q")[2].success?
  raise "fixture git add failed" unless git.call("add", "-A")[2].success?
  raise "fixture git commit failed" unless git.call("commit", "-q", "-m", "fixture")[2].success?
  commit = git.call("rev-parse", "HEAD")[0].strip
  raise "fixture tag failed" unless git.call("tag", "v#{version}", commit)[2].success?
  { repo: repo, commit: commit, version: version, tag: "v#{version}" }
end

def write_checksums(staging)
  files = Dir.glob(File.join(staging, "**", "*"))
             .select { |p| File.file?(p) && File.basename(p) != "SHA256SUMS" }
             .map { |p| p.delete_prefix("#{staging}/") }
             .sort
  body = files.map { |rel| "#{sha256_file(File.join(staging, rel))}  #{rel}\n" }.join
  File.write(File.join(staging, "SHA256SUMS"), body)
end

def install_report(path, gem: , series:, ruby_version:, checks: nil, verdict: "PASS")
  all_checks = GemRelease::REQUIRED_CHECKS.to_h { |name| [name, "PASS"] }.merge("real_sdk_client" => "PASS")
  all_checks = all_checks.merge(checks) if checks
  doc = {
    "schema" => "aot_mcp-gem-install-report/1",
    "kind" => "verification",
    "recorded_at" => "2026-12-30T00:00:00Z",
    "details" => {
      "ruby" => { "version" => ruby_version, "description" => "ruby #{ruby_version}" },
      "gem" => { "filename" => "aot_mcp-#{gem[:version]}.gem", "version" => gem[:version],
                 "sha256" => gem[:sha256], "bytes" => gem[:bytes] }
    },
    "checks" => all_checks,
    "verdict" => verdict
  }
  File.write(path, JSON.pretty_generate(doc) + "\n")
  path
end

Dir.mktmpdir("gem-release-test") do |tmp|
  fx = create_fixture(tmp)
  repo = fx[:repo]
  out_dir = File.join(tmp, "gem")
  built = GemPackage.build(
    repo: repo, out_dir: out_dir, version: fx[:version],
    tag: fx[:tag], source_commit: fx[:commit]
  )
  gem_path = built["gem"]
  manifest_path = built["manifest"]
  gem_info = built["info"]
  gem_identity = { version: fx[:version], sha256: gem_info.dig("artifact", "sha256"),
                   bytes: gem_info.dig("artifact", "bytes") }
  pin_doc = JSON.parse(File.read(File.join(repo, "docs/pins/toolchain.json")))
  pin_by_series = pin_doc.dig("cruby", "supported_series").to_h { |entry| [entry["series"], entry["latest_patch"]] }
  pinned_versions = pin_by_series.values.sort_by { |v| v.split(".").map(&:to_i) }
  r34_version = pin_by_series.fetch("3.4")
  r40_version = pin_by_series.fetch("4.0")
  r41_version = pin_by_series.fetch("4.1")

  r34 = install_report(File.join(tmp, "r34.json"), gem: gem_identity, series: "3.4", ruby_version: r34_version)
  r40 = install_report(File.join(tmp, "r40.json"), gem: gem_identity, series: "4.0", ruby_version: r40_version)
  r41 = install_report(File.join(tmp, "r41.json"), gem: gem_identity, series: "4.1", ruby_version: r41_version)
  staging = File.join(tmp, "staging")
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", r34, "--install-report", r40, "--install-report", r41, "--out", staging
  )
  staged_files = File.file?(File.join(staging, "gem-release-manifest.json")) ?
    Dir.glob(File.join(staging, "*")).select { |p| File.file?(p) }
       .map { |p| File.basename(p) }.sort : []
  release_manifest = File.file?(File.join(staging, "gem-release-manifest.json")) ?
    JSON.parse(File.read(File.join(staging, "gem-release-manifest.json"))) : nil
  report("stage builds flat staging with exact gem, manifest, reports and SHA256SUMS",
         st.success? && staged_files == ([
           "SHA256SUMS", "gem-candidate-manifest.json", "gem-release-manifest.json",
           "aot_mcp-0.0.0.gem"
         ] + pinned_versions.map { |v| "install-report-#{v}.json" }).sort &&
         release_manifest.is_a?(Hash) &&
         release_manifest["schema"] == GemRelease::SCHEMA &&
         release_manifest["kind"] == "gem-release-staging" &&
         release_manifest["version"] == fx[:version] &&
         release_manifest["tag"] == fx[:tag] &&
         release_manifest["source_git_commit"] == fx[:commit] &&
         release_manifest["required_ruby_versions"] == pinned_versions &&
         release_manifest["verified_ruby_versions"] == pinned_versions &&
         release_manifest["required_checks"] == GemRelease::REQUIRED_CHECKS &&
         release_manifest["required_checks"].include?("real_sdk_client") &&
         release_manifest.dig("gem", "sha256") == gem_identity[:sha256] &&
         release_manifest.dig("source_tree_sha256") == M3Readiness.source_tree_digest(repo) &&
         sha256_file(File.join(staging, "aot_mcp-0.0.0.gem")) == gem_identity[:sha256] &&
         File.readlines(File.join(staging, "SHA256SUMS"), chomp: true).all? do |line|
           sha, name = line.split(/\s+/, 2)
           File.file?(File.join(staging, name)) && sha256_file(File.join(staging, name)) == sha
         end,
         (err + out).lines.first&.strip)

  # Legacy same-run publication path is disabled (issue #126); approved
  # RubyGems publication consumes a byte-bound candidate package through
  # tools/release_candidate.rb (covered by release_candidate_test.rb).
  out, err, st = run_tool(
    "publish", "--staging", staging, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit],
    "--authorization", "authorize-rubygems #{fx[:tag]} #{fx[:commit]}"
  )
  report("legacy same-run gem_release publish path is disabled",
         !st.success? && err.include?("legacy same-run gem_release.rb publish is disabled"),
         err.lines.first&.strip)

  verify_ok = lambda do |path, require_tag: false|
    GemRelease.verify_staging_dir!(
      path, repo: repo, version: fx[:version], tag: fx[:tag],
      source_commit: fx[:commit], require_current_checks: require_tag
    )
    true
  rescue GemRelease::Error, GemPackage::Error, ReleaseBuild::Error => e
    e.message
  end
  report("gem staging verification positive control passes", verify_ok.call(staging) == true)

  missing = File.join(tmp, "missing-series-staging")
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", r34, "--install-report", r41, "--out", missing
  )
  report("stage rejects missing pinned Ruby patch report",
         !st.success? && err.include?("missing install verification report(s) for pinned Ruby version(s): #{r40_version}") &&
         !File.exist?(missing),
         err.lines.first&.strip)

  unpinned_ok = true
  unpinned_details = []
  ["3.4.1", "4.0.11", "4.1.99"].each_with_index do |bad_version, idx|
    bad_series = bad_version.split(".")[0, 2].join(".")
    bad = install_report(File.join(tmp, "unpinned-#{idx}.json"), gem: gem_identity,
                         series: bad_series, ruby_version: bad_version)
    reports = [r34, r40, r41].reject do |p|
      version = JSON.parse(File.read(p)).dig("details", "ruby", "version").to_s
      version.start_with?("#{bad_series}.")
    end
    raise "unpinned fixture must replace one pinned report" unless reports.size == 2
    unpinned_out = File.join(tmp, "unpinned-staging-#{idx}")
    _o, uerr, ust = run_tool(
      "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
      "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
      "--install-report", bad,
      "--install-report", reports[0], "--install-report", reports[1],
      "--out", unpinned_out
    )
    ok = !ust.success? && uerr.include?("is not a pinned supported patch") && !File.exist?(unpinned_out)
    unpinned_ok &&= ok
    unpinned_details << "#{bad_version}=#{ok}"
  end
  report("stage rejects same-series unpinned Ruby patch versions",
         unpinned_ok, unpinned_details.join(" "))

  duplicate_out = File.join(tmp, "duplicate-staging")
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", r34, "--install-report", r34, "--install-report", r40, "--install-report", r41,
    "--out", duplicate_out
  )
  report("stage rejects duplicate install report for a pinned Ruby patch",
         !st.success? && err.include?("duplicate install report") && !File.exist?(duplicate_out),
         err.lines.first&.strip)

  extra_version = "#{r40_version.split('.')[0, 2].join('.')}.99"
  extra = install_report(File.join(tmp, "extra-pinned.json"), gem: gem_identity,
                         series: extra_version.split(".")[0, 2].join("."), ruby_version: extra_version)
  extra_out = File.join(tmp, "extra-staging")
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", r34, "--install-report", r40, "--install-report", r41,
    "--install-report", extra, "--out", extra_out
  )
  report("stage rejects extra install report beyond the pinned patch set",
         !st.success? && err.include?("is not a pinned supported patch") && !File.exist?(extra_out),
         err.lines.first&.strip)

  traversal = install_report(File.join(tmp, "r34-traversal.json"), gem: gem_identity,
                             series: "3.4", ruby_version: "#{r34_version}/../evil")
  traversal_out = File.join(tmp, "traversal-staging")
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", traversal, "--install-report", r40, "--install-report", r41,
    "--out", traversal_out
  )
  report("stage rejects path-traversal install report ruby_version with clean validation error",
         !st.success? && err.include?("is not a pinned supported patch") &&
         !err.include?("Errno") && !File.exist?(traversal_out) &&
         !File.exist?(File.join(tmp, "evil.json")),
         err.lines.first&.strip)

  bad_check = install_report(File.join(tmp, "r34-bad.json"), gem: gem_identity,
                             series: "3.4", ruby_version: r34_version,
                             checks: { "wire_contract_oracle" => "FAIL" })
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", bad_check, "--install-report", r40, "--install-report", r41,
    "--out", File.join(tmp, "badcheck-staging")
  )
  report("stage rejects failed install/wire verification report",
         !st.success? && err.include?("wire_contract_oracle"),
         err.lines.first&.strip)

  no_sdk = install_report(File.join(tmp, "r34-nosdk.json"), gem: gem_identity,
                          series: "3.4", ruby_version: r34_version,
                          checks: { "real_sdk_client" => "NOT RUN" })
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", no_sdk, "--install-report", r40, "--install-report", r41,
    "--out", File.join(tmp, "nosdk-staging")
  )
  report("stage rejects install report without pinned real SDK client PASS",
         !st.success? && err.include?("real_sdk_client"),
         err.lines.first&.strip)

  wrong_sha = install_report(File.join(tmp, "r40-wrongsha.json"),
                             gem: gem_identity.merge(sha256: "0" * 64),
                             series: "4.0", ruby_version: r40_version)
  out, err, st = run_tool(
    "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
    "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
    "--install-report", r34, "--install-report", wrong_sha, "--install-report", r41,
    "--out", File.join(tmp, "wrongsha-staging")
  )
  report("stage rejects install report bound to different gem digest",
         !st.success? && err.include?("gem sha256"), err.lines.first&.strip)

  identity_mismatch_ok = true
  identity_details = []
  [["filename", "substituted.gem"], ["bytes", gem_identity[:bytes] + 1]].each_with_index do |(field, value), idx|
    bad_identity = install_report(File.join(tmp, "r34-bad-#{field}.json"),
                                  gem: gem_identity, series: "3.4", ruby_version: r34_version)
    doc = JSON.parse(File.read(bad_identity))
    doc["details"]["gem"][field] = value
    File.write(bad_identity, JSON.pretty_generate(doc) + "\n")
    _o, ierr, ist = run_tool(
      "stage", "--repo", repo, "--gem", gem_path, "--manifest", manifest_path,
      "--version", fx[:version], "--tag", fx[:tag], "--source-commit", fx[:commit],
      "--install-report", bad_identity, "--install-report", r40, "--install-report", r41,
      "--out", File.join(tmp, "bad-identity-#{field}-staging")
    )
    ok = !ist.success? && ierr.include?(field == "filename" ? "gem filename" : "gem bytes")
    identity_mismatch_ok &&= ok
    identity_details << "#{field}=#{ok}"
  end
  report("stage rejects install report gem filename/bytes mismatch",
         identity_mismatch_ok, identity_details.join(" "))

  verify_failure = lambda do |label, path, want|
    result = verify_ok.call(path)
    ok = result != true && result.include?(want)
    report("gem staging verification rejects #{label}", ok, result.to_s.lines.first&.strip)
  end

  tampered = File.join(tmp, "tampered-staging")
  FileUtils.cp_r(staging, tampered)
  File.open(File.join(tampered, "aot_mcp-0.0.0.gem"), "r+b") do |f|
    f.seek(200)
    f.write("X")
  end
  verify_failure.call("tampered staged gem bytes", tampered, "staged gem digest/bytes mismatch")

  extra = File.join(tmp, "extra-staging")
  FileUtils.cp_r(staging, extra)
  File.write(File.join(extra, "extra.txt"), "unexpected\n")
  write_checksums(extra)
  verify_failure.call("extra staged files outside exact asset set", extra, "SHA256SUMS entries do not match staged assets")

  asset_tamper = File.join(tmp, "asset-tamper-staging")
  FileUtils.cp_r(staging, asset_tamper)
  tampered_manifest = JSON.parse(File.read(File.join(asset_tamper, "gem-release-manifest.json")))
  gem_asset = tampered_manifest["assets"].find { |a| a["name"] == "aot_mcp-0.0.0.gem" }
  gem_asset["kind"] = "notice"
  gem_asset["sha256"] = "f" * 64
  File.write(File.join(asset_tamper, "gem-release-manifest.json"),
             JSON.pretty_generate(tampered_manifest) + "\n")
  write_checksums(asset_tamper)
  verify_failure.call("tampered asset metadata with recomputed checksums", asset_tamper, "assets metadata mismatch")

  candidate_tamper = File.join(tmp, "candidate-tamper-staging")
  FileUtils.cp_r(staging, candidate_tamper)
  candidate_release = JSON.parse(File.read(File.join(candidate_tamper, "gem-release-manifest.json")))
  candidate_name = candidate_release.dig("candidate_manifest", "name")
  candidate_path = File.join(candidate_tamper, candidate_name)
  candidate_doc = JSON.parse(File.read(candidate_path))
  candidate_doc["artifact"]["bytes"] = candidate_doc["artifact"]["bytes"] + 1
  File.write(candidate_path, JSON.pretty_generate(candidate_doc) + "\n")
  candidate_sha = sha256_file(candidate_path)
  candidate_bytes = File.size(candidate_path)
  candidate_release["candidate_manifest"]["sha256"] = candidate_sha
  candidate_release["candidate_manifest"]["bytes"] = candidate_bytes
  candidate_asset = candidate_release["assets"].find { |a| a["name"] == candidate_name }
  candidate_asset["sha256"] = candidate_sha
  candidate_asset["bytes"] = candidate_bytes
  File.write(File.join(candidate_tamper, "gem-release-manifest.json"),
             JSON.pretty_generate(candidate_release) + "\n")
  write_checksums(candidate_tamper)
  verify_failure.call("tampered candidate manifest artifact metadata", candidate_tamper,
                      "staged candidate manifest differs from actual staged gem")

  symlink_staging = File.join(tmp, "symlink-staging")
  FileUtils.cp_r(staging, symlink_staging)
  File.symlink(File.join(symlink_staging, "aot_mcp-0.0.0.gem"),
               File.join(symlink_staging, "extra-link"))
  result = verify_ok.call(symlink_staging)
  report("gem staging verification rejects non-plain/symlink entries",
         result != true && result.include?("non-plain entry in gem staging"),
         result.to_s.lines.first&.strip)

  no_tag_repo = File.join(tmp, "no-tag-repo")
  FileUtils.cp_r(repo, no_tag_repo)
  Open3.capture3("git", "-C", no_tag_repo, "tag", "-d", fx[:tag])
  tag_result = begin
    GemRelease.verify_staging_dir!(
      staging, repo: no_tag_repo, version: fx[:version], tag: fx[:tag],
      source_commit: fx[:commit], require_current_checks: true
    )
    "PASS"
  rescue GemRelease::Error, GemPackage::Error, ReleaseBuild::Error => e
    e.message
  end
  report("gem staging verification can require existing tag at exact commit",
         tag_result != "PASS" && tag_result.include?("tag #{fx[:tag]} is absent"),
         tag_result.lines.first&.strip)
end

if FAILED.empty?
  puts "gem_release_test: PASS"
  exit 0
else
  puts "gem_release_test: FAIL (#{FAILED.length})"
  exit 1
end
