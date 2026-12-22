#!/usr/bin/env ruby
# frozen_string_literal: true

# Semantic JSON-RPC oracle for the clean-runtime smoke (issue #7).
# Replaces grep-based wire assertions: responses are checked as parsed
# JSON-RPC messages, so key order and whitespace — semantically
# equivalent renderings — cannot cause false negatives. Per ADR 0004 the
# oracle is protocol meaning, never the byte representation.
#
#   verify_session.rb [--profile slice|product] REQUESTS_JSONL RESPONSES_TXT
#   verify_session.rb --self-test
#
# Profiles (issue #61): --slice (default) pins the M0-E slice contract;
# --product pins the M2-G reference server contract
# (examples/stdio_server.rb: three tools, structured status result,
# serverInfo.version == RubyMCP::VERSION).
#
# Checked semantics:
#   - every stdout line parses to a JSON object (no non-protocol output
#     may mix into the MCP stream)
#   - every response carries jsonrpc == "2.0"
#   - response count == number of request frames carrying an id, and the
#     response at each position echoes that request's id (a notification
#     produces no response)
#   - every response carries exactly one of result / error
#   - initialize result: protocolVersion, serverInfo{name,version},
#     capabilities
#   - tools/list: exactly one echo tool with description and an
#     object-typed inputSchema
#   - tools/call echo: content [{type:text, text:"echo:<arg>"}] and
#     isError false, with <arg> derived from the request frame
#
# --self-test feeds the verifier a REAL transcript (the CRuby slice
# serving the bundled session) plus deliberately corrupted variants;
# every negative case must be rejected. Exit 0 = all expectations met.
#
# Harness-side tool: runs under the ambient CRuby, never under Spinel
# and never inside the clean-env child. Kept compatible with the
# oldest supported harness Ruby (plain stdlib, no post-2.6 syntax).

require "json"
require "open3"
require "rbconfig"

ROOT = File.expand_path("..", __dir__)

# Pinned protocol expectations — the same constants the old grep
# assertions pinned; now compared semantically on parsed JSON instead of
# matched against byte renderings. The profile picks the server
# identity and tool surface the transcript must satisfy.
PROTOCOL_VERSION = "2025-11-25"

require_relative "../lib/ruby_mcp/version"

SLICE_PROFILE = {
  "server_name" => "ruby-mcp-m0e-slice",
  "server_version" => nil, # any String — the slice pins its own constant
  "instructions" => nil,
  "tool_names" => %w[echo],
  "word_count" => false,
  "status" => false,
  # The slice always emits isError:false explicitly; an omitted isError
  # must FAIL the slice oracle (preserved M0 contract).
  "strict_is_error" => true,
  # M0 slice allowed an in-band isError result for an unknown tool;
  # the M2 product contract requires the -32602 error frame.
  "unknown_tool_requires_error_frame" => false
}.freeze

PRODUCT_PROFILE = {
  "server_name" => "ruby-mcp-example",
  "server_version" => RubyMCP::VERSION,
  "instructions" => "Provisional ruby-mcp example server",
  "tool_names" => %w[echo status word_count],
  "word_count" => true,
  "status" => true,
  # The product result omits isError when false (M1 emits only set
  # fields); both omitted and explicit false are the same semantic.
  "strict_is_error" => false,
  # M2 contract pc-call-unknown: an unknown tool is a -32602 protocol
  # error frame, never a result with isError:true (M0 slice allowance
  # removed from the product oracle, issue #62).
  "unknown_tool_requires_error_frame" => true
}.freeze

def select_profile(argv)
  if argv.first == "--profile"
    name = argv[1]
    unless %w[slice product].include?(name)
      warn "verify_session: unknown profile #{name.inspect} (slice|product)"
      exit 2
    end
    argv.shift(2)
  end
  name ||= "slice"
  name == "product" ? PRODUCT_PROFILE : SLICE_PROFILE
end

