#!/usr/bin/env ruby
# frozen_string_literal: true

# M4-D (#70) public-surface audit controls. Plain-Ruby assertions over
# the committed redacted evidence and the audit tool's fixture
# self-test — no network and no Spinel toolchain required. Prints
# "public_surface_audit_test: PASS" only when every control holds.

require "json"
require "open3"
require "rbconfig"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
TOOL = File.join(ROOT, "tools/public_surface_audit.rb")
RESULT_DIR = "docs/results/2026-12-26-m4-d-public-visibility-audit"
REPORT_PATH = File.join(ROOT, RESULT_DIR, "public-surface-audit.json")
DOC_PATH = File.join(ROOT, "docs/results/2026-12-26-m4-d-public-visibility-audit.md")
FAILED = []

require_relative "../../tools/public_surface_audit"

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

out, err, status = Open3.capture3(RbConfig.ruby, TOOL, "--self-test", chdir: ROOT)
report("public-surface audit self-test passes",
       status.success? && out.include?("self-test: PASS"),
       status.success? ? nil : (err.lines.first || out.lines.first)&.strip)

unless File.exist?(REPORT_PATH)
  report("redacted audit report exists", false, REPORT_PATH)
else
  report("redacted audit report exists", true)
  evidence = JSON.parse(File.read(REPORT_PATH))
  report("report schema is public-surface-audit/1", evidence["schema"] == "public-surface-audit/1")
  report("secret-material/sensitive-path findings are empty",
         evidence["security_findings"] == [])
  report("report records the baseline 3a50ffd snapshot (1,315 tracked files, 353 commits)",
         evidence.dig("working_tree", "tracked_files") == 1315 &&
         evidence.dig("history", "commits") == 353,
         "tracked=#{evidence.dig("working_tree", "tracked_files")} commits=#{evidence.dig("history", "commits")}")

  secret_categories = PublicSurfaceAudit::SECRET_CATEGORIES
  %w[working_tree history github].each do |section|
    categories = evidence.dig(section, "categories") || {}
    zero = secret_categories.all? do |cat|
      entry = categories[cat] || { "hits" => 0 }
      entry["hits"].to_i.zero?
    end
    report("#{section} secret-material categories are zero", zero)
  end

  wt = evidence["working_tree"]
  report("working-tree public-hygiene findings are recorded",
         wt.dig("categories", "local_home_path", "files").to_i.positive? &&
         wt.dig("categories", "internal_spike_repo_ref", "files").to_i.positive? &&
         wt.dig("categories", "private_org_repo_ref", "files").to_i.positive? &&
         wt.dig("categories", "private_ci_vendor_ref", "files").to_i.positive?)

  pr = evidence["paths_and_refs"]
  report("no sensitive path names, tracked archives, submodules, LFS or tags",
         pr["sensitive_path_findings"] == [] &&
         pr["tracked_archives_or_binaries"] == [] &&
         pr["submodule_gitlinks"] == [] &&
         pr["lfs_filter_attributes"] == false &&
         pr["tag_refs"] == [])

  gh = evidence["github"]
  report("GitHub issues/comments/reviews/actions surfaces are inventoried",
         gh.is_a?(Hash) &&
         gh["issues_and_pulls"].to_i.positive? &&
         gh["text_items_scanned"].to_i.positive? &&
         gh.dig("actions", "runs").to_i.positive? &&
         gh.dig("actions", "artifacts").to_i.positive? &&
         gh.dig("actions", "caches").to_i.zero? &&
         gh["releases"].to_i.zero? &&
         gh["tags"].to_i.zero?)
  report("GitHub public-hygiene findings are recorded",
         gh.dig("categories", "local_home_path", "files").to_i.positive? ||
         gh.dig("categories", "private_org_repo_ref", "files").to_i.positive? ||
         gh.dig("non_public_url", "hits").to_i.positive?)
end

