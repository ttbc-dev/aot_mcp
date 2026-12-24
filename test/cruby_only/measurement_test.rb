#!/usr/bin/env ruby
# frozen_string_literal: true

# M3-F measurement harness negative controls (issue #65). Plain-Ruby
# assertions driving the REAL tools/measure.py and tools/measure_gate.rb
# against fabricated executable servers/packages — no Spinel toolchain
# required:
#   - positive fabricated product server produces a complete validated
#     report (sizes, all six workloads, warmup/cold metadata, p95/median,
#     RSS raw/bytes conversion, raw samples, semantic validation)
#   - malformed JSON / wrong semantics / missing responses / non-zero exit
#     / timeout runs are rejected and never leave a stale/partial report
#   - wrong binary hash is rejected before measurement (measure.py and the
#     from-env gate path, which also clears stale gate outputs)
#   - missing readings and unit-conversion errors are rejected by the
#     measure.py and measure_gate.rb self-tests
#   - the legacy M0-F slice profile remains available separately
#
# Prints "measurement_test: PASS" and exits 0 only when every control
# holds. If python3 is absent the test records SKIP (the gate records
# NOT RUN and fails in required mode).

require "digest"
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require_relative "../../tools/dist_wire_driver"

ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = RbConfig.ruby
PYTHON = ENV["MEASURE_PYTHON"].to_s.empty? ? "python3" : ENV["MEASURE_PYTHON"]
MEASURE = File.join(ROOT, "tools/measure.py")
GATE = File.join(ROOT, "tools/measure_gate.rb")
PRODUCT_SESSION = File.binread(File.join(ROOT, "examples/stdio_server/session.jsonl"))
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_cmd(env, *cmd, chdir: ROOT)
  out, err, status = Open3.capture3(env, *cmd, chdir: chdir)
  [out, err, status]
end

def sha256_file(path)
  Digest::SHA256.file(path).hexdigest
end

def write_executable(path, body)
  File.write(path, body)
  FileUtils.chmod(0o755, path)
  path
end

