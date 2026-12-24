# frozen_string_literal: true

# Shared clean-runtime execution helpers (M3-E, issue #64). Harness-side
# CRuby only: the target process is spawned with an exact env hash and
# unsetenv_others: true, so the child sees only PATH (an empty dir), HOME
# and TMPDIR (throwaway dirs) — no RUBYLIB/RUBYOPT/LOAD_PATH, no Ruby,
# Spinel or build tooling on PATH, and no developer environment.
#
# Every spawned target is deadline-bounded with process-group kill and a
# post-wait sweep (same boundary rule as tools/bounded_run.rb: a child
# that exited naturally at the deadline keeps its real status).

require "fileutils"
require "json"
require "open3"
require "timeout"

module CleanRuntime
  Result = Struct.new(:status, :timed_out, :stdout, :stderr, :pid, keyword_init: true)

  RECOVERY_SESSION = [
    '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"clean-runtime","version":"0.0.0"}}}',
    '{"jsonrpc":"2.0","method":"notifications/initialized"}',
    '{"jsonrpc":"2.0","id":2,"method":"tools/list"}',
    '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"missing_tool","arguments":{}}}',
    '{bad json',
    '{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"echo","arguments":{"text":"after-error"}}}',
    '{"jsonrpc":"2.0","id":5,"method":"resources/list"}',
    '{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"status","arguments":{}}}'
  ].join("\n") + "\n"

  module_function

  def sha256_file(path)
    require "digest"
    Digest::SHA256.file(path).hexdigest
  end

  # Exact clean env for the target process: three variables only.
  def clean_env(empty_path:, home:, tmpdir:)
    { "PATH" => empty_path, "HOME" => home, "TMPDIR" => tmpdir }
  end

  # Copy ONLY the binary into a fresh isolated directory (no lib/, no
  # examples/, no source tree, no sibling files) and return its path.
  def isolate_binary(binary, dest_dir)
    FileUtils.rm_rf(dest_dir)
    FileUtils.mkdir_p(dest_dir)
    dest = File.join(dest_dir, "mcp-example-server")
    FileUtils.cp(binary, dest)
    FileUtils.chmod(0o755, dest)
    dest
  end

  # Spawn a target with an exact env (no inherited variables), bounded by
  # deadline. stdout/stderr are captured to files; requests are fed on
  # stdin from a file so a hanging process cannot block the harness.
  def run_bounded(env, argv, chdir:, deadline:, stdin_path: nil, stdout_path:, stderr_path:, inherit_env: false)
    FileUtils.mkdir_p(File.dirname(stdout_path))
    pid = nil
    timed_out = false
    begin
      out_io = File.open(stdout_path, "wb")
      err_io = File.open(stderr_path, "wb")
      in_io = stdin_path ? File.open(stdin_path, "rb") : File.open(File::NULL, "rb")
      spawn_opts = {
        in: in_io, out: out_io, err: err_io,
        chdir: chdir, pgroup: true
      }
      spawn_opts[:unsetenv_others] = true unless inherit_env
      pid = Process.spawn(env, *argv, **spawn_opts)
      in_io.close
      watcher = Thread.new do
        sleep deadline
        timed_out = true
        begin
          Process.kill("KILL", -pid)
        rescue Errno::ESRCH, Errno::EPERM
        end
      end
      _, status = Process.wait2(pid)
      watcher.kill
      watcher.join
      begin
        Process.kill("KILL", -pid)
      rescue Errno::ESRCH, Errno::EPERM
      end
      Result.new(status: status, timed_out: timed_out,
                 stdout: File.binread(stdout_path), stderr: File.binread(stderr_path),
                 pid: pid)
    ensure
      out_io&.close unless out_io&.closed?
      err_io&.close unless err_io&.closed?
      if pid
        begin
          Process.kill("KILL", -pid)
        rescue Errno::ESRCH, Errno::EPERM
        end
      end
    end
  end

  def timed_out?(result)
    result.timed_out && result.status&.signaled?
  end

  # Count runtime archive object members only. `ar t` includes archive
  # index entries on some platforms (Darwin's `__.SYMDEF SORTED`), which
  # are metadata, not linked runtime objects.
  def runtime_object_count(inventory)
    members = inventory.is_a?(Hash) ? inventory.dig("runtime_archive", "members") : nil
    return nil unless members.is_a?(Array)
    members.count { |m| m.is_a?(String) && m.end_with?(".o") }
  end

  # Parse stdout lines as pure MCP JSON-RPC frames: every line must be a
  # JSON object with jsonrpc "2.0" and exactly one of result / error.
  def parse_mcp_stdout(text)
    errors = []
    frames = []
    text.each_line.with_index(1) do |line, i|
      stripped = line.chomp
      begin
        msg = JSON.parse(stripped)
      rescue JSON::ParserError
        errors << "stdout line #{i} is not JSON (non-protocol output)"
        next
      end
      unless msg.is_a?(Hash)
        errors << "stdout line #{i} is not a JSON object"
        next
      end
      unless msg["jsonrpc"] == "2.0"
        errors << "stdout line #{i} jsonrpc != 2.0"
      end
      if msg.key?("result") == msg.key?("error")
        errors << "stdout line #{i} must carry result XOR error"
      end
      frames << msg
    end
    [frames, errors]
  end

  # Authored recovery-session expectations: exact response order, IDs,
  # error codes and post-error valid results. Returns [ok, errors].
  def verify_recovery_session(text)
    frames, errors = parse_mcp_stdout(text)
    expected = [
      ["initialize result", ->(m) { m["id"] == 1 && m["result"].is_a?(Hash) &&
        m["result"]["protocolVersion"] == "2025-11-25" &&
        m["result"].dig("serverInfo", "name") == "ruby-mcp-example" }],
      ["tools/list result", ->(m) { m["id"] == 2 && m["result"].is_a?(Hash) &&
        m["result"]["tools"].is_a?(Array) &&
        m["result"]["tools"].map { |t| t["name"] } == %w[echo status word_count] }],
      ["unknown tool -32602", ->(m) { m["id"] == 3 && m["error"].is_a?(Hash) && m["error"]["code"] == -32_602 && !m.key?("result") }],
      ["malformed frame -32700", ->(m) { m["error"].is_a?(Hash) && m["error"]["code"] == -32_700 && !m.key?("result") }],
      ["echo after errors", ->(m) { m["id"] == 4 && m["result"].is_a?(Hash) &&
        m["result"]["content"] == [{ "type" => "text", "text" => "echo:after-error" }] }],
      ["unknown method -32601", ->(m) { m["id"] == 5 && m["error"].is_a?(Hash) && m["error"]["code"] == -32_601 && !m.key?("result") }],
      ["status after errors", ->(m) { m["id"] == 6 && m["result"].is_a?(Hash) &&
        m["result"]["structuredContent"] == { "status" => "ok", "server" => "ruby-mcp-example" } }]
    ]
    if frames.size != expected.size
      errors << "expected #{expected.size} response frames, got #{frames.size}"
    end
    expected.each_with_index do |(label, pred), i|
      frame = frames[i]
      if frame.nil?
        errors << "missing response #{i + 1} (#{label})"
      elsif !pred.call(frame)
        errors << "response #{i + 1} failed #{label}: #{JSON.generate(frame)}"
      end
    end
    [errors.empty?, errors]
  end

  # Run the authored recovery session directly against the binary under
  # the exact clean env from an outside-checkout cwd. Returns a hash
  # recording the env contract, exit status, pure-stdout/recovery verdict.
  def run_recovery_check(binary:, work_dir:, deadline:, home:, tmpdir:, empty_path:, run_dir:)
    req_path = File.join(work_dir, "recovery-session.jsonl")
    File.write(req_path, RECOVERY_SESSION)
    stdout_path = File.join(work_dir, "recovery.stdout")
    stderr_path = File.join(work_dir, "recovery.stderr")
    env = clean_env(empty_path: empty_path, home: home, tmpdir: tmpdir)
    result = run_bounded(env, [binary], chdir: run_dir, deadline: deadline,
                         stdin_path: req_path, stdout_path: stdout_path, stderr_path: stderr_path)
    errors = []
    if timed_out?(result)
      errors << "target timed out after #{deadline}s"
    elsif result.status&.signaled?
      errors << "target killed by signal #{result.status.termsig}"
    elsif !result.status&.success?
      errors << "target exited #{result.status&.exitstatus.inspect}"
    end
    errors << "target wrote to stderr: #{result.stderr[0, 200].inspect}" unless result.stderr.empty?
    ok, out_errors = verify_recovery_session(result.stdout)
    errors.concat(out_errors)
    {
      "binary_sha256" => sha256_file(binary),
      "env_keys" => env.keys.sort,
      "env" => { "PATH" => "<empty dir>", "HOME" => "<throwaway>", "TMPDIR" => "<throwaway>" },
      "cwd_outside_checkout" => true,
      "stdout_lines" => result.stdout.lines.size,
      "stderr_bytes" => result.stderr.bytesize,
      "exit_status" => result.status&.exitstatus,
      "timed_out" => timed_out?(result),
      "pure_stdout" => out_errors.none? { |e| e.include?("stdout line") },
      "error_recovery" => ok,
      "errors" => errors,
      "status" => errors.empty? ? "PASS" : "FAIL"
    }
  end
end
