# frozen_string_literal: true

# Distribution packaging negative controls (M3-B, issue #61). Runs the
# REAL tools/package.sh / tools/dist_verify.sh machinery against
# fabricated compilers and fabricated artifacts — no Spinel toolchain
# required — so the failure modes the frozen contract demands are
# exercised on every platform's CRuby:
#
#   - toolchain absent: stale artifacts removed, honest NOT RUN (exit 0),
#     never a fake pass
#   - compiler failure: nonzero exit, no artifact left
#   - compiler exits 0 without output (missing or empty binary):
#     nonzero exit, stale archive removed
#   - wrong binary format/architecture: refused
#   - dirty git tree: refused (the manifest commit must identify the
#     packaged source), stale artifacts removed
#   - positive control: a format-correct fake binary packages cleanly
#     with a safe archive listing, executable permissions and a
#     well-formed build manifest
#   - dist-verify refuses an artifact whose name encodes the wrong
#     version/architecture; the manifest binding check refuses a
#     tampered binary SHA256
#
# package.sh requires a clean git tree, so every packaging case runs in
# a scratch copy of the WORKING tree (files as they are right now,
# committed into a throwaway git repo) — never in the real checkout.
# This is a CRuby-only observer: it drives shell tooling and fabricates
# executables with subprocesses (test/cruby_only/ contract). The real
# toolchain build/evidence path is exercised by the make dist* targets
# and recorded under docs/results/.
#
# Prints "dist_packaging: PASS" and exits 0 only when every control
# holds; any control failure exits nonzero with the case name.

require "fileutils"
require "json"
require "open3"
require "rubygems/package"
require "shellwords"
require "tmpdir"
require "zlib"

ROOT = File.expand_path("../..", __dir__)
BIN_SRC = "/bin/echo".freeze
FAILED = []

def copy_legal_files(pkg)
  %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md].each do |rel|
    FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
  end
  FileUtils.mkdir_p(File.join(pkg, "licenses"))
  Dir.glob(File.join(ROOT, "licenses/*.txt")).sort.each do |src|
    FileUtils.cp(src, File.join(pkg, "licenses", File.basename(src)))
  end
end

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_cmd(env, *cmd)
  out, err, status = Open3.capture3(env, *cmd)
  [out, err, status]
end

# Copy the CURRENT working tree into a scratch dir and commit it, so
# package.sh's clean-tree gate sees a well-defined, clean tree whose
# commit names the files actually packaged. Excludes the real checkout's
# .git, build/ and .tmp/ scratch.
def scratch_repo
  repo = File.join(Dir.mktmpdir, "repo")
  FileUtils.mkdir_p(repo)
  Open3.capture3("bash", "-c",
                 "tar -C \"#{ROOT.shellescape}\" --exclude .git --exclude build --exclude .tmp -cf - . " \
                 "| tar -C \"#{repo.shellescape}\" -xf -")[2].success? or return nil
  git = ->(*args) { Open3.capture3("git", "-C", repo, "-c", "user.email=t@e", "-c", "user.name=t", *args) }
  return nil unless git.call("init", "-q")[2].success? &&
                    git.call("add", "-A")[2].success? &&
                    git.call("commit", "-qm", "scratch")[2].success?
  repo
end

# The pinned short commit id the fake compiler reports in --version (the
# same identity witness package.sh checks against the pins file).
PIN_SHORT = begin
  out, _err, st = Open3.capture3("bash", "-c", "\"#{ROOT}/tools/spinel_pin.sh\" --commit")
  st.success? ? out.strip[0, 8] : "00000000"
end

def fake_compiler(dir, name, behavior, version_short = PIN_SHORT, version_template: nil)
  path = File.join(dir, name)
  version_line = version_template || "spinel unreleased (#{version_short}) [fake cc]"
  body =
    case behavior
    when :exit1 then "exit 1"
    when :no_output then "exit 0"
    when :empty_file then "touch \"$OUT\"\nexit 0"
    when :text_file then "echo 'not a binary' > \"$OUT\"\nchmod +x \"$OUT\"\nexit 0"
    when :real_binary then "cp #{FAKE_BIN.shellescape} \"$OUT\"\nexit 0"
    end
  File.write(path, <<~SH)
    #!/bin/sh
    if [ "$1" = "--version" ]; then
      printf '%s\\n' #{version_line.shellescape}
      exit 0
    fi
    OUT=""
    prev=""
    for arg in "$@"; do
      if [ "$prev" = "-o" ]; then OUT="$arg"; fi
      prev="$arg"
    done
    # Non-compile invocations have no -o: no-op. An empty cp destination
    # would copy into the cwd (BSD cp).
    [ -n "$OUT" ] || exit 0
    #{body}
  SH
  FileUtils.chmod(0o755, path)
  path
end

def dist_name(repo)
  out, _err, status = run_cmd({}, "#{repo}/tools/dist_name.sh")
  abort "dist_packaging: cannot resolve dist name" unless status.success?
  # Absolute: package.sh resolves names relative to its repo root, and
  # every File.exist? below must look inside the SCRATCH repo, not the
  # real checkout.
  File.expand_path(out.strip, repo)
end

