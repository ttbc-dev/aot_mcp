#!/usr/bin/env ruby
# frozen_string_literal: true

# Fail-closed scaffold aggregate gate (issue #109).
#
# Evaluates the GitHub Actions `needs.<job>.result` values for the
# required scaffold jobs plus the consolidated macOS per-version result
# artifact. Any job result other than `success` (failed, cancelled,
# skipped, missing or empty) fails. The macOS result file must contain
# exactly one PASS record for every expected supported CRuby patch with a
# matching resolved version and zero exit status.
#
#   ruby tools/ci_aggregate.rb \
#     --require-job "scaffold-linux=success" \
#     --require-job "scaffold-macos=success" \
#     --macos-results .tmp/scaffold-macos-results/results.json \
#     --expected-versions "3.4.13,4.0.10,4.1.0" \
#     --out .tmp/scaffold-aggregate/results.json

require "fileutils"
require "json"
require "time"

module CiAggregate
  SCHEMA = "ruby-mcp-ci-aggregate/1"
  REQUIRED_STATUS = "success"

  class UsageError < StandardError; end

  module_function

  def usage
    warn "usage: ci_aggregate.rb --require-job NAME=RESULT [--require-job ...] " \
         "[--macos-results PATH --expected-versions V1,V2,...] [--out PATH]"
  end

  def parse_args(argv)
    options = { required_jobs: [], macos_results: nil, expected_versions: nil, out: nil }
    args = argv.dup
    until args.empty?
      flag = args.shift
      case flag
      when "--require-job"
        raw = args.shift || raise(UsageError, "--require-job requires NAME=RESULT")
        name, result = raw.to_s.split("=", 2)
        if name.nil? || name.empty? || result.nil?
          raise UsageError, "--require-job must be NAME=RESULT: #{raw.inspect}"
        end
        options[:required_jobs] << [name, result]
      when "--macos-results"
        options[:macos_results] = args.shift || raise(UsageError, "--macos-results requires a value")
      when "--expected-versions"
        raw = args.shift || raise(UsageError, "--expected-versions requires a value")
        versions = raw.to_s.split(",").map(&:strip)
        if versions.empty? || versions.any?(&:empty?)
          raise UsageError, "--expected-versions must be a comma-separated list: #{raw.inspect}"
        end
        options[:expected_versions] = versions
      when "--out"
        options[:out] = args.shift || raise(UsageError, "--out requires a value")
      when "--help", "-h"
        usage
        exit 0
      else
        raise UsageError, "unknown argument: #{flag.inspect}"
      end
    end
    raise UsageError, "at least one --require-job is required" if options[:required_jobs].empty?
    if options[:expected_versions] && options[:expected_versions].uniq.size != options[:expected_versions].size
      raise UsageError, "--expected-versions contains duplicates"
    end
    if options[:macos_results] && options[:expected_versions].nil?
      raise UsageError, "--macos-results requires --expected-versions"
    end
    options
  end

  def validate_macos_log(leg, version, root_dir, failures)
    log = leg["log"]
    unless log.is_a?(String) && !log.empty?
      failures << "macOS CRuby #{version} missing per-version log record path"
      return
    end
    if log.start_with?("/") || log.match?(/\A[A-Za-z]:[\\\/]/) ||
       log.split(%r{[\\/]}).include?("..")
      failures << "macOS CRuby #{version} log path must be relative without traversal: #{log.inspect}"
      return
    end
    log_path = File.join(root_dir, log)
    unless File.file?(log_path) && File.size(log_path).positive?
      failures << "macOS CRuby #{version} per-version log file is missing or empty: #{log}"
    end
  end

  def validate_macos_results(path, expected_versions, failures)
    unless File.file?(path)
      failures << "required macOS results file is missing: #{path}"
      return nil
    end
    root_dir = File.dirname(File.expand_path(path))
    begin
      doc = JSON.parse(File.read(path))
    rescue JSON::ParserError => e
      failures << "macOS results file is not valid JSON: #{e.message.lines.first&.strip}"
      return nil
    end
    unless doc.is_a?(Hash)
      failures << "macOS results file is not a JSON object"
      return nil
    end
    failures << "macOS results schema is #{doc['schema'].inspect}, expected ruby-mcp-scaffold-macos-results/1" unless doc["schema"] == "ruby-mcp-scaffold-macos-results/1"
    failures << "macOS results aggregate is #{doc['aggregate'].inspect}, expected PASS" unless doc["aggregate"] == "PASS"
    unless Array(doc["errors"]).empty?
      failures << "macOS results contains runner errors: #{Array(doc['errors']).join('; ')}"
    end
    recorded_expected = Array(doc["expected_versions"])
    unless recorded_expected.sort == expected_versions.sort
      failures << "macOS results expected_versions #{recorded_expected.inspect} do not match #{expected_versions.inspect}"
    end
    legs = doc["legs"]
    unless legs.is_a?(Array) && !legs.empty?
      failures << "macOS results contains no leg records"
      return doc
    end

    counts = Hash.new(0)
    legs.each do |leg|
      unless leg.is_a?(Hash)
        failures << "macOS results contains a non-object leg record"
        next
      end
      version = leg["version"].to_s
      unless expected_versions.include?(version)
        failures << "macOS results contains unexpected CRuby leg #{version.inspect}"
        next
      end
      counts[version] += 1
      unless leg["status"] == "PASS"
        failures << "macOS CRuby #{version} status is #{leg['status'].inspect}, required PASS"
      end
      unless leg["resolved_version"] == version
        failures << "macOS CRuby #{version} resolved version is #{leg['resolved_version'].inspect}"
      end
      unless leg["exit_status"] == 0
        failures << "macOS CRuby #{version} exit status is #{leg['exit_status'].inspect}, required 0"
      end
      failures << "macOS CRuby #{version} timed out" if leg["timed_out"]
      validate_macos_log(leg, version, root_dir, failures)
    end
    expected_versions.each do |version|
      if counts[version].zero?
        failures << "missing required macOS CRuby leg #{version}"
      elsif counts[version] > 1
        failures << "duplicate macOS CRuby leg #{version} (#{counts[version]} records)"
      end
    end
    doc
  end

  def main(argv)
    options = parse_args(argv)
    failures = []
    job_results = {}
    options[:required_jobs].each do |name, result|
      job_results[name] = result
      next if result == REQUIRED_STATUS

      failures << "required job #{name} result is #{result.inspect}, required #{REQUIRED_STATUS.inspect}"
    end

    macos_doc = nil
    if options[:macos_results]
      macos_doc = validate_macos_results(
        File.expand_path(options[:macos_results]), options[:expected_versions], failures
      )
    end

    verdict = failures.empty? ? "PASS" : "FAIL"
    output = {
      "schema" => SCHEMA,
      "generated_at" => Time.now.utc.iso8601,
      "required_jobs" => job_results,
      "expected_macos_versions" => options[:expected_versions],
      "macos_results" => macos_doc && {
        "schema" => macos_doc["schema"],
        "aggregate" => macos_doc["aggregate"],
        "legs" => Array(macos_doc["legs"]).map do |leg|
          leg.is_a?(Hash) ? leg.slice("version", "status", "resolved_version", "exit_status", "timed_out", "log") : nil
        end.compact
      },
      "failures" => failures,
      "verdict" => verdict
    }
    if options[:out]
      out_path = File.expand_path(options[:out])
      FileUtils.mkdir_p(File.dirname(out_path))
      File.write(out_path, JSON.pretty_generate(output) + "\n")
    end

    job_results.each { |name, result| puts "required job #{name}: #{result}" }
    if macos_doc
      Array(macos_doc["legs"]).each do |leg|
        next unless leg.is_a?(Hash)
        puts "macOS CRuby #{leg['version']}: #{leg['status']} (resolved=#{leg['resolved_version'].inspect})"
      end
    end
    failures.each { |failure| puts "  FAIL #{failure}" }
    puts "ci-aggregate: #{verdict} (#{failures.size} failure(s))"
    verdict == "PASS" ? 0 : 1
  rescue UsageError => e
    warn "ci_aggregate: #{e.message}"
    usage
    2
  end
end

if __FILE__ == $PROGRAM_NAME
  exit CiAggregate.main(ARGV)
end
