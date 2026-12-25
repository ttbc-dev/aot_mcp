# frozen_string_literal: true

# Distribution verification negative controls and immutable candidate
# binding tests (M3-C, issue #62). Drives the REAL tools/dist_verify.sh,
# tools/dist_manifest_check.rb, tools/dist_candidate_check.rb and
# tools/dist_evidence.rb against fabricated packages/binaries — no
# Spinel toolchain required — so every refusal path and binding rule is
# exercised on every platform's CRuby:
#
#   - explicit candidate manifest binding: positive verify + re-verify
#     against the produced verification manifest; altered tarball digest,
#     swapped binary, wrong architecture, wrong version, malformed or
#     incomplete candidate manifest all refused before extraction/execution
#   - package manifest schema/pins validation
#   - per-check source/tarball/binary binding; SKIPPED/NOT RUN null bindings
#   - missing artifact / missing packaged binary (no source-tree fallback)
#   - stale evidence (manifest/logs/gate reports) removed before gates
#   - composable --check hooks: PASS/FAIL/NOT RUN/TIMEOUT, required mode,
#     isolated cwd, identity env, gate report join via dist_evidence
#   - mutation during verification detected by before/after hashes
#   - fake PASS / zero-exit / invalid-stdout fixtures fail the semantic
#     oracles (clean-smoke and cruby-source)
#   - timeout/orphan cleanup bounded by process group kill
#
# Prints "dist_verify: PASS" and exits 0 only when every control holds.

require "fileutils"
require "json"
require "open3"
require "shellwords"
require "tmpdir"

ROOT = File.expand_path("../..", __dir__)
FAILED = []
RUBY_BIN = RbConfig.ruby

def copy_legal_files(pkg)
  %w[LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md].each do |rel|
    FileUtils.cp(File.join(ROOT, rel), File.join(pkg, rel))
  end
  FileUtils.mkdir_p(File.join(pkg, "licenses"))
  Dir.glob(File.join(ROOT, "licenses/*.txt")).sort.each do |src|
    FileUtils.cp(src, File.join(pkg, "licenses", File.basename(src)))
  end
end

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_cmd(env, *cmd, chdir: ROOT, stdin_data: "")
  out, err, status = Open3.capture3(env, *cmd, chdir: chdir, stdin_data: stdin_data)
  [out, err, status]
end

def sha256_file(path)
  run_cmd({}, RUBY_BIN, "-rdigest", "-e",
          "puts Digest::SHA256.file(ARGV[0]).hexdigest", path)[0].strip
end

def source_tree_sha(dir)
  files = Dir.chdir(dir) do
    (Dir.glob("lib/**/*", File::FNM_DOTMATCH) + Dir.glob("examples/**/*", File::FNM_DOTMATCH))
      .select { |f| (File.lstat(f).file? rescue false) }
      .sort
  end
  lines = files.map do |rel|
    sha = run_cmd({}, RUBY_BIN, "-rdigest", "-e",
                  "puts Digest::SHA256.file(ARGV[0]).hexdigest",
                  File.join(dir, rel))[0].strip
    "#{sha}  #{rel}\n"
  end.join
  run_cmd({}, RUBY_BIN, "-rdigest", "-e",
          "print Digest::SHA256.hexdigest(STDIN.read)", stdin_data: lines)[0]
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

def compile_binary(dir, name, body)
  cc = run_cmd({}, "sh", "-c", "command -v cc")[0].strip
  return nil if cc.empty?
  out_path = File.join(dir, name)
  _o, err, st = run_cmd({}, cc, "-x", "c", "-o", out_path, "-", stdin_data: body)
  abort "dist_verify: cannot compile fixture #{name}: #{err}" unless st.success? && File.file?(out_path)
  out_path
end

def pins_values
  pins = JSON.parse(File.read(File.join(ROOT, "docs/pins/toolchain.json")))
  min = pins.dig("cruby", "supported_series")
            .map { |s| s["latest_patch"] }
            .min_by { |v| v.split(".").map(&:to_i) }
  {
    "spinel_ref" => pins.dig("spinel", "ref"),
    "spinel_commit" => pins.dig("spinel", "commit"),
    "cruby_development" => pins.dig("cruby", "development", "version"),
    "cruby_minimum_series" => min,
    "protocol_revision" => pins["protocol_revision"]
  }
end

HEAD_COMMIT = run_cmd({}, "git", "-C", ROOT, "rev-parse", "HEAD")[0].strip
EXPECTED_TARBALL_BASE = File.basename(run_cmd({}, File.join(ROOT, "tools/dist_name.sh"))[0].strip)
PKG_NAME = EXPECTED_TARBALL_BASE.sub(/\.tar\.gz\z/, "")
SESSION_BYTES = File.binread(File.join(ROOT, "examples/stdio_server/session.jsonl"))
TRANSCRIPT = begin
  out, err, st = run_cmd({}, RUBY_BIN, File.join(ROOT, "examples/stdio_server.rb"),
                         stdin_data: SESSION_BYTES)
  abort "dist_verify: could not produce product transcript: #{err}" unless st.success? && !out.empty?
  out
end

# Compile the fake packaged binaries once: conformant transcript server,
# silent zero-exit server, and invalid-stdout "PASS" server.
FIXTURE_DIR = Dir.mktmpdir("dist-verify-fixtures")
GOOD_BIN = compile_binary(FIXTURE_DIR, "good-bin", <<~C)
  #include <stdio.h>
  int main(void) { fputs("#{c_escape(TRANSCRIPT)}", stdout); return 0; }