def seed_stale_artifacts(repo, tarball)
  FileUtils.mkdir_p(File.dirname(tarball))
  File.write(tarball, "stale-bytes")
end

# Self-test hook (FIND-R4-02): simulate a missing required tool so the
# required-tools gate itself is exercised by the suite (the child
# process exits at the gate before running any control).
FORCE_MISSING = ENV.fetch("DIST_PACKAGING_FORCE_MISSING", "").split(",").map(&:strip)

have_file_tool = begin
  Open3.capture3("file", "--version")[2].success?
rescue Errno::ENOENT
  false
end
have_file_tool = false if FORCE_MISSING.include?("file")

# A format-correct fake binary for the positive/binding controls:
# compile a trivial C program with the host toolchain so the file type
# always matches the host gate (an /bin/echo fallback would be rejected
# on macOS arm64 — system binaries are universal arm64e slices). No cc
# on PATH: those controls are recorded NOT RUN.
def build_fake_binary
  cc = Open3.capture3("sh", "-c", "command -v cc")[0].strip
  return nil if cc.empty?
  bin = File.join(Dir.mktmpdir, "fakebin")
  _out, _err, status = Open3.capture3(cc, "-x", "c", "-o", bin, "-", stdin_data: "int main(void) { return 0; }")
  return nil unless status.success? && File.file?(bin)
  # The host gate must accept it before the controls rely on it.
  file_type = Open3.capture3("file", "-b", bin)[0]
  host = "#{RbConfig::CONFIG["host_os"]}"
  return nil unless file_type.include?("Mach-O") || file_type.include?("ELF")
  bin
end

FAKE_BIN = FORCE_MISSING.include?("cc") ? nil : build_fake_binary
have_fake_bin = !FAKE_BIN.nil? && have_file_tool

# Deterministic SHA256 over a package's Ruby source tree (lib/** +
# examples/**, sorted "sha256  path" lines) — mirrors package.sh /
# dist_verify.sh so controls can assert the binding (INV-16).
def source_tree_sha(dir)
  # Mirror `find lib examples -type f` exactly: dotfiles included,
  # symlinks excluded (File.lstat, not File.file?).
  files = Dir.chdir(dir) do
    (Dir.glob("lib/**/*", File::FNM_DOTMATCH) + Dir.glob("examples/**/*", File::FNM_DOTMATCH))
      .select { |f| (File.lstat(f).file? rescue false) }
      .sort
  end
  lines = files.map do |rel|
    sha = Open3.capture3("ruby", "-rdigest", "-e",
                         "puts Digest::SHA256.file(ARGV[0]).hexdigest",
                         File.join(dir, rel))[0].strip
    "#{sha}  #{rel}\n"
  end.join
  Open3.capture3("ruby", "-rdigest", "-e",
                 "print Digest::SHA256.hexdigest(STDIN.read)",
                 stdin_data: lines)[0]
end

def sha256_file(path)
  Open3.capture3("ruby", "-rdigest", "-e",
                 "puts Digest::SHA256.file(ARGV[0]).hexdigest", path)[0].strip
end

puts "== dist packaging negative controls (issue #61) =="

# INV-18: this suite is a required check in `make check`. Missing
# file(1) or cc must FAIL loudly — skipped controls reported as ok with
# an overall PASS would let the gate go green unexercised.
missing_tools = []
missing_tools << "file(1)" unless have_file_tool
missing_tools << "cc" if FAKE_BIN.nil?
unless missing_tools.empty?
  report("required tools for packaging controls present (file(1), cc)", false,
         "missing: #{missing_tools.join(", ")} — required mode must fail, never skip")
  puts "dist_packaging: FAIL"
  exit 1
end

# Self-test of the required-tools gate itself (FIND-R4-02): a child
# process with a forced-missing tool must exit nonzero, print the FAIL
# row, and never print the PASS sentinel.
%w[file cc].each do |tool|
  out, _err, st = Open3.capture3({ "DIST_PACKAGING_FORCE_MISSING" => tool, "RUBY" => RbConfig.ruby },
                                 RbConfig.ruby, __FILE__, chdir: ROOT)
  report("required-tools gate fails loudly when #{tool} is missing (self-test)",
         !st.success? && out.include?("required tools for packaging controls present") &&
         !out.include?("dist_packaging: PASS"))
end

repo = scratch_repo
abort "dist_packaging: scratch repo preparation failed" unless repo
tarball = dist_name(repo)

# 1. Toolchain absent: NOT RUN, stale artifacts removed, exit 0.
seed_stale_artifacts(repo, tarball)
out, err, status = run_cmd({ "SPINEL" => "/nonexistent/spinel" }, "#{repo}/tools/package.sh")
report("toolchain absent -> exit 0 NOT RUN, stale tarball removed",
       status.success? && err.include?("NOT RUN") && !File.exist?(tarball))

# 2. Compiler failure: nonzero, stale tarball removed.
seed_stale_artifacts(repo, tarball)
Dir.mktmpdir do |dir|
  fake = fake_compiler(dir, "spinel-fail", :exit1)
  _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
  report("compile failure -> nonzero with reason, stale tarball removed",
         !status.success? && err.include?("compile failed") && !File.exist?(tarball))
end