if File.exist?(DOC_PATH)
  doc = File.read(DOC_PATH)
  report("result doc records audit execution and unresolved blockers",
         doc.include?("Status: **FAIL**") &&
         doc.include?("Issue: #70") &&
         doc.include?("blocker") &&
         doc.include?("maintainer-approved restricted remediation") &&
         doc.include?("Baseline 1,315 tracked files; 353 reachable commits"))
  report("result doc records secret scan clean and restricted store requirement",
         doc.include?("Zero in every scope") &&
         doc.include?("private store") &&
         doc.include?("NOT RUN"))
  report("result doc links redacted evidence artifacts",
         %w[
           public-surface-audit.json
           audit-self-test.txt
           audit-summary.txt
           check-cruby-4.0.10.txt
           check-cruby-3.4.13.txt
         ].all? { |name| doc.include?(name) } &&
         File.exist?(File.join(ROOT, "docs/results/2026-12-26-m4-d-public-visibility-audit/audit-self-test.txt")))

  evidence_paths = ([DOC_PATH] +
                    Dir.glob(File.join(ROOT, RESULT_DIR, "**/*")).select { |path| File.file?(path) }
                       .sort).uniq
  leaked_paths = evidence_paths.select { |path| PublicSurfaceAudit.scan_text(File.read(path)).any? }
  report("result doc and every tracked evidence artifact contain no unredacted matched values",
         leaked_paths.empty?,
         leaked_paths.empty? ? nil : leaked_paths.map { |p| p.sub("#{ROOT}/", "") }.join(","))
else
  report("result doc exists", false, DOC_PATH)
end

# --- 2026-12-29 remediation re-audit and accepted-metadata policy ---

RECON_DIR = "docs/results/2026-12-29-m4-d-public-visibility-remediation"
TRACKED_REPORT = File.join(ROOT, RECON_DIR, "tracked-audit.json")
GITHUB_REPORT = File.join(ROOT, RECON_DIR, "github-audit.json")
CI_SCAN_REPORT = File.join(ROOT, RECON_DIR, "ci-retained-scan.json")
RECON_DOC = File.join(ROOT, "docs/results/2026-12-29-m4-d-public-visibility-remediation.md")

out, err, status = Open3.capture3(RbConfig.ruby, TOOL, "--root", ROOT, chdir: ROOT)
report("current tracked tree and reachable history audit passes with accepted metadata",
       status.success? &&
       out.include?("security_findings: NONE") &&
       out.include?("unresolved=0") &&
       !out.include?("UNRESOLVED"),
       status.success? ? nil : (err.lines.first || out.lines.first)&.strip)

if File.exist?(TRACKED_REPORT)
  tracked = JSON.parse(File.read(TRACKED_REPORT))
  secret_zero = PublicSurfaceAudit::SECRET_CATEGORIES.all? do |cat|
    %w[working_tree history].all? do |section|
      tracked.dig(section, "categories", cat, "hits").to_i.zero?
    end
  end
  dispositions = tracked["metadata_dispositions"] || {}
  report("remediation tracked/history report is public-surface-audit/2 with no secret findings",
         tracked["schema"] == "public-surface-audit/2" &&
         tracked["security_findings"] == [] &&
         secret_zero &&
         tracked.dig("paths_and_refs", "sensitive_path_findings") == [] &&
         tracked.dig("paths_and_refs", "tag_refs") == [])
  report("tracked/history metadata dispositions are explicit accepted metadata without unresolved entries",
         dispositions.values.all? { |entry| entry["status"] == "ACCEPTED" } &&
         dispositions.key?("working_tree:local_home_path") &&
         dispositions.key?("history:private_ci_vendor_ref") &&
         dispositions.dig("git_metadata:personal_email_commits", "status") == "ACCEPTED" &&
         !PublicSurfaceAudit::ACCEPTED_METADATA_CATEGORIES.key?("personal_email") &&
         tracked.dig("working_tree", "categories", "secret_token", "hits").to_i.zero? &&
         tracked.dig("history", "non_public_url", "hits").to_i.zero?)
  report("tracked audit records explicit history and commit-message URL counters",
         tracked.dig("history", "accepted_historical_vendor_url", "hits") == 0 &&
         tracked.dig("history", "non_public_url", "hits") == 0 &&
         tracked.dig("git_metadata", "commit_message_categories", "accepted_historical_vendor_url", "hits") == 0 &&
         tracked.dig("git_metadata", "commit_message_categories", "non_public_url", "hits") == 0)