C
SILENT_BIN = compile_binary(FIXTURE_DIR, "silent-bin", "int main(void) { return 0; }\n")
FAKEPASS_BIN = compile_binary(FIXTURE_DIR, "fakepass-bin",
                              "#include <stdio.h>\nint main(void) { fputs(\"PASS\\n\", stdout); return 0; }\n")

file_ok = run_cmd({}, "sh", "-c", "command -v file")[0].strip != ""
if GOOD_BIN.nil? || SILENT_BIN.nil? || FAKEPASS_BIN.nil? || !file_ok
  report("required tools for verification controls present (file(1), cc)", false,
         "missing: #{[file_ok ? nil : 'file(1)', GOOD_BIN ? nil : 'cc'].compact.join(', ')} — required mode must fail, never skip")
  puts "dist_verify: FAIL"
  exit 1
end

def fabricate_package(base_dir, binary_src, missing_binary: false, cruby_body: nil)
  pkg = File.join(base_dir, PKG_NAME)
  FileUtils.mkdir_p(File.join(pkg, "bin"))
  FileUtils.mkdir_p(File.join(pkg, "lib/ruby_mcp"))
  FileUtils.mkdir_p(File.join(pkg, "examples"))
  FileUtils.cp(binary_src, File.join(pkg, "bin/mcp-example-server")) unless missing_binary
  FileUtils.chmod(0o755, File.join(pkg, "bin/mcp-example-server")) unless missing_binary
  File.write(File.join(pkg, "lib/ruby_mcp.rb"), "# stub\n")
  File.write(File.join(pkg, "lib/ruby_mcp/version.rb"),
             "module RubyMCP\n  VERSION = \"0.0.0\"\nend\n")
  File.write(File.join(pkg, "examples/session.jsonl"), SESSION_BYTES)
  File.write(File.join(pkg, "README.txt"),
             "Original ruby-mcp code is licensed under MIT OR Apache-2.0\n" \
             "(either license at the user's option), Copyright (c) 2026 TTBC.\n" \
             "See LICENSE-MIT, LICENSE-APACHE, NOTICE, THIRD_PARTY.md, and licenses/.\n")
  copy_legal_files(pkg)
  body = cruby_body || "STDOUT.write(#{TRANSCRIPT.inspect})\nSTDOUT.flush\n"
  File.write(File.join(pkg, "examples/stdio_server.rb"), body)

  tree_sha = source_tree_sha(pkg)
  bin_path = File.join(pkg, "bin/mcp-example-server")
  bin_sha = missing_binary ? "0" * 64 : sha256_file(bin_path)
  bin_bytes = missing_binary ? 0 : File.size(bin_path)
  pins = pins_values
  manifest = {
    "schema" => "ruby-mcp-dist-manifest/1",
    "kind" => "build",
    "recorded_at" => "2026-12-22T00:00:00Z",
    "artifact" => {"name" => PKG_NAME, "version" => "0.0.0",
                   "version_source" => "lib/ruby_mcp/version.rb RubyMCP::VERSION"},
    "source" => {"git_commit" => HEAD_COMMIT, "tree_clean" => true,
                 "server_source" => "examples/stdio_server.rb",
                 "library_sources" => "lib/**/*.rb",
                 "source_tree_sha256" => tree_sha},
    "toolchain" => {
      "pin_ref" => pins["spinel_ref"], "pin_commit" => pins["spinel_commit"],
      "resolved_bin" => "fake", "resolved_bin_sha256" => "0" * 64,
      "version_output" => "spinel unreleased (#{pins['spinel_commit'][0, 8]}) [fake cc]",
      "compile_command" => "fake"
    },
    "target" => {"os" => run_cmd({}, "uname", "-s")[0].strip.downcase,
                 "arch" => run_cmd({}, "uname", "-m")[0].strip, "file_type" => "fake"},
    "pins" => {
      "protocol_revision" => pins["protocol_revision"],
      "cruby_development" => pins["cruby_development"],
      "cruby_minimum_series" => pins["cruby_minimum_series"],
      "spinel_commit" => pins["spinel_commit"]
    },
    "binary_sha256" => bin_sha
  }
  yield manifest if block_given?
  File.write(File.join(pkg, "manifest.json"), JSON.pretty_generate(manifest))
  tarball = File.join(base_dir, EXPECTED_TARBALL_BASE)
  _o, err, st = run_cmd({}, "tar", "-czf", tarball, "-C", base_dir, PKG_NAME)
  abort "dist_verify: cannot fabricate package tarball: #{err}" unless st.success?
  {
    pkg: pkg, tarball: tarball, name: PKG_NAME, manifest: manifest,
    tree_sha: tree_sha, bin_sha: bin_sha, bin_bytes: bin_bytes
  }
end

def candidate_doc(pkg, tarball)
  pins = pins_values
  {
    "schema" => "ruby-mcp-dist-manifest/1",
    "kind" => "verification",
    "recorded_at" => "2026-12-22T00:00:00Z",
    "platform" => {"system" => run_cmd({}, "uname", "-s")[0].strip,
                   "machine" => run_cmd({}, "uname", "-m")[0].strip},
    "version" => "0.0.0",
    "pins" => pins,
    "source_git_commit" => HEAD_COMMIT,
    "artifact_source_git_commit" => HEAD_COMMIT,
    "artifact_source_tree_sha256" => pkg[:tree_sha],
    "artifact" => {
      "tarball" => "build/dist/#{EXPECTED_TARBALL_BASE}",
      "tarball_sha256" => sha256_file(tarball),
      "tarball_bytes" => File.size(tarball),
      "binary_sha256" => pkg[:bin_sha],
      "binary_bytes" => pkg[:bin_bytes]
    },
    "integrity" => {
      "tarball_sha256_before" => sha256_file(tarball),
      "tarball_sha256_after" => sha256_file(tarball),
      "binary_sha256_before" => pkg[:bin_sha],
      "binary_sha256_after" => pkg[:bin_sha],
      "source_tree_sha256_before" => pkg[:tree_sha],
      "source_tree_sha256_after" => pkg[:tree_sha],
      "unchanged" => true
    }
  }
