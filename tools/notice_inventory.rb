#!/usr/bin/env ruby
# frozen_string_literal: true

# License and notice inventory gate (M4-C, issue #69).
#
#   ruby tools/notice_inventory.rb [--root DIR]
#   ruby tools/notice_inventory.rb --package EXTRACTED_PACKAGE_DIR
#   ruby tools/notice_inventory.rb --self-test
#
# Source mode verifies the repository's approved MIT OR Apache-2.0
# (Copyright (c) 2026 TTBC) license files by pinned SHA256/content, the
# embedded-component upstream revisions pinned in docs/pins/toolchain.json,
# the exact upstream third-party license texts under licenses/ (SHA256
# pinned to the audited upstream revisions), the separation/non-endorsement
# wording in NOTICE, the per-file provenance audit and
# README/CONTRIBUTING/living-doc wording.
#
# Package mode verifies an extracted product archive contains every
# mandatory legal/notice/provenance file with the same content/hash
# obligations. It never mutates files and fails closed on any missing,
# mutated or contradictory notice.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

# Legal/notice texts contain UTF-8 (em dashes); explicit external encoding
# keeps marker checks identical under C/POSIX CI locales.
Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("..", __dir__) unless defined?(ROOT)

EXPECTED_PROJECT_LICENSE_FILES = {
  "LICENSE-MIT" => {
    sha: "dca28a81932125e1cba031e716e84385aa4b8184cb25b646140432def392f8df",
    markers: [
      "MIT License", "Copyright (c) 2026 TTBC",
      "Permission is hereby granted, free of charge",
      'THE SOFTWARE IS PROVIDED "AS IS"'
    ]
  },
  "LICENSE-APACHE" => {
    sha: "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
    markers: [
      "Apache License", "Version 2.0, January 2004",
      "http://www.apache.org/licenses/",
      "TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION",
      "END OF TERMS AND CONDITIONS"
    ]
  }
}.freeze

EXPECTED_SPINEL_PIN_COMMIT = "22e9582018369e9156ac36a2ccf599dede7916c3"

EXPECTED_EMBEDDED_PINS = {
  "mruby" => {
    "repository" => "https://github.com/mruby/mruby",
    "commit" => "91c180eb5f21a4274b2eddb2725abe5947d8c2e8",
    "imported_into_spinel_commit" => "7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc",
    "license_text" => "licenses/mruby-MIT.txt"
  },
  "ruby_json" => {
    "repository" => "https://github.com/ruby/json",
    "ref" => "v2.18.0",
    "commit" => "1cdd2122d537d93b32d554dd013f607148291ba4"
  }
}.freeze

EXPECTED_RUBY_JSON_LICENSE_TEXTS = %w[
  licenses/ruby-json-COPYING.txt
  licenses/ruby-json-BSDL.txt
  licenses/ruby-json-LEGAL.txt
].freeze

EXPECTED_LICENSE_FILES = {
  "licenses/spinel-MIT.txt" => {
    sha: "a5584a3689ec35004d1f33c8bc13d0495c36541bb42acae922532c3841b59f86",
    markers: ["Copyright (c) 2024- Yukihiro Matsumoto", "Permission is hereby granted, free of charge"]
  },
  "licenses/mruby-MIT.txt" => {
    sha: "07dc3c033f3f0ee600f76ac52211a04cbb67e722f8da44767687e86151586170",
    markers: ["Copyright (c) 2010- mruby developers", "Permission is hereby granted, free of charge"]
  },
  "licenses/ruby-json-COPYING.txt" => {
    sha: "f5eb1b2956d5f7a67b2e5722a3749bc2fe86f9c580f2e3f5a08519cf073b5864",
    markers: ["Ruby is copyrighted free software by Yukihiro Matsumoto", "2-clause BSDL"]
  },
  "licenses/ruby-json-BSDL.txt" => {
    sha: "36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0",
    markers: ["Copyright (C) 1993-2013 Yukihiro Matsumoto", "Redistribution and use in source and binary forms"]
  },
  "licenses/ruby-json-LEGAL.txt" => {
    sha: "e888ee7fedf28a18fa722ab3fb698c4fe722b92fcbfe3d21fb338446c8edfcc7",
    markers: ["LEGAL NOTICE INFORMATION", "All the files in this distribution are covered under either the Ruby's"]
  }
}.freeze

