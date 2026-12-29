#!/usr/bin/env ruby
# frozen_string_literal: true

# Fresh-checkout native quickstart verification (#71/#98).
#
#   ruby tools/native_quickstart_check.rb [--require] [--spinel PATH]
#     [--ref REV]
#
# Exports the exact committed tree (default HEAD) with `git archive`
# into a fresh temporary directory, then runs the documented README
# native-quickstart compile/run commands with the pinned Spinel binary:
#   - examples/stdio_server.rb -> .tmp/native/stdio_server + session
#   - examples/quickstart_server.rb -> .tmp/native/quickstart_server
#     + session
# Both executions must produce the authored MCP 2025-11-25 replies and
# exit 0. Local absence of the pinned compiler reports NOT RUN unless
# --require is passed (CI uses --require so missing evidence fails).

require "fileutils"
require "json"
require "open3"
require "optparse"
require "tmpdir"

ROOT = File.expand_path("..", __dir__)
SPINEL_PIN = File.join(ROOT, "tools", "spinel_pin.sh")

def failure(message)
  warn "native-quickstart: FAIL - #{message}"
  1
end

def parse_lines(stdout)
  stdout.each_line.map do |line|
    JSON.parse(line)
  end
end

def check_reference(replies)
  replies.length == 5 &&
    replies[0].dig("result", "serverInfo", "name") == "ruby-mcp-example" &&
    replies[1].dig("result", "tools").map { |t| t["name"] } == %w[echo status word_count] &&
    replies[2].dig("result", "content", 0, "text") == "echo:clean-smoke" &&
    replies[3].dig("result", "content", 0, "text") == "words:3" &&
    replies[4].dig("result", "structuredContent") == { "status" => "ok", "server" => "ruby-mcp-example" }
end

def check_quickstart(replies)
  replies.length == 5 &&
    replies[0].dig("result", "serverInfo", "name") == "ruby-mcp-quickstart" &&
    replies[1].dig("result", "tools").map { |t| t["name"] } == %w[add repeat] &&
    replies[2].dig("result", "structuredContent") == { "sum" => 5 } &&
    replies[3].dig("result", "content", 0, "text") == "repeat:ababab" &&
    replies[4].dig("result", "isError") == true &&
    replies[4].dig("result", "content", 0, "text").to_s.include?("Invalid arguments for tool add")
end

def run_case(spinel, work, name, script, session, checker)
  FileUtils.mkdir_p(File.join(work, ".tmp/native"))
  target = ".tmp/native/#{name}"
  compile_out, compile_err, compile_status = Open3.capture3(
    spinel, script, "-I", "lib", "-o", target, chdir: work
  )
  unless compile_status.success? && File.executable?(File.join(work, target))
    reason = if compile_status.success?
               "compiler exited 0 without executable #{target}"
             else
               "compiler exited #{compile_status.exitstatus}"
             end
    checkout_real = begin
      File.realpath(work)
    rescue SystemCallError
      nil
    end
    redactions = [work, checkout_real, ENV["HOME"], Dir.tmpdir]
                 .compact.uniq.reject(&:empty?).sort_by { |prefix| -prefix.length }
    raw_lines = (compile_out + compile_err).lines
    selected = if raw_lines.length > 20
                 raw_lines.first(10) + ["  ... (diagnostics truncated) ...\n"] + raw_lines.last(10)
               else
                 raw_lines
               end
    diagnostics = selected.map do |line|
      redacted = line.rstrip
      redactions.each do |prefix|
        replacement = prefix == ENV["HOME"] ? "$HOME" : (prefix == Dir.tmpdir ? "<tmp>" : "<checkout>")
        redacted = redacted.gsub(prefix, replacement)
      end
      redacted
    end
    warn "native-quickstart: COMPILE-FAIL #{script} (#{reason})"
    diagnostics.each { |line| warn "  #{line}" } unless diagnostics.empty?
    return "COMPILE-FAIL (#{script})"
  end
  input = File.binread(File.join(work, session))
  stdout, stderr, status = Open3.capture3(
    File.join(work, target), chdir: work, stdin_data: input
  )
  return "FAIL (#{script} exited #{status.exitstatus})" unless status.success?
  return "FAIL (#{script} wrote stderr)" unless stderr.empty?

  replies = begin
    parse_lines(stdout)
  rescue JSON::ParserError
    return "FAIL (#{script} emitted non-JSON stdout)"
  end
  return "FAIL (#{script} replies differ from authored expectation)" unless checker.call(replies)

  "PASS (#{script})"
end

options = { require_tool: false, spinel: ENV["SPINEL"], ref: "HEAD" }
OptionParser.new do |opts|
  opts.banner = "Usage: ruby tools/native_quickstart_check.rb [options]"
  opts.on("--require", "Fail when the pinned Spinel toolchain is absent") { options[:require_tool] = true }
  opts.on("--spinel PATH", "Pinned Spinel binary") { |v| options[:spinel] = v }
  opts.on("--ref REV", "Git revision to export (default HEAD)") { |v| options[:ref] = v }
end.parse!(ARGV)

spinel = options[:spinel]
if spinel.nil? || spinel.empty?
  out, status = Open3.capture2e(SPINEL_PIN, "--bin", chdir: ROOT)
  spinel = out.strip if status.success?
end
unless spinel && File.executable?(spinel)
  message = "native quickstart: NOT RUN - pinned Spinel toolchain absent"
  if options[:require_tool]
    warn "native-quickstart: FAIL - pinned Spinel toolchain absent (--require)"
    exit 1
  end
  puts message
  exit 0
end

Dir.mktmpdir("ruby-mcp-quickstart") do |tmp|
  archive = File.join(tmp, "source.tar")
  out, err, status = Open3.capture3("git", "-C", ROOT, "archive", "--format=tar",
                                    "--output=#{archive}", options[:ref])
  exit(failure("git archive failed: #{(out + err).lines.first&.strip}")) unless status.success?

  work = File.join(tmp, "checkout")
  FileUtils.mkdir_p(work)
  out, err, status = Open3.capture3("tar", "-xf", archive, "-C", work)
  exit(failure("archive extract failed: #{(out + err).lines.first&.strip}")) unless status.success?

  results = [
    run_case(spinel, work, "stdio_server", "examples/stdio_server.rb",
             "examples/stdio_server/session.jsonl", method(:check_reference)),
    run_case(spinel, work, "quickstart_server", "examples/quickstart_server.rb",
             "examples/quickstart/session.jsonl", method(:check_quickstart))
  ]
  results.each { |line| puts "native-quickstart: #{line}" }
  if results.all? { |line| line.start_with?("PASS") }
    puts "native-quickstart: PASS (fresh checkout, both documented native examples)"
    exit 0
  end
  exit failure(results.join("; "))
end
