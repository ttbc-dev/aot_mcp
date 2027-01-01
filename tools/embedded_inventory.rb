#!/usr/bin/env ruby
# frozen_string_literal: true

# Embedded-component inventory audit for the packaged native candidate
# (M3-E, issue #64). Reads the exact pinned Spinel source/prefix and the
# extracted candidate binary, records what is actually linked/embedded,
# separates build-only/harness dependencies from distributed material,
# and records license/copyright/source-reference/notice status. Unresolved
# provenance or notice obligations are emitted as explicit release
# blockers; this tool never adopts a project license and never upgrades
# an unverified notice claim to PASS.
#
#   ruby tools/embedded_inventory.rb --binary PATH --spinel-src DIR \
#     --spinel-prefix DIR --pins docs/pins/toolchain.json \
#     --repo-root DIR --source-root DIR --out FILE
#
# --source-root is the candidate source tree to compile/inventory (the
# gate passes the digest-verified extracted candidate tree). It is
# required and must differ from --repo-root so notice clearance cannot be
# derived from the checkout.

require "digest"
require "json"
require "open3"
require "tmpdir"

Encoding.default_external = Encoding::UTF_8

def fail!(msg)
  warn "embedded-inventory: FAIL - #{msg}"
  exit 1
end

def safe_candidate_notice_path?(source_root, source_real, rel)
  path = File.join(source_root, rel)
  parts = rel.split("/").reject(&:empty?)
  current = source_root
  parts.each_with_index do |part, idx|
    current = File.join(current, part)
    stat = File.lstat(current)
    return false if stat.symlink?
    if idx == parts.length - 1
      return false unless stat.file?
    else
      return false unless stat.directory?
    end
  end
  real = File.realpath(path)
  real.start_with?(source_real + "/")
rescue Errno::ENOENT
  false
end

opts = {}
argv = ARGV.dup
while !argv.empty?
  flag = argv.shift
  case flag
  when "--binary", "--spinel-src", "--spinel-prefix", "--pins", "--repo-root", "--source-root", "--out"
    value = argv.shift
    fail!("#{flag} requires a value") if value.nil? || value.empty?
    opts[flag] = value
  else
    fail!("unknown argument #{flag}")
  end
end
%w[--binary --spinel-src --spinel-prefix --pins --repo-root --source-root --out].each do |k|
  fail!("missing #{k}") unless opts.key?(k)
end

binary = File.expand_path(opts["--binary"])
src = File.expand_path(opts["--spinel-src"])
prefix = File.expand_path(opts["--spinel-prefix"])
pins_path = File.expand_path(opts["--pins"])
repo_root = File.expand_path(opts["--repo-root"])
source_root = File.expand_path(opts["--source-root"])
out_path = File.expand_path(opts["--out"])

fail!("--source-root must differ from --repo-root checkout") if source_root == repo_root

fail!("binary absent: #{binary}") unless File.file?(binary)
fail!("spinel source tree absent: #{src}") unless File.directory?(src)
fail!("candidate source root absent: #{source_root}") unless File.directory?(source_root)
fail!("repo root absent: #{repo_root}") unless File.directory?(repo_root)
source_real = File.realpath(source_root)
repo_real = File.realpath(repo_root)
same_source_root = source_real == repo_real ||
                   [File.stat(source_root).dev, File.stat(source_root).ino] ==
                     [File.stat(repo_root).dev, File.stat(repo_root).ino]
fail!("--source-root must differ from --repo-root checkout") if same_source_root
fail!("spinel prefix absent: #{prefix}") unless File.directory?(prefix)
pins = JSON.parse(File.read(pins_path))
pin_commit = pins.dig("spinel", "commit").to_s
pin_ref = pins.dig("spinel", "ref").to_s
fail!("pins spinel.commit missing") if pin_commit.empty?

def capture(*cmd, chdir: nil)
  opts = chdir ? { chdir: chdir } : {}
  out, err, status = Open3.capture3(*cmd, **opts)
  [out, err, status]
end

src_commit, _err, st = capture("git", "-C", src, "rev-parse", "HEAD")
fail!("cannot read spinel source commit") unless st.success?
src_commit = src_commit.strip
unless src_commit == pin_commit
  fail!("spinel source commit #{src_commit} != pin #{pin_commit}")
end

spinel_bin = File.join(prefix, "bin", "spinel")
fail!("pinned compiler absent: #{spinel_bin}") unless File.executable?(spinel_bin)
version_out, _e, st = capture(spinel_bin, "--version")
fail!("compiler --version failed") unless st.success?
version_line = version_out.lines.first.to_s.strip
unless version_line.include?(pin_commit[0, 8])
  fail!("compiler version output does not carry pin #{pin_commit[0, 8]}: #{version_line}")
end

sha = ->(path) { Digest::SHA256.file(path).hexdigest }
require "tmpdir"
sanitize = lambda do |text|
  s = text.dup
  [source_root, repo_root].uniq.sort_by { |p| -p.length }.each { |p| s.gsub!(p, "<repo>") }
  s.gsub!(src, "<spinel-src>")
  s.gsub!(prefix, "<spinel-prefix>")
  s.gsub!(Dir.tmpdir, "<tmp>")
  s.gsub!(ENV["HOME"].to_s, "~") unless ENV["HOME"].to_s.empty?
  s
