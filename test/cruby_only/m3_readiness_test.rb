#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-G readiness gate negative controls (issue #66). Plain-Ruby
# assertions driving the REAL tools/m3_readiness_gate.rb CLI against
# fabricated per-target aggregates and native-test reports in a fixture
# repo — no toolchain, network or real candidate required:
#   - valid two-platform evidence passes and writes bound report
#   - missing platform/report in --require is FAIL; optional mode is
#     NOT RUN (exit 125), never a fake PASS
#   - stale outputs removed on validation failure and usage errors
#   - cross-candidate check binding, wrong platform, version/pin/source
#     tree drift, missing/unexpected/failed check rejected
#   - malformed JSON, wrong schema/verdict, duplicate/unknown target,
#     optional inventory case rejected
#   - native report status/case/entries/compiler/commit/source mismatch
#     rejected; cross-target commit disagreement rejected
#
# Prints "m3_readiness_test: PASS" and exits 0 only when every control holds.

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../tools/dist_candidate_check"

ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = RbConfig.ruby
GATE = File.join(ROOT, "tools/m3_readiness_gate.rb")
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_gate(*args, env: {}, chdir: ROOT)
  out, err, status = Open3.capture3({ "RUBY" => RUBY_BIN }.merge(env), RUBY_BIN, GATE, *args, chdir: chdir)
  [out, err, status]
end

def run_cmd(env, *cmd, chdir: ROOT)
  Open3.capture3(env, *cmd, chdir: chdir)
end

def source_tree_digest(root)
  files = Dir.chdir(root) do
    Dir.glob("{lib,examples}/**/*", File::FNM_DOTMATCH)
       .select { |f| File.lstat(f).file? rescue false }
       .sort
  end
  listing = files.map { |rel| "#{Digest::SHA256.file(File.join(root, rel)).hexdigest}  #{rel}\n" }.join
  Digest::SHA256.hexdigest(listing)
end

def sha256_json(doc)
  digest = Digest::SHA256.new
  digest.update(JSON.pretty_generate(doc) + "\n")
  digest.hexdigest
end