# 2b. Old/unpinned compiler (wrong --version identity): refused before
#     any compile, stale artifacts removed.
seed_stale_artifacts(repo, tarball)
Dir.mktmpdir do |dir|
  # :no_output — the identity refusal fires before any compile, so this
  # control needs no C compiler (FIND / shadow review).
  fake = fake_compiler(dir, "spinel-old", :no_output, "deadbeef")
  _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
  report("old/unpinned compiler identity -> nonzero with reason, stale tarball removed",
         !status.success? && err.include?("compiler identity does not match pin") && !File.exist?(tarball))
end

# 3. Compiler exits 0 without output: nonzero, stale tarball removed
#    (the stale artifact must never survive as "fresh").
seed_stale_artifacts(repo, tarball)
Dir.mktmpdir do |dir|
  fake = fake_compiler(dir, "spinel-noout", :no_output)
  _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
  report("compiler exit 0 without output -> nonzero with reason, stale tarball removed",
         !status.success? && err.include?("is missing") && !File.exist?(tarball))
end

if have_fake_bin
  # 3b. Compiler path containing spaces: the compile invocation must not
  #     word-split the resolved compiler path.
  Dir.mktmpdir do |dir|
    spaced_dir = File.join(dir, "dir with spaces")
    FileUtils.mkdir_p(spaced_dir)
    fake = fake_compiler(spaced_dir, "spinel path", :real_binary)
    _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
    report("compiler path with spaces -> packaging succeeds",
           status.success? && File.exist?(tarball), err.lines.first&.strip)
  end

  # 4. Compiler exits 0 with an empty output file: nonzero.
  Dir.mktmpdir do |dir|
    fake = fake_compiler(dir, "spinel-empty", :empty_file)
    _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
    report("empty output file -> nonzero with reason", !status.success? && err.include?("is empty"))
  end

  # 5. Wrong binary format: refused.
  Dir.mktmpdir do |dir|
    fake = fake_compiler(dir, "spinel-text", :text_file)
    _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
    report("wrong binary format -> nonzero with reason",
           !status.success? && err.include?("wrong binary format"))
  end

  # 6. Positive control: a format-correct fake binary packages cleanly.
  Dir.mktmpdir do |dir|
    fake = fake_compiler(dir, "spinel-real", :real_binary)
    out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
    packaged = status.success? && File.exist?(tarball)
    report("positive fake-binary packaging -> tarball built", packaged, err.lines.first&.strip)
    if packaged
      name = File.basename(tarball, ".tar.gz")
      listing, _e, ls = run_cmd({}, "tar", "-tzf", tarball)
      members = listing.lines.map(&:chomp)
      safe = ls.success? && members.all? { |m| m == name || m.start_with?("#{name}/") } &&
             members.none? { |m| m.include?("/..") || File.expand_path(m) == m }
      report("safe archive members (all under #{name}/, no traversal)", safe)
      staging = File.join(repo, "build/dist/#{name}")
      bin_mode = File.stat(File.join(staging, "bin/mcp-example-server")).mode & 0o777
      report("staged binary is 0755 executable", bin_mode == 0o755, format("%o", bin_mode))
      manifest = JSON.parse(File.read(File.join(staging, "manifest.json")))
      report("build manifest: schema/version/commit/pin/source-tree",
             manifest["schema"] == "ruby-mcp-dist-manifest/1" &&
             manifest.dig("artifact", "version") == "0.0.0" &&
             manifest.dig("artifact", "name") == name &&
             manifest.dig("source", "git_commit").to_s.match?(/\A[0-9a-f]{40}\z/) &&
             manifest.dig("source", "source_tree_sha256") == source_tree_sha(staging) &&
             manifest.dig("toolchain", "pin_commit").to_s.match?(/\A[0-9a-f]{40}\z/) &&
             manifest["binary_sha256"].is_a?(String) && manifest["binary_sha256"].length == 64)
      legal_ok = %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md
                     licenses/spinel-MIT.txt licenses/mruby-MIT.txt
                     licenses/ruby-json-COPYING.txt licenses/ruby-json-BSDL.txt
                     licenses/ruby-json-LEGAL.txt].all? do |rel|
        File.exist?(File.join(staging, rel))
      end
      notice_text = File.read(File.join(staging, "NOTICE"))
      third_party_text = File.read(File.join(staging, "THIRD_PARTY.md"))
      sanitized_provenance = third_party_text.include?("repository-only provenance") &&
                             !third_party_text.match?(/shimpeiws\/|spike-spinel-devflow|spike-eval-free-mcp|ttbc-dev\/dan/)
      report("attribution material staged",
             File.exist?(File.join(staging, "README.txt")) && legal_ok &&
             notice_text.include?("MIT OR Apache-2.0") &&
             notice_text.include?("Copyright (c) 2026 TTBC") &&
             notice_text.include?("mruby") && notice_text.include?("ruby/json") &&
             !notice_text.include?("ALL RIGHTS RESERVED") &&
             sanitized_provenance)
      # Stale-artifact invalidation across identities: a differently-named
      # stale product tarball must not survive a build.
      stale_old = File.join(repo, "build/dist/mcp-example-server-0.0.0-oldos-oldarch.tar.gz")
      File.write(stale_old, "stale")
      _o2, _e2, st2 = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
      report("stale differently-named artifact removed before build",
             !File.exist?(stale_old) && st2.success?, _e2.lines.first&.strip)

      # 7. Manifest binding check: accepts the true binding, refuses a
      #    tampered binary SHA256 (the gate #62 builds on).
      bin_sha, _e, s = run_cmd({}, "ruby", "-rdigest", "-e",
                               "puts Digest::SHA256.file(ARGV[0]).hexdigest",
                               File.join(staging, "bin/mcp-example-server"))
      abort "dist_packaging: cannot hash staged binary (#{_e})" unless s.success?
      bin_sha = bin_sha.strip
      manifest_path = File.join(staging, "manifest.json")
      build_commit = manifest.dig("source", "git_commit")
      tree_sha = source_tree_sha(staging)
      _out, _err, status = run_cmd({}, "ruby", "#{repo}/tools/dist_manifest_check.rb",
                                   "--package-manifest", manifest_path,
                                   "--artifact-name", name,
                                   "--binary-sha256", bin_sha,
                                   "--source-tree-sha256", tree_sha,
                                   "--os", manifest.dig("target", "os"),
                                   "--arch", manifest.dig("target", "arch"),
                                   "--pins", "#{repo}/docs/pins/toolchain.json",
                                   "--expected-commit", build_commit)
      report("manifest binding accepts the true artifact", status.success?)

      tampered = File.join(dir, "manifest.json")
      tampered_pkg = JSON.parse(File.read(manifest_path))
      tampered_pkg["binary_sha256"] = "0" * 64
      File.write(tampered, JSON.pretty_generate(tampered_pkg))
      _out, err, status = run_cmd({}, "ruby", "#{repo}/tools/dist_manifest_check.rb",
                                  "--package-manifest", tampered,
                                  "--artifact-name", name,
                                  "--binary-sha256", bin_sha,
                                  "--source-tree-sha256", tree_sha,
                                  "--os", tampered_pkg.dig("target", "os"),
                                  "--arch", tampered_pkg.dig("target", "arch"),
                                  "--pins", "#{repo}/docs/pins/toolchain.json")
      report("manifest binding refuses a tampered binary SHA256",
             !status.success? && err.include?("binary_sha256"))

      tampered_tree = File.join(dir, "manifest-tree.json")
      tree_pkg = JSON.parse(File.read(manifest_path))
      tree_pkg["source"]["source_tree_sha256"] = "0" * 64
      File.write(tampered_tree, JSON.pretty_generate(tree_pkg))
      _out, err, status = run_cmd({}, "ruby", "#{repo}/tools/dist_manifest_check.rb",
                                  "--package-manifest", tampered_tree,
                                  "--artifact-name", name,
                                  "--binary-sha256", bin_sha,
                                  "--source-tree-sha256", tree_sha,
                                  "--os", tree_pkg.dig("target", "os"),
                                  "--arch", tree_pkg.dig("target", "arch"),
                                  "--pins", "#{repo}/docs/pins/toolchain.json")
      report("manifest binding refuses a tampered source_tree_sha256",
             !status.success? && err.include?("source_tree_sha256"))

      other_commit = File.join(dir, "manifest-other-commit.json")
      other_pkg = JSON.parse(File.read(manifest_path))
      other_pkg["source"]["git_commit"] = "0" * 40
      File.write(other_commit, JSON.pretty_generate(other_pkg))
      _out, err, status = run_cmd({}, "ruby", "#{repo}/tools/dist_manifest_check.rb",
                                  "--package-manifest", other_commit,
                                  "--artifact-name", name,
                                  "--binary-sha256", bin_sha,
                                  "--source-tree-sha256", tree_sha,
                                  "--os", other_pkg.dig("target", "os"),
                                  "--arch", other_pkg.dig("target", "arch"),
                                  "--pins", "#{repo}/docs/pins/toolchain.json",
                                  "--expected-commit", build_commit)
      report("manifest binding refuses a different source commit",
             !status.success? && err.include?("expected commit"))

      # 7b. Manifest JSON escaping (INV-17): a compiler --version string
      #     containing quotes and backslashes must still yield parseable
      #     JSON with the exact recorded identity.
      tricky_version = %Q{spinel unreleased (#{PIN_SHORT}) [fake "cc" \\ 1.0]}
      tricky_fake = fake_compiler(dir, "spinel-tricky", :real_binary, PIN_SHORT,
                                  version_template: tricky_version)
      _o3, err3, st3 = run_cmd({ "SPINEL" => tricky_fake }, "#{repo}/tools/package.sh")
      tricky_manifest = begin
        JSON.parse(File.read(File.join(staging, "manifest.json")))
      rescue JSON::ParserError => e
        { "parse_error" => e.message }
      end
      report("manifest JSON escapes quotes/backslashes in compiler identity",
             st3.success? &&
             tricky_manifest.dig("toolchain", "version_output") == tricky_version,
             err3.lines.first&.strip || tricky_manifest["parse_error"])

      # 7c. A multi-line --version records exactly the first line (the
      #     documented head -1 identity), and JSON never carries a raw
      #     control character.
      first_line = "spinel unreleased (#{PIN_SHORT}) [fake cc]"
      multiline_fake = fake_compiler(dir, "spinel-multiline", :real_binary, PIN_SHORT,
                                     version_template: "#{first_line}\nsecond line")
      _o4, err4, st4 = run_cmd({ "SPINEL" => multiline_fake }, "#{repo}/tools/package.sh")
      multi_manifest = begin
        JSON.parse(File.read(File.join(staging, "manifest.json")))
      rescue JSON::ParserError => e
        { "parse_error" => e.message }
      end
      report("multi-line compiler --version records the first line only (valid JSON)",
             st4.success? &&
             multi_manifest.dig("toolchain", "version_output") == first_line,
             err4.lines.first&.strip || multi_manifest["parse_error"])
    end
  end
end

# 7d. Archive notice inventory (#69): a product archive missing a legal
#     file or carrying a mutated NOTICE is rejected by inspect.
if have_fake_bin
  Dir.mktmpdir do |dir|
    fake = fake_compiler(dir, "spinel-legal", :real_binary)
    _o, err, st = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
    unless st.success? && File.exist?(tarball)
      report("archive notice inventory positive build", false, err.lines.first&.strip)
    else
      name = File.basename(tarball, ".tar.gz")
      staging = File.join(repo, "build/dist/#{name}")
      # The unmodified package produced by package.sh must pass inspect and
      # notice inventory; otherwise the negative controls below can pass for
      # the wrong reason (e.g. a README private-marker false positive).
      pos_out, pos_err, pos_st = run_cmd({}, "#{repo}/tools/inspect_package.sh", tarball)
      pos_text = pos_out + pos_err
      report("unmodified package archive passes inspect and notice gate",
             pos_st.success? && pos_text.include?("notice-inventory: PASS") &&
               !pos_text.match?(/\bFAIL\b/),
             pos_text.lines.grep(/FAIL/).first&.strip)
      bad_tar = File.join(dir, File.basename(tarball))
      original_readme = File.read(File.join(staging, "README.txt"))
      File.write(File.join(staging, "README.txt"),
                 original_readme.gsub("either license at the user's option", "dual"))
      _oor, _eer, ttr = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _ior, ierrr, istr = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects README missing either-license wording",
             ttr.success? && !istr.success? && ierrr.include?("README.txt: missing required marker"),
             ierrr.lines.first&.strip)
      File.write(File.join(staging, "README.txt"), original_readme + "\nALL RIGHTS RESERVED\n")
      _oor2, _eer2, ttr2 = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _ior2, ierrr2, istr2 = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects README stale all-rights-reserved",
             ttr2.success? && !istr2.success? && ierrr2.include?("README.txt: contains forbidden"),
             ierrr2.lines.first&.strip)
      File.write(File.join(staging, "README.txt"), original_readme)
      # Mutated NOTICE: remove the mruby attribution from the staged file,
      # repack and expect the notice gate to reject it.
      original_notice = File.read(File.join(staging, "NOTICE"))
      File.write(File.join(staging, "NOTICE"), original_notice.gsub("mruby", "runtime"))
      _oo, _ee, tt = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _io, ierr, ist = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects archive with mutated NOTICE",
             tt.success? && !ist.success? && ierr.include?("NOTICE: missing required marker"),
             ierr.lines.first&.strip)
      File.write(File.join(staging, "NOTICE"), original_notice)
      # Marker-preserving NOTICE drift must also be rejected by the pinned
      # notice digest (post-build mutation cannot pass local manifest binding).
      File.write(File.join(staging, "NOTICE"), original_notice + "\nMarker-preserving post-build edit.\n")
      _oo3, _ee3, tt3 = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _io3, ierr3, ist3 = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects marker-preserving NOTICE drift",
             tt3.success? && !ist3.success? && ierr3.include?("NOTICE: SHA256"),
             ierr3.lines.first&.strip)
      File.write(File.join(staging, "NOTICE"), original_notice)
      original_third_party = File.read(File.join(staging, "THIRD_PARTY.md"))
      File.write(File.join(staging, "THIRD_PARTY.md"),
                 original_third_party + "\nMarker-preserving post-build edit.\n")
      _oo4, _ee4, tt4 = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _io4, ierr4, ist4 = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects marker-preserving THIRD_PARTY drift",
             tt4.success? && !ist4.success? && ierr4.include?("THIRD_PARTY.md: SHA256"),
             ierr4.lines.first&.strip)
      File.write(File.join(staging, "THIRD_PARTY.md"),
                 original_third_party + "\nshimpeiws/spike-spinel-devflow\n")
      _oo5, _ee5, tt5 = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _io5, ierr5, ist5 = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects private-reference leak in THIRD_PARTY",
             tt5.success? && !ist5.success? && ierr5.include?("THIRD_PARTY.md: forbidden private reference"),
             ierr5.lines.first&.strip)
      File.write(File.join(staging, "THIRD_PARTY.md"), original_third_party)
      # Missing LICENSE-MIT: remove, repack, expect whitelist rejection.
      FileUtils.rm_f(File.join(staging, "LICENSE-MIT"))
      _oo2, _ee2, tt2 = run_cmd({}, "tar", "-czf", bad_tar, "-C", File.dirname(staging), name)
      _io2, ierr2, ist2 = run_cmd({}, "#{repo}/tools/inspect_package.sh", bad_tar)
      report("inspect rejects archive missing LICENSE-MIT",
             tt2.success? && !ist2.success? && ierr2.include?("missing #{name}/LICENSE-MIT"),
             ierr2.lines.first&.strip)
    end
  end