end
rel_under = lambda do |path, root|
  p = File.expand_path(path)
  r = File.expand_path(root)
  p == r ? "." : (p.start_with?(r + "/") ? p[(r.length + 1)..] : nil)
end

# Repository-side notice resolution (M4-C, issue #69): the pinned Spinel
# tree lacks mruby.h's notice text and packages/json has no package-local
# license, so this repository ships exact upstream license texts under
# licenses/ plus NOTICE and per-file provenance. A component's notice
# obligation is cleared only when those repository materials actually
# exist and carry the required attribution; otherwise the blocker stays.
EXPECTED_NOTICE_LICENSE_SHA256 = {
  "LICENSE-MIT" => "dca28a81932125e1cba031e716e84385aa4b8184cb25b646140432def392f8df",
  "NOTICE" => "023de0665e4f4753ca4d2c9f7ffc44e1f559d6ffd0bcc01356aac446c8d947dd",
  "README.txt" => "e2ca5d4a3377fad871b94aaa1a3d20a2cc905e4441af3734c9c37049bc9201f6",
  "THIRD_PARTY.md" => "951905df5508d99707fbbf05fc471341144baf729ce597c3788dbd6630656433",
  "LICENSE-APACHE" => "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30",
  "licenses/spinel-MIT.txt" => "a5584a3689ec35004d1f33c8bc13d0495c36541bb42acae922532c3841b59f86",
  "licenses/mruby-MIT.txt" => "07dc3c033f3f0ee600f76ac52211a04cbb67e722f8da44767687e86151586170",
  "licenses/ruby-json-COPYING.txt" => "f5eb1b2956d5f7a67b2e5722a3749bc2fe86f9c580f2e3f5a08519cf073b5864",
  "licenses/ruby-json-BSDL.txt" => "36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0",
  "licenses/ruby-json-LEGAL.txt" => "e888ee7fedf28a18fa722ab3fb698c4fe722b92fcbfe3d21fb338446c8edfcc7"
}.freeze
# Candidate-side notice resolution (M4-C, issue #69): notice clearance is
# bound to the candidate source root (--source-root; the extracted package
# tree in the clean-runtime gate), never to the --repo-root checkout. A
# component's notice obligation is cleared only when materials in the
# candidate tree exist with exact digests and required attribution;
# otherwise the blocker stays.
candidate_file_text = lambda do |rel|
  safe_candidate_notice_path?(source_root, source_real, rel) ? File.read(File.join(source_root, rel)) : nil
end
has_all = lambda do |text, markers|
  !text.nil? && markers.all? { |m| text.include?(m) }
end
exact_license_text = lambda do |rel, text|
  !text.nil? && Digest::SHA256.hexdigest(text) == EXPECTED_NOTICE_LICENSE_SHA256[rel]
end
notice_text = candidate_file_text.call("NOTICE")
readme_text = candidate_file_text.call("README.txt")
provenance_text = candidate_file_text.call("THIRD_PARTY.md")
third_party_text = candidate_file_text.call("THIRD_PARTY.md")
mit_text = candidate_file_text.call("LICENSE-MIT")
apache_text = candidate_file_text.call("LICENSE-APACHE")
mruby_license_repo = candidate_file_text.call("licenses/mruby-MIT.txt")
spinel_license_repo = candidate_file_text.call("licenses/spinel-MIT.txt")
json_copying_repo = candidate_file_text.call("licenses/ruby-json-COPYING.txt")
json_bsdl_repo = candidate_file_text.call("licenses/ruby-json-BSDL.txt")
json_legal_repo = candidate_file_text.call("licenses/ruby-json-LEGAL.txt")
project_notice_resolved =
  exact_license_text.call("LICENSE-MIT", mit_text) &&
  exact_license_text.call("LICENSE-APACHE", apache_text) &&
  exact_license_text.call("NOTICE", notice_text) &&
  exact_license_text.call("README.txt", readme_text) &&
  has_all.call(mit_text, ["MIT License", "Copyright (c) 2026 TTBC"]) &&
  has_all.call(apache_text, ["Apache License", "Version 2.0, January 2004"]) &&
  has_all.call(notice_text, ["MIT OR Apache-2.0", "Copyright (c) 2026 TTBC", "are NOT dual-licensed"]) &&
  !notice_text.to_s.include?("ALL RIGHTS RESERVED") &&
  has_all.call(readme_text, ["MIT OR Apache-2.0", "either license at the user's option"])
mruby_files = %w[
  lib/regexp/re_compile.c lib/regexp/re_exec.c lib/regexp/re_utf8.c
  lib/regexp/unicase.c lib/regexp/re_internal.h lib/regexp/re_ctype.h
  lib/regexp/re_cased.h lib/regexp/re_script.h lib/regexp/re_prop.h
  lib/regexp/unicase.h lib/sp_bigint.c lib/sp_bigint.h
  lib/mruby_bigint.inc lib/mruby_shim.h lib/mruby_dtoa.inc
  lib/sp_dtoa.c lib/sp_str_cold.c
]
mruby_file_regular = lambda do |f|
  path = File.join(src, f)
  File.file?(path) && !File.symlink?(path)