Dir.mktmpdir("m3-readiness-test") do |dir|
  repo = File.join(dir, "repo")
  FileUtils.mkdir_p(File.join(repo, "lib/ruby_mcp"))
  FileUtils.mkdir_p(File.join(repo, "examples/stdio_server/tools"))
  FileUtils.mkdir_p(File.join(repo, "test"))
  FileUtils.mkdir_p(File.join(repo, "docs/pins"))
  File.write(File.join(repo, "test/a_test.rb"), "# fixture\n")
  File.write(File.join(repo, "test/b_test.rb"), "# fixture\n")
  File.write(File.join(repo, "lib/ruby_mcp/version.rb"),
             "module RubyMCP\n  VERSION = \"0.0.0\"\nend\n")
  File.write(File.join(repo, "lib/ruby_mcp.rb"), "# fixture\n")
  File.write(File.join(repo, "examples/stdio_server.rb"), "# fixture\n")
  File.write(File.join(repo, "examples/stdio_server/tools/echo_tool.rb"), "# fixture\n")
  FileUtils.cp(File.join(ROOT, "docs/pins/toolchain.json"),
               File.join(repo, "docs/pins/toolchain.json"))
  pins = DistCandidate.expected_pins(File.join(repo, "docs/pins/toolchain.json"))
  version = "0.0.0"
  tree = source_tree_digest(repo)
  _o, e, st = run_cmd({}, "git", "-C", repo, "init", "-q")
  abort "m3_readiness_test: git init failed: #{e}" unless st.success?
  _o, e, st = run_cmd({}, "git", "-C", repo, "add", "-A")
  abort "m3_readiness_test: git add failed: #{e}" unless st.success?
  _o, e, st = run_cmd({}, "git", "-C", repo, "-c", "user.email=test@example.com",
                      "-c", "user.name=test", "-c", "commit.gpgsign=false",
                      "commit", "-q", "-m", "fixture")
  abort "m3_readiness_test: git commit failed: #{e}" unless st.success?
  commit, _e, st = run_cmd({}, "git", "-C", repo, "rev-parse", "HEAD")
  abort "m3_readiness_test: git rev-parse failed" unless st.success?
  commit = commit.strip
  cases = %w[build-manifest inspect measurement]
  inventory = {
    "schema" => "ruby-mcp-evidence-inventory/1",
    "cases" => cases.map { |n| { "name" => n, "required" => true } }
  }
  inv_path = File.join(dir, "inventory.json")
  File.write(inv_path, JSON.pretty_generate(inventory) + "\n")
  inv_sha = Digest::SHA256.file(inv_path).hexdigest

  make_agg = lambda do |system, machine, tarball, binary, tweak: nil|
    doc = {
      "schema" => "ruby-mcp-evidence-report/1", "kind" => "aggregate", "verdict" => "PASS",
      "candidate" => {
        "tarball_sha256" => tarball, "binary_sha256" => binary,
        "source_tree_sha256" => tree, "artifact_source_git_commit" => commit,
        "version" => version, "platform_system" => system, "platform_machine" => machine,
        "pins" => JSON.parse(JSON.generate(pins))
      },
      "inventory" => { "path" => "inventory.json", "sha256" => inv_sha,
                       "required" => cases, "optional" => [] },
      "checks" => cases.map do |name|
        { "name" => name, "gate" => "test", "status" => "PASS", "report" => "r.json",
          "verified_tarball_sha256" => tarball, "verified_binary_sha256" => binary,
          "verified_source_tree_sha256" => tree, "verified_source_git_commit" => commit }
      end
    }
    tweak.call(doc) if tweak
    doc
  end
  make_native = lambda do |system, machine, tweak: nil|
    doc = {
      "schema" => "ruby-mcp-native-test-report/1", "kind" => "gate",
      "status" => "PASS", "verdict" => "PASS",
      "platform" => { "system" => system, "machine" => machine },
      "pins" => JSON.parse(JSON.generate(pins)), "source_git_commit" => commit, "source_tree_sha256" => tree,
      "compiler" => { "version" => "spinel unreleased (#{pins['spinel_commit'][0, 8]}) [cc]" },
      "entries_discovered" => 2,
      "cases" => { "test/a_test.rb" => "PASS", "test/b_test.rb" => "PASS" },
      "failures" => [], "exit_status" => 0
    }
    tweak.call(doc) if tweak
    doc
  end
  write_doc = lambda do |name, doc|
    path = File.join(dir, name)
    File.write(path, doc.is_a?(String) ? doc : JSON.pretty_generate(doc) + "\n")
    path
  end
  good_am = write_doc.call("am.json", make_agg.call("Darwin", "arm64", "1" * 64, "2" * 64))
  good_al = write_doc.call("al.json", make_agg.call("Linux", "x86_64", "3" * 64, "4" * 64))
  good_nm = write_doc.call("nm.json", make_native.call("Darwin", "arm64"))
  good_nl = write_doc.call("nl.json", make_native.call("Linux", "x86_64"))
  out_path = File.join(dir, "out/readiness.json")
  base_args = lambda do |mac_agg: good_am, lin_agg: good_al, mac_nat: good_nm, lin_nat: good_nl, extra: []|
    ["--repo", repo, "--inventory", inv_path,
     "--target", "darwin-arm64=#{mac_agg},#{mac_nat}",
     "--target", "linux-x86_64=#{lin_agg},#{lin_nat}",
     "--out", out_path, *extra]
  end

  # 1. Valid two-platform evidence -> PASS report.
  _o, err, st = run_gate(*base_args.call(extra: ["--require"]))
  doc = File.file?(out_path) ? (JSON.parse(File.read(out_path)) rescue nil) : nil
  report("valid two-platform evidence -> PASS report",
         st.success? && doc.is_a?(Hash) &&
         doc["schema"] == "ruby-mcp-m3-readiness-report/1" &&
         doc["status"] == "PASS" && doc["verdict"] == "PASS" &&
         doc["version"] == version && doc["source_tree_sha256"] == tree &&
         doc["required_targets"] == %w[darwin-arm64 linux-x86_64] &&
         doc["targets"].keys.sort == %w[darwin-arm64 linux-x86_64] &&
         doc.dig("targets", "darwin-arm64", "platform") == { "system" => "Darwin", "machine" => "arm64" } &&
         doc.dig("targets", "linux-x86_64", "platform") == { "system" => "Linux", "machine" => "x86_64" } &&
         doc.dig("targets", "linux-x86_64", "distribution_cases") == 3 &&
         doc.dig("targets", "linux-x86_64", "native_test_entries") == 2 &&
         doc["checks"].size == 4 && doc["checks"].all? { |c| c["status"] == "PASS" },
         err.lines.first.to_s.strip)

  # 1b. Running from outside the repo root with an absolute inventory
  # path inside --repo still hashes the right file (INV-002).
  inside_inv = File.join(repo, "docs", "inventory.json")
  FileUtils.cp(inv_path, inside_inv)
  outside_out = File.join(dir, "outside-out.json")
  _o, err, st = run_gate("--repo", repo, "--inventory", inside_inv,
                         "--target", "darwin-arm64=#{good_am},#{good_nm}",
                         "--target", "linux-x86_64=#{good_al},#{good_nl}",
                         "--out", outside_out, "--require",
                         chdir: dir)
  report("--repo with absolute inventory outside cwd validated from another cwd",
         st.success? && File.file?(outside_out) &&
         (JSON.parse(File.read(outside_out)) rescue {})["status"] == "PASS",
         err.lines.first.to_s.strip)

  # 1c. Targets inside --repo from another cwd: hashing must use the
  # validated absolute paths, not display_path relative to the caller's cwd
  # (must neither ENOENT nor hash a same-named cwd decoy).
  repo_ev = File.join(repo, "evidence")
  FileUtils.mkdir_p(repo_ev)
  in_repo_am = File.join(repo_ev, "am.json")
  in_repo_nm = File.join(repo_ev, "nm.json")
  in_repo_al = File.join(repo_ev, "al.json")
  in_repo_nl = File.join(repo_ev, "nl.json")
  File.write(in_repo_am, JSON.pretty_generate(make_agg.call("Darwin", "arm64", "1" * 64, "2" * 64)) + "\n")
  File.write(in_repo_nm, JSON.pretty_generate(make_native.call("Darwin", "arm64")) + "\n")
  File.write(in_repo_al, JSON.pretty_generate(make_agg.call("Linux", "x86_64", "3" * 64, "4" * 64)) + "\n")
  File.write(in_repo_nl, JSON.pretty_generate(make_native.call("Linux", "x86_64")) + "\n")
  in_repo_args = ["--repo", repo, "--inventory", inside_inv,
                  "--target", "darwin-arm64=#{in_repo_am},#{in_repo_nm}",
                  "--target", "linux-x86_64=#{in_repo_al},#{in_repo_nl}",
                  "--require"]
  in_repo_out = File.join(dir, "in-repo-out.json")
  _o, err, st = run_gate(*in_repo_args, "--out", in_repo_out, chdir: dir)
  in_repo_doc = File.file?(in_repo_out) ? (JSON.parse(File.read(in_repo_out)) rescue nil) : nil
  expected_hashes = {
    "darwin-arm64" => [in_repo_am, in_repo_nm],
    "linux-x86_64" => [in_repo_al, in_repo_nl]
  }
  no_decoy_ok = st.success? && in_repo_doc.is_a?(Hash) && expected_hashes.all? do |label, (agg, nat)|
    art = in_repo_doc.dig("artifacts", label)
    art && art.dig("aggregate", "path") == "evidence/#{File.basename(agg)}" &&
      art.dig("aggregate", "sha256") == Digest::SHA256.file(agg).hexdigest &&
      art.dig("native_report", "path") == "evidence/#{File.basename(nat)}" &&
      art.dig("native_report", "sha256") == Digest::SHA256.file(nat).hexdigest
  end
  decoy_ev = File.join(dir, "evidence")
  FileUtils.mkdir_p(decoy_ev)
  %w[am.json nm.json al.json nl.json].each do |name|
    File.write(File.join(decoy_ev, name), "{\"decoy\": true}\n")
  end
  decoy_out = File.join(dir, "in-repo-decoy-out.json")
  _o, err2, st2 = run_gate(*in_repo_args, "--out", decoy_out, chdir: dir)
  decoy_doc = File.file?(decoy_out) ? (JSON.parse(File.read(decoy_out)) rescue nil) : nil
  decoy_ok = st2.success? && decoy_doc.is_a?(Hash) && expected_hashes.all? do |label, (agg, nat)|
    art = decoy_doc.dig("artifacts", label)
    art && art.dig("aggregate", "sha256") == Digest::SHA256.file(agg).hexdigest &&
      art.dig("native_report", "sha256") == Digest::SHA256.file(nat).hexdigest
  end
  report("targets under --repo from another cwd hash validated files not cwd decoys",
         no_decoy_ok && decoy_ok,
         no_decoy_ok && decoy_ok ? "paths=repo-relative hashes=repo-files" : (err.lines.first || err2.lines.first).to_s.strip)

  # 2. Stale output removed on failure and on invalid usage.
  File.write(out_path, "{\"stale\":true}\n")
  _o, err, st = run_gate(*base_args.call(extra: ["--require", "--bogus"]))
  report("usage error removes stale report (exit 2)",
         st.exitstatus == 2 && !File.exist?(out_path) && err.include?("unknown argument"),
         "exit=#{st.exitstatus}")

  # 3. Missing target: required FAIL removes stale; optional NOT RUN.
  missing_args = ["--repo", repo, "--inventory", inv_path,
                  "--target", "darwin-arm64=#{good_am},#{good_nm}",
                  "--out", out_path]
  File.write(out_path, "{\"stale\":true}\n")
  _o, err, st = run_gate(*missing_args, "--require")
  report("missing target required mode -> FAIL, stale removed",
         st.exitstatus == 1 && !File.exist?(out_path) &&
         err.include?("missing required target"),
         "exit=#{st.exitstatus}")
  _o, err, st = run_gate(*missing_args)
  missing_doc = File.file?(out_path) ? (JSON.parse(File.read(out_path)) rescue nil) : nil
  report("missing target optional mode -> NOT RUN (125), no PASS",
         st.exitstatus == 125 && missing_doc.is_a?(Hash) &&
         missing_doc["status"] == "NOT RUN" &&
         missing_doc["missing_targets"] == ["linux-x86_64"],
         "exit=#{st.exitstatus}")
  File.delete(out_path) if File.exist?(out_path)

  # 4. Missing evidence file in required mode.
  _o, err, st = run_gate(*base_args.call(mac_nat: File.join(dir, "absent.json"), extra: ["--require"]))
  report("missing native report required mode -> FAIL",
         st.exitstatus == 1 && err.include?("missing evidence file") && !File.exist?(out_path),
         err.lines.first.to_s.strip)

  # 5. Mutated aggregates rejected.
  agg_mutations = {
    "check cross-candidate binding" => lambda do |d|
      d["checks"][0]["verified_binary_sha256"] = "f" * 64
    end,
    "candidate source tree drift" => lambda do |d|
      d["candidate"]["source_tree_sha256"] = "0" * 64
    end,
    "candidate version mismatch" => lambda do |d|
      d["candidate"]["version"] = "9.9.9"
    end,
    "candidate pins mismatch" => lambda do |d|
      d["candidate"]["pins"]["protocol_revision"] = "1999-01-01"
    end,
    "wrong platform" => lambda do |d|
      d["candidate"]["platform_system"] = "Darwin"
    end,
    "missing required check" => lambda do |d|
      d["checks"].pop
    end,
    "unexpected check" => lambda do |d|
      d["checks"] << d["checks"][0].merge("name" => "unexpected-case")
    end,
    "failed required check" => lambda do |d|
      d["checks"][0]["status"] = "FAIL"
    end,
    "aggregate verdict FAIL" => lambda do |d|
      d["verdict"] = "FAIL"
    end,
    "inventory sha mismatch" => lambda do |d|
      d["inventory"]["sha256"] = "0" * 64
    end
  }
  agg_mutations.each do |label, tweak|
    File.write(out_path, "{\"stale\":true}\n")
    bad = make_agg.call("Linux", "x86_64", "3" * 64, "4" * 64, tweak: tweak)
    path = write_doc.call("bad-agg-#{label.tr(' ', '-')}.json", bad)
    _o, _e, st = run_gate(*base_args.call(lin_agg: path, extra: ["--require"]))
    report("aggregate rejects #{label}", st.exitstatus == 1 && !File.exist?(out_path),
           "exit=#{st.exitstatus}")
  end
  _o, _e, st = run_gate(*base_args.call(lin_agg: write_doc.call("malformed.json", "{not json"), extra: ["--require"]))
  report("malformed aggregate JSON rejected", st.exitstatus == 1 && !File.exist?(out_path),
         "exit=#{st.exitstatus}")
  inv_opt = File.join(dir, "inventory-optional.json")
  File.write(inv_opt, JSON.pretty_generate({ "schema" => "ruby-mcp-evidence-inventory/1",
                                             "cases" => [{ "name" => "build-manifest", "required" => false }] }) + "\n")
  _o, _e, st = run_gate("--repo", repo, "--inventory", inv_opt,
                        "--target", "darwin-arm64=#{good_am},#{good_nm}",
                        "--target", "linux-x86_64=#{good_al},#{good_nl}",
                        "--out", out_path, "--require")
  report("inventory with optional case rejected", st.exitstatus == 1 && !File.exist?(out_path),
         "exit=#{st.exitstatus}")

  # 6. Native report mutations rejected.
  native_mutations = {
    "status FAIL" => lambda do |d|
      d["status"] = "FAIL"
      d["verdict"] = "FAIL"
    end,
    "case FAIL" => lambda do |d|
      d["cases"]["test/a_test.rb"] = "FAIL"
      d["failures"] = ["test/a_test.rb"]
    end,
    "source tree mismatch" => lambda do |d|
      d["source_tree_sha256"] = "0" * 64
    end,
    "source commit mismatch" => lambda do |d|
      d["source_git_commit"] = "b" * 40
    end,
    "platform mismatch" => lambda do |d|
      d["platform"]["machine"] = "arm64"
    end,
    "entries mismatch" => lambda do |d|
      d["entries_discovered"] = 3
    end,
    "fabricated single passing entry" => lambda do |d|
      d["entries_discovered"] = 1
      d["cases"] = { "test/a_test.rb" => "PASS" }
    end,
    "unexpected test entry name" => lambda do |d|
      d["cases"] = { "test/a_test.rb" => "PASS", "test/fake_test.rb" => "PASS" }
    end,
    "compiler pin mismatch" => lambda do |d|
      d["compiler"]["version"] = "spinel other"
    end,
    "non-empty failures" => lambda do |d|
      d["failures"] = ["x"]
    end,
    "pins mismatch" => lambda do |d|
      d["pins"]["spinel_commit"] = "0" * 40
    end
  }
  native_mutations.each do |label, tweak|
    bad = make_native.call("Linux", "x86_64", tweak: tweak)
    path = write_doc.call("bad-native-#{label.tr(' ', '-')}.json", bad)
    File.write(out_path, "{\"stale\":true}\n")
    _o, _e, st = run_gate(*base_args.call(lin_nat: path, extra: ["--require"]))
    report("native report rejects #{label}", st.exitstatus == 1 && !File.exist?(out_path),
           "exit=#{st.exitstatus}")
  end

  # 7. Cross-target source commit disagreement rejected.
  disagree = make_native.call("Linux", "x86_64", tweak: lambda do |d|
    d["source_git_commit"] = "b" * 40
  end)
  path = write_doc.call("disagree.json", disagree)
  _o, err, st = run_gate(*base_args.call(lin_nat: path, extra: ["--require"]))
  report("native/cross-candidate commit disagreement rejected",
         st.exitstatus == 1 && !File.exist?(out_path) &&
         err.include?("source_git_commit"),
         err.lines.first.to_s.strip)

  # 7b. Arbitrary/non-ancestor candidate commit rejected even when all
  # bindings and the native report agree (no arbitrary commit bypass).
  fake_commit = "f" * 40
  fake_agg = make_agg.call("Linux", "x86_64", "3" * 64, "4" * 64, tweak: lambda do |d|
    d["candidate"]["artifact_source_git_commit"] = fake_commit
    d["checks"].each { |c| c["verified_source_git_commit"] = fake_commit }
  end)
  fake_nat = make_native.call("Linux", "x86_64", tweak: lambda do |d|
    d["source_git_commit"] = fake_commit
  end)
  fake_agg_path = write_doc.call("fake-commit-agg.json", fake_agg)
  fake_nat_path = write_doc.call("fake-commit-native.json", fake_nat)
  File.write(out_path, "{\"stale\":true}\n")
  _o, err, st = run_gate(*base_args.call(lin_agg: fake_agg_path, lin_nat: fake_nat_path, extra: ["--require"]))
  report("arbitrary candidate commit not in checkout history rejected",
         st.exitstatus == 1 && !File.exist?(out_path) &&
         err.include?("not in checkout history"),
         err.lines.first.to_s.strip)

  # 8. Duplicate/unknown target labels usage errors remove stale output.
  File.write(out_path, "{\"stale\":true}\n")
  _o, err, st = run_gate("--repo", repo, "--inventory", inv_path,
                         "--target", "darwin-arm64=#{good_am},#{good_nm}",
                         "--target", "darwin-arm64=#{good_am},#{good_nm}",
                         "--target", "linux-x86_64=#{good_al},#{good_nl}",
                         "--out", out_path, "--require")
  report("duplicate target rejected as usage error and stale removed",
         st.exitstatus == 2 && !File.exist?(out_path) && err.include?("duplicate"),
         err.lines.first.to_s.strip)
  _o, err, st = run_gate("--repo", repo, "--inventory", inv_path,
                         "--target", "bogus=#{good_am},#{good_nm}",
                         "--out", out_path, "--require")
  report("unknown target rejected as usage error",
         st.exitstatus == 2 && !File.exist?(out_path) && err.include?("unknown target"),
         err.lines.first.to_s.strip)
end

if FAILED.empty?
  puts "m3_readiness_test: PASS"
  exit 0
else
  puts "m3_readiness_test: FAIL (#{FAILED.size} failure(s))"
  exit 1
end
