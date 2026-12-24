#!/usr/bin/env ruby
# frozen_string_literal: true

# Native product-test gate (issue #24): compile and run every product
# test entry point (the same test/**/*_test.rb set the CRuby runner
# executes, per tools/test_discovery.rb) under the resolved pinned
# Spinel. Per-entry status, bounded compile and run waits, fresh
# outputs, honest NOT RUN.
#
#   ruby tools/native_test.rb [--require] [--spinel PATH] [--root DIR]
#                             [--out DIR] [--report PATH] [--self-test]
#
#   SPINEL                        compiler override — an explicit path,
#                                 a relative path, or a PATH-searchable
#                                 bare name (same contract as the
#                                 Makefile's SPINEL=). Default: the pin
#                                 resolved by tools/spinel_pin.sh --bin.
#   NATIVE_TEST_COMPILE_DEADLINE  per-entry compile seconds (def: 300)
#   NATIVE_TEST_RUN_DEADLINE      per-entry run seconds (default: 30)
#
# Local/optional mode: an absent compiler prints NOT RUN and exits 0 —
# absence is recorded, never faked. --require (CI/manual required mode)
# turns absence into exit 1 so a green checkmark can never hide a leg
# that did not run. Zero discovered entries is a failure in every mode.
#
# An entry PASSes only when the fresh binary exits 0 AND prints its
# "<name>: PASS" sentinel — the process status is checked, never the
# sentinel alone.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require_relative "test_discovery"
require_relative "bounded_run"

