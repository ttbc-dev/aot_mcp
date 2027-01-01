#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-E clean-runtime negative controls (issue #64). Plain-Ruby assertions
# driving the real tools/inspect_package.sh and the clean-runtime
# relay/launcher helpers against fabricated packages/fixtures — no Spinel
# toolchain required. Covers:
#   - unexpected runtime dependency (real linked non-system library)
#   - wrong target (non-host binary format)
#   - missing executable (package without bin/mcp-example-server)
#   - invalid package (symlink archive member)
#   - accidental developer-path access (clean env has no RUBYLIB/RUBYOPT/
#     developer vars; cwd/relative source access fails; stdout
#     contamination rejected)
#   - hanging subprocess (deadline + process-group kill, no orphan)
#   - embedded inventory source-root binding, resolved linked-object
#     digest and license/notice boolean consistency
#   - stale gate output cleanup on rejected standalone/from-env runs
#   - recorded results-doc counts/blocker mapping matching JSON artifacts
#
# Prints "clean_runtime_test: PASS" and exits 0 only when every control
# holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require_relative "../../tools/clean_runtime_lib"

ROOT = File.expand_path("../..", __dir__)
FAILED = []
RUBY_BIN = RbConfig.ruby
INSPECT = File.join(ROOT, "tools/inspect_package.sh")
GATE_SH = File.join(ROOT, "tools/clean_runtime_gate.sh")
INVENTORY_RB = File.join(ROOT, "tools/embedded_inventory.rb")

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

DIST_ENV_KEYS = %w[
  DIST_REPO_ROOT DIST_TARBALL DIST_BINARY DIST_TARBALL_SHA256
  DIST_BINARY_SHA256 DIST_SOURCE_TREE_SHA256 DIST_SOURCE_GIT_COMMIT
  DIST_VERSION DIST_PLATFORM_SYSTEM DIST_PLATFORM_MACHINE DIST_PINS_FILE
  DIST_CANDIDATE_MANIFEST DIST_OUT_DIR DIST_CHECK_NAME DIST_CHECK_DIR
  DIST_GATE_REPORT DIST_CHECK_DEADLINE
].freeze

def run_cmd(env, *cmd, chdir: ROOT, stdin_data: "")
  # Do not inherit a parent dist_verify/gate DIST_* environment into
  # fixture invocations: tests that need DIST_* set them explicitly.
  isolated_env = DIST_ENV_KEYS.to_h { |key| [key, nil] }.merge(env)
  out, err, status = Open3.capture3(isolated_env, *cmd, chdir: chdir, stdin_data: stdin_data)
  [out, err, status]
end

def c_escape(str)
  str.each_byte.map do |b|
    case b
    when 34 then '\\"'
    when 92 then "\\\\"
    when 10 then "\\n"
    when 13 then "\\r"
    when 9 then "\\t"
    else b.between?(32, 126) ? b.chr : format("\\%03o", b)
    end
  end.join
end

cc = run_cmd({}, "sh", "-c", "command -v cc")[0].strip
file_bin = run_cmd({}, "sh", "-c", "command -v file")[0].strip
tar_bin = run_cmd({}, "sh", "-c", "command -v tar")[0].strip
if cc.empty? || file_bin.empty? || tar_bin.empty?
  report("required tools present (cc, file, tar)", false,
         "missing: #{[cc.empty? ? 'cc' : nil, file_bin.empty? ? 'file' : nil, tar_bin.empty? ? 'tar' : nil].compact.join(', ')}")
  puts "clean_runtime_test: FAIL"
  exit 1
end

PKG_NAME = File.basename(run_cmd({}, File.join(ROOT, "tools/dist_name.sh"))[0].strip, ".tar.gz")

def copy_legal_files(pkg)
  %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md].each do |rel|
    FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
  end
  FileUtils.mkdir_p(File.join(pkg, "licenses"))
  Dir.glob(File.join(ROOT, "licenses/*.txt")).sort.each do |src|
    FileUtils.cp(src, File.join(pkg, "licenses", File.basename(src)))
  end
end

def fabricate_tarball(dir, binary_body: :from, binary_path: nil, missing_binary: false, symlink_binary: false)
  pkg = File.join(dir, PKG_NAME)
  FileUtils.mkdir_p(File.join(pkg, "bin"))
  FileUtils.mkdir_p(File.join(pkg, "lib/aot_mcp"))
  FileUtils.mkdir_p(File.join(pkg, "examples/stdio_server/tools"))
  File.write(File.join(pkg, "lib/aot_mcp.rb"), "# stub\n")
  File.write(File.join(pkg, "lib/aot_mcp/version.rb"), "module AotMCP\n  VERSION = \"0.0.0\"\nend\n")
  File.write(File.join(pkg, "examples/stdio_server.rb"), "# stub\n")
  File.write(File.join(pkg, "examples/session.jsonl"), "{}\n")
  FileUtils.cp(File.join(ROOT, "README.dist.txt"), File.join(pkg, "README.txt"))
  copy_legal_files(pkg)
  File.write(File.join(pkg, "manifest.json"), "{}\n")
  bin = File.join(pkg, "bin/mcp-example-server")
  if symlink_binary
    File.symlink("/bin/sh", bin)
  elsif !missing_binary
    FileUtils.cp(binary_path, bin)
    FileUtils.chmod(0o755, bin)
  end
  tarball = File.join(dir, "#{PKG_NAME}.tar.gz")
  out, err, st = run_cmd({}, "tar", "-czf", tarball, "-C", dir, PKG_NAME)
  abort "clean_runtime_test: tar failed: #{err}" unless st.success? && out.empty?
  tarball
end

def tree_digest_ruby(dir)
  files = Dir.chdir(dir) do
    Dir.glob("{lib,examples}/**/*").select { |f| File.file?(f) }.sort
  end
  lines = files.map { |f| "#{Digest::SHA256.file(File.join(dir, f)).hexdigest}  #{f}\n" }.join
  Digest::SHA256.hexdigest(lines)
end