end
mruby_files_any = mruby_files.any? { |f| mruby_file_regular.call(f) }
mruby_files_complete = mruby_files.all? { |f| mruby_file_regular.call(f) }
mruby_notice_resolved =
  mruby_files_complete &&
  exact_license_text.call("licenses/mruby-MIT.txt", mruby_license_repo) &&
  exact_license_text.call("NOTICE", notice_text) &&
  exact_license_text.call("THIRD_PARTY.md", provenance_text) &&
  has_all.call(mruby_license_repo, ["Copyright (c) 2010- mruby developers", "Permission is hereby granted, free of charge"]) &&
  has_all.call(notice_text, ["mruby", "91c180eb5f21a4274b2eddb2725abe5947d8c2e8", "licenses/mruby-MIT.txt"]) &&
  has_all.call(provenance_text, ["lib/sp_bigint.c", "lib/sp_dtoa.c", "91c180eb5f21a4274b2eddb2725abe5947d8c2e8"])
dtoa_notice_resolved =
  mruby_notice_resolved &&
  has_all.call(notice_text, ["sp_dtoa.c", "mruby_dtoa.inc", "fp_uscale"]) &&
  has_all.call(provenance_text, ["lib/sp_dtoa.c", "lib/mruby_dtoa.inc"])
json_notice_resolved =
  exact_license_text.call("NOTICE", notice_text) &&
  exact_license_text.call("THIRD_PARTY.md", third_party_text) &&
  exact_license_text.call("licenses/ruby-json-COPYING.txt", json_copying_repo) &&
  exact_license_text.call("licenses/ruby-json-BSDL.txt", json_bsdl_repo) &&
  exact_license_text.call("licenses/ruby-json-LEGAL.txt", json_legal_repo) &&
  has_all.call(json_copying_repo, ["Ruby is copyrighted free software", "2-clause BSDL"]) &&
  has_all.call(json_bsdl_repo, ["Copyright (C) 1993-2013 Yukihiro Matsumoto", "Redistribution and use in source and binary forms"]) &&
  has_all.call(json_legal_repo, ["LEGAL NOTICE INFORMATION"]) &&
  has_all.call(notice_text, ["ruby/json", "1cdd2122d537d93b32d554dd013f607148291ba4", "licenses/ruby-json-COPYING.txt", "Ruby License", "2-clause BSDL"]) &&
  has_all.call(provenance_text, ["packages/json/json.rb", "sp_json.c", "json/add/range.rb"]) &&
  has_all.call(third_party_text, ["ruby/json", "1cdd2122d537d93b32d554dd013f607148291ba4"])
spinel_notice_resolved =
  exact_license_text.call("NOTICE", notice_text) &&
  exact_license_text.call("licenses/spinel-MIT.txt", spinel_license_repo) &&
  has_all.call(spinel_license_repo, ["Copyright (c) 2024- Yukihiro Matsumoto", "Permission is hereby granted"]) &&
  has_all.call(notice_text, ["22e9582018369e9156ac36a2ccf599dede7916c3", "licenses/spinel-MIT.txt"])

# 1. Build/link ingredients from the pinned compiler (no compile).
print_build_out, print_build_err, st = capture(
  spinel_bin, "examples/stdio_server.rb", "-I", "lib", "--print-build",
  chdir: source_root
)
fail!("spinel --print-build failed: #{print_build_err}") unless st.success?
print_build_lines = print_build_out.lines.map { |l| sanitize.call(l.chomp) }
linked_objects = []
linked_object_paths = []
runtime_archive_rel = nil
system_libs = []
defines = []
print_build_out.each_line do |line|
  line = line.chomp
  case line
  when /\Alink (.+)\z/
    p = Regexp.last_match(1)
    resolved = File.expand_path(p, source_root)
    rel = rel_under.call(resolved, src) || rel_under.call(resolved, prefix)
    fail!("linked package object outside pinned spinel source/prefix: #{sanitize.call(resolved)}") if rel.nil?
    label = rel.sub(%r{\Alib/spinel/}, "")
    linked_objects << sanitize.call(label)
    linked_object_paths << { label: label, path: resolved }
  when /\Aruntime (.+)\z/
    p = Regexp.last_match(1)
    resolved = File.expand_path(p, source_root)
    rel = rel_under.call(resolved, prefix) || rel_under.call(resolved, src) || sanitize.call(p)
    runtime_archive_rel = rel.sub(%r{\Alib/spinel/}, "")
  when /\Alib (.+)\z/
    system_libs << sanitize.call(Regexp.last_match(1))
  when /\Adefine (.+)\z/
    defines << sanitize.call(Regexp.last_match(1))
  end
end
allowed_linked = ["packages/json/sp_json.o", "packages/json/sp_json_mt.o"]
unknown_linked = linked_objects - allowed_linked
fail!("unexpected linked package object(s) requiring review: #{unknown_linked.join(', ')}") unless unknown_linked.empty?
unless linked_objects.length == 1 && allowed_linked.include?(linked_objects[0])
  fail!("expected exactly one linked JSON package object (#{allowed_linked.join(' or ')}), got #{linked_objects.inspect}")
