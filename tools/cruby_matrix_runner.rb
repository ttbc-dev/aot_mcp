#!/usr/bin/env ruby
# frozen_string_literal: true

# Consolidated macOS CRuby compatibility matrix runner (issue #109).
#
# The macOS scaffold job provisions every supported exact CRuby patch in
# one GitHub-hosted macOS arm64 acquisition and then invokes this tool
# once. For each expected version (read from docs/pins/toolchain.json) it:
#   - verifies the recorded executable exists and reports the exact
#     expected RUBY_VERSION;
#   - runs the scaffold check under an isolated per-version environment
#     (GEM_HOME/GEM_PATH, Bundler paths, TMPDIR, RUBY and PATH);
#   - writes per-version logs and a machine-readable result record;
#   - keeps running later versions when an earlier version fails.
#
# The aggregate fails closed unless every expected version is present
# exactly once and records PASS. Missing, skipped, mismatched, timed-out or
# failed required legs fail the aggregate; partial summaries are never
# treated as success.
#
#   ruby tools/cruby_matrix_runner.rb --root . --pins docs/pins/toolchain.json \
#     --check tools/check.rb --out .tmp/scaffold-macos \
#     --leg-timeout 480 \
#     --leg "3.4.13=/path/to/ruby" \
#     --leg "4.0.10=/path/to/ruby" \
#     --leg "4.1.0=/path/to/ruby"

require "fileutils"
require "json"
require "time"
require_relative "bounded_run"

