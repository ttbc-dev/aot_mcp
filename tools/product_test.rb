#!/usr/bin/env ruby
# frozen_string_literal: true

# CRuby product-test runner (issue #24). Discovers every
# test/**/*_test.rb outside test/cruby_only/ (tools/test_discovery.rb)
# and executes each entry point under the CRuby under test with a
# bounded wait, reporting per-entry status. Wired into `make check` via
# tools/check.rb; the same entries are compiled and run natively by
# tools/native_test.rb.
#
#   ruby tools/product_test.rb [--root DIR] [--out DIR] [--self-test]
#
# Entry-point contract: print "<name>: PASS" (tools/test_discovery.rb)
# and exit 0 — an entry PASSes only when BOTH hold. A nonzero exit is
# never masked by a sentinel, and a zero exit without the sentinel is a
# FAIL. Zero discovered entries is a failure.
#
#   RUBY                  interpreter under test (default: this ruby)
#   PRODUCT_TEST_DEADLINE per-entry seconds, 1..3600 (default: 30)

require "fileutils"
require "open3"
require "rbconfig"
require_relative "test_discovery"
require_relative "bounded_run"

module ProductTest
  ROOT = File.expand_path("..", __dir__)

  # Run every discovered entry under +ruby+. Returns
  # { verdict:, exit:, cases: } — verdict PASS/FAIL, cases mapping each
  # repo-relative entry to its status string.
  def self.run(root:, ruby:, deadline:, outdir:)
    FileUtils.mkdir_p(outdir)
    entries = TestDiscovery.entries(root)
    excluded = TestDiscovery.excluded(root)
    puts "platform: #{RUBY_PLATFORM}"
    puts "ruby: #{ruby_version(ruby)}"
    puts "product tests (cruby): #{entries.size} entr#{entries.size == 1 ? "y" : "ies"} discovered" \
         "#{excluded.empty? ? "" : " (#{excluded.size} cruby_only excluded)"}"
    if entries.empty?
      puts "product tests: FAIL - no product test entries discovered under #{root}/test"
      return { verdict: "FAIL", exit: 1, cases: {} }
    end

    unless runnable?(ruby)
      puts "product tests: FAIL - RUBY does not resolve to an executable: #{ruby}"
      return { verdict: "FAIL", exit: 1, cases: {} }
    end

    cases = {}
    entries.each do |entry|
      # Per-entry log path derives from the repo-relative entry path —
      # a basename alone collides when two directories carry the same
      # test name (tools/test_discovery.rb#key).
      key = TestDiscovery.key(entry)
      log = File.join(outdir, "#{key}.cruby.log")
      FileUtils.mkdir_p(File.dirname(log))
      result = BoundedRun.run(
        [ruby, "-I", File.join(root, "lib"), File.join(root, entry)],
        log: log, deadline: deadline, chdir: root)
      status, detail = classify(result, log, entry)
      cases[entry] = status
      puts "#{entry}: #{status}#{detail} (log #{relative(log, root)})"
    end

    fails = cases.count { |_e, s| s != "PASS" }
    puts "product tests: #{cases.size - fails} PASS / #{fails} FAIL"
    { verdict: fails.zero? ? "PASS" : "FAIL", exit: fails.zero? ? 0 : 1, cases: cases }
  end

  # PASS requires both halves of the contract: exit 0 AND the entry's
  # own sentinel in this run's output. The exit status is evaluated
  # first — a sentinel printed before a crash is still a FAIL. A
  # deadline that fires while the child exits naturally keeps the
  # child's real verdict; only a signaled wait is a TIMEOUT.
  def self.classify(result, log, entry)
    return ["RUN-TIMEOUT", " (deadline exceeded)"] if result.timed_out && result.status.signaled?
    return ["FAIL", " (exit #{result.status.exitstatus || result.status.termsig})"] unless result.status.success?
    return ["FAIL", " (exit 0 but missing \"#{TestDiscovery.sentinel(entry)}\" sentinel)"] unless TestDiscovery.sentinel_printed?(entry, File.read(log))

    ["PASS", nil]
  end

  # An explicit path must exist and be executable; a bare name is
  # searched on PATH. Anything else fails the gate up front instead of
  # crashing on Process.spawn's ENOENT mid-suite.
  def self.runnable?(cmd)
    return File.executable?(cmd) if cmd.include?(File::SEPARATOR)

    ENV["PATH"].to_s.split(File::PATH_SEPARATOR).any? do |dir|
      File.executable?(File.join(dir, cmd))
    end
  end

  def self.ruby_version(ruby)
    out, status = Open3.capture2e(ruby, "-e", "print RUBY_DESCRIPTION")
    status.success? ? out.strip : "unresolved (#{ruby})"
  rescue SystemCallError
    "unresolved (#{ruby})"
  end

  def self.relative(path, root)
    path.start_with?("#{root}/") ? path[root.size + 1..] : path
  end

  # Fabricated-entry self-test: exercises discovery, the status/sentinel
  # contract, the deadline, and the zero-entries failure — against a
  # scratch test tree, never the real suite.
  def self.self_test(ruby:)
    require "tmpdir"

    pass = 0
    fail_count = 0
    report = lambda do |ok, label|
      puts "  #{ok ? "ok  " : "FAIL"} #{label}"
      ok ? pass += 1 : fail_count += 1
    end

    Dir.mktmpdir("product-test-selftest") do |st|
      root = File.join(st, "root")
      outdir = File.join(st, "out")
      FileUtils.mkdir_p(File.join(root, "test"))

      write = lambda do |rel, body|
        path = File.join(root, rel)
        FileUtils.mkdir_p(File.dirname(path))
        File.write(path, body)
        rel
      end

      run = lambda do |**kw|
        run(root: root, ruby: ruby, deadline: kw.fetch(:deadline, 5),
            outdir: outdir)
      end

      entry = write.call("test/ok_test.rb", "puts \"ok: PASS\"\n")
      r = run.call
      report.call(r[:verdict] == "PASS" && r[:cases][entry] == "PASS" && r[:exit].zero?,
                  "passing entry -> PASS, exit 0")

      entry = write.call("test/bad_assert_test.rb", "raise \"assertion failed\"\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL" && r[:exit] == 1,
                  "failing assertion -> FAIL, exit nonzero")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))

      entry = write.call("test/hard_exit_test.rb", "exit 3\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "nonzero process -> FAIL")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))
      entry = write.call("test/silent_test.rb", "# exits 0 with no output\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "exit 0 without sentinel -> FAIL")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))
      entry = write.call("test/fuzzy_test.rb", "puts \"fuzzy: PASSED\"\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "sentinel as substring only (fuzzy: PASSED) -> FAIL")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))
      entry = write.call("test/sentinel_crash_test.rb",
                         "puts \"sentinel_crash: PASS\"\nexit 1\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "FAIL",
                  "sentinel + nonzero exit -> FAIL (status checked, not grepped)")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))
      entry = write.call("test/slow_test.rb", "sleep 30\n")
      r = run.call(deadline: 1)
      report.call(r[:verdict] == "FAIL" && r[:cases][entry] == "RUN-TIMEOUT",
                  "hanging entry -> RUN-TIMEOUT")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))
      entry_a = write.call("test/a/dup_test.rb", "puts \"dup-a\"\nputs \"dup: PASS\"\n")
      entry_b = write.call("test/b/dup_test.rb", "puts \"dup-b\"\nputs \"dup: PASS\"\n")
      r = run.call
      log_a = File.join(outdir, "a/dup_test.cruby.log")
      log_b = File.join(outdir, "b/dup_test.cruby.log")
      report.call(r[:cases][entry_a] == "PASS" && r[:cases][entry_b] == "PASS" &&
                  File.exist?(log_a) && File.exist?(log_b) &&
                  File.read(log_a).include?("dup-a") && File.read(log_b).include?("dup-b"),
                  "same basename in different dirs -> separate logs")

      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:exit] == 1,
                  "zero discovered entries -> FAIL, exit nonzero")

      write.call("test/ok_test.rb", "puts \"ok: PASS\"\n")
      r = run(root: root, ruby: "/nonexistent/ruby-mcp-selftest",
              deadline: 5, outdir: outdir)
      report.call(r[:verdict] == "FAIL" && r[:exit] == 1,
                  "unresolvable RUBY -> FAIL, no crash")
      FileUtils.rm_f(Dir.glob(File.join(root, "test", "**", "*_test.rb")))

      write.call("test/cruby_only/observer_test.rb", "raise \"must never run\"\n")
      r = run.call
      report.call(r[:verdict] == "FAIL" && r[:cases].empty?,
                  "cruby_only entries are excluded from discovery")
    end

    puts "product-test self-test: #{pass} ok / #{fail_count} bad"
    fail_count.zero?
  end

  def self.main(argv)
    return self_test(ruby: ENV.fetch("RUBY", RbConfig.ruby)) ? 0 : 1 if argv.delete("--self-test")

    take = ->(flag) do
      value = argv[1]
      unless value && !value.empty?
        warn "product tests: FAIL - flag #{flag} requires a value"
        exit 2
      end
      argv.shift(2)
      value
    end

    root = ROOT
    outdir = nil
    until argv.empty?
      case argv.first
      when "--root" then root = File.expand_path(take.call("--root"))
      when "--out" then outdir = take.call("--out")
      else
        warn "usage: product_test.rb [--root DIR] [--out DIR] [--self-test]"
        return 2
      end
    end
    outdir ||= File.join(root, ".tmp", "product-test")

    begin
      deadline = BoundedRun.parse_deadline(ENV["PRODUCT_TEST_DEADLINE"], "PRODUCT_TEST_DEADLINE", default: 30)
    rescue ArgumentError => e
      warn "product tests: FAIL - #{e.message}"
      return 2
    end

    result = run(root: root, ruby: ENV.fetch("RUBY", RbConfig.ruby),
                 deadline: deadline, outdir: outdir)
    result[:exit]
  end
end

exit ProductTest.main(ARGV) if __FILE__ == $PROGRAM_NAME
