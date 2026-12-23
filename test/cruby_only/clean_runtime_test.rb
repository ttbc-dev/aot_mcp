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
#
# Prints "clean_runtime_test: PASS" and exits 0 only when every control
# holds.

require "fileutils"
require "open3"
require "rbconfig"
require "shellwords"
require "tmpdir"
require_relative "../../tools/clean_runtime_lib"

ROOT = File.expand_path("../..", __dir__)
FAILED = []
RUBY_BIN = RbConfig.ruby
INSPECT = File.join(ROOT, "tools/inspect_package.sh")

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_cmd(env, *cmd, chdir: ROOT, stdin_data: "")
  out, err, status = Open3.capture3(env, *cmd, chdir: chdir, stdin_data: stdin_data)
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

def fabricate_tarball(dir, binary_body: :from, binary_path: nil, missing_binary: false, symlink_binary: false)
  pkg = File.join(dir, PKG_NAME)
  FileUtils.mkdir_p(File.join(pkg, "bin"))
  FileUtils.mkdir_p(File.join(pkg, "lib/ruby_mcp"))
  FileUtils.mkdir_p(File.join(pkg, "examples/stdio_server/tools"))
  File.write(File.join(pkg, "lib/ruby_mcp.rb"), "# stub\n")
  File.write(File.join(pkg, "lib/ruby_mcp/version.rb"), "module RubyMCP\n  VERSION = \"0.0.0\"\nend\n")
  File.write(File.join(pkg, "examples/stdio_server.rb"), "# stub\n")
  File.write(File.join(pkg, "examples/session.jsonl"), "{}\n")
  File.write(File.join(pkg, "README.txt"), "readme\n")
  File.write(File.join(pkg, "NOTICE.txt"), "ALL RIGHTS RESERVED\n")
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
  File.write(fixture, "#!/bin/sh\n#{cat_bin} lib/ruby_mcp/version.rb >/dev/null 2>&1 || exit 3\n" \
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

if FAILED.empty?
  puts "clean_runtime_test: PASS"
  exit 0
else
  puts "clean_runtime_test: FAIL (#{FAILED.size} control(s))"
  exit 1
end