NOTICE_MARKERS = [
  "MIT OR Apache-2.0",
  "either license at the user's option",
  "Copyright (c) 2026 TTBC",
  "are NOT dual-licensed",
  "not affiliated",
  "endorsed by the upstream projects",
  "22e9582018369e9156ac36a2ccf599dede7916c3",
  "91c180eb5f21a4274b2eddb2725abe5947d8c2e8",
  "7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc",
  "1cdd2122d537d93b32d554dd013f607148291ba4",
  "licenses/spinel-MIT.txt",
  "licenses/mruby-MIT.txt",
  "licenses/ruby-json-COPYING.txt",
  "licenses/ruby-json-BSDL.txt",
  "Spinel",
  "mruby",
  "ruby/json",
  "Ruby License",
  "2-clause BSDL",
  "including TTBC-owned spike-derived files",
  "covered by the same project dual license",
  "repository-only provenance notes",
  "Spinel-authored regexp adaptation layer"
].freeze

THIRD_PARTY_MARKERS = [
  "Copied material",
  "matz/spinel",
  "22e9582018369e9156ac36a2ccf599dede7916c3",
  "91c180eb5f21a4274b2eddb2725abe5947d8c2e8",
  "ruby/json",
  "1cdd2122d537d93b32d554dd013f607148291ba4",
  "licenses/ruby-json-COPYING.txt",
  "licenses/mruby-MIT.txt",
  "repository-only provenance",
  "TTBC-owned spike-derived files",
  "MIT OR Apache-2.0",
  "issue #98",
  "Spinel regexp adaptation shim",
  "research-only references and embedded runtime",
  "Embedded per-file provenance",
  "packages/json/json.rb",
  "sp_json.c",
  "lib/sp_bigint.c"
].freeze

EXPECTED_NOTICE_SHA256 = {
  "NOTICE" => "023de0665e4f4753ca4d2c9f7ffc44e1f559d6ffd0bcc01356aac446c8d947dd",
  "THIRD_PARTY.md" => "951905df5508d99707fbbf05fc471341144baf729ce597c3788dbd6630656433",
  "README.md" => "673c5100bfa74deb460baee93d053e3840b995e5ae69623328cbfd2dd5eccce6",
  "README.dist.txt" => "dfc345e5b4695f21d830b207defbef5eab1f433c65277faf8404b0a205a4dc5c",
  "CONTRIBUTING.md" => "3cb5b36cf16d10ae7310d9032a745faab04003f3bb4f2bd3015e8a8e513a3bcb",
  "AGENTS.md" => "c1177145ae62b741fa62625e6bd6c15bf41317ba6b89e9ba0d237d0845e29411",
  "docs/licensing.md" => "cee969fab308c85517c670f8b27e1468661005c112816c1bd03073e6c9dac55b",
  "docs/provenance-audit.md" => "3ae392052e1fcd70374a6904100c015c7611542bfa536e4fc78924f63fe8e57f",
  "docs/embedded-component-inventory.md" => "f2a22954e3e9ed7b7860e37476e3464e49b99aee7a13ec43e6bb2bd41be84b80",
  "docs/decisions/0007-project-license-and-redistribution.md" => "8fe7ae3f62fe966190fbcdff3d9b0e93e1a5c597f603d2cf630f8a350d90a206",
  "docs/m4-release-contract.md" => "b5f3b557970f3fdefcbd00e4f13f49a4b79e3e188d0df8417bfa528fd837d232",
  "docs/roadmap.md" => "826891aadec0d8977ffb1d6026a2c60e18de31cfe7ae07fb507a1a03a04d27b7",
  "README.txt" => "dfc345e5b4695f21d830b207defbef5eab1f433c65277faf8404b0a205a4dc5c"
}.freeze

ROADMAP_MARKERS = [
  "#98/M4-D",
  "#71 M4-E",
  "#69 resolved",
  "not a license blocker",
  "M4-C",
  "public-surface re-audit is **PASS**"
].freeze

AGENTS_MARKERS = [
  "#71 public docs",
  "Working agreement",
  "resolved by #69",
  "not a license blocker",
  "#98 completed the"
].freeze

PRIVATE_REFERENCE_MARKERS = [
  "shimpeiws/",
  "spike-spinel-devflow",
  "spike-eval-free-mcp",
  "ttbc-dev/dan"
].freeze