def build_inventory_fixture(dir, mruby_notice_present:, json_license_present:, json_references_ruby_json:, mruby_reference: true, repo_notice_resolved: false, repo_checkout_only: false, mruby_files_present: true, mt_variant: false, extra_link: nil, runtime_archive_name: nil, threads_define: nil, pthread_lib: nil)
  link_label = mt_variant ? "packages/json/sp_json_mt.o" : "packages/json/sp_json.o"
  runtime_archive_base = runtime_archive_name || (mt_variant ? "libspinel_rt_mt.a" : "libspinel_rt.a")
  emit_threads_define = threads_define.nil? ? mt_variant : threads_define
  emit_pthread_lib = pthread_lib.nil? ? mt_variant : pthread_lib
  src = File.join(dir, "spinel-src")
  prefix = File.join(dir, "spinel-prefix")
  source_root = File.join(dir, "candidate-source")
  repo_root = File.join(dir, "checkout")
  log = File.join(dir, "spinel-cwds.log")
  binary = File.join(dir, "fake-binary")
  pins = File.join(dir, "pins.json")

  [File.join(src, "lib/regexp"), File.join(src, "builtins"),
   File.join(src, "packages/json"), File.join(src, "include"),
   File.join(prefix, "bin"), File.join(prefix, "lib/spinel/lib"),
   File.join(prefix, "lib/spinel/packages/json"),
   File.join(source_root, "lib"), File.join(source_root, "examples"),
   File.join(repo_root, "lib"), File.join(repo_root, "examples")].each { |d| FileUtils.mkdir_p(d) }

  File.write(File.join(src, "LICENSE"),
             "MIT License\nCopyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)\n")
  mruby_fixture_files = %w[
    lib/regexp/re_compile.c lib/regexp/re_exec.c lib/regexp/re_utf8.c
    lib/regexp/unicase.c lib/regexp/re_internal.h lib/regexp/re_ctype.h
    lib/regexp/re_cased.h lib/regexp/re_script.h lib/regexp/re_prop.h
    lib/regexp/unicase.h lib/sp_bigint.c lib/sp_bigint.h
    lib/mruby_bigint.inc lib/mruby_shim.h lib/mruby_dtoa.inc
    lib/sp_dtoa.c lib/sp_str_cold.c
  ]
  if mruby_files_present == :partial
    File.write(File.join(src, "lib/regexp/re_compile.c"),
               mruby_reference ? "/* See Copyright Notice in mruby.h */\n" : "/* regexp engine */\n")
  elsif mruby_files_present
    mruby_fixture_files.each do |rel|
      path = File.join(src, rel)
      FileUtils.mkdir_p(File.dirname(path))
      content = if rel == "lib/regexp/re_compile.c"
                  mruby_reference ? "/* See Copyright Notice in mruby.h */\n" : "/* regexp engine */\n"
                else
                  "/* mruby file */\n"
                end
      File.write(path, content)
    end
  end
  File.write(File.join(src, "builtins/enumerable.rb"), "# builtins\n")
  File.write(File.join(src, "packages/json/json.rb"), "# json\n")
  File.write(File.join(src, "packages/json/sp_json.c"), "/* sp_json */\n")
  File.write(File.join(src, "packages/json/sp_json.h"), "/* sp_json */\n")
  File.write(File.join(src, "packages/json/DESIGN.md"),
             json_references_ruby_json ? "API follows ruby/json 2.18.0\n" : "JSON package design notes\n")
  File.write(File.join(src, "include/mruby.h"), "Copyright (c) mruby developers\n") if mruby_notice_present
  File.write(File.join(src, "packages/json/LICENSE"), "MIT License\n") if json_license_present
  File.write(File.join(src, "packages/json/sp_json.o"), "SRC_JSON_OBJECT\n")
  File.write(File.join(src, "packages/json/sp_json_mt.o"), "SRC_JSON_MT_OBJECT\n")
  File.write(File.join(prefix, "lib/spinel/packages/json/sp_json.o"), "PREFIX_JSON_OBJECT\n")
  File.write(File.join(prefix, "lib/spinel/packages/json/sp_json_mt.o"), "PREFIX_JSON_MT_OBJECT\n")
  if extra_link
    extra_src = File.join(src, extra_link)
    extra_prefix = File.join(prefix, "lib/spinel", extra_link)
    FileUtils.mkdir_p(File.dirname(extra_src))
    FileUtils.mkdir_p(File.dirname(extra_prefix))
    File.write(extra_src, "SRC_EXTRA_OBJECT\n")
    File.write(extra_prefix, "PREFIX_EXTRA_OBJECT\n")
  end

  dummy = File.join(dir, "dummy.o")
  File.write(dummy, "dummy\n")
  ["libspinel_rt.a", "libspinel_rt_mt.a", runtime_archive_base].uniq.each do |archive_name|
    archive = File.join(prefix, "lib/spinel/lib", archive_name)
    _o, e, st = run_cmd({}, "ar", "rc", archive, dummy)
    abort "clean_runtime_test: ar failed: #{e}" unless st.success?
  end

  File.write(File.join(source_root, "lib/aot_mcp.rb"), "# candidate source\n")
  File.write(File.join(source_root, "examples/stdio_server.rb"), "# candidate source\n")
  File.write(File.join(repo_root, "lib/aot_mcp.rb"), "# checkout source\n")
  File.write(File.join(repo_root, "examples/stdio_server.rb"), "# checkout source\n")
  copy_notice = lambda do |root|
    %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md].each do |rel|
      dest = File.join(root, rel)
      FileUtils.mkdir_p(File.dirname(dest))
      FileUtils.cp(File.join(ROOT, rel), dest)
    end
    FileUtils.cp(File.join(ROOT, "README.dist.txt"), File.join(root, "README.txt"))
    FileUtils.mkdir_p(File.join(root, "licenses"))
    Dir.glob(File.join(ROOT, "licenses/*.txt")).sort.each do |src_file|
      FileUtils.cp(src_file, File.join(root, "licenses", File.basename(src_file)))
    end
  end
  if repo_notice_resolved
    copy_notice.call(source_root)
    copy_notice.call(repo_root)
  end
  copy_notice.call(repo_root) if repo_checkout_only

  _o, e, st = run_cmd({}, "git", "-C", src, "init", "-q")
  abort "clean_runtime_test: git init failed: #{e}" unless st.success?
  _o, e, st = run_cmd({}, "git", "-C", src, "add", "-A")
  abort "clean_runtime_test: git add failed: #{e}" unless st.success?
  _o, e, st = run_cmd({}, "git", "-C", src, "-c", "user.email=test@example.com",
                      "-c", "user.name=test", "-c", "commit.gpgsign=false",
                      "commit", "-q", "-m", "init")
  abort "clean_runtime_test: git commit failed: #{e}" unless st.success?
  commit = run_cmd({}, "git", "-C", src, "rev-parse", "HEAD")[0].strip

  File.write(pins, JSON.generate({ "spinel" => { "commit" => commit, "ref" => "master-test" } }))
  binary_c = File.join(dir, "fake-binary.c")
  File.write(binary_c, <<~C)
    const char marker_json[] = "is not a supported JSON value";
    const char marker_runtime[] = "SPINEL_GC_STRESS";
    int sp_json_val(void) { return 1; }
    int re_compile(void) { return 2; }
    int sp_bigint_new_str(void) { return 3; }
    int main(void) {
      return (sp_json_val() + re_compile() + sp_bigint_new_str() +
              (int)marker_json[0] + (int)marker_runtime[0]) == 0;
    }
  C
  cc_bin = run_cmd({}, "sh", "-c", "command -v cc")[0].strip
  abort "clean_runtime_test: cc not found for inventory fixture" if cc_bin.empty?
  _o, e, st = run_cmd({}, cc_bin, "-o", binary, binary_c)
  abort "clean_runtime_test: cc failed for inventory fixture: #{e}" unless st.success?

  spinel = File.join(prefix, "bin/spinel")
  File.write(spinel, <<~RUBY)
    #!#{RUBY_BIN}
    log = ENV.fetch("FAKE_SPINEL_LOG")
    if ARGV.include?("--version")
      puts "spinel unreleased (" + ENV.fetch("FAKE_SPINEL_PIN")[0, 8] + ") [fake cc]"
      exit 0
    end
    if ARGV.include?("--print-build")
      File.open(log, "a") { |f| f.puts(Dir.pwd) }
      puts "cflag -ffp-contract=off"
      puts "link " + ENV.fetch("FAKE_SPINEL_PREFIX") + "/lib/spinel/#{link_label}"
      extra = ENV["FAKE_SPINEL_EXTRA_LINK"]
      puts "link " + ENV.fetch("FAKE_SPINEL_PREFIX") + "/lib/spinel/" + extra if extra
      puts "runtime " + ENV.fetch("FAKE_SPINEL_PREFIX") + "/lib/spinel/lib/#{runtime_archive_base}"
      puts "lib -lm"
      puts "lib -lpthread" if #{emit_pthread_lib ? 'true' : 'false'}
      puts "define -DSP_THREADS" if #{emit_threads_define ? 'true' : 'false'}
      puts "define -DSP_INT_OVERFLOW_MODE_RAISE"
      exit 0
    end
    if ARGV.include?("-c")
      File.open(log, "a") { |f| f.puts(Dir.pwd) }
      out = ARGV[ARGV.index("-o") + 1]
      File.write(out,
        "#line 1 \\"examples/stdio_server.rb\\"\n" \
        "#line 1 \\"" + ENV.fetch("FAKE_SPINEL_SRC") + "/builtins/enumerable.rb\\"\n" \
        "#line 1 \\"" + ENV.fetch("FAKE_SPINEL_SRC") + "/packages/json/json.rb\\"\n")
      exit 0
    end
    warn "unexpected args: " + ARGV.inspect
    exit 2
  RUBY
  FileUtils.chmod(0o755, spinel)

  { src: src, prefix: prefix, source_root: source_root, repo_root: repo_root,
    log: log, binary: binary, pins: pins, commit: commit, extra_link: extra_link }
end

def run_inventory(fixture, dir, out_name)
  out = File.join(dir, out_name)
  env = {
    "FAKE_SPINEL_LOG" => fixture[:log],
    "FAKE_SPINEL_PIN" => fixture[:commit],
    "FAKE_SPINEL_PREFIX" => fixture[:prefix],
    "FAKE_SPINEL_SRC" => fixture[:src],
    "FAKE_SPINEL_SOURCE_ROOT" => fixture[:source_root],
    "FAKE_SPINEL_EXTRA_LINK" => fixture[:extra_link]
  }
  _o, err, st = run_cmd(env, RUBY_BIN, INVENTORY_RB,
                        "--binary", fixture[:binary],
                        "--spinel-src", fixture[:src],
                        "--spinel-prefix", fixture[:prefix],
                        "--pins", fixture[:pins],
                        "--repo-root", fixture[:repo_root],
                        "--source-root", fixture[:source_root],
                        "--out", out)
  doc = File.file?(out) ? JSON.parse(File.read(out)) : nil
  [st, err, doc]
end