end
json_linked_label = linked_objects[0]
json_linked_variant = json_linked_label == "packages/json/sp_json_mt.o" ? "mt" : "non-mt"
json_linked_object = linked_object_paths.find { |o| o[:label] == json_linked_label }
fail!("linked package object #{json_linked_label} not resolved") unless json_linked_object
fail!("linked package object absent: #{sanitize.call(json_linked_object[:path])}") unless File.file?(json_linked_object[:path])
fail!("runtime archive not resolved from --print-build") unless runtime_archive_rel
allowed_runtime_archives = ["lib/libspinel_rt.a", "lib/libspinel_rt_mt.a"]
unless allowed_runtime_archives.include?(runtime_archive_rel)
  fail!("unexpected runtime archive requiring review: #{sanitize.call(runtime_archive_rel)} (allowed: #{allowed_runtime_archives.join(', ')})")
end
runtime_archive_variant = runtime_archive_rel == "lib/libspinel_rt_mt.a" ? "mt" : "non-mt"
unless runtime_archive_variant == json_linked_variant
  fail!("runtime archive and linked JSON object variants mismatch: #{runtime_archive_rel} (#{runtime_archive_variant}) vs #{json_linked_label} (#{json_linked_variant})")
end
if runtime_archive_variant == "mt"
  fail!("MT variant requires -DSP_THREADS define; got defines #{defines.inspect}") unless defines.include?("-DSP_THREADS")
  fail!("MT variant requires -lpthread system lib; got system libs #{system_libs.inspect}") unless system_libs.include?("-lpthread")
else
  fail!("non-MT variant must not include -DSP_THREADS define; got defines #{defines.inspect}") if defines.include?("-DSP_THREADS")
  fail!("non-MT variant must not include -lpthread system lib; got system libs #{system_libs.inspect}") if system_libs.include?("-lpthread")
end
fail!("missing required -lm system lib; got system libs #{system_libs.inspect}") unless system_libs.include?("-lm")
fail!("missing required -DSP_INT_OVERFLOW_MODE_RAISE define; got defines #{defines.inspect}") unless defines.include?("-DSP_INT_OVERFLOW_MODE_RAISE")
json_source_files = ["packages/json/sp_json.c", "packages/json/sp_json.h", "packages/json/json.rb"]
json_source_files.each do |rel|
  fail!("linked JSON package source absent: #{rel}") unless File.file?(File.join(src, rel))
end

runtime_archive_path = [
  File.join(prefix, "lib", "spinel", runtime_archive_rel),
  File.join(prefix, runtime_archive_rel),
  File.join(src, runtime_archive_rel)
].find { |p| File.file?(p) }
fail!("runtime archive absent: #{sanitize.call(runtime_archive_rel)}") unless runtime_archive_path
runtime_archive_basename = File.basename(runtime_archive_rel)
json_linked_basename = File.basename(json_linked_label)
runtime_members_out, _e, st = capture("ar", "t", runtime_archive_path)
fail!("ar t failed on runtime archive") unless st.success?
runtime_members = runtime_members_out.lines.map(&:strip).reject(&:empty?)

# 2. Generated C source inventory (which Ruby files are actually
#    compiled into this binary) — compile-to-C only, no cc step.
generated_sources = []
Dir.mktmpdir("embedded-inventory-c") do |tmp|
  c_path = File.join(tmp, "generated.c")
  _o, err, st = capture(
    spinel_bin, "examples/stdio_server.rb", "-I", "lib", "-c", "-o", c_path,
    chdir: source_root
  )
  fail!("spinel -c failed: #{err}") unless st.success? && File.file?(c_path)
  File.foreach(c_path) do |line|
    next unless line =~ /\A#line \d+ "([^"]+)"/
    raw_path = Regexp.last_match(1)
    next if raw_path == "<spinel-synthesized>"
    path = File.expand_path(raw_path, source_root)
    label =
      if (rel = rel_under.call(path, source_root))
        "repo:#{rel}"
      elsif (rel = rel_under.call(path, src))
        "spinel:#{rel.sub(%r{\Alib/spinel/}, '')}"
      elsif (rel = rel_under.call(path, prefix))
        "spinel:#{rel.sub(%r{\Alib/spinel/}, '')}"
      else
        fail!("generated C references unexpected source path outside repo/spinel: #{sanitize.call(path)}")
      end
    generated_sources << label
  end
end
generated_sources.uniq!
generated_sources.sort!
%w[spinel:builtins/enumerable.rb spinel:packages/json/json.rb repo:examples/stdio_server.rb].each do |required|
  fail!("generated C missing expected source #{required}") unless generated_sources.include?(required)
end

# 3. Binary symbol checks — embedded runtime/json present, compiler-only
#    build dependencies absent. Fail closed: nm/nm -D invocation errors are
#    never treated as "stripped". A candidate counts as stripped only when
#    a stripped signal is observed (`file` says stripped, nm reports no
#    symbols, or nm -D reports no dynamic symbol table) AND no required
#    embedded symbol is present; then the exact build/link ingredients,
#    runtime archive member list, generated-C source list and embedded
#    string markers carry the embedded-content evidence, dynamic symbols
#    must still be available for the build-only dependency absence check,
#    and an unrecognized/partial symbol table is a FAIL.
parse_nm_symbols = lambda do |out|
  out.lines.filter_map do |line|
    next unless line.match?(/\A[0-9a-fA-F]+\s+[A-Za-z]\s/)
    parts = line.strip.split(/\s+/)
    next if parts.empty?
    parts.last
  end
