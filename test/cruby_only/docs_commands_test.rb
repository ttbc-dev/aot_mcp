#!/usr/bin/env ruby
# frozen_string_literal: true

# M4-E public documentation and command controls (issue #71).
# Plain-Ruby assertions driving the actual example scripts from a fresh
# copy (lib + examples only) and checking the public documentation set
# for required content, links and private/stale references. Prints
# "docs_commands: PASS" only when every control holds.

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

Encoding.default_external = Encoding::UTF_8

ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = ENV["RUBY"] && !ENV["RUBY"].empty? ? ENV["RUBY"] : RbConfig.ruby
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def clean_env
  {
    "RUBYLIB" => nil, "RUBYOPT" => nil,
    "GEM_HOME" => nil, "GEM_PATH" => nil
  }
end

def run_server(script, session_rel, dir)
  input = File.binread(File.join(dir, session_rel))
  out, err, status = Open3.capture3(
    clean_env, RUBY_BIN, script,
    chdir: dir, stdin_data: input
  )
  [out, err, status]
end

# --- fresh-copy example commands -------------------------------------

Dir.mktmpdir("docs-commands") do |dir|
  FileUtils.cp_r(File.join(ROOT, "lib"), File.join(dir, "lib"))
  FileUtils.cp_r(File.join(ROOT, "examples"), File.join(dir, "examples"))

  out, err, status = run_server("examples/stdio_server.rb",
                                "examples/stdio_server/session.jsonl", dir)
  replies = out.lines.map { |line| JSON.parse(line) } rescue []
  report("README quickstart: reference server from fresh copy exits 0, no stderr, 5 JSON replies",
         status.success? && err.empty? && replies.length == 5 &&
         replies[1].dig("result", "tools").map { |t| t["name"] } == %w[echo status word_count] &&
         replies[2].dig("result", "content", 0, "text") == "echo:clean-smoke" &&
         replies[3].dig("result", "content", 0, "text") == "words:3" &&
         replies[4].dig("result", "structuredContent") == { "status" => "ok", "server" => "ruby-mcp-example" },
         "exit=#{status.exitstatus} err=#{err.lines.first&.strip}")

  out, err, status = run_server("examples/quickstart_server.rb",
                                "examples/quickstart/session.jsonl", dir)
  replies = out.lines.map { |line| JSON.parse(line) } rescue []
  report("README quickstart: independent multi-tool example from fresh copy serves tools/results/errors",
         status.success? && err.empty? && replies.length == 5 &&
         replies[0].dig("result", "serverInfo", "name") == "ruby-mcp-quickstart" &&
         replies[1].dig("result", "tools").map { |t| t["name"] } == %w[add repeat] &&
         replies[2].dig("result", "structuredContent") == { "sum" => 5 } &&
         replies[3].dig("result", "content", 0, "text") == "repeat:ababab" &&
         replies[4].dig("result", "isError") == true &&
         replies[4].dig("result", "content", 0, "text").include?("Invalid arguments for tool add"),
         "exit=#{status.exitstatus} err=#{err.lines.first&.strip}")

  # Extracted-archive source layout (same layout package.sh stages).
  pkg = File.join(dir, "extracted")
  FileUtils.mkdir_p(File.join(pkg, "examples/stdio_server/tools"))
  FileUtils.cp_r(File.join(ROOT, "lib/."), File.join(pkg, "lib"))
  FileUtils.cp(File.join(ROOT, "examples/stdio_server.rb"), File.join(pkg, "examples/stdio_server.rb"))
  Dir.glob(File.join(ROOT, "examples/stdio_server/tools/*.rb")).each do |src|
    FileUtils.cp(src, File.join(pkg, "examples/stdio_server/tools", File.basename(src)))
  end
  FileUtils.cp(File.join(ROOT, "examples/stdio_server/session.jsonl"),
               File.join(pkg, "examples/session.jsonl"))
  FileUtils.cp(File.join(ROOT, "README.dist.txt"), File.join(pkg, "README.txt"))
  out, err, status = run_server("examples/stdio_server.rb", "examples/session.jsonl", pkg)
  replies = out.lines.map { |line| JSON.parse(line) } rescue []
  report("archive README command: bundled source layout runs the reference server under CRuby",
         status.success? && err.empty? && replies.length == 5 &&
         replies[2].dig("result", "content", 0, "text") == "echo:clean-smoke",
         "exit=#{status.exitstatus} err=#{err.lines.first&.strip}")