Dir.mktmpdir("clean-runtime-controls") do |dir|
  # 1. Unexpected runtime dependency: real linked non-system library.
  evil_dir = File.join(dir, "evil")
  FileUtils.mkdir_p(evil_dir)
  File.write(File.join(evil_dir, "evil.c"), "int evil(void) { return 42; }\n")
  File.write(File.join(evil_dir, "main.c"), "int evil(void); int main(void) { return evil() == 42 ? 0 : 1; }\n")
  if RUBY_PLATFORM.include?("darwin")
    _o, e, s = run_cmd({}, cc, "-dynamiclib", "-o", File.join(evil_dir, "libevil.dylib"),
                       File.join(evil_dir, "evil.c"))
  else
    _o, e, s = run_cmd({}, cc, "-shared", "-fPIC", "-o", File.join(evil_dir, "libevil.so"),
                       File.join(evil_dir, "evil.c"))
  end
  if s.success?
    dep_bin = File.join(evil_dir, "dep-bin")
    _o, e, s = run_cmd({}, cc, "-o", dep_bin, File.join(evil_dir, "main.c"),
                       "-L", evil_dir, "-levil")
    if s.success?
      tar = fabricate_tarball(File.join(dir, "dep-pkg"), binary_path: dep_bin)
      out, err, st = run_cmd({}, "bash", INSPECT, tar)
      text = out + err
      detail = text.lines.grep(/FAIL/).first&.strip.to_s.gsub(dir, "<tmp>")
      report("inspect rejects unexpected runtime dependency",
             !st.success? && text.match?(/disallowed (NEEDED )?dependency|unresolved dependency/),
             detail)
    else
      report("inspect rejects unexpected runtime dependency", false, "cc link failed: #{e.lines.first&.strip}")
    end
  else
    report("inspect rejects unexpected runtime dependency", false, "cc shared lib failed: #{e.lines.first&.strip}")
  end

  # 2. Wrong target: non-host binary format.
  wrong = File.join(dir, "wrong.txt")
  File.write(wrong, "not an executable image\n")
  FileUtils.chmod(0o755, wrong)
  tar = fabricate_tarball(File.join(dir, "wrong-pkg"), binary_path: wrong)
  out, err, st = run_cmd({}, "bash", INSPECT, tar)
  text = out + err
  report("inspect rejects wrong target format",
         !st.success? && text.match?(/does not match host|wrong binary format/),
         text.lines.grep(/FAIL/).first&.strip)

  # 3. Missing executable.
  tar = fabricate_tarball(File.join(dir, "missing-pkg"), missing_binary: true)
  out, err, st = run_cmd({}, "bash", INSPECT, tar)
  text = out + err
  report("inspect rejects missing executable",
         !st.success? && text.include?("missing") && text.include?("mcp-example-server"),
         text.lines.grep(/FAIL/).first&.strip)

  # 4. Invalid package: symlink archive member.
  tar = fabricate_tarball(File.join(dir, "link-pkg"), symlink_binary: true)
  out, err, st = run_cmd({}, "bash", INSPECT, tar)
  text = out + err
  report("inspect rejects invalid package (symlink member)",
         !st.success? && text.match?(/unsafe archive member type|non-plain/),
         text.lines.grep(/FAIL/).first&.strip)

  # 5. Clean env isolation through the relay: observer env has developer
  # variables; the target must see ONLY PATH/HOME/TMPDIR (checked from a
  # compiled fixture, not a shell script that adds PWD/SHLVL/_).
  work = File.join(dir, "relay")
  iso = File.join(work, "isolated")
  FileUtils.mkdir_p([iso, File.join(work, "empty-path"), File.join(work, "home"),
                     File.join(work, "tmp"), File.join(work, "run")])
  sentinel = File.join(work, "target-env.txt")
  fixture_c = File.join(work, "env_fixture.c")
  File.write(fixture_c, <<~C)
    #include <stdio.h>
    extern char **environ;
    int main(void) {
      FILE *f = fopen("#{c_escape(sentinel)}", "w");
      if (!f) return 4;
      for (char **e = environ; *e; e++) { fprintf(f, "%s\\n", *e); }
      fclose(f);
      return 0;
    }
  C
  fixture = File.join(iso, "mcp-example-server")
  _o, e, s = run_cmd({}, cc, "-o", fixture, fixture_c)
  if s.success?
    FileUtils.chmod(0o755, fixture)
    status_file = File.join(work, "status.json")
    relay_out = File.join(work, "stdout")
    relay_err = File.join(work, "stderr")
    relay_cmd = [
      RUBY_BIN, File.join(ROOT, "tools/clean_runtime_relay.rb"),
      "--binary", fixture,
      "--stdout-capture", relay_out,
      "--stderr-capture", relay_err,
      "--status-file", status_file,
      "--empty-path", File.join(work, "empty-path"),
      "--home", File.join(work, "home"),
      "--tmpdir", File.join(work, "tmp"),
      "--cwd", File.join(work, "run")
    ]
    observer_env = {
      "RUBYLIB" => "/dev/developer/source/lib",
      "RUBYOPT" => "--enable-frozen-string-literal",
      "DEV_SOURCE_TREE" => ROOT,
      "PATH" => ENV["PATH"],
      "HOME" => ENV["HOME"]
    }
    _o, e, s = run_cmd(observer_env, *relay_cmd)
    env_lines = File.file?(sentinel) ? File.readlines(sentinel, chomp: true) : []
    keys = env_lines.map { |l| l.split("=", 2).first }.sort
    leaked = env_lines.select { |l| l.match?(/\A(RUBYLIB|RUBYOPT|DEV_SOURCE_TREE|GEM_HOME|GEM_PATH)=/) }
    report("relay spawns target with exact clean env only",
           s.success? && keys == %w[HOME PATH TMPDIR],
           "exit=#{s.exitstatus} keys=#{keys.inspect} leaked=#{leaked.inspect} err=#{e.lines.first&.strip}")
  else
    report("relay spawns target with exact clean env only", false, "cc failed: #{e.lines.first&.strip}")
  end

  # 6. Accidental developer-path access: a fixture that relies on the
  # repository's relative source path fails under the isolated cwd/env;
  # the clean-runtime oracle also rejects stdout contamination.
  work = File.join(dir, "devpath")
  FileUtils.mkdir_p([File.join(work, "empty-path"), File.join(work, "home"),
                     File.join(work, "tmp"), File.join(work, "run")])
  fixture = File.join(work, "mcp-example-server")
  cat_bin = ["/bin/cat", "/usr/bin/cat"].find { |p| File.executable?(p) }
  File.write(fixture, "#!/bin/sh\n#{cat_bin} lib/aot_mcp/version.rb >/dev/null 2>&1 || exit 3\n" \
                      "printf '%s\\n' '{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{}}'\n")
  FileUtils.chmod(0o755, fixture)
  res = CleanRuntime.run_recovery_check(
    binary: fixture, work_dir: work, deadline: 5,
    home: File.join(work, "home"), tmpdir: File.join(work, "tmp"),
    empty_path: File.join(work, "empty-path"), run_dir: File.join(work, "run")
  )
  report("developer-path/source-tree reliance fails isolated run",
         res["status"] == "FAIL" && res["errors"].any? { |m| m.include?("exited 3") },
         res["errors"].first)

  good_transcript = begin
    out, _e, st = run_cmd({}, RUBY_BIN, File.join(ROOT, "examples/stdio_server.rb"),
                          stdin_data: CleanRuntime::RECOVERY_SESSION)
    st.success? ? out : ""
  end
  ok_good, good_errors = CleanRuntime.verify_recovery_session(good_transcript)
  report("authored recovery oracle accepts real product transcript", ok_good, good_errors.first)
  bad_contam = good_transcript + "debug: ready on 3000\n"
  ok_contam, _ = CleanRuntime.verify_recovery_session(bad_contam)
  report("oracle rejects stdout contamination", !ok_contam)
  bad_missing = good_transcript.lines[0..-2].join
  ok_missing, _ = CleanRuntime.verify_recovery_session(bad_missing)
  report("oracle rejects missing post-error recovery reply", !ok_missing)
  bad_code = good_transcript.sub('"code":-32602', '"code":-32601')
  ok_code, _ = CleanRuntime.verify_recovery_session(bad_code)
  report("oracle rejects wrong error code", !ok_code)

  # 7. Hanging subprocess: deadline fires, process group is killed, no
  # orphan remains.
  hang_dir = File.join(dir, "hang")
  FileUtils.mkdir_p([hang_dir, File.join(hang_dir, "empty-path"),
                     File.join(hang_dir, "home"), File.join(hang_dir, "tmp"),
                     File.join(hang_dir, "run")])
  pid_file = File.join(hang_dir, "child.pid")
  hang_c = File.join(hang_dir, "hang.c")
  File.write(hang_c, <<~C)
    #include <stdio.h>
    #include <unistd.h>
    int main(void) {
      FILE *f = fopen("#{c_escape(pid_file)}", "w");
      if (f) { fprintf(f, "%d\\n", (int)getpid()); fclose(f); }
      sleep(60);
      return 0;
    }
  C
  hang_bin = File.join(hang_dir, "hang-bin")
  _o, e, s = run_cmd({}, cc, "-o", hang_bin, hang_c)
  if s.success?
    stdout_path = File.join(hang_dir, "out")
    stderr_path = File.join(hang_dir, "err")
    env = CleanRuntime.clean_env(
      empty_path: File.join(hang_dir, "empty-path"),
      home: File.join(hang_dir, "home"),
      tmpdir: File.join(hang_dir, "tmp")
    )
    res = CleanRuntime.run_bounded(
      env, [hang_bin], chdir: File.join(hang_dir, "run"), deadline: 2,
      stdout_path: stdout_path, stderr_path: stderr_path
    )
    child_pid = File.file?(pid_file) ? File.read(pid_file).strip.to_i : nil
    alive = begin
      child_pid && child_pid > 0 ? (Process.kill(0, child_pid); true) : false
    rescue Errno::ESRCH
      false
    end
    report("hanging subprocess times out and leaves no orphan",
           CleanRuntime.timed_out?(res) && res.status.signaled? && child_pid && !alive,
           "timed_out=#{CleanRuntime.timed_out?(res)} signaled=#{res.status&.signaled?} alive=#{alive}")
  else
    report("hanging subprocess times out and leaves no orphan", false, "cc failed: #{e.lines.first&.strip}")
  end
end