else
  report("remediation tracked audit report exists", false, TRACKED_REPORT)
end

if File.exist?(GITHUB_REPORT)
  github = JSON.parse(File.read(GITHUB_REPORT))
  gh_dispositions = github["metadata_dispositions"] || {}
  reviewed_keys = gh_dispositions.select { |_, entry| entry["status"] == "REVIEWED_FALSE_POSITIVE" }.keys
  report("remediation GitHub report is public-surface-audit/2 with reviewed prose false positive and no unresolved findings",
         github["schema"] == "public-surface-audit/2" &&
         github["security_findings"] == [] &&
         github.dig("github", "unresolved_secret_hits").to_h.values.all? { |v| v.to_i.zero? } &&
         github.dig("github", "categories", "personal_email", "hits").to_i.zero? &&
         !gh_dispositions.key?("github:personal_email") &&
         github.dig("github", "reviewed_false_positive_hits", "secret_auth_header").to_i == 2 &&
         reviewed_keys.any? { |key| key.start_with?("github:secret_auth_header:") } &&
         gh_dispositions.values.none? { |entry| entry["status"] == "UNRESOLVED" } &&
         github.dig("github", "non_public_url", "hits").to_i.zero? &&
         github.dig("github", "releases").to_i.zero? &&
         github.dig("github", "tags").to_i.zero?)
else
  report("remediation GitHub audit report exists", false, GITHUB_REPORT)
end

if File.exist?(CI_SCAN_REPORT)
  ci = JSON.parse(File.read(CI_SCAN_REPORT))
  secret_categories = (ci.dig("artifacts", "categories") || {}).keys +
                      (ci.dig("run_logs", "categories") || {}).keys
  complete_scan = lambda do |section, expected_total|
    cov = section["coverage"] || {}
    statuses = section["statuses"] || {}
    expected_total.to_i.positive? &&
      section["scanned_items"].to_i == expected_total.to_i &&
      statuses == { "OK" => expected_total.to_i } &&
      cov["items"].to_i == expected_total.to_i &&
      cov["bytes_scanned"].to_i.positive? &&
      cov["files_scanned"].to_i.positive? &&
      cov["top_entries"].to_i.positive? &&
      cov["files_scanned"].to_i >= cov["top_entries"].to_i &&
      cov["capped_entries"].to_i.zero? &&
      cov["depth_limited_archives"].to_i.zero? &&
      cov["nested_archive_errors"].to_i.zero? &&
      cov["read_errors"].to_i.zero? &&
      cov["items_with_archive_error"].to_i.zero?
  end
  artifacts_total = ci.dig("inventory", "artifacts_total").to_i
  run_logs_total = ci.dig("inventory", "run_logs_total").to_i
  report("retained CI log/artifact scan covers all inventory items with complete status and no secret-material categories",
         ci["schema"] == "ruby-mcp-ci-retained-scan/1" &&
         artifacts_total.positive? && run_logs_total.positive? &&
         complete_scan.call(ci["artifacts"] || {}, artifacts_total) &&
         complete_scan.call(ci["run_logs"] || {}, run_logs_total) &&
         secret_categories.none? { |cat| cat.start_with?("secret_") } &&
         !((ci.dig("artifacts", "categories") || {}).key?("personal_email")) &&
         !((ci.dig("run_logs", "categories") || {}).key?("personal_email")) &&
         ci.dig("artifacts", "unknown_non_public_host_classes").to_i.zero? &&
         ci.dig("run_logs", "unknown_non_public_host_classes").to_i.zero? &&
         ci.dig("inventory", "caches_total").to_i.zero? &&
         ci.dig("inventory", "retention_days") == 90)