end

# 8. Dirty tree: refused, stale artifacts removed (a tracked-file change
#    in the scratch repo makes the manifest commit unidentifiable).
Dir.mktmpdir do |dir|
  seed_stale_artifacts(repo, tarball)
  File.write(File.join(repo, "lib/ruby_mcp/version.rb"),
             File.read(File.join(repo, "lib/ruby_mcp/version.rb")) + "# dirty\n")
  # :no_output needs no compiled binary — the dirty-tree refusal fires
  # before any compile, so this control works without cc (FIND-004).
  fake = fake_compiler(dir, "spinel-dirty", :no_output)
  _out, err, status = run_cmd({ "SPINEL" => fake }, "#{repo}/tools/package.sh")
  report("dirty tree -> nonzero with reason, stale artifacts removed",
         !status.success? && err.include?("dirty git tree") && !File.exist?(tarball))
end

# 9. dist-verify refuses an artifact whose name encodes the wrong
#    version/architecture (before any check runs) and leaves no stale
#    PASS evidence in --out (FIND-002).
Dir.mktmpdir do |dir|
  wrong = File.join(dir, "mcp-example-server-9.9.9-wrongos-wrongarch.tar.gz")
  FileUtils.mkdir_p(File.join(dir, "pkg"))
  _o, _e, t = run_cmd({}, "tar", "-czf", wrong, "-C", dir, "pkg")
  abort "dist_packaging: cannot fabricate wrong-name tarball" unless t.success?
  out_dir = File.join(dir, "out")
  FileUtils.mkdir_p(out_dir)
  stale_manifest = File.join(out_dir, "manifest.json")
  File.write(stale_manifest, "{\"stale\": true}")
  _out, err, status = run_cmd({ "RUBY" => RbConfig.ruby }, "#{ROOT}/tools/dist_verify.sh", wrong, "--out", out_dir)
  report("dist-verify refuses wrong version/architecture artifact",
         !status.success? && err.include?("name mismatch"))
  report("dist-verify removes stale --out evidence before failing gates",
         !File.exist?(stale_manifest))