PROVENANCE_MARKERS = [
  "Per-file provenance",
  "verbatim upstream license texts",
  "not project-licensed work",
  "lib/regexp/re_compile.c",
  "lib/sp_bigint.c",
  "lib/sp_dtoa.c",
  "packages/json/json.rb",
  "sp_json.c",
  "experiments/toolchain/stored_block_ensure.rb",
  "91c180eb5f21a4274b2eddb2725abe5947d8c2e8",
  "1cdd2122d537d93b32d554dd013f607148291ba4",
  "22e9582018369e9156ac36a2ccf599dede7916c3",
  "13 tracked files",
  "licensed under the project",
  "issue #98",
  "not third-party material",
  "repository-only audit",
  "reviewed `README.dist.txt` staged as `README.txt`",
  "adopted project license texts",
  "standard placeholder copyright"
] + %w[
  bigdecimal complex core date date_time exception ostruct rational set string time
  range regexp struct symbol
].map { |n| "json/add/#{n}.rb" }.freeze

README_MARKERS = [
  "Supported feature matrix",
  "Quickstart from a fresh checkout",
  "stdio client setup",
  "Troubleshooting",
  "Unsupported features",
  "MIT OR Apache-2.0",
  "either license at the user's option",
  "LICENSE-MIT",
  "LICENSE-APACHE",
  "NOTICE",
  "TTBC"
].freeze

PACKAGE_README_MARKERS = [
  "Quickstart: native binary",
  "Quickstart: run from source",
  "Verify the artifact identity",
  "Troubleshooting",
  "MIT OR Apache-2.0",
  "either license at the user's option",
  "Copyright (c) 2026 TTBC",
  "LICENSE-MIT",
  "LICENSE-APACHE",
  "NOTICE",
  "THIRD_PARTY.md",
  "licenses/"
].freeze

CONTRIBUTING_MARKERS = [
  "Bug reports and feature requests",
  "SECURITY.md",
  "Inbound license",
  "MIT OR Apache-2.0",
  "same dual license"
].freeze

LICENSING_MARKERS = [
  "Adopted project license",
  "MIT OR Apache-2.0",
  "Copyright (c) 2026 TTBC",
  "mruby/mruby",
  "ruby/json",
  "v2.18.0",
  "resolved",
  "TTBC-owned spike-derived files",
  "issue #98",
  "pinned research/reference sources",
  "not product dependencies",
  "re-verified at its exact version before reuse"
].freeze

EMBEDDED_INVENTORY_MARKERS = [
  "resolved by #69",
  "Copyright (c) 2026 TTBC",
  "licenses/mruby-MIT.txt",
  "licenses/ruby-json-COPYING.txt",
  "Spinel regexp adaptation shim"
].freeze

ADR_MARKERS = [
  "MIT OR Apache-2.0",
  "Copyright (c) 2026 TTBC",
  "NOTICE",
  "licenses/spinel-MIT.txt",
  "licenses/mruby-MIT.txt",
  "licenses/ruby-json-COPYING.txt",
  "13 TTBC-owned spike-derived files",
  "issue #98"
].freeze

CONTRACT_MARKERS = [
  "State update (issue #69 implementation)",
  "recorded in CONTRIBUTING",
  "implementation and evidence recorded via #68/#69 in ADR 0006 and"
].freeze

FORBIDDEN_LIVING_TEXT = [
  "ALL RIGHTS RESERVED",
  "POLICY RECORDED — IMPLEMENTATION PENDING",
  "pending #69",
  "#69 work and still open",
  "implementation still via #68/",
  "when CONTRIBUTING is revised in #71",
  "embedded license/notice obligations and build-path metadata remain",
  "internal reuse only",
  "internal-reuse-only",
  "excluded from the project MIT OR Apache-2.0 grant",
  "not distributed in product archives",
  "sanitization/re-derivation/removal or explicit licensing"
].freeze