module NativeTest
  ROOT = File.expand_path("..", __dir__)

  # Resolve the compiler: --spinel flag > $SPINEL > the pinned install
  # from tools/spinel_pin.sh (docs/pins/toolchain.json is the source of
  # truth — the ambient PATH spinel is never used implicitly).
  def self.resolve_spinel(explicit, root)
    choice = explicit && !explicit.empty? ? explicit : ENV["SPINEL"]
    return choice if choice && !choice.empty?

    out, status = Open3.capture2e(File.join(root, "tools/spinel_pin.sh"), "--bin")
    status.success? ? out.strip : nil
  end

  # The Makefile's availability contract: executable path, or a bare
  # name resolvable on PATH.
  def self.available?(spinel)
    return false if spinel.nil? || spinel.empty?
    return File.executable?(spinel) if spinel.include?("/")

    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
      .any? { |dir| File.executable?(File.join(dir, spinel)) }
  end

  def self.system_name
    @system_name ||= `uname -s`.strip
  end

  def self.machine
    @machine ||= `uname -m`.strip
  end

  def self.git_commit(root)
    out, status = Open3.capture2e("git", "-C", root, "rev-parse", "HEAD")
    status.success? ? out.strip : ""
  rescue SystemCallError
    ""
  end

  # Candidate source-tree closure exactly as packaged by tools/package.sh:
  # lib/** unchanged, examples/stdio_server.rb and
  # examples/stdio_server/tools/*.rb unchanged, and
  # examples/stdio_server/session.jsonl staged at examples/session.jsonl
  # (examples/README.md and other repo-only example docs are not part of
  # the packaged source closure). Same sorted "sha256  path" listing
  # hashed again as tools/dist_verify.sh tree_digest and
  # tools/package.sh source_tree_sha; this makes the native-test report
  # comparable to the candidate artifact source_tree_sha256.
  def self.source_tree_pairs(root)
    pairs = []
    lib_files = Dir.chdir(root) do
      Dir.glob("lib/**/*", File::FNM_DOTMATCH)
         .select { |f| File.lstat(f).file? rescue false }
         .sort
    end
    lib_files.each { |rel| pairs << [rel, rel] }
    pairs << ["examples/stdio_server.rb", "examples/stdio_server.rb"] if File.file?(File.join(root, "examples/stdio_server.rb"))
    tools = Dir.chdir(root) { Dir.glob("examples/stdio_server/tools/*.rb").sort }
    tools.each do |rel|
      pairs << [rel, rel] if File.file?(File.join(root, rel))
    end
    session = "examples/stdio_server/session.jsonl"
    if File.file?(File.join(root, session))
      pairs << ["examples/session.jsonl", session]
    end
    pairs.sort_by { |packaged, _source| packaged }
  end

  def self.source_tree_sha256(root)
    listing = source_tree_pairs(root).map do |packaged, source|
      "#{Digest::SHA256.file(File.join(root, source)).hexdigest}  #{packaged}\n"
    end.join
    Digest::SHA256.hexdigest(listing)
  end

  def self.pins_for(root)
    require_relative "dist_candidate_check"
    DistCandidate.expected_pins(File.join(root, "docs/pins/toolchain.json"))
  rescue StandardError
    nil
  end

  def self.write_report(path, root, result, compiler_version, entries_count)
    FileUtils.mkdir_p(File.dirname(path))
    doc = {
      "schema" => "ruby-mcp-native-test-report/1",
      "kind" => "gate",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "status" => result[:verdict],
      "verdict" => result[:verdict],
      "platform" => { "system" => system_name, "machine" => machine },
      "pins" => pins_for(root),
      "source_git_commit" => git_commit(root),
      "source_tree_sha256" => source_tree_sha256(root),
      "compiler" => { "version" => compiler_version.to_s },
      "entries_discovered" => entries_count,
      "cases" => result[:cases] || {},
      "failures" => (result[:cases] || {}).select { |_entry, status| status != "PASS" }.keys.sort,
      "exit_status" => result[:exit]
    }
    tmp = "#{path}.tmp"
    File.write(tmp, JSON.pretty_generate(doc) + "\n")
    File.rename(tmp, path)
    true
  rescue SystemCallError, JSON::GeneratorError => e
    warn "native product tests: FAIL - cannot write report #{path}: #{e.message}"
    false
  end

  def self.finish(result, root, report, compiler_version, entries_count)
    if report && !write_report(report, root, result, compiler_version, entries_count)
      result[:exit] = 1
    end
    result
  end

  # Returns { verdict: "PASS"|"FAIL"|"NOT RUN", exit:, cases: }.
  def self.run(root:, spinel:, outdir:, compile_deadline:, run_deadline:, require:, report: nil)
    FileUtils.mkdir_p(outdir)
    puts "platform: #{RUBY_PLATFORM} (#{`uname -sm`.strip})"

    # Discovery runs before the compiler check: zero discovered entries
    # is a failure in every mode and must never hide behind a NOT RUN
    # for an absent toolchain (same ordering as tools/product_test.rb).
    entries = TestDiscovery.entries(root)
    excluded = TestDiscovery.excluded(root)
    puts "native product tests: #{entries.size} entr#{entries.size == 1 ? "y" : "ies"} discovered" \
         "#{excluded.empty? ? "" : " (#{excluded.size} cruby_only excluded)"}"
    if entries.empty?
      puts "native product tests: FAIL - no product test entries discovered under #{root}/test"
      return finish({ verdict: "FAIL", exit: 1, cases: {} }, root, report, nil, 0)
    end

    unless available?(spinel)
      puts "native product tests: NOT RUN - #{spinel || "unresolved pin"} absent"
      return finish({ verdict: "NOT RUN", exit: require ? 1 : 0, cases: {} },
                    root, report, nil, entries.size)
    end
    version_out, _ = Open3.capture2e(spinel, "--version")
    compiler_version = version_out.strip.empty? ? spinel : version_out.strip
    puts "spinel: #{compiler_version}"
    puts "compiler path: #{spinel}"

    cases = {}
    entries.each do |entry|
      # Per-entry artifacts derive from the repo-relative entry path —
      # a basename alone collides when two directories carry the same
      # test name and the rm_f below would delete the earlier entry's
      # evidence (tools/test_discovery.rb#key).
      key = TestDiscovery.key(entry)
      bin = File.join(outdir, key)
      compile_log = "#{bin}.compile.log"
      run_log = "#{bin}.run.log"
      FileUtils.mkdir_p(File.dirname(bin))
      # Fresh outputs only: a binary or log left by an earlier run is
      # deleted before compile, so compile success followed by a
      # missing executable can never be satisfied by a stale artifact.
      FileUtils.rm_f([bin, compile_log, run_log])

      compile = BoundedRun.run(
        [spinel, File.join(root, entry), "-I", File.join(root, "lib"), "-o", bin],
        log: compile_log, deadline: compile_deadline, chdir: root)
      status, detail =
        if compile.timed_out && compile.status.signaled?
          ["COMPILE-TIMEOUT", " (deadline #{compile_deadline}s exceeded)"]
        elsif !compile.status.success?
          ["COMPILE-FAIL", nil]
        elsif !File.executable?(bin)
          ["FAIL", " (compile reported success but produced no binary)"]
        else
          run_one(bin, run_log, run_deadline, entry, root)
        end
      cases[entry] = status
      log = compile_log
      log = run_log if File.exist?(run_log)
      puts "#{entry}: #{status}#{detail} (log #{relative(log, root)})"
    end

    fails = cases.count { |_e, s| s != "PASS" }
    puts "native product tests: #{cases.size - fails} PASS / #{fails} FAIL"
    result = { verdict: fails.zero? ? "PASS" : "FAIL", exit: fails.zero? ? 0 : 1, cases: cases }
    finish(result, root, report, compiler_version, entries.size)
  end

  # Run the fresh binary from the repo root — the same cwd convention
  # `make native-probes` uses — so a test's relative paths resolve the
  # same way under both runtimes.
  def self.run_one(bin, run_log, run_deadline, entry, root)
    result = BoundedRun.run([bin], log: run_log, deadline: run_deadline,
                                  chdir: root)
    if result.timed_out && result.status.signaled?
      ["RUN-TIMEOUT", " (deadline #{run_deadline}s exceeded)"]
    elsif !result.status.success?
      ["FAIL", " (ran, exit #{result.status.exitstatus || result.status.termsig})"]
    elsif !TestDiscovery.sentinel_printed?(entry, File.read(run_log))
      ["FAIL", " (exit 0 but missing \"#{TestDiscovery.sentinel(entry)}\" sentinel)"]
    else
      ["PASS", nil]
    end
  end

  def self.relative(path, root)
    path.start_with?("#{root}/") ? path[root.size + 1..] : path
  end

  # Harness self-test: a fabricated compiler honours the same argv
  # shape (src -I lib -o out) and emits fake "binaries" keyed by marker
  # comments in the fixture source. Exercises every failure mode of the
  # gate — including the ones a green run can hide — without needing
  # the real toolchain.
  def self.self_test
    require "tmpdir"

    pass = 0
    fail_count = 0
    report = lambda do |ok, label|
      puts "  #{ok ? "ok  " : "FAIL"} #{label}"
      ok ? pass += 1 : fail_count += 1
    end

    Dir.mktmpdir("native-test-selftest") do |st|
      root = File.join(st, "root")
      outdir = File.join(st, "out")
      fake = File.join(st, "fake-spinel")
      FileUtils.mkdir_p(File.join(root, "docs", "pins"))
      FileUtils.cp(File.join(ROOT, "docs", "pins", "toolchain.json"),
                   File.join(root, "docs", "pins", "toolchain.json"))

      File.write(fake, <<~SH)
        #!/bin/sh
        [ "${1:-}" = "--version" ] && { echo "fake-spinel 0.0.0 (self-test)"; exit 0; }
        src=""; out=""
        while [ $# -gt 0 ]; do
          case "$1" in
            -o) out=$2; shift 2 ;;
            -I) shift 2 ;;
            *) [ -z "$src" ] && src=$1; shift ;;
          esac
        done
        mode=$(sed -n 's/^# fake-compile: //p' "$src" | head -n 1)
        run_mode=$(sed -n 's/^# fake-run: //p' "$src" | head -n 1)
        name=$(basename "$src" .rb)
        sentinel=$(printf '%s' "$name" | sed 's/_test$//')
        case "$mode" in
          fail) echo "fake-spinel: forced compile failure" >&2; exit 1 ;;
          no-output) exit 0 ;;
          hang) exec sleep 30 ;;
          emit)
            case "$run_mode" in
              pass) printf '#!/bin/sh\\necho "%s: PASS"\\n' "$sentinel" > "$out" ;;
              substring) printf '#!/bin/sh\\necho "note: %s: PASS"\\n' "$sentinel" > "$out" ;;
              fail) printf '#!/bin/sh\\nexit 3\\n' > "$out" ;;
              nosentinel) printf '#!/bin/sh\\nexit 0\\n' > "$out" ;;
              sentinel-nonzero) printf '#!/bin/sh\\necho "%s: PASS"\\nexit 1\\n' "$sentinel" > "$out" ;;
              hang) printf '#!/bin/sh\\nexec sleep 30\\n' > "$out" ;;
              hang-spawn) printf '#!/bin/sh\\nsleep 2 && touch "$0.descendant" &\\nexec sleep 30\\n' > "$out" ;;
              *) echo "fake-spinel: unknown run mode" >&2; exit 2 ;;
            esac
            chmod +x "$out" ;;
          *) echo "fake-spinel: unknown compile mode '$mode'" >&2; exit 2 ;;
        esac
      SH
      File.chmod(0o755, fake)

      write = lambda do |rel, body|
        path = File.join(root, rel)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, body)
        rel
      end
      clear = -> { FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb"))) }

      run = lambda do |**kw|
        run(root: root, spinel: fake, outdir: outdir,
            compile_deadline: kw.fetch(:compile_deadline, 5),
            run_deadline: kw.fetch(:run_deadline, 5),
            require: kw.fetch(:require, false))
      end

      entry = write.call("test/ok_test.rb", "# fake-compile: emit\n# fake-run: pass\n")
      r = run.call
      report.call(r[:verdict] == "PASS" && r[:cases][entry] == "PASS" && r[:exit].zero?,
                  "compile+run conformant entry -> PASS, exit 0")

      clear.call
      entry = write.call("test/bad_test.rb", "# fake-compile: emit\n# fake-run: fail\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL" && r[:exit] == 1,
                  "nonzero binary -> FAIL, exit nonzero")

      clear.call
      entry = write.call("test/silent_test.rb", "# fake-compile: emit\n# fake-run: nosentinel\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "exit 0 without sentinel -> FAIL")

      clear.call
      entry = write.call("test/fuzzy_test.rb", "# fake-compile: emit\n# fake-run: substring\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "sentinel inside another line (substring only) -> FAIL")

      clear.call
      entry = write.call("test/sentinel_crash_test.rb",
                         "# fake-compile: emit\n# fake-run: sentinel-nonzero\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "sentinel + nonzero exit -> FAIL (status checked, not grepped)")

      clear.call
      entry = write.call("test/hang_test.rb", "# fake-compile: emit\n# fake-run: hang\n")
      r = run.call(run_deadline: 1)
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "RUN-TIMEOUT",
                  "hanging binary -> RUN-TIMEOUT")

      clear.call
      entry = write.call("test/hang_spawn_test.rb", "# fake-compile: emit\n# fake-run: hang-spawn\n")
      r = run.call(run_deadline: 1)
      # The fabricated binary spawns `sleep 2 && touch <bin>.descendant`
      # in the background before hanging — a direct-child-only kill
      # would let the descendant write its marker after the deadline.
      sleep 2.5
      report.call(r[:cases][entry] == "RUN-TIMEOUT" &&
                  !File.exist?(File.join(outdir, "hang_spawn_test.descendant")),
                  "hanging binary's spawned descendant is killed with the process group")

      clear.call
      entry_a = write.call("test/a/dup_test.rb", "# fake-compile: emit\n# fake-run: pass\n")
      entry_b = write.call("test/b/dup_test.rb", "# fake-compile: emit\n# fake-run: fail\n")
      r = run.call
      report.call(r[:cases][entry_a] == "PASS" && r[:cases][entry_b] == "FAIL" &&
                  File.exist?(File.join(outdir, "a/dup_test.run.log")) &&
                  File.exist?(File.join(outdir, "b/dup_test.run.log")),
                  "same basename in different dirs -> separate artifacts, per-entry status")

      clear.call
      entry = write.call("test/compile_bad_test.rb", "# fake-compile: fail\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "COMPILE-FAIL",
                  "compiler failure -> COMPILE-FAIL")

      clear.call
      entry = write.call("test/no_binary_test.rb", "# fake-compile: no-output\n")
      # A stale binary from a hypothetical earlier run must never
      # satisfy the fresh-output contract.
      stale = File.join(outdir, "no_binary_test")
      File.write(stale, "#!/bin/sh\necho 'no_binary: PASS'\n")
      File.chmod(0o755, stale)
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "compile success without output + stale binary -> FAIL")

      clear.call
      entry = write.call("test/compile_hang_test.rb", "# fake-compile: hang\n")
      r = run.call(compile_deadline: 1)
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "COMPILE-TIMEOUT",
                  "hanging compiler -> COMPILE-TIMEOUT")

      clear.call
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:exit] == 1,
                  "zero discovered entries -> FAIL, exit nonzero")

      # Discovery precedes the availability check: an absent compiler
      # can never turn a zero-entry tree into a vacuous NOT RUN.
      r = self.run(root: root, spinel: File.join(st, "absent-spinel"), outdir: outdir,
                   compile_deadline: 5, run_deadline: 5, require: false)
      report.call(r[:verdict] == "FAIL" && r[:exit] == 1,
                  "zero entries + absent compiler -> FAIL (no vacuous NOT RUN)")

      write.call("test/ok_test.rb", "# fake-compile: emit\n# fake-run: pass\n")
      r = self.run(root: root, spinel: File.join(st, "absent-spinel"), outdir: outdir,
                   compile_deadline: 5, run_deadline: 5, require: false)
      report.call(r[:verdict] == "NOT RUN" && r[:exit].zero?,
                  "missing compiler -> NOT RUN, exit 0 (optional mode)")

      r = self.run(root: root, spinel: File.join(st, "absent-spinel"), outdir: outdir,
                   compile_deadline: 5, run_deadline: 5, require: true)
      report.call(r[:verdict] == "NOT RUN" && r[:exit] == 1,
                  "missing compiler + --require -> NOT RUN, exit 1")

      report_path = File.join(st, "native-report.json")
      r = self.run(root: root, spinel: fake, outdir: outdir,
                   compile_deadline: 5, run_deadline: 5, require: true, report: report_path)
      doc = File.file?(report_path) ? (JSON.parse(File.read(report_path)) rescue nil) : nil
      report.call(r[:verdict] == "PASS" && doc.is_a?(Hash) &&
                  doc["schema"] == "ruby-mcp-native-test-report/1" &&
                  doc["status"] == "PASS" &&
                  doc["cases"].is_a?(Hash) && doc["cases"].values.all?("PASS") &&
                  doc["entries_discovered"] == doc["cases"].size &&
                  doc["source_tree_sha256"].to_s.match?(/\A[0-9a-f]{64}\z/) &&
                  doc["pins"].is_a?(Hash) && doc["pins"].size == 5 &&
                  doc["platform"].is_a?(Hash) && doc["compiler"]["version"].to_s.include?("fake-spinel"),
                  "report JSON records source tree/pins/cases/compiler for PASS")

      # Rejected invocations must clear a pre-existing --report before
      # argument/deadline validation so stale PASS evidence never survives.
      stale_report = File.join(st, "stale-report.json")
      File.write(stale_report, "{\"status\":\"PASS\"}\n")
      rc = self.main(["--report", stale_report, "--bogus"])
      report.call(rc == 2 && !File.exist?(stale_report),
                  "unknown flag clears pre-existing --report (no stale PASS)")
      File.write(stale_report, "{\"status\":\"PASS\"}\n")
      _o, _e, cli_st = Open3.capture3(RbConfig.ruby, File.expand_path(__FILE__),
                                      "--report", stale_report, "--root")
      report.call(cli_st.exitstatus == 2 && !File.exist?(stale_report),
                  "missing option value clears pre-existing --report")
      File.write(stale_report, "{\"status\":\"PASS\"}\n")
      old_deadline = ENV["NATIVE_TEST_COMPILE_DEADLINE"]
      begin
        ENV["NATIVE_TEST_COMPILE_DEADLINE"] = "bogus"
        rc = self.main(["--report", stale_report])
      ensure
        if old_deadline.nil?
          ENV.delete("NATIVE_TEST_COMPILE_DEADLINE")
        else
          ENV["NATIVE_TEST_COMPILE_DEADLINE"] = old_deadline
        end
      end
      report.call(rc == 2 && !File.exist?(stale_report),
                  "invalid deadline clears pre-existing --report")
      File.write(stale_report, "{\"status\":\"PASS\"}\n")
      loader = 'load ARGV.shift; module NativeTest; def self.self_test; 0; end; end; exit NativeTest.main(["--self-test", "--report", ARGV.shift])'
      _o, _e, st_self = Open3.capture3(RbConfig.ruby, "-e", loader,
                                      File.expand_path(__FILE__), stale_report)
      report.call(st_self.exitstatus.zero? && !File.exist?(stale_report),
                  "--self-test --report clears pre-existing --report")
      dir_report = File.join(st, "report-dir")
      FileUtils.mkdir_p(dir_report)
      rc_dir = self.main(["--report", dir_report, "--bogus"])
      report.call(rc_dir == 2 && File.directory?(dir_report),
                  "non-file --report path does not crash rejected invocation")

      # Source closure maps repo layout to packaged layout (session
      # rename; repo-only examples/README.md excluded).
      clear.call
      write.call("examples/stdio_server.rb", "# consumer\n")
      write.call("examples/stdio_server/tools/echo_tool.rb", "# tool\n")
      write.call("examples/stdio_server/session.jsonl", "{\"session\":true}\n")
      write.call("examples/README.md", "repo-only docs\n")
      expected_pairs = [
        ["examples/session.jsonl", File.join(root, "examples/stdio_server/session.jsonl")],
        ["examples/stdio_server.rb", File.join(root, "examples/stdio_server.rb")],
        ["examples/stdio_server/tools/echo_tool.rb", File.join(root, "examples/stdio_server/tools/echo_tool.rb")]
      ]
      expected_listing = expected_pairs.sort_by(&:first).map do |packaged, source|
        "#{Digest::SHA256.file(source).hexdigest}  #{packaged}\n"
      end.join
      report.call(source_tree_sha256(root) == Digest::SHA256.hexdigest(expected_listing),
                  "source closure digest matches packaged layout (session rename, README excluded)")
    end

    puts "native-test self-test: #{pass} ok / #{fail_count} bad"
    fail_count.zero?
  end

  def self.preclear_report_argument(argv)
    value_flags = ["--spinel", "--root", "--out"]
    i = 0
    while i < argv.length
      arg = argv[i]
      if arg == "--report"
        value = argv[i + 1]
        if value && !value.empty?
          begin
            FileUtils.rm_f(File.expand_path(value))
          rescue SystemCallError
            nil
          end
        end
        i += 2
      elsif value_flags.include?(arg)
        i += 2
      else
        i += 1
      end
    end
  end

  def self.main(argv)
    preclear_report_argument(argv)
    return self_test ? 0 : 1 if argv.delete("--self-test")

    require_mode = argv.delete("--require") ? true : false

    take = ->(flag) do
      value = argv[1]
      unless value && !value.empty?
        warn "native product tests: FAIL - flag #{flag} requires a value"
        exit 2
      end
      argv.shift(2)
      value
    end

    spinel = nil
    root = ROOT
    outdir = nil
    report = nil
    until argv.empty?
      case argv.first
      when "--spinel" then spinel = take.call("--spinel")
      when "--root" then root = File.expand_path(take.call("--root"))
      when "--out" then outdir = take.call("--out")
      when "--report" then report = File.expand_path(take.call("--report"))
      else
        warn "usage: native_test.rb [--require] [--spinel PATH] [--root DIR] [--out DIR] [--report PATH] [--self-test]"
        return 2
      end
    end
    outdir ||= File.join(root, ".tmp", "native-test")

    begin
      compile_deadline = BoundedRun.parse_deadline(
        ENV["NATIVE_TEST_COMPILE_DEADLINE"], "NATIVE_TEST_COMPILE_DEADLINE", default: 300)
      run_deadline = BoundedRun.parse_deadline(
        ENV["NATIVE_TEST_RUN_DEADLINE"], "NATIVE_TEST_RUN_DEADLINE", default: 30)
    rescue ArgumentError => e
      warn "native product tests: FAIL - #{e.message}"
      return 2
    end

    spinel = resolve_spinel(spinel, root)
    result = run(root: root, spinel: spinel, outdir: outdir,
                 compile_deadline: compile_deadline, run_deadline: run_deadline,
                 require: require_mode, report: report)
    result[:exit]
  end
end

exit NativeTest.main(ARGV) if __FILE__ == $PROGRAM_NAME
