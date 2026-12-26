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

if FAILED.empty?
  puts "public_surface_audit_test: PASS"
else
  puts "public_surface_audit_test: FAIL (#{FAILED.length})"
  exit 1
end