class Checker
  attr_reader :failures

  def initialize
    @failures = []
  end

  def fail!(msg)
    @failures << msg
  end

  def regular_file?(path)
    stat = File.lstat(path)
    stat.file? && !stat.symlink?
  rescue Errno::ENOENT
    false
  end

  def check_file(root, rel, markers: [])
    path = File.join(root, rel)
    unless regular_file?(path)
      fail!("#{rel}: missing or non-regular file")
      return nil
    end
    text = File.read(path)
    markers.each do |marker|
      fail!("#{rel}: missing required marker #{marker.inspect}") unless text.include?(marker)
    end
    text
  end

  def check_forbidden(root, rel, extra: [])
    path = File.join(root, rel)
    return unless regular_file?(path)
    text = File.read(path)
    (FORBIDDEN_LIVING_TEXT + extra).each do |marker|
      fail!("#{rel}: contains forbidden stale/contradictory text #{marker.inspect}") if text.include?(marker)
    end
  end

  def check_license_texts(root)
    dir = File.join(root, "licenses")
    dir_stat = begin
      File.lstat(dir)
    rescue Errno::ENOENT
      nil
    end
    unless dir_stat && dir_stat.directory? && !dir_stat.symlink?
      fail!("licenses/: directory missing or non-regular")
      return
    end
    actual = Dir.children(dir).sort.map { |f| "licenses/#{f}" }
    expected = EXPECTED_LICENSE_FILES.keys.sort
    missing = expected - actual
    extra = actual - expected
    fail!("licenses/: missing #{missing.join(', ')}") unless missing.empty?
    fail!("licenses/: unexpected file(s) requiring audit: #{extra.join(', ')}") unless extra.empty?
    EXPECTED_LICENSE_FILES.each do |rel, spec|
      path = File.join(root, rel)
      stat = begin
        File.lstat(path)
      rescue Errno::ENOENT
        nil
      end
      unless stat && stat.file? && !stat.symlink?
        fail!("#{rel}: missing or non-regular file (directory/symlink rejected)")
        next
      end
      sha = Digest::SHA256.file(path).hexdigest
      fail!("#{rel}: SHA256 #{sha} != audited upstream #{spec[:sha]}") unless sha == spec[:sha]
      text = File.read(path)
      spec[:markers].each do |marker|
        fail!("#{rel}: missing upstream marker #{marker.inspect}") unless text.include?(marker)
      end
    end
  end

  def check_project_licenses(root)
    EXPECTED_PROJECT_LICENSE_FILES.each do |rel, spec|
      path = File.join(root, rel)
      text = check_file(root, rel, markers: spec[:markers])
      next unless text
      sha = Digest::SHA256.file(path).hexdigest
      fail!("#{rel}: SHA256 #{sha} != pinned project license #{spec[:sha]}") unless sha == spec[:sha]
      fail!("LICENSE-MIT: copyright holder must be TTBC") if rel == "LICENSE-MIT" && !text.include?("Copyright (c) 2026 TTBC")
      if rel == "LICENSE-APACHE" && !text.include?("Copyright [yyyy] [name of copyright owner]")
        fail!("LICENSE-APACHE: placeholder copyright must remain standard")
      end
    end
  end

  def check_embedded_pins(root)
    rel = "docs/pins/toolchain.json"
    path = File.join(root, rel)
    unless regular_file?(path)
      fail!("#{rel}: missing or non-regular file")
      return
    end
    pins = JSON.parse(File.read(path))
    spinel = pins["spinel"]
    unless spinel.is_a?(Hash) && spinel["commit"] == EXPECTED_SPINEL_PIN_COMMIT
      fail!("#{rel}: spinel.commit does not match pinned #{EXPECTED_SPINEL_PIN_COMMIT}")
    end
    embedded = pins["embedded_components"]
    unless embedded.is_a?(Hash)
      fail!("#{rel}: missing embedded_components pin block")
      return
    end
    EXPECTED_EMBEDDED_PINS.each do |key, expected|
      actual = embedded[key]
      unless actual.is_a?(Hash)
        fail!("#{rel}: missing embedded_components.#{key}")
        next
      end
      expected.each do |field, want|
        got = actual[field]
        fail!("#{rel}: embedded_components.#{key}.#{field} #{got.inspect} != #{want.inspect}") unless got == want
      end
    end
    mruby_pins = embedded["mruby"]
    if mruby_pins.is_a?(Hash)
      rel_text = mruby_pins["license_text"]
      want_sha = EXPECTED_LICENSE_FILES.dig(rel_text, :sha)
      got_sha = mruby_pins["license_text_sha256"]
      fail!("#{rel}: embedded_components.mruby.license_text_sha256 #{got_sha.inspect} != #{want_sha.inspect}") unless want_sha && got_sha == want_sha
    end
    json_pins = embedded["ruby_json"]
    if json_pins.is_a?(Hash)
      texts = json_pins["license_texts"]
      unless texts.is_a?(Hash) && texts.keys.sort == EXPECTED_RUBY_JSON_LICENSE_TEXTS.sort
        fail!("#{rel}: embedded_components.ruby_json.license_texts keys #{texts.is_a?(Hash) ? texts.keys.sort.inspect : texts.inspect} != #{EXPECTED_RUBY_JSON_LICENSE_TEXTS.sort.inspect}")
      else
        EXPECTED_RUBY_JSON_LICENSE_TEXTS.each do |license_rel|
          want_sha = EXPECTED_LICENSE_FILES.dig(license_rel, :sha)
          got_sha = texts[license_rel]
          fail!("#{rel}: embedded_components.ruby_json.license_texts[#{license_rel.inspect}] #{got_sha.inspect} != #{want_sha.inspect}") unless want_sha && got_sha == want_sha
        end
      end
    end
  rescue JSON::ParserError => e
    fail!("#{rel}: invalid JSON (#{e.message})")
  end

  def check_pinned_notice_file(root, rel, markers)
    text = check_file(root, rel, markers: markers)
    return unless text
    path = File.join(root, rel)
    sha = Digest::SHA256.file(path).hexdigest
    want = EXPECTED_NOTICE_SHA256[rel]
    fail!("#{rel}: SHA256 #{sha} != pinned notice #{want}") unless sha == want
  end

  def check_private_references(root, rels)
    rels.each do |rel|
      path = File.join(root, rel)
      next unless regular_file?(path)
      text = File.read(path)
      PRIVATE_REFERENCE_MARKERS.each do |marker|
        fail!("#{rel}: forbidden private reference #{marker.inspect}") if text.include?(marker)
      end
    end
  end

  def check_no_repo_doc_references(root, rels)
    rels.each do |rel|
      path = File.join(root, rel)
      next unless regular_file?(path)
      text = File.read(path)
      fail!("#{rel}: forbidden dangling repository doc reference \"docs/\"") if text.include?("docs/")
    end
  end

  def check_notice(root)
    check_pinned_notice_file(root, "NOTICE", NOTICE_MARKERS)
    check_forbidden(root, "NOTICE")
  end

  def check_source(root)
    check_project_licenses(root)
    check_embedded_pins(root)
    check_license_texts(root)
    check_notice(root)
    check_pinned_notice_file(root, "THIRD_PARTY.md", THIRD_PARTY_MARKERS)
    check_forbidden(root, "THIRD_PARTY.md")
    check_private_references(root, %w[NOTICE THIRD_PARTY.md README.dist.txt README.md CONTRIBUTING.md SECURITY.md CHANGELOG.md examples/README.md docs/release-notes/v0.1.0.md])
    check_no_repo_doc_references(root, %w[NOTICE THIRD_PARTY.md README.dist.txt])
    check_pinned_notice_file(root, "docs/provenance-audit.md", PROVENANCE_MARKERS)
    check_pinned_notice_file(root, "docs/licensing.md", LICENSING_MARKERS)
    check_pinned_notice_file(root, "docs/embedded-component-inventory.md", EMBEDDED_INVENTORY_MARKERS)
    check_pinned_notice_file(root, "docs/decisions/0007-project-license-and-redistribution.md", ADR_MARKERS)
    check_pinned_notice_file(root, "README.md", README_MARKERS)
    check_pinned_notice_file(root, "README.dist.txt", PACKAGE_README_MARKERS)
    check_pinned_notice_file(root, "CONTRIBUTING.md", CONTRIBUTING_MARKERS)
    check_pinned_notice_file(root, "AGENTS.md", AGENTS_MARKERS)
    check_pinned_notice_file(root, "docs/m4-release-contract.md", CONTRACT_MARKERS)
    check_pinned_notice_file(root, "docs/roadmap.md", ROADMAP_MARKERS)
    %w[
      README.md README.dist.txt CONTRIBUTING.md AGENTS.md NOTICE docs/licensing.md
      docs/provenance-audit.md docs/embedded-component-inventory.md
      docs/decisions/0007-project-license-and-redistribution.md
      docs/m4-release-contract.md docs/roadmap.md
    ].each { |rel| check_forbidden(root, rel) }
  end

  def check_package(dir)
    required = %w[
      LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.txt
      licenses/spinel-MIT.txt licenses/mruby-MIT.txt
      licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
      licenses/ruby-json-LEGAL.txt
    ]
    required.each do |rel|
      fail!("package: missing #{rel}") unless File.file?(File.join(dir, rel))
    end
    check_project_licenses(dir)
    check_license_texts(dir)
    check_notice(dir)
    check_pinned_notice_file(dir, "THIRD_PARTY.md", THIRD_PARTY_MARKERS)
    check_forbidden(dir, "THIRD_PARTY.md")
    check_pinned_notice_file(dir, "README.txt", PACKAGE_README_MARKERS)
    check_forbidden(dir, "README.txt")
    check_private_references(dir, %w[NOTICE THIRD_PARTY.md README.txt])
    check_no_repo_doc_references(dir, %w[NOTICE THIRD_PARTY.md README.txt])
    actual_licenses = File.directory?(File.join(dir, "licenses")) ?
      Dir.children(File.join(dir, "licenses")).sort.map { |f| "licenses/#{f}" } : []
    expected_licenses = EXPECTED_LICENSE_FILES.keys.sort
    extra = actual_licenses - expected_licenses
    fail!("package: unexpected licenses/ file(s): #{extra.join(', ')}") unless extra.empty?
  end
