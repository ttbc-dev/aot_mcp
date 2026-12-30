#!/usr/bin/env ruby
# frozen_string_literal: true

# M4-C (#69) license/notice inventory controls. Plain-Ruby assertions
# driving the real tools/notice_inventory.rb in source/package/self-test
# modes against the repository and fabricated packages — no Spinel
# toolchain required. Prints "license_notice_test: PASS" only when every
# control holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
TOOL = File.join(ROOT, "tools/notice_inventory.rb")
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_tool(*args)
  out, err, st = Open3.capture3(RbConfig.ruby, TOOL, *args, chdir: ROOT)
  [st.success?, out + err]
end

ok, out = run_tool
report("source notice inventory passes", ok, out.lines.first&.strip)

ok, out = run_tool("--self-test")
self_test_out = out
report("notice_inventory self-test passes", ok, self_test_out.lines.last&.strip)

label_lines = lambda do |text|
  text.lines.map { |line| line.strip.split(" — ", 2).first }
      .select { |line| line.start_with?("ok ", "FAIL ") }
end
evidence_rel = "docs/results/2026-12-24-m4-c-licensing/notice-inventory-self-test.txt"
evidence = File.read(File.join(ROOT, evidence_rel))
report("committed notice-inventory self-test evidence matches current checks",
       label_lines.call(self_test_out) == label_lines.call(evidence) &&
       self_test_out.lines.last.strip == evidence.lines.last.strip,
       "current=#{self_test_out.lines.last&.strip} evidence=#{evidence.lines.last&.strip}")

result_doc = File.read(File.join(ROOT, "docs/results/2026-12-24-m4-c-licensing.md"))
self_test_count = self_test_out.lines.last.to_s[/: (\d+) ok \/ (\d+) bad/, 1]
report("results doc records current notice-inventory self-test count",
       self_test_count && result_doc.include?("#{self_test_count}/#{self_test_count} self-test checks PASS"))

inventory_evidence = JSON.parse(File.read(File.join(ROOT, "docs/results/2026-12-24-m4-c-licensing/embedded-inventory.json")))
candidate_notice_files = inventory_evidence.dig("notice_resolution", "candidate_notice_files") || {}
expected_notice = {
  "LICENSE-MIT" => ["LICENSE-MIT"],
  "LICENSE-APACHE" => ["LICENSE-APACHE"],
  "NOTICE" => ["NOTICE"],
  "README.txt" => ["README.dist.txt"],
  "THIRD_PARTY.md" => ["THIRD_PARTY.md"],
  "licenses/spinel-MIT.txt" => ["licenses/spinel-MIT.txt"],
  "licenses/mruby-MIT.txt" => ["licenses/mruby-MIT.txt"],
  "licenses/ruby-json-COPYING.txt" => ["licenses/ruby-json-COPYING.txt"],
  "licenses/ruby-json-BSDL.txt" => ["licenses/ruby-json-BSDL.txt"],
  "licenses/ruby-json-LEGAL.txt" => ["licenses/ruby-json-LEGAL.txt"]
}
unchanged_license_rels = %w[
  LICENSE-MIT LICENSE-APACHE
  licenses/spinel-MIT.txt licenses/mruby-MIT.txt
  licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt licenses/ruby-json-LEGAL.txt
]
report("committed embedded inventory evidence uses distinct candidate source root",
       inventory_evidence.dig("notice_resolution", "notice_material_root") == "source-root" &&
       candidate_notice_files.keys.sort == expected_notice.keys.sort &&
       candidate_notice_files.values.all? { |sha| sha.to_s.match?(/\A[0-9a-f]{64}\z/) } &&
       unchanged_license_rels.all? do |rel|
         candidate_notice_files[rel] == Digest::SHA256.file(File.join(ROOT, rel)).hexdigest
       end &&
       inventory_evidence["status"] == "PASS" && inventory_evidence["release_blockers"] == [] &&
       result_doc.include?('--source-root "$candidate"') &&
       !result_doc.include?("--source-root ."))

report("roadmap records #69 license/notice resolution and carried metadata item",
       (roadmap = File.read(File.join(ROOT, "docs/roadmap.md"))).include?("#69 resolved") &&
       roadmap.include?("not a license blocker") &&
       !roadmap.include?("embedded license/notice obligations and build-path metadata remain"))