# verify(requests, response_lines) -> Array of [label, ok] check rows.
# `requests` are the parsed request frames actually fed to the server;
# `response_lines` are the raw stdout lines it produced.
def verify(requests, response_lines)
  checks = []
  check = ->(label, ok) { checks << [label, ok] }

  responses = []
  response_lines.each_with_index do |line, i|
    begin
      msg = JSON.parse(line)
    rescue JSON::ParserError
      check.call("stdout line #{i + 1} parses as JSON (no non-protocol output)", false)
      next
    end
    unless msg.is_a?(Hash)
      check.call("stdout line #{i + 1} is a JSON-RPC object (got scalar)", false)
      next
    end
    responses << msg
  end

  expected = requests.select do |r|
    r.is_a?(Hash) && r.key?("id") && r["method"].is_a?(String)
  end

  check.call(
    "response count #{responses.size} == #{expected.size} (one reply per " \
    "id-carrying request; the notification produced none)",
    responses.size == expected.size
  )

  expected.each_with_index do |req, i|
    res = responses[i]
    if res.nil?
      check.call("request #{req['method']} (id #{req['id'].inspect}) got a response", false)
      next
    end
    check.call(
      "response #{i + 1} id #{res['id'].inspect} echoes request id #{req['id'].inspect} (order preserved)",
      res["id"] == req["id"]
    )
    check.call("response #{i + 1} jsonrpc == \"2.0\"", res["jsonrpc"] == "2.0")
    check.call(
      "response #{i + 1} carries result XOR error",
      res.key?("result") != res.key?("error")
    )
    check_body(req, res, i + 1, check)
  end

  if responses.size > expected.size
    check.call("no replies beyond the #{expected.size} expected (e.g. to a notification)", false)
  end

  checks
end

# Per-method semantic assertions on the response body. Every method the
# oracle contracts on must produce a result OBJECT — a scalar/absent
# result or an error frame is a recorded FAIL, never a silent skip. The
# single sanctioned error shape is tools/call against an unknown tool:
# the error must be an object carrying code == -32602 (M2 pc-call-unknown);
# the product profile rejects a result frame for an unknown tool (the
# historical M0 slice allowance is not carried into the product oracle).
#
# The contract is closed-world: a request method outside
# CONTRACTED_METHODS cannot be shape-checked. The only accepted frame
# there is an error object with code == -32601 Method not found (the
# JSON-RPC code for unknown methods) and no result. Any other error
# code, an error:null, or a result-carrying frame is a recorded FAIL —
# the oracle must be extended to contract on the method, never a silent
# pass.
CONTRACTED_METHODS = %w[initialize tools/list tools/call].freeze

