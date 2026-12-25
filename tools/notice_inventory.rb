#!/usr/bin/env ruby
# frozen_string_literal: true

# License and notice inventory gate (M4-C, issue #69).
#
#   ruby tools/notice_inventory.rb [--root DIR]
#   ruby tools/notice_inventory.rb --package EXTRACTED_PACKAGE_DIR
#   ruby tools/notice_inventory.rb --self-test
#
# Source mode verifies the repository's approved MIT OR Apache-2.0
# (Copyright (c) 2026 TTBC) license files, the exact upstream third-party
# license texts under licenses/ (SHA256 pinned to the audited upstream
# revisions), the separation/non-endorsement wording in NOTICE, the
# per-file provenance audit and README/CONTRIBUTING/living-doc wording.
#
# Package mode verifies an extracted product archive contains every
# mandatory legal/notice/provenance file with the same content/hash
# obligations. It never mutates files and fails closed on any missing,
# mutated or contradictory notice.

require "digest"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)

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
  "2-clause BSDL"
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
  "experiments/toolchain/stored_block_ensure.rb",
  "shimpeiws/spike-spinel-devflow"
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
  "22e9582018369e9156ac36a2ccf599dede7916c3"
] + %w[
  bigdecimal complex core date date_time exception ostruct rational set string time
  range regexp struct symbol
].map { |n| "json/add/#{n}.rb" }.freeze

README_MARKERS = [
  "MIT OR Apache-2.0",
  "either license at the user's option",
  "LICENSE-MIT",
  "LICENSE-APACHE",
  "NOTICE",
  "TTBC"
].freeze

CONTRIBUTING_MARKERS = [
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
  "resolved"
].freeze

EMBEDDED_INVENTORY_MARKERS = [
  "resolved by #69",
  "Copyright (c) 2026 TTBC",
  "licenses/mruby-MIT.txt",
  "licenses/ruby-json-COPYING.txt"
].freeze

ADR_MARKERS = [
  "MIT OR Apache-2.0",
  "Copyright (c) 2026 TTBC",
  "NOTICE",
  "licenses/spinel-MIT.txt",
  "licenses/mruby-MIT.txt",
  "licenses/ruby-json-COPYING.txt"
].freeze

FORBIDDEN_LIVING_TEXT = [
  "ALL RIGHTS RESERVED",
  "POLICY RECORDED — IMPLEMENTATION PENDING",
  "pending #69",
  "#69 work and still open"
].freeze