end

# 10. Unsafe archive members: a traversal entry and a symlink entry both
#     fail before extraction in inspect and dist-verify (FIND-001 and
#     shadow review member-type finding). The fabricated tarballs use
#     the EXACT expected artifact name so dist_verify passes its name
#     gate and actually exercises unsafe_members_gate.
Dir.mktmpdir do |dir|
  expected_base = File.basename(tarball)
  evil = File.join(dir, expected_base)
  Zlib::GzipWriter.open(evil) do |gz|
    Gem::Package::TarWriter.new(gz) do |tar|
      tar.add_file_simple("pkg/../../evil-outside", 0o644, 4) { |io| io.write("evil") }
    end
  end
  out, err, status = run_cmd({}, "#{ROOT}/tools/inspect_package.sh", evil)
  report("inspect refuses traversal archive member before extraction",
         !status.success? && err.include?("unsafe archive member"))
  out_dir = File.join(dir, "out")
  _out, err, status = run_cmd({ "RUBY" => RbConfig.ruby }, "#{ROOT}/tools/dist_verify.sh", evil, "--out", out_dir)
  report("dist-verify refuses traversal archive member via unsafe_members_gate",
         !status.success? && err.include?("unsafe archive member"))
  report("traversal member never extracted outside the extract dir",
         !File.exist?(File.join(dir, "evil-outside")) &&
         !File.exist?(File.join(dir, "out", "evil-outside")))

  # Symlink member: rejected before extraction by the member-type gate.
  link_dir = File.join(dir, "link")
  FileUtils.mkdir_p(link_dir)
  link_tar = File.join(link_dir, expected_base)
  Zlib::GzipWriter.open(link_tar) do |gz|
    Gem::Package::TarWriter.new(gz) do |tar|
      content = "#!/bin/sh\n"
      tar.add_file_simple("pkg/bin/mcp-example-server", 0o644, content.bytesize) { |io| io.write(content) }
      tar.add_symlink("pkg/bin/link", "/etc/passwd", 0o777)
    end
  end
  out, err, status = run_cmd({}, "#{ROOT}/tools/inspect_package.sh", link_tar)
  report("inspect refuses symlink archive member before extraction",
         !status.success? && err.include?("unsafe archive member type"))
  out_dir2 = File.join(link_dir, "out")
  _out, err, status = run_cmd({ "RUBY" => RbConfig.ruby }, "#{ROOT}/tools/dist_verify.sh", link_tar, "--out", out_dir2)
  report("dist-verify refuses symlink archive member via unsafe_members_gate",
         !status.success? && err.include?("unsafe archive member type"))