report("results doc records Linux native verification as NOT RUN for PR",
       result_doc.include?("native.yml") &&
       result_doc.include?("remains NOT RUN for this PR") &&
       !result_doc.include?("covered by the existing required"))

%w[notice-inventory-self-test.txt notice-inventory-source.txt inspect.log dist-verify.log].each do |rel|
  text = File.read(File.join(ROOT, "docs/results/2026-12-24-m4-c-licensing", rel))
  report("committed license evidence has no host-absolute paths: #{rel}",
         !text.match?(%r{/var/folders/|/private/var/|/Users/|/private/tmp|/tmp/}))
end

%w[check-cruby-4.0.10.txt check-cruby-3.4.13.txt].each do |rel|
  log = File.read(File.join(ROOT, "docs/results/2026-12-24-m4-c-licensing", rel))
  report("committed check evidence reflects current checker: #{rel}",
         log.include?("PASS embedded component pins structure") &&
         log.include?("PASS self-test tools/notice_inventory.rb --self-test") &&
         log.include?("PASS doc links") &&
         log.include?("check: all green"))
end

c_out, c_err, c_st = Open3.capture3({ "LC_ALL" => "C", "LANG" => "C" },
                                    RbConfig.ruby, TOOL, "--self-test", chdir: ROOT)
report("notice_inventory self-test passes under C locale",
       c_st.success? && (c_out + c_err).include?("#{self_test_count} ok / 0 bad"))

%w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md
   licenses/spinel-MIT.txt licenses/mruby-MIT.txt
   licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
   licenses/ruby-json-LEGAL.txt docs/provenance-audit.md
   docs/decisions/0007-project-license-and-redistribution.md].each do |rel|
  report("legal/notice file present: #{rel}", File.file?(File.join(ROOT, rel)))
end

mit = File.read(File.join(ROOT, "LICENSE-MIT"))
apache = File.read(File.join(ROOT, "LICENSE-APACHE"))
notice = File.read(File.join(ROOT, "NOTICE"))
readme = File.read(File.join(ROOT, "README.md"))
makefile = File.read(File.join(ROOT, "Makefile"))
report("make dist tracks legal/notice files as rebuild inputs",
       makefile.include?("Makefile docs/pins/toolchain.json") &&
       makefile.include?("LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.dist.txt") &&
       makefile.include?("find lib examples licenses -type f"))

report("project license wording is MIT OR Apache-2.0 (TTBC, either at user's option)",
       mit.include?("Copyright (c) 2026 TTBC") &&
       apache.include?("Apache License") && apache.include?("Version 2.0") &&
       readme.include?("MIT OR Apache-2.0") &&
       readme.include?("either license at the user's option") &&
       notice.include?("MIT OR Apache-2.0") &&
       notice.include?("are NOT dual-licensed") &&
       notice.include?("not affiliated"))

pins = JSON.parse(File.read(File.join(ROOT, "docs/pins/toolchain.json")))
mruby_license_sha = Digest::SHA256.file(File.join(ROOT, "licenses/mruby-MIT.txt")).hexdigest
json_license_shas = %w[
  licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt licenses/ruby-json-LEGAL.txt
].to_h { |rel| [rel, Digest::SHA256.file(File.join(ROOT, rel)).hexdigest] }
report("toolchain pins record embedded third-party revisions",
       pins.dig("embedded_components", "mruby", "commit") ==
         "91c180eb5f21a4274b2eddb2725abe5947d8c2e8" &&
       pins.dig("embedded_components", "mruby", "imported_into_spinel_commit") ==
         "7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc" &&
       pins.dig("embedded_components", "mruby", "license_text_sha256") ==
         mruby_license_sha &&
       pins.dig("embedded_components", "ruby_json", "ref") == "v2.18.0" &&
       pins.dig("embedded_components", "ruby_json", "commit") ==
         "1cdd2122d537d93b32d554dd013f607148291ba4" &&
       pins.dig("embedded_components", "ruby_json", "license_texts") ==
         json_license_shas &&
       notice.include?("91c180eb5f21a4274b2eddb2725abe5947d8c2e8") &&
       notice.include?("7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc") &&
       notice.include?("1cdd2122d537d93b32d554dd013f607148291ba4"))