end

# --- documentation content and hygiene --------------------------------

def read(rel)
  File.read(File.join(ROOT, rel))
end

result_doc = read("docs/results/2026-12-30-ruby-41-support.md")
report("Ruby 4.1 result separates completed 6-leg CI from final-head queue cancellations",
       result_doc.include?("Scaffold PR CI run `52617486836`") &&
       result_doc.include?("all 6 legs PASS") &&
       result_doc.include?("Final-head Scaffold PR CI run `52632893380`") &&
       result_doc.include?("cancelled in runner queue") &&
       result_doc.include?("not claimed as PASS") &&
       result_doc.include?("| NOT RUN |") &&
       !result_doc.include?("PARTIAL / macOS queue-cancelled") &&
       !result_doc.include?("PASS via retries (see PR checks)") &&
       !result_doc.include?("PR #108 checks"))

readme = read("README.md")
readme_markers = [
  "Supported feature matrix", "Quickstart from a fresh checkout",
  "Independently authored multi-tool example", "stdio client setup",
  "Native compilation with the pinned Spinel toolchain",
  "Release archive and example binary usage", "Build and test commands",
  "Execution, resource bounds and security responsibilities",
  "Unsupported features", "Troubleshooting", "License and attribution",
  "MCP 2025-11-25", "CRuby", "Spinel", "Synchronous",
  "MIT OR Apache-2.0", "either license at the user's option",
  "not affiliated with or endorsed",
  "docs/api-reference.md", "docs/release-notes/v0.1.0.md",
  "CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md",
  "NOTICE", "THIRD_PARTY.md", "docs/licensing.md",
  "docs/provenance-audit.md"
]
report("README covers public quickstart, API, matrix, limits, troubleshooting and links",
       readme_markers.all? { |m| readme.include?(m) })

dist_readme = read("README.dist.txt")
dist_markers = [
  "Quickstart: native binary", "Quickstart: run from source",
  "Verify the artifact identity", "Example consumer and client setup",
  "Support limits and security responsibilities", "Troubleshooting",
  "Project license and notices", "MIT OR Apache-2.0",
  "either license at the user's option", "Copyright (c) 2026 TTBC",
  "LICENSE-MIT", "LICENSE-APACHE", "NOTICE", "THIRD_PARTY.md", "licenses/"
]
report("archive README is self-contained with commands, checksum, limits and notices",
       dist_markers.all? { |m| dist_readme.include?(m) } &&
       !dist_readme.include?("docs/") &&
       !dist_readme.include?("ALL RIGHTS RESERVED"))

report("public docs distinguish release target ABI from local host build floor",
       readme.include?("built and verified on the matching target runners") &&
       readme.include?("minos 26.0") &&
       dist_readme.include?("matching target runner") &&
       !dist_readme.include?("ABI floor is the one recorded in manifest.json") &&
       read("docs/release-notes/v0.1.0.md").include?("built and verified on the matching target runners") &&
       read("docs/release-notes/v0.1.0.md").include?("minos 26.0"))

contributing = read("CONTRIBUTING.md")
report("CONTRIBUTING covers inbound license, setup, tests, bug and security reporting",
       ["Inbound license", "MIT OR Apache-2.0", "same dual license",
        "Development setup", "Tests and checks", "Bug reports and feature requests",
        "Pull request guidelines", "SECURITY.md", "make check",
        "3.4.x, 4.0.x or 4.1.x"].all? { |m| contributing.include?(m) })
