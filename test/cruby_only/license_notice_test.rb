#!/usr/bin/env ruby
# frozen_string_literal: true

# M4-C (#69) license/notice inventory controls. Plain-Ruby assertions
# driving the real tools/notice_inventory.rb in source/package/self-test
# modes against the repository and fabricated packages — no Spinel
# toolchain required. Prints "license_notice_test: PASS" only when every
# control holds.

require "digest"
require "fileutils"
require "open3"
require "rbconfig"
require "tmpdir"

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
report("notice_inventory self-test passes", ok, out.lines.last&.strip)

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
       makefile.include?("LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md") &&
       makefile.include?("find lib examples licenses -type f"))

report("project license wording is MIT OR Apache-2.0 (TTBC, either at user's option)",
       mit.include?("Copyright (c) 2026 TTBC") &&
       apache.include?("Apache License") && apache.include?("Version 2.0") &&
       readme.include?("MIT OR Apache-2.0") &&
       readme.include?("either license at the user's option") &&
       notice.include?("MIT OR Apache-2.0") &&
       notice.include?("are NOT dual-licensed") &&
       notice.include?("not affiliated"))

Dir.mktmpdir("license-notice-test") do |tmp|
  pkg = File.join(tmp, "pkg")
  FileUtils.mkdir_p(File.join(pkg, "licenses"))
  (%w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md] +
   %w[licenses/spinel-MIT.txt licenses/mruby-MIT.txt
      licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
      licenses/ruby-json-LEGAL.txt]).each do |rel|
    FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
  end
  ok, out = run_tool("--package", pkg)
  report("package notice inventory passes for a complete archive", ok, out.lines.first&.strip)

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

  # Stale blocker wording / missing attribution is rejected.
  File.write(File.join(pkg, "NOTICE"),
             File.read(File.join(pkg, "NOTICE")).gsub("mruby", "runtime") + "\nALL RIGHTS RESERVED\n")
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