end

# Fabricate a minimal valid package with a host-ABI binary and a VALID
# build manifest (binary sha, source-tree sha, platform, pin, version
# output, source commit == HEAD) so inspect and the binding gate pass.
def fabricate_valid_package(dir, tarball_base, fake_bin_src)
  name = File.basename(tarball_base, ".tar.gz")
  pkg = File.join(dir, name)
  FileUtils.mkdir_p(File.join(pkg, "bin"))
  FileUtils.mkdir_p(File.join(pkg, "lib/ruby_mcp"))
  FileUtils.mkdir_p(File.join(pkg, "examples"))
  responses = Open3.capture3(RbConfig.ruby, "#{ROOT}/examples/stdio_server.rb",
                             stdin_data: File.binread("#{ROOT}/examples/stdio_server/session.jsonl"),
                             chdir: ROOT)[0]
  fake_bin = File.join(pkg, "bin/mcp-example-server")
  FileUtils.cp(fake_bin_src, fake_bin)
  FileUtils.chmod(0o755, fake_bin)
  File.write(File.join(pkg, "lib/ruby_mcp.rb"), "# stub\n")
  File.write(File.join(pkg, "lib/ruby_mcp/version.rb"), "module RubyMCP\n  VERSION = \"0.0.0\"\nend\n")
  File.write(File.join(pkg, "examples/session.jsonl"),
             File.read("#{ROOT}/examples/stdio_server/session.jsonl"))
  File.write(File.join(pkg, "README.txt"),
             "Original ruby-mcp code is licensed under MIT OR Apache-2.0\n" \
             "(either license at the user's option), Copyright (c) 2026 TTBC.\n" \
             "See LICENSE-MIT, LICENSE-APACHE, NOTICE, THIRD_PARTY.md, and licenses/.\n")
  copy_legal_files(pkg)
  # examples/stdio_server.rb: emit the valid transcript, then exit 1.
  File.write(File.join(pkg, "examples/stdio_server.rb"),
             "STDOUT.write(#{responses.inspect})\nSTDOUT.flush\nexit 1\n")
  pin_commit, _e1, st1 = Open3.capture3("bash", "-c", "\"#{ROOT}/tools/spinel_pin.sh\" --commit")
  pin_ref, _e2, st2 = Open3.capture3("bash", "-c", "\"#{ROOT}/tools/spinel_pin.sh\" --ref")
  head_commit = Open3.capture3("git", "-C", ROOT, "rev-parse", "HEAD")[0].strip
  abort "dist_packaging: cannot resolve pin/head for fabricated manifest" unless st1.success? && st2.success? && !head_commit.empty?
  os = Open3.capture3("uname", "-s")[0].strip.downcase
  arch = Open3.capture3("uname", "-m")[0].strip
  pins_json = JSON.parse(File.read(File.join(ROOT, "docs/pins/toolchain.json")))
  min_series = pins_json.dig("cruby", "supported_series")
                        .map { |s| s["latest_patch"] }
                        .min_by { |v| v.split(".").map(&:to_i) }
  manifest = {
    "schema" => "ruby-mcp-dist-manifest/1",
    "kind" => "build",
    "recorded_at" => "2026-12-22T00:00:00Z",
    "artifact" => {"name" => name, "version" => "0.0.0",
                   "version_source" => "lib/ruby_mcp/version.rb RubyMCP::VERSION"},
    "source" => {"git_commit" => head_commit, "tree_clean" => true,
                 "server_source" => "examples/stdio_server.rb",
                 "library_sources" => "lib/**/*.rb",
                 "source_tree_sha256" => source_tree_sha(pkg)},
    "toolchain" => {
      "pin_ref" => pin_ref.strip, "pin_commit" => pin_commit.strip,
      "resolved_bin" => "fake", "resolved_bin_sha256" => "0" * 64,
      "version_output" => "spinel unreleased (#{pin_commit.strip[0, 8]}) [fake cc]",
      "compile_command" => "fake"
    },
    "target" => {"os" => os, "arch" => arch, "file_type" => "fake"},
    "pins" => {
      "protocol_revision" => pins_json["protocol_revision"],
      "cruby_development" => pins_json.dig("cruby", "development", "version"),
      "cruby_minimum_series" => min_series,
      "spinel_commit" => pin_commit.strip
    },
    "binary_sha256" => sha256_file(fake_bin)
  }
  [pkg, manifest, name]