end
file_out, file_err, file_st = begin
  capture("file", "-b", binary)
rescue Errno::ENOENT
  fail!("file(1) unavailable; cannot classify candidate binary as stripped or unstripped")
end
file_desc = file_out.downcase
file_indicates_stripped = file_st.success? && file_desc.include?("stripped") &&
                          !file_desc.include?("not stripped")
nm_out, nm_err, nm_st = begin
  capture("nm", binary)
rescue Errno::ENOENT
  fail!("nm(1) unavailable; cannot inspect candidate symbols")
end
symbol_names = nm_st.success? ? parse_nm_symbols.call(nm_out) : []
dyn_out, dyn_err, dyn_st = begin
  capture("nm", "-D", binary)
rescue Errno::ENOENT
  fail!("nm -D unavailable; cannot inspect candidate dynamic symbols")
end
dyn_names = dyn_st.success? ? parse_nm_symbols.call(dyn_out) : []
all_symbol_names = (symbol_names + dyn_names).uniq
has_symbol = ->(name) { all_symbol_names.any? { |s| s == name || s == "_#{name}" } }
binary_bytes = File.binread(binary)
embedded_markers = {
  "json_package" => binary_bytes.include?("is not a supported JSON value") ||
                    binary_bytes.include?("not allowed as object key in JSON"),
  "spinel_runtime" => binary_bytes.include?("SPINEL_GC_STRESS") ||
                      binary_bytes.include?("SPINEL_GC_VERIFY")
}
required_symbols = ["sp_json_val", "re_compile", "sp_bigint_new_str"]
present_symbols = required_symbols.select { |sym| has_symbol.call(sym) }
stripped = present_symbols.empty?
stripped_signals = []
embedded_symbols = {}
if stripped
  stripped_signals << "file reports stripped" if file_indicates_stripped
  stripped_signals << "nm reports no symbols" if nm_err.to_s.include?("no symbols")
  stripped_signals << "nm -D reports no dynamic symbol table" if dyn_err.to_s.include?("no dynamic symbol table")
  if stripped_signals.empty?
    fail!("symbol inspection failed: no embedded symbols parsed and no stripped signal " \
          "(nm status=#{nm_st.exitstatus.inspect}, nm -D status=#{dyn_st.exitstatus.inspect}, " \
          "file=#{file_st.success? ? file_out.strip : file_err.to_s.strip.lines.first.to_s.strip})")
  end
  fail!("stripped candidate binary exposes no dynamic symbol table; cannot verify build-only dependency absence") if dyn_names.empty?
  required_symbols.each { |sym| embedded_symbols[sym] = "not-inspected-stripped" }
  fail!("stripped candidate binary lacks JSON/runtime embedded string markers") unless
    embedded_markers["json_package"] && embedded_markers["spinel_runtime"]
else
  required_symbols.each do |sym|
    present = has_symbol.call(sym)
    fail!("partial symbol inspection: missing embedded symbol #{sym} on an unstripped candidate binary") unless present
    embedded_symbols[sym] = present
  end
end
forbidden_patterns = {
  "prism_compiler" => /(^|_)pm_(parser|parse|node)/,
  "rbs_compiler" => /(^|_)rbs_/,
  "openssl_system_lib" => /(^|_)(SSL_|EVP_|OPENSSL_)/,
  "ffi_system_lib" => /(^|_)ffi_/
}
forbidden_symbols = {}
forbidden_patterns.each do |label, re|
  hits = all_symbol_names.select { |s| s.match?(re) }.first(5)
  forbidden_symbols[label] = hits
  fail!("build-only dependency symbols found in target binary (#{label}): #{hits.join(', ')}") unless hits.empty?
end

# 4. Component inventory with license/notice status. File lists are the
#    exact files in the pinned Spinel tree; object members are the exact
#    archive members linked into the target binary.
spinel_license_path = File.join(src, "LICENSE")
fail!("spinel LICENSE absent") unless File.file?(spinel_license_path)
spinel_license_text = File.read(spinel_license_path)
spinel_copyright = spinel_license_text.lines.find { |l| l.start_with?("Copyright") }.to_s.strip

mruby_referenced = mruby_files.any? do |f|
  path = File.join(src, f)
  File.file?(path) && File.read(path).include?("See Copyright Notice in mruby.h")
end
mruby_notice_candidates = Dir.glob(File.join(src, "{LICENSE*,COPYING*,NOTICE*}")) +
                          Dir.glob(File.join(src, "{include,lib}/**/mruby.h"))
mruby_notice_present = mruby_notice_candidates.any? do |path|
  File.file?(path) && File.read(path).match?(/mruby developers|Copyright.*mruby/i)
end
mruby_notice_missing = mruby_files_any && !mruby_notice_present
mruby_header_note = mruby_referenced ? "; headers say 'See Copyright Notice in mruby.h'" : ""
mruby_bigint_header_note = mruby_referenced ? " (headers say 'See Copyright Notice in mruby.h')" : ""
mruby_license = if mruby_notice_resolved
  "mruby MIT (Copyright (c) 2010- mruby developers); repository notice resolution present"
