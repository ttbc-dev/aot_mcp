# frozen_string_literal: true

# Scaffold check — runs under plain CRuby (see CONTRIBUTING.md).
#
#   ruby tools/check.rb
#
# Verifies, in order: Ruby syntax of every tracked .rb, the smoke test,
# every probe against its golden output, the pins file structure, and
# that relative links in Markdown docs resolve to tracked files. Native
# (Spinel) verification is a separate Makefile target that honestly
# reports NOT RUN when the toolchain is absent — CRuby success never
# implies native success.

require "json"
require "open3"
require "rbconfig"

ROOT = File.expand_path("..", __dir__)
RUBY = ENV.fetch("RUBY", RbConfig.ruby)

$failures = []

def report(ok, label, detail = nil)
  puts format("%-4s %s%s", ok ? "PASS" : "FAIL", label, detail ? " — #{detail}" : "")
  $failures << label unless ok
end

def ruby_files
  Dir.chdir(ROOT) do
    Dir.glob("{lib,test,probes,tools,experiments,examples}/**/*.rb").sort
  end
end

def check_syntax
  ruby_files.each do |path|
    out, status = Open3.capture2e(RUBY, "-c", File.join(ROOT, path))
    report(status.success?, "syntax #{path}", status.success? ? nil : out.lines.first&.strip)
  end
end

# Shell tooling is parsed by the interpreter its shebang declares, so a
# syntax error is caught here instead of surfacing only under the
# Spinel-toolchain native CI.
def check_shell_syntax
  Dir.chdir(ROOT) do
    Dir.glob("{tools,experiments}/**/*.sh").sort.each do |path|
      shebang = File.open(File.join(ROOT, path), &:readline)
      shell = shebang =~ /bash/ ? "bash" : "sh"
      out, status = Open3.capture2e(shell, "-n", File.join(ROOT, path))
      report(status.success?, "shell syntax #{path}", status.success? ? nil : out.lines.first&.strip)
    end
  end
end

def check_smoke
  out, status = Open3.capture2e(RUBY, File.join(ROOT, "test/smoke_test.rb"), chdir: ROOT)
  report(status.success? && out.include?("smoke: PASS"), "smoke_test",
         status.success? ? nil : out.lines.first&.strip)
end

def check_probes
  Dir.glob(File.join(ROOT, "probes/*.rb")).sort.each do |src|
    name = File.basename(src, ".rb")
    golden = File.join(ROOT, "probes/#{name}.out")
    input = File.join(ROOT, "probes/#{name}.in")
    unless File.exist?(golden)
      report(false, "probe #{name}", "missing #{name}.out")
      next
    end
    stdin_data = File.exist?(input) ? File.binread(input) : nil
    out, _err, status = Open3.capture3(RUBY, src, stdin_data: stdin_data || "", chdir: ROOT)
    if !status.success?
      report(false, "probe #{name}", "exit #{status.exitstatus}")
    elsif out.b != File.binread(golden)
      report(false, "probe #{name}", "output differs from #{name}.out")
    else
      report(true, "probe #{name}")
    end
  end
end

def check_pins
  path = File.join(ROOT, "docs/pins/toolchain.json")
  pins = JSON.parse(File.read(path))
  required = %w[cruby spinel research protocol_revision]
  missing = required.reject { |k| pins.key?(k) }
  report(missing.empty?, "pins structure", missing.empty? ? nil : "missing keys: #{missing.join(",")}")
  commit = pins.dig("spinel", "commit")
  report(commit.is_a?(String) && commit.match?(/\A[0-9a-f]{40}\z/),
         "spinel pin is a full commit SHA", commit.to_s[0, 12])
  # The pin resolver (tools/spinel_pin.sh) reads the same fields with
  # scoped text matching instead of a JSON parser — validate it against
  # the parsed pins so a format drift fails loudly, never silently
  # resolves the wrong toolchain.
  {
    "--ref" => pins.dig("spinel", "ref"),
    "--commit" => commit
  }.each do |flag, want|
    out, status = Open3.capture2e(File.join(ROOT, "tools/spinel_pin.sh"), flag)
    got = status.success? ? out.strip : nil
    report(got == want, "spinel_pin.sh #{flag} == pins #{flag[2..]}", got)
  end
  out, status = Open3.capture2e(File.join(ROOT, "tools/spinel_pin.sh"), "--bin")
  want_bin = File.join(Dir.home, ".local", "spinel-#{pins.dig('spinel', 'ref')}", "bin", "spinel")
  report(status.success? && out.strip == want_bin, "spinel_pin.sh --bin == $HOME/.local/spinel-<ref>/bin/spinel", out.strip)
rescue JSON::ParserError => e
  report(false, "pins structure", e.message)
end

def check_doc_links
  docs = Dir.glob(File.join(ROOT, "{README,AGENTS,CONTRIBUTING,THIRD_PARTY}.md")) +
         Dir.glob(File.join(ROOT, "docs/**/*.md")) +
         Dir.glob(File.join(ROOT, "{experiments,examples,probes,test}/**/*.md"))
  docs.each do |doc|
    base = File.dirname(doc)
      File.read(doc).scan(/\[[^\]]*\]\(([^)#\s]+)\)/).flatten.each do |link|
        next if link =~ %r{\A[a-z]+://} || link.start_with?("mailto:")
        target = File.expand_path(link, base)
      report(File.exist?(target), "link #{link}", "from #{doc.sub("#{ROOT}/", "")}") unless File.exist?(target)
    end
  end
  report(true, "doc links")
end

# Negative-test the verification tooling itself (PR #20 hardening): the
# semantic oracle must reject corrupted wire output and the dependency
# gate must reject off-policy libraries — each tool's --self-test feeds
# deliberately broken inputs and demands rejection.
def check_tool_selftests
  tools = [
    [RUBY, "tools/verify_session.rb"],
    ["bash", "tools/inspect_package.sh"]
  ]
  tools.each do |cmd, script|
    out, status = Open3.capture2e(cmd, File.join(ROOT, script), "--self-test", chdir: ROOT)
    report(status.success?, "self-test #{script}", status.success? ? nil : out.lines.last&.strip)
  end
end

check_syntax
check_shell_syntax
check_smoke
check_probes
check_pins
check_tool_selftests
check_doc_links

puts
if $failures.empty?
  puts "check: all green"
else
  puts "check: #{$failures.size} failure(s)"
  exit 1
end