end

def write_json(path, doc)
  File.write(path, doc.is_a?(String) ? doc : JSON.pretty_generate(doc))
  path
end

def write_candidate(dir, pkg, tarball, name: "candidate.json")
  doc = candidate_doc(pkg, tarball)
  yield doc if block_given?
  write_json(File.join(dir, name), doc)
end

def run_verify(tarball, *args, env: {})
  run_cmd({ "RUBY" => RUBY_BIN }.merge(env), File.join(ROOT, "tools/dist_verify.sh"),
          tarball, *args)
end

def vmanifest(out_dir)
  path = File.join(out_dir, "manifest.json")
  File.file?(path) ? JSON.parse(File.read(path)) : nil
rescue JSON::ParserError
  nil
end

def statuses(manifest)
  ((manifest || {})["checks"] || []).to_h { |c| [c["name"], c["status"]] }
end

def checks_by_name(manifest)
  ((manifest || {})["checks"] || []).to_h { |c| [c["name"], c] }
end

puts "== dist verification binding + negative controls (issue #62) =="

Dir.mktmpdir("dist-verify-positive") do |dir|
  pkg = fabricate_package(dir, GOOD_BIN)
  cand = write_candidate(dir, pkg, pkg[:tarball])
  out = File.join(dir, "out")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out, "--require")
  vm = vmanifest(out)
  report("positive: explicit candidate manifest + --require verifies all checks",
         st.success? && vm && statuses(vm).values.all?("PASS") &&
         statuses(vm).keys == %w[build-manifest inspect clean-smoke cruby-source],
         err.lines.last&.strip)
  report("verification manifest binds tarball, binary, source tree and source commit",
         vm &&
         vm.dig("artifact", "tarball_sha256") == sha256_file(pkg[:tarball]) &&
         vm.dig("artifact", "binary_sha256") == pkg[:bin_sha] &&
         vm["artifact_source_tree_sha256"] == pkg[:tree_sha] &&
         vm["artifact_source_git_commit"] == HEAD_COMMIT &&
         vm.dig("integrity", "unchanged") == true &&
         vm.dig("integrity", "tarball_sha256_before") == vm.dig("integrity", "tarball_sha256_after") &&
         vm.dig("integrity", "binary_sha256_before") == vm.dig("integrity", "binary_sha256_after") &&
         vm.dig("integrity", "source_tree_sha256_before") == vm.dig("integrity", "source_tree_sha256_after"))
  all_bound = vm && vm["checks"].all? do |c|
    c["verified_tarball_sha256"] == vm.dig("artifact", "tarball_sha256") &&
      c["verified_binary_sha256"] == vm.dig("artifact", "binary_sha256") &&
      c["verified_source_tree_sha256"] == vm["artifact_source_tree_sha256"] &&
      c["verified_source_git_commit"] == vm["artifact_source_git_commit"]
  end
  report("every executed check carries the candidate tarball/binary/source binding", all_bound)
  report("extraction and per-check scratch dirs cleaned up from --out",
         !Dir.exist?(File.join(out, "extracted")) && !Dir.exist?(File.join(out, "cruby-source-run")))
  report("candidate manifest record includes path and sha256",
         vm && vm["candidate_manifest"].is_a?(Hash) &&
         vm["candidate_manifest"]["sha256"] == sha256_file(cand))

  # Re-verify against the verification manifest produced by the first run.
  out2 = File.join(dir, "out2")
  _o, err2, st2 = run_verify(pkg[:tarball], "--manifest", File.join(out, "manifest.json"),
                             "--out", out2, "--require")
  report("verification manifest is accepted as an explicit candidate manifest for re-verification",
         st2.success? && statuses(vmanifest(out2)).values.all?("PASS"), err2.lines.last&.strip)

  # Final evidence join path: verification manifest + inventory.
  inv = write_json(File.join(dir, "inventory.json"), {
    "schema" => "ruby-mcp-evidence-inventory/1",
    "cases" => %w[build-manifest inspect clean-smoke cruby-source].map { |n| {"name" => n, "required" => true} }
  })
  agg_path = File.join(dir, "aggregate.json")
  _o, err3, st3 = run_cmd({}, RUBY_BIN, File.join(ROOT, "tools/dist_evidence.rb"),
                          "--manifest", File.join(out, "manifest.json"),
                          "--inventory", inv, "--report", File.join(out, "manifest.json"),
                          "--out", agg_path, "--require")
  agg = File.file?(agg_path) ? JSON.parse(File.read(agg_path)) : nil
  report("dist_evidence joins the verification manifest to the expected case inventory",
         st3.success? && agg && agg["verdict"] == "PASS" && agg["checks"].size == 4,
         err3.lines.first&.strip)
  inv_missing = write_json(File.join(dir, "inventory-missing.json"), {
    "schema" => "ruby-mcp-evidence-inventory/1",
    "cases" => %w[build-manifest inspect clean-smoke cruby-source wire].map { |n| {"name" => n, "required" => true} }
  })
  _o, err4, st4 = run_cmd({}, RUBY_BIN, File.join(ROOT, "tools/dist_evidence.rb"),
                          "--manifest", File.join(out, "manifest.json"),
                          "--inventory", inv_missing, "--report", File.join(out, "manifest.json"))
  report("dist_evidence rejects incomplete evidence (missing expected case)",
         !st4.success? && err4.include?("missing required case"), err4.lines.first&.strip)
  _o, err5, st5 = run_cmd({}, RUBY_BIN, File.join(ROOT, "tools/dist_evidence.rb"),
                          "--manifest", File.join(out, "manifest.json"),
                          "--inventory", inv_missing, "--report", File.join(out, "manifest.json"),
                          "--out", agg_path)
  report("dist_evidence failed join removes stale --out aggregate",
         !st5.success? && !File.exist?(agg_path), err5.lines.first&.strip)