report("public support docs record verified CRuby 4.1.0 support and the separate Spinel build host",
       readme.include?("CRuby **3.4.x**, **4.0.x** and **4.1.x**") &&
       readme.include?("tested patches: 3.4.13, 4.0.10 and 4.1.0") &&
       readme.include?("is CRuby 4.1.0 with `--enable-frozen-string-literal`") &&
       contributing.include?("development runtime is **4.1.0**") &&
       contributing.include?("CRuby 4.0.10 build host") &&
       dist_readme.include?("CRuby 3.4.13, 4.0.10 and 4.1.0") &&
       dist_readme.include?("3.4.x, 4.0.x and 4.1.x") &&
       read("docs/api-reference.md").include?("CRuby 3.4.x, 4.0.x and 4.1.x") &&
       read("docs/product-direction.md").include?("CRuby **3.4.x, 4.0.x and 4.1.x**") &&
       read("docs/pins/toolchain.json").include?('"version": "4.1.0"') &&
       read("CHANGELOG.md").include?("CRuby **4.1.x** support") &&
       read("CHANGELOG.md").include?("Spinel compiler build host stays CRuby 4.0.10"))

security = read("SECURITY.md")
report("SECURITY documents private vulnerability reporting route and scope",
       ["Reporting a vulnerability", "private vulnerability reporting",
        "Security → Report a vulnerability", "do not",
        "Scope and consumer responsibilities"].all? { |m| security.include?(m) })

changelog = read("CHANGELOG.md")
release_notes = read("docs/release-notes/v0.1.0.md")
report("historical v0.1.0 release notes remain unchanged",
       release_notes.include?("CRuby 3.4.x and 4.0.x") &&
       !release_notes.include?("4.1.x"))
report("CHANGELOG and v0.1.0 release notes cover supported surface, breaking changes, limits, license and attribution",
       [changelog, release_notes].all? do |doc|
         ["v0.1.0", "MCP 2025-11-25", "CRuby 3.4.x and 4.0.x",
          "Breaking changes", "Known limitations", "MIT OR Apache-2.0",
          "not affiliated with or endorsed", "THIRD_PARTY.md"].all? { |m| doc.include?(m) }
       end)

examples_readme = read("examples/README.md")
roadmap = read("docs/roadmap.md")
agents = read("AGENTS.md")
report("roadmap and working agreement record #98 remediation completion consistently",
       roadmap.include?("#98/M4-D") &&
       roadmap.include?("public-surface re-audit is **PASS**") && roadmap.include?("visibility change remains **BLOCKED**") &&
       agents.include?("#98 completed the") &&
       agents.include?("restricted evidence storage outside the repository"))

report("examples README documents both independent examples and no stale placeholder",
       examples_readme.include?("stdio_server.rb") &&
       examples_readme.include?("quickstart_server.rb") &&
       examples_readme.include?("public API") &&
       !examples_readme.include?("Empty until M2"))

templates = %w[.github/ISSUE_TEMPLATE/bug_report.md .github/ISSUE_TEMPLATE/feature_request.md]
report("bug and feature issue templates exist",
       templates.all? { |rel| File.file?(File.join(ROOT, rel)) })

public_docs = {
  "README.md" => readme,
  "README.dist.txt" => dist_readme,
  "CONTRIBUTING.md" => contributing,
  "SECURITY.md" => security,
  "CHANGELOG.md" => changelog,
  "docs/release-notes/v0.1.0.md" => release_notes,
  "examples/README.md" => examples_readme
}
private_markers = ["shimpeiws/", "spike-spinel-devflow", "spike-eval-free-mcp",
                   "ttbc-dev/dan", "blacksmith"]
leaks = public_docs.filter_map do |rel, text|
  hits = private_markers.select { |m| text.downcase.include?(m.downcase) }
  "#{rel}: #{hits.join(',')}" unless hits.empty?