contract = File.read(File.join(ROOT, "docs/m4-release-contract.md"))
report("release contract reflects implemented #69 licensing state",
       contract.include?("State update (issue #69 implementation)") &&
       contract.include?("recorded in CONTRIBUTING") &&
       !contract.include?("implementation still via #68/") &&
       !contract.include?("when CONTRIBUTING is revised in #71"))

provenance = File.read(File.join(ROOT, "docs/provenance-audit.md"))
third_party = File.read(File.join(ROOT, "THIRD_PARTY.md"))
licensing = File.read(File.join(ROOT, "docs/licensing.md"))
adr = File.read(File.join(ROOT, "docs/decisions/0007-project-license-and-redistribution.md"))
spike_files = [
  "experiments/toolchain/set_select_dispatch_fail.rb",
  "experiments/toolchain/set_select_dispatch_include_fail.rb",
  "experiments/toolchain/set_select_dispatch_ordered_pass.rb",
  "experiments/toolchain/set_select_via_implicit_caller.rb",
  "experiments/toolchain/stored_block_ensure.rb",
  "tools/slice_dist_name.sh",
  "tools/dist_name.sh",
  "tools/package_slice.sh",
  "tools/package.sh",
  "tools/inspect_package.sh",
  "tools/clean_runtime_smoke.sh",
  "tools/product_clean_smoke.sh",
  "tools/measure.py"
]
spike_section = provenance[/^## 2\. .*?^## 3\./m].to_s
spike_table_paths = spike_section.lines.filter_map do |line|
  next unless line.start_with?("| `")
  line[/\A\| `([^`]+)`/, 1]
end
obsolete = [
  "internal reuse only",
  "internal-reuse-only",
  "excluded from the project MIT OR Apache-2.0 grant",
  "not distributed in product archives",
  "sanitization/re-derivation/removal or explicit licensing"
]
living_license_docs = [notice, provenance, third_party, licensing, adr]
report("13 TTBC-owned spike-derived files are licensed under the project dual license",
       spike_files.all? { |rel| spike_table_paths.include?(rel) } &&
       spike_table_paths.uniq.length == 13 &&
       spike_files.all? { |rel| File.file?(File.join(ROOT, rel)) } &&
       provenance.include?("The maintainer decision recorded in\nissue #98 approves licensing the 13 tracked files") &&
       provenance.include?("**MIT OR Apache-2.0** dual license (Copyright (c) 2026 TTBC)") &&
       notice.include?("including TTBC-owned spike-derived files") &&
       notice.include?("covered by the same project dual license") &&
       third_party.include?("TTBC-owned spike-derived files") &&
       third_party.include?("**MIT OR Apache-2.0** dual") &&
       third_party.include?("issue #98") &&
       licensing.include?("TTBC-owned spike-derived files") &&
       licensing.include?("issue #98") &&
       adr.include?("13 TTBC-owned spike-derived files") &&
       adr.include?("issue #98"))
report("obsolete internal-reuse-only license restrictions are removed from living docs",
       living_license_docs.none? { |doc| obsolete.any? { |phrase| doc.include?(phrase) } })

report("licensing document distinguishes pinned sources from unpinned harness entries",
       licensing.include?("pinned research/reference sources") &&
       licensing.include?("not product dependencies") &&
       licensing.include?("re-verified at its exact version before reuse"))

report("distributed THIRD_PARTY excludes private TTBC references",
       !third_party.match?(/shimpeiws\/|spike-spinel-devflow|spike-eval-free-mcp|ttbc-dev\/dan/) &&
       third_party.include?("repository-only provenance") &&
       provenance.include?("repository-only") &&
       provenance.include?("shimpeiws/spike-spinel-devflow"))

agents = File.read(File.join(ROOT, "AGENTS.md"))
report("working agreement records #69 license/notice resolution",
       agents.include?("Embedded license/notice blockers") &&
       agents.include?("resolved by #69") &&
       !agents.include?("Unresolved embedded license/notice") &&
       agents.include?("not a license blocker"))

report("provenance documentation matches distributed archive contents",
       provenance.include?("repository-only audit") &&
       provenance.include?("reviewed `README.dist.txt` staged as `README.txt`") &&
       !provenance.include?("this provenance record in source and archives"))

report("provenance audit classifies adopted project license texts separately",
       provenance.include?("adopted project license texts") &&
       provenance.include?("standard placeholder copyright") &&
       !provenance.include?("README.md`, legal/notice files"))