elsif !mruby_files_any
  "UNRESOLVED — no pinned mruby-derived files found in Spinel tree"
elsif !mruby_files_complete
  "UNRESOLVED — pinned Spinel tree has incomplete mruby-derived file set"
elsif mruby_notice_present
  "UNRESOLVED — pinned tree notice only; candidate licenses/mruby-MIT.txt + NOTICE/provenance missing"
elsif mruby_notice_missing
  "UNRESOLVED — exact mruby notice not present in pinned tree and candidate materials missing"
else
  "UNRESOLVED — no mruby notice reference found in pinned tree or candidate notice materials"
end
mruby_notice_status = if mruby_notice_resolved
  "present — repository licenses/mruby-MIT.txt + NOTICE/provenance resolve the pinned tree gap"
elsif !mruby_files_any
  "UNRESOLVED — no pinned mruby-derived files found in Spinel tree"
elsif !mruby_files_complete
  "UNRESOLVED — pinned Spinel tree has incomplete mruby-derived file set"
elsif mruby_notice_present
  "UNRESOLVED — pinned tree notice only; candidate licenses/mruby-MIT.txt + NOTICE/provenance missing"
elsif mruby_notice_missing
  "UNRESOLVED — mruby copyright/license text absent from pinned tree and repository notice materials"
else
  "UNRESOLVED — no mruby notice reference found in pinned tree or candidate notice materials"
end
mruby_blocker = !mruby_notice_resolved
dtoa_license = if dtoa_notice_resolved
  "mruby MIT (Copyright (c) 2010- mruby developers) via mruby fp_uscale.c (Russ Cox); repository notice/provenance present"
elsif !mruby_files_complete
  "UNRESOLVED — pinned Spinel tree has incomplete mruby-derived file set"
elsif mruby_notice_missing
  "UNRESOLVED — no license/copyright notice in file; mruby notice absent"
elsif mruby_notice_present
  "UNRESOLVED — no license/copyright notice in file; mruby notice present in pinned tree only"
else
  "UNRESOLVED — no license/copyright notice in file; mruby notice/provenance absent"
end
dtoa_notice_status = if dtoa_notice_resolved
  "present — repository licenses/mruby-MIT.txt + NOTICE/provenance resolve the mruby-derived dtoa obligation"
elsif !mruby_files_complete
  "UNRESOLVED — incomplete pinned mruby-derived file set; per-file provenance/license review required before redistribution"
elsif mruby_notice_missing
  "UNRESOLVED — per-file provenance/license review required before redistribution"
elsif mruby_notice_present
  "UNRESOLVED — mruby notice present in pinned tree only; repository provenance still required"
else
  "UNRESOLVED — mruby notice/provenance absent from pinned tree and candidate materials"
end
dtoa_blocker = !dtoa_notice_resolved

json_package_dir = File.join(src, "packages", "json")
json_license_files = Dir.glob(File.join(json_package_dir, "{LICENSE*,COPYING*,BSDL,NOTICE*}")).sort
json_design = File.join(json_package_dir, "DESIGN.md")
json_references_ruby_json = File.file?(json_design) &&
                            File.read(json_design).include?("ruby/json")
json_blocker = json_license_files.empty? || json_references_ruby_json
json_license_names = json_license_files.map { |f| File.basename(f) }
json_license_note = if json_license_files.empty?
  "no LICENSE/COPYING in packages/json"
else
  "package license/notice file(s) present: #{json_license_names.join(', ')}"
end
json_reference_note = json_references_ruby_json ?
  "provenance references ruby/json" : "DESIGN.md does not reference ruby/json"
json_license = if json_notice_resolved
  "Ruby License or 2-clause BSDL (ruby/json v2.18.0); repository licenses/ruby-json-* + NOTICE/provenance resolve the pinned tree gap"
elsif json_blocker
  "UNRESOLVED — #{json_license_note}; #{json_reference_note}"
else
  "package-local license/notice present (#{json_license_names.join(', ')}); #{json_reference_note}"
end
json_notice_status = if json_notice_resolved
  "present — repository licenses/ruby-json-COPYING.txt/BSDL/LEGAL + NOTICE/provenance resolve the bundled package obligation"
elsif json_blocker
  "UNRESOLVED — establish per-file provenance/license and ruby/json notice obligations before redistribution"
else
  "package-local license/notice present; include its copyright and permission notice in distributed NOTICE"
end
json_blocker_final = !json_notice_resolved && json_blocker
json_source_reference = if json_references_ruby_json
  "matz/spinel @ #{pin_commit} packages/json; DESIGN.md references ruby/json 2.18.0 API and gem-derived parts"
else
  "matz/spinel @ #{pin_commit} packages/json"
end

