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

Encoding.default_external = Encoding::UTF_8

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

# Same contract for Python tooling: a syntax-broken measure.py must fail
# here, not only at dist-measure/CI time. An absent interpreter is a
# recorded SKIP (consistent with the native NOT RUN convention), never a
# silent miss — the check line still prints.
def check_python_syntax
  python = ENV.fetch("PYTHON", "python3")
  Dir.chdir(ROOT) do
    Dir.glob("{tools,experiments}/**/*.py").sort.each do |path|
      out, status = Open3.capture2e(
        python, "-c",
        "import sys; compile(open(sys.argv[1], 'rb').read(), sys.argv[1], 'exec')",
        File.join(ROOT, path))
      report(status.success?, "python syntax #{path}", status.success? ? nil : out.lines.first&.strip)
    end
  end
rescue Errno::ENOENT
  puts "SKIP python syntax (#{python} absent)"
end

# The runtime policy (#23/#31, extended by #103): supported series are
# CRuby 3.4.x, 4.0.x and 4.1.x, with the exact development pin recorded
# in docs/pins/toolchain.json. Every other leg exercises the runtime
# under test (RUBY env, defaulting to the interpreter running this file),
# so an out-of-series interpreter means the whole run verified nothing
# about the support claim — FAIL loudly instead of reporting a
# meaningless green.
def check_runtime
  out, status = Open3.capture2e(RUBY, "-e", "print RUBY_VERSION")
  version = status.success? ? out.strip : nil
  supported = version.is_a?(String) &&
              (version.start_with?("3.4.") ||
               version.start_with?("4.0.") ||
               version.start_with?("4.1."))
  report(supported, "runtime is a supported CRuby series (3.4.x / 4.0.x / 4.1.x)",
         version || "could not resolve RUBY version")
end

def check_smoke
  out, status = Open3.capture2e(RUBY, File.join(ROOT, "test/smoke_test.rb"), chdir: ROOT)
  report(status.success? && out.include?("smoke: PASS"), "smoke_test",
         status.success? ? nil : out.lines.first&.strip)
end

# Product contract tests (issue #24): every test/**/*_test.rb outside
# test/cruby_only/ runs under the same RUBY as the other legs. The
# runner reports per-entry status and exits nonzero on any failure —
# and on zero discovered entries, so a silently skipped suite is
# impossible by construction.
def check_product_tests
  out, status = Open3.capture2e({ "RUBY" => RUBY }, RUBY,
                                File.join(ROOT, "tools/product_test.rb"), chdir: ROOT)
  out.each_line { |line| puts "    #{line}" }
  report(status.success?, "product tests (cruby)")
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
  required = %w[cruby spinel research protocol_revision embedded_components]
  missing = required.reject { |k| pins.key?(k) }
  report(missing.empty?, "pins structure", missing.empty? ? nil : "missing keys: #{missing.join(",")}")
  commit = pins.dig("spinel", "commit")
  report(commit.is_a?(String) && commit.match?(/\A[0-9a-f]{40}\z/),
         "spinel pin is a full commit SHA", commit.to_s[0, 12])
  embedded = pins["embedded_components"]
  json_texts = embedded.is_a?(Hash) ? embedded.dig("ruby_json", "license_texts") : nil
  embedded_ok = embedded.is_a?(Hash) &&
                embedded.dig("mruby", "commit").to_s.match?(/\A[0-9a-f]{40}\z/) &&
                embedded.dig("mruby", "imported_into_spinel_commit").to_s.match?(/\A[0-9a-f]{40}\z/) &&
                embedded.dig("mruby", "license_text_sha256").to_s.match?(/\A[0-9a-f]{64}\z/) &&
                embedded.dig("ruby_json", "commit").to_s.match?(/\A[0-9a-f]{40}\z/) &&
                embedded.dig("ruby_json", "ref").is_a?(String) &&
                !embedded.dig("ruby_json", "ref").to_s.empty? &&
                json_texts.is_a?(Hash) && !json_texts.empty? &&
                json_texts.values.all? { |v| v.to_s.match?(/\A[0-9a-f]{64}\z/) }
  report(embedded_ok, "embedded component pins structure",
         embedded_ok ? nil : "missing/malformed mruby or ruby_json commit/ref")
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
    # A resolver failure must FAIL on its own — without the status check,
    # a missing pins key makes want nil and nil == nil would report PASS.
    report(status.success? && got == want, "spinel_pin.sh #{flag} == pins #{flag[2..]}", got)
  end
  out, status = Open3.capture2e(File.join(ROOT, "tools/spinel_pin.sh"), "--bin")
  want_bin = File.join(Dir.home, ".local", "spinel-#{pins.dig('spinel', 'ref')}", "bin", "spinel")
  report(status.success? && out.strip == want_bin, "spinel_pin.sh --bin == $HOME/.local/spinel-<ref>/bin/spinel", out.strip)
  # The SDK pin resolver gets the same cross-validation — CI resolves the
  # ruby-sdk commit and harness gem through it, so a sed-vs-JSON drift
  # must fail loudly here.
  {
    "--commit" => pins.dig("research", "ruby_sdk", "commit"),
    "--gem-name" => pins.dig("research", "ruby_sdk", "harness_gem_name"),
    "--gem-version" => pins.dig("research", "ruby_sdk", "harness_gem_version")
  }.each do |flag, want|
    out, status = Open3.capture2e(File.join(ROOT, "tools/sdk_pin.sh"), flag)
    got = status.success? ? out.strip : nil
    # Same contract as the spinel_pin loop above: resolver failure or a
    # missing pins key is a FAIL — nil == nil must never report PASS.
    report(status.success? && got == want, "sdk_pin.sh #{flag} == pins ruby_sdk#{flag == '--commit' ? '.commit' : flag.sub('--gem-', '.harness_gem_')}", got)
  end
  # Pinned independent MCP Inspector (M3-D, issue #63): the package,
  # exact version, npm registry integrity and shasum are pinned in the
  # same source-of-truth file so the harness never trusts an unpinned
  # npx/installed version.
  inspector = pins.dig("research", "mcp_inspector")
  inspector_ok = inspector.is_a?(Hash) &&
                 inspector["package"] == "@modelcontextprotocol/inspector" &&
                 inspector["version"].is_a?(String) && !inspector["version"].empty? &&
                 inspector["registry_integrity"].to_s.start_with?("sha512-") &&
                 inspector["registry_shasum"].to_s.match?(/\A[0-9a-f]{40}\z/)
  report(inspector_ok, "mcp_inspector pin structure",
         inspector_ok ? nil : "package/version/registry_integrity/registry_shasum malformed")