Dir.mktmpdir("clean-runtime-inventory") do |dir|
  resolved = build_inventory_fixture(File.join(dir, "resolved").tap { |d| FileUtils.mkdir_p(d) },
                                     mruby_notice_present: false,
                                     json_license_present: false,
                                     json_references_ruby_json: true,
                                     repo_notice_resolved: true)
  st, err, inv = run_inventory(resolved, dir, "inventory-resolved.json")
  cwd_lines = File.file?(resolved[:log]) ? File.readlines(resolved[:log], chomp: true).uniq : []
  cwd_ok = !cwd_lines.empty? &&
           cwd_lines.all? { |l| File.realpath(l) == File.realpath(resolved[:source_root]) }
  report("embedded inventory compiles and labels the verified candidate source root",
         st.success? && inv && cwd_ok &&
         inv["generated_c_sources"].include?("repo:examples/stdio_server.rb") &&
         inv["generated_c_sources"].include?("spinel:builtins/enumerable.rb") &&
         inv["generated_c_sources"].include?("spinel:packages/json/json.rb"),
         "exit=#{st.exitstatus} cwds=#{cwd_lines.map { |l| File.basename(l) }.inspect} err=#{err.lines.first&.strip}")

  prefix_obj = File.join(resolved[:prefix], "lib/spinel/packages/json/sp_json.o")
  src_obj = File.join(resolved[:src], "packages/json/sp_json.o")
  linked = inv && inv["linked_package_objects"]&.first
  archive_obj = File.join(resolved[:prefix], "lib/spinel/lib/libspinel_rt.a")
  report("linked package object digest is measured from resolved link path",
         linked &&
         linked["path"] == "packages/json/sp_json.o" &&
         linked["variant"] == "non-mt" &&
         linked["sha256"] == Digest::SHA256.file(prefix_obj).hexdigest &&
         linked["sha256"] != Digest::SHA256.file(src_obj).hexdigest &&
         linked["resolved_path"] == "<spinel-prefix>/lib/spinel/packages/json/sp_json.o" &&
         linked["source_files"] == ["packages/json/sp_json.c", "packages/json/sp_json.h", "packages/json/json.rb"] &&
         linked["source_paths"].map { |s| s["resolved_path"] } == [
           "<spinel-src>/packages/json/sp_json.c",
           "<spinel-src>/packages/json/sp_json.h",
           "<spinel-src>/packages/json/json.rb"
         ] &&
         inv.dig("build_ingredients", "runtime_archive") == "lib/libspinel_rt.a" &&
         inv.dig("build_ingredients", "runtime_archive_variant") == "non-mt" &&
         inv.dig("build_ingredients", "linked_package_object_variant") == "non-mt" &&
         inv.dig("runtime_archive", "path") == "<spinel-prefix>/lib/spinel/lib/libspinel_rt.a" &&
         inv.dig("runtime_archive", "sha256") == Digest::SHA256.file(archive_obj).hexdigest,
         linked ? "sha=#{linked['sha256'][0, 12]} path=#{linked['resolved_path']}" : "no inventory")

  default_runtime_core = inv ? inv["embedded_components"].find { |c| c["component"].start_with?("Spinel runtime core") } : nil
  default_json = inv ? inv["embedded_components"].find { |c| c["component"].include?("bundled json") } : nil
  default_role_ok = default_runtime_core && default_runtime_core["role"].include?("libspinel_rt.a") &&
                    default_json && default_json["component"].include?("sp_json.o") &&
                    default_json["role"].include?("packages/json/sp_json.o") &&
                    !default_json["component"].include?("sp_json_mt.o")
  report("embedded inventory records non-MT component strings dynamically",
         default_role_ok,
         "runtime=#{default_runtime_core && default_runtime_core['role']} json=#{default_json && default_json['component']}")

  mt_fixture = build_inventory_fixture(File.join(dir, "mt-variant").tap { |d| FileUtils.mkdir_p(d) },
                                       mruby_notice_present: false,
                                       json_license_present: false,
                                       json_references_ruby_json: true,
                                       repo_notice_resolved: true,
                                       mt_variant: true)
  st_mt, err_mt, inv_mt = run_inventory(mt_fixture, dir, "inventory-mt.json")
  mt_prefix_obj = File.join(mt_fixture[:prefix], "lib/spinel/packages/json/sp_json_mt.o")
  mt_src_obj = File.join(mt_fixture[:src], "packages/json/sp_json_mt.o")
  mt_archive = File.join(mt_fixture[:prefix], "lib/spinel/lib/libspinel_rt_mt.a")
  mt_linked = inv_mt && inv_mt["linked_package_objects"]&.first
  mt_runtime_core = inv_mt ? inv_mt["embedded_components"].find { |c| c["component"].start_with?("Spinel runtime core") } : nil
  mt_mruby = inv_mt ? inv_mt["embedded_components"].select { |c| c["component"].start_with?("mruby-regexp", "mruby-bigint", "mruby packed") } : []
  mt_json = inv_mt ? inv_mt["embedded_components"].find { |c| c["component"].include?("bundled json") } : nil
  mt_ok = st_mt.success? && inv_mt && inv_mt["status"] == "PASS" &&
          inv_mt["release_blockers"] == [] &&
          mt_linked &&
          mt_linked["path"] == "packages/json/sp_json_mt.o" &&
          mt_linked["variant"] == "mt" &&
          mt_linked["sha256"] == Digest::SHA256.file(mt_prefix_obj).hexdigest &&
          mt_linked["sha256"] != Digest::SHA256.file(mt_src_obj).hexdigest &&
          mt_linked["resolved_path"] == "<spinel-prefix>/lib/spinel/packages/json/sp_json_mt.o" &&
          mt_linked["source_files"] == ["packages/json/sp_json.c", "packages/json/sp_json.h", "packages/json/json.rb"] &&
          mt_linked["source_paths"].map { |s| s["resolved_path"] } == [
            "<spinel-src>/packages/json/sp_json.c",
            "<spinel-src>/packages/json/sp_json.h",
            "<spinel-src>/packages/json/json.rb"
          ] &&
          inv_mt.dig("build_ingredients", "linked_package_objects") == ["packages/json/sp_json_mt.o"] &&
          inv_mt.dig("build_ingredients", "linked_package_object_variant") == "mt" &&
          inv_mt.dig("build_ingredients", "runtime_archive") == "lib/libspinel_rt_mt.a" &&
          inv_mt.dig("build_ingredients", "runtime_archive_variant") == "mt" &&
          inv_mt.dig("build_ingredients", "defines").include?("-DSP_THREADS") &&
          inv_mt.dig("build_ingredients", "defines").include?("-DSP_INT_OVERFLOW_MODE_RAISE") &&
          inv_mt.dig("runtime_archive", "path") == "<spinel-prefix>/lib/spinel/lib/libspinel_rt_mt.a" &&
          inv_mt.dig("runtime_archive", "sha256") == Digest::SHA256.file(mt_archive).hexdigest &&
          mt_runtime_core && mt_runtime_core["role"].include?("libspinel_rt_mt.a") &&
          mt_mruby.size == 3 && mt_mruby.all? { |c| c["role"].include?("libspinel_rt_mt.a") } &&
          mt_json && mt_json["component"].include?("sp_json_mt.o") &&
          mt_json["role"].include?("packages/json/sp_json_mt.o") &&
          inv_mt.dig("notice_resolution", "mruby_notice") == true &&
          inv_mt.dig("notice_resolution", "bundled_json_notice") == true
  report("embedded inventory accepts pinned Spinel MT runtime/json variant and records actual paths",
         mt_ok,
         "exit=#{st_mt.exitstatus} mt=#{inv_mt && inv_mt['status']} linked=#{mt_linked && mt_linked['path']} err=#{err_mt.lines.first&.strip}")

  unknown_fixture = build_inventory_fixture(File.join(dir, "unknown-object").tap { |d| FileUtils.mkdir_p(d) },
                                            mruby_notice_present: false,
                                            json_license_present: false,
                                            json_references_ruby_json: true,
                                            repo_notice_resolved: true,
                                            extra_link: "packages/json/sp_unknown.o")
  st_unk, err_unk, inv_unk = run_inventory(unknown_fixture, dir, "inventory-unknown-object.json")
  report("embedded inventory rejects unknown linked package objects",
         !st_unk.success? && err_unk.include?("unexpected linked package object(s) requiring review: packages/json/sp_unknown.o"),
         "exit=#{st_unk.exitstatus} doc=#{inv_unk ? 'written' : 'absent'} err=#{err_unk.lines.first&.strip}")

  both_fixture = build_inventory_fixture(File.join(dir, "both-json-objects").tap { |d| FileUtils.mkdir_p(d) },
                                         mruby_notice_present: false,
                                         json_license_present: false,
                                         json_references_ruby_json: true,
                                         repo_notice_resolved: true,
                                         extra_link: "packages/json/sp_json_mt.o")
  st_both, err_both, inv_both = run_inventory(both_fixture, dir, "inventory-both-objects.json")
  report("embedded inventory rejects more than one linked JSON object",
         !st_both.success? && err_both.include?("expected exactly one linked JSON package object") &&
         inv_both.nil?,
         "exit=#{st_both.exitstatus} err=#{err_both.lines.first&.strip}")

  bad_archive_fixture = build_inventory_fixture(File.join(dir, "unexpected-runtime-archive").tap { |d| FileUtils.mkdir_p(d) },
                                               mruby_notice_present: false,
                                               json_license_present: false,
                                               json_references_ruby_json: true,
                                               repo_notice_resolved: true,
                                               runtime_archive_name: "libspinel_rt_nogc.a")
  st_arch, err_arch, inv_arch = run_inventory(bad_archive_fixture, dir, "inventory-unexpected-archive.json")
  report("embedded inventory rejects unexpected runtime archives",
         !st_arch.success? && err_arch.include?("unexpected runtime archive requiring review: lib/libspinel_rt_nogc.a") &&
         inv_arch.nil?,
         "exit=#{st_arch.exitstatus} err=#{err_arch.lines.first&.strip}")

  mixed_fixture = build_inventory_fixture(File.join(dir, "mixed-runtime-variant").tap { |d| FileUtils.mkdir_p(d) },
                                          mruby_notice_present: false,
                                          json_license_present: false,
                                          json_references_ruby_json: true,
                                          repo_notice_resolved: true,
                                          mt_variant: true,
                                          runtime_archive_name: "libspinel_rt.a")
  st_mixed, err_mixed, inv_mixed = run_inventory(mixed_fixture, dir, "inventory-mixed-variants.json")
  report("embedded inventory rejects mixed MT/non-MT JSON object and runtime archive",
         !st_mixed.success? &&
         err_mixed.include?("runtime archive and linked JSON object variants mismatch: lib/libspinel_rt.a (non-mt) vs packages/json/sp_json_mt.o (mt)") &&
         inv_mixed.nil?,
         "exit=#{st_mixed.exitstatus} err=#{err_mixed.lines.first&.strip}")

  missing_define_fixture = build_inventory_fixture(File.join(dir, "mt-missing-threads-define").tap { |d| FileUtils.mkdir_p(d) },
                                                    mruby_notice_present: false,
                                                    json_license_present: false,
                                                    json_references_ruby_json: true,
                                                    repo_notice_resolved: true,
                                                    mt_variant: true,
                                                    threads_define: false)
  st_md, err_md, inv_md = run_inventory(missing_define_fixture, dir, "inventory-mt-missing-define.json")
  report("embedded inventory requires -DSP_THREADS for MT variant",
         !st_md.success? && err_md.include?("MT variant requires -DSP_THREADS define") && inv_md.nil?,
         "exit=#{st_md.exitstatus} err=#{err_md.lines.first&.strip}")

  missing_pthread_fixture = build_inventory_fixture(File.join(dir, "mt-missing-pthread").tap { |d| FileUtils.mkdir_p(d) },
                                                     mruby_notice_present: false,
                                                     json_license_present: false,
                                                     json_references_ruby_json: true,
                                                     repo_notice_resolved: true,
                                                     mt_variant: true,
                                                     pthread_lib: false)
  st_mp, err_mp, inv_mp = run_inventory(missing_pthread_fixture, dir, "inventory-mt-missing-pthread.json")
  report("embedded inventory requires -lpthread for MT variant",
         !st_mp.success? && err_mp.include?("MT variant requires -lpthread system lib") && inv_mp.nil?,
         "exit=#{st_mp.exitstatus} err=#{err_mp.lines.first&.strip}")

  unwanted_define_fixture = build_inventory_fixture(File.join(dir, "non-mt-with-threads-define").tap { |d| FileUtils.mkdir_p(d) },
                                                     mruby_notice_present: false,
                                                     json_license_present: false,
                                                     json_references_ruby_json: true,
                                                     repo_notice_resolved: true,
                                                     threads_define: true)
  st_ud, err_ud, inv_ud = run_inventory(unwanted_define_fixture, dir, "inventory-nonmt-define.json")
  report("embedded inventory rejects -DSP_THREADS on non-MT variant",
         !st_ud.success? && err_ud.include?("non-MT variant must not include -DSP_THREADS define") && inv_ud.nil?,
         "exit=#{st_ud.exitstatus} err=#{err_ud.lines.first&.strip}")

  unwanted_pthread_fixture = build_inventory_fixture(File.join(dir, "non-mt-with-pthread").tap { |d| FileUtils.mkdir_p(d) },
                                                      mruby_notice_present: false,
                                                      json_license_present: false,
                                                      json_references_ruby_json: true,
                                                      repo_notice_resolved: true,
                                                      pthread_lib: true)
  st_up, err_up, inv_up = run_inventory(unwanted_pthread_fixture, dir, "inventory-nonmt-pthread.json")
  report("embedded inventory rejects -lpthread on non-MT variant",
         !st_up.success? && err_up.include?("non-MT variant must not include -lpthread system lib") && inv_up.nil?,
         "exit=#{st_up.exitstatus} err=#{err_up.lines.first&.strip}")

  mruby_components = inv ? inv["embedded_components"].select { |c| c["component"].start_with?("mruby-regexp", "mruby-bigint") } : []
  json_component = inv ? inv["embedded_components"].find { |c| c["component"].include?("bundled json") } : nil
  resolved_license_ok = mruby_components.size == 2 &&
                        mruby_components.all? { |c| c["license"].include?("repository notice resolution present") &&
                                                  c["notice_status"].start_with?("present") && c["release_blocker"] == false } &&
                        json_component &&
                        json_component["license"].include?("repository licenses/ruby-json-*") &&
                        json_component["notice_status"].start_with?("present") &&
                        json_component["release_blocker"] == false &&
                        inv["notice_resolution"] &&
                        inv["notice_resolution"]["notice_material_root"] == "source-root" &&
                        inv["notice_resolution"]["project_license_notice"] == true &&
                        inv["notice_resolution"]["mruby_notice"] == true &&
                        inv["notice_resolution"]["bundled_json_notice"] == true &&
                        inv["notice_resolution"]["candidate_notice_files"]["LICENSE-MIT"] ==
                          Digest::SHA256.file(File.join(resolved[:source_root], "LICENSE-MIT")).hexdigest &&
                        inv["notice_resolution"]["candidate_notice_files"]["README.txt"] ==
                          Digest::SHA256.file(File.join(resolved[:source_root], "README.txt")).hexdigest &&
                        inv["release_blockers"].empty?

  unresolved = build_inventory_fixture(File.join(dir, "unresolved").tap { |d| FileUtils.mkdir_p(d) },
                                       mruby_notice_present: false,
                                       json_license_present: false,
                                       json_references_ruby_json: true)
  st2, err2, inv2 = run_inventory(unresolved, dir, "inventory-unresolved.json")
  mruby_components2 = inv2 ? inv2["embedded_components"].select { |c| c["component"].start_with?("mruby-regexp", "mruby-bigint") } : []
  json_component2 = inv2 ? inv2["embedded_components"].find { |c| c["component"].include?("bundled json") } : nil
  unresolved_license_ok = mruby_components2.size == 2 &&
                          mruby_components2.all? { |c| c["license"].include?("not present") &&
                                                    c["notice_status"].include?("UNRESOLVED") && c["release_blocker"] == true } &&
                          json_component2 &&
                          json_component2["license"].include?("UNRESOLVED") &&
                          json_component2["notice_status"].include?("UNRESOLVED") &&
                          json_component2["release_blocker"] == true
  no_ref = build_inventory_fixture(File.join(dir, "no-ref").tap { |d| FileUtils.mkdir_p(d) },
                                   mruby_notice_present: false,
                                   json_license_present: true,
                                   json_references_ruby_json: false,
                                   mruby_reference: false)
  st3, err3, inv3 = run_inventory(no_ref, dir, "inventory-no-ref.json")
  mruby_components3 = inv3 ? inv3["embedded_components"].select { |c| c["component"].start_with?("mruby-regexp", "mruby-bigint") } : []
  no_ref_ok = mruby_components3.size == 2 &&
              mruby_components3.all? { |c| c["release_blocker"] == true && c["notice_status"].include?("UNRESOLVED") }
  tree_only = build_inventory_fixture(File.join(dir, "tree-only").tap { |d| FileUtils.mkdir_p(d) },
                                      mruby_notice_present: true,
                                      json_license_present: false,
                                      json_references_ruby_json: true)
  st4, err4, inv4 = run_inventory(tree_only, dir, "inventory-tree-only.json")
  dtoa_component4 = inv4 && inv4["embedded_components"].find { |c| c["component"].include?("mruby fp_uscale") }
  tree_only_dtoa_ok = dtoa_component4 &&
                      dtoa_component4["license"].to_s.include?("UNRESOLVED") &&
                      dtoa_component4["notice_status"].include?("repository provenance still required") &&
                      dtoa_component4["release_blocker"] == true
  report("embedded inventory license strings follow detection booleans",
         st.success? && !st2.success? && !st3.success? && !st4.success? &&
         resolved_license_ok && unresolved_license_ok && no_ref_ok && tree_only_dtoa_ok,
         "resolved=#{resolved_license_ok} unresolved=#{unresolved_license_ok} no_ref=#{no_ref_ok} tree_only_dtoa=#{tree_only_dtoa_ok} err=#{(err4.lines.first || err3.lines.first || err2.lines.first || err.lines.first)&.strip}")
  report("embedded inventory exits nonzero when release blockers are recorded",
         !st2.success? && st2.exitstatus == 1 && inv2 &&
         inv2["status"] == "BLOCKERS_RECORDED" && !inv2["release_blockers"].empty?,
         "exit=#{st2.exitstatus} status=#{inv2 && inv2['status']}")

  build_only_inspector = inv && inv["build_only_components"] &&
                         inv["build_only_components"].any? do |component|
                           component["component"].to_s.include?("@modelcontextprotocol/inspector 2.13.0")
                         end
  report("embedded inventory build-only list includes documented inspector harness",
         build_only_inspector, "inspector=#{build_only_inspector}")

  inventories = [inv, inv2, inv3, inv4]
  unresolved_never_unblocked = inventories.all? do |doc|
    doc && doc["embedded_components"].all? do |component|
      unresolved = component["license"].to_s.include?("UNRESOLVED") ||
                   component["notice_status"].to_s.include?("UNRESOLVED")
      !unresolved || component["release_blocker"] == true
    end
  end
  table_component = inv ? inv["embedded_components"].find { |c| c["component"].start_with?("mruby packed Unicode table decoding") } : nil
  table_component2 = inv2 ? inv2["embedded_components"].find { |c| c["component"].start_with?("mruby packed Unicode table decoding") } : nil
  table_component4 = inv4 ? inv4["embedded_components"].find { |c| c["component"].start_with?("mruby packed Unicode table decoding") } : nil
  table_ok = table_component &&
             table_component["role"].to_s.include?("sp_str_cold.o") &&
             table_component["license"].include?("repository notice resolution present") &&
             table_component["notice_status"].start_with?("present") &&
             table_component["release_blocker"] == false &&
             table_component2 &&
             table_component2["notice_status"].include?("UNRESOLVED") &&
             table_component2["release_blocker"] == true &&
             table_component4 &&
             table_component4["license"].include?("UNRESOLVED") &&
             table_component4["notice_status"].include?("UNRESOLVED") &&
             table_component4["release_blocker"] == true
  inv_source = File.read(INVENTORY_RB)
  mruby_file_list = inv_source[/mruby_files = %w\[(.*?)\]/m, 1].to_s
  mruby_file_list_ok = mruby_file_list.include?("lib/mruby_shim.h") &&
                       mruby_file_list.include?("lib/sp_str_cold.c") &&
                       !mruby_file_list.include?("lib/regexp/re_spinel.c")
  report("embedded inventory tracks all documented mruby-derived components",
         table_ok && mruby_file_list_ok,
         "table=#{table_ok} file_list=#{mruby_file_list_ok}")

  shim_component = inv ? inv["embedded_components"].find { |c| c["component"].start_with?("Spinel regexp adaptation shim") } : nil
  shim_component2 = inv2 ? inv2["embedded_components"].find { |c| c["component"].start_with?("Spinel regexp adaptation shim") } : nil
  shim_ok = shim_component &&
            shim_component["role"].to_s.include?("re_spinel.o") &&
            shim_component["license"].include?("2024- Yukihiro Matsumoto") &&
            shim_component["notice_status"].start_with?("present") &&
            shim_component["release_blocker"] == false &&
            shim_component2 &&
            shim_component2["notice_status"].include?("UNRESOLVED") &&
            shim_component2["release_blocker"] == true
  report("embedded inventory separates Spinel regexp shim from mruby-derived components",
         shim_ok, "shim=#{shim_ok}")

  tree_only_mruby = inv4 ? inv4["embedded_components"].select { |c| c["component"].start_with?("mruby-regexp", "mruby-bigint", "mruby packed") } : []
  tree_only_mruby_ok = tree_only_mruby.size == 3 &&
                       tree_only_mruby.all? do |component|
                         component["license"].include?("UNRESOLVED") &&
                           component["notice_status"].include?("UNRESOLVED") &&
                           component["release_blocker"] == true
                       end
  report("embedded inventory never pairs UNRESOLVED status with an unblocked component",
         unresolved_never_unblocked && tree_only_mruby_ok,
         "unresolved_never_unblocked=#{unresolved_never_unblocked} tree_only_mruby=#{tree_only_mruby_ok}")
  report("embedded inventory does not clear mruby blockers from pinned-tree notice alone",
         tree_only_mruby_ok && inv4 &&
         inv4.dig("notice_resolution", "mruby_notice") == false &&
         inv4["status"] == "BLOCKERS_RECORDED" &&
         tree_only_mruby.all? { |c| c["release_blocker"] == true },
         "tree_only_mruby=#{tree_only_mruby_ok}")

  tampered = build_inventory_fixture(File.join(dir, "tampered-repo-license").tap { |d| FileUtils.mkdir_p(d) },
                                      mruby_notice_present: false,
                                      json_license_present: false,
                                      json_references_ruby_json: true,
                                      repo_notice_resolved: true)
  File.write(File.join(tampered[:source_root], "LICENSE-MIT"),
             "MIT License\n\nCopyright (c) 2026 TTBC\n\n" \
             "Permission is hereby granted, free of charge\n\n" \
             "THE SOFTWARE IS PROVIDED \"AS IS\"\n")
  st5, err5, inv5 = run_inventory(tampered, dir, "inventory-tampered-project.json")
  project_component5 = inv5 && inv5["embedded_components"].find { |c| c["component"].include?("aot_mcp product library") }
  project_tamper_ok = project_component5 &&
                      project_component5["license"].include?("UNRESOLVED") &&
                      project_component5["release_blocker"] == true &&
                      inv5.dig("notice_resolution", "project_license_notice") == false
  FileUtils.cp(File.join(ROOT, "LICENSE-MIT"), File.join(tampered[:source_root], "LICENSE-MIT"))
  File.write(File.join(tampered[:source_root], "licenses/mruby-MIT.txt"),
             "Copyright (c) 2010- mruby developers\nPermission is hereby granted, free of charge\n")
  st6, err6, inv6 = run_inventory(tampered, dir, "inventory-tampered-mruby.json")
  mruby_components6 = inv6 ? inv6["embedded_components"].select { |c| c["component"].start_with?("mruby-regexp", "mruby-bigint", "mruby fp_uscale", "mruby packed") } : []
  mruby_tamper_ok = mruby_components6.size == 4 &&
                    mruby_components6.all? { |c| c["release_blocker"] == true && c["notice_status"].include?("UNRESOLVED") } &&
                    inv6.dig("notice_resolution", "mruby_notice") == false &&
                    inv6.dig("notice_resolution", "spinel_notice") == true
  report("embedded inventory rejects mutated repository license texts via pinned digests",
         !st5.success? && !st6.success? && project_tamper_ok && mruby_tamper_ok &&
         inv5 && inv5["status"] == "BLOCKERS_RECORDED" &&
         inv6 && inv6["status"] == "BLOCKERS_RECORDED",
         "project=#{project_tamper_ok} mruby=#{mruby_tamper_ok} err=#{(err6.lines.first || err5.lines.first)&.strip}")

  checkout_only = build_inventory_fixture(File.join(dir, "checkout-only-notice").tap { |d| FileUtils.mkdir_p(d) },
                                          mruby_notice_present: false,
                                          json_license_present: false,
                                          json_references_ruby_json: true,
                                          repo_checkout_only: true)
  st7, err7, inv7 = run_inventory(checkout_only, dir, "inventory-checkout-only.json")
  checkout_only_ok = !st7.success? && inv7 &&
                     inv7.dig("notice_resolution", "notice_material_root") == "source-root" &&
                     inv7.dig("notice_resolution", "project_license_notice") == false &&
                     inv7.dig("notice_resolution", "mruby_notice") == false &&
                     inv7.dig("notice_resolution", "candidate_notice_files", "LICENSE-MIT").nil? &&
                     inv7["status"] == "BLOCKERS_RECORDED" &&
                     !inv7["release_blockers"].empty?
  report("embedded inventory notice clearance is bound to candidate source root, not checkout",
         checkout_only_ok, "checkout_only=#{checkout_only_ok} err=#{err7.lines.first&.strip}")

  base_args = [RUBY_BIN, INVENTORY_RB,
               "--binary", resolved[:binary],
               "--spinel-src", resolved[:src],
               "--spinel-prefix", resolved[:prefix],
               "--pins", resolved[:pins],
               "--repo-root", resolved[:repo_root]]
  missing_src_out = File.join(dir, "inventory-missing-source-root.json")
  _o, missing_src_err, missing_src_st = run_cmd({}, *base_args, "--out", missing_src_out)
  report("embedded inventory requires candidate --source-root",
         !missing_src_st.success? && missing_src_err.include?("missing --source-root"),
         missing_src_err.lines.first&.strip)
  same_root_out = File.join(dir, "inventory-same-source-root.json")
  _o, same_root_err, same_root_st = run_cmd({}, *base_args,
                                           "--source-root", resolved[:repo_root],
                                           "--out", same_root_out)
  report("embedded inventory rejects checkout path as candidate source-root",
         !same_root_st.success? && same_root_err.include?("--source-root must differ from --repo-root checkout"),
         same_root_err.lines.first&.strip)
  alias_root = File.join(dir, "repo-alias")
  File.symlink(resolved[:repo_root], alias_root)
  alias_out = File.join(dir, "inventory-alias-source-root.json")
  _o, alias_err, alias_st = run_cmd({}, *base_args,
                                     "--source-root", alias_root, "--out", alias_out)
  report("embedded inventory rejects symlink alias to checkout as candidate source-root",
         !alias_st.success? && alias_err.include?("--source-root must differ from --repo-root checkout"),
         alias_err.lines.first&.strip)

  drifted = build_inventory_fixture(File.join(dir, "drifted-candidate-notice").tap { |d| FileUtils.mkdir_p(d) },
                                    mruby_notice_present: false,
                                    json_license_present: false,
                                    json_references_ruby_json: true,
                                    repo_notice_resolved: true)
  drift_ok = true
  drift_details = []
  {
    "NOTICE" => "\nMarker-preserving candidate notice drift.\n",
    "README.txt" => "\nAll rights reserved.\nCommercial use prohibited.\n",
    "THIRD_PARTY.md" => "\nCommercial use prohibited.\n"
  }.each_with_index do |(rel, suffix), idx|
    path = File.join(drifted[:source_root], rel)
    original = File.binread(path)
    File.binwrite(path, original + suffix)
    st_d, err_d, inv_d = run_inventory(drifted, dir, "inventory-drift-#{idx}.json")
    nr = inv_d.is_a?(Hash) ? inv_d["notice_resolution"] : {}
    expected_false = case rel
                     when "NOTICE"
                       %w[project_license_notice spinel_notice mruby_notice bundled_json_notice]
                     when "README.txt"
                       %w[project_license_notice]
                     when "THIRD_PARTY.md"
                       %w[mruby_notice mruby_dtoa_provenance bundled_json_notice]
                     end
    ok_d = !st_d.success? && inv_d && inv_d["status"] == "BLOCKERS_RECORDED" &&
           !inv_d["release_blockers"].empty? &&
           expected_false.all? { |key| nr[key] == false }
    drift_ok &&= ok_d
    drift_details << "#{rel}=#{ok_d}"
    File.binwrite(path, original)
  end
  report("embedded inventory rejects marker-preserving candidate notice drift",
         drift_ok, drift_details.join(" " ))
  FileUtils.mv(File.join(drifted[:source_root], "licenses"),
               File.join(drifted[:source_root], "licenses-original"))
  File.symlink(File.join(drifted[:repo_root], "licenses"),
               File.join(drifted[:source_root], "licenses"))
  st_sp, err_sp, inv_sp = run_inventory(drifted, dir, "inventory-symlink-parent.json")
  nr_sp = inv_sp.is_a?(Hash) ? inv_sp["notice_resolution"] : {}
  symlink_parent_ok = !st_sp.success? && inv_sp &&
                      inv_sp["status"] == "BLOCKERS_RECORDED" &&
                      !inv_sp["release_blockers"].empty? &&
                      %w[spinel_notice mruby_notice mruby_dtoa_provenance
                         bundled_json_notice].all? { |k| nr_sp[k] == false } &&
                      nr_sp["project_license_notice"] == true &&
                      nr_sp.dig("candidate_notice_files", "licenses/mruby-MIT.txt").nil?
  report("embedded inventory rejects symlinked parent directories in candidate notice materials",
         symlink_parent_ok, "symlink_parent=#{symlink_parent_ok} err=#{err_sp.lines.first&.strip}")

  no_mruby = build_inventory_fixture(File.join(dir, "no-mruby-files").tap { |d| FileUtils.mkdir_p(d) },
                                     mruby_notice_present: false,
                                     json_license_present: false,
                                     json_references_ruby_json: true,
                                     repo_notice_resolved: true,
                                     mruby_files_present: false)
  st_nm, err_nm, inv_nm = run_inventory(no_mruby, dir, "inventory-no-mruby-files.json")
  nm_component = inv_nm && inv_nm["embedded_components"].find { |c| c["component"].start_with?("mruby-regexp") }
  no_mruby_ok = !st_nm.success? && inv_nm && nm_component &&
                nm_component["release_blocker"] == true &&
                nm_component["notice_status"].include?("UNRESOLVED") &&
                inv_nm.dig("notice_resolution", "mruby_notice") == false &&
                inv_nm.dig("notice_resolution", "mruby_dtoa_provenance") == false &&
                inv_nm["status"] == "BLOCKERS_RECORDED" &&
                !inv_nm["release_blockers"].empty?
  report("embedded inventory does not resolve mruby notice without pinned mruby files",
         no_mruby_ok, "no_mruby=#{no_mruby_ok} err=#{err_nm.lines.first&.strip}")

  partial_mruby = build_inventory_fixture(File.join(dir, "partial-mruby-files").tap { |d| FileUtils.mkdir_p(d) },
                                          mruby_notice_present: false,
                                          json_license_present: false,
                                          json_references_ruby_json: true,
                                          repo_notice_resolved: true,
                                          mruby_files_present: :partial)
  st_pm, err_pm, inv_pm = run_inventory(partial_mruby, dir, "inventory-partial-mruby-files.json")
  pm_component = inv_pm && inv_pm["embedded_components"].find { |c| c["component"].start_with?("mruby-regexp") }
  pm_dtoa = inv_pm && inv_pm["embedded_components"].find { |c| c["component"].include?("mruby fp_uscale") }
  partial_mruby_ok = !st_pm.success? && inv_pm && pm_component && pm_dtoa &&
                     pm_component["release_blocker"] == true &&
                     pm_component["license"].include?("incomplete") &&
                     pm_component["notice_status"].include?("incomplete") &&
                     pm_dtoa["release_blocker"] == true &&
                     pm_dtoa["license"].include?("incomplete") &&
                     pm_dtoa["notice_status"].include?("incomplete") &&
                     !pm_dtoa["license"].include?("mruby notice present in pinned tree") &&
                     pm_component["notice_status"].include?("UNRESOLVED") &&
                     inv_pm.dig("notice_resolution", "mruby_notice") == false &&
                     inv_pm.dig("notice_resolution", "mruby_dtoa_provenance") == false &&
                     inv_pm["status"] == "BLOCKERS_RECORDED" &&
                     !inv_pm["release_blockers"].empty?
  report("embedded inventory does not resolve mruby notice from partial pinned mruby files",
         partial_mruby_ok, "partial_mruby=#{partial_mruby_ok} err=#{err_pm.lines.first&.strip}")

  fake_nm_dir = File.join(dir, "fake-nm-bin")
  FileUtils.mkdir_p(fake_nm_dir)
  File.write(File.join(fake_nm_dir, "nm"),
             "#!/bin/sh\necho 'nm: unrecognized file format' >&2\nexit 1\n")
  FileUtils.chmod(0o755, File.join(fake_nm_dir, "nm"))
  fail_out = File.join(dir, "inventory-nm-failure.json")
  fail_env = {
    "FAKE_SPINEL_LOG" => resolved[:log],
    "FAKE_SPINEL_PIN" => resolved[:commit],
    "FAKE_SPINEL_PREFIX" => resolved[:prefix],
    "FAKE_SPINEL_SRC" => resolved[:src],
    "FAKE_SPINEL_SOURCE_ROOT" => resolved[:source_root],
    "PATH" => "#{fake_nm_dir}:#{ENV['PATH']}"
  }
  _o, fail_err, fail_st = run_cmd(
    fail_env, RUBY_BIN, INVENTORY_RB,
    "--binary", resolved[:binary],
    "--spinel-src", resolved[:src],
    "--spinel-prefix", resolved[:prefix],
    "--pins", resolved[:pins],
    "--repo-root", resolved[:repo_root],
    "--source-root", resolved[:source_root],
    "--out", fail_out
  )
  report("embedded inventory fails closed on symbol inspection failure",
         !fail_st.success? && fail_err.include?("symbol inspection failed"),
         "exit=#{fail_st.exitstatus} err=#{fail_err.lines.first&.strip}")