components = [
  {
    "component" => "aot_mcp product library + reference consumer (repo lib/**, examples/**)",
    "role" => "embedded (compiled Ruby source -> generated C)",
    "source_reference" => "this repository (artifact_source_git_commit in package manifest)",
    "license" => project_notice_resolved ?
      "MIT OR Apache-2.0 (Copyright (c) 2026 TTBC); LICENSE-MIT/LICENSE-APACHE/NOTICE present" :
      "UNRESOLVED — project LICENSE/NOTICE files missing or incomplete (#69)",
    "notice_status" => project_notice_resolved ?
      "present — project license/notice files included in source and archives" :
      "UNRESOLVED — add LICENSE-MIT/LICENSE-APACHE/NOTICE and README license wording",
    "release_blocker" => !project_notice_resolved
  },
  {
    "component" => "Spinel runtime core (lib/sp_*.c objects)",
    "role" => "embedded (#{runtime_archive_basename})",
    "source_reference" => "matz/spinel @ #{pin_commit} (LICENSE)",
    "license" => "MIT (#{spinel_copyright})",
    "notice_status" => spinel_notice_resolved ?
      "present — licenses/spinel-MIT.txt + NOTICE attribution" :
      "UNRESOLVED — include Spinel copyright + MIT permission notice in distributed NOTICE",
    "release_blocker" => !spinel_notice_resolved
  },
  {
    "component" => "mruby-regexp engine + Unicode tables (lib/regexp/** excluding Spinel shim)",
    "role" => "embedded (#{runtime_archive_basename}: re_compile/re_exec/re_utf8/unicase)",
    "source_reference" => "matz/spinel @ #{pin_commit} lib/regexp (mruby-regexp#{mruby_header_note})",
    "license" => mruby_license,
    "notice_status" => mruby_notice_status,
    "release_blocker" => mruby_blocker
  },
  {
    "component" => "Spinel regexp adaptation shim (lib/regexp/re_spinel*, lib/regexp/shim/**)",
    "role" => "embedded (#{runtime_archive_basename}: re_spinel.o)",
    "source_reference" => "matz/spinel @ #{pin_commit} lib/regexp/re_spinel.c/re_spinel.h/re_spinel_utf8.inc/shim/** (original Spinel adaptation layer around mruby-regexp API)",
    "license" => "MIT (#{spinel_copyright})",
    "notice_status" => spinel_notice_resolved ?
      "present — covered by licenses/spinel-MIT.txt + NOTICE attribution" :
      "UNRESOLVED — Spinel notice missing from repository materials",
    "release_blocker" => !spinel_notice_resolved
  },
  {
    "component" => "mruby-bigint (lib/sp_bigint.c, lib/mruby_bigint.inc, lib/sp_bigint.h, lib/mruby_shim.h)",
    "role" => "embedded (#{runtime_archive_basename}: sp_bigint.o)",
    "source_reference" => "matz/spinel @ #{pin_commit}; mruby-bigint#{mruby_bigint_header_note}",
    "license" => mruby_license,
    "notice_status" => mruby_notice_status,
    "release_blocker" => mruby_blocker
  },
  {
    "component" => "mruby fp_uscale-derived float conversion (lib/sp_dtoa.c, lib/mruby_dtoa.inc)",
    "role" => "embedded (#{runtime_archive_basename}: sp_dtoa.o)",
    "source_reference" => "matz/spinel @ #{pin_commit}; header says from mruby's fp_uscale.c (Russ Cox)",
    "license" => dtoa_license,
    "notice_status" => dtoa_notice_status,
    "release_blocker" => dtoa_blocker
  },
  {
    "component" => "mruby packed Unicode table decoding (lib/sp_str_cold.c)",
    "role" => "embedded (#{runtime_archive_basename}: sp_str_cold.o)",
    "source_reference" => "matz/spinel @ #{pin_commit} lib/sp_str_cold.c (mruby packed Unicode tables)",
    "license" => mruby_license,
    "notice_status" => mruby_notice_status,
    "release_blocker" => mruby_blocker
  },
  {
    "component" => "Spinel bundled json package (packages/json/json.rb + #{json_linked_basename})",
    "role" => "embedded (generated C json.rb + linked #{json_linked_label})",
    "source_reference" => json_source_reference,
    "license" => json_license,
    "notice_status" => json_notice_status,
    "release_blocker" => json_blocker_final
  },
  {
    "component" => "Spinel builtins compiled into generated C (builtins/enumerable.rb)",
    "role" => "embedded (generated C)",
    "source_reference" => "matz/spinel @ #{pin_commit} builtins/enumerable.rb",
    "license" => "MIT (#{spinel_copyright})",
    "notice_status" => spinel_notice_resolved ?
      "covered by Spinel LICENSE notice (licenses/spinel-MIT.txt + NOTICE)" :
      "UNRESOLVED — Spinel notice missing from repository materials",
    "release_blocker" => !spinel_notice_resolved
  }
]

build_only = [
  { "component" => "Spinel compiler binary (prefix/bin/spinel)", "why" => "build tool; not embedded in target binary" },
  { "component" => "libprism (vendor/prism, prism 1.9.0)", "why" => "compiler parser dependency; no prism symbols in target binary" },
  { "component" => "RBS (vendor/rbs, rbs 4.0.1)", "why" => "compiler build/runtime tooling; no rbs symbols in target binary" },
  { "component" => "CRuby 4.0.10 build host", "why" => "Makefile shell-outs while building the compiler; not embedded" },
  { "component" => "OpenSSL 3 / libffi (Makefile probes; packages/openssl, packages/ffi)", "why" => "compiler/bundled package build-time probes; not linked into this candidate (no symbols, dependency allowlist passes)" },
  { "component" => "ruby-sdk 87cb94cc + json_schemer 2.5.0", "why" => "real-client observer/harness tooling; not distributed in the candidate artifact" },
  { "component" => "@modelcontextprotocol/inspector 2.13.0", "why" => "harness-only independent MCP client; never copied into or shipped with the product" },
  { "component" => "build tooling (cc, ar, tar, git, sha256sum/shasum, file, otool/ldd/readelf/nm)", "why" => "build/verification harness only" }
]