end

Dir.mktmpdir("dist-verify-hooks") do |dir|
  pkg = fabricate_package(dir, GOOD_BIN)
  cand = write_candidate(dir, pkg, pkg[:tarball])

  helper = File.join(dir, "gate_helper.rb")
  File.write(helper, <<~RUBY)
    require "json"
    abort "bad cwd" unless File.realpath(Dir.pwd) == File.realpath(ENV["DIST_CHECK_DIR"])
    %w[DIST_TARBALL_SHA256 DIST_BINARY_SHA256 DIST_SOURCE_TREE_SHA256
       DIST_SOURCE_GIT_COMMIT DIST_VERSION DIST_PLATFORM_SYSTEM
       DIST_PLATFORM_MACHINE DIST_PINS_FILE DIST_REPO_ROOT DIST_GATE_REPORT].each do |k|
      abort "missing \#{k}" unless ENV[k] && !ENV[k].empty?
    end
    pins = JSON.parse(File.read(ENV["DIST_PINS_FILE"]))
    min = pins.dig("cruby", "supported_series")
    min = pins.dig("cruby", "supported_series").map { |s| s["latest_patch"] }
              .min_by { |v| v.split(".").map(&:to_i) }
    doc = {
      "schema" => "ruby-mcp-gate-report/1", "kind" => "gate", "gate" => ENV["DIST_CHECK_NAME"],
      "recorded_at" => "2026-12-22T00:00:00Z",
      "artifact" => {"tarball_sha256" => ENV["DIST_TARBALL_SHA256"],
                     "binary_sha256" => ENV["DIST_BINARY_SHA256"]},
      "artifact_source_git_commit" => ENV["DIST_SOURCE_GIT_COMMIT"],
      "artifact_source_tree_sha256" => ENV["DIST_SOURCE_TREE_SHA256"],
      "version" => ENV["DIST_VERSION"],
      "platform" => {"system" => ENV["DIST_PLATFORM_SYSTEM"],
                     "machine" => ENV["DIST_PLATFORM_MACHINE"]},
      "pins" => {
        "spinel_ref" => pins.dig("spinel", "ref"),
        "spinel_commit" => pins.dig("spinel", "commit"),
        "cruby_development" => pins.dig("cruby", "development", "version"),
        "cruby_minimum_series" => min,
        "protocol_revision" => pins["protocol_revision"]
      },
      "checks" => [{
        "name" => "wire-parity", "status" => "PASS",
        "verified_tarball_sha256" => ENV["DIST_TARBALL_SHA256"],
        "verified_binary_sha256" => ENV["DIST_BINARY_SHA256"],
        "verified_source_tree_sha256" => ENV["DIST_SOURCE_TREE_SHA256"],
        "verified_source_git_commit" => ENV["DIST_SOURCE_GIT_COMMIT"]
      }]
    }
    File.write(ENV["DIST_GATE_REPORT"], JSON.pretty_generate(doc))
  RUBY
  out = File.join(dir, "out")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out, "--require",
                           "--check", %Q{wire="$RUBY" #{helper.shellescape}})
  vm = vmanifest(out)
  report("composable --check hook runs isolated, bounded, bound and PASSes",
         st.success? && statuses(vm)["wire"] == "PASS" &&
         checks_by_name(vm)["wire"]["verified_tarball_sha256"] == vm.dig("artifact", "tarball_sha256") &&
         File.file?(File.join(out, "gate-wire.json")),
         err.lines.last&.strip)

  inv = write_json(File.join(dir, "inventory.json"), {
    "schema" => "ruby-mcp-evidence-inventory/1",
    "cases" => %w[build-manifest inspect clean-smoke cruby-source wire wire-parity].map { |n| {"name" => n, "required" => true} }
  })
  agg_path = File.join(dir, "agg.json")
  _o, err, st = run_cmd({}, RUBY_BIN, File.join(ROOT, "tools/dist_evidence.rb"),
                        "--manifest", File.join(out, "manifest.json"),
                        "--inventory", inv,
                        "--report", File.join(out, "manifest.json"),
                        "--report", File.join(out, "gate-wire.json"),
                        "--out", agg_path, "--require")
  agg = File.file?(agg_path) ? JSON.parse(File.read(agg_path)) : nil
  report("dist_evidence joins the external gate report to the same candidate identity",
         st.success? && agg && agg["verdict"] == "PASS" && agg["checks"].size == 6,
         err.lines.first&.strip)

  # Stale gate report/log from a previous run with a different check name
  # must not survive a later run without that check.
  out_stale = File.join(dir, "out-stale")
  _o, _e, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_stale,
                          "--check", %Q{wire="$RUBY" #{helper.shellescape}})
  stale_ok = st.success? && File.file?(File.join(out_stale, "gate-wire.json")) &&
             File.file?(File.join(out_stale, "check-wire.log"))
  _o, _e, st2 = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_stale)
  report("stale gate report/log from an earlier check name is removed on the next run",
         stale_ok && st2.success? &&
         !File.exist?(File.join(out_stale, "gate-wire.json")) &&
         !File.exist?(File.join(out_stale, "check-wire.log")) &&
         !statuses(vmanifest(out_stale)).key?("wire"))

  # Required mode can also be enabled by environment; invalid deadlines
  # fail before any side effect.
  out_env_req = File.join(dir, "out-env-require")
  _o, _e, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_env_req,
                          "--check", "missing=exit 125",
                          env: { "DIST_VERIFY_REQUIRE" => "1" })
  report("DIST_VERIFY_REQUIRE=1 enables required mode (NOT RUN fails)",
         !st.success? && vmanifest(out_env_req)["required"] == true &&
         statuses(vmanifest(out_env_req))["missing"] == "NOT RUN")
  out_bad_deadline = File.join(dir, "out-bad-deadline")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_bad_deadline,
                           env: { "DIST_VERIFY_CHECK_DEADLINE" => "0" })
  report("invalid DIST_VERIFY_CHECK_DEADLINE fails before side effects",
         !st.success? && err.include?("DIST_VERIFY_CHECK_DEADLINE") &&
         !File.exist?(File.join(out_bad_deadline, "manifest.json")))

  # Fake PASS text with nonzero exit must be FAIL, stale evidence removed.
  out_fail = File.join(dir, "out-fail")
  FileUtils.mkdir_p(out_fail)
  File.write(File.join(out_fail, "manifest.json"), "{\"stale\": true}")
  File.write(File.join(out_fail, "gate-fake.json"), "{\"stale\": true}")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_fail,
                           "--check", "fake=echo PASS; exit 1")
  vm_fail = vmanifest(out_fail)
  report("fake PASS text + nonzero exit is FAIL, stale manifest/gate report replaced/removed",
         !st.success? && statuses(vm_fail)["fake"] == "FAIL" &&
         vm_fail["recorded_at"] != "stale" &&
         !File.exist?(File.join(out_fail, "gate-fake.json")) &&
         File.read(File.join(out_fail, "check-fake.log")).include?("PASS"),
         err.lines.last&.strip)

  # NOT RUN is recorded independently; required mode makes it nonzero.
  out_nr = File.join(dir, "out-notrun")
  _o, _e, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_nr,
                          "--check", "missing=exit 125")
  vm_nr = vmanifest(out_nr)
  nr = checks_by_name(vm_nr)["missing"]
  report("NOT RUN check recorded independently without failing non-required mode",
         st.success? && statuses(vm_nr)["missing"] == "NOT RUN" &&
         nr["verified_tarball_sha256"].nil? && nr["verified_binary_sha256"].nil? &&
         nr["verified_source_tree_sha256"].nil? && nr["verified_source_git_commit"].nil?,
         st.exitstatus.to_s)
  out_nr2 = File.join(dir, "out-notrun-require")
  _o, _e, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_nr2, "--require",
                          "--check", "missing=exit 125")
  vm_nr2 = vmanifest(out_nr2)
  report("required mode fails on NOT RUN / missing evidence",
         !st.success? && statuses(vm_nr2)["missing"] == "NOT RUN" && vm_nr2["required"] == true)

  # Timeout + orphan cleanup. The descendant would touch a test-owned
  # marker outside the verifier's temp tree if it survived the kill.
  orphan_marker = File.join(dir, "orphan-marker")
  out_to = File.join(dir, "out-timeout")
  _o, _e, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_to,
                          "--check", "hang=(sleep 2 && touch #{orphan_marker.shellescape}) & sleep 30",
                          env: { "DIST_VERIFY_CHECK_DEADLINE" => "1" })
  vm_to = vmanifest(out_to)
  sleep 1.6
  report("timed-out check recorded TIMEOUT and its spawned descendant is killed (no orphan)",
         !st.success? && statuses(vm_to)["hang"] == "TIMEOUT" &&
         File.exist?(File.join(out_to, "check-hang.log.timeout")) &&
         !File.exist?(orphan_marker),
         st.exitstatus.to_s)

  # Mutation during verification detected by before/after hashes.
  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", File.join(dir, "out-mutbin"),
                           "--check", "mutatebin=printf x >> \"$DIST_BINARY\"")
  vm_mut = vmanifest(File.join(dir, "out-mutbin"))
  report("binary mutated during verification fails integrity (before/after hash differ)",
         !st.success? && err.include?("extracted binary changed during verification") &&
         vm_mut.dig("integrity", "unchanged") == false &&
         vm_mut.dig("integrity", "binary_sha256_before") != vm_mut.dig("integrity", "binary_sha256_after"))
  mut_inv = write_json(File.join(dir, "inventory-mutated.json"), {
    "schema" => "ruby-mcp-evidence-inventory/1",
    "cases" => %w[build-manifest inspect clean-smoke cruby-source mutatebin].map { |n| {"name" => n, "required" => true} }
  })
  _o, err, st = run_cmd({}, RUBY_BIN, File.join(ROOT, "tools/dist_evidence.rb"),
                        "--manifest", File.join(dir, "out-mutbin", "manifest.json"),
                        "--inventory", mut_inv,
                        "--report", File.join(dir, "out-mutbin", "manifest.json"),
                        "--require")
  report("dist_evidence rejects a verification manifest whose integrity.unchanged is false",
         !st.success? && err.include?("integrity"), err.lines.first&.strip)

  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", File.join(dir, "out-muttree"),
                           "--check", "mutatetree=printf '\\n# x\\n' >> \"$(dirname \"$(dirname \"$DIST_BINARY\")\")\/lib\/ruby_mcp.rb\"")
  vm_mt = vmanifest(File.join(dir, "out-muttree"))
  report("extracted source tree mutated during verification fails integrity (before/after hash differ)",
         !st.success? && err.include?("extracted source tree changed during verification") &&
         vm_mt.dig("integrity", "unchanged") == false &&
         vm_mt.dig("integrity", "source_tree_sha256_before") != vm_mt.dig("integrity", "source_tree_sha256_after"))

  # Candidate-manifest snapshot semantics (INV-S2): a hook mutating the
  # snapshot fails integrity with the validated digest recorded; mutating
  # the ORIGINAL manifest file after the snapshot is ignored.
  out_mutmanifest = File.join(dir, "out-mutmanifest")
  cand_sha = sha256_file(cand)
  _o, err, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_mutmanifest,
                           "--check", "mutatemanifest=printf x >> \"$DIST_CANDIDATE_MANIFEST\"")
  vm_mm = vmanifest(out_mutmanifest)
  report("candidate manifest snapshot mutated during verification fails integrity",
         !st.success? && err.include?("candidate manifest changed during verification") &&
         vm_mm.dig("integrity", "unchanged") == false &&
         vm_mm.dig("candidate_manifest", "sha256") == cand_sha,
         err.lines.first&.strip)

  orig_manifest = File.join(dir, "candidate-toctou.json")
  FileUtils.cp(cand, orig_manifest)
  orig_sha = sha256_file(orig_manifest)
  out_toctou = File.join(dir, "out-toctou")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", orig_manifest, "--out", out_toctou,
                           "--check", "mutateorig=printf x >> #{orig_manifest.shellescape}")
  vm_to = vmanifest(out_toctou)
  report("original candidate manifest mutated after the snapshot is ignored (snapshot is authority)",
         st.success? && vm_to.dig("candidate_manifest", "sha256") == orig_sha &&
         sha256_file(orig_manifest) != orig_sha,
         err.lines.first&.strip)

  # Default no-check invocation (empty EXTRA_NAMES) must complete under
  # the stock bash without an unbound-variable abort, and the script must
  # contain no unguarded EXTRA_NAMES/EXTRA_CMDS array expansion at all —
  # the structural half is host-independent, so a regression is caught on
  # bash >= 4.4 too (INV-S1).
  out_noflag = File.join(dir, "out-noflag")
  stock_bash = File.executable?("/bin/bash") ? "/bin/bash" : "bash"
  _o, err, st = run_cmd({ "RUBY" => RUBY_BIN }, stock_bash,
                        File.join(ROOT, "tools/dist_verify.sh"),
                        pkg[:tarball], "--manifest", cand, "--out", out_noflag)
  report("default no-check invocation under stock bash completes without unbound-variable abort",
         st.success? && !err.include?("unbound variable"), err.lines.first&.strip)
  script_src = File.read(File.join(ROOT, "tools/dist_verify.sh"))
  bare_expansions = script_src.scan(/\$\{(?:EXTRA_NAMES|EXTRA_CMDS)\[@\]\}/)
  report("no unguarded EXTRA_NAMES/EXTRA_CMDS array expansions in dist_verify.sh (structural)",
         bare_expansions.empty? && !script_src.include?("${!EXTRA_NAMES[@]}"),
         bare_expansions.join(" ").to_s)

  mut_dir = File.join(dir, "mut-tar")
  FileUtils.mkdir_p(mut_dir)
  mut_pkg = fabricate_package(mut_dir, GOOD_BIN)
  mut_cand = write_candidate(mut_dir, mut_pkg, mut_pkg[:tarball])
  _o, err, st = run_verify(mut_pkg[:tarball], "--manifest", mut_cand, "--out", File.join(mut_dir, "out"),
                           "--check", "mutatetar=printf x >> \"$DIST_TARBALL\"")
  vm_mt = vmanifest(File.join(mut_dir, "out"))
  report("tarball mutated during verification fails integrity (before/after hash differ)",
         !st.success? && err.include?("tarball changed during verification") &&
         vm_mt.dig("integrity", "unchanged") == false &&
         vm_mt.dig("integrity", "tarball_sha256_before") != vm_mt.dig("integrity", "tarball_sha256_after"))