end

# 11. CRuby source-layout check: a packaged source entry that emits the
#     full transcript then exits 1 must FAIL cruby-source (FIND-006).
Dir.mktmpdir do |dir|
  pkg, manifest, name = fabricate_valid_package(dir, tarball, FAKE_BIN)
  File.write(File.join(pkg, "manifest.json"), JSON.pretty_generate(manifest))
  bad = File.join(dir, "#{name}.tar.gz")
  _o, _e, t = run_cmd({}, "tar", "-czf", bad, "-C", dir, name)
  abort "dist_packaging: cannot fabricate exit-1 package" unless t.success?
  out_dir = File.join(dir, "out")
  _out, err, status = run_cmd({ "RUBY" => RbConfig.ruby }, "#{ROOT}/tools/dist_verify.sh", bad, "--out", out_dir)
  cruby_log = File.read(File.join(out_dir, "cruby-source.log.err")) rescue ""
  report("binding gate passes for a valid manifest and cruby-source FAILs on server exit 1",
         !status.success? && cruby_log.include?("exited 1"))
end

# 12. An unbound/tampered binary must NEVER be inspected or executed:
#     a package whose manifest binary_sha256 is wrong fails
#     build-manifest and records inspect/clean-smoke/cruby-source as
#     SKIPPED (no probing, no execution).
Dir.mktmpdir do |dir|
  pkg, manifest, name = fabricate_valid_package(dir, tarball, FAKE_BIN)
  manifest["binary_sha256"] = "f" * 64
  File.write(File.join(pkg, "manifest.json"), JSON.pretty_generate(manifest))
  bad = File.join(dir, "#{name}.tar.gz")
  _o, _e, t = run_cmd({}, "tar", "-czf", bad, "-C", dir, name)
  abort "dist_packaging: cannot fabricate unbound package" unless t.success?
  out_dir = File.join(dir, "out")
  _out, _err, status = run_cmd({ "RUBY" => RbConfig.ruby }, "#{ROOT}/tools/dist_verify.sh", bad, "--out", out_dir)
  vmanifest = JSON.parse(File.read(File.join(out_dir, "manifest.json"))) rescue {}
  statuses = (vmanifest["checks"] || []).to_h { |c| [c["name"], c["status"]] }
  report("failed binding gate stops inspection/execution (inspect/clean-smoke/cruby-source SKIPPED, nothing probed or run)",
         !status.success? &&
         statuses["build-manifest"] == "FAIL" && statuses["inspect"] == "SKIPPED" &&
         statuses["clean-smoke"] == "SKIPPED" && statuses["cruby-source"] == "SKIPPED" &&
         !File.exist?(File.join(out_dir, "inspect.log")) &&
         !File.exist?(File.join(out_dir, "clean-smoke.log")) &&
         !File.exist?(File.join(out_dir, "cruby-source-run")))
  # INV-19: the verification manifest carries the frozen contract's
  # identity fields AND the values match docs/pins/toolchain.json / HEAD
  # (key existence alone would let empty or wrong values pass).
  pins_meta = vmanifest["pins"].is_a?(Hash) ? vmanifest["pins"] : {}
  pins_json = JSON.parse(File.read(File.join(ROOT, "docs/pins/toolchain.json")))
  expected_min = pins_json.dig("cruby", "supported_series")
                        .map { |s| s["latest_patch"] }
                        .min_by { |v| v.split(".").map(&:to_i) }
  head_commit = Open3.capture3("git", "-C", ROOT, "rev-parse", "HEAD")[0].strip
  report("verification manifest pins/build_command values match pins file and HEAD",
         pins_meta.keys.sort == %w[cruby_development cruby_minimum_series protocol_revision spinel_commit spinel_ref] &&
         pins_meta["cruby_development"] == pins_json.dig("cruby", "development", "version") &&
         pins_meta["cruby_minimum_series"] == expected_min &&
         pins_meta["protocol_revision"] == pins_json["protocol_revision"] &&
         pins_meta["spinel_ref"] == pins_json.dig("spinel", "ref") &&
         pins_meta["spinel_commit"] == pins_json.dig("spinel", "commit") &&
         vmanifest["build_command"].is_a?(String) && !vmanifest["build_command"].empty? &&
         vmanifest["platform"].is_a?(Hash) &&
         vmanifest.dig("artifact", "tarball_sha256").to_s.length == 64 &&
         vmanifest.dig("artifact", "binary_sha256").to_s.length == 64 &&
         vmanifest["source_git_commit"] == head_commit)
