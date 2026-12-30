#!/usr/bin/env ruby
# frozen_string_literal: true

# Advisory Spinel upstream compatibility lane (issue #105).
#
# This harness is the tooling behind .github/workflows/spinel-compatibility.yml
# and the documented manual reproduction/ledger commands. It never modifies
# docs/pins/toolchain.json, the pinned native/release workflows, tags, releases
# or upstream repositories. Upstream source and generated artifacts are
# untrusted evidence, never a promoted release input.
#
# Subcommands:
#   discover       Resolve ruby-mcp source and upstream Spinel SHA once.
#   decide         Decide VERIFY vs SKIPPED from current exact-tuple ledger evidence.
#   record         Sanitize logs, classify failures and write target observation.
#   summary        Join per-target observations and report last verified/staleness.
#   update-ledger  Explicit manual ledger update from PASS observations only.
#   status         Report last known verified revisions and staleness.
#   standalone     Compile and run the reference example without installed CRuby.
#
#   ruby tools/spinel_compat.rb --self-test

require "digest"
require "fileutils"
require "json"
require "net/http"
require "open3"
require "rbconfig"
require "time"
require "tmpdir"
require "uri"

require_relative "bounded_run"

module SpinelCompat
  ROOT = File.expand_path("..", __dir__)
  COMMIT_RE = /\A[0-9a-f]{40}\z/
  TAG_RE = /\A[A-Za-z0-9][A-Za-z0-9._+-]{0,79}\z/
  SAFE_REF_RE = /\A[A-Za-z0-9][A-Za-z0-9._\/-]{0,99}\z/
  SAFE_SHA_RE = /\A[0-9a-f]{40}\z/
  TRACKS = %w[master stable].freeze
  TARGETS = %w[linux-x86_64 darwin-arm64].freeze
  STABLE_CRON = "43 6 * * 1"
  MASTER_CRON = "17 4 * * *"
  UPSTREAM_REPO_URL = "https://github.com/matz/spinel.git"
  RELEASES_API_URL = "https://api.github.com/repos/matz/spinel/releases/latest"
  RUBY_MCP_REPO_URL = "https://github.com/ttbc-dev/ruby-mcp.git"
  DEFAULT_LEDGER = "docs/compatibility/last-known-verified.json"
  SCHEMA_DISCOVERY = "ruby-mcp-spinel-compat-discovery/1"
  SCHEMA_DECISION = "ruby-mcp-spinel-compat-decision/1"
  SCHEMA_OBSERVATION = "ruby-mcp-spinel-compat-observation/1"
  SCHEMA_SUMMARY = "ruby-mcp-spinel-compat-summary/1"
  SCHEMA_LEDGER = "ruby-mcp-spinel-compatibility-ledger/1"
  SCHEMA_TUPLE = "ruby-mcp-spinel-compat-tuple/1"

  FAILURE_CLASSES = %w[
    upstream_compiler_runtime_dependency
    ruby_mcp_or_tooling
    runner_network_capacity_timeout
    infrastructure_setup
  ].freeze

  CHECK_ORDER = %w[
    architecture fetch_upstream decide
    build_deps build_compile build_install spinel_version
    cruby_matrix cruby_product cruby_oracle
    native_product native_smoke quickstart wire standalone
  ].freeze

  ENV_OUTCOMES = {
    "architecture" => "SPINEL_COMPAT_OUTCOME_ARCHITECTURE",
    "fetch_upstream" => "SPINEL_COMPAT_OUTCOME_FETCH_UPSTREAM",
    "decide" => "SPINEL_COMPAT_OUTCOME_DECIDE",
    "build_deps" => "SPINEL_COMPAT_OUTCOME_BUILD_DEPS",
    "build_compile" => "SPINEL_COMPAT_OUTCOME_BUILD_COMPILE",
    "build_install" => "SPINEL_COMPAT_OUTCOME_BUILD_INSTALL",
    "spinel_version" => "SPINEL_COMPAT_OUTCOME_SPINEL_VERSION",
    "cruby_product" => "SPINEL_COMPAT_OUTCOME_CRUBY_PRODUCT",
    "cruby_oracle" => "SPINEL_COMPAT_OUTCOME_CRUBY_ORACLE",
    "native_product" => "SPINEL_COMPAT_OUTCOME_NATIVE_PRODUCT",
    "native_smoke" => "SPINEL_COMPAT_OUTCOME_NATIVE_SMOKE",
    "quickstart" => "SPINEL_COMPAT_OUTCOME_QUICKSTART",
    "wire" => "SPINEL_COMPAT_OUTCOME_WIRE",
    "standalone" => "SPINEL_COMPAT_OUTCOME_STANDALONE"
  }.freeze

  LOG_PREFIXES = {
    "architecture" => %w[architecture],
    "fetch_upstream" => %w[fetch-upstream],
    "decide" => %w[decide],
    "build_deps" => %w[build-deps],
    "build_compile" => %w[build-compile],
    "build_install" => %w[build-install],
    "spinel_version" => %w[spinel-version],
    "cruby_matrix" => %w[cruby-matrix],
    "cruby_product" => %w[cruby-product],
    "cruby_oracle" => %w[cruby-oracle],
    "native_product" => %w[native-product],
    "native_smoke" => %w[native-smoke],
    "quickstart" => %w[quickstart],
    "wire" => %w[wire],
    "standalone" => %w[standalone]
  }.freeze

  TOOLING_DIGEST_FILES = %w[
    Makefile
    docs/pins/toolchain.json
    tools/spinel_compat.rb
    tools/bounded_run.rb
    tools/native_test.rb
    tools/native_quickstart_check.rb
    tools/product_test.rb
    tools/verify_session.rb
  ].freeze

  NETWORK_PATTERN = /
    Could\ not\ resolve\ host |
    Network\ is\ unreachable |
    Connection\ timed\ out |
    Operation\ timed\ out |
    TLS\ handshake |
    SSL_connect |
    Empty\ reply\ from\ server |
    Read\ timed\ out |
    curl:\ \((?:6|7|28|35|52|56)\) |
    \bHTTP\ 5\d\d\b |
    \b5\d\d\ (?:Bad\ Gateway|Service\ Unavailable|Gateway\ Timeout)\b |
    rate\ limit |
    \b429\b
  /ix

  class UsageError < StandardError; end

  class Failure < StandardError
    attr_reader :classification, :stage

    def initialize(message, classification: "ruby_mcp_or_tooling", stage: nil)
      super(message)
      @classification = classification
      @stage = stage
    end
  end

  module_function

  def now_iso(time = Time.now.utc)
    time.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
  end

  def parse_time(value, label)
    Time.iso8601(value.to_s)
  rescue ArgumentError
    raise Failure, "#{label} is not an ISO8601 timestamp: #{value.inspect}"
  end

  def sha256_text(text)
    Digest::SHA256.hexdigest(text)
  end

  def sha256_file(path)
    Digest::SHA256.file(path).hexdigest
  end

  def canonical_value(value)
    case value
    when Hash
      value.keys.map(&:to_s).sort.each_with_object({}) do |key, out|
        original = value.key?(key) ? key : value.keys.find { |k| k.to_s == key }
        out[key] = canonical_value(value[original])
      end
    when Array
      value.map { |v| canonical_value(v) }
    else
      value
    end
  end

  def canonical_json(value)
    JSON.generate(canonical_value(value))
  end

  def write_json_atomic(path, doc)
    FileUtils.mkdir_p(File.dirname(path))
    tmp = "#{path}.tmp.#{Process.pid}"
    File.open(tmp, "w") { |io| io.write(JSON.pretty_generate(doc) + "\n") }
    File.rename(tmp, path)
  rescue SystemCallError, JSON::GeneratorError => e
    FileUtils.rm_f(tmp) if tmp
    raise Failure, "cannot write #{path}: #{e.message}"
  end

  def read_json(path, label)
    raise Failure, "#{label} #{path} absent" unless path && File.file?(path)
    doc = JSON.parse(File.read(path))
    raise Failure, "#{label} #{path} is not a JSON object" unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    raise Failure, "#{label} #{path} is not valid JSON: #{e.message.lines.first&.strip}"
  rescue SystemCallError => e
    raise Failure, "cannot read #{label} #{path}: #{e.message}"
  end

  def parse_json_text(text, label)
    doc = JSON.parse(text)
    raise Failure, "#{label} is not a JSON object" unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    raise Failure, "#{label} is not valid JSON: #{e.message.lines.first&.strip}"
  end

  def append_github_output(path, values)
    return if path.nil? || path.empty?
    lines = values.map do |key, value|
      str = value.to_s
      raise UsageError, "github output #{key} contains newline" if str.include?("\n") || str.include?("\r")
      "#{key}=#{str}"
    end
    FileUtils.mkdir_p(File.dirname(path))
    File.open(path, "a") { |io| io.write(lines.join("\n") + "\n") }
  end

  def sanitized_text(text, repo: ROOT)
    redactions = []
    home = ENV["HOME"].to_s
    redactions << [home, "$HOME"] unless home.empty?
    redactions << [repo.to_s, "<repo>"] unless repo.to_s.empty?
    redactions << [Dir.pwd, "<cwd>"] unless Dir.pwd.to_s.empty?
    out = text.to_s.dup
    redactions.sort_by { |from, _| -from.length }.each do |from, to|
      out = out.gsub(from, to) unless from.empty?
    end
    out = out.gsub(%r{/(?:Users|home)/[^/\s]+}, '$HOME')
    out = out.gsub(%r{/(?:private/)?var/folders/[^\s]+}, '<tmp>')
    out = out.gsub(%r{/private/tmp/[^\s]+}, '<tmp>')
    out = out.gsub(/\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,})\b/, "[REDACTED_TOKEN]")
    out = out.gsub(/Bearer\s+[A-Za-z0-9._~+\/-]+=*/i, "Bearer [REDACTED]")
    out = out.gsub(/authorization:\s*\S+/i, "authorization: [REDACTED]")
    out
  end

  def bounded_log(text, max_bytes: 16_384)
    original = text.to_s
    original_bytes = original.bytesize
    if original_bytes <= max_bytes
      return { "text" => original, "bytes_original" => original_bytes,
               "bytes_kept" => original_bytes, "truncated" => false }
    end
    half = max_bytes / 2
    head = original.byteslice(0, half).to_s
    tail = original.byteslice(original_bytes - half, half).to_s
    marker = "\n... [truncated #{original_bytes} bytes; kept #{max_bytes} bytes] ...\n"
    kept = (head + marker + tail).scrub
    {
      "text" => kept,
      "bytes_original" => original_bytes,
      "bytes_kept" => kept.bytesize,
      "truncated" => true
    }
  end

  def run_bounded(argv, chdir: ROOT, deadline: 120, env: {})
    Dir.mktmpdir("spinel-compat-run") do |tmp|
      out_path = File.join(tmp, "out.log")
      err_path = File.join(tmp, "err.log")
      begin
        result = BoundedRun.run(argv, log: out_path, err_log: err_path,
                                      deadline: deadline, chdir: chdir)
      rescue SystemCallError => e
        return { "status" => nil, "timed_out" => false, "stdout" => "",
                 "stderr" => e.message, "spawn_error" => true }
      end
      out = File.file?(out_path) ? File.read(out_path) : ""
      err = File.file?(err_path) ? File.read(err_path) : ""
      { "status" => result.status, "timed_out" => result.timed_out,
        "stdout" => out, "stderr" => err, "spawn_error" => false }
    end
  end

  def command_ok?(result)
    result["status"] && result["status"].success? && !result["spawn_error"]
  end

  def retry_bounded(attempts: 3, sleep_seconds: 1)
    last = nil
    attempts.times do |i|
      last = yield(i)
      return last if last[:ok]
      sleep sleep_seconds if i + 1 < attempts
    end
    last
  end

  def git_ls_remote(url, pattern, deadline: 60)
    result = retry_bounded(attempts: 3, sleep_seconds: 1) do
      r = run_bounded(["git", "ls-remote", url, pattern], deadline: deadline)
      {
        ok: command_ok?(r),
        timed_out: r["timed_out"],
        stdout: r["stdout"],
        stderr: r["stderr"],
        spawn_error: r["spawn_error"]
      }
    end
    unless result[:ok]
      detail = result[:timed_out] ? "timed out" : result[:stderr].to_s.strip.lines.first
      raise Failure.new("git ls-remote #{pattern} failed: #{detail}",
                        classification: "infrastructure_setup", stage: "upstream_discovery")
    end
    result[:stdout]
  end

  def parse_ls_remote(output)
    output.to_s.lines.filter_map do |line|
      sha, ref = line.strip.split(/\s+/, 2)
      next unless sha.match?(COMMIT_RE) && ref
      [ref, sha]
    end
  end

  def git_fetch_commit(url, ref_or_sha, deadline: 180)
    Dir.mktmpdir("spinel-compat-git") do |tmp|
      init = run_bounded(["git", "init", "-q"], chdir: tmp, deadline: 30)
      unless command_ok?(init)
        raise Failure.new("git init failed for source resolution",
                          classification: "infrastructure_setup", stage: "source_resolution")
      end
      fetched = retry_bounded(attempts: 3, sleep_seconds: 1) do
        r = run_bounded(["git", "fetch", "--depth", "1", url, ref_or_sha],
                        chdir: tmp, deadline: deadline)
        { ok: command_ok?(r), timed_out: r["timed_out"],
          stderr: r["stderr"], stdout: r["stdout"] }
      end
      unless fetched[:ok]
        detail = fetched[:timed_out] ? "timed out" : fetched[:stderr].to_s.strip.lines.first
        raise Failure.new("git fetch #{ref_or_sha} failed: #{detail}",
                          classification: "infrastructure_setup", stage: "source_resolution")
      end
      commit = run_bounded(["git", "rev-parse", "FETCH_HEAD^{commit}"], chdir: tmp, deadline: 30)
      tree = run_bounded(["git", "rev-parse", "FETCH_HEAD^{tree}"], chdir: tmp, deadline: 30)
      unless command_ok?(commit) && command_ok?(tree)
        raise Failure.new("could not resolve fetched commit/tree for #{ref_or_sha}",
                          classification: "infrastructure_setup", stage: "source_resolution")
      end
      [commit["stdout"].strip, tree["stdout"].strip]
    end
  end

  def resolve_source(repo:, url:, mode:, ref:)
    case mode
    when "main"
      lines = parse_ls_remote(git_ls_remote(url, "refs/heads/main"))
      entry = lines.find { |name, _| name == "refs/heads/main" }
      raise Failure.new("ruby-mcp main branch not found at #{url}",
                        classification: "infrastructure_setup", stage: "source_resolution") unless entry
      sha, tree = git_fetch_commit(url, entry[1])
      { "mode" => "main", "ref" => "main", "tag" => nil,
        "sha" => sha, "tree" => tree, "repository" => url }
    when "published-tag"
      lines = parse_ls_remote(git_ls_remote(url, "refs/tags/v*"))
      tags = lines.filter_map do |name, _sha|
        next if name.end_with?("^{}")
        tag = name.sub(%r{\Arefs/tags/}, "")
        next unless tag.match?(/\Av\d+\.\d+\.\d+\z/)
        tag
      end.uniq
      raise Failure.new("no published ruby-mcp vX.Y.Z tag found at #{url}",
                        classification: "infrastructure_setup", stage: "source_resolution") if tags.empty?
      tag = tags.max_by { |t| t[1..].split(".").map(&:to_i) }
      peeled = parse_ls_remote(git_ls_remote(url, "refs/tags/#{tag}^{}"))
      direct = parse_ls_remote(git_ls_remote(url, "refs/tags/#{tag}"))
      chosen = peeled.find { |name, _| name == "refs/tags/#{tag}^{}" } ||
               direct.find { |name, _| name == "refs/tags/#{tag}" }
      raise Failure.new("published tag #{tag} did not resolve to a commit",
                        classification: "infrastructure_setup", stage: "source_resolution") unless chosen
      sha, tree = git_fetch_commit(url, chosen[1])
      { "mode" => "published-tag", "ref" => tag, "tag" => tag,
        "sha" => sha, "tree" => tree, "repository" => url }
    when "explicit"
      validate_source_ref!(ref)
      if ref.match?(COMMIT_RE)
        sha, tree = git_fetch_commit(url, ref)
        { "mode" => "explicit", "ref" => ref, "tag" => nil,
          "sha" => sha, "tree" => tree, "repository" => url }
      else
        candidates = ["refs/heads/#{ref}", "refs/tags/#{ref}^{}", "refs/tags/#{ref}"]
        selected = nil
        candidates.each do |candidate|
          lines = parse_ls_remote(git_ls_remote(url, candidate))
          selected = lines.find { |name, _| name == candidate }
          break if selected
        end
        sha, tree = selected ? git_fetch_commit(url, selected[1]) : git_fetch_commit(url, ref)
        { "mode" => "explicit", "ref" => ref, "tag" => nil,
          "sha" => sha, "tree" => tree, "repository" => url }
      end
    else
      raise UsageError, "source mode must be main, published-tag or explicit: #{mode.inspect}"
    end
  end

  def validate_source_ref!(ref)
    value = ref.to_s
    raise UsageError, "explicit source_ref is required" if value.empty?
    raise UsageError, "unsafe source_ref #{value.inspect}" unless value.match?(SAFE_REF_RE)
    raise UsageError, "unsafe source_ref #{value.inspect}" if value.include?("..") ||
                                                              value.start_with?("-") ||
                                                              value.include?("@{") ||
                                                              value.end_with?("/", ".", ".lock")
  end

  def fetch_release_json(fixture: nil)
    if fixture && !fixture.empty?
      doc = read_json(fixture, "releases fixture")
      return { "ok" => true, "doc" => doc, "source" => "fixture" }
    end
    attempts = 3
    last_error = nil
    attempts.times do |i|
      begin
        uri = URI(RELEASES_API_URL)
        http = Net::HTTP.new(uri.host, uri.port)
        http.use_ssl = uri.scheme == "https"
        http.open_timeout = 15
        http.read_timeout = 30
        request = Net::HTTP::Get.new(uri.request_uri)
        request["Accept"] = "application/vnd.github+json"
        request["User-Agent"] = "ruby-mcp-spinel-compat"
        token = ENV["GH_TOKEN"].to_s
        request["Authorization"] = "Bearer #{token}" unless token.empty?
        response = http.request(request)
        code = response.code.to_i
        if code == 200
          doc = JSON.parse(response.body.to_s)
          raise Failure.new("GitHub releases response is not an object",
                            classification: "infrastructure_setup", stage: "upstream_discovery") unless doc.is_a?(Hash)
          return { "ok" => true, "doc" => doc, "source" => "github_releases_api" }
        end
        transient = code >= 500 || code == 429
        last_error = "HTTP #{code}"
        raise Failure.new("GitHub releases API returned #{last_error}",
                          classification: "infrastructure_setup", stage: "upstream_discovery") unless transient
      rescue Failure => e
        raise if i + 1 >= attempts || !e.message.include?("HTTP ")
        last_error = e.message
      rescue StandardError => e
        last_error = "#{e.class}: #{e.message}"
        raise Failure.new("GitHub releases API request failed: #{last_error}",
                          classification: "infrastructure_setup", stage: "upstream_discovery") if i + 1 >= attempts
      end
      sleep 1 if i + 1 < attempts
    end
    raise Failure.new("GitHub releases API request failed: #{last_error}",
                      classification: "infrastructure_setup", stage: "upstream_discovery")
  end

  def resolve_upstream(track:, upstream_url:, manual_sha:, releases_fixture: nil)
    unless TRACKS.include?(track)
      raise UsageError, "track must be master or stable: #{track.inspect}"
    end
    resolved_at = now_iso
    if manual_sha && !manual_sha.empty?
      raise UsageError, "upstream_sha must be a full 40-hex commit" unless manual_sha.match?(COMMIT_RE)
      return {
        "track" => track,
        "repository" => upstream_url,
        "resolution" => "manual_sha",
        "ref" => manual_sha,
        "tag" => nil,
        "sha" => manual_sha,
        "resolved_at" => resolved_at,
        "source" => "explicit workflow input"
      }
    end
    if track == "master"
      lines = parse_ls_remote(git_ls_remote(upstream_url, "refs/heads/master"))
      entry = lines.find { |name, _| name == "refs/heads/master" }
      raise Failure.new("upstream master ref not found at #{upstream_url}",
                        classification: "infrastructure_setup", stage: "upstream_discovery") unless entry
      return {
        "track" => "master",
        "repository" => upstream_url,
        "resolution" => "git_ls_remote",
        "ref" => "master",
        "tag" => nil,
        "sha" => entry[1],
        "resolved_at" => resolved_at,
        "source" => "refs/heads/master"
      }
    end

    release = fetch_release_json(fixture: releases_fixture)
    doc = release["doc"]
    if doc["draft"] == true || doc["prerelease"] == true
      raise Failure.new("latest upstream release is draft or prerelease",
                        classification: "infrastructure_setup", stage: "upstream_discovery")
    end
    tag = doc["tag_name"].to_s
    unless tag.match?(TAG_RE) && !tag.include?("..")
      raise Failure.new("latest upstream release tag is invalid: #{tag.inspect}",
                        classification: "infrastructure_setup", stage: "upstream_discovery")
    end
    peeled = parse_ls_remote(git_ls_remote(upstream_url, "refs/tags/#{tag}^{}"))
    direct = parse_ls_remote(git_ls_remote(upstream_url, "refs/tags/#{tag}"))
    chosen = peeled.find { |name, _| name == "refs/tags/#{tag}^{}" } ||
             direct.find { |name, _| name == "refs/tags/#{tag}" }
    unless chosen
      raise Failure.new("latest upstream release tag #{tag} did not resolve to a commit SHA",
                        classification: "infrastructure_setup", stage: "upstream_discovery")
    end
    {
      "track" => "stable",
      "repository" => upstream_url,
      "resolution" => "github_release_api+git_ls_remote",
      "ref" => "refs/tags/#{tag}",
      "tag" => tag,
      "sha" => chosen[1],
      "resolved_at" => resolved_at,
      "source" => release["source"],
      "release" => {
        "id" => doc["id"],
        "name" => doc["name"],
        "tag_name" => tag,
        "published_at" => doc["published_at"]
      }
    }
  end

  def read_committed_pin(repo)
    path = File.join(repo, "docs/pins/toolchain.json")
    return { "ref" => nil, "commit" => nil } unless File.file?(path)
    pins = JSON.parse(File.read(path))
    {
      "ref" => pins.dig("spinel", "ref"),
      "commit" => pins.dig("spinel", "commit")
    }
  rescue JSON::ParserError
    { "ref" => nil, "commit" => nil }
  end

  def cmd_discover(argv)
    opts = {
      repo: ROOT, upstream_url: UPSTREAM_REPO_URL, ruby_mcp_url: RUBY_MCP_REPO_URL,
      event_name: "workflow_dispatch", schedule: MASTER_CRON, dispatch_track: "master",
      source_mode: "main", source_ref: "", upstream_sha: "", releases_fixture: nil,
      out: nil, github_output: nil
    }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--repo" then opts[:repo] = File.expand_path(take_value(argv, flag))
      when "--upstream-url" then opts[:upstream_url] = take_value(argv, flag)
      when "--ruby-mcp-url" then opts[:ruby_mcp_url] = take_value(argv, flag)
      when "--event-name" then opts[:event_name] = take_value(argv, flag)
      when "--schedule" then opts[:schedule] = take_value(argv, flag).strip.gsub(/\s+/, " ")
      when "--dispatch-track" then opts[:dispatch_track] = take_value(argv, flag)
      when "--source-mode" then opts[:source_mode] = take_value(argv, flag)
      when "--source-ref" then opts[:source_ref] = take_value(argv, flag)
      when "--upstream-sha" then opts[:upstream_sha] = take_value(argv, flag)
      when "--releases-fixture" then opts[:releases_fixture] = take_value(argv, flag)
      when "--out" then opts[:out] = take_value(argv, flag)
      when "--github-output" then opts[:github_output] = take_value(argv, flag)
      else raise UsageError, "unknown discover option #{flag.inspect}"
      end
    end
    raise UsageError, "--out is required" if opts[:out].nil? || opts[:out].empty?
    started_at = now_iso
    begin
      if opts[:source_ref] && !opts[:source_ref].empty? && opts[:source_mode] != "explicit"
        raise UsageError, "--source-ref is only valid with --source-mode explicit"
      end
      unless %w[schedule workflow_dispatch].include?(opts[:event_name])
        raise UsageError, "event name must be schedule or workflow_dispatch: #{opts[:event_name].inspect}"
      end
      track = if opts[:event_name] == "schedule"
                case opts[:schedule]
                when STABLE_CRON then "stable"
                when MASTER_CRON then "master"
                else raise UsageError, "unknown compatibility schedule #{opts[:schedule].inspect}"
                end
              else
                opts[:dispatch_track]
              end
      unless TRACKS.include?(track)
        raise UsageError, "track must be master or stable: #{track.inspect}"
      end
      source = resolve_source(repo: opts[:repo], url: opts[:ruby_mcp_url],
                              mode: opts[:source_mode], ref: opts[:source_ref])
      upstream = resolve_upstream(track: track, upstream_url: opts[:upstream_url],
                                  manual_sha: opts[:upstream_sha],
                                  releases_fixture: opts[:releases_fixture])
      doc = {
        "schema" => SCHEMA_DISCOVERY,
        "status" => "PASS",
        "event" => opts[:event_name],
        "track" => track,
        "source" => source,
        "upstream" => upstream,
        "committed_pin_for_comparison" => read_committed_pin(opts[:repo]),
        "started_at" => started_at,
        "finished_at" => now_iso,
        "resolved_at" => upstream["resolved_at"]
      }
      write_json_atomic(opts[:out], doc)
      append_github_output(opts[:github_output], {
        "status" => "PASS",
        "track" => track,
        "upstream_sha" => upstream["sha"],
        "upstream_tag" => upstream["tag"].to_s,
        "upstream_ref" => upstream["ref"].to_s,
        "upstream_repository" => upstream["repository"].to_s,
        "source_mode" => source["mode"].to_s,
        "source_ref" => source["ref"].to_s,
        "source_sha" => source["sha"].to_s,
        "source_tree" => source["tree"].to_s,
        "discovered_at" => doc["resolved_at"].to_s
      })
      puts "spinel-compat: discovery PASS track=#{track} upstream_sha=#{upstream['sha']}" \
           "#{upstream['tag'] ? " tag=#{upstream['tag']}" : ''} source=#{source['ref']}@#{source['sha']}"
      0
    rescue UsageError => e
      write_failure_doc(opts[:out], "input_validation", "infrastructure_setup", e.message, started_at)
      warn "spinel-compat: FAIL (input-validation) #{e.message}"
      2
    rescue Failure => e
      write_failure_doc(opts[:out], e.stage || "upstream_discovery", e.classification, e.message, started_at)
      warn "spinel-compat: FAIL (#{e.classification}) #{e.stage || 'upstream_discovery'}: #{e.message}"
      3
    end
  end

  def write_failure_doc(path, stage, classification, message, started_at)
    return if path.nil? || path.empty?
    doc = {
      "schema" => SCHEMA_DISCOVERY,
      "status" => "FAIL",
      "stage" => stage,
      "classification" => classification,
      "failure" => {
        "classification" => classification,
        "stage" => stage,
        "message" => sanitized_text(message)
      },
      "started_at" => started_at,
      "finished_at" => now_iso
    }
    write_json_atomic(path, doc)
  rescue Failure => e
    warn "spinel-compat: could not write failure evidence: #{e.message}"
  end

  def take_value(argv, flag)
    value = argv.shift
    raise UsageError, "#{flag} requires a value" if value.nil?
    value
  end

  def parse_makefile_deps(upstream_src)
    makefile = File.join(upstream_src.to_s, "Makefile")
    raise Failure.new("upstream source missing Makefile: #{makefile}",
                      classification: "upstream_compiler_runtime_dependency",
                      stage: "decide") unless File.file?(makefile)
    text = File.read(makefile)
    prism = text[/^PRISM_VERSION\s*\?=\s*(\S+)/, 1]
    rbs = text[/^RBS_VERSION\s*\?=\s*(\S+)/, 1]
    unless prism && rbs
      raise Failure.new("could not read PRISM_VERSION/RBS_VERSION from upstream Makefile",
                        classification: "upstream_compiler_runtime_dependency",
                        stage: "decide")
    end
    { "prism" => prism, "rbs" => rbs }
  end

  def tooling_digest(repo)
    entries = TOOLING_DIGEST_FILES.map do |rel|
      path = File.join(repo, rel)
      digest = File.file?(path) ? sha256_file(path) : "missing"
      "#{rel}:#{digest}\n"
    end
    sha256_text(entries.join)
  end

  def pinned_cruby_versions(repo)
    path = File.join(repo, "docs/pins/toolchain.json")
    raise Failure, "pins file absent: #{path}" unless File.file?(path)
    pins = JSON.parse(File.read(path))
    dev = pins.dig("cruby", "development", "version").to_s
    series = (pins.dig("cruby", "supported_series") || []).map { |s| s["latest_patch"].to_s }
    supported = ([dev] + series).reject(&:empty?).uniq.sort_by { |v| v.split(".").map(&:to_i) }
    [supported, dev]
  rescue JSON::ParserError => e
    raise Failure, "pins file invalid: #{e.message}"
  end

  def supported_cruby_versions(repo)
    pinned_cruby_versions(repo).first
  end

  def build_tuple(repo:, source:, upstream:, target:, cruby_supported:, cruby_build_host:,
                  cruby_oracle:, compiler_deps:)
    {
      "schema" => SCHEMA_TUPLE,
      "source" => {
        "ref" => source["ref"].to_s,
        "commit" => source["sha"].to_s,
        "tree" => source["tree"].to_s
      },
      "upstream" => {
        "repository" => upstream["repository"].to_s,
        "sha" => upstream["sha"].to_s,
        "tag" => upstream["tag"],
        "ref" => upstream["ref"].to_s
      },
      "compiler_deps" => compiler_deps,
      "platform" => target.to_s,
      "cruby_supported" => Array(cruby_supported).map(&:to_s).sort,
      "cruby_build_host" => cruby_build_host.to_s,
      "cruby_oracle" => cruby_oracle.to_s,
      "tooling_digest" => tooling_digest(repo)
    }
  end

  def empty_ledger
    {
      "schema" => SCHEMA_LEDGER,
      "updated_at" => nil,
      "policy" => {
        "master_max_age_days" => 2,
        "stable_max_age_days" => 30,
        "note" => "Current evidence must match the exact tuple and be no older than the track max age; skipped checks are never new PASS results."
      },
      "tracks" => {
        "master" => { "last_verified" => nil },
        "stable" => { "last_verified" => nil }
      },
      "evidence" => {}
    }
  end

  def load_ledger(path)
    return empty_ledger if path.nil? || path.empty? || !File.file?(path)
    doc = read_json(path, "ledger")
    raise Failure, "ledger schema mismatch: #{doc['schema'].inspect}" unless doc["schema"] == SCHEMA_LEDGER
    policy = doc["policy"]
    unless policy.is_a?(Hash) &&
           policy["master_max_age_days"].is_a?(Integer) && policy["master_max_age_days"].positive? &&
           policy["stable_max_age_days"].is_a?(Integer) && policy["stable_max_age_days"].positive?
      raise Failure, "ledger policy max ages must be positive integers"
    end
    tracks = doc["tracks"]
    unless tracks.is_a?(Hash) && TRACKS.all? { |t| tracks[t].is_a?(Hash) }
      raise Failure, "ledger tracks must contain master and stable objects"
    end
    evidence = doc["evidence"]
    raise Failure, "ledger evidence must be an object" unless evidence.is_a?(Hash)
    evidence.each do |key, entry|
      raise Failure, "ledger evidence key is not a sha256: #{key.inspect}" unless key.match?(/\A[0-9a-f]{64}\z/)
      raise Failure, "ledger evidence #{key} is not an object" unless entry.is_a?(Hash)
      raise Failure, "ledger evidence #{key} status must be PASS" unless entry["status"] == "PASS"
      raise Failure, "ledger evidence #{key} tuple_sha256 mismatch" unless entry["tuple_sha256"] == key
      raise Failure, "ledger evidence #{key} missing tuple" unless entry["tuple"].is_a?(Hash)
      recomputed = sha256_text(canonical_json(entry["tuple"]))
      raise Failure, "ledger evidence #{key} tuple digest mismatch" unless recomputed == key
      parse_time(entry["verified_at"], "ledger evidence #{key} verified_at")
    end
    TRACKS.each do |track|
      last = tracks[track]["last_verified"]
      next if last.nil?
      raise Failure, "ledger tracks.#{track}.last_verified must be an object" unless last.is_a?(Hash)
      parse_time(last["verified_at"], "ledger tracks.#{track}.last_verified.verified_at")
    end
    doc
  rescue JSON::ParserError => e
    raise Failure, "ledger is not valid JSON: #{e.message.lines.first&.strip}"
  rescue SystemCallError => e
    raise Failure, "cannot read ledger: #{e.message}"
  end

  def max_age_days(ledger, track)
    ledger.dig("policy", "#{track}_max_age_days").to_i
  end

  def latest_verified_for_track(ledger, track)
    recorded = ledger.dig("tracks", track, "last_verified")
    return recorded if recorded.is_a?(Hash)

    entries = ledger["evidence"].values.select { |e| e["track"] == track }
    entries.max_by { |e| parse_time(e["verified_at"], "verified_at").to_f }
  rescue Failure
    nil
  end

  def freshness(verified_at, max_age, now)
    age = (now - verified_at) / 86_400.0
    {
      "age_days" => age.round(2),
      "max_age_days" => max_age,
      "fresh" => age <= max_age && age >= -0.01,
      "future" => age < -0.01
    }
  end

  def cmd_decide(argv)
    opts = {
      repo: ROOT, ledger: File.join(ROOT, DEFAULT_LEDGER),
      target: nil, upstream_sha: nil, upstream_tag: nil, upstream_ref: nil,
      upstream_repo: UPSTREAM_REPO_URL, source_ref: nil, source_sha: nil, source_tree: nil,
      upstream_src: nil, cruby_supported: nil, cruby_build_host: "4.0.10",
      cruby_oracle: "4.1.0 --enable-frozen-string-literal",
      force: false, now: nil, out: nil, github_output: nil, track: nil
    }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--repo" then opts[:repo] = File.expand_path(take_value(argv, flag))
      when "--ledger" then opts[:ledger] = File.expand_path(take_value(argv, flag))
      when "--track" then opts[:track] = take_value(argv, flag)
      when "--target" then opts[:target] = take_value(argv, flag)
      when "--upstream-sha" then opts[:upstream_sha] = take_value(argv, flag)
      when "--upstream-tag" then opts[:upstream_tag] = take_value(argv, flag)
      when "--upstream-ref" then opts[:upstream_ref] = take_value(argv, flag)
      when "--upstream-repo" then opts[:upstream_repo] = take_value(argv, flag)
      when "--source-ref" then opts[:source_ref] = take_value(argv, flag)
      when "--source-sha" then opts[:source_sha] = take_value(argv, flag)
      when "--source-tree" then opts[:source_tree] = take_value(argv, flag)
      when "--upstream-src" then opts[:upstream_src] = File.expand_path(take_value(argv, flag))
      when "--cruby-supported" then opts[:cruby_supported] = take_value(argv, flag)
      when "--cruby-build-host" then opts[:cruby_build_host] = take_value(argv, flag)
      when "--cruby-oracle" then opts[:cruby_oracle] = take_value(argv, flag)
      when "--force" then opts[:force] = true
      when "--now" then opts[:now] = take_value(argv, flag)
      when "--out" then opts[:out] = take_value(argv, flag)
      when "--github-output" then opts[:github_output] = take_value(argv, flag)
      else raise UsageError, "unknown decide option #{flag.inspect}"
      end
    end
    raise UsageError, "--out is required" if opts[:out].nil? || opts[:out].empty?
    begin
      raise UsageError, "invalid track #{opts[:track].inspect}" unless TRACKS.include?(opts[:track])
      raise UsageError, "invalid target #{opts[:target].inspect}" unless TARGETS.include?(opts[:target])
      %i[upstream_sha source_sha].each do |k|
        raise UsageError, "#{k} must be a full 40-hex commit" unless opts[k].to_s.match?(COMMIT_RE)
      end
      raise UsageError, "--source-tree required" if opts[:source_tree].to_s.empty?
      raise UsageError, "--upstream-src required" if opts[:upstream_src].to_s.empty?
      raise UsageError, "--cruby-supported required" if opts[:cruby_supported].to_s.strip.empty?
      now = opts[:now] ? parse_time(opts[:now], "--now") : Time.now.utc
      ledger = load_ledger(opts[:ledger])
      deps = parse_makefile_deps(opts[:upstream_src])
      cruby_supported = opts[:cruby_supported].split(/[;,]/).map(&:strip).reject(&:empty?).uniq.sort
      tuple = build_tuple(
        repo: opts[:repo],
        source: { "ref" => opts[:source_ref].to_s, "sha" => opts[:source_sha], "tree" => opts[:source_tree] },
        upstream: { "repository" => opts[:upstream_repo], "sha" => opts[:upstream_sha],
                    "tag" => opts[:upstream_tag].to_s.empty? ? nil : opts[:upstream_tag],
                    "ref" => opts[:upstream_ref].to_s },
        target: opts[:target],
        cruby_supported: cruby_supported,
        cruby_build_host: opts[:cruby_build_host],
        cruby_oracle: opts[:cruby_oracle],
        compiler_deps: deps
      )
      digest = sha256_text(canonical_json(tuple))
      entry = ledger["evidence"][digest]
      max_age = max_age_days(ledger, opts[:track])
      current = !entry.nil?
      match_detail = nil
      if entry
        if entry.dig("tuple").nil? || sha256_text(canonical_json(entry["tuple"])) != digest
          current = false
          match_detail = "matched key but tuple content differs"
        else
          info = freshness(parse_time(entry["verified_at"], "entry verified_at"), max_age, now)
          current = info["fresh"]
          match_detail = if current
                           "current exact-tuple evidence verified at #{entry['verified_at']}"
                         else
                           "stale exact-tuple evidence verified at #{entry['verified_at']} " \
                             "(age #{info['age_days']}d > #{max_age}d)"
                         end
        end
      end
      last_verified = latest_verified_for_track(ledger, opts[:track])
      last_verified_fresh = nil
      last_verified_age = nil
      if last_verified
        info = freshness(parse_time(last_verified["verified_at"], "last_verified verified_at"), max_age, now)
        last_verified_fresh = info["fresh"]
        last_verified_age = info["age_days"]
      end
      changed = last_verified.nil? || last_verified["upstream_sha"].to_s != opts[:upstream_sha]
      skip = current && !opts[:force]
      reason = if opts[:force]
                 current ? "manual force re-verification requested" : "manual force re-verification requested; no current tuple evidence"
               elsif skip
                 match_detail
               elsif entry && !current
                 match_detail
               elsif last_verified.nil?
                 "no matching current tuple evidence and no last verified revision recorded"
               elsif changed
                 "upstream revision changed since last verified #{last_verified['upstream_sha']}"
               else
                 "no current exact-tuple evidence (source/compiler/platform/toolchain changed or policy stale)"
               end
      decision = {
        "schema" => SCHEMA_DECISION,
        "status" => skip ? "SKIPPED" : "VERIFY",
        "decision" => skip ? "skip" : "verify",
        "skip" => skip,
        "new_pass" => false,
        "track" => opts[:track],
        "reason" => reason,
        "evaluated_at" => now_iso(now),
        "tuple" => tuple,
        "tuple_sha256" => digest,
        "matched_evidence" => entry,
        "current_evidence" => current,
        "stale" => !current,
        "stale_reason" => current ? nil : (entry ? match_detail : "no evidence for exact tuple"),
        "last_verified" => last_verified,
        "last_verified_age_days" => last_verified_age,
        "last_verified_stale" => last_verified.nil? ? true : !last_verified_fresh,
        "upstream_changed_since_last_verified" => changed,
        "max_age_days" => max_age
      }
      write_json_atomic(opts[:out], decision)
      append_github_output(opts[:github_output], {
        "status" => decision["status"],
        "skip" => skip ? "true" : "false",
        "decision" => decision["decision"],
        "tuple_sha256" => digest,
        "reason" => reason,
        "stale" => decision["stale"] ? "true" : "false",
        "last_verified_upstream_sha" => last_verified ? last_verified["upstream_sha"].to_s : "",
        "last_verified_at" => last_verified ? last_verified["verified_at"].to_s : "",
        "last_verified_stale" => decision["last_verified_stale"] ? "true" : "false"
      })
      puts "spinel-compat: decision #{decision['status']} (#{reason})"
      puts "  tuple_sha256=#{digest}"
      puts "  last_verified=#{last_verified ? "#{last_verified['upstream_sha']} @ #{last_verified['verified_at']}" : 'none'}" \
           " stale=#{decision['last_verified_stale']}"
      0
    rescue UsageError => e
      warn "spinel-compat: decide FAIL (input-validation) #{e.message}"
      2
    rescue Failure => e
      warn "spinel-compat: decide FAIL (#{e.classification}) #{e.message}"
      3
    end
  end

  def outcome_to_status(check, outcome, raw_dir)
    value = outcome.to_s.strip
    return "NOT RUN" if value.empty?
    status = case value
             when "success" then "PASS"
             when "failure"
               timeout_marker?(check, raw_dir) || log_timeout_signal?(check, raw_dir) ? "TIMEOUT" : "FAIL"
             when "skipped" then "SKIPPED"
             when "cancelled" then "CANCELLED"
             else "UNKNOWN"
             end
    status
  end

  def raw_files_for_check(check, raw_dir)
    return [] if raw_dir.nil? || !File.directory?(raw_dir)
    prefixes = LOG_PREFIXES[check] || [check.tr("_", "-")]
    Dir.glob(File.join(raw_dir, "**", "*")).select { |p| File.file?(p) && !File.symlink?(p) }.sort.select do |path|
      base = File.basename(path)
      prefixes.any? { |prefix| base.start_with?(prefix) } &&
        !base.end_with?(".timeout") &&
        !path.include?("/native-test/")
    end
  end

  def timeout_marker?(check, raw_dir)
    return false if raw_dir.nil?
    prefixes = LOG_PREFIXES[check] || [check.tr("_", "-")]
    prefixes.any? do |prefix|
      Dir.glob(File.join(raw_dir, "#{prefix}*.timeout")).any?
    end
  end

  def log_timeout_signal?(check, raw_dir)
    raw_files_for_check(check, raw_dir).any? do |path|
      text = File.file?(path) ? File.read(path) : ""
      text.match?(/COMPILE-TIMEOUT|RUN-TIMEOUT|TIMEOUT|deadline .*exceeded/i)
    end
  end

  def check_log_text(check, raw_dir)
    raw_files_for_check(check, raw_dir).map { |p| File.read(p) }.join("\n")
  rescue SystemCallError
    ""
  end

  def classify_failure(check, status, log, checks)
    return nil if %w[PASS SKIPPED CANCELLED UNKNOWN NOT\ RUN].include?(status)
    return "runner_network_capacity_timeout" if status == "TIMEOUT"
    case check
    when "architecture"
      "runner_network_capacity_timeout"
    when "fetch_upstream"
      log.match?(NETWORK_PATTERN) ? "runner_network_capacity_timeout" : "infrastructure_setup"
    when "build_deps"
      if log.match?(/404\s+Not\s+Found|Could\ not\ find|no\ such\ gem|does\ not\ exist/i)
        "upstream_compiler_runtime_dependency"
      elsif log.match?(NETWORK_PATTERN)
        "runner_network_capacity_timeout"
      else
        "upstream_compiler_runtime_dependency"
      end
    when "decide"
      log.match?(/PRISM_VERSION|RBS_VERSION|Makefile/i) ? "upstream_compiler_runtime_dependency" : "ruby_mcp_or_tooling"
    when "build_compile", "build_install", "spinel_version"
      "upstream_compiler_runtime_dependency"
    when "cruby_product", "cruby_oracle", "cruby_matrix"
      "ruby_mcp_or_tooling"
    when "native_product", "native_smoke", "quickstart", "standalone"
      cruby_bad = %w[cruby_product cruby_oracle cruby_matrix].any? do |c|
        %w[FAIL TIMEOUT CANCELLED UNKNOWN].include?(checks[c])
      end
      cruby_bad ? "ruby_mcp_or_tooling" : "upstream_compiler_runtime_dependency"
    when "wire"
      cruby_bad = %w[cruby_product cruby_oracle cruby_matrix].any? do |c|
        %w[FAIL TIMEOUT CANCELLED UNKNOWN].include?(checks[c])
      end
      if cruby_bad
        "ruby_mcp_or_tooling"
      elsif log.match?(/wire native: (?:COMPILE-FAIL|NOT RUN)|native.*(?:FAIL|COMPILE-FAIL)|COMPILE-FAIL.*native/i)
        "upstream_compiler_runtime_dependency"
      else
        "ruby_mcp_or_tooling"
      end
    else
      "ruby_mcp_or_tooling"
    end
  end

  def probe_cruby_details
    supported, development = pinned_cruby_versions(ROOT)
    paths = {}
    supported.each do |version|
      key = "RUBY_#{version.split('.')[0, 2].join('')}"
      value = ENV[key].to_s
      paths[version] = value unless value.empty?
    end
    # Generic explicit mapping wins when provided (e.g. SPINEL_COMPAT_CRUBY_PATHS).
    spec = ENV["SPINEL_COMPAT_CRUBY_PATHS"].to_s
    spec.split(/[;,]/).each do |part|
      version, path = part.split("=", 2)
      next if version.to_s.strip.empty? || path.to_s.strip.empty?
      paths[version.strip] = path.strip
    end
    details = {}
    paths.keys.sort.each do |version|
      path = paths[version]
      r = run_bounded([path, "-v"], deadline: 15)
      output = command_ok?(r) ? r["stdout"].strip : "unresolved"
      reported = output[/\Aruby\s+(\d+\.\d+\.\d+)(?=\s|\z)/, 1]
      matches = command_ok?(r) && reported == version
      details[version] = {
        "path" => path,
        "version_output" => output,
        "reported_version" => reported,
        "version_matches" => matches,
        "present" => matches
      }
    end
    {
      "pinned_supported" => supported,
      "provided_versions" => paths.keys.sort,
      "paths" => paths,
      "details" => details,
      "build_host_version" => ENV.fetch("SPINEL_COMPAT_BUILD_HOST_RUBY_VERSION", "4.0.10"),
      "build_host_requirement" => "CRuby host (Makefile ruby shell-outs) + C compiler, make, curl, tar; distinct from the product CRuby compatibility matrix",
      "oracle" => ENV.fetch("SPINEL_COMPAT_ORACLE", "#{development} --enable-frozen-string-literal")
    }
  end

  def sanitize_evidence_logs(raw_dir, evidence_dir, repo)
    logs = []
    return logs if raw_dir.nil? || !File.directory?(raw_dir)
    out_logs = File.join(evidence_dir, "logs")
    FileUtils.mkdir_p(out_logs)
    total_kept = 0
    max_total = 512 * 1024
    candidates = Dir.glob(File.join(raw_dir, "**", "*")).select do |path|
      File.file?(path) && !File.symlink?(path) &&
        path.match?(/\.(?:log|txt|json)\z/i) &&
        !path.include?("/native-test/")
    end.sort
    candidates.each do |path|
      rel = path.delete_prefix("#{raw_dir}/")
      raw = File.binread(path)
      next if raw.include?("\x00")
      text = sanitized_text(raw.dup.force_encoding(Encoding::UTF_8).scrub, repo: repo)
      bounded = bounded_log(text, max_bytes: 16_384)
      if total_kept + bounded["bytes_kept"] > max_total
        logs << { "name" => rel, "path" => nil, "bytes_original" => raw.bytesize,
                  "bytes_kept" => 0, "truncated" => true, "omitted" => "total evidence budget exceeded" }
        next
      end
      dest_rel = File.join("logs", rel)
      dest = File.join(evidence_dir, dest_rel)
      FileUtils.mkdir_p(File.dirname(dest))
      File.write(dest, bounded["text"])
      total_kept += bounded["bytes_kept"]
      logs << {
        "name" => rel, "path" => dest_rel,
        "bytes_original" => raw.bytesize,
        "bytes_kept" => bounded["bytes_kept"],
        "truncated" => bounded["truncated"]
      }
    end
    logs
  end

  def log_excerpt_for(check, raw_dir, repo, max_lines: 12)
    text = check_log_text(check, raw_dir)
    return nil if text.strip.empty?
    clean = sanitized_text(text, repo: repo)
    lines = clean.lines.map { |l| l.rstrip }
    selected = lines.length > max_lines ? lines.first(6) + ["... (truncated) ..."] + lines.last(6) : lines
    bounded = bounded_log(selected.join("\n"), max_bytes: 4096)
    bounded["text"]
  end

  def cmd_record(argv)
    opts = {
      out: nil, raw_dir: File.join(ROOT, ".tmp/raw-evidence"),
      evidence_dir: File.join(ROOT, ".tmp/evidence"),
      decision: nil, repo: ROOT
    }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--out" then opts[:out] = take_value(argv, flag)
      when "--raw-dir" then opts[:raw_dir] = File.expand_path(take_value(argv, flag))
      when "--evidence-dir" then opts[:evidence_dir] = File.expand_path(take_value(argv, flag))
      when "--decision" then opts[:decision] = File.expand_path(take_value(argv, flag))
      when "--repo" then opts[:repo] = File.expand_path(take_value(argv, flag))
      else raise UsageError, "unknown record option #{flag.inspect}"
      end
    end
    raise UsageError, "--out is required" if opts[:out].nil? || opts[:out].empty?
    raw_dir = opts[:raw_dir]
    evidence_dir = opts[:evidence_dir]
    decision_path = opts[:decision] || ENV["SPINEL_COMPAT_DECISION"]
    decision_path = File.join(raw_dir, "decision.json") if decision_path.to_s.empty?
    decision = File.file?(decision_path) ? read_json(decision_path, "decision") : nil
    skip = decision && decision["skip"] == true && decision["status"] == "SKIPPED"

    checks = {}
    CHECK_ORDER.each do |check|
      if check == "cruby_matrix"
        next
      end
      outcome = ENV[ENV_OUTCOMES[check]]
      spec = {
        "status" => outcome_to_status(check, outcome, raw_dir),
        "outcome" => outcome.to_s.empty? ? "not-run" : outcome.to_s
      }
      if check == "cruby_product" || check == "cruby_oracle"
        log = log_excerpt_for(check, raw_dir, opts[:repo])
        spec["log_excerpt"] = log if log
      end
      checks[check] = spec
    end

    cruby = probe_cruby_details
    missing_cruby = cruby["pinned_supported"] - cruby["provided_versions"]
    mismatched_cruby = cruby["pinned_supported"].select do |version|
      cruby["provided_versions"].include?(version) &&
        !cruby.dig("details", version, "present")
    end
    cruby_ok = missing_cruby.empty? && mismatched_cruby.empty?
    cruby_detail = if cruby_ok
                     "all pinned supported CRuby versions provided and version-verified"
                   else
                     parts = []
                     parts << "missing from probe: #{missing_cruby.join(', ')}" unless missing_cruby.empty?
                     unless mismatched_cruby.empty?
                       mism = mismatched_cruby.map do |version|
                         "#{version}=#{cruby.dig('details', version, 'reported_version').inspect}"
                       end
                       parts << "version mismatch: #{mism.join(', ')}"
                     end
                     "pinned supported CRuby not verified: #{parts.join('; ')}"
                   end
    checks["cruby_matrix"] = {
      "status" => cruby_ok ? "PASS" : "FAIL",
      "outcome" => cruby_ok ? "success" : "failure",
      "detail" => cruby_detail
    }
    # If the workflow skipped verification on current evidence, mark verification
    # checks explicitly SKIPPED (skipped is never a new PASS).
    if skip
      %w[build_deps build_compile build_install spinel_version cruby_matrix cruby_product
         cruby_oracle native_product native_smoke quickstart wire standalone].each do |check|
        checks[check] = { "status" => "SKIPPED", "outcome" => "skipped" }
      end
    end

    statuses = checks.transform_values { |v| v["status"] }
    actual_failures = CHECK_ORDER.select do |check|
      %w[FAIL TIMEOUT CANCELLED UNKNOWN].include?(statuses[check])
    end
    if skip
      overall = "SKIPPED"
      classification = nil
      reason = decision["reason"]
    elsif actual_failures.empty?
      unless CHECK_ORDER.all? { |c| statuses[c] == "PASS" }
        overall = "UNKNOWN"
        classification = "infrastructure_setup"
        reason = "one or more required checks did not run: " +
                 CHECK_ORDER.select { |c| statuses[c] != "PASS" }.join(", ")
      else
        overall = "PASS"
        classification = nil
        reason = nil
      end
    else
      first = actual_failures.first
      first_status = statuses[first]
      overall = first_status == "CANCELLED" ? "CANCELLED" : (first_status == "TIMEOUT" ? "TIMEOUT" : "FAIL")
      classification = if overall == "CANCELLED"
                         nil
                       else
                         classify_failure(first, first_status, check_log_text(first, raw_dir), statuses)
                       end
      reason = "#{first} #{first_status}"
    end

    failure_summaries = actual_failures.filter_map do |check|
      check_status = statuses[check]
      {
        "check" => check,
        "status" => check_status,
        "classification" => check_status == "CANCELLED" ? nil :
          classify_failure(check, check_status, check_log_text(check, raw_dir), statuses),
        "log_excerpt" => log_excerpt_for(check, raw_dir, opts[:repo])
      }
    end

    FileUtils.mkdir_p(evidence_dir)
    logs = sanitize_evidence_logs(raw_dir, evidence_dir, opts[:repo])
    started_at = ENV["SPINEL_COMPAT_STARTED_AT"].to_s
    finished_at = now_iso
    pins = read_committed_pin(opts[:repo])
    upstream_sha = ENV["SPINEL_COMPAT_UPSTREAM_SHA"].to_s
    target = ENV["SPINEL_COMPAT_TARGET"].to_s
    tuple = decision ? decision["tuple"] : nil
    observation = {
      "schema" => SCHEMA_OBSERVATION,
      "kind" => "target-observation",
      "status" => overall,
      "classification" => classification,
      "reason" => reason,
      "track" => ENV["SPINEL_COMPAT_TRACK"].to_s,
      "target" => target,
      "platform" => {
        "runner" => ENV["SPINEL_COMPAT_RUNNER_LABEL"].to_s,
        "system" => ENV["SPINEL_COMPAT_SYSTEM"].to_s,
        "machine" => ENV["SPINEL_COMPAT_MACHINE"].to_s,
        "uname" => `uname -sm`.strip
      },
      "upstream" => {
        "repository" => ENV.fetch("SPINEL_COMPAT_UPSTREAM_REPO", UPSTREAM_REPO_URL),
        "sha" => upstream_sha,
        "tag" => ENV["SPINEL_COMPAT_UPSTREAM_TAG"].to_s.empty? ? nil : ENV["SPINEL_COMPAT_UPSTREAM_TAG"],
        "ref" => ENV["SPINEL_COMPAT_UPSTREAM_REF"].to_s,
        "resolved_at" => ENV["SPINEL_COMPAT_DISCOVERED_AT"].to_s
      },
      "source" => {
        "mode" => ENV["SPINEL_COMPAT_SOURCE_MODE"].to_s,
        "ref" => ENV["SPINEL_COMPAT_SOURCE_REF"].to_s,
        "commit" => ENV["SPINEL_COMPAT_SOURCE_SHA"].to_s,
        "tree" => ENV["SPINEL_COMPAT_SOURCE_TREE"].to_s
      },
      "cruby" => cruby,
      "compiler" => {
        "commit" => upstream_sha,
        "deps" => tuple ? tuple["compiler_deps"] : nil,
        "version_output" => begin
          text = check_log_text("spinel_version", raw_dir)
          line = text.lines.map(&:strip).find { |l| !l.empty? }
          line ? sanitized_text(line, repo: opts[:repo]) : nil
        end
      },
      "known_good_pin_comparison" => {
        "pinned_ref" => pins["ref"],
        "pinned_commit" => pins["commit"],
        "same_as_pin" => !pins["commit"].to_s.empty? && pins["commit"] == upstream_sha,
        "note" => "Pinned toolchain remains mandatory; this lane never mutates docs/pins/toolchain.json or promotes upstream bytes."
      },
      "tuple" => tuple,
      "tuple_sha256" => decision ? decision["tuple_sha256"] : nil,
      "skip" => skip ? {
        "decision" => decision["decision"],
        "reason" => decision["reason"],
        "matched_evidence" => decision["matched_evidence"]
      } : nil,
      "checks" => checks,
      "failure_summaries" => failure_summaries,
      "logs" => logs,
      "logs_policy" => {
        "bounded_bytes_per_file" => 16_384,
        "bounded_total_bytes" => 512 * 1024,
        "sanitized" => true,
        "note" => "Raw logs stay in the ephemeral runner workspace; only sanitized bounded copies are uploaded."
      },
      "ledger" => decision ? {
        "last_verified" => decision["last_verified"],
        "last_verified_stale" => decision["last_verified_stale"],
        "last_verified_age_days" => decision["last_verified_age_days"],
        "stale" => decision["stale"],
        "stale_reason" => decision["stale_reason"],
        "upstream_changed_since_last_verified" => decision["upstream_changed_since_last_verified"],
        "max_age_days" => decision["max_age_days"]
      } : nil,
      "timestamps" => {
        "started_at" => started_at.empty? ? nil : started_at,
        "finished_at" => finished_at
      },
      "run_url" => ENV["SPINEL_COMPAT_RUN_URL"].to_s.empty? ? nil : ENV["SPINEL_COMPAT_RUN_URL"]
    }
    write_json_atomic(opts[:out], observation)
    puts "spinel-compat: target=#{target} status=#{overall}" \
         "#{classification ? " classification=#{classification}" : ''}" \
         "#{reason ? " reason=#{reason}" : ''}"
    puts "  evaluation: #{checks.map { |k, v| "#{k}=#{v['status']}" }.join(' ')}"
    (overall == "PASS" || overall == "SKIPPED") ? 0 : 1
  rescue UsageError => e
    warn "spinel-compat: record FAIL (input-validation) #{e.message}"
    2
  rescue Failure => e
    warn "spinel-compat: record FAIL (#{e.classification}) #{e.message}"
    3
  end

  def cmd_update_ledger(argv)
    opts = {
      ledger: File.join(ROOT, DEFAULT_LEDGER),
      track: nil, run_url: nil, evidence_artifact: nil,
      observations: [], require_targets: TARGETS.join(","), verified_at: nil, now: nil
    }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--ledger" then opts[:ledger] = File.expand_path(take_value(argv, flag))
      when "--track" then opts[:track] = take_value(argv, flag)
      when "--run-url" then opts[:run_url] = take_value(argv, flag)
      when "--evidence-artifact" then opts[:evidence_artifact] = take_value(argv, flag)
      when "--observation" then opts[:observations] << take_value(argv, flag)
      when "--require-targets" then opts[:require_targets] = take_value(argv, flag)
      when "--verified-at" then opts[:verified_at] = take_value(argv, flag)
      when "--now" then opts[:now] = take_value(argv, flag)
      else raise UsageError, "unknown update-ledger option #{flag.inspect}"
      end
    end
    begin
      raise UsageError, "invalid track #{opts[:track].inspect}" unless TRACKS.include?(opts[:track])
      raise UsageError, "at least one --observation TARGET=PATH required" if opts[:observations].empty?
      ledger_path = opts[:ledger]
      pins_path = File.join(ROOT, "docs/pins/toolchain.json")
      raise Failure, "refusing to use docs/pins/toolchain.json as ledger" if File.expand_path(ledger_path) == File.expand_path(pins_path)
      ledger = load_ledger(ledger_path)
      observations = {}
      opts[:observations].each do |spec|
        target, path = spec.split("=", 2)
        raise UsageError, "malformed --observation #{spec.inspect}" if target.to_s.empty? || path.to_s.empty?
        raise UsageError, "unknown target #{target}" unless TARGETS.include?(target)
        raise UsageError, "duplicate observation target #{target}" if observations.key?(target)
        obs = read_json(path, "observation")
        raise Failure, "#{target} observation schema mismatch" unless obs["schema"] == SCHEMA_OBSERVATION
        raise Failure, "#{target} observation is #{obs['status'].inspect}; only PASS can update the ledger" unless obs["status"] == "PASS"
        raise Failure, "#{target} observation classification must be nil for PASS" unless obs["classification"].nil?
        raise Failure, "#{target} observation target mismatch" unless obs["target"] == target
        raise Failure, "#{target} observation track mismatch" unless obs["track"] == opts[:track]
        tuple = obs["tuple"]
        raise Failure, "#{target} observation missing tuple" unless tuple.is_a?(Hash)
        digest = sha256_text(canonical_json(tuple))
        raise Failure, "#{target} tuple_sha256 mismatch" unless obs["tuple_sha256"] == digest
        checks = obs["checks"]
        required = CHECK_ORDER - ["fetch_upstream", "decide"]
        unless checks.is_a?(Hash) && required.all? { |c| checks.dig(c, "status") == "PASS" }
          raise Failure, "#{target} observation does not contain PASS required checks"
        end
        observations[target] = { obs: obs, tuple: tuple, digest: digest }
      end
      required_targets = opts[:require_targets].split(",").map(&:strip).reject(&:empty?).sort
      missing = required_targets - observations.keys
      raise Failure, "missing required PASS target observation(s): #{missing.join(', ')}" unless missing.empty?
      shas = observations.values.map { |v| v[:obs].dig("upstream", "sha") }.uniq
      raise Failure, "observations disagree on upstream SHA" unless shas.size == 1
      source_shas = observations.values.map { |v| v[:obs].dig("source", "commit") }.uniq
      raise Failure, "observations disagree on source commit" unless source_shas.size == 1
      verified_at = opts[:verified_at] || opts[:now] || now_iso
      parse_time(verified_at, "--verified-at")
      reference = observations.values.first[:obs]
      observations.each_value do |value|
        obs = value[:obs]
        raise Failure, "observations disagree on upstream tag" unless obs.dig("upstream", "tag") == reference.dig("upstream", "tag")
        raise Failure, "observations disagree on source tree" unless obs.dig("source", "tree") == reference.dig("source", "tree")
      end
      ledger["updated_at"] = now_iso
      ledger["tracks"][opts[:track]]["last_verified"] = {
        "upstream_sha" => reference.dig("upstream", "sha"),
        "upstream_tag" => reference.dig("upstream", "tag"),
        "upstream_ref" => reference.dig("upstream", "ref"),
        "source_ref" => reference.dig("source", "ref"),
        "source_commit" => reference.dig("source", "commit"),
        "source_tree" => reference.dig("source", "tree"),
        "verified_at" => verified_at,
        "run_url" => opts[:run_url],
        "evidence_artifact" => opts[:evidence_artifact],
        "targets" => observations.keys.sort,
        "compiler_deps" => reference.dig("compiler", "deps"),
        "cruby_supported" => reference.dig("cruby", "pinned_supported"),
        "cruby_build_host" => reference.dig("cruby", "build_host_version"),
        "cruby_oracle" => reference.dig("cruby", "oracle"),
        "tuple_sha256_by_target" => observations.transform_values { |v| v[:digest] }
      }
      observations.each do |target, value|
        obs = value[:obs]
        ledger["evidence"][value[:digest]] = {
          "status" => "PASS",
          "track" => opts[:track],
          "target" => target,
          "tuple" => value[:tuple],
          "tuple_sha256" => value[:digest],
          "upstream_sha" => obs.dig("upstream", "sha"),
          "upstream_tag" => obs.dig("upstream", "tag"),
          "upstream_ref" => obs.dig("upstream", "ref"),
          "source_ref" => obs.dig("source", "ref"),
          "source_commit" => obs.dig("source", "commit"),
          "source_tree" => obs.dig("source", "tree"),
          "verified_at" => verified_at,
          "run_url" => opts[:run_url],
          "evidence_artifact" => opts[:evidence_artifact],
          "compiler_deps" => value[:tuple]["compiler_deps"],
          "cruby_supported" => value[:tuple]["cruby_supported"],
          "cruby_build_host" => value[:tuple]["cruby_build_host"],
          "cruby_oracle" => value[:tuple]["cruby_oracle"]
        }
      end
      write_json_atomic(ledger_path, ledger)
      puts "spinel-compat: ledger updated track=#{opts[:track]} upstream_sha=#{reference.dig('upstream', 'sha')} " \
           "targets=#{observations.keys.sort.join(',')} verified_at=#{verified_at}"
      0
    rescue UsageError => e
      warn "spinel-compat: update-ledger FAIL (input-validation) #{e.message}"
      2
    rescue Failure => e
      warn "spinel-compat: update-ledger FAIL #{e.message}"
      3
    end
  end

  def status_report(ledger:, track: nil, now: Time.now.utc)
    tracks = track ? [track] : TRACKS
    reports = {}
    tracks.each do |name|
      max_age = max_age_days(ledger, name)
      last = latest_verified_for_track(ledger, name)
      info = if last
               fresh = freshness(parse_time(last["verified_at"], "last_verified"), max_age, now)
               fresh.merge(
                 "upstream_sha" => last["upstream_sha"],
                 "upstream_tag" => last["upstream_tag"],
                 "source_commit" => last["source_commit"],
                 "source_ref" => last["source_ref"],
                 "verified_at" => last["verified_at"],
                 "run_url" => last["run_url"],
                 "stale" => !fresh["fresh"]
               )
             else
               { "status" => "none", "stale" => true, "note" => "no successful upstream verification recorded" }
             end
      reports[name] = info
    end
    {
      "schema" => "ruby-mcp-spinel-compat-status/1",
      "checked_at" => now_iso(now),
      "tracks" => reports,
      "gap_policy" => "No continuous compatibility is claimed during a gap or when stale=true; only the recorded verified revision is known good for this lane."
    }
  end

  def cmd_status(argv)
    opts = { ledger: File.join(ROOT, DEFAULT_LEDGER), track: nil, now: nil, out: nil }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--ledger" then opts[:ledger] = File.expand_path(take_value(argv, flag))
      when "--track" then opts[:track] = take_value(argv, flag)
      when "--now" then opts[:now] = take_value(argv, flag)
      when "--out" then opts[:out] = take_value(argv, flag)
      else raise UsageError, "unknown status option #{flag.inspect}"
      end
    end
    begin
      now = opts[:now] ? parse_time(opts[:now], "--now") : Time.now.utc
      ledger = load_ledger(opts[:ledger])
      report = status_report(ledger: ledger, track: opts[:track], now: now)
      write_json_atomic(opts[:out], report) if opts[:out]
      puts JSON.pretty_generate(report)
      0
    rescue UsageError => e
      warn "spinel-compat: status FAIL (input-validation) #{e.message}"
      2
    rescue Failure => e
      warn "spinel-compat: status FAIL #{e.message}"
      3
    end
  end

  def cmd_summary(argv)
    opts = {
      out: nil, markdown_out: nil, evidence_root: File.join(ROOT, ".tmp/summary"),
      ledger: File.join(ROOT, DEFAULT_LEDGER), track: nil,
      upstream_sha: nil, upstream_tag: nil, source_ref: nil, source_commit: nil,
      source_tree: nil, discover_result: nil, probe_result: nil, now: nil,
      run_url: nil, targets: TARGETS.join(",")
    }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--out" then opts[:out] = take_value(argv, flag)
      when "--markdown-out" then opts[:markdown_out] = take_value(argv, flag)
      when "--evidence-root" then opts[:evidence_root] = File.expand_path(take_value(argv, flag))
      when "--ledger" then opts[:ledger] = File.expand_path(take_value(argv, flag))
      when "--track" then opts[:track] = take_value(argv, flag)
      when "--upstream-sha" then opts[:upstream_sha] = take_value(argv, flag)
      when "--upstream-tag" then opts[:upstream_tag] = take_value(argv, flag)
      when "--source-ref" then opts[:source_ref] = take_value(argv, flag)
      when "--source-commit" then opts[:source_commit] = take_value(argv, flag)
      when "--source-tree" then opts[:source_tree] = take_value(argv, flag)
      when "--discover-result" then opts[:discover_result] = take_value(argv, flag)
      when "--probe-result" then opts[:probe_result] = take_value(argv, flag)
      when "--now" then opts[:now] = take_value(argv, flag)
      when "--run-url" then opts[:run_url] = take_value(argv, flag)
      when "--targets" then opts[:targets] = take_value(argv, flag)
      else raise UsageError, "unknown summary option #{flag.inspect}"
      end
    end
    raise UsageError, "--out is required" if opts[:out].nil? || opts[:out].empty?
    begin
      raise UsageError, "invalid track #{opts[:track].inspect}" unless TRACKS.include?(opts[:track])
      now = opts[:now] ? parse_time(opts[:now], "--now") : Time.now.utc
      targets = opts[:targets].split(",").map(&:strip).reject(&:empty?)
      observations = {}
      targets.each do |target|
        path = File.join(opts[:evidence_root], target, "observation.json")
        observations[target] = File.file?(path) ? read_json(path, "#{target} observation") : nil
      end
      discovery_failure = nil
      discovery_path = File.join(opts[:evidence_root], "discovery", "discovery.json")
      discovery_failure = read_json(discovery_path, "discovery") if File.file?(discovery_path)
      state = if opts[:discover_result].to_s != "success"
                if %w[failure].include?(opts[:discover_result].to_s)
                  { "status" => "FAIL", "classification" => "infrastructure_setup",
                    "reason" => "upstream/source discovery failed (infrastructure/setup)" }
                elsif %w[cancelled skipped].include?(opts[:discover_result].to_s)
                  { "status" => opts[:discover_result].to_s.upcase, "classification" => nil,
                    "reason" => "discovery job #{opts[:discover_result]}" }
                else
                  { "status" => "UNKNOWN", "classification" => "infrastructure_setup",
                    "reason" => "discovery job result unknown/missing: #{opts[:discover_result].inspect}" }
                end
              elsif opts[:probe_result].to_s == "cancelled"
                { "status" => "CANCELLED", "classification" => nil,
                  "reason" => "probe job cancelled (runner acquisition/capacity/timeout or user cancellation); not a test failure" }
              elsif opts[:probe_result].to_s == "skipped"
                { "status" => "SKIPPED", "classification" => nil,
                  "reason" => "probe job skipped" }
              else
                present = observations.values.compact
                if present.empty?
                  if opts[:probe_result].to_s == "failure"
                    { "status" => "UNKNOWN", "classification" => "infrastructure_setup",
                      "reason" => "probe job failed without a target observation artifact; inspect job logs" }
                  else
                    { "status" => "UNKNOWN", "classification" => "infrastructure_setup",
                      "reason" => "target observation artifacts missing" }
                  end
                else
                  statuses = present.map { |o| o["status"] }
                  if statuses.all?("PASS")
                    if present.size != targets.size
                      { "status" => "UNKNOWN", "classification" => "infrastructure_setup",
                        "reason" => "missing observation for target(s): #{(targets - observations.select { |_, v| v }.keys).join(', ')}" }
                    else
                      { "status" => "PASS", "classification" => nil, "reason" => nil }
                    end
                  elsif statuses.all?("SKIPPED")
                    { "status" => "SKIPPED", "classification" => nil,
                      "reason" => "all target checks skipped on current exact-tuple evidence" }
                  elsif statuses.include?("FAIL") || statuses.include?("TIMEOUT")
                    first_bad = present.find { |o| %w[FAIL TIMEOUT].include?(o["status"]) }
                    { "status" => first_bad["status"], "classification" => first_bad["classification"],
                      "reason" => "target #{first_bad['target']} #{first_bad['reason']}" }
                  elsif statuses.include?("CANCELLED")
                    { "status" => "CANCELLED", "classification" => nil, "reason" => "target cancelled" }
                  elsif statuses.all? { |s| %w[PASS SKIPPED].include?(s) }
                    { "status" => "PARTIAL", "classification" => nil,
                      "reason" => "some targets skipped on current evidence and others verified; not a full PASS" }
                  else
                    bad = present.find { |o| o["status"] != "PASS" }
                    { "status" => bad["status"] || "UNKNOWN", "classification" => bad["classification"],
                      "reason" => "target #{bad['target']} status #{bad['status'].inspect}" }
                  end
                end
              end
      ledger = load_ledger(opts[:ledger])
      ledger_status = status_report(ledger: ledger, track: opts[:track], now: now)
      track_status = ledger_status.dig("tracks", opts[:track]) || {}
      last = track_status["verified_at"] ?
        {
          "upstream_sha" => track_status["upstream_sha"],
          "upstream_tag" => track_status["upstream_tag"],
          "source_commit" => track_status["source_commit"],
          "source_ref" => track_status["source_ref"],
          "verified_at" => track_status["verified_at"],
          "stale" => track_status["stale"],
          "age_days" => track_status["age_days"]
        } : nil
      gap = last.nil? || (opts[:upstream_sha] && last["upstream_sha"] != opts[:upstream_sha])
      summary = {
        "schema" => SCHEMA_SUMMARY,
        "status" => state["status"],
        "classification" => state["classification"],
        "reason" => state["reason"],
        "generated_at" => now_iso(now),
        "track" => opts[:track],
        "upstream" => {
          "sha" => opts[:upstream_sha],
          "tag" => opts[:upstream_tag].to_s.empty? ? nil : opts[:upstream_tag]
        },
        "source" => {
          "ref" => opts[:source_ref],
          "commit" => opts[:source_commit],
          "tree" => opts[:source_tree]
        },
        "discover_result" => opts[:discover_result],
        "probe_result" => opts[:probe_result],
        "target_statuses" => targets.to_h do |target|
          obs = observations[target]
          [target, obs ? {
            "status" => obs["status"],
            "classification" => obs["classification"],
            "reason" => obs["reason"],
            "failure_summaries" => obs["failure_summaries"],
            "checks" => obs["checks"].is_a?(Hash) ? obs["checks"].transform_values { |v| v["status"] } : {}
          } : { "status" => "MISSING", "classification" => nil, "reason" => "artifact absent" }]
        end,
        "ledger" => {
          "status" => ledger_status["tracks"][opts[:track]],
          "last_known_verified" => last,
          "last_verified_stale" => last.nil? ? true : last["stale"],
          "gap_since_last_verified" => gap,
          "gap_note" => gap ? "Current upstream revision is not recorded as verified; no continuous compatibility is claimed." :
            "Current upstream revision matches the last recorded verified revision for this tuple/track."
        },
        "discovery_failure" => discovery_failure && discovery_failure["status"] == "FAIL" ? discovery_failure["failure"] : nil,
        "run_url" => opts[:run_url],
        "artifacts" => observations.transform_values { |v| v ? v.dig("logs_policy") : nil }
      }
      write_json_atomic(opts[:out], summary)
      markdown = summary_markdown(summary)
      File.write(opts[:markdown_out], markdown) if opts[:markdown_out]
      puts markdown
      exit_code = case summary["status"]
                  when "PASS", "SKIPPED", "CANCELLED", "PARTIAL" then 0
                  else 1
                  end
      exit_code
    rescue UsageError => e
      warn "spinel-compat: summary FAIL (input-validation) #{e.message}"
      2
    rescue Failure => e
      warn "spinel-compat: summary FAIL #{e.message}"
      3
    end
  end

  def summary_markdown(summary)
    lines = []
    lines << "## Spinel upstream compatibility — #{summary['track']} (#{summary['status']})"
    lines << ""
    lines << "- Upstream: `#{summary.dig('upstream', 'sha')}`#{summary.dig('upstream', 'tag') ? " (tag `#{summary.dig('upstream', 'tag')}`)" : ''}"
    lines << "- ruby-mcp source: `#{summary.dig('source', 'ref')}` @ `#{summary.dig('source', 'commit')}` (tree `#{summary.dig('source', 'tree')}`)"
    lines << "- Result: **#{summary['status']}**" \
             "#{summary['classification'] ? " — classification `#{summary['classification']}`" : ''}" \
             "#{summary['reason'] ? " — #{summary['reason']}" : ''}"
    lines << "- Discovery job: `#{summary['discover_result']}`; probe job: `#{summary['probe_result']}`"
    lines << ""
    lines << "| Target | Status | Classification | Notes |"
    lines << "| --- | --- | --- | --- |"
    summary["target_statuses"].each do |target, info|
      lines << "| #{target} | #{info['status']} | #{info['classification'] || '-'} | #{info['reason'].to_s.gsub('|', '\\|')} |"
    end
    lines << ""
    last = summary.dig("ledger", "last_known_verified")
    if last
      lines << "- Last known verified #{summary['track']} revision: `#{last['upstream_sha']}`" \
               "#{last['upstream_tag'] ? " (tag `#{last['upstream_tag']}`)" : ''}" \
               " at `#{last['verified_at']}`" \
               "#{last['stale'] ? ' — **STALE**' : ''}"
    else
      lines << "- Last known verified #{summary['track']} revision: **none recorded** in `docs/compatibility/last-known-verified.json`"
    end
    lines << "- Gap since last verified: **#{summary.dig('ledger', 'gap_since_last_verified') ? 'YES' : 'NO'}** — #{summary.dig('ledger', 'gap_note')}"
    if summary["status"] == "SKIPPED" || summary["target_statuses"].values.any? { |v| v["status"] == "SKIPPED" }
      lines << "- **Skipped checks are not new PASS results.** They reuse current exact-tuple ledger evidence; use `force_verify=true` to re-run."
    end
    lines << "- Advisory lane only: pinned Spinel gates remain authoritative; no pin, tag, release or package publication occurred."
    lines.join("\n") + "\n"
  end

  def cmd_standalone(argv)
    opts = { root: ROOT, spinel: nil, out_dir: nil, deadline: 30 }
    until argv.empty?
      flag = argv.shift
      case flag
      when "--root" then opts[:root] = File.expand_path(take_value(argv, flag))
      when "--spinel" then opts[:spinel] = take_value(argv, flag)
      when "--out-dir" then opts[:out_dir] = File.expand_path(take_value(argv, flag))
      when "--deadline" then opts[:deadline] = BoundedRun.parse_deadline(take_value(argv, flag), "--deadline", default: 30)
      else raise UsageError, "unknown standalone option #{flag.inspect}"
      end
    end
    begin
      raise UsageError, "--spinel is required" if opts[:spinel].to_s.empty?
      spinel = opts[:spinel]
      raise Failure, "spinel compiler not executable: #{spinel}" unless File.executable?(spinel) || !spinel.include?("/")
      Dir.mktmpdir("spinel-compat-standalone") do |tmp|
        bin = File.join(tmp, "stdio_server")
        compile = run_bounded([spinel, File.join(opts[:root], "examples/stdio_server.rb"),
                               "-I", File.join(opts[:root], "lib"), "-o", bin],
                              chdir: opts[:root], deadline: 300)
        unless compile["timed_out"] == false && command_ok?(compile) && File.executable?(bin)
          warn "spinel-compat: standalone COMPILE-FAIL"
          warn sanitized_text(compile["stdout"].to_s, repo: opts[:root])
          warn sanitized_text(compile["stderr"].to_s, repo: opts[:root])
          return 1
        end
        session_src = File.join(opts[:root], "examples/stdio_server/session.jsonl")
        session = File.join(tmp, "session.jsonl")
        FileUtils.cp(session_src, session)
        run_dir = File.join(tmp, "run")
        empty_path = File.join(tmp, "empty-path")
        home = File.join(tmp, "home")
        FileUtils.mkdir_p([run_dir, empty_path, home])
        stdout_path = File.join(tmp, "responses.jsonl")
        stderr_path = File.join(tmp, "stderr.log")
        pid = Process.spawn(
          { "PATH" => empty_path, "HOME" => home },
          bin,
          in: session, out: stdout_path, err: stderr_path,
          chdir: run_dir, pgroup: true, unsetenv_others: true
        )
        timed_out = false
        watcher = Thread.new do
          sleep opts[:deadline]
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
        if timed_out && status.signaled?
          warn "spinel-compat: standalone RUN-TIMEOUT (#{opts[:deadline]}s)"
          return 1
        end
        unless status.success?
          warn "spinel-compat: standalone FAIL (exit #{status.exitstatus || status.termsig})"
          warn sanitized_text(File.read(stderr_path), repo: opts[:root]) if File.file?(stderr_path)
          return 1
        end
        if File.file?(stderr_path) && !File.read(stderr_path).empty?
          warn "spinel-compat: standalone FAIL (wrote stderr)"
          return 1
        end
        verify = run_bounded([RbConfig.ruby, File.join(opts[:root], "tools/verify_session.rb"),
                              "--profile", "product", session, stdout_path],
                             chdir: Dir.tmpdir, deadline: 30)
        unless command_ok?(verify)
          warn "spinel-compat: standalone FAIL (semantic verifier rejected output)"
          warn sanitized_text(verify["stdout"].to_s, repo: opts[:root])
          warn sanitized_text(verify["stderr"].to_s, repo: opts[:root])
          return 1
        end
        puts "spinel-compat: standalone PASS (env -i, empty PATH, outside checkout, no CRuby on PATH)"
        if opts[:out_dir]
          FileUtils.mkdir_p(opts[:out_dir])
          FileUtils.cp(stdout_path, File.join(opts[:out_dir], "standalone-responses.jsonl"))
          File.write(File.join(opts[:out_dir], "standalone.log"),
                     sanitized_text("standalone PASS\n#{verify['stdout']}", repo: opts[:root]))
        end
        0
      end
    rescue UsageError => e
      warn "spinel-compat: standalone FAIL (input-validation) #{e.message}"
      2
    rescue Failure => e
      warn "spinel-compat: standalone FAIL #{e.message}"
      3
    end
  end

  def self_test
    # Pure-function self-test; full integration controls live in
    # test/cruby_only/spinel_compatibility_test.rb.
    ok = 0
    bad = 0
    report = lambda do |label, condition|
      puts format("  %s %s", condition ? "ok  " : "FAIL", label)
      condition ? ok += 1 : bad += 1
    end
    report.call("sanitize redacts home and tokens",
                begin
                  text = sanitized_text("#{ENV['HOME']}/work ghp_#{'a' * 24} Bearer abc.def")
                  !text.include?(ENV["HOME"].to_s) && text.include?("[REDACTED_TOKEN]") &&
                    text.include?("Bearer [REDACTED]")
                end)
    report.call("bounded log truncates and reports counters",
                begin
                  b = bounded_log("x" * 400, max_bytes: 100)
                  b["truncated"] && b["bytes_original"] == 400 && b["bytes_kept"] <= 200
                end)
    report.call("canonical json is key-order independent",
                canonical_json({ "b" => 1, "a" => 2 }) == canonical_json({ "a" => 2, "b" => 1 }))
    report.call("ledger fixture validity checks pass",
                begin
                  l = empty_ledger
                  l["schema"] == SCHEMA_LEDGER && l.dig("policy", "stable_max_age_days") == 30
                end)
    report.call("input validation rejects unsafe refs",
                begin
                  validate_source_ref!("main")
                  begin
                    validate_source_ref!("--upload-pack=evil")
                    false
                  rescue UsageError
                    true
                  end
                end)
    puts "spinel_compat self-test: #{ok} ok / #{bad} bad"
    bad.zero?
  rescue StandardError => e
    warn "spinel_compat self-test failed: #{e.class}: #{e.message}"
    false
  end

  def main(argv)
    argv = argv.dup
    return self_test ? 0 : 1 if argv.first == "--self-test"
    command = argv.shift
    raise UsageError, "usage: spinel_compat.rb <discover|decide|record|summary|update-ledger|status|standalone|--self-test> [options]" if command.nil?
    case command
    when "discover" then cmd_discover(argv)
    when "decide" then cmd_decide(argv)
    when "record" then cmd_record(argv)
    when "summary" then cmd_summary(argv)
    when "update-ledger" then cmd_update_ledger(argv)
    when "status" then cmd_status(argv)
    when "standalone" then cmd_standalone(argv)
    else raise UsageError, "unknown command #{command.inspect}"
    end
  rescue UsageError => e
    warn "spinel-compat: usage error: #{e.message}"
    2
  end
end

exit(SpinelCompat.main(ARGV)) if $PROGRAM_NAME == __FILE__