def check_body(req, res, pos, check)
  result = res["result"]
  method = req["method"]
  err = res["error"]

  unless CONTRACTED_METHODS.include?(method)
    check.call(
      "response #{pos} uncontracted method #{method.inspect} answered -32601 Method not found",
      err.is_a?(Hash) && err["code"] == -32_601 && !res.key?("result")
    )
    return
  end

  unless result.is_a?(Hash)
    case method
    when "tools/call"
      params = req["params"]
      name = params.is_a?(Hash) ? params["name"] : nil
      if $profile["tool_names"].include?(name)
        # Every tool the profile declares as known (echo/word_count/
        # status on the product, echo on the slice) must produce a
        # result OBJECT — an error frame for a known tool is a FAIL, not
        # the sanctioned unknown-tool shape (INV-15).
        check.call("response #{pos} tools/call #{name} produced a result object", false)
      else
        check.call(
          "response #{pos} tools/call unknown tool produced -32602",
          err.is_a?(Hash) && err["code"] == -32_602 && !res.key?("result")
        )
      end
    when "initialize", "tools/list"
      check.call("response #{pos} #{method} produced a result object", false)
    end
    return
  end

  case method
  when "initialize"
    check.call(
      "response #{pos} initialize result protocolVersion == \"#{PROTOCOL_VERSION}\"",
      result["protocolVersion"] == PROTOCOL_VERSION
    )
    info = result["serverInfo"]
    version_label = $profile["server_version"] || "String"
    check.call(
      "response #{pos} serverInfo {name:\"#{$profile['server_name']}\", version:#{version_label}}",
      info.is_a?(Hash) && info["name"] == $profile["server_name"] &&
        ($profile["server_version"] ? info["version"] == $profile["server_version"] : info["version"].is_a?(String))
    )
    caps = result["capabilities"]
    check.call(
      "response #{pos} capabilities advertises tools",
      caps.is_a?(Hash) && caps.key?("tools")
    )
    if $profile["instructions"]
      check.call(
        "response #{pos} instructions == \"#{$profile['instructions']}\"",
        result["instructions"] == $profile["instructions"]
      )
    end
  when "tools/list"
    tools = result["tools"]
    names = tools.is_a?(Array) ? tools.map { |t| t.is_a?(Hash) ? t["name"] : nil } : nil
    check.call(
      "response #{pos} tools/list returns #{$profile['tool_names'].size} tool(s) #{$profile['tool_names'].inspect}",
      names == $profile["tool_names"]
    )
    tool = tools.is_a?(Array) ? tools[0] : nil
    check.call(
      "response #{pos} echo tool has a description",
      tool.is_a?(Hash) && tool["description"].is_a?(String)
    )
    schema = tool.is_a?(Hash) ? tool["inputSchema"] : nil
    check.call(
      "response #{pos} echo inputSchema is object-typed",
      schema.is_a?(Hash) && schema["type"] == "object"
    )
    if $profile["status"]
      status = tools[1]
      check.call(
        "response #{pos} status tool advertises an outputSchema",
        status.is_a?(Hash) && status["outputSchema"].is_a?(Hash)
      )
    end
  when "tools/call"
    params = req["params"]
    name = params.is_a?(Hash) ? params["name"] : nil
    if name == "echo"
      args = params.is_a?(Hash) ? params["arguments"] : nil
      text = args.is_a?(Hash) ? args["text"] : nil
      if $profile["strict_is_error"]
        check.call("response #{pos} tools/call isError == false", result["isError"] == false)
      else
        # A present isError:true is the only failure shape for the
        # product profile; omitted (nil) is the emitted-when-false
        # omission the M1 boundary produces.
        check.call("response #{pos} tools/call isError not set to true",
                   result["isError"].nil? || result["isError"] == false)
      end
      check.call(
        "response #{pos} tools/call content == [text \"echo:#{text}\"]",
        result["content"] == [{ "type" => "text", "text" => "echo:#{text}" }]
      )
    elsif name == "word_count" && $profile["word_count"]
      args = params.is_a?(Hash) ? params["arguments"] : nil
      text = args.is_a?(Hash) ? args["text"] : nil
      expected = "words:#{text.is_a?(String) ? text.split.size : text.inspect}"
      check.call("response #{pos} tools/call isError not set to true",
                 result["isError"].nil? || result["isError"] == false)
      check.call(
        "response #{pos} tools/call content == [text \"#{expected}\"]",
        result["content"] == [{ "type" => "text", "text" => expected }]
      )
    elsif name == "status" && $profile["status"]
      check.call("response #{pos} tools/call isError not set to true",
                 result["isError"].nil? || result["isError"] == false)
      check.call(
        "response #{pos} tools/call content == [text \"status:ok\"]",
        result["content"] == [{ "type" => "text", "text" => "status:ok" }]
      )
      check.call(
        "response #{pos} tools/call structuredContent == {\"status\"=>\"ok\", \"server\"=>\"#{$profile['server_name']}\"}",
        result["structuredContent"] == { "status" => "ok", "server" => $profile["server_name"] }
      )
    else
      if $profile["tool_names"].include?(name)
        # A known profile tool fell through every contracted branch:
        # never bless it via the unknown-tool shape (INV-15).
        check.call(
          "response #{pos} tools/call known tool #{name} is contracted by the profile",
          false
        )
      elsif $profile["unknown_tool_requires_error_frame"]
        check.call(
          "response #{pos} tools/call unknown tool produced -32602 error frame (M2 pc-call-unknown), not a result",
          false
        )
      else
        check.call(
          "response #{pos} tools/call unknown tool produced an error or isError",
          result["isError"] == true
        )
      end
    end
  end