end

# 13. Tampered packaged Ruby source while binary and manifest are left
#     intact (INV-16): the source_tree_sha256 binding must FAIL and the
#     cruby-source check (which executes that source under CRuby) must
#     be SKIPPED — never run unverified packaged source.
Dir.mktmpdir do |dir|
  pkg, manifest, name = fabricate_valid_package(dir, tarball, FAKE_BIN)
  File.write(File.join(pkg, "manifest.json"), JSON.pretty_generate(manifest))
  # Tamper AFTER the manifest recorded the tree hash.
  File.write(File.join(pkg, "examples/stdio_server.rb"), "exit 0\n")
  tampered = File.join(dir, "#{name}.tar.gz")
  _o, _e, t = run_cmd({}, "tar", "-czf", tampered, "-C", dir, name)
  abort "dist_packaging: cannot fabricate tampered-source package" unless t.success?
  out_dir = File.join(dir, "out")
  _out, _err, status = run_cmd({ "RUBY" => RbConfig.ruby }, "#{ROOT}/tools/dist_verify.sh", tampered, "--out", out_dir)
  log_err = File.read(File.join(out_dir, "build-manifest.log.err")) rescue ""
  vmanifest = JSON.parse(File.read(File.join(out_dir, "manifest.json"))) rescue {}
  statuses = (vmanifest["checks"] || []).to_h { |c| [c["name"], c["status"]] }
  report("tampered packaged source fails source_tree_sha256 binding and cruby-source is never executed",
         !status.success? && log_err.include?("source_tree_sha256") &&
         statuses["build-manifest"] == "FAIL" && statuses["cruby-source"] == "SKIPPED" &&
         !File.exist?(File.join(out_dir, "cruby-source-run")))
end

FileUtils.rm_rf(repo)

if FAILED.empty?
  puts "dist_packaging: PASS"
else
  puts "dist_packaging: #{FAILED.size} failure(s)"
  exit 1
end