report("ADR 0007 records spike provenance location consistently",
       adr.include?("docs/provenance-audit.md") &&
       adr.include?("remain not\n   staged in product archives") &&
       !adr.include?("provenance remains listed"))

report("distributed provenance and NOTICE are self-contained without dangling doc references",
       third_party.include?("research-only references and embedded runtime") &&
       !third_party.include?("research only — nothing copied") &&
       third_party.include?("Embedded per-file provenance") &&
       third_party.include?("json/add/range.rb") &&
       !third_party.include?("docs/") &&
       !notice.include?("docs/") &&
       File.read(File.join(ROOT, "README.dist.txt")).include?("Project license and notices"))

report("package README is staged from reviewed distribution file",
       File.read(File.join(ROOT, "tools/package.sh")).include?('cp README.dist.txt "$staging/README.txt"') &&
       File.read(File.join(ROOT, "Makefile")).include?("README.dist.txt"))

report("NOTICE separates Spinel regexp shim attribution from mruby-derived components",
       notice.include?("Spinel-authored regexp adaptation layer") &&
       notice.include?("lib/regexp/re_spinel.c") &&
       !notice.include?("lib/regexp/** (mruby-regexp engine, Unicode tables and") &&
       third_party.include?("Spinel regexp adaptation shim") &&
       File.read(File.join(ROOT, "docs/embedded-component-inventory.md")).include?("Spinel regexp adaptation shim"))

report("results doc maintenance cost counts project and third-party texts accurately",
       result_doc.include?("two project license files") &&
       result_doc.include?("five") &&
       result_doc.include?("third-party license texts under `licenses/`") &&
       !result_doc.include?("five legal files + three"))