end

Dir.mktmpdir("clean-runtime-stale") do |dir|
  stale_names = %w[clean-runtime-details.json clean-runtime-client.json
                   clean-runtime-inspect.log clean-runtime-negative-controls.log
                   embedded-inventory.json]

  seed_stale = lambda do |out_dir, report_path|
    FileUtils.mkdir_p(out_dir)
    (stale_names.map { |n| File.join(out_dir, n) } + [report_path]).each { |p| File.write(p, "stale\n") }
  end
  stale_gone = lambda do |out_dir, report_path|
    (stale_names.map { |n| File.join(out_dir, n) } + [report_path]).none? { |p| File.exist?(p) }
  end

  out_missing = File.join(dir, "out-missing")
  report_missing = File.join(dir, "gate-missing.json")
  seed_stale.call(out_missing, report_missing)
  _o, err_missing, st_missing = run_cmd({}, "bash", GATE_SH,
                                        File.join(dir, "#{PKG_NAME}.tar.gz"),
                                        "--out", out_missing, "--report", report_missing)
  missing_ok = !st_missing.success? && stale_gone.call(out_missing, report_missing)

  sym_dir = File.join(dir, "symlink-run")
  FileUtils.mkdir_p(sym_dir)
  sym_tar = fabricate_tarball(sym_dir, symlink_binary: true)
  out_sym = File.join(dir, "out-symlink")
  report_sym = File.join(dir, "gate-symlink.json")
  seed_stale.call(out_sym, report_sym)
  _o, err_sym, st_sym = run_cmd({}, "bash", GATE_SH, sym_tar,
                                "--out", out_sym, "--report", report_sym)
  sym_ok = !st_sym.success? && err_sym.include?("unsafe archive member") &&
           stale_gone.call(out_sym, report_sym)

  fake_repo = File.join(dir, "fake-repo")
  FileUtils.mkdir_p(File.join(fake_repo, "tools"))
  marker = File.join(dir, "fake-gate-args.txt")
  File.write(File.join(fake_repo, "tools/clean_runtime_gate.rb"),
             "File.write(#{marker.inspect}, ARGV.join(\"\\n\"))\n")
  source_root = File.join(dir, "candidate-source")
  [File.join(source_root, "lib"), File.join(source_root, "examples"),
   File.join(source_root, "bin")].each { |d| FileUtils.mkdir_p(d) }
  File.write(File.join(source_root, "lib/aot_mcp.rb"), "# x\n")
  File.write(File.join(source_root, "examples/stdio_server.rb"), "# x\n")
  File.write(File.join(source_root, "bin/mcp-example-server"), "binary\n")
  tar_env = File.join(dir, "env-candidate.tar.gz")
  File.write(tar_env, "tar\n")
  pins_env = File.join(dir, "env-pins.json")
  File.write(pins_env, "{}\n")
  tree_sha = tree_digest_ruby(source_root)
  env = {
    "DIST_REPO_ROOT" => fake_repo,
    "DIST_TARBALL" => tar_env,
    "DIST_BINARY" => File.join(source_root, "bin/mcp-example-server"),
    "DIST_TARBALL_SHA256" => "a" * 64,
    "DIST_BINARY_SHA256" => "b" * 64,
    "DIST_SOURCE_TREE_SHA256" => tree_sha,
    "DIST_SOURCE_GIT_COMMIT" => "c" * 40,
    "DIST_VERSION" => "0.0.0",
    "DIST_PLATFORM_SYSTEM" => "Darwin",
    "DIST_PLATFORM_MACHINE" => "arm64",
    "DIST_PINS_FILE" => pins_env,
    "DIST_OUT_DIR" => File.join(dir, "out-env"),
    "DIST_GATE_REPORT" => File.join(dir, "gate-env.json"),
    "SPINEL_SRC" => File.join(dir, "unused-spinel-src"),
    "SPINEL_PREFIX" => File.join(dir, "unused-spinel-prefix"),
    "RUBY" => RUBY_BIN
  }
  seed_stale.call(env["DIST_OUT_DIR"], env["DIST_GATE_REPORT"])
  _o, err_env, st_env = run_cmd(env.merge("DIST_SOURCE_TREE_SHA256" => "0" * 64),
                                "bash", GATE_SH, "--from-env")
  env_mismatch_ok = !st_env.success? && err_env.include?("candidate source tree SHA256") &&
                    !File.exist?(marker) && stale_gone.call(env["DIST_OUT_DIR"], env["DIST_GATE_REPORT"])

  seed_stale.call(env["DIST_OUT_DIR"], env["DIST_GATE_REPORT"])
  _o, err_env2, st_env2 = run_cmd(env, "bash", GATE_SH, "--from-env")
  args_text = File.file?(marker) ? File.read(marker) : ""
  env_wire_ok = st_env2.success? &&
                args_text.include?("--source-root\n#{File.realpath(source_root)}") &&
                args_text.include?("--repo-root\n#{File.realpath(fake_repo)}")

  out_usage = File.join(dir, "out-usage")
  report_usage = File.join(dir, "gate-usage.json")
  seed_stale.call(out_usage, report_usage)
  _o, _err_usage, st_usage = run_cmd({}, "bash", GATE_SH,
                                     File.join(dir, "#{PKG_NAME}.tar.gz"),
                                     "--out", out_usage, "--report", report_usage,
                                     "--bogus")
  usage_ok = !st_usage.success? && stale_gone.call(out_usage, report_usage)

  out_env_usage = File.join(dir, "out-env-usage")
  report_env_usage = File.join(dir, "gate-env-usage.json")
  seed_stale.call(out_env_usage, report_env_usage)
  _o, _err_env_usage, st_env_usage = run_cmd(
    { "DIST_REPO_ROOT" => nil,
      "DIST_OUT_DIR" => out_env_usage, "DIST_GATE_REPORT" => report_env_usage,
      "RUBY" => RUBY_BIN },
    "bash", GATE_SH, "--from-env"
  )
  env_usage_ok = !st_env_usage.success? && stale_gone.call(out_env_usage, report_env_usage)

  # from-env usage error with absolute CLI --out/--report (no DIST_REPO_ROOT)
  out_cli_usage = File.join(dir, "out-cli-usage")
  report_cli_usage = File.join(dir, "gate-cli-usage.json")
  seed_stale.call(out_cli_usage, report_cli_usage)
  _o, _err_cli_usage, st_cli_usage = run_cmd(
    { "RUBY" => RUBY_BIN }, "bash", GATE_SH, "--from-env",
    "--out", out_cli_usage, "--report", report_cli_usage, "--bogus"
  )
  cli_usage_ok = !st_cli_usage.success? && stale_gone.call(out_cli_usage, report_cli_usage)

  # nonexistent DIST_REPO_ROOT with absolute DIST_OUT_DIR/DIST_GATE_REPORT
  out_bad_root = File.join(dir, "out-bad-root")
  report_bad_root = File.join(dir, "gate-bad-root.json")
  seed_stale.call(out_bad_root, report_bad_root)
  _o, err_bad_root, st_bad_root = run_cmd(
    { "DIST_REPO_ROOT" => File.join(dir, "no-such-repo"),
      "DIST_OUT_DIR" => out_bad_root, "DIST_GATE_REPORT" => report_bad_root,
      "RUBY" => RUBY_BIN },
    "bash", GATE_SH, "--from-env"
  )
  bad_root_ok = !st_bad_root.success? && err_bad_root.include?("DIST_REPO_ROOT is not a directory") &&
                stale_gone.call(out_bad_root, report_bad_root)

  # DIST_REPO_ROOT set + relative DIST_OUT_DIR/DIST_GATE_REPORT + usage error
  rel_out = File.join(fake_repo, "rel-out")
  rel_report = File.join(rel_out, "gate.json")
  seed_stale.call(rel_out, rel_report)
  _o, _err_rel, st_rel = run_cmd(
    { "DIST_REPO_ROOT" => fake_repo, "DIST_OUT_DIR" => "rel-out",
      "DIST_GATE_REPORT" => "rel-out/gate.json", "RUBY" => RUBY_BIN },
    "bash", GATE_SH, "--from-env", "--bogus"
  )
  rel_usage_ok = !st_rel.success? && stale_gone.call(rel_out, rel_report)

  # DIST_REPO_ROOT set + relative CLI --out/--report + usage error
  rel_cli_out = File.join(fake_repo, "rel-cli-out")
  rel_cli_report = File.join(rel_cli_out, "gate.json")
  seed_stale.call(rel_cli_out, rel_cli_report)
  _o, _err_rel_cli, st_rel_cli = run_cmd(
    { "DIST_REPO_ROOT" => fake_repo, "RUBY" => RUBY_BIN },
    "bash", GATE_SH, "--from-env", "--out", "rel-cli-out",
    "--report", "rel-cli-out/gate.json", "--bogus"
  )
  rel_cli_usage_ok = !st_rel_cli.success? && stale_gone.call(rel_cli_out, rel_cli_report)

  # zero arguments under bash 3.2 + set -u: usage exit 2, default stale cleared.
  # Run a copy of the wrapper in an isolated fake repo so the default out_dir
  # never touches ROOT/.tmp/clean-runtime (which may be the active gate's own
  # output directory when this test runs inside a gate invocation).
  zero_repo = File.join(dir, "zero-repo")
  FileUtils.mkdir_p(File.join(zero_repo, "tools"))
  FileUtils.cp(GATE_SH, File.join(zero_repo, "tools/clean_runtime_gate.sh"))
  FileUtils.cp(File.join(ROOT, "tools/dist_layout.sh"), File.join(zero_repo, "tools/dist_layout.sh"))
  zero_gate = File.join(zero_repo, "tools/clean_runtime_gate.sh")
  default_out = File.join(zero_repo, ".tmp/clean-runtime")
  default_report = File.join(default_out, "gate-clean-runtime.json")
  seed_stale.call(default_out, default_report)
  _o, err_zero, st_zero = run_cmd({}, "bash", zero_gate)
  zero_ok = st_zero.exitstatus == 2 && err_zero.include?("usage: clean_runtime_gate.sh") &&
            stale_gone.call(default_out, default_report)

  report("stale clean-runtime gate outputs are removed on rejected runs",
         missing_ok && sym_ok && env_mismatch_ok && env_wire_ok && usage_ok && env_usage_ok &&
         cli_usage_ok && bad_root_ok && rel_usage_ok && rel_cli_usage_ok && zero_ok,
         "missing=#{missing_ok} symlink=#{sym_ok} env_mismatch=#{env_mismatch_ok} env_wire=#{env_wire_ok} usage=#{usage_ok} env_usage=#{env_usage_ok} cli_usage=#{cli_usage_ok} bad_root=#{bad_root_ok} rel_usage=#{rel_usage_ok} rel_cli_usage=#{rel_cli_usage_ok} zero=#{zero_ok} err=#{[err_env, err_env2, err_zero].map { |e| e.lines.first.to_s.strip }.reject(&:empty?).join(' | ')}")