class Checker
  attr_reader :failures

  def initialize
    @failures = []
  end

  def fail!(msg)
    @failures << msg
  end

  def check_file(root, rel, markers: [])
    path = File.join(root, rel)
    unless File.file?(path)
      fail!("#{rel}: missing")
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
    return unless File.file?(path)
    text = File.read(path)
    (FORBIDDEN_LIVING_TEXT + extra).each do |marker|
      fail!("#{rel}: contains forbidden stale/contradictory text #{marker.inspect}") if text.include?(marker)
    end
  end

  def check_license_texts(root)
    dir = File.join(root, "licenses")
    unless File.directory?(dir)
      fail!("licenses/: directory missing")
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
      next unless File.file?(path)
      sha = Digest::SHA256.file(path).hexdigest
      fail!("#{rel}: SHA256 #{sha} != audited upstream #{spec[:sha]}") unless sha == spec[:sha]
      text = File.read(path)
      spec[:markers].each do |marker|
        fail!("#{rel}: missing upstream marker #{marker.inspect}") unless text.include?(marker)
      end
    end
  end

  def check_project_licenses(root)
    mit = check_file(root, "LICENSE-MIT", markers: [
      "MIT License", "Copyright (c) 2026 TTBC",
      "Permission is hereby granted, free of charge",
      'THE SOFTWARE IS PROVIDED "AS IS"'
    ])
    fail!("LICENSE-MIT: copyright holder must be TTBC") if mit && !mit.include?("Copyright (c) 2026 TTBC")
    apache = check_file(root, "LICENSE-APACHE", markers: [
      "Apache License", "Version 2.0, January 2004",
      "http://www.apache.org/licenses/",
      "TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION",
      "END OF TERMS AND CONDITIONS"
    ])
    fail!("LICENSE-APACHE: placeholder copyright must remain standard") if apache && !apache.include?("Copyright [yyyy] [name of copyright owner]")
  end

  def check_notice(root)
    check_file(root, "NOTICE", markers: NOTICE_MARKERS)
    check_forbidden(root, "NOTICE")
  end

  def check_source(root)
    check_project_licenses(root)
    check_license_texts(root)
    check_notice(root)
    check_file(root, "THIRD_PARTY.md", markers: THIRD_PARTY_MARKERS)
    check_file(root, "docs/provenance-audit.md", markers: PROVENANCE_MARKERS)
    check_file(root, "docs/licensing.md", markers: LICENSING_MARKERS)
    check_file(root, "docs/embedded-component-inventory.md", markers: EMBEDDED_INVENTORY_MARKERS)
    check_file(root, "docs/decisions/0007-project-license-and-redistribution.md", markers: ADR_MARKERS)
    check_file(root, "README.md", markers: README_MARKERS)
    check_file(root, "CONTRIBUTING.md", markers: CONTRIBUTING_MARKERS)
    %w[
      README.md CONTRIBUTING.md NOTICE docs/licensing.md
      docs/provenance-audit.md docs/embedded-component-inventory.md
      docs/decisions/0007-project-license-and-redistribution.md
    ].each { |rel| check_forbidden(root, rel) }
  end

  def check_package(dir)
    required = %w[
      LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md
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
    check_file(dir, "THIRD_PARTY.md", markers: [
      "Copied material", "matz/spinel", "mruby", "ruby/json",
      "22e9582018369e9156ac36a2ccf599dede7916c3",
      "91c180eb5f21a4274b2eddb2725abe5947d8c2e8",
      "1cdd2122d537d93b32d554dd013f607148291ba4"
    ])
    check_forbidden(dir, "THIRD_PARTY.md")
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
    puts "notice-inventory: PASS (source #{root})"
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
    puts "notice-inventory: PASS (package #{dir})"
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
      LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md README.md CONTRIBUTING.md
      docs/licensing.md docs/provenance-audit.md docs/embedded-component-inventory.md
      docs/decisions/0007-project-license-and-redistribution.md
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
      "unexpected license file" => ->(r) { File.write(File.join(r, "licenses/extra.txt"), "extra\n") }
    }
    mutations.each do |label, mutate|
      m = File.join(tmp, label.gsub(/[^a-z0-9]+/i, "-"))
      FileUtils.cp_r(src, m)
      mutate.call(m)
      ok, out = invoke.call("--root", m)
      report.call(!ok && out.include?("notice-inventory: FAIL"), "source negative control: #{label}")
    end

    pkg = File.join(tmp, "package")
    FileUtils.mkdir_p(File.join(pkg, "licenses"))
    (%w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md] + EXPECTED_LICENSE_FILES.keys).each do |rel|
      FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
    end
    ok, out = invoke.call("--package", pkg)
    report.call(ok, "package fixture passes", out.lines.last&.strip)
    FileUtils.rm_f(File.join(pkg, "licenses/ruby-json-BSDL.txt"))
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("missing licenses/ruby-json-BSDL.txt"),
                "package negative control: missing BSDL")
    FileUtils.cp(File.join(ROOT, "licenses/ruby-json-BSDL.txt"), File.join(pkg, "licenses/ruby-json-BSDL.txt"))
    File.write(File.join(pkg, "NOTICE"), File.read(File.join(pkg, "NOTICE")).gsub("mruby", "runtime").gsub("91c180eb5f21a4274b2eddb2725abe5947d8c2e8", "0000"))
    ok, out = invoke.call("--package", pkg)
    report.call(!ok && out.include?("NOTICE"), "package negative control: mutated NOTICE")
  end

  puts "notice-inventory self-test: #{pass} ok / #{bad} bad"
  bad.zero?
end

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
