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
  copy_file("ruby-mcp.gemspec", repo)
  copy_file("docs/pins/toolchain.json", repo)
  %w[examples/stdio_server.rb examples/stdio_server/session.jsonl].each { |rel| copy_file(rel, repo) }
  Dir.glob(File.join(TEST_ROOT, "examples/stdio_server/tools/*.rb")).each do |src|
    dest = File.join(repo, "examples/stdio_server/tools", File.basename(src))
    FileUtils.mkdir_p(File.dirname(dest))
    FileUtils.cp(src, dest)
  end
  File.write(File.join(repo, "lib/ruby_mcp/version.rb"),
             "module RubyMCP\n  VERSION = \"#{version}\"\nend\n")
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
    "schema" => "ruby-mcp-gem-install-report/1",
    "kind" => "verification",
    "recorded_at" => "2026-12-30T00:00:00Z",
    "details" => {
      "ruby" => { "version" => ruby_version, "description" => "ruby #{ruby_version}" },
      "gem" => { "filename" => "ruby-mcp-#{gem[:version]}.gem", "version" => gem[:version],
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
           "ruby-mcp-0.0.0.gem"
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
         sha256_file(File.join(staging, "ruby-mcp-0.0.0.gem")) == gem_identity[:sha256] &&
         File.readlines(File.join(staging, "SHA256SUMS"), chomp: true).all? do |line|
           sha, name = line.split(/\s+/, 2)
           File.file?(File.join(staging, name)) && sha256_file(File.join(staging, name)) == sha
         end,
         (err + out).lines.first&.strip)

  auth = "authorize-rubygems #{fx[:tag]} #{fx[:commit]}"
  no_creds_home = File.join(tmp, "home-no-creds")
  FileUtils.mkdir_p(no_creds_home)
  fake_gem = File.join(tmp, "fake-gem.rb")
  fake_log = File.join(tmp, "fake-gem.log")
  File.write(fake_gem, <<~'RUBY')
    #!/usr/bin/env ruby
    File.open(ENV.fetch("FAKE_GEM_LOG"), "w") do |f|
      f.puts(ARGV.join("\n"))
      f.puts("token=#{ENV['GEM_HOST_API_KEY']}")
    end
    if ENV["FAKE_GEM_FAIL"] == "1"
      warn "simulated push failure token=#{ENV['GEM_HOST_API_KEY']}"
      exit 1
    end
    puts "fake gem push ok"
  RUBY

  out, err, st = run_tool(
    "publish", "--staging", staging, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth
  )
  report("publish dry-run validates exact staged bytes and performs no upload",
         st.success? && out.include?("dry-run") && out.include?(gem_identity[:sha256]) &&
         !out.include?("pushed") && !File.exist?(fake_log),
         (err + out).lines.first&.strip)

  base_pub = [
    "publish", "--staging", staging, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--gem-bin", fake_gem
  ]
  out, err, st = run_tool(
    *base_pub, "--authorization", "authorize-rubygems #{fx[:tag]} #{'0' * 40}",
    env: { "HOME" => no_creds_home, "FAKE_GEM_LOG" => fake_log }
  )
  report("wrong authorization rejected before any gem command",
         !st.success? && err.include?("authorization does not match") && !File.exist?(fake_log),
         err.lines.first&.strip)

  out, err, st = run_tool(
    *base_pub, "--authorization", auth, "--execute",
    env: { "HOME" => no_creds_home, "FAKE_GEM_LOG" => fake_log,
           "GEM_HOST_API_KEY" => nil, "RUBYGEMS_API_KEY" => nil }
  )
  report("execute without configured RubyGems credentials fails closed",
         !st.success? && err.include?("credentials not configured") && !File.exist?(fake_log),
         err.lines.first&.strip)

  secret = "super-secret-token-value-do-not-log"
  out, err, st = run_tool(
    *base_pub, "--authorization", auth, "--execute",
    env: { "HOME" => no_creds_home, "FAKE_GEM_LOG" => fake_log,
           "GEM_HOST_API_KEY" => secret }
  )
  log_text = File.file?(fake_log) ? File.read(fake_log) : ""
  log_lines = log_text.lines.map(&:chomp)
  report("execute pushes exact staged gem path to RubyGems.org and never echoes token",
         st.success? &&
         log_lines[0, 4] == ["push", "--host", "https://rubygems.org",
                             File.join(staging, "ruby-mcp-0.0.0.gem")] &&
         log_text.include?("token=#{secret}") &&
         !out.include?(secret) && !err.include?(secret) &&
         sha256_file(File.join(staging, "ruby-mcp-0.0.0.gem")) == gem_identity[:sha256],
         (err + out).lines.first&.strip)

  FileUtils.rm_f(fake_log)
  out, err, st = run_tool(
    *base_pub, "--authorization", auth, "--execute",
    env: { "HOME" => no_creds_home, "FAKE_GEM_LOG" => fake_log,
           "GEM_HOST_API_KEY" => secret, "FAKE_GEM_FAIL" => "1" }
  )
  report("failed upload surfaces failure with token redacted and preserves staged bytes",
         !st.success? && !out.include?(secret) && !err.include?(secret) &&
         (err + out).include?("[REDACTED]") &&
         sha256_file(File.join(staging, "ruby-mcp-0.0.0.gem")) == gem_identity[:sha256],
         (err + out).lines.first&.strip)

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

  tampered = File.join(tmp, "tampered-staging")
  FileUtils.rm_f(fake_log)
  FileUtils.cp_r(staging, tampered)
  File.open(File.join(tampered, "ruby-mcp-0.0.0.gem"), "r+b") do |f|
    f.seek(200)
    f.write("X")
  end
  out, err, st = run_tool(
    "publish", "--staging", tampered, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth, "--execute",
    "--gem-bin", fake_gem,
    env: { "HOME" => no_creds_home, "FAKE_GEM_LOG" => fake_log,
           "GEM_HOST_API_KEY" => secret }
  )
  report("publish rejects tampered staged gem before upload",
         !st.success? && !File.exist?(fake_log),
         (err + out).lines.first&.strip)

  extra = File.join(tmp, "extra-staging")
  FileUtils.cp_r(staging, extra)
  File.write(File.join(extra, "extra.txt"), "unexpected\n")
  write_checksums(extra)
  out, err, st = run_tool(
    "publish", "--staging", extra, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth
  )
  report("publish rejects extra staged files outside the exact asset set",
         !st.success? && (err.include?("unexpected") || err.include?("SHA256SUMS")),
         err.lines.first&.strip)

  asset_tamper = File.join(tmp, "asset-tamper-staging")
  FileUtils.cp_r(staging, asset_tamper)
  tampered_manifest = JSON.parse(File.read(File.join(asset_tamper, "gem-release-manifest.json")))
  gem_asset = tampered_manifest["assets"].find { |a| a["name"] == "ruby-mcp-0.0.0.gem" }
  gem_asset["kind"] = "notice"
  gem_asset["sha256"] = "f" * 64
  File.write(File.join(asset_tamper, "gem-release-manifest.json"),
             JSON.pretty_generate(tampered_manifest) + "\n")
  write_checksums(asset_tamper)
  FileUtils.rm_f(fake_log)
  out, err, st = run_tool(
    "publish", "--staging", asset_tamper, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth, "--execute",
    "--gem-bin", fake_gem,
    env: { "HOME" => no_creds_home, "FAKE_GEM_LOG" => fake_log,
           "GEM_HOST_API_KEY" => secret }
  )
  report("publish rejects tampered asset metadata even with recomputed SHA256SUMS",
         !st.success? && err.include?("assets metadata mismatch") && !File.exist?(fake_log),
         (err + out).lines.first&.strip)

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
  out, err, st = run_tool(
    "publish", "--staging", candidate_tamper, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth
  )
  report("publish rejects tampered candidate manifest artifact metadata with recomputed checksums",
         !st.success? && err.include?("staged candidate manifest differs from actual staged gem"),
         (err + out).lines.first&.strip)

  symlink_staging = File.join(tmp, "symlink-staging")
  FileUtils.cp_r(staging, symlink_staging)
  File.symlink(File.join(symlink_staging, "ruby-mcp-0.0.0.gem"),
               File.join(symlink_staging, "extra-link"))
  out, err, st = run_tool(
    "publish", "--staging", symlink_staging, "--repo", repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth
  )
  report("publish rejects non-plain/symlink staging entries",
         !st.success? && err.include?("non-plain entry in gem staging"),
         (err + out).lines.first&.strip)

  no_tag_repo = File.join(tmp, "no-tag-repo")
  FileUtils.cp_r(repo, no_tag_repo)
  Open3.capture3("git", "-C", no_tag_repo, "tag", "-d", fx[:tag])
  out, err, st = run_tool(
    "publish", "--staging", staging, "--repo", no_tag_repo,
    "--version", fx[:version], "--tag", fx[:tag],
    "--source-commit", fx[:commit], "--authorization", auth
  )
  report("publish requires the existing tag at the exact source commit",
         !st.success? && err.include?("tag #{fx[:tag]} is absent"),
         err.lines.first&.strip)
end

if FAILED.empty?
  puts "gem_release_test: PASS"
  exit 0
else
  puts "gem_release_test: FAIL (#{FAILED.length})"
  exit 1
end