rescue JSON::ParserError => e
  report(false, "pins structure", e.message)
end

# The dist-tarball name resolver (M3-B, issue #61) must read the one
# authoritative version source: AotMCP::VERSION in lib/aot_mcp/version.rb.
# Cross-validate the sed-based resolver against the constant, so a
# format drift in either file fails loudly instead of silently naming a
# tarball with a version the server does not report.
def check_dist_name
  out, status = Open3.capture2e(File.join(ROOT, "tools/dist_name.sh"))
  unless status.success?
    report(false, "dist_name.sh resolves", out.lines.first&.strip)
    return
  end
  constant, resolver = nil
  _o, s = Open3.capture2e(RUBY, "-I", File.join(ROOT, "lib"), "-e", "require 'aot_mcp/version'; print AotMCP::VERSION")
  constant = s.success? ? _o.strip : nil
  name = File.basename(out.strip)
  resolver = name[/\Amcp-example-server-(.*)-[a-z0-9]+-[a-z0-9_]+\.tar\.gz\z/, 1]
  report(constant && resolver == constant,
         "dist_name.sh version == AotMCP::VERSION", "resolver=#{resolver.inspect} constant=#{constant.inspect}")
end

# RubyGem specification sanity (issue #104): the gemspec must load,
# derive the one version source, declare the explicit allowlist and keep
# runtime/development dependencies empty with the reviewed metadata.
def check_gemspec
  out, status = Open3.capture2e(
    { "RUBY" => RUBY }, RUBY,
    "-rrubygems", "-rjson", "-e", <<~'RUBY', chdir: ROOT
      spec = Gem::Specification.load(File.join(Dir.pwd, "aot_mcp.gemspec"))
      abort "gemspec failed to load" unless spec
      version_file = File.read(File.join(Dir.pwd, "lib/aot_mcp/version.rb"))
      version = version_file[/^[[:space:]]*VERSION = "([^"]+)"/, 1]
      allowlist = File.readlines(File.join(Dir.pwd, "packaging/gem_files.txt"), chomp: true)
                      .map(&:strip).reject(&:empty?)
      problems = []
      problems << "name" unless spec.name == "aot_mcp"
      problems << "version" unless spec.version.to_s == version
      problems << "require_paths" unless spec.require_paths == ["lib"]
      problems << "required_ruby_version" unless spec.required_ruby_version == Gem::Requirement.new(">= 3.4")
      problems << "licenses" unless spec.licenses.sort == %w[Apache-2.0 MIT]
      problems << "authors" unless spec.authors == ["TTBC"]
      problems << "dependencies" unless spec.dependencies.empty?
      problems << "files" unless spec.files.sort == allowlist
      problems << "metadata" unless spec.metadata["rubygems_mfa_required"] == "true"
      abort "gemspec check failed: #{problems.join(', ')}" unless problems.empty?
    RUBY
  )
  report(status.success?, "gemspec version/allowlist/metadata", status.success? ? nil : out.lines.first&.strip)
