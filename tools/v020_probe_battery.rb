#!/usr/bin/env ruby
# frozen_string_literal: true

# Required-target probe battery for the v0.2.0 execution model / Spinel
# concurrency and IO feasibility decision (#111, ADR 0009, ADR 0012).
#
# The tracked probe inputs under
# docs/results/2027-01-01-v020-a-execution-model-probe/inputs/ were
# authored for #111 and executed on a non-target local macOS 26 arm64
# host. ADR 0012 carries the requirement that the same battery runs on
# the required native targets (macOS 15 arm64 and Ubuntu 24.04 x86-64)
# before #118 concurrency product code ships. This runner compiles and
# runs every tracked input with the pinned Spinel compiler, compares
# each output against an authored expected line, and records per-shape
# PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN evidence.
#
# It does not modify the tracked probe inputs or logs. Absent toolchain
# reports NOT RUN (exit 0 unless --require, which turns absence into a
# nonzero exit so a green CI leg can never hide an unexecuted gate).

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require_relative "bounded_run"

module V020ProbeBattery
  ROOT = File.expand_path("..", __dir__)
  INPUT_DIR = "docs/results/2027-01-01-v020-a-execution-model-probe/inputs"

  # Authored expected Spinel stdout per tracked probe input. These are
  # the observations recorded by #111 (docs/results/
  # 2027-01-01-v020-a-execution-model-probe.md), not regenerated from
  # a new run. ractor_negative is the classified negative shape:
  # pinned Spinel reports ractor_available=false while CRuby reports
  # true; both are expected runtime behavior and Ractor is unused by
  # the product execution model.
  EXPECTED = {
    "bounded_loop_shape" => "ping_line=PONG 2 cancel_line=CANCELLED 1 lines=2 prompt_ping=true cancel_observed=true eof_seen=true threads_dead=true\n",
    "bounded_single_writer" => "messages=100 unique=100 all_present=true bounded=true line_shape=true\n",
    "cancel_poll_while_work" => "cancel_observed=true worker_stopped=true reader_stopped=true bounded_steps=true\n",
    "condition_variable_signal" => "observed=true waiter_dead=true\n",
    "condition_variable_timeout" => "timed_out=true elapsed_ge_20ms=true elapsed_lt_2s=true\n",
    "fiber_yield" => "first=1 second=2 final=10,20,30 alive=false\n",
    "io_select_multi_pipe" => "timeout_nil=true selected_second=true line=second same_object=true\n",
    "monotonic_deadline" => "non_monotonic=false reached_deadline=true elapsed_ge_zero=true\n",
    "nonblocking_read_timeout" => "first_wait=true timeout_nil=true second=abc third=def eof_nil=true\n",
    "queue_memory_bound" => "drained=1000 queue_empty=true heap_growth_bounded=true\n",
    "ractor_negative" => "ractor_available=false\n",
    "signal_behavior" => "received=true waited=true\n",
    "thread_cleanup_after_error" => "cleaned=true reraised=true dead=true\n",
    "thread_kill_cleanup" => "ensured=true dead=true\n",
    "thread_mutex_queue" => "joined=true counter=400 items=4 unique=true\n",
    "thread_queue_cleanup" => "items=4000 queue_empty=true threads_dead=true\n",
    "timeout_behavior" => "raised=true completed=true bounded=true\n"
  }.freeze

  # Shapes whose expected output is an intentional classification
  # divergence from CRuby rather than a positive functional probe.
  NEGATIVE_CLASSIFIED = ["ractor_negative"].freeze

  SCHEMA = "aot_mcp-v020-probe-battery/1"

  def self.resolve_spinel(explicit, root)
    choice = explicit && !explicit.empty? ? explicit : ENV["SPINEL"]
    return choice if choice && !choice.empty?

    out, status = Open3.capture2e(File.join(root, "tools/spinel_pin.sh"), "--bin")
    status.success? ? out.strip : nil
  end

  def self.available?(spinel)
    return false if spinel.nil? || spinel.empty?
    return File.executable?(spinel) if spinel.include?("/")

    ENV.fetch("PATH", "").split(File::PATH_SEPARATOR)
      .any? { |dir| File.executable?(File.join(dir, spinel)) }
  end

  def self.git_commit(root)
    out, status = Open3.capture2e("git", "-C", root, "rev-parse", "HEAD")
    status.success? ? out.strip : ""
  rescue SystemCallError
    ""
  end

  def self.platform
    {
      "system" => `uname -s`.strip,
      "machine" => `uname -m`.strip,
      "ruby_platform" => RUBY_PLATFORM
    }
  end

  def self.inputs(root)
    Dir.chdir(root) { Dir.glob("#{INPUT_DIR}/*.rb") }
      .map { |path| File.basename(path, ".rb") }
      .sort
  end

  def self.write_report(path, doc)
    FileUtils.mkdir_p(File.dirname(path))
    tmp = "#{path}.tmp"
    File.write(tmp, JSON.pretty_generate(doc) + "\n")
    File.rename(tmp, path)
    true
  rescue SystemCallError, JSON::GeneratorError => e
    warn "v020 probe battery: FAIL - cannot write report #{path}: #{e.message}"
    false
  end

  # Returns { verdict:, exit:, cases: {name => status}, details: }.
  def self.run(root:, spinel:, outdir:, compile_deadline:, run_deadline:,
               require_mode:, report: nil)
    FileUtils.mkdir_p(outdir)
    expected_names = EXPECTED.keys.sort
    discovered = inputs(root)
    platform_info = platform
    puts "platform: #{platform_info['system']} #{platform_info['machine']} (#{platform_info['ruby_platform']})"
    puts "v020 probe battery: #{discovered.size} tracked probe inputs discovered"

    missing = EXPECTED.keys.reject do |name|
      File.file?(File.join(root, INPUT_DIR, "#{name}.rb"))
    end
    unexpected = discovered - expected_names

    unless missing.empty? && unexpected.empty?
      puts "v020 probe battery: FAIL - tracked input inventory mismatch " \
           "(missing=#{missing.size}, unexpected=#{unexpected.size})"
      details = {
        "schema" => SCHEMA,
        "kind" => "gate",
        "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "status" => "FAIL",
        "verdict" => "FAIL",
        "platform" => platform_info,
        "source_git_commit" => git_commit(root),
        "compiler" => { "path" => spinel, "version" => nil, "sha256" => nil },
        "expected_outputs" => "authored #111 observations",
        "inputs_discovered" => discovered,
        "missing_inputs" => missing,
        "unexpected_inputs" => unexpected,
        "cases" => {},
        "exit_status" => 1
      }
      write_report(report, details) if report
      return { verdict: "FAIL", exit: 1, cases: {}, details: details }
    end

    unless available?(spinel)
      puts "v020 probe battery: NOT RUN - #{spinel || 'unresolved pin'} absent"
      details = {
        "schema" => SCHEMA,
        "kind" => "gate",
        "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
        "status" => "NOT RUN",
        "verdict" => "NOT RUN",
        "reason" => "spinel toolchain absent",
        "platform" => platform_info,
        "source_git_commit" => git_commit(root),
        "compiler" => { "path" => spinel, "version" => nil, "sha256" => nil },
        "expected_outputs" => "authored #111 observations",
        "inputs_discovered" => discovered,
        "cases" => EXPECTED.keys.sort.each_with_object({}) { |name, out| out[name] = "NOT RUN" },
        "exit_status" => require_mode ? 1 : 0
      }
      write_report(report, details) if report
      return { verdict: "NOT RUN", exit: require_mode ? 1 : 0, cases: details["cases"], details: details }
    end

    version_out, _ = Open3.capture2e(spinel, "--version")
    compiler_version = version_out.strip.empty? ? spinel : version_out.strip
    sha = begin
      Digest::SHA256.file(spinel).hexdigest
    rescue StandardError
      nil
    end
    puts "spinel: #{compiler_version}"
    puts "compiler path: #{spinel}"
    puts "compiler sha256: #{sha}" if sha

    cases = {}
    expected_names.each do |name|
      src = File.join(root, INPUT_DIR, "#{name}.rb")
      bin_dir = File.join(outdir, "bin")
      log_dir = File.join(outdir, "logs")
      FileUtils.mkdir_p(bin_dir)
      FileUtils.mkdir_p(log_dir)
      bin = File.join(bin_dir, name)
      compile_log = File.join(log_dir, "#{name}.compile.log")
      run_log = File.join(log_dir, "#{name}.run.log")
      run_err_log = File.join(log_dir, "#{name}.run.err.log")
      FileUtils.rm_f([bin, compile_log, run_log, run_err_log])

      compile = BoundedRun.run(
        [spinel, src, "-o", bin],
        log: compile_log, deadline: compile_deadline, chdir: root
      )
      status, detail =
        if compile.timed_out && compile.status.signaled?
          ["TIMEOUT", " (compile deadline #{compile_deadline}s)"]
        elsif !compile.status.success?
          ["COMPILE-FAIL", nil]
        elsif !File.executable?(bin)
          ["FAIL", " (compile reported success but produced no binary)"]
        else
          classify_run(bin, run_log, run_err_log, run_deadline, root, EXPECTED[name])
        end
      cases[name] = status
      log = compile_log
      log = run_log if File.exist?(run_log)
      puts "#{name}: #{status}#{detail} (log #{relative(log, root)})"
    end

    fails = cases.count { |_name, status| status != "PASS" }
    puts "v020 probe battery: #{cases.size - fails} PASS / #{fails} non-PASS"
    verdict = fails.zero? ? "PASS" : "FAIL"
    exit_status = fails.zero? ? 0 : 1
    details = {
      "schema" => SCHEMA,
      "kind" => "gate",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "status" => verdict,
      "verdict" => verdict,
      "platform" => platform_info,
      "source_git_commit" => git_commit(root),
      "compiler" => {
        "path" => spinel,
        "version" => compiler_version,
        "sha256" => sha
      },
      "expected_outputs" => "authored #111 observations",
      "negative_classified" => NEGATIVE_CLASSIFIED,
      "inputs_discovered" => discovered,
      "cases" => cases,
      "failures" => cases.select { |_name, status| status != "PASS" }.keys,
      "compile_deadline_seconds" => compile_deadline,
      "run_deadline_seconds" => run_deadline,
      "exit_status" => exit_status
    }
    if report && !write_report(report, details)
      exit_status = 1
    end
    { verdict: verdict, exit: exit_status, cases: cases, details: details }
  end

  def self.classify_run(bin, run_log, run_err_log, run_deadline, root, expected)
    result = BoundedRun.run([bin], log: run_log, err_log: run_err_log,
                                   deadline: run_deadline, chdir: root)
    if result.timed_out && result.status.signaled?
      return ["TIMEOUT", " (run deadline #{run_deadline}s)"]
    end
    unless result.status.success?
      return ["FAIL", " (ran, exit #{result.status.exitstatus || result.status.termsig})"]
    end
    actual = File.exist?(run_log) ? File.binread(run_log) : ""
    if actual != expected.b
      return ["FAIL", " (output differs from authored #111 expectation)"]
    end
    ["PASS", nil]
  end

  def self.relative(path, root)
    path.start_with?("#{root}/") ? path[root.size + 1..] : path
  end

  # Harness self-test with a fabricated compiler (same argv shape as the
  # pinned one: src -o out), no real toolchain required. Exercises PASS,
  # COMPILE-FAIL, TIMEOUT, run-output mismatch and NOT RUN paths.
  def self.self_test
    require "tmpdir"

    pass = 0
    fail_count = 0
    report_case = lambda do |ok, label|
      puts "  #{ok ? 'ok  ' : 'FAIL'} #{label}"
      ok ? pass += 1 : fail_count += 1
    end

    Dir.mktmpdir("v020-probe-selftest") do |st|
      root = File.join(st, "root")
      outdir = File.join(st, "out")
      fake_dir = File.join(st, "fake")
      fake = File.join(fake_dir, "fake-spinel")
      inputs_dir = File.join(root, INPUT_DIR)
      expected_dir = File.join(fake_dir, "expected")
      FileUtils.mkdir_p(inputs_dir)
      FileUtils.mkdir_p(expected_dir)

      EXPECTED.each do |name, output|
        File.write(File.join(expected_dir, "#{name}.out"), output)
        File.write(File.join(inputs_dir, "#{name}.rb"), "# probe-mode: pass\n")
      end

      File.write(fake, <<~SH)
        #!/bin/sh
        [ "${1:-}" = "--version" ] && { echo "fake-spinel 0.0.0 (self-test)"; exit 0; }
        src=""; out=""
        while [ $# -gt 0 ]; do
          case "$1" in
            -o) out=$2; shift 2 ;;
            *) src="$1"; shift ;;
          esac
        done
        mode=$(sed -n 's/^# probe-mode: //p' "$src" | head -n 1)
        name=$(basename "$src" .rb)
        expected="#{expected_dir}/$name.out"
        case "$mode" in
          compile-fail) echo "fake-spinel: forced compile failure" >&2; exit 1 ;;
          compile-hang) exec sleep 30 ;;
          pass)
            printf '#!/bin/sh\\ncat "%s"\\n' "$expected" > "$out"
            chmod +x "$out" ;;
          wrong-output)
            printf '#!/bin/sh\\necho mismatch\\n' > "$out"
            chmod +x "$out" ;;
          run-fail)
            printf '#!/bin/sh\\nexit 3\\n' > "$out"
            chmod +x "$out" ;;
          run-hang)
            printf '#!/bin/sh\\nexec sleep 30\\n' > "$out"
            chmod +x "$out" ;;
          *) echo "fake-spinel: unknown mode '$mode'" >&2; exit 2 ;;
        esac
      SH
      File.chmod(0o755, fake)

      run = lambda do |**kw|
        run(root: root, spinel: kw.fetch(:spinel, fake), outdir: outdir,
            compile_deadline: kw.fetch(:compile_deadline, 5),
            run_deadline: kw.fetch(:run_deadline, 5),
            require_mode: kw.fetch(:require_mode, false))
      end

      r = run.call
      report_case.call(
        r[:verdict] == "PASS" && r[:exit].zero? &&
          r[:cases].size == EXPECTED.size && r[:cases].values.all?("PASS") &&
          r[:details]["schema"] == SCHEMA &&
          r[:details]["compiler"]["version"].to_s.include?("fake-spinel") &&
          r[:details]["negative_classified"] == NEGATIVE_CLASSIFIED,
        "all tracked shapes pass -> PASS (17 cases, report metadata)"
      )

      File.write(File.join(inputs_dir, "bounded_loop_shape.rb"), "# probe-mode: compile-fail\n")
      r = run.call
      report_case.call(
        r[:verdict] == "FAIL" && r[:exit] == 1 &&
          r[:cases]["bounded_loop_shape"] == "COMPILE-FAIL" &&
          r[:cases].values.count("PASS") == EXPECTED.size - 1,
        "one compiler failure -> COMPILE-FAIL, aggregate FAIL"
      )

      File.write(File.join(inputs_dir, "bounded_loop_shape.rb"), "# probe-mode: pass\n")
      File.write(File.join(inputs_dir, "fiber_yield.rb"), "# probe-mode: wrong-output\n")
      r = run.call
      report_case.call(
        r[:verdict] == "FAIL" && r[:cases]["fiber_yield"] == "FAIL",
        "output mismatch against authored expectation -> FAIL"
      )

      File.write(File.join(inputs_dir, "fiber_yield.rb"), "# probe-mode: run-hang\n")
      r = run.call(run_deadline: 1)
      report_case.call(
        r[:verdict] == "FAIL" && r[:cases]["fiber_yield"] == "TIMEOUT",
        "hanging probe run -> TIMEOUT"
      )

      File.write(File.join(inputs_dir, "fiber_yield.rb"), "# probe-mode: compile-hang\n")
      r = run.call(compile_deadline: 1)
      report_case.call(
        r[:verdict] == "FAIL" && r[:cases]["fiber_yield"] == "TIMEOUT",
        "hanging compiler -> TIMEOUT"
      )

      File.write(File.join(inputs_dir, "fiber_yield.rb"), "# probe-mode: pass\n")
      absent = File.join(st, "absent-spinel")
      r = run.call(spinel: absent, require_mode: false)
      report_case.call(
        r[:verdict] == "NOT RUN" && r[:exit].zero? &&
          r[:cases].values.all?("NOT RUN"),
        "absent compiler -> NOT RUN, optional exit 0"
      )
      r = run.call(spinel: absent, require_mode: true)
      report_case.call(
        r[:verdict] == "NOT RUN" && r[:exit] == 1,
        "absent compiler with require -> NOT RUN, exit 1"
      )

      File.write(File.join(inputs_dir, "fiber_yield.rb"), "# probe-mode: pass\n")
      File.write(File.join(inputs_dir, "unexpected_extra.rb"), "# probe-mode: pass\n")
      r = run.call
      report_case.call(
        r[:verdict] == "FAIL" && r[:exit] == 1 &&
          r[:details]["unexpected_inputs"] == ["unexpected_extra"],
        "unexpected extra input -> FAIL (inventory mismatch)"
      )
    end

    puts "v020-probe-battery self-test: #{pass} ok / #{fail_count} bad"
    fail_count.zero?
  end

  def self.main(argv)
    return self_test ? 0 : 1 if argv.delete("--self-test")

    require_mode = argv.delete("--require") ? true : false
    take = lambda do |flag|
      value = argv[1]
      unless value && !value.empty?
        warn "v020 probe battery: FAIL - flag #{flag} requires a value"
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
        warn "usage: v020_probe_battery.rb [--require] [--spinel PATH] [--root DIR] [--out DIR] [--report PATH] [--self-test]"
        return 2
      end
    end
    outdir ||= File.join(root, ".tmp", "v020-probes")
    outdir = File.expand_path(outdir, root)

    begin
      compile_deadline = BoundedRun.parse_deadline(
        ENV["V020_PROBE_COMPILE_DEADLINE"], "V020_PROBE_COMPILE_DEADLINE", default: 300)
      run_deadline = BoundedRun.parse_deadline(
        ENV["V020_PROBE_RUN_DEADLINE"], "V020_PROBE_RUN_DEADLINE", default: 30)
    rescue ArgumentError => e
      warn "v020 probe battery: FAIL - #{e.message}"
      return 2
    end

    spinel = resolve_spinel(spinel, root)
    summary_path = File.join(outdir, "summary.log")
    FileUtils.mkdir_p(outdir)
    File.open(summary_path, "w") do |io|
      original = $stdout
      begin
        $stdout = io
        result = run(root: root, spinel: spinel, outdir: outdir,
                     compile_deadline: compile_deadline, run_deadline: run_deadline,
                     require_mode: require_mode, report: report)
      ensure
        $stdout = original
      end
      io.flush
      File.open(File.join(outdir, "result.json"), "w") do |j|
        j.write(JSON.pretty_generate(result[:details]) + "\n")
      end
      puts "platform=#{result[:details]['platform']['system']}-#{result[:details]['platform']['machine']} " \
           "verdict=#{result[:verdict]} " \
           "compiler=#{result[:details]['compiler']['version']}"
      result[:cases].each do |name, status|
        puts "probe=#{name} status=#{status}"
      end
      return result[:exit]
    end
  end
end

exit V020ProbeBattery.main(ARGV) if __FILE__ == $PROGRAM_NAME