end

Dir.mktmpdir("dist-verify-bindings") do |dir|
  pkg = fabricate_package(dir, GOOD_BIN)
  cand = write_candidate(dir, pkg, pkg[:tarball])
  out = File.join(dir, "out")

  # Per-run extraction/scratch temp tree lives under TMPDIR and is removed
  # on exit (failure and success paths); assert the test-owned TMPDIR is
  # empty after a full verification run.
  tmp_root = File.join(dir, "tmp-root")
  FileUtils.mkdir_p(tmp_root)
  out_tmp = File.join(dir, "out-tmpdir")
  _o, _e, st = run_verify(pkg[:tarball], "--manifest", cand, "--out", out_tmp,
                          env: { "TMPDIR" => tmp_root })
  report("per-run extraction/scratch tree under TMPDIR is removed on exit",
         st.success? && Dir.children(tmp_root).empty? &&
         !Dir.exist?(File.join(out_tmp, "extracted")) &&
         !Dir.exist?(File.join(out_tmp, "cruby-source-run")),
         Dir.children(tmp_root).join(","))

  # Missing artifact (with stale evidence present).
  FileUtils.mkdir_p(out)
  File.write(File.join(out, "manifest.json"), "{\"stale\": true}")
  _o, err, st = run_verify(File.join(dir, "absent.tar.gz"), "--out", out)
  report("missing artifact fails explicitly and removes stale --out evidence",
         !st.success? && err.include?("absent") && !File.exist?(File.join(out, "manifest.json")),
         err.lines.first&.strip)

  # Altered tarball digest: modified bytes and manifest digest mismatch.
  copy = File.join(dir, "modified")
  FileUtils.mkdir_p(copy)
  mod_tar = File.join(copy, EXPECTED_TARBALL_BASE)
  FileUtils.cp(pkg[:tarball], mod_tar)
  File.open(mod_tar, "ab") { |f| f.write("X") }
  out_mod = File.join(dir, "out-modified")
  _o, err, st = run_verify(mod_tar, "--manifest", cand, "--out", out_mod)
  report("modified tarball rejected against recorded manifest digest before extraction",
         !st.success? && err.include?("tarball sha256") && err.include?("differs from manifest") &&
         !File.exist?(File.join(out_mod, "manifest.json")) &&
         !Dir.exist?(File.join(out_mod, "extracted")),
         err.lines.first&.strip)

  # Swapped binary (candidate manifest binary digest differs).
  swapped = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-swapped.json") do |d|
    d["artifact"]["binary_sha256"] = "f" * 64
    d["integrity"]["binary_sha256_before"] = "f" * 64
    d["integrity"]["binary_sha256_after"] = "f" * 64
  end
  out_sw = File.join(dir, "out-swapped")
  FileUtils.mkdir_p(out_sw)
  File.write(File.join(out_sw, "manifest.json"), "{\"stale\": true}")
  File.write(File.join(out_sw, "clean-smoke.log"), "stale PASS\n")
  File.write(File.join(out_sw, "inspect.log"), "stale PASS\n")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", swapped, "--out", out_sw)
  vm_sw = vmanifest(out_sw)
  report("swapped binary binding fails build-manifest and skips all execution checks",
         !st.success? && statuses(vm_sw)["build-manifest"] == "FAIL" &&
         statuses(vm_sw)["inspect"] == "SKIPPED" &&
         statuses(vm_sw)["clean-smoke"] == "SKIPPED" &&
         statuses(vm_sw)["cruby-source"] == "SKIPPED" &&
         !File.exist?(File.join(out_sw, "inspect.log")) &&
         !File.exist?(File.join(out_sw, "clean-smoke.log")) &&
         checks_by_name(vm_sw)["inspect"]["verified_tarball_sha256"].nil? &&
         File.read(File.join(out_sw, "build-manifest.log.err")).include?("binary sha256"),
         err.lines.first&.strip)

  # Explicit candidate manifest is the source-commit authority (allows
  # re-verifying a recorded candidate from a later checkout), while the
  # no-manifest path keeps #61's HEAD == package commit gate.
  other_commit = "a" * 40
  old_dir = File.join(dir, "old-commit")
  FileUtils.mkdir_p(old_dir)
  old_pkg = fabricate_package(old_dir, GOOD_BIN) { |m| m["source"]["git_commit"] = other_commit }
  old_cand = write_candidate(old_dir, old_pkg, old_pkg[:tarball]) do |d|
    d["artifact_source_git_commit"] = other_commit
    d["source_git_commit"] = other_commit
  end
  _o, err, st = run_verify(old_pkg[:tarball], "--manifest", old_cand,
                           "--out", File.join(old_dir, "out"), "--require")
  report("candidate manifest source commit (not current HEAD) is the authority with --manifest",
         st.success? && vmanifest(File.join(old_dir, "out"))["artifact_source_git_commit"] == other_commit,
         err.lines.last&.strip)
  _o, err, st = run_verify(old_pkg[:tarball], "--out", File.join(old_dir, "out-no-manifest"))
  report("without --manifest the #61 HEAD == package source commit gate is preserved",
         !st.success? &&
         File.read(File.join(old_dir, "out-no-manifest", "build-manifest.log.err")).include?("expected commit"),
         err.lines.last&.strip)
  mismatch_cand = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-commit.json") do |d|
    d["artifact_source_git_commit"] = "b" * 40
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", mismatch_cand,
                           "--out", File.join(dir, "out-commit-mismatch"))
  report("candidate manifest source commit differing from package manifest is rejected",
         !st.success? &&
         File.read(File.join(dir, "out-commit-mismatch", "build-manifest.log.err")).include?("source git commit"),
         err.lines.first&.strip)

  # Candidate manifest checks[] must carry per-check identity bindings.
  bad_checks = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-bad-checks.json") do |d|
    d["checks"] = [{"name" => "x", "status" => "PASS"}]
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", bad_checks,
                           "--out", File.join(dir, "out-bad-checks"))
  report("candidate manifest checks[] missing binding fields rejected",
         !st.success? && err.include?("binding field"),
         err.lines.first&.strip)

  bad_integrity_cand = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-bad-integrity.json") do |d|
    d["integrity"]["unchanged"] = false
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", bad_integrity_cand,
                           "--out", File.join(dir, "out-bad-integrity"))
  report("candidate manifest with integrity.unchanged=false rejected before extraction",
         !st.success? && err.include?("integrity"), err.lines.first&.strip)

  # Wrong architecture.
  wrong_machine = run_cmd({}, "uname", "-m")[0].strip == "x86_64" ? "arm64" : "x86_64"
  wrong_arch = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-arch.json") do |d|
    d["platform"]["machine"] = wrong_machine
  end
  out_arch = File.join(dir, "out-arch")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", wrong_arch, "--out", out_arch)
  report("wrong architecture candidate manifest rejected before extraction",
         !st.success? && err.include?("platform.machine") &&
         !File.exist?(File.join(out_arch, "manifest.json")),
         err.lines.first&.strip)

  # Wrong version.
  wrong_ver = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-version.json") do |d|
    d["version"] = "9.9.9"
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", wrong_ver, "--out", File.join(dir, "out-ver"))
  report("wrong version candidate manifest rejected", !st.success? && err.include?("version"),
         err.lines.first&.strip)

  # Malformed / incomplete candidate manifests.
  bad_json = write_json(File.join(dir, "bad.json"), "{not json")
  _o, err, st = run_verify(pkg[:tarball], "--manifest", bad_json, "--out", File.join(dir, "out-badjson"))
  report("malformed candidate manifest JSON rejected", !st.success? && err.include?("not valid JSON"),
         err.lines.first&.strip)
  incomplete = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-incomplete.json") do |d|
    d.delete("artifact_source_tree_sha256")
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", incomplete, "--out", File.join(dir, "out-inc"))
  report("incomplete candidate manifest rejected", !st.success? && err.include?("artifact_source_tree_sha256"),
         err.lines.first&.strip)
  extra = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-extra.json") do |d|
    d["unexpected"] = true
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", extra, "--out", File.join(dir, "out-extra"))
  report("candidate manifest with unexpected field rejected", !st.success? && err.include?("unexpected field"),
         err.lines.first&.strip)
  wrong_schema = write_candidate(dir, pkg, pkg[:tarball], name: "candidate-schema.json") do |d|
    d["schema"] = "other/1"
  end
  _o, err, st = run_verify(pkg[:tarball], "--manifest", wrong_schema, "--out", File.join(dir, "out-schema"))
  report("candidate manifest wrong schema rejected", !st.success? && err.include?("schema"),
         err.lines.first&.strip)
  _o, err, st = run_verify(pkg[:tarball], "--manifest", File.join(dir, "no-such.json"),
                           "--out", File.join(dir, "out-nomanifest"))
  report("absent candidate manifest rejected", !st.success? && err.include?("absent"),
         err.lines.first&.strip)