end
report("new public docs contain no private repository/CI references",
       leaks.empty?, leaks.join("; "))

m0_only = ["make slice-dist", "slice-dist-verify", "spinel-compat", "Fluxpinel"]
m0_hits = ["README.md", "README.dist.txt", "CONTRIBUTING.md", "SECURITY.md",
           "CHANGELOG.md", "docs/release-notes/v0.1.0.md", "examples/README.md"]
         .filter_map do |rel|
  text = public_docs[rel]
  hits = m0_only.select { |m| text.include?(m) }
  "#{rel}: #{hits.join(',')}" unless hits.empty?
end
report("public docs contain no M0-only/internal experiment commands or claims",
       m0_hits.empty?, m0_hits.join("; "))

# Tracked M4-E evidence logs must be normalized (no host/repo/temp paths).
evidence_dir = File.join(ROOT, "docs/results/2026-12-26-m4-e-public-docs")
evidence_files = Dir.glob(File.join(evidence_dir, "*")).select { |path| File.file?(path) }.sort
local_patterns = [
  %r{/Users/}, %r{/home/}, %r{/var/folders/}, %r{/private/var/},
  %r{/private/tmp}, %r{/tmp/}, %r{\$HOME/}, %r{~/}, %r{ruby-mcp-issue-}
]
evidence_leaks = evidence_files.filter_map do |path|
  text = File.read(path)
  hits = local_patterns.select { |re| text.match?(re) }.map(&:source)
  "#{File.basename(path)}: #{hits.join(',')}" unless hits.empty?
end
report("M4-E evidence logs have normalized local paths",
       !evidence_files.empty? && evidence_leaks.empty?,
       evidence_leaks.join("; "))

result_doc_text = read("docs/results/2026-12-26-m4-e-public-docs.md")
tested_rev = result_doc_text[/Tested implementation revision:\s*`([0-9a-f]{40})`/, 1]
fresh_log = File.read(File.join(evidence_dir, "fresh-checkout-commands.log"))
fresh_rev = fresh_log[/== fresh checkout: ([0-9a-f]{40}) ==/, 1]
report("fresh-checkout evidence commit matches the result doc tested revision",
       !tested_rev.nil? && tested_rev == fresh_rev,
       "result=#{tested_rev.inspect} log=#{fresh_rev.inspect}")

Dir.mktmpdir("native-quickstart-diag") do |tmp|
  fake_compiler = File.join(tmp, "fake-spinel")
  File.write(fake_compiler, <<~'SH')
    #!/bin/sh
    pwd >&2
    echo 'fake compiler diagnostic: broken example' >&2
    i=1
    while [ "$i" -le 30 ]; do
      printf 'noise line %02d\n' "$i" >&2
      i=$((i + 1))
    done
    exit 1
  SH
  File.chmod(0o755, fake_compiler)
  out, err, status = Open3.capture3(
    { "RUBY" => RUBY_BIN }, RUBY_BIN,
    File.join(ROOT, "tools/native_quickstart_check.rb"),
    "--spinel", fake_compiler, "--ref", "HEAD",
    chdir: ROOT
  )
  combined = out + err
  real_tmp = File.realpath(tmp)
  report("native quickstart compile failures expose bounded path-redacted compiler diagnostics",
         !status.success? &&
         combined.include?("COMPILE-FAIL") &&
         combined.include?("fake compiler diagnostic: broken example") &&
         combined.include?("<checkout>") &&
         combined.include?("noise line 30") &&
         combined.include?("diagnostics truncated") &&
         !combined.include?("noise line 15") &&
         !combined.include?(tmp) &&
         !combined.include?(real_tmp) &&
         !combined.include?("/ruby-mcp-quickstart"))
end

puts
if FAILED.empty?
  puts "docs_commands: PASS"
else
  puts "docs_commands: #{FAILED.length} failure(s)"
  exit 1
end