# 5. Candidate hygiene observation: absolute build-host source paths in
#    method/backtrace metadata strings (not a runtime file access; the
#    clean-runtime run proves the isolated binary works with no source
#    tree in cwd/env).
path_metadata = {
  "repo_root_occurrences" => binary_bytes.scan(Regexp.new(Regexp.escape(repo_root + "/"))).size,
  "spinel_prefix_occurrences" => binary_bytes.scan(Regexp.new(Regexp.escape(prefix + "/"))).size,
  "spinel_src_occurrences" => binary_bytes.scan(Regexp.new(Regexp.escape(src + "/"))).size,
  "home_occurrences" => ENV["HOME"].to_s.empty? ? 0 : binary_bytes.scan(Regexp.new(Regexp.escape(ENV["HOME"].to_s + "/"))).size,
  "note" => "absolute build-host paths appear in method/backtrace metadata strings; not runtime file accesses (isolated clean-env run needs no source tree), but normalize or document before public release"
}

release_blockers = components.select { |c| c["release_blocker"] }.map do |c|
  "#{c['component']}: #{c['notice_status']}"
end

inventory = {
  "schema" => "aot_mcp-embedded-inventory/1",
  "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
  "binary" => { "sha256" => sha.call(binary), "bytes" => File.size(binary) },
  "spinel" => {
    "ref" => pin_ref,
    "commit" => pin_commit,
    "source_tree_commit_verified" => src_commit == pin_commit,
    "compiler_version" => sanitize.call(version_line),
    "license" => {
      "path" => "LICENSE",
      "sha256" => sha.call(spinel_license_path),
      "copyright" => spinel_copyright
    }
  },
  "build_ingredients" => {
    "print_build" => print_build_lines,
    "linked_package_objects" => linked_objects,
    "linked_package_object_variant" => json_linked_variant,
    "runtime_archive" => runtime_archive_rel,
    "runtime_archive_variant" => runtime_archive_variant,
    "system_libs" => system_libs,
    "defines" => defines
  },
  "generated_c_sources" => generated_sources,
  "runtime_archive" => {
    "path" => sanitize.call(runtime_archive_path),
    "sha256" => sha.call(runtime_archive_path),
    "members" => runtime_members
  },
  "linked_package_objects" => [
    {
      "path" => json_linked_label,
      "resolved_path" => sanitize.call(json_linked_object[:path]),
      "sha256" => sha.call(json_linked_object[:path]),
      "variant" => json_linked_variant,
      "source_files" => json_source_files,
      "source_paths" => json_source_files.map do |rel|
        { "path" => rel, "resolved_path" => sanitize.call(File.join(src, rel)) }
      end
    }
  ],
  "embedded_components" => components,
  "build_only_components" => build_only,
  "binary_symbol_checks" => {
    "stripped" => stripped,
    "stripped_signals" => stripped ? stripped_signals : [],
    "nm_symbol_count" => symbol_names.size,
    "dynamic_symbol_count" => dyn_names.size,
    "embedded_present" => embedded_symbols,
    "embedded_string_markers" => embedded_markers,
    "build_only_absent" => forbidden_symbols,
    "note" => stripped ? "stripped binary: static symbols unavailable; embedded content bound by build/link ingredients, runtime archive members and generated-C source list; string markers confirm runtime/json presence" : "unstripped binary: embedded symbols verified directly"
  },
  "embedded_build_path_metadata" => path_metadata,
  "notice_resolution" => {
    "project_license_notice" => project_notice_resolved,
    "spinel_notice" => spinel_notice_resolved,
    "mruby_notice" => mruby_notice_resolved,
    "mruby_dtoa_provenance" => dtoa_notice_resolved,
    "bundled_json_notice" => json_notice_resolved,
    "notice_material_root" => "source-root",
    "candidate_notice_files" => %w[
      LICENSE-MIT LICENSE-APACHE NOTICE README.txt THIRD_PARTY.md
      licenses/spinel-MIT.txt licenses/mruby-MIT.txt
      licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
      licenses/ruby-json-LEGAL.txt
    ].to_h { |rel| p = File.join(source_root, rel); [rel, safe_candidate_notice_path?(source_root, source_real, rel) ? sha.call(p) : nil] }
  },
  "release_blockers" => release_blockers,
  "status" => release_blockers.empty? ? "PASS" : "BLOCKERS_RECORDED"
}

File.write(out_path, JSON.pretty_generate(inventory) + "\n")
puts "embedded-inventory: #{inventory['status']} (binary #{inventory['binary']['sha256'][0, 12]}…, #{runtime_members.size} runtime objects, #{generated_sources.size} generated-C sources, #{release_blockers.size} release blocker(s))"
release_blockers.each { |b| puts "  blocker: #{b}" }
exit(release_blockers.empty? ? 0 : 1)