module CrubyMatrixRunner
  SCHEMA = "ruby-mcp-scaffold-macos-results/1"
  DEFAULT_LEG_TIMEOUT = 480
  VERSION_PATTERN = /\A\d+\.\d+\.\d+\z/.freeze

  class UsageError < StandardError; end

  module_function

  def usage
    warn "usage: cruby_matrix_runner.rb --root DIR --pins PATH --check PATH " \
         "--out DIR [--leg-timeout SECONDS] --leg VERSION=RUBY_PATH ..."
  end

  def parse_leg(raw)
    version, path = raw.to_s.split("=", 2)
    unless version && path && version.match?(VERSION_PATTERN) && !path.empty?
      raise UsageError, "--leg must be VERSION=/path/to/ruby: #{raw.inspect}"
    end
    [version, path]
  end

  def parse_args(argv)
    options = {
      root: ".",
      pins: "docs/pins/toolchain.json",
      check: "tools/check.rb",
      out: ".tmp/scaffold-macos",
      leg_timeout: DEFAULT_LEG_TIMEOUT,
      legs: []
    }
    args = argv.dup
    until args.empty?
      flag = args.shift
      case flag
      when "--root"
        options[:root] = args.shift || raise(UsageError, "--root requires a value")
      when "--pins"
        options[:pins] = args.shift || raise(UsageError, "--pins requires a value")
      when "--check"
        options[:check] = args.shift || raise(UsageError, "--check requires a value")
      when "--out"
        options[:out] = args.shift || raise(UsageError, "--out requires a value")
      when "--leg"
        options[:legs] << parse_leg(args.shift)
      when "--leg-timeout"
        raw = args.shift || raise(UsageError, "--leg-timeout requires a value")
        begin
          options[:leg_timeout] = BoundedRun.parse_deadline(
            raw, "--leg-timeout", default: DEFAULT_LEG_TIMEOUT, max: 1800
          )
        rescue ArgumentError => e
          raise UsageError, e.message
        end
      when "--help", "-h"
        usage
        exit 0
      else
        raise UsageError, "unknown argument: #{flag.inspect}"
      end
    end
    options
  end

  def expected_versions(pins_path)
    raise UsageError, "pins file not found: #{pins_path}" unless File.file?(pins_path)

    pins = JSON.parse(File.read(pins_path))
    series = pins.dig("cruby", "supported_series")
    unless series.is_a?(Array) && !series.empty?
      raise UsageError, "pins file has no cruby.supported_series entries: #{pins_path}"
    end

    versions = series.map { |entry| entry.is_a?(Hash) ? entry["latest_patch"].to_s : "" }
    unless versions.all? { |version| version.match?(VERSION_PATTERN) }
      raise UsageError, "pins file contains a malformed supported_series latest_patch: #{versions.inspect}"
    end
    unless versions.uniq.size == versions.size
      raise UsageError, "pins file contains duplicate supported_series latest_patch: #{versions.inspect}"
    end
    dev = pins.dig("cruby", "development", "version").to_s
    unless versions.include?(dev)
      raise UsageError, "pins development version #{dev.inspect} is not in supported_series #{versions.inspect}"
    end
    versions
  rescue JSON::ParserError => e
    raise UsageError, "pins file is not valid JSON: #{e.message.lines.first&.strip}"
  end

  def isolated_env(ruby_path, leg_dir, root)
    gem_home = File.join(leg_dir, "gem-home")
    bundle_path = File.join(leg_dir, "bundle")
    bundle_user = File.join(leg_dir, "bundle-user")
    bundle_config = File.join(leg_dir, "bundle-config")
    tmpdir = File.join(leg_dir, "scratch")
    [gem_home, bundle_path, bundle_user, bundle_config, tmpdir].each do |dir|
      FileUtils.mkdir_p(dir)
    end
    expanded_ruby = File.expand_path(ruby_path, root)
    ruby_bin_dir = File.dirname(expanded_ruby)
    env = {
      "RUBY" => expanded_ruby,
      "PATH" => "#{ruby_bin_dir}#{File::PATH_SEPARATOR}#{ENV['PATH']}",
      "GEM_HOME" => gem_home,
      "GEM_PATH" => gem_home,
      "BUNDLE_PATH" => bundle_path,
      "BUNDLE_USER_HOME" => bundle_user,
      "BUNDLE_APP_CONFIG" => bundle_config,
      "BUNDLE_GEMFILE" => nil,
      "BUNDLE_OPTIONS" => nil,
      "RUBYOPT" => nil,
      "RUBYLIB" => nil,
      "TMPDIR" => tmpdir,
      "TMP" => tmpdir,
      "TEMP" => tmpdir
    }
    [env, {
      "gem_home" => gem_home,
      "gem_path" => gem_home,
      "bundle_path" => bundle_path,
      "bundle_user_home" => bundle_user,
      "bundle_app_config" => bundle_config,
      "tmpdir" => tmpdir
    }]
  end

  def version_description_matches?(output, version)
    output.to_s.lines.any? do |line|
      line.strip.match?(/\Aruby\s+#{Regexp.escape(version)}(?:\s|\z)/)
    end
  end

  def write_log(path, text)
    FileUtils.mkdir_p(File.dirname(path))
    File.write(path, text)
  end

  def safe_out_dir!(root, out_dir)
    tmp_root = File.join(root, ".tmp")
    unless out_dir.start_with?("#{tmp_root}/")
      raise UsageError, "--out must be a dedicated directory under #{tmp_root}: #{out_dir}"
    end
    rel_parts = out_dir.delete_prefix("#{root}/").split("/")
    cursor = root
    rel_parts.each do |part|
      cursor = File.join(cursor, part)
      next unless File.exist?(cursor) || File.symlink?(cursor)
      if File.symlink?(cursor)
        raise UsageError, "--out must not traverse symlinked path component: #{cursor}"
      end
    end
    out_dir
  end

  def run_leg(version, raw_path, expected: nil, root:, check_path:, out_dir:, leg_timeout:)
    log_rel = File.join("logs", "#{version}.log")
    log_abs = File.join(out_dir, log_rel)
    entry = {
      "version" => version,
      "log" => log_rel,
      "status" => nil
    }
    if raw_path.nil? || raw_path.empty?
      entry["status"] = "MISSING"
      entry["error"] = "required CRuby leg was not provided"
      write_log(log_abs, "CRuby #{version}: MISSING - required CRuby leg was not provided\n")
      return entry
    end

    expanded = File.expand_path(raw_path, root)
    entry["ruby_path"] = expanded
    unless File.file?(expanded) && File.executable?(expanded)
      entry["status"] = "MISSING_EXECUTABLE"
      entry["error"] = "recorded Ruby executable is absent or not executable: #{expanded}"
      write_log(log_abs, "CRuby #{version}: MISSING_EXECUTABLE - #{entry['error']}\n")
      return entry
    end

    leg_dir = File.join(out_dir, "versions", version)
    FileUtils.rm_rf(leg_dir)
    FileUtils.mkdir_p(leg_dir)
    FileUtils.mkdir_p(File.join(out_dir, "logs"))
    env, isolation = isolated_env(expanded, leg_dir, root)
    entry.merge!(isolation)

    version_log_abs = File.join(out_dir, "logs", "#{version}.ruby.log")
    begin
      version_result = BoundedRun.run(
        [expanded, "-v"], env: env, log: version_log_abs, deadline: 30, chdir: root
      )
    rescue SystemCallError => e
      entry["status"] = "SPAWN_FAILED"
      entry["error"] = "could not execute #{expanded}: #{e.class}: #{e.message}"
      write_log(log_abs, "CRuby #{version}: SPAWN_FAILED - #{entry['error']}\n")
      return entry
    end
    version_output = File.file?(version_log_abs) ? File.read(version_log_abs).strip : ""
    entry["ruby_version_output"] = version_output
    entry["ruby_version_probe_exit"] = version_result.status.exitstatus
    entry["ruby_version_probe_timed_out"] = version_result.timed_out
    if version_result.timed_out || !version_result.status.success?
      entry["status"] = "VERSION_PROBE_FAILED"
      entry["error"] = "ruby -v probe failed for #{expanded} (exit #{version_result.status.exitstatus.inspect}, " \
                       "timed_out=#{version_result.timed_out})"
      write_log(log_abs, "CRuby #{version}: VERSION_PROBE_FAILED - #{entry['error']}\n" \
                         "ruby -v output:\n#{version_output}\n")
      return entry
    end

    probe_log_abs = File.join(out_dir, "logs", "#{version}.probe.log")
    begin
      probe_result = BoundedRun.run(
        [expanded, "-e", "print RUBY_VERSION"],
        env: env, log: probe_log_abs, deadline: 30, chdir: root
      )
    rescue SystemCallError => e
      entry["status"] = "VERSION_PROBE_FAILED"
      entry["error"] = "could not resolve Ruby version from #{expanded}: #{e.class}: #{e.message}"
      write_log(log_abs, "CRuby #{version}: VERSION_PROBE_FAILED - #{entry['error']}\n" \
                         "ruby -v output:\n#{version_output}\n")
      return entry
    end
    probe_output = File.file?(probe_log_abs) ? File.read(probe_log_abs).strip : ""
    entry["resolved_version"] = probe_output
    probe_failed = probe_result.timed_out || !probe_result.status.success?
    if probe_failed
      entry["status"] = "VERSION_PROBE_FAILED"
      entry["error"] = "could not resolve Ruby version from #{expanded} (exit #{probe_result.status.exitstatus.inspect})"
      write_log(log_abs, "CRuby #{version}: VERSION_PROBE_FAILED - #{entry['error']}\n" \
                         "ruby -v output:\n#{version_output}\nprobe output:\n#{probe_output}\n")
      return entry
    end
    if probe_output != version
      entry["status"] = "VERSION_MISMATCH"
      entry["error"] = "expected CRuby #{version}, resolved #{probe_output.inspect}"
      write_log(log_abs, "CRuby #{version}: VERSION_MISMATCH - #{entry['error']}\n" \
                         "ruby -v output:\n#{version_output}\n")
      return entry
    end
    unless version_description_matches?(version_output, version)
      entry["status"] = "VERSION_DESCRIPTION_MISMATCH"
      entry["error"] = "expected ruby -v to report exact CRuby #{version}, got #{version_output.lines.first.to_s.strip.inspect}"
      write_log(log_abs, "CRuby #{version}: VERSION_DESCRIPTION_MISMATCH - #{entry['error']}\n" \
                         "ruby -v output:\n#{version_output}\n")
      return entry
    end

    begin
      result = BoundedRun.run(
        [expanded, check_path], env: env, log: log_abs, deadline: leg_timeout, chdir: root
      )
    rescue SystemCallError => e
      entry["status"] = "SPAWN_FAILED"
      entry["error"] = "could not execute check under #{expanded}: #{e.class}: #{e.message}"
      entry["timed_out"] = false
      write_log(log_abs, "CRuby #{version}: SPAWN_FAILED - #{entry['error']}\n")
      return entry
    end
    status = result.status
    entry["timed_out"] = result.timed_out
    entry["exit_status"] = status.exitstatus
    entry["signal"] = status.termsig if status.signaled?
    entry["status"] = if result.timed_out && status.signaled?
                        "TIMEOUT"
                      elsif status.success?
                        "PASS"
                      else
                        "FAIL"
                      end
    entry
  end

  def main(argv)
    options = parse_args(argv)
    root = File.expand_path(options[:root])
    pins_path = File.expand_path(options[:pins], root)
    check_path = File.expand_path(options[:check], root)
    out_dir = File.expand_path(options[:out], root)
    raise UsageError, "root directory not found: #{root}" unless File.directory?(root)
    safe_out_dir!(root, out_dir)
    raise UsageError, "check script not found: #{check_path}" unless File.file?(check_path)

    expected = expected_versions(pins_path)
    provided = {}
    errors = []
    options[:legs].each do |version, path|
      if provided.key?(version)
        errors << "duplicate CRuby leg provided: #{version}"
        next
      end
      provided[version] = path
    end
    (provided.keys - expected).sort.each do |version|
      errors << "unexpected CRuby leg provided (not in pins supported_series): #{version}"
    end

    FileUtils.rm_rf(out_dir)
    FileUtils.mkdir_p(out_dir)

    legs = expected.map do |version|
      entry = run_leg(
        version, provided[version], expected: expected, root: root,
        check_path: check_path, out_dir: out_dir, leg_timeout: options[:leg_timeout]
      )
      puts "=== CRuby #{version}: #{entry['status']} ==="
      log_abs = File.join(out_dir, entry["log"])
      puts File.read(log_abs) if File.file?(log_abs)
      entry
    end

    failures = errors.dup
    legs.each do |leg|
      failures << "CRuby #{leg['version']} status #{leg['status']} (required PASS)" unless leg["status"] == "PASS"
    end
    seen = legs.map { |leg| leg["version"] }
    if seen.sort != expected.sort
      failures << "leg set mismatch: expected #{expected.inspect}, recorded #{seen.inspect}"
    end
    aggregate = failures.empty? ? "PASS" : "FAIL"

    results = {
      "schema" => SCHEMA,
      "generated_at" => Time.now.utc.iso8601,
      "check" => options[:check],
      "pins" => options[:pins],
      "expected_versions" => expected,
      "leg_timeout_seconds" => options[:leg_timeout],
      "legs" => legs,
      "errors" => errors,
      "failures" => failures,
      "aggregate" => aggregate
    }
    results_path = File.join(out_dir, "results.json")
    File.write(results_path, JSON.pretty_generate(results) + "\n")

    pass_count = legs.count { |leg| leg["status"] == "PASS" }
    puts "scaffold-macos: #{aggregate} (#{pass_count}/#{expected.size} CRuby legs PASS)"
    failures.each { |failure| puts "  FAIL #{failure}" }
    aggregate == "PASS" ? 0 : 1
  rescue UsageError, JSON::ParserError => e
    warn "cruby_matrix_runner: #{e.message}"
    usage
    2
  end
end

if __FILE__ == $PROGRAM_NAME
  exit CrubyMatrixRunner.main(ARGV)
end