def fabricate_fake_server(dir, name, mode:, pid_file: nil)
  init_result = {
    "protocolVersion" => "2025-11-25",
    "capabilities" => { "tools" => {} },
    "serverInfo" => { "name" => "ruby-mcp-example", "version" => "0.0.0" },
    "instructions" => "Provisional ruby-mcp example server"
  }
  tools_json = JSON.generate(expected_tools)
  init_json = JSON.generate(init_result)
  script = <<~RUBY
    #!#{RUBY_BIN}
    require "json"
    MODE = #{mode.inspect}
    PID_FILE = #{pid_file.inspect}
    TOOLS = JSON.parse(#{tools_json.inspect})
    INIT = JSON.parse(#{init_json.inspect})
    $stdout.sync = true
    File.write(PID_FILE, Process.pid.to_s) if PID_FILE
    if MODE == "hang"
      sleep 10
      exit 0
    end
    exit 3 if MODE == "exit3"
    exit 0 if MODE == "silent"
    STDIN.each_line do |line|
      line = line.strip
      next if line.empty?
      begin
        req = JSON.parse(line)
      rescue JSON::ParserError
        next
      end
      next unless req.is_a?(Hash) && req.key?("id")
      id = req["id"]
      case req["method"]
      when "initialize"
        result = INIT.dup
        result["protocolVersion"] = "2099-01-01" if MODE == "wrong_semantics"
        resp = { "jsonrpc" => "2.0", "id" => id, "result" => result }
      when "ping"
        resp = { "jsonrpc" => "2.0", "id" => id, "result" => {} }
      when "tools/list"
        resp = { "jsonrpc" => "2.0", "id" => id, "result" => { "tools" => TOOLS } }
      when "tools/call"
        params = req["params"].is_a?(Hash) ? req["params"] : {}
        name = params["name"]
        args = params["arguments"].is_a?(Hash) ? params["arguments"] : {}
        case name
        when "echo"
          text = "echo:\#{args["text"]}"
          text = "wrong" if MODE == "wrong_echo"
          resp = { "jsonrpc" => "2.0", "id" => id,
                   "result" => { "content" => [{ "type" => "text", "text" => text }] } }
        when "word_count"
          words = args["text"].to_s.split.length
          resp = { "jsonrpc" => "2.0", "id" => id,
                   "result" => { "content" => [{ "type" => "text", "text" => "words:\#{words}" }] } }
        when "status"
          resp = { "jsonrpc" => "2.0", "id" => id,
                   "result" => {
                     "content" => [{ "type" => "text", "text" => "status:ok" }],
                     "structuredContent" => { "status" => "ok", "server" => "ruby-mcp-example" }
                   } }
        else
          resp = { "jsonrpc" => "2.0", "id" => id, "error" => { "code" => -32_602, "message" => "Unknown tool" } }
        end
      else
        resp = { "jsonrpc" => "2.0", "id" => id, "error" => { "code" => -32_601, "message" => "Method not found" } }
      end
      if MODE == "malformed"
        STDOUT.puts("not json")
      else
        STDOUT.puts(JSON.generate(resp))
      end
    end
    exit 0
  RUBY
  write_executable(File.join(dir, name), script)
end

def fabricate_tarball(dir, binary_src, session_bytes: PRODUCT_SESSION, slice: false)
  top_name = slice ? "mcp-slice-server-0.0.0-test" : "mcp-example-server-0.0.0-test"
  bin_name = slice ? "mcp-slice-server" : "mcp-example-server"
  pkg = File.join(dir, top_name)
  FileUtils.mkdir_p(File.join(pkg, "bin"))
  FileUtils.mkdir_p(File.join(pkg, "examples"))
  FileUtils.cp(binary_src, File.join(pkg, "bin", bin_name))
  FileUtils.chmod(0o755, File.join(pkg, "bin", bin_name))
  File.write(File.join(pkg, "examples/session.jsonl"), session_bytes)
  tarball = File.join(dir, "#{top_name}.tar.gz")
  _o, err, st = run_cmd({}, "tar", "-czf", tarball, "-C", dir, top_name)
  abort "measurement_test: tar failed: #{err}" unless st.success?
  tarball
end

python_ok = system(PYTHON, "-c", "import sys", out: File::NULL, err: File::NULL)
unless python_ok
  puts "measurement_test: SKIP - #{PYTHON} unavailable"
  exit 0
end

Dir.mktmpdir("measurement-test") do |dir|
  product_session_path = File.join(dir, "session.jsonl")
  File.binwrite(product_session_path, PRODUCT_SESSION)
  session_sha = sha256_file(product_session_path)

  # 1. Positive fabricated product server/package.
  good_bin = fabricate_fake_server(dir, "good-server", mode: "good")
  good_tar = fabricate_tarball(dir, good_bin)
  good_bin_sha = sha256_file(good_bin)
  good_tar_sha = sha256_file(good_tar)
  good_report = File.join(dir, "good-report.json")
  out, err, st = run_cmd({}, PYTHON, MEASURE,
                         "--profile", "product",
                         "--binary", good_bin,
                         "--session", product_session_path,
                         "--tarball", good_tar,
                         "--out", good_report,
                         "--samples", "2", "--warmup", "1", "--bulk-calls", "3",
                         "--deadline", "5",
                         "--pins", File.join(ROOT, "docs/pins/toolchain.json"),
                         "--expected-version", "0.0.0",
                         "--expected-binary-sha256", good_bin_sha,
                         "--expected-tarball-sha256", good_tar_sha,
                         "--expected-session-sha256", session_sha)
  doc = File.file?(good_report) ? (JSON.parse(File.read(good_report)) rescue nil) : nil
  expected_unit = RUBY_PLATFORM.include?("darwin") ? "bytes" : "kilobytes"
  expected_scale = expected_unit == "bytes" ? 1 : 1024
  workload_names = %w[cold-start-eof cold-start-initialize idle-ping
                      reference-call-echo representative-session
                      initialize-list-one-call repeated-calls]
  positive_ok = st.success? && doc.is_a?(Hash) &&
                doc["schema"] == "ruby-mcp-measurement-report/1" &&
                doc["profile"] == "product" && doc["status"] == "PASS" &&
                doc["version"] == "0.0.0" &&
                doc.dig("artifact", "tarball", "sha256") == "sha256:#{good_tar_sha}" &&
                doc.dig("artifact", "binary", "sha256") == "sha256:#{good_bin_sha}" &&
                doc.dig("artifact", "binary_sha256_matches_tarball") == true &&
                doc.dig("artifact", "session_sha256_matches_tarball") == true &&
                doc.dig("sizes", "tarball_archive_bytes") == File.size(good_tar) &&
                doc.dig("sizes", "binary_bytes") == File.size(good_bin) &&
                doc.dig("sizes", "extracted_install_bytes").to_i > File.size(good_bin) &&
                doc["rss_unit"] == expected_unit &&
                doc["rss_scale_to_bytes"] == expected_scale &&
                doc.dig("sampling", "measured_samples_per_workload") == 2 &&
                doc.dig("sampling", "warmup_samples_per_workload") == 1 &&
                doc.dig("sampling", "cold_definition").to_s.length > 0 &&
                doc.dig("clock", "unit") == "milliseconds" &&
                doc.dig("workloads")&.keys&.sort == workload_names.sort &&
                workload_names.all? do |wname|
                  w = doc["workloads"][wname]
                  w.is_a?(Hash) && w["status"] == "PASS" && w["validation"]["ok"] == true &&
                    w["samples"].is_a?(Array) && w["samples"].size == 2 &&
                    w["warmup_samples"].is_a?(Array) && w["warmup_samples"].size == 1 &&
                    w["summary"]["n"] == 2 &&
                    w["summary"]["timing_ms"].is_a?(Hash) &&
                    w["summary"]["timing_ms"].key?("median") &&
                    w["summary"]["timing_ms"].key?("p95") &&
                    w["summary"].key?("max_rss_kib") &&
                    w["samples"].all? do |s|
                      s["exit"] == 0 && s["timed_out"] == false &&
                        s["validation"]["ok"] == true && s["validation"]["errors"] == [] &&
                        s["max_rss_raw"].to_i > 0 &&
                        s["rss_bytes"] == s["max_rss_raw"] * expected_scale &&
                        s["wall_ms"].is_a?(Numeric) &&
                        (wname != "cold-start-initialize" || s["initialize_ms"] <= s["wall_ms"])
                    end
                end &&
                doc["workloads"]["repeated-calls"]["calls"] == 3 &&
                doc["workloads"]["repeated-calls"]["validation"]["expected_responses"] == 4 &&
                doc["workloads"]["initialize-list-one-call"]["validation"]["expected_responses"] == 3 &&
                doc["inputs"]["one_call_session"]["calls"] == 1 &&
                doc.dig("inputs", "bulk_session", "path") == "<generated>/bulk-session.jsonl" &&
                doc.dig("inputs", "one_call_session", "path") == "<generated>/one-call-session.jsonl" &&
                doc.dig("workloads", "representative-session", "stdin") == "<extracted-candidate>/examples/session.jsonl" &&
                doc.dig("workloads", "initialize-list-one-call", "stdin") == "<generated>/one-call-session.jsonl" &&
                doc.dig("workloads", "repeated-calls", "stdin") == "<generated>/bulk-session.jsonl"
  report("positive fabricated product candidate -> complete validated report", positive_ok,
         st.success? ? nil : (err.lines.last || out.lines.last).to_s.strip)

  # 2. Malformed stdout rejected; pre-existing stale report removed.
  malformed_bin = fabricate_fake_server(dir, "malformed-server", mode: "malformed")
  malformed_tar = fabricate_tarball(File.join(dir, "malformed-pkg"), malformed_bin) rescue nil
  malformed_tar ||= begin
    FileUtils.mkdir_p(File.join(dir, "malformed-pkg"))
    fabricate_tarball(File.join(dir, "malformed-pkg"), malformed_bin)
  end
  malformed_report = File.join(dir, "malformed-report.json")
  File.write(malformed_report, "{\"stale\":true}\n")
  out, err, st = run_cmd({}, PYTHON, MEASURE,
                         "--profile", "product", "--binary", malformed_bin,
                         "--session", product_session_path, "--tarball", malformed_tar,
                         "--out", malformed_report, "--samples", "1", "--warmup", "0",
                         "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0")
  report("malformed JSON stdout rejected and stale report removed",
         !st.success? && !File.exist?(malformed_report) &&
         (err + out).include?("FAIL"),
         "exit=#{st.exitstatus}")

  # 3. Wrong semantics rejected (initialize protocol version and echo result).
  wrong_init_bin = fabricate_fake_server(dir, "wrong-init-server", mode: "wrong_semantics")
  wrong_init_tar = fabricate_tarball(File.join(dir, "wrong-init-pkg"), wrong_init_bin)
  wrong_init_report = File.join(dir, "wrong-init-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", wrong_init_bin,
                        "--session", product_session_path, "--tarball", wrong_init_tar,
                        "--out", wrong_init_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0")
  report("wrong initialize semantics rejected",
         !st.success? && !File.exist?(wrong_init_report) &&
         (err.include?("validation") || err.include?("initialize")),
         err.lines.first.to_s.strip)

  wrong_echo_bin = fabricate_fake_server(dir, "wrong-echo-server", mode: "wrong_echo")
  wrong_echo_tar = fabricate_tarball(File.join(dir, "wrong-echo-pkg"), wrong_echo_bin)
  wrong_echo_report = File.join(dir, "wrong-echo-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", wrong_echo_bin,
                        "--session", product_session_path, "--tarball", wrong_echo_tar,
                        "--out", wrong_echo_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0")
  report("wrong echo result semantics rejected",
         !st.success? && !File.exist?(wrong_echo_report) &&
         (err.include?("validation") || err.include?("echo")),
         err.lines.first.to_s.strip)

  # 4. Non-zero exit rejected.
  exit3_bin = fabricate_fake_server(dir, "exit3-server", mode: "exit3")
  exit3_tar = fabricate_tarball(File.join(dir, "exit3-pkg"), exit3_bin)
  exit3_report = File.join(dir, "exit3-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", exit3_bin,
                        "--session", product_session_path, "--tarball", exit3_tar,
                        "--out", exit3_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0")
  report("non-zero exit rejected (never a fast sample)",
         !st.success? && !File.exist?(exit3_report) && err.include?("exit status"),
         err.lines.first.to_s.strip)

  # 5. Silent/missing response rejected.
  silent_bin = fabricate_fake_server(dir, "silent-server", mode: "silent")
  silent_tar = fabricate_tarball(File.join(dir, "silent-pkg"), silent_bin)
  silent_report = File.join(dir, "silent-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", silent_bin,
                        "--session", product_session_path, "--tarball", silent_tar,
                        "--out", silent_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0")
  report("missing responses rejected",
         !st.success? && !File.exist?(silent_report) &&
         (err.include?("missing") || err.include?("expected 1 response")),
         err.lines.first.to_s.strip)

  # 6. Timeout rejected with hard deadline and no orphan process.
  hang_pid_file = File.join(dir, "hang.pid")
  hang_bin = fabricate_fake_server(dir, "hang-server", mode: "hang", pid_file: hang_pid_file)
  hang_tar = fabricate_tarball(File.join(dir, "hang-pkg"), hang_bin)
  hang_report = File.join(dir, "hang-report.json")
  started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", hang_bin,
                        "--session", product_session_path, "--tarball", hang_tar,
                        "--out", hang_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "1", "--expected-version", "0.0.0")
  elapsed = Process.clock_gettime(Process::CLOCK_MONOTONIC) - started
  pid_dead = begin
    if File.file?(hang_pid_file)
      Process.kill(0, File.read(hang_pid_file).to_i)
      false
    else
      true
    end
  rescue Errno::ESRCH
    true
  rescue Errno::EPERM
    false
  end
  report("timeout rejected within deadline with no orphan",
         !st.success? && !File.exist?(hang_report) && pid_dead &&
         elapsed < 8 && (err.include?("timed out") || err.include?("FAIL")),
         "exit=#{st.exitstatus} elapsed=#{elapsed.round(2)}s pid_dead=#{pid_dead}")

  # 7. Wrong binary hash rejected before measurement (tarball/binary mismatch
  # and expected-hash mismatch).
  other_bin = File.join(dir, "other-server")
  FileUtils.cp(good_bin, other_bin)
  File.open(other_bin, "a") { |f| f.puts("# different binary bytes") }
  FileUtils.chmod(0o755, other_bin)
  wrong_bin_report = File.join(dir, "wrong-bin-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", other_bin,
                        "--session", product_session_path, "--tarball", good_tar,
                        "--out", wrong_bin_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0")
  report("wrong binary hash rejected before measurement",
         !st.success? && !File.exist?(wrong_bin_report) &&
         err.include?("--binary SHA256 != tarball binary SHA256"),
         err.lines.first.to_s.strip)

  # 7b. Invalid CLI arguments reject before any measurement and remove a
  # pre-existing stale report (INV-001).
  stale_args_report = File.join(dir, "stale-args-report.json")
  invalid_arg_cases = [
    [["--profile", "product", "--samples=0"], "--samples"],
    [["--profile", "product", "--samples=abc"], "--samples"],
    [["--profile", "product", "--warmup=-1"], "--warmup"],
    [["--profile", "product", "--bulk-calls=0"], "--bulk-calls"],
    [["--profile", "product", "--deadline=0"], "--deadline"],
    [["--profile", "slice", "--samples=abc"], "--samples"]
  ]
  invalid_args_ok = true
  invalid_arg_details = []
  invalid_arg_cases.each do |arg_list, needle|
    File.write(stale_args_report, "{\"stale\":true}\n")
    _o, err, st = run_cmd({}, PYTHON, MEASURE, *arg_list, "--out", stale_args_report)
    ok = !st.success? && !File.exist?(stale_args_report) && err.include?(needle)
    invalid_args_ok &&= ok
    invalid_arg_details << "#{needle}=#{ok}"
  end
  report("invalid CLI args rejected and stale report removed", invalid_args_ok,
         invalid_arg_details.join(" "))

  # 7b2. Malformed expected-hash arguments follow the 'measure: FAIL' path
  # (no uncaught traceback) and remove a stale report.
  malformed_sha_report = File.join(dir, "malformed-sha-report.json")
  File.write(malformed_sha_report, "{\"stale\":true}\n")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", good_bin,
                        "--session", product_session_path, "--tarball", good_tar,
                        "--out", malformed_sha_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5",
                        "--expected-version", "0.0.0",
                        "--expected-binary-sha256", "not-a-sha")
  report("malformed expected SHA256 rejected cleanly without traceback",
         !st.success? && !File.exist?(malformed_sha_report) &&
         err.include?("measure: FAIL") && !err.include?("Traceback") &&
         err.include?("malformed SHA256"),
         err.lines.first.to_s.strip)

  # 7c. Unsafe archive members (symlink/traversal) are rejected BEFORE
  # extraction writes anything, in both product and slice profiles (INV-002).
  evil_script = File.join(dir, "make-evil-tar.py")
  File.write(evil_script, <<~PY)
    import io, sys, tarfile
    mode, out = sys.argv[1], sys.argv[2]
    with tarfile.open(out, "w:gz") as tf:
        if mode == "traversal":
            info = tarfile.TarInfo("../measure-escape.txt")
            data = b"pwned"
            info.size = len(data)
            tf.addfile(info, io.BytesIO(data))
        else:
            info = tarfile.TarInfo("mcp-example-server-0.0.0-test/bin/link")
            info.type = tarfile.SYMTYPE
            info.linkname = "/etc/passwd"
            tf.addfile(info)
  PY
  symlink_tar = File.join(dir, "evil-symlink.tar.gz")
  traversal_tar = File.join(dir, "evil-traversal.tar.gz")
  _o, e1, s1 = run_cmd({}, PYTHON, evil_script, "symlink", symlink_tar)
  _o, e2, s2 = run_cmd({}, PYTHON, evil_script, "traversal", traversal_tar)
  abort "measurement_test: evil tar build failed: #{e1}#{e2}" unless s1.success? && s2.success?
  unsafe_report = File.join(dir, "unsafe-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", good_bin,
                        "--session", product_session_path, "--tarball", symlink_tar,
                        "--out", unsafe_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5",
                        "--expected-version", "0.0.0")
  report("unsafe archive member rejected before extraction (product symlink)",
         !st.success? && !File.exist?(unsafe_report) &&
         err.include?("unsafe archive member"),
         err.lines.first.to_s.strip)
  slice_unsafe_report = File.join(dir, "slice-unsafe-report.json")
  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "slice", "--binary", good_bin,
                        "--session", product_session_path, "--tarball", traversal_tar,
                        "--out", slice_unsafe_report, "--samples", "1",
                        "--bulk-calls", "2")
  report("unsafe archive member rejected before extraction (slice traversal)",
         !st.success? && !File.exist?(slice_unsafe_report) &&
         err.include?("unsafe archive member"),
         err.lines.first.to_s.strip)

  _o, err, st = run_cmd({}, PYTHON, MEASURE,
                        "--profile", "product", "--binary", good_bin,
                        "--session", product_session_path, "--tarball", good_tar,
                        "--out", wrong_bin_report, "--samples", "1", "--warmup", "0",
                        "--bulk-calls", "2", "--deadline", "5", "--expected-version", "0.0.0",
                        "--expected-binary-sha256", "0" * 64)
  report("expected binary digest mismatch rejected",
         !st.success? && !File.exist?(wrong_bin_report) &&
         err.include?("binary SHA256 mismatch"),
         err.lines.first.to_s.strip)

  # 8. Gate from-env path rejects wrong binary hash and clears stale outputs.
  gate_dir = File.join(dir, "gate-wrong-bin")
  FileUtils.mkdir_p(gate_dir)
  gate_report = File.join(gate_dir, "gate-measurement.json")
  gate_details = File.join(gate_dir, "measurement-details.json")
  File.write(gate_report, "{\"stale\":true}\n")
  File.write(gate_details, "{\"stale\":true}\n")
  gate_stale_one_call = File.join(gate_dir, "one-call-session.jsonl")
  File.write(gate_stale_one_call, "{\"stale\":true}\n")
  dist_keys = %w[DIST_REPO_ROOT DIST_TARBALL DIST_BINARY DIST_TARBALL_SHA256
                 DIST_BINARY_SHA256 DIST_SOURCE_TREE_SHA256 DIST_SOURCE_GIT_COMMIT
                 DIST_VERSION DIST_PLATFORM_SYSTEM DIST_PLATFORM_MACHINE
                 DIST_PINS_FILE DIST_CANDIDATE_MANIFEST DIST_OUT_DIR
                 DIST_CHECK_NAME DIST_CHECK_DIR DIST_GATE_REPORT
                 DIST_CHECK_DEADLINE]
  env = dist_keys.to_h { |k| [k, nil] }.merge(
    "RUBY" => RUBY_BIN,
    "DIST_REPO_ROOT" => ROOT,
    "DIST_TARBALL" => good_tar,
    "DIST_BINARY" => good_bin,
    "DIST_TARBALL_SHA256" => good_tar_sha,
    "DIST_BINARY_SHA256" => "0" * 64,
    "DIST_SOURCE_TREE_SHA256" => "1" * 64,
    "DIST_SOURCE_GIT_COMMIT" => "2" * 40,
    "DIST_VERSION" => "0.0.0",
    "DIST_PLATFORM_SYSTEM" => run_cmd({}, "uname", "-s")[0].strip,
    "DIST_PLATFORM_MACHINE" => run_cmd({}, "uname", "-m")[0].strip,
    "DIST_PINS_FILE" => File.join(ROOT, "docs/pins/toolchain.json"),
    "DIST_OUT_DIR" => gate_dir,
    "DIST_GATE_REPORT" => gate_report,
    "DIST_CHECK_DEADLINE" => "30"
  )
  _o, err, st = run_cmd(env, RUBY_BIN, GATE, "--from-env")
  report("gate rejects wrong binary hash and clears stale outputs",
         !st.success? && !File.exist?(gate_report) && !File.exist?(gate_details) &&
         !File.exist?(gate_stale_one_call) &&
         err.include?("binary SHA256"),
         "exit=#{st.exitstatus}")

  # 8b. Earlier usage/validation rejections also clear stale gate evidence
  # before exiting (INV-001).
  gate_early_dir = File.join(dir, "gate-early-reject")
  FileUtils.mkdir_p(gate_early_dir)
  gate_early_report = File.join(gate_early_dir, "gate-measurement.json")
  gate_early_details = File.join(gate_early_dir, "measurement-details.json")
  gate_early_one_call = File.join(gate_early_dir, "one-call-session.jsonl")
  gate_early_env = env.merge("DIST_OUT_DIR" => gate_early_dir,
                             "DIST_GATE_REPORT" => gate_early_report)
  early_gate_cases = [
    ["missing DIST_VERSION", { "DIST_VERSION" => nil }, "DIST_VERSION"],
    ["samples < 30", { "MEASURE_SAMPLES" => "29" }, "measurement contract"],
    ["malformed tarball SHA", { "DIST_TARBALL_SHA256" => "not-a-sha" }, "DIST_TARBALL_SHA256"]
  ]
  early_gate_ok = true
  early_gate_details = []
  early_gate_cases.each do |label, overrides, needle|
    File.write(gate_early_report, "{\"stale\":true}\n")
    File.write(gate_early_details, "{\"stale\":true}\n")
    File.write(gate_early_one_call, "{\"stale\":true}\n")
    _o, err, st = run_cmd(gate_early_env.merge(overrides), RUBY_BIN, GATE, "--from-env")
    ok = !st.success? && !File.exist?(gate_early_report) &&
         !File.exist?(gate_early_details) && !File.exist?(gate_early_one_call) &&
         err.include?(needle)
    early_gate_ok &&= ok
    early_gate_details << "#{label}=#{ok}"
  end
  File.write(gate_early_report, "{\"stale\":true}\n")
  File.write(gate_early_details, "{\"stale\":true}\n")
  File.write(gate_early_one_call, "{\"stale\":true}\n")
  _o, err, st = run_cmd(gate_early_env, RUBY_BIN, GATE, "--from-env", "--bogus")
  unknown_ok = !st.success? && !File.exist?(gate_early_report) &&
               !File.exist?(gate_early_details) && !File.exist?(gate_early_one_call) &&
               err.include?("unknown --from-env argument")
  early_gate_ok &&= unknown_ok
  early_gate_details << "unknown option=#{unknown_ok}"
  report("stale evidence cleared on rejected invocation before validation",
         early_gate_ok, early_gate_details.join(" "))

  # 8c. Both option parsers reject a dangling flag (missing value) and
  # clear stale outputs before the usage error; no nil crash in standalone.
  dangling_ok = true
  dangling_details = []
  %w[--samples --warmup --bulk-calls --python --deadline].each do |flag|
    File.write(gate_early_report, "{\"stale\":true}\n")
    File.write(gate_early_details, "{\"stale\":true}\n")
    File.write(gate_early_one_call, "{\"stale\":true}\n")
    _o, err, st = run_cmd(gate_early_env, RUBY_BIN, GATE, "--from-env", flag)
    ok = !st.success? && !File.exist?(gate_early_report) &&
         !File.exist?(gate_early_details) && !File.exist?(gate_early_one_call) &&
         err.include?("#{flag} requires a value")
    dangling_ok &&= ok
    dangling_details << "from-env #{flag}=#{ok}"
  end
  File.write(gate_report, "{\"stale\":true}\n")
  File.write(gate_stale_one_call, "{\"stale\":true}\n")
  _o, err, st = run_cmd({ "RUBY" => RUBY_BIN }, RUBY_BIN, GATE,
                        "--out", gate_dir, "--samples")
  dangling_ok &&= !st.success? && err.include?("--samples requires a value") &&
                  !err.include?("TypeError") &&
                  !File.exist?(gate_report) && !File.exist?(gate_stale_one_call)
  dangling_details << "standalone --samples=#{dangling_ok}"
  File.write(gate_report, "{\"stale\":true}\n")
  File.write(gate_stale_one_call, "{\"stale\":true}\n")
  _o, err, st = run_cmd({ "RUBY" => RUBY_BIN }, RUBY_BIN, GATE,
                        File.join(dir, "missing.tar.gz"), "--out", gate_dir, "--out")
  dangling_ok &&= !st.success? && err.include?("--out requires a value") &&
                  !err.include?("TypeError") &&
                  !File.exist?(gate_report) && !File.exist?(gate_stale_one_call)
  dangling_details << "standalone dangling --out=#{dangling_ok}"
  report("dangling options rejected without stale outputs or nil crash",
         dangling_ok, dangling_details.join(" "))

  # 9. Self-tests: unit conversion, summary missing readings and report
  # validator mutations.
  _o, err, st = run_cmd({}, PYTHON, MEASURE, "--self-test")
  _o_no_cc, err_no_cc, st_no_cc = run_cmd(
    { "MEASURE_CC" => File.join(dir, "absent-cc") }, PYTHON, MEASURE, "--self-test"
  )
  host_linux = RbConfig::CONFIG["host_os"].to_s.include?("linux")
  expected_normal = if host_linux
                      "RSS helper reports positive child ru_maxrss"
                    else
                      "skip RSS helper checks (Linux-only helper"
                    end
  expected_no_cc = if host_linux
                     "skip RSS helper checks (C compiler unavailable)"
                   else
                     "skip RSS helper checks (Linux-only helper"
                   end
  self_test_ok = st.success? && st_no_cc.success? &&
                 _o.include?(expected_normal) && _o_no_cc.include?(expected_no_cc)
  self_test_detail = if self_test_ok
                       "platform=#{RbConfig::CONFIG['host_os']}"
                     elsif !st.success?
                       err.lines.last.to_s.strip
                     elsif !st_no_cc.success?
                       err_no_cc.lines.last.to_s.strip
                     else
                       "missing expected platform/compiler skip or helper output"
                     end
  report("measure.py self-test (RSS units, summaries, semantic validators)",
         self_test_ok, self_test_detail)
  _o, err, st = run_cmd({}, RUBY_BIN, GATE, "--self-test")
  report("measure_gate.rb self-test (missing readings/identity rejected)",
         st.success?, err.lines.last.to_s.strip)

  # 10. Legacy slice profile remains available separately (never mixed
  # with product candidate evidence).
  slice_tar = fabricate_tarball(File.join(dir, "slice-pkg"), good_bin, slice: true)
  slice_report = File.join(dir, "slice-report.json")
  out, err, st = run_cmd({}, PYTHON, MEASURE,
                         "--profile", "slice", "--binary", good_bin,
                         "--session", product_session_path, "--tarball", slice_tar,
                         "--out", slice_report, "--samples", "1", "--bulk-calls", "2")
  sdoc = File.file?(slice_report) ? (JSON.parse(File.read(slice_report)) rescue nil) : nil
  report("legacy slice profile remains functional and separately labeled",
         st.success? && sdoc.is_a?(Hash) &&
         sdoc["workloads"].key?("startup (stdin EOF)") &&
         !sdoc.key?("schema") && !sdoc["workloads"].key?("cold-start-eof"),
         st.success? ? nil : (err.lines.last || out.lines.last).to_s.strip)
end

if FAILED.empty?
  puts "measurement_test: PASS"
  exit 0
else
  puts "measurement_test: FAIL (#{FAILED.size} failure(s))"
  exit 1
end