end

def report(checks)
  failures = 0
  checks.each do |label, ok|
    failures += 1 unless ok
    puts format("  %s %s", ok ? "ok  " : "FAIL", label)
  end
  failures
end

# Feeds the verifier a real server transcript plus corrupted variants.
# Every negative case must be rejected — an oracle that passes broken
# output is worse than no oracle.
def self_test(profile)
  $profile = profile
  session = File.join(ROOT, "experiments/vertical-slice/clean_session.jsonl")
  server = File.join(ROOT, "experiments/vertical-slice/mcp_slice_server.rb")
  requests = File.readlines(session, chomp: true).map { |l| JSON.parse(l) }

  out, _err, status = Open3.capture3(
    RbConfig.ruby, server,
    stdin_data: File.binread(session), chdir: ROOT
  )
  unless status.success?
    puts "self-test: harness error - slice server exited #{status.exitstatus} under #{RbConfig.ruby}"
    return 1
  end
  good = out.lines.map(&:chomp)

  # Mutate the parsed real responses, then re-serialize — the corruption
  # is semantic, not textual.
  mutate = lambda do |&blk|
    msgs = good.map { |l| JSON.parse(l) }
    blk.call(msgs)
    msgs.map { |m| JSON.generate(m) }
  end

  cases = [
    ["positive: real server transcript accepted", good, true],
    ["negative: non-JSON line mixed into stdout", good + ["server ready on 3000"], false],
    ["negative: reply to the notification appended",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 99, "result" => {} })], false],
    ["negative: tools/call reply dropped", good[0...-1], false],
    ["negative: replies 2 and 3 swapped",
     mutate.call { |m| m[1], m[2] = m[2], m[1] }, false],
    ["negative: initialize response id corrupted",
     mutate.call { |m| m[0]["id"] = 99 }, false],
    ["negative: wrong jsonrpc version",
     mutate.call { |m| m[0]["jsonrpc"] = "1.0" }, false],
    ["negative: result AND error present",
     mutate.call { |m| m[2]["error"] = { "code" => -32_000, "message" => "x" } }, false],
    ["negative: wrong protocolVersion",
     mutate.call { |m| m[0]["result"]["protocolVersion"] = "1999-01-01" }, false],
    ["negative: wrong serverInfo.name",
     mutate.call { |m| m[0]["result"]["serverInfo"]["name"] = "other-server" }, false],
    ["negative: echo tool renamed",
     mutate.call { |m| m[1]["result"]["tools"][0]["name"] = "shout" }, false],
    ["negative: tools/call isError true",
     mutate.call { |m| m[2]["result"]["isError"] = true }, false],
    ["negative: tools/call echo text wrong",
     mutate.call { |m| m[2]["result"]["content"][0]["text"] = "echo:nope" }, false],
    ["negative: tools/call isError omitted (slice contract: explicit false)",
     mutate.call { |m| m[2]["result"].delete("isError") }, false],
    ["negative: known tool echo answered -32602 error frame",
     mutate.call { |m| m[2].delete("result"); m[2]["error"] = { "code" => -32_602, "message" => "Invalid params: unknown tool: echo" } }, false],
    ["negative: scalar frame on stdout", good + ["42"], false],
    ["negative: initialize result is a scalar (non-object result must not skip body checks)",
     mutate.call { |m| m[0]["result"] = "not-an-object" }, false],
    ["negative: initialize answered with an error frame",
     mutate.call { |m| m[0].delete("result"); m[0]["error"] = { "code" => -32_601, "message" => "x" } }, false],
    ["negative: uncontracted method answered with a result (oracle must be extended)",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4, "result" => {} })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "resources/list" }]],
    ["positive: uncontracted method answered with an error frame (the -32601 shape)",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4,
                             "error" => { "code" => -32_601, "message" => "Method not found" } })], true,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "resources/list" }]],
    ["negative: uncontracted method answered with a different error code",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4,
                             "error" => { "code" => -32_000, "message" => "x" } })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "resources/list" }]],
    ["negative: uncontracted method answered with error:null",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4, "error" => nil })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "resources/list" }]],
    ["positive: tools/call unknown tool answered -32602 (the sanctioned error shape)",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4,
                             "error" => { "code" => -32_602,
                                          "message" => "Invalid params: unknown tool: shout" } })], true,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
                   "params" => { "name" => "shout" } }]],
    ["negative: tools/call unknown tool answered with a different error code",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4,
                             "error" => { "code" => -32_601, "message" => "x" } })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
                   "params" => { "name" => "shout" } }]],
    ["negative: tools/call unknown tool answered with error:null",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 4, "error" => nil })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 4, "method" => "tools/call",
                   "params" => { "name" => "shout" } }]]
  ]

  failures = 0
  cases.each do |name, lines, should_pass, reqs|
    got = verify(reqs || requests, lines)
    passed = got.all? { |_l, ok| ok }
    ok = passed == should_pass
    failures += 1 unless ok
    puts format("  %s %s (verifier: %s, expected %s)",
                ok ? "ok  " : "FAIL", name,
                passed ? "PASS" : "FAIL",
                should_pass ? "PASS" : "FAIL")
  end
  puts failures.zero? ? "verify_session self-test: PASS (#{cases.size} cases)" :
                        "verify_session self-test: FAIL (#{failures} case(s))"
  failures.zero? ? 0 : 1