end

# Ordinary CRuby consumption of the frozen public consumer API
# (M4-B, issue #68): a separate process with --disable-gems and only the
# checkout lib/ on the load path drives a documented-API-only consumer,
# and the same check enforces static loading / no metaprogramming in
# lib/. Runs under the interpreter under test.
def check_public_api_consumption
  out, status = Open3.capture2e(
    { "RUBY" => RUBY }, RUBY,
    File.join(ROOT, "test/cruby_only/public_api_consumption_test.rb"),
    chdir: ROOT
  )
  report(status.success?, "public API CRuby consumption (--disable-gems)",
         status.success? ? nil : out.lines.last&.strip)
end

def check_doc_links
  docs = Dir.glob(File.join(ROOT, "{README,AGENTS,CONTRIBUTING,THIRD_PARTY,SECURITY,CHANGELOG}.md")) +
         Dir.glob(File.join(ROOT, "docs/**/*.md")) +
         Dir.glob(File.join(ROOT, "{experiments,examples,probes,test}/**/*.md"))
  docs.each do |doc|
    base = File.dirname(doc)
      File.read(doc).scan(/\[[^\]]*\]\(([^)#\s]+)\)/).flatten.each do |link|
        next if link =~ %r{\A[a-z]+://} || link.start_with?("mailto:")
        target = File.expand_path(link, base)
        unless File.exist?(target)
          # Historical result docs under docs/results/ retain their original
          # pre-rename relative lib/ruby_mcp paths; resolve them against the
          # renamed lib/aot_mcp tree without rewriting the historical record.
          remapped = if doc.start_with?("#{ROOT}/docs/results/")
                       target.sub("/lib/ruby_mcp", "/lib/aot_mcp")
                     end
          if remapped && File.exist?(remapped)
            target = remapped
          end
        end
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
    [{}, RUBY, "tools/verify_session.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "tools/verify_session.rb", "--profile", "product", "--self-test"],
    [{}, "bash", "tools/inspect_package.sh", "--self-test"],
    # The smoke self-tests run the slice server / reference server and
    # their wire oracles under the same interpreter this check runs under.
    [{ "RUBY" => RUBY }, "bash", "tools/clean_runtime_smoke.sh", "--self-test"],
    [{ "RUBY" => RUBY }, "bash", "tools/product_clean_smoke.sh", "--self-test"],
    # The product-test runners' self-tests fabricate their own entries
    # and compiler — they need no real toolchain (issue #24).
    [{}, RUBY, "tools/product_test.rb", "--self-test"],
    [{}, RUBY, "tools/native_test.rb", "--self-test"],
    # v0.2.0 #111 concurrency/IO probe battery runner (issue #118):
    # fabricated compiler covers PASS/COMPILE-FAIL/TIMEOUT/FAIL/NOT RUN.
    [{}, RUBY, "tools/v020_probe_battery.rb", "--self-test"],
    # Dist packaging negative controls (M3-B, issue #61): fabricated
    # compilers and scratch repos, no real toolchain needed.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/dist_packaging_test.rb"],
    # Immutable candidate binding, composable gate hooks and evidence
    # join negative controls (M3-C, issue #62): fabricated packages and
    # binaries, no real toolchain needed.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/dist_verify_test.rb"],
    [{}, RUBY, "tools/dist_evidence.rb", "--self-test"],
    # Clean-runtime, dependency/ABI and embedded-provenance negative
    # controls (M3-E, issue #64): fabricated packages/fixtures, no real
    # toolchain needed.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/clean_runtime_test.rb"],
    # M3-D cross-runtime wire matrix and independent-client harness
    # negative controls (issue #63): authored verifier predicates reject
    # wrong/missing IDs, wrong error channels, schema/result mismatches,
    # extra replies, silent failures and timeouts — no real toolchain or
    # client checkout needed.
    [{}, RUBY, "tools/dist_wire_driver.rb", "--self-test"],
    [{}, RUBY, "tools/inspector_client.rb", "--self-test"],
    [{}, RUBY, "tools/wire_parity_gate.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/wire_parity_test.rb"],
    # M3-F product measurement harness negative controls (issue #65):
    # fabricated fake servers/packages reject malformed/wrong/failed/
    # timeout runs, wrong binary hashes and missing readings; unit
    # conversion and report validation self-tests.
    [{}, RUBY, "tools/measure_gate.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/measurement_test.rb"],
    # M3-G readiness gate and native report evidence (issue #66):
    # fabricated per-target aggregates/native reports reject missing
    # platforms, cross-candidate/source drift and non-PASS/native
    # failure while valid two-target evidence passes.
    [{}, RUBY, "tools/m3_readiness_gate.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/m3_readiness_test.rb"],
    # M4-C license/notice inventory controls (issue #69): source/package
    # notice checks and negative controls for missing/mutated/stale
    # legal files and attribution.
    [{ "RUBY" => RUBY }, RUBY, "tools/notice_inventory.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/license_notice_test.rb"],
    # M4-D public-surface audit controls (issue #70): redacted scanner
    # fixture self-tests and committed audit-evidence consistency.
    [{}, RUBY, "tools/public_surface_audit.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/public_surface_audit_test.rb"],
    # M4-E public documentation/example command controls (issue #71):
    # fresh-copy quickstart/reference/archive-source commands and public
    # doc content/hygiene checks.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/docs_commands_test.rb"],
    # M4-F public runner policy and release automation controls (issue
    # #72): workflow least-privilege/pinned-action/standard-runner
    # checks, candidate manifest build gates, fail-closed promotion
    # negative controls and publish authorization/staging gates.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/release_automation_test.rb"],
    # RubyGem packaging/public-surface controls (issue #104): allowlist
    # packaging, metadata/version/license gates and negative controls.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/gem_packaging_test.rb"],
    # RubyGems staging/publication gate controls (issue #104): exact
    # artifact binding, authorization, tamper/substitution and redaction.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/gem_release_test.rb"],
    # Byte-bound release candidate generation/promotion controls (issue
    # #126): canonical approval package/digest, read-only candidate
    # validation, negative controls, annotated tag + draft-only promotion,
    # safe retry, conflicts and RubyGems exact-bytes promotion.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/release_candidate_test.rb"],
    # Issue #124 rename identity/isolation controls (source, gemspec, no
    # old namespace/shim, unrelated ruby_mcp load-path coexistence).
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/aot_mcp_isolation_test.rb"],
    # Consolidated macOS CRuby scaffold matrix controls (issue #109):
    # exact pins-driven matrix, per-version isolation/failure execution
    # and fail-closed aggregation workflow/tool regression checks.
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/scaffold_matrix_test.rb"],
    # Advisory Spinel upstream compatibility lane controls (issue #105):
    # discover/decide/record/summary/update-ledger/status/standalone
    # against local git/observation fixtures plus workflow static checks.
    [{}, RUBY, "tools/spinel_compat.rb", "--self-test"],
    [{ "RUBY" => RUBY }, RUBY, "test/cruby_only/spinel_compat_test.rb"]
  ]
  tools.each do |entry|
    env, cmd, script, *args = entry
    out, status = Open3.capture2e(env, cmd, File.join(ROOT, script), *args, chdir: ROOT)
    detail = if status.success?
               nil
             else
               failures = out.lines.map(&:strip).grep(/\AFAIL /).uniq
               failures.empty? ? out.lines.last&.strip : failures.first(8).join(" | ")
             end
    report(status.success?, ["self-test", script, *args].join(" "), detail)
  end
end

check_syntax
check_shell_syntax
check_python_syntax
check_runtime
check_smoke
check_probes
check_product_tests
check_pins
check_dist_name
check_gemspec
check_tool_selftests
check_public_api_consumption
check_doc_links

puts
if $failures.empty?
  puts "check: all green"
else
  puts "check: #{$failures.size} failure(s)"
  exit 1
end