Dir.mktmpdir("license-notice-test") do |tmp|
  pkg = File.join(tmp, "pkg")
  FileUtils.mkdir_p(File.join(pkg, "licenses"))
  (%w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md] +
   %w[licenses/spinel-MIT.txt licenses/mruby-MIT.txt
      licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
      licenses/ruby-json-LEGAL.txt]).each do |rel|
    FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
  end
  FileUtils.cp(File.join(ROOT, "README.dist.txt"), File.join(pkg, "README.txt"))
  valid_readme = File.read(File.join(pkg, "README.txt"))
  ok, out = run_tool("--package", pkg)
  report("package notice inventory passes for a complete archive", ok, out.lines.first&.strip)

  # Non-regular entry at a required license path is rejected.
  spinel_license = File.join(pkg, "licenses/spinel-MIT.txt")
  FileUtils.rm_f(spinel_license)
  FileUtils.mkdir_p(spinel_license)
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects non-regular third-party license entry",
         !ok && out.include?("non-regular"))
  FileUtils.rm_rf(spinel_license)
  FileUtils.cp(File.join(ROOT, "licenses/spinel-MIT.txt"), spinel_license)

  # Symlinked project/notice/provenance/README files are rejected even when
  # their target content matches.
  %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.txt].each do |rel|
    target = File.join(tmp, "symlink-target-#{rel.tr('/', '_')}")
    FileUtils.cp(File.join(pkg, rel), target)
    FileUtils.rm_f(File.join(pkg, rel))
    File.symlink(target, File.join(pkg, rel))
    ok, out = run_tool("--package", pkg)
    report("package notice inventory rejects symlinked #{rel}",
           !ok && out.include?("#{rel}: missing or non-regular file"))
    FileUtils.rm_f(File.join(pkg, rel))
    FileUtils.cp(target, File.join(pkg, rel))
  end

  # Missing third-party text is rejected.
  FileUtils.rm_f(File.join(pkg, "licenses/ruby-json-BSDL.txt"))
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects missing third-party license",
         !ok && out.include?("missing licenses/ruby-json-BSDL.txt"))
  FileUtils.cp(File.join(ROOT, "licenses/ruby-json-BSDL.txt"),
               File.join(pkg, "licenses/ruby-json-BSDL.txt"))

  # Mutated upstream license text is rejected by the pinned digest.
  File.write(File.join(pkg, "licenses/mruby-MIT.txt"), "MIT\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects mutated upstream license text",
         !ok && out.include?("SHA256"))
  FileUtils.cp(File.join(ROOT, "licenses/mruby-MIT.txt"),
               File.join(pkg, "licenses/mruby-MIT.txt"))

  # Truncated project LICENSE-MIT retaining marker strings is rejected by
  # the pinned digest (notice-retention clause omitted).
  File.write(File.join(pkg, "LICENSE-MIT"),
             "MIT License\n\nCopyright (c) 2026 TTBC\n\n" \
             "Permission is hereby granted, free of charge\n\n" \
             "THE SOFTWARE IS PROVIDED \"AS IS\"\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects truncated project LICENSE-MIT",
         !ok && out.include?("SHA256"))
  FileUtils.cp(File.join(ROOT, "LICENSE-MIT"), File.join(pkg, "LICENSE-MIT"))

  # Apache license stripped of its terms while retaining marker lines is
  # rejected by the pinned digest.
  File.write(File.join(pkg, "LICENSE-APACHE"),
             "Apache License\nVersion 2.0, January 2004\n" \
             "http://www.apache.org/licenses/\n" \
             "TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION\n" \
             "END OF TERMS AND CONDITIONS\n\n" \
             "Copyright [yyyy] [name of copyright owner]\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects stripped project LICENSE-APACHE",
         !ok && out.include?("SHA256"))
  FileUtils.cp(File.join(ROOT, "LICENSE-APACHE"), File.join(pkg, "LICENSE-APACHE"))

  # Package README.txt must carry the license wording and reject stale text.
  File.write(File.join(pkg, "README.txt"), valid_readme.gsub("either license at the user's option", "dual"))
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects README missing either-license wording",
         !ok && out.include?("README.txt: missing required marker"))
  File.write(File.join(pkg, "README.txt"), valid_readme + "\nALL RIGHTS RESERVED\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects README stale all-rights-reserved",
         !ok && out.include?("README.txt: contains forbidden"))
  File.write(File.join(pkg, "README.txt"), valid_readme + "\nAll rights reserved.\nCommercial use prohibited.\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects marker-preserving README drift",
         !ok && out.include?("README.txt: SHA256"))
  File.write(File.join(pkg, "README.txt"), valid_readme + "\nSee docs/provenance-audit.md.\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects README dangling doc reference",
         !ok && out.include?("README.txt: forbidden dangling repository doc reference"))
  File.write(File.join(pkg, "README.txt"), valid_readme)

  original_notice = File.read(File.join(pkg, "NOTICE"))
  original_third_party = File.read(File.join(pkg, "THIRD_PARTY.md"))
  File.write(File.join(pkg, "NOTICE"), original_notice + "\nMarker-preserving post-build edit.\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects marker-preserving NOTICE drift",
         !ok && out.include?("SHA256"))
  File.write(File.join(pkg, "NOTICE"), original_notice)
  File.write(File.join(pkg, "THIRD_PARTY.md"),
             original_third_party + "\nMarker-preserving post-build edit.\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects marker-preserving THIRD_PARTY drift",
         !ok && out.include?("SHA256"))
  File.write(File.join(pkg, "THIRD_PARTY.md"),
             original_third_party + "\nshimpeiws/spike-spinel-devflow\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects private-reference leak",
         !ok && out.include?("forbidden private reference"))
  File.write(File.join(pkg, "THIRD_PARTY.md"), original_third_party)

  # Stale blocker wording / missing attribution is rejected.
  File.write(File.join(pkg, "NOTICE"),
             original_notice.gsub("mruby", "runtime") + "\nALL RIGHTS RESERVED\n")
  ok, out = run_tool("--package", pkg)
  report("package notice inventory rejects stale blocker wording",
         !ok && out.include?("notice-inventory: FAIL"))
end

if FAILED.empty?
  puts "license_notice_test: PASS"
else
  puts "license_notice_test: #{FAILED.size} failure(s)"
  exit 1
end