end

def run_source(root)
  c = Checker.new
  c.check_source(root)
  if c.failures.empty?
    puts "notice-inventory: PASS (source)"
    true
  else
    c.failures.each { |f| warn "notice-inventory: FAIL - #{f}" }
    false
  end
end

def run_package(dir)
  c = Checker.new
  c.check_package(dir)
  if c.failures.empty?
    puts "notice-inventory: PASS (package)"
    true
  else
    c.failures.each { |f| warn "notice-inventory: FAIL - #{f}" }
    false
  end
end

def self_test
  pass = 0
  bad = 0
  report = lambda do |ok, label, detail = nil|
    puts format("  %s %s%s", ok ? "ok  " : "FAIL", label, detail ? " — #{detail}" : "")
    ok ? pass += 1 : bad += 1
  end
  invoke = lambda do |*args|
    out, err, st = Open3.capture3(RbConfig.ruby, __FILE__, *args)
    [st.success?, out + err]
  end

  Dir.mktmpdir("notice-inventory-selftest") do |tmp|
    src = File.join(tmp, "root")
    %w[
      LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.md README.dist.txt
      CONTRIBUTING.md AGENTS.md
      docs/licensing.md docs/provenance-audit.md docs/embedded-component-inventory.md
      docs/decisions/0007-project-license-and-redistribution.md
      docs/m4-release-contract.md docs/roadmap.md docs/pins/toolchain.json
    ].each do |rel|
      FileUtils.mkdir_p(File.dirname(File.join(src, rel)))
      FileUtils.cp(File.join(ROOT, rel), File.join(src, rel))
    end
    FileUtils.mkdir_p(File.join(src, "licenses"))
    EXPECTED_LICENSE_FILES.each_key do |rel|
      FileUtils.cp(File.join(ROOT, rel), File.join(src, rel))
    end

    ok, out = invoke.call("--root", src)
    report.call(ok, "source fixture passes", out.lines.last&.strip)

    mutations = {
      "missing LICENSE-MIT" => ->(r) { FileUtils.rm_f(File.join(r, "LICENSE-MIT")) },
      "mutated mruby license text" => ->(r) { File.write(File.join(r, "licenses/mruby-MIT.txt"), "MIT\n") },
      "missing NOTICE mruby attribution" => ->(r) {
        p = File.join(r, "NOTICE"); File.write(p, File.read(p).sub("91c180eb5f21a4274b2eddb2725abe5947d8c2e8", "00000000"))
      },
      "stale ALL RIGHTS RESERVED in NOTICE" => ->(r) {
        File.write(File.join(r, "NOTICE"), File.read(File.join(r, "NOTICE")) + "\nALL RIGHTS RESERVED\n")
      },
      "README missing either-license wording" => ->(r) {
        p = File.join(r, "README.md"); File.write(p, File.read(p).gsub("either license at the user's option", "dual"))
      },
      "CONTRIBUTING missing inbound license" => ->(r) {
        p = File.join(r, "CONTRIBUTING.md"); File.write(p, File.read(p).gsub("Inbound license", "Note"))
      },
      "provenance audit missing sp_json.c" => ->(r) {
        p = File.join(r, "docs/provenance-audit.md"); File.write(p, File.read(p).gsub("sp_json.c", "core.c"))
      },
      "provenance audit misclassifies upstream license texts" => ->(r) {
        p = File.join(r, "docs/provenance-audit.md")
        File.write(p, File.read(p).gsub("verbatim upstream license texts", "license files"))
      },
      "unexpected license file" => ->(r) { File.write(File.join(r, "licenses/extra.txt"), "extra\n") },
      "required license path is a directory" => ->(r) {
        p = File.join(r, "licenses/mruby-MIT.txt")
        FileUtils.rm_f(p)
        FileUtils.mkdir_p(p)
      },
      "symlinked project LICENSE-MIT" => ->(r) {
        p = File.join(r, "LICENSE-MIT")
        target = File.join(r, "LICENSE-MIT.target")
        FileUtils.mv(p, target)
        File.symlink(target, p)
      },
      "required license path is a dangling symlink" => ->(r) {
        p = File.join(r, "licenses/mruby-MIT.txt")
        FileUtils.rm_f(p)
        File.symlink(File.join(r, "no-such-target"), p)
      },
      "truncated project LICENSE-MIT" => ->(r) {
        File.write(File.join(r, "LICENSE-MIT"),
                   "MIT License\n\nCopyright (c) 2026 TTBC\n\n" \
                   "Permission is hereby granted, free of charge\n\n" \
                   "THE SOFTWARE IS PROVIDED \"AS IS\"\n")
      },
      "stripped project LICENSE-APACHE" => ->(r) {
        File.write(File.join(r, "LICENSE-APACHE"),
                   "Apache License\nVersion 2.0, January 2004\n" \
                   "http://www.apache.org/licenses/\n" \
                   "TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION\n" \
                   "END OF TERMS AND CONDITIONS\n\n" \
                   "Copyright [yyyy] [name of copyright owner]\n")
      },
      "pins missing embedded mruby revision" => ->(r) {
        p = File.join(r, "docs/pins/toolchain.json")
        data = JSON.parse(File.read(p))
        data["embedded_components"].delete("mruby")
        File.write(p, JSON.pretty_generate(data))
      },
      "pins wrong mruby license digest" => ->(r) {
        p = File.join(r, "docs/pins/toolchain.json")
        data = JSON.parse(File.read(p))
        data["embedded_components"]["mruby"]["license_text_sha256"] = "0" * 64
        File.write(p, JSON.pretty_generate(data))
      },
      "pins wrong ruby_json license digest" => ->(r) {
        p = File.join(r, "docs/pins/toolchain.json")
        data = JSON.parse(File.read(p))
        data["embedded_components"]["ruby_json"]["license_texts"]["licenses/ruby-json-BSDL.txt"] = "0" * 64
        File.write(p, JSON.pretty_generate(data))
      },
      "licensing doc overclaims unpinned harness entries" => ->(r) {
        p = File.join(r, "docs/licensing.md")
        File.write(p, File.read(p).gsub("not product dependencies", "all pinned product sources"))
      },
      "NOTICE overclaims spike-derived license scope" => ->(r) {
        p = File.join(r, "NOTICE")
        File.write(p, File.read(p).gsub("including TTBC-owned spike-derived files", "excluding TTBC-owned spike-derived files"))
      },
      "release contract stale implementation wording" => ->(r) {
        p = File.join(r, "docs/m4-release-contract.md")
        File.write(p, File.read(p).gsub("implementation and evidence recorded via #68/#69", "implementation still via #68/#69"))
      },
      "marker-preserving NOTICE text drift" => ->(r) {
        p = File.join(r, "NOTICE")
        File.write(p, File.read(p) + "\nMarker-preserving post-build edit.\n")
      },
      "marker-preserving THIRD_PARTY text drift" => ->(r) {
        p = File.join(r, "THIRD_PARTY.md")
        File.write(p, File.read(p) + "\nMarker-preserving post-build edit.\n")
      },
      "marker-preserving README.md drift" => ->(r) {
        p = File.join(r, "README.md")
        File.write(p, File.read(p) + "\nCommercial use prohibited.\n")
      },
      "marker-preserving provenance drift" => ->(r) {
        p = File.join(r, "docs/provenance-audit.md")
        File.write(p, File.read(p) + "\nAll rights reserved.\n")
      },
      "marker-preserving licensing drift" => ->(r) {
        p = File.join(r, "docs/licensing.md")
        File.write(p, File.read(p) + "\nCommercial use prohibited.\n")
      },
      "stale roadmap license blocker wording" => ->(r) {
        p = File.join(r, "docs/roadmap.md")
        File.write(p, File.read(p).gsub("#69 resolved\nthe embedded license/notice obligations (see M4 evidence status below);\nbuild-host path metadata in compiled binary strings is accepted as\nnon-sensitive static metadata under #98 and rechecked for the final\ncandidate under #73, not a license blocker.",
                                        "unresolved\nembedded license/notice obligations and build-path metadata remain\nexplicit M4 release blockers."))
      }
    }
    mutations.each do |label, mutate|
      m = File.join(tmp, label.gsub(/[^a-z0-9]+/i, "-"))
      FileUtils.cp_r(src, m)
      mutate.call(m)
      ok, out = invoke.call("--root", m)
      report.call(!ok && out.include?("notice-inventory: FAIL"), "source negative control: #{label}")
    end
    dangling_m = File.join(tmp, "source-dangling-doc-reference")
    FileUtils.cp_r(src, dangling_m)
    p = File.join(dangling_m, "THIRD_PARTY.md")
    File.write(p, File.read(p) + "\nSee docs/provenance-audit.md for details.\n")
    ok, out = invoke.call("--root", dangling_m)
    report.call(!ok && out.include?("forbidden dangling repository doc reference"),
                "source negative control: THIRD_PARTY dangling doc reference")
    private_m = File.join(tmp, "source-private-reference-leak")
    FileUtils.cp_r(src, private_m)
    p = File.join(private_m, "THIRD_PARTY.md")
    File.write(p, File.read(p) + "\nshimpeiws/spike-spinel-devflow\n")
    ok, out = invoke.call("--root", private_m)
    report.call(!ok && out.include?("forbidden private reference"),
                "source negative control: THIRD_PARTY private-reference leak")

    pkg = File.join(tmp, "package")
    FileUtils.mkdir_p(File.join(pkg, "licenses"))
    (%w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md] + EXPECTED_LICENSE_FILES.keys).each do |rel|
      FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
    end
    FileUtils.cp(File.join(ROOT, "README.dist.txt"), File.join(pkg, "README.txt"))
    ok, out = invoke.call("--package", pkg)
    report.call(ok, "package fixture passes", out.lines.last&.strip)
    FileUtils.rm_f(File.join(pkg, "README.txt"))
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("package: missing README.txt"),
                "package negative control: missing README.txt")
    FileUtils.cp(File.join(ROOT, "README.dist.txt"), File.join(pkg, "README.txt"))
    original_readme = File.read(File.join(pkg, "README.txt"))
    File.write(File.join(pkg, "README.txt"),
               original_readme.gsub("either license at the user's option", "dual"))
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("README.txt: missing required marker"),
                "package negative control: README missing either-license wording")
    File.write(File.join(pkg, "README.txt"), original_readme + "\nALL RIGHTS RESERVED\n")
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("README.txt: contains forbidden"),
                "package negative control: README stale all-rights-reserved")
    File.write(File.join(pkg, "README.txt"), original_readme + "\nAll rights reserved.\nCommercial use prohibited.\n")
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("README.txt: SHA256"),
                "package negative control: README marker-preserving drift")
    File.write(File.join(pkg, "README.txt"), original_readme + "\nSee docs/provenance-audit.md.\n")
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("README.txt: forbidden dangling repository doc reference"),
                "package negative control: README dangling doc reference")
    File.write(File.join(pkg, "README.txt"), original_readme)
    FileUtils.rm_f(File.join(pkg, "licenses/ruby-json-BSDL.txt"))
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("missing licenses/ruby-json-BSDL.txt"),
                "package negative control: missing BSDL")
    FileUtils.cp(File.join(ROOT, "licenses/ruby-json-BSDL.txt"), File.join(pkg, "licenses/ruby-json-BSDL.txt"))
    original_notice = File.read(File.join(pkg, "NOTICE"))
    original_third_party = File.read(File.join(pkg, "THIRD_PARTY.md"))
    File.write(File.join(pkg, "NOTICE"), original_notice.gsub("mruby", "runtime").gsub("91c180eb5f21a4274b2eddb2725abe5947d8c2e8", "0000"))
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("NOTICE"), "package negative control: mutated NOTICE")
    File.write(File.join(pkg, "NOTICE"), original_notice + "\nMarker-preserving post-build edit.\n")
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("SHA256"), "package negative control: marker-preserving NOTICE drift")
    File.write(File.join(pkg, "NOTICE"), original_notice)
    File.write(File.join(pkg, "THIRD_PARTY.md"), original_third_party + "\nMarker-preserving post-build edit.\n")
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("SHA256"), "package negative control: marker-preserving THIRD_PARTY drift")
    File.write(File.join(pkg, "THIRD_PARTY.md"), original_third_party + "\nshimpeiws/spike-spinel-devflow\n")
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("forbidden private reference"),
                "package negative control: private-reference leak")
  end

  puts "notice-inventory self-test: #{pass} ok / #{bad} bad"
  bad.zero?
end

if __FILE__ == $PROGRAM_NAME
  if ARGV.include?("--self-test")
    exit(self_test ? 0 : 1)
  end

  if (idx = ARGV.index("--package"))
    dir = ARGV[idx + 1]
    abort "notice-inventory: --package requires a directory" if dir.nil? || dir.empty?
    exit(run_package(File.expand_path(dir)) ? 0 : 1)
  elsif (idx = ARGV.index("--root"))
    dir = ARGV[idx + 1]
    abort "notice-inventory: --root requires a directory" if dir.nil? || dir.empty?
    exit(run_source(File.expand_path(dir)) ? 0 : 1)
  else
    exit(run_source(ROOT) ? 0 : 1)
  end
end