end

# Malformed package manifest + missing packaged binary (no fallback).
Dir.mktmpdir("dist-verify-package") do |dir|
  pkg = fabricate_package(dir, GOOD_BIN) do |m|
    m.delete("pins")
  end
  out = File.join(dir, "out")
  _o, err, st = run_verify(pkg[:tarball], "--out", out)
  vm = vmanifest(out)
  report("malformed package manifest (missing pins) fails build-manifest and skips execution",
         !st.success? && statuses(vm)["build-manifest"] == "FAIL" &&
         statuses(vm)["inspect"] == "SKIPPED" &&
         File.read(File.join(out, "build-manifest.log.err")).include?("missing field(s): pins"),
         err.lines.last&.strip)
end

Dir.mktmpdir("dist-verify-nobin") do |dir|
  pkg = fabricate_package(dir, GOOD_BIN, missing_binary: true)
  out = File.join(dir, "out")
  _o, err, st = run_verify(pkg[:tarball], "--out", out)
  report("missing packaged binary rejected (never falls back to source-tree/build binary)",
         !st.success? && err.include?("missing or not executable in tarball") &&
         !File.exist?(File.join(out, "manifest.json")),
         err.lines.first&.strip)
end

# Fake PASS / zero-exit / invalid-stdout fixtures.
Dir.mktmpdir("dist-verify-stdout") do |dir|
  silent = fabricate_package(File.join(dir, "silent").tap { |d| FileUtils.mkdir_p(d) }, SILENT_BIN)
  out_s = File.join(dir, "out-silent")
  _o, _e, st = run_verify(silent[:tarball], "--out", out_s)
  vm_s = vmanifest(out_s)
  report("zero-exit packaged binary with empty stdout fails clean-smoke (not PASS)",
         !st.success? && statuses(vm_s)["clean-smoke"] == "FAIL" &&
         statuses(vm_s)["cruby-source"] == "PASS",
         _e.lines.last&.strip)

  fakepass = fabricate_package(File.join(dir, "fakepass").tap { |d| FileUtils.mkdir_p(d) }, FAKEPASS_BIN)
  out_f = File.join(dir, "out-fakepass")
  _o, _e, st = run_verify(fakepass[:tarball], "--out", out_f)
  vm_f = vmanifest(out_f)
  report("packaged binary printing fake PASS/invalid stdout fails the semantic oracle",
         !st.success? && statuses(vm_f)["clean-smoke"] == "FAIL",
         _e.lines.last&.strip)

  bad_source = fabricate_package(File.join(dir, "badsrc").tap { |d| FileUtils.mkdir_p(d) }, GOOD_BIN,
                                 cruby_body: "STDOUT.puts \"PASS\"\nSTDOUT.flush\nexit 0\n")
  out_b = File.join(dir, "out-badsrc")
  _o, _e, st = run_verify(bad_source[:tarball], "--out", out_b)
  vm_b = vmanifest(out_b)
  report("cruby-source consumer exiting 0 with fake PASS/invalid stdout fails the product oracle",
         !st.success? && statuses(vm_b)["cruby-source"] == "FAIL",
         _e.lines.last&.strip)

  exit125_source = fabricate_package(File.join(dir, "exit125").tap { |d| FileUtils.mkdir_p(d) }, GOOD_BIN,
                                     cruby_body: "STDOUT.write(#{TRANSCRIPT.inspect})\nSTDOUT.flush\nexit 125\n")
  out_125 = File.join(dir, "out-exit125")
  _o, _e, st = run_verify(exit125_source[:tarball], "--out", out_125)
  vm_125 = vmanifest(out_125)
  report("built-in check exiting 125 is FAIL, not NOT RUN (only external hooks map 125)",
         !st.success? && statuses(vm_125)["cruby-source"] == "FAIL" &&
         !statuses(vm_125).values.include?("NOT RUN"),
         _e.lines.last&.strip)
end

FileUtils.rm_rf(FIXTURE_DIR)

if FAILED.empty?
  puts "dist_verify: PASS"
else
  puts "dist_verify: #{FAILED.size} failure(s)"
  exit 1
end