end

# Product-profile self-test: a real transcript from the reference
# server under CRuby plus semantic negative mutations of the product
# contract (issue #61).
def product_self_test
  $profile = PRODUCT_PROFILE
  session = File.join(ROOT, "examples/stdio_server/session.jsonl")
  server = File.join(ROOT, "examples/stdio_server.rb")
  requests = File.readlines(session, chomp: true).map { |l| JSON.parse(l) }

  out, _err, status = Open3.capture3(
    RbConfig.ruby, server,
    stdin_data: File.binread(session), chdir: ROOT
  )
  unless status.success?
    puts "self-test: harness error - product server exited #{status.exitstatus} under #{RbConfig.ruby}"
    return 1
  end
  good = out.lines.map(&:chomp)

  mutate = lambda do |&blk|
    msgs = good.map { |l| JSON.parse(l) }
    blk.call(msgs)
    msgs.map { |m| JSON.generate(m) }
  end

  cases = [
    ["positive: real product transcript accepted", good, true],
    ["negative: non-JSON line mixed into stdout", good + ["server ready"], false],
    ["negative: reply to the notification appended",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 99, "result" => {} })], false],
    ["negative: initialize response id corrupted",
     mutate.call { |m| m[0]["id"] = 99 }, false],
    ["negative: result AND error present",
     mutate.call { |m| m[1]["error"] = { "code" => -32_601, "message" => "x" } }, false],
    ["negative: tools/list answered -32601 error frame",
     mutate.call { |m| m[1].delete("result"); m[1]["error"] = { "code" => -32_601, "message" => "Method not found" } }, false],
    ["positive: unknown tool answered -32602 (M2 pc-call-unknown)",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 6,
                             "error" => { "code" => -32_602, "message" => "Invalid params: unknown tool: shout" } })], true,
     requests + [{ "jsonrpc" => "2.0", "id" => 6, "method" => "tools/call",
                   "params" => { "name" => "shout" } }]],
    ["negative: unknown tool answered with result isError true (slice allowance rejected)",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 6,
                             "result" => { "content" => [{ "type" => "text", "text" => "unknown" }], "isError" => true } })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 6, "method" => "tools/call",
                   "params" => { "name" => "shout" } }]],
    ["negative: unknown tool answered with wrong error code",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 6,
                             "error" => { "code" => -32_601, "message" => "x" } })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 6, "method" => "tools/call",
                   "params" => { "name" => "shout" } }]],
    ["positive: uncontracted method answered -32601 Method not found",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 6,
                             "error" => { "code" => -32_601, "message" => "Method not found" } })], true,
     requests + [{ "jsonrpc" => "2.0", "id" => 6, "method" => "resources/list" }]],
    ["negative: uncontracted method answered with a result frame",
     good + [JSON.generate({ "jsonrpc" => "2.0", "id" => 6, "result" => {} })], false,
     requests + [{ "jsonrpc" => "2.0", "id" => 6, "method" => "resources/list" }]],
    ["negative: serverInfo.name renamed", mutate.call { |m| m[0]["result"]["serverInfo"]["name"] = "other" }, false],
    ["negative: serverInfo.version not RubyMCP::VERSION", mutate.call { |m| m[0]["result"]["serverInfo"]["version"] = "9.9.9" }, false],
    ["negative: instructions changed", mutate.call { |m| m[0]["result"]["instructions"] = "other" }, false],
    ["negative: tools/list reordered", mutate.call { |m| m[1]["result"]["tools"][0], m[1]["result"]["tools"][1] = m[1]["result"]["tools"][1], m[1]["result"]["tools"][0] }, false],
    ["negative: word_count text wrong", mutate.call { |m| m[3]["result"]["content"][0]["text"] = "words:99" }, false],
    ["negative: known tool word_count answered -32602 error frame",
     mutate.call { |m| m[3].delete("result"); m[3]["error"] = { "code" => -32_602, "message" => "Invalid params: unknown tool: word_count" } }, false],
    ["negative: known tool status answered -32602 error frame",
     mutate.call { |m| m[4].delete("result"); m[4]["error"] = { "code" => -32_602, "message" => "Invalid params: unknown tool: status" } }, false],
    ["negative: known tool word_count answered a result-less non-object (scalar)",
     mutate.call { |m| m[3]["result"] = "not-an-object" }, false],
    ["negative: status structuredContent wrong", mutate.call { |m| m[4]["result"]["structuredContent"]["status"] = "bad" }, false],
    ["negative: scalar frame on stdout", good + ["ready"], false]
  ]

  failures = 0
  cases.each do |name, lines, should_pass, reqs|
    got = verify(reqs || requests, lines)
    passed = got.all? { |_l, ok| ok }
    ok = passed == should_pass
    failures += 1 unless ok
    puts format("  %s %s (verifier: %s, expected %s)",
                ok ? "ok  " : "FAIL", name,
                passed ? "PASS" : "FAIL",
                should_pass ? "PASS" : "FAIL")
  end
  puts failures.zero? ? "verify_session product self-test: PASS (#{cases.size} cases)" :
                        "verify_session product self-test: FAIL (#{failures} case(s))"
  failures.zero? ? 0 : 1
end

def main
  if ARGV == ["--self-test"]
    return self_test(SLICE_PROFILE)
  elsif ARGV == %w[--profile product --self-test]
    return product_self_test
  end
  argv = ARGV.dup
  $profile = select_profile(argv)

  req_path, res_path = argv
  unless req_path && res_path && File.file?(req_path) && File.file?(res_path)
    warn "usage: verify_session.rb REQUESTS_JSONL RESPONSES_TXT | --self-test"
    return 2
  end

  begin
    requests = File.readlines(req_path, chomp: true).map { |l| JSON.parse(l) }
  rescue JSON::ParserError => e
    warn "verify_session: request file #{req_path} is not JSONL: #{e.message}"
    return 2
  end

  failures = report(verify(requests, File.readlines(res_path, chomp: true)))
  puts failures.zero? ? "verify_session: PASS" : "verify_session: FAIL (#{failures} check(s))"
  failures.zero? ? 0 : 1
end

exit(main)