end

begin
  results_doc = File.read(File.join(ROOT, "docs/results/2026-12-23-clean-runtime-provenance.md"))
  inv_doc = File.read(File.join(ROOT, "docs/embedded-component-inventory.md"))
  base = File.join(ROOT, "docs/results/2026-12-23-clean-runtime-provenance")
  linux_json = JSON.parse(File.read(File.join(base, "linux-embedded-inventory.json")))
  macos_json = JSON.parse(File.read(File.join(base, "embedded-inventory.json")))
  macos15_json = JSON.parse(File.read(File.join(base, "macos15-embedded-inventory.json")))
  rows = results_doc.lines.select { |l| l.start_with?("| `embedded-component-inventory` |") }
  linux_row = rows.find { |l| l.include?("stripped binary:") }
  local_row = rows.find { |l| l.include?("42 runtime archive members") }
  macos15_row = rows.find { |l| l.include?("unstripped binary:") }
  linux_count = linux_json["runtime_archive"]["members"].size
  local_count = macos_json["runtime_archive"]["members"].size
  macos15_count = macos15_json["runtime_archive"]["members"].size
  member_ok = linux_count == 41 && local_count == 42 && macos15_count == 42 &&
              linux_row && linux_row.include?("#{linux_count} runtime archive members") &&
              !linux_row.include?("42 runtime archive members") &&
              local_row && local_row.include?("#{local_count} runtime archive members") &&
              macos15_row && macos15_row.include?("#{macos15_count} runtime members")
  report("recorded runtime member counts in results doc match JSON artifacts",
         member_ok, "linux=#{linux_count} local=#{local_count} macos15=#{macos15_count}")
  m3_dir = File.join(ROOT, "docs/results/2026-12-23-m3-readiness")
  m3_runtime_counts = %w[local macos15 linux].map do |leg|
    inv = JSON.parse(File.read(File.join(m3_dir, leg, "embedded-inventory.json")))
    det = JSON.parse(File.read(File.join(m3_dir, leg, "clean-runtime-details.json")))
    members = inv["runtime_archive"]["members"]
    expected = members.count { |m| m.end_with?(".o") }
    actual = det.dig("checks", "embedded-component-inventory", "runtime_objects")
    [leg, actual, expected, members.size]
  end
  m3_runtime_ok = CleanRuntime.runtime_object_count(
    { "runtime_archive" => { "members" => ["__.SYMDEF SORTED", "a.o", "b.o"] } }
  ) == 2 && m3_runtime_counts.all? { |_leg, actual, expected, _total| actual == expected && actual == 41 }
  report("M3-G runtime_objects counts object members, not archive index entries",
         m3_runtime_ok,
         m3_runtime_counts.map { |leg, actual, expected, total| "#{leg}=#{actual}/#{expected}(members=#{total})" }.join(" "))
  local_has_resolved = macos_json["linked_package_objects"].all? { |o| o.key?("resolved_path") }
  linux_has_resolved = linux_json["linked_package_objects"].all? { |o| o.key?("resolved_path") }
  macos15_has_resolved = macos15_json["linked_package_objects"].all? { |o| o.key?("resolved_path") }
  local_manifest = JSON.parse(File.read(File.join(base, "verification-manifest.json")))
  linux_manifest = JSON.parse(File.read(File.join(base, "linux-verification-manifest.json")))
  macos15_manifest = JSON.parse(File.read(File.join(base, "macos15-verification-manifest.json")))
  local_short = local_manifest["source_git_commit"][0, 7]
  linux_short = linux_manifest["source_git_commit"][0, 7]
  macos15_short = macos15_manifest["source_git_commit"][0, 7]
  provenance_ok = local_has_resolved && linux_has_resolved && macos15_has_resolved &&
                  local_short == linux_short && local_short == macos15_short &&
                  results_doc.include?("from the `#{local_short}` candidates and record each linked package") &&
                  inv_doc.include?("from the `#{local_short}` candidates and record each linked package") &&
                  results_doc.include?("Observations (macOS arm64, local, source `#{local_short}`)") &&
                  results_doc.include?("Observations (Linux x86-64, CI run") &&
                  results_doc.include?("source `#{linux_short}`)") &&
                  results_doc.include?("Observations (macOS 15 arm64, CI run") &&
                  results_doc.include?("source `#{macos15_short}`)")
  blocker_ok = inv_doc.include?("five component-level") &&
               inv_doc.include?("embedded_build_path_metadata") &&
               inv_doc.include?("resolved_path") &&
               results_doc.include?("five component-level") &&
               results_doc.include?("embedded_build_path_metadata") &&
               results_doc.include?("resolved_path") &&
               macos_json["release_blockers"].size == 5 &&
               linux_json["release_blockers"].size == 5 &&
               macos15_json["release_blockers"].size == 5 &&
               provenance_ok
  report("documented release blockers match machine inventory structure",
         blocker_ok, "blockers=#{macos_json['release_blockers'].size} provenance=#{provenance_ok}")
rescue StandardError => e
  report("recorded runtime member counts in results doc match JSON artifacts", false, e.message)
  report("documented release blockers match machine inventory structure", false, e.message)
end

if FAILED.empty?
  puts "clean_runtime_test: PASS"
  exit 0
else
  puts "clean_runtime_test: FAIL (#{FAILED.size} control(s))"
  exit 1
end