else
  report("retained CI scan summary exists", false, CI_SCAN_REPORT)
end

if File.exist?(RECON_DOC)
  doc = File.read(RECON_DOC)
  report("remediation record covers B1-B8 dispositions, licensing, CI scan, webhook, restricted store and release verification",
         %w[B1 B2 B3 B4 B5 B6 B7 B8].all? { |id| doc.include?("| #{id} ") || doc.include?("**#{id}") } &&
         doc.include?("MIT OR Apache-2.0") &&
         doc.include?("13 TTBC-owned") &&
         doc.include?("ACCEPTED") &&
         doc.include?("retained") &&
         doc.include?("webhook") &&
         doc.include?("restricted") &&
         doc.include?("NOT RUN") &&
         doc.include?("BLOCKED") &&
         doc.include?("GO/BLOCKED"))
  licensing_doc = File.read(File.join(ROOT, "docs/licensing.md"))
  provenance_doc = File.read(File.join(ROOT, "docs/provenance-audit.md"))
  report("living licensing/provenance docs no longer defer closed #70 or accepted build-host metadata",
         !licensing_doc.include?("open human decision under #70") &&
         !licensing_doc.include?("#70/#73") &&
         !provenance_doc.include?("#70/#73") &&
         licensing_doc.include?("#98 decision accepts this static metadata") &&
         provenance_doc.include?("accepted as non-sensitive static metadata under issue #98"))
  report("remediation record keeps B6 security condition blocked before visibility change",
         doc.include?("| B6 internal webhook / security settings |") &&
         doc.include?("BLOCKED (maintainer confirmation required)") &&
         doc.include?("Required receiver security measures are **not yet confirmed complete**") &&
         doc.include?("**BLOCKED** for repository visibility change"))
  recon_evidence = ([RECON_DOC] + Dir.glob(File.join(ROOT, RECON_DIR, "**/*"))
                       .select { |path| File.file?(path) }.sort).uniq
  leaked = recon_evidence.select { |path| PublicSurfaceAudit.scan_text(File.read(path)).any? }
  report("remediation record and evidence contain no unredacted matched metadata/secret values",
         leaked.empty?,
         leaked.empty? ? nil : leaked.map { |p| p.sub("#{ROOT}/", "") }.join(","))
  tracked_doc = File.exist?(TRACKED_REPORT) ? JSON.parse(File.read(TRACKED_REPORT)) : {}
  github_doc = File.exist?(GITHUB_REPORT) ? JSON.parse(File.read(GITHUB_REPORT)) : {}
  personal_commits = tracked_doc.dig("git_metadata", "personal_email_commits")
  gh_items = github_doc.dig("github", "issues_and_pulls")
  gh_text_items = github_doc.dig("github", "text_items_scanned")
  grouped = lambda { |n| n.to_i.to_s.reverse.scan(/.{1,3}/).join(",").reverse }
  report("remediation record B2/B3 totals match committed audit evidence",
         personal_commits.to_i.positive? && gh_items.to_i.positive? && gh_text_items.to_i.positive? &&
         doc.include?("#{personal_commits} personal-email commits") &&
         doc.include?("#{gh_items} issues+PRs / #{grouped.call(gh_text_items)} text items"))
  summary_path = File.join(ROOT, RECON_DIR, "tracked-summary.txt")
  report("tracked audit summary records the documented evidence output path",
         File.file?(summary_path) &&
         File.read(summary_path).lines.last.to_s.strip ==
           "wrote redacted report: docs/results/2026-12-29-m4-d-public-visibility-remediation/tracked-audit.json")
else
  report("remediation result doc exists", false, RECON_DOC)
end

if FAILED.empty?
  puts "public_surface_audit_test: PASS"
else
  puts "public_surface_audit_test: FAIL (#{FAILED.length})"
  exit 1
end
