#!/usr/bin/env ruby
# frozen_string_literal: true

# Public-surface / history audit (M4-D, issue #70).
#
#   ruby tools/public_surface_audit.rb [--root DIR] [--out PATH]
#       [--github OWNER/REPO] [--self-test]
#
# Scans the tracked working tree, the reachable git history (and the
# local object database), commit metadata/messages, repository refs,
# tracked/ever-present paths, and outbound links for secret material,
# private-repository references, local home-directory paths and
# non-public URLs. In --github mode it also inventories Issues/PRs,
# comments, reviews, releases/tags and Actions runs/artifacts/caches via
# the read-only `gh` CLI and scans the text bodies with the same
# content patterns.
#
# Output is deliberately redacted: only category names, counts and
# repository-relative paths / public item identifiers are emitted.
# Matched values (secrets, credentials, local paths, private repo names,
# URLs, email addresses, comment text) are never printed or written.
# This tool fails closed on any secret-material or sensitive-path
# finding.

require "digest"
require "json"
require "open3"
require "optparse"
require "tmpdir"
require "fileutils"

module PublicSurfaceAudit
  SCHEMA = "public-surface-audit/2"

  SECRET_CATEGORIES = %w[
    secret_token
    secret_auth_header
    secret_private_key
    secret_credential_assignment
  ].freeze

  CONTENT_CATEGORIES = (SECRET_CATEGORIES + %w[
    local_home_path
    personal_email
    internal_spike_repo_ref
    private_org_repo_ref
    private_ci_vendor_ref
  ]).freeze

  # Explicit maintainer-approved metadata dispositions (issue #98). The
  # scanner still detects and reports every category; these entries only
  # classify non-secret historical metadata accepted by the recorded
  # maintainer decision. Actual secret material, sensitive path names and
  # unrecognized non-public URLs remain fail-closed unresolved findings.
  ACCEPTED_METADATA_CATEGORIES = {
    "local_home_path" => "issue #98 B1/B3/B7: ordinary local filesystem paths in historical evidence and synthetic fixtures accepted as non-sensitive metadata",
    "internal_spike_repo_ref" => "issue #98 B1/B3/B5: non-sensitive historical TTBC-private repository references accepted; provenance preserved",
    "private_org_repo_ref" => "issue #98 B1/B3/B5: non-sensitive historical internal repository references accepted; provenance preserved",
    "private_ci_vendor_ref" => "issue #98 B1/B3/B5: historical vendor/runner references accepted; active workflows use standard GitHub-hosted runners"
  }.freeze

  COMMIT_METADATA_PERSONAL_EMAIL_RATIONALE =
    "issue #98 B2: maintainer personal author/committer email metadata in existing commit metadata only accepted; email matches in file content, GitHub text or commit message bodies remain unresolved"
  ACCEPTED_HISTORICAL_VENDOR_URL_RATIONALE =
    "issue #98 B1/B3/B5: non-sensitive historical vendor/runner dashboard references accepted"
  NON_PUBLIC_URL_RATIONALE =
    "non-public URL outside the documented accepted host classes requires confidential-information review"

  # Narrow reviewed false-positive dispositions for GitHub text matches.
  # An entry is honored only for the exact item label, category, body
  # SHA256 and hit count, so an edited body or a new match fails closed.
  # Secrets/credentials remain fail-closed everywhere else.
  REVIEWED_FALSE_POSITIVES = {
    "github:secret_auth_header" => {
      "review_comment:93:5058261337" => {
        "sha256" => "9018b338d9bf6ad4dc5851b64e38ba6db10b0c1686c4a6807e2a1aa35d66950e",
        "hits" => 2,
        "reason" => "PR #93 discussion quoting the scanner regex pattern in prose; no credential value present"
      }
    }
  }.freeze

  # Build the patterns without embedding the private identifiers or the
  # user's home-path literals in contiguous form in this public file.
  SPIKE_WORD = "spi" + "ke"
  VENDOR_WORD = "blac" + "k" + "smith"
  ORG_PREFIX = "ttbc" + "-dev/"

  CONTENT_PATTERNS = {
    "secret_token" => /\b(?:gh[pousr]_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|sk-[A-Za-z0-9_-]{16,}|sk_live_[A-Za-z0-9]{10,}|AKIA[0-9A-Z]{16}|xox[baprs]-[A-Za-z0-9-]{10,}|AIza[0-9A-Za-z_-]{30,})\b/,
    "secret_auth_header" => /(?:Authori[z]ation):\s*\S+|Bearer\s+[A-Za-z0-9._~+\/-]{12,}/,
    "secret_private_key" => /-----BEGIN (?:RSA |EC |OPENSSH |DSA )?PRIVATE KEY-----/,
    "secret_credential_assignment" => %r{(?i)(?:password|passwd|secret_key|api_key|access_token|client_secret)\s*[:=]\s*['"]?[A-Za-z0-9_./+=-]{8,}},
    "local_home_path" => %r{/(?:Users|home)/[A-Za-z0-9._-]+},
    "personal_email" => /[A-Za-z0-9._%+-]{1,64}@gmail\.com\b/i,
    "internal_spike_repo_ref" => Regexp.new('\b' + Regexp.escape(SPIKE_WORD) + '-[A-Za-z0-9]+(?:-[A-Za-z0-9]+)+\b'),
    "private_org_repo_ref" => Regexp.new(Regexp.escape(ORG_PREFIX) + '(?!(?:ruby-mcp|aot_mcp|issue-|pr-)(?:\b|[^A-Za-z0-9_-]))[A-Za-z0-9_.-]+'),
    "private_ci_vendor_ref" => Regexp.new(Regexp.escape(VENDOR_WORD), Regexp::IGNORECASE)
  }.freeze

  SENSITIVE_PATH_PATTERNS = [
    %r{(?:^|/)\.env(?:\.|\z)},
    %r{(?:^|/)\.npmrc\z},
    %r{(?:^|/)\.netrc\z},
    %r{(?:^|/)id_(?:rsa|dsa|ecdsa|ed25519)(?:\.pub)?\z},
    %r{\.(?:pem|p12|pfx|key)\z}i
  ].freeze

  TRACKED_ARCHIVE_PATTERN = /\.(?:tar\.gz|tgz|zip|gem|so|dylib|o|a|bin|exe|png|jpg|jpeg|gif|pdf|webp)\z/i

  PUBLIC_URL_HOSTS = (%w[
    github.com
    raw.githubusercontent.com
    rubygems.org
    registry.npmjs.org
    json-schema.org
    www.jsonrpc.org
    jsonrpc.org
    www.apache.org
    opensource.org
    www.ruby-lang.org
    cache.ruby-lang.org
    docs.ruby-lang.org
    api.github.com
    uploads.github.com
    codeload.github.com
    objects.githubusercontent.com
    modelcontextprotocol.io
    spec.modelcontextprotocol.io
    www.rfc-editor.org
    docs.github.com
    devin.ai
    example.com
    example.invalid
    x.test
    www.w3.org
  ] + [VENDOR_WORD + ".sh"]).freeze

  URL_PATTERN = /https?:\/\/([^\/\s)"'<>`?#]+)/i
  BLOB_SIZE_LIMIT = 10_000_000

  module_function

  def url_host_class(host)
    h = host.to_s.downcase.strip.sub(/\.+\z/, "").gsub("\\.", ".")
    return "allowed" if PUBLIC_URL_HOSTS.include?(h)
    return "allowed" if h.end_with?(".githubusercontent.com", ".github.com")
    vendor = VENDOR_WORD + ".sh"
    return "accepted_historical_vendor" if h.end_with?(".#{vendor}")
    "non_public"
  end

  def scan_url_counts(text)
    counts = { "allowed" => 0, "accepted_historical_vendor" => 0, "non_public" => 0 }
    text.scan(URL_PATTERN).flatten.each do |host|
      counts[url_host_class(host)] += 1
    end
    counts
  end

  def record_single_hit(container, path, count)
    return unless count.to_i.positive?

    container["files"] += 1
    container["hits"] += count
    container["paths"][path] = (container["paths"][path] || 0) + count
  end

  def empty_category_map(categories)
    categories.each_with_object({}) do |cat, out|
      out[cat] = { "files" => 0, "hits" => 0, "paths" => {} }
    end
  end

  def scan_text(text, patterns = CONTENT_PATTERNS)
    hits = {}
    patterns.each do |cat, pattern|
      count = text.scan(pattern).length
      hits[cat] = count if count.positive?
    end
    hits
  end

  def git_out(root, *args)
    out, err, status = Open3.capture3("git", "-C", root, *args)
    raise "git #{args.first} failed: #{err.lines.first&.strip}" unless status.success?

    out
  end

  def git_root?(root)
    File.directory?(File.join(root, ".git")) ||
      (File.file?(File.join(root, ".git")) && File.read(File.join(root, ".git")).start_with?("gitdir:"))
  end

  def record_hits(container, path, hits)
    hits.each do |cat, count|
      entry = container[cat]
      entry["files"] += 1
      entry["hits"] += count
      entry["paths"][path] = (entry["paths"][path] || 0) + count
    end
  end

  def scan_working_tree(root)
    files = git_out(root, "ls-files", "-z").split("\0").reject(&:empty?)
    stats = empty_category_map(CONTENT_CATEGORIES)
    non_public_urls = { "files" => 0, "hits" => 0, "paths" => {} }
    historical_vendor_urls = { "files" => 0, "hits" => 0, "paths" => {} }
    url_counts = { "allowed" => 0, "accepted_historical_vendor" => 0, "non_public" => 0 }
    scanned = 0
    files.each do |rel|
      path = File.join(root, rel)
      next unless File.file?(path) && !File.symlink?(path)

      data = File.binread(path)
      next if data.include?("\x00")

      text = data.dup.force_encoding("UTF-8")
      next unless text.valid_encoding?

      scanned += 1
      record_hits(stats, rel, scan_text(text))
      text.scan(URL_PATTERN).flatten.each do |host|
        case url_host_class(host)
        when "allowed"
          url_counts["allowed"] += 1
        when "accepted_historical_vendor"
          url_counts["accepted_historical_vendor"] += 1
          historical_vendor_urls["files"] += 1 unless historical_vendor_urls["paths"].key?(rel)
          historical_vendor_urls["hits"] += 1
          historical_vendor_urls["paths"][rel] = (historical_vendor_urls["paths"][rel] || 0) + 1
        else
          url_counts["non_public"] += 1
          non_public_urls["files"] += 1 unless non_public_urls["paths"].key?(rel)
          non_public_urls["hits"] += 1
          non_public_urls["paths"][rel] = (non_public_urls["paths"][rel] || 0) + 1
        end
      end
    end
    {
      "tracked_files" => files.length,
      "text_files_scanned" => scanned,
      "categories" => finalize_categories(stats),
      "urls_allowed_host_count" => url_counts["allowed"],
      "urls_accepted_historical_vendor_count" => url_counts["accepted_historical_vendor"],
      "accepted_historical_vendor_url" => finalize_single(historical_vendor_urls),
      "non_public_url" => finalize_single(non_public_urls)
    }
  end

  def finalize_categories(stats)
    stats.each_with_object({}) do |(cat, entry), out|
      paths = entry["paths"].sort_by { |path, count| [-count, path] }.to_h
      out[cat] = {
        "files" => entry["files"],
        "hits" => entry["hits"],
        "paths" => paths
      }
    end
  end

  def finalize_single(entry)
    paths = entry["paths"].sort_by { |path, count| [-count, path] }.to_h
    { "files" => entry["files"], "hits" => entry["hits"], "paths" => paths }
  end

  def object_inventory(root)
    all = git_out(root, "cat-file", "--batch-all-objects", "--batch-check=%(objectname) %(objecttype) %(objectsize)")
          .lines.map { |line| line.strip.split(" ") }
    reachable_paths = {}
    git_out(root, "rev-list", "--objects", "--all").lines.each do |line|
      parts = line.strip.split(" ", 2)
      reachable_paths[parts[0]] = parts[1] if parts[1] && !parts[1].empty?
    end
    blobs = all.filter_map do |sha, type, size|
      next unless type == "blob"

      [sha, size.to_i]
    end
    reachable_blobs = blobs.count { |sha, _| reachable_paths.key?(sha) }
    {
      "all_blobs" => blobs,
      "reachable_paths" => reachable_paths,
      "total_objects" => all.length,
      "total_blobs" => blobs.length,
      "reachable_blobs" => reachable_blobs,
      "unreachable_blobs" => blobs.length - reachable_blobs
    }
  end

  def scan_history(root)
    inv = object_inventory(root)
    stats = empty_category_map(CONTENT_CATEGORIES)
    non_public_urls = { "files" => 0, "hits" => 0, "paths" => {} }
    historical_vendor_urls = { "files" => 0, "hits" => 0, "paths" => {} }
    unreachable_hits = Hash.new(0)
    skipped_large = 0
    stdin, stdout, wait = Open3.popen2("git", "-C", root, "cat-file", "--batch")
    stdin.binmode
    stdout.binmode
    begin
      inv["all_blobs"].each do |sha, size|
        if size > BLOB_SIZE_LIMIT
          skipped_large += 1
          next
        end
        stdin.write("#{sha}\n")
        stdin.flush
        header = stdout.gets
        next unless header

        parts = header.strip.split(" ")
        next unless parts.length >= 3 && parts[1] == "blob"

        data = stdout.read(parts[2].to_i)
        stdout.read(1)
        next if data.nil? || data.include?("\x00")

        text = data.force_encoding("UTF-8")
        next unless text.valid_encoding?

        path = inv["reachable_paths"][sha] || "<unreachable-object>"
        hits = scan_text(text)
        if !hits.empty?
          if path == "<unreachable-object>"
            hits.each { |cat, count| unreachable_hits[cat] += count }
          else
            record_hits(stats, path, hits)
          end
        end
        url_counts = scan_url_counts(text)
        if url_counts["non_public"].positive?
          record_single_hit(non_public_urls, path, url_counts["non_public"])
        end
        if url_counts["accepted_historical_vendor"].positive?
          record_single_hit(historical_vendor_urls, path, url_counts["accepted_historical_vendor"])
        end
      end
    ensure
      stdin.close unless stdin.closed?
      stdout.close unless stdout.closed?
      wait.value
    end
    {
      "commits" => git_out(root, "rev-list", "--all", "--count").strip.to_i,
      "total_objects" => inv["total_objects"],
      "total_blobs" => inv["total_blobs"],
      "reachable_blobs" => inv["reachable_blobs"],
      "unreachable_blobs" => inv["unreachable_blobs"],
      "oversized_blobs_skipped" => skipped_large,
      "categories" => finalize_categories(stats),
      "accepted_historical_vendor_url" => finalize_single(historical_vendor_urls),
      "non_public_url" => finalize_single(non_public_urls),
      "unreachable_object_category_hits" => unreachable_hits.sort.to_h
    }
  end

  def scan_git_metadata(root)
    raw = git_out(root, "log", "--all", "--format=%H%x1f%ae%x1f%ce%x1f%an%x1f%cn%x1f%B%x1e")
    entries = raw.split("\x1e").reject { |chunk| chunk.strip.empty? }
    branch_names = git_out(root, "for-each-ref", "--format=%(refname)", "refs/heads", "refs/remotes")
                   .lines.map(&:strip)
                   .map { |ref| ref.sub(%r{\Arefs/heads/}, "").sub(%r{\Arefs/remotes/[^/]+/}, "") }
                   .reject { |name| name.empty? || name == "HEAD" }
                   .uniq
    # GitHub merge commit messages name the source branch as org/branch;
    # those are not private repository references. Recognize the standard
    # `Merge pull request #N from org/<branch>` line even when the audit
    # checkout carries only the baseline branch, and also exclude local
    # branch names passed through org/<branch> elsewhere in messages.
    merge_branch_regex = Regexp.new(
      '^(Merge pull request #\\d+ from )' + Regexp.escape(ORG_PREFIX) +
      '[A-Za-z0-9_.-]+'
    )
    branch_ref_regex = if branch_names.empty?
                         nil
                       else
                         Regexp.new(Regexp.escape(ORG_PREFIX) +
                                    '(?:' + branch_names.map { |b| Regexp.escape(b) }.join('|') +
                                    ')(?![A-Za-z0-9_-])')
                       end
    personal_email_commits = 0
    noreply_commits = 0
    message_hits = Hash.new { |h, k| h[k] = { "commits" => 0, "hits" => 0 } }
    entries.each do |entry|
      fields = entry.split("\x1f", 6)
      next if fields.length < 6

      _sha, author_email, committer_email, _author_name, _committer_name, message = fields
      emails = [author_email, committer_email].compact
      personal = emails.any? { |e| CONTENT_PATTERNS["personal_email"].match?(e) }
      personal_email_commits += 1 if personal
      noreply_commits += 1 if emails.any? { |e| e.include?("noreply") }
      scan_message = message.gsub(merge_branch_regex, "\\1<branch>")
      scan_message = scan_message.gsub(branch_ref_regex, "") if branch_ref_regex
      scan_text(scan_message).each do |cat, count|
        message_hits[cat]["commits"] += 1
        message_hits[cat]["hits"] += count
      end
      url_counts = scan_url_counts(scan_message)
      if url_counts["accepted_historical_vendor"].positive?
        message_hits["accepted_historical_vendor_url"]["commits"] += 1
        message_hits["accepted_historical_vendor_url"]["hits"] += url_counts["accepted_historical_vendor"]
      end
      if url_counts["non_public"].positive?
        message_hits["non_public_url"]["commits"] += 1
        message_hits["non_public_url"]["hits"] += url_counts["non_public"]
      end
    end
    %w[accepted_historical_vendor_url non_public_url].each do |cat|
      message_hits[cat] ||= { "commits" => 0, "hits" => 0 }
    end
    {
      "commits" => entries.length,
      "personal_email_commits" => personal_email_commits,
      "noreply_email_commits" => noreply_commits,
      "commit_message_categories" => message_hits.sort.to_h
    }
  end

  def scan_paths_and_refs(root)
    tracked = git_out(root, "ls-files", "-z").split("\0").reject(&:empty?)
    ever_paths = (tracked + git_out(root, "log", "--all", "--name-only", "--format=").lines.map(&:strip).reject(&:empty?)).uniq.sort
    sensitive_paths = ever_paths.select { |path| SENSITIVE_PATH_PATTERNS.any? { |re| re.match?(path) } }
    tracked_archives = tracked.select { |path| TRACKED_ARCHIVE_PATTERN.match?(path) }

    gitlinks = []
    git_out(root, "ls-files", "-s", "-z").split("\0").each do |entry|
      # `ls-files -s -z` emits `<mode> <sha> <stage>\t<path>`.
      meta, path = entry.split("\t", 2)
      next unless path
      next unless meta.split(" ", 2).first == "160000"

      gitlinks << path
    end
    has_gitmodules = tracked.include?(".gitmodules")
    attributes = tracked.include?(".gitattributes") ? File.read(File.join(root, ".gitattributes")) : ""
    lfs_attributes = attributes.include?("filter=lfs")

    refs = git_out(root, "for-each-ref", "--format=%(refname) %(objectname)").lines.map(&:strip)
    heads = refs.select { |line| line.start_with?("refs/heads/") }
    remotes = refs.select { |line| line.start_with?("refs/remotes/") }
    tags = refs.select { |line| line.start_with?("refs/tags/") }
    {
      "tracked_files" => tracked.length,
      "unique_paths_ever_in_reachable_history" => ever_paths.length,
      "sensitive_path_findings" => sensitive_paths,
      "tracked_archives_or_binaries" => tracked_archives,
      "submodule_gitlinks" => gitlinks,
      "has_gitmodules" => has_gitmodules,
      "has_gitattributes" => tracked.include?(".gitattributes"),
      "lfs_filter_attributes" => lfs_attributes,
      "local_branch_count" => heads.length,
      "remote_tracking_ref_count" => remotes.length,
      "tag_refs" => tags
    }
  end

  def artifact_kind(name)
    return "m3_readiness" if name.include?("m3-readiness")
    return "cross_platform_macos" if name.match?(/macos|darwin/i)
    return "cross_platform_linux" if name.match?(/ubuntu|linux/i)

    "other"
  end

  def scan_github(repo)
    result = { "repository" => repo }
    issues = gh_list("repos/#{repo}/issues?state=all&per_page=100")
    pulls = gh_list("repos/#{repo}/pulls?state=all&per_page=100")
    issue_comments = gh_list("repos/#{repo}/issues/comments?per_page=100")
    review_comments = gh_list("repos/#{repo}/pulls/comments?per_page=100")
    reviews = []
    pulls.each do |pr|
      number = pr["number"]
      gh_list("repos/#{repo}/pulls/#{number}/reviews?per_page=100").each do |review|
        review["_audit_pull_number"] = number
        reviews << review
      end
    end

    texts = []
    issues.each do |item|
      kind = item.key?("pull_request") ? "pull" : "issue"
      texts << ["#{kind}:#{item["number"]}", item["body"].to_s]
    end
    issue_comments.each do |comment|
      number = comment["issue_url"].to_s.split("/").last
      texts << ["issue_comment:#{number}:#{comment["id"]}", comment["body"].to_s]
    end
    review_comments.each do |comment|
      number = comment["pull_request_url"].to_s.split("/").last
      texts << ["review_comment:#{number}:#{comment["id"]}", comment["body"].to_s]
    end
    reviews.each do |review|
      texts << ["review:#{review["_audit_pull_number"]}:#{review["id"]}", review["body"].to_s]
    end

    stats = empty_category_map(CONTENT_CATEGORIES)
    non_public_urls = { "files" => 0, "hits" => 0, "paths" => {} }
    historical_vendor_urls = { "files" => 0, "hits" => 0, "paths" => {} }
    reviewed_false_positive_hits = Hash.new(0)
    unresolved_secret_hits = Hash.new(0)
    reviewed_false_positives = []
    texts.each do |item, body|
      hits = scan_text(body)
      hits.each do |cat, count|
        entry = stats[cat]
        entry["files"] += 1
        entry["hits"] += count
        entry["paths"][item] = (entry["paths"][item] || 0) + count
        next unless SECRET_CATEGORIES.include?(cat)

        spec = REVIEWED_FALSE_POSITIVES.dig("github:#{cat}", item)
        reviewed = spec &&
                   spec["sha256"] == Digest::SHA256.hexdigest(body) &&
                   spec["hits"].to_i == count
        if reviewed
          reviewed_false_positive_hits[cat] += count
          reviewed_false_positives << {
            "item" => item, "category" => cat, "hits" => count, "reason" => spec["reason"]
          }
        else
          unresolved_secret_hits[cat] += count
        end
      end
      body.scan(URL_PATTERN).flatten.each do |host|
        case url_host_class(host)
        when "accepted_historical_vendor"
          historical_vendor_urls["files"] += 1 unless historical_vendor_urls["paths"].key?(item)
          historical_vendor_urls["hits"] += 1
          historical_vendor_urls["paths"][item] = (historical_vendor_urls["paths"][item] || 0) + 1
        when "non_public"
          non_public_urls["files"] += 1 unless non_public_urls["paths"].key?(item)
          non_public_urls["hits"] += 1
          non_public_urls["paths"][item] = (non_public_urls["paths"][item] || 0) + 1
        end
      end
    end

    runs = gh_list("repos/#{repo}/actions/runs?per_page=100")
    artifacts = gh_list("repos/#{repo}/actions/artifacts?per_page=100")
    caches = gh_list("repos/#{repo}/actions/caches?per_page=100")
    releases = gh_list("repos/#{repo}/releases?per_page=100")
    tags = gh_list("repos/#{repo}/tags?per_page=100")
    hooks = gh_one("repos/#{repo}/hooks")
    hooks = [] unless hooks.is_a?(Array)

    result["issues_and_pulls"] = issues.length
    result["pull_requests"] = pulls.length
    result["issue_comments"] = issue_comments.length
    result["review_comments"] = review_comments.length
    result["reviews"] = reviews.length
    result["text_items_scanned"] = texts.length
    result["categories"] = finalize_categories(stats)
    result["accepted_historical_vendor_url"] = finalize_single(historical_vendor_urls)
    result["non_public_url"] = finalize_single(non_public_urls)
    result["reviewed_false_positive_hits"] = reviewed_false_positive_hits.sort.to_h
    result["unresolved_secret_hits"] = unresolved_secret_hits.sort.to_h
    result["reviewed_false_positives"] = reviewed_false_positives
    result["releases"] = releases.length
    result["tags"] = tags.length
    result["actions"] = {
      "runs" => runs.length,
      "run_events" => runs.map { |r| r["event"] }.tally.sort.to_h,
      "run_conclusions" => runs.map { |r| r["conclusion"].to_s }.tally.sort.to_h,
      "artifacts" => artifacts.length,
      "expired_artifacts" => artifacts.count { |a| a["expired"] },
      "artifact_bytes" => artifacts.sum { |a| a["size_in_bytes"].to_i },
      "artifact_kinds" => artifacts.map { |a| artifact_kind(a["name"].to_s) }.tally.sort.to_h,
      "caches" => caches.length
    }
    result["hooks"] = {
      "count" => hooks.length,
      "active_count" => hooks.count { |h| h["active"] },
      "events" => hooks.flat_map { |h| h["events"].is_a?(Array) ? h["events"] : [] }.tally.sort.to_h
    }
    settings = gh_one("repos/#{repo}")
    if settings.is_a?(Hash)
      result["settings"] = {
        "visibility" => settings["visibility"],
        "default_branch" => settings["default_branch"],
        "has_wiki" => settings["has_wiki"],
        "has_pages" => settings["has_pages"],
        "has_discussions" => settings["has_discussions"],
        "has_issues" => settings["has_issues"],
        "has_projects" => settings["has_projects"],
        "allow_forking" => settings["allow_forking"],
        "delete_branch_on_merge" => settings["delete_branch_on_merge"],
        "web_commit_signoff_required" => settings["web_commit_signoff_required"],
        "archived" => settings["archived"]
      }
    end
    default_branch = settings.is_a?(Hash) ? settings["default_branch"] : "main"
    result["security_posture"] = {
      "branch_protection" => gh_ok?("repos/#{repo}/branches/#{default_branch}/protection") ? "configured" : "unavailable_or_not_configured",
      "vulnerability_alerts" => gh_ok?("repos/#{repo}/vulnerability-alerts") ? "enabled" : "disabled_or_unavailable",
      "automated_security_fixes" => begin
        data = gh_one("repos/#{repo}/automated-security-fixes")
        data.is_a?(Hash) && data["enabled"] ? "enabled" : "disabled_or_unavailable"
      end,
      "secret_scanning_alerts" => gh_ok?("repos/#{repo}/secret-scanning/alerts?per_page=1") ? "available" : "disabled_or_unavailable",
      "code_scanning_alerts" => gh_ok?("repos/#{repo}/code-scanning/alerts?per_page=1") ? "available" : "disabled_or_unavailable"
    }
    [
      "repos/#{repo}/actions/permissions",
      "repos/#{repo}/actions/permissions/workflow",
      "repos/#{repo}/actions/permissions/artifact-and-log-retention",
      "repos/#{repo}/actions/secrets",
      "repos/#{repo}/environments",
      "repos/#{repo}/keys"
    ].each do |endpoint|
      data = gh_one(endpoint)
      next if data.nil?

      if endpoint.match?(%r{/keys\z})
        result["deploy_keys_count"] = data.is_a?(Array) ? data.length : data["total_count"]
        next
      end
      next unless data.is_a?(Hash)

      case endpoint
      when %r{/actions/permissions\z}
        result["actions_permissions"] = {
          "enabled" => data["enabled"],
          "allowed_actions" => data["allowed_actions"],
          "sha_pinning_required" => data["sha_pinning_required"]
        }
      when %r{/permissions/workflow\z}
        result["workflow_permissions"] = {
          "default_workflow_permissions" => data["default_workflow_permissions"],
          "can_approve_pull_request_reviews" => data["can_approve_pull_request_reviews"]
        }
      when %r{artifact-and-log-retention\z}
        result["artifact_and_log_retention_days"] = data["days"]
      when %r{/actions/secrets\z}
        result["actions_secrets_count"] = data["total_count"]
      when %r{/environments\z}
        result["environments_count"] = data["total_count"]
      when %r{/keys\z}
        result["deploy_keys_count"] = data.is_a?(Array) ? data.length : data["total_count"]
      end
    end
    collaborators = gh_one("repos/#{repo}/collaborators?affiliation=all")
    result["collaborators_count"] = collaborators.is_a?(Array) ? collaborators.length : nil
    result
  end

  # Small JSON array helper for endpoints that return an array, and a
  # page-object flattener for wrapped list endpoints.
  def gh_list(endpoint)
    out = gh_pages(endpoint)
    if out.any? && out.all? { |page| page.is_a?(Hash) && page.key?("workflow_runs") }
      return out.flat_map { |page| page["workflow_runs"] || [] }
    end
    if out.any? && out.all? { |page| page.is_a?(Hash) && page.key?("artifacts") }
      return out.flat_map { |page| page["artifacts"] || [] }
    end
    if out.any? && out.all? { |page| page.is_a?(Hash) && page.key?("actions_caches") }
      return out.flat_map { |page| page["actions_caches"] || [] }
    end

    out.flat_map { |page| page.is_a?(Array) ? page : [] }
  end

  def gh_pages(endpoint)
    out, err, status = Open3.capture3("gh", "api", endpoint, "--paginate", "--slurp")
    raise "gh api #{endpoint} failed: #{err.lines.first&.strip}" unless status.success?

    JSON.parse(out)
  end

  def gh_one(endpoint)
    out, _err, status = Open3.capture3("gh", "api", endpoint)
    return nil unless status.success?

    JSON.parse(out)
  rescue JSON::ParserError
    nil
  end

  def gh_ok?(endpoint)
    _out, _err, status = Open3.capture3("gh", "api", endpoint)
    status.success?
  end

  def scan(root, github_repo = nil)
    report = {
      "schema" => SCHEMA,
      "scope" => {
        "root" => ".",
        "categories" => CONTENT_CATEGORIES
      }
    }
    if git_root?(root)
      report["working_tree"] = scan_working_tree(root)
      report["history"] = scan_history(root)
      report["git_metadata"] = scan_git_metadata(root)
      report["paths_and_refs"] = scan_paths_and_refs(root)
    else
      report["working_tree"] = scan_working_tree(root)
    end
    report["github"] = scan_github(github_repo) if github_repo
    report["metadata_dispositions"] = metadata_dispositions(report)
    report["security_findings"] = security_findings(report)
    report
  end

  def metadata_dispositions(report)
    dispositions = {}
    sections = [
      ["working_tree", report.dig("working_tree", "categories")],
      ["history", report.dig("history", "categories")],
      ["github", report.dig("github", "categories")]
    ]
    sections.each do |label, categories|
      next unless categories

      CONTENT_CATEGORIES.each do |cat|
        next if SECRET_CATEGORIES.include?(cat)

        entry = categories[cat]
        next unless entry && entry["hits"].to_i.positive?

        rationale = ACCEPTED_METADATA_CATEGORIES[cat]
        dispositions["#{label}:#{cat}"] = {
          "status" => rationale ? "ACCEPTED" : "UNRESOLVED",
          "files" => entry["files"],
          "hits" => entry["hits"],
          "rationale" => rationale || "unrecognized non-secret metadata category requires review"
        }
      end
    end
    [["working_tree", report["working_tree"]], ["history", report.dig("history")], ["github", report.dig("github")]].each do |label, section|
      next unless section
      %w[accepted_historical_vendor_url non_public_url].each do |key|
        entry = section[key]
        next unless entry && entry["hits"].to_i.positive?

        accepted = key == "accepted_historical_vendor_url"
        dispositions["#{label}:#{key}"] = {
          "status" => accepted ? "ACCEPTED" : "UNRESOLVED",
          "files" => entry["files"],
          "hits" => entry["hits"],
          "rationale" => accepted ? ACCEPTED_HISTORICAL_VENDOR_URL_RATIONALE : NON_PUBLIC_URL_RATIONALE
        }
      end
    end
    github = report["github"]
    if github && github["reviewed_false_positives"].is_a?(Array)
      github["reviewed_false_positives"].each do |entry|
        dispositions["github:#{entry["category"]}:#{entry["item"]}"] = {
          "status" => "REVIEWED_FALSE_POSITIVE",
          "files" => 1, "hits" => entry["hits"],
          "rationale" => entry["reason"]
        }
      end
    end
    meta = report["git_metadata"]
    if meta
      personal = meta["personal_email_commits"].to_i
      if personal.positive?
        dispositions["git_metadata:personal_email_commits"] = {
          "status" => "ACCEPTED", "files" => 0, "hits" => personal,
          "rationale" => COMMIT_METADATA_PERSONAL_EMAIL_RATIONALE
        }
      end
      (meta["commit_message_categories"] || {}).each do |cat, entry|
        next if SECRET_CATEGORIES.include?(cat) || entry["hits"].to_i.zero?

        rationale = if cat == "accepted_historical_vendor_url"
                      ACCEPTED_HISTORICAL_VENDOR_URL_RATIONALE
                    elsif cat == "non_public_url"
                      nil
                    else
                      ACCEPTED_METADATA_CATEGORIES[cat]
                    end
        dispositions["commit_messages:#{cat}"] = {
          "status" => rationale ? "ACCEPTED" : "UNRESOLVED",
          "files" => entry["commits"], "hits" => entry["hits"],
          "rationale" => if cat == "non_public_url"
                           NON_PUBLIC_URL_RATIONALE
                         else
                           rationale || "unrecognized non-secret metadata category requires review"
                         end
        }
      end
    end
    dispositions.sort.to_h
  end

  def security_findings(report)
    findings = []
    sections = [
      ["working_tree", report.dig("working_tree", "categories")],
      ["history", report.dig("history", "categories")],
      ["github", report.dig("github", "categories")]
    ]
    sections.each do |label, categories|
      next unless categories

      SECRET_CATEGORIES.each do |cat|
        entry = categories[cat]
        next unless entry && entry["hits"].to_i.positive?

        hits = if label == "github" && report.dig("github", "unresolved_secret_hits").is_a?(Hash)
                 report.dig("github", "unresolved_secret_hits", cat).to_i
               else
                 entry["hits"].to_i
               end
        findings << "#{label}:#{cat}=#{hits}" if hits.positive?
      end
    end
    commits = report.dig("git_metadata", "commit_message_categories") || {}
    SECRET_CATEGORIES.each do |cat|
      entry = commits[cat]
      findings << "commit_messages:#{cat}=#{entry["hits"]}" if entry && entry["hits"].to_i.positive?
    end
    unreachable = report.dig("history", "unreachable_object_category_hits") || {}
    SECRET_CATEGORIES.each do |cat|
      findings << "unreachable_objects:#{cat}=#{unreachable[cat]}" if unreachable[cat].to_i.positive?
    end
    sensitive_paths = report.dig("paths_and_refs", "sensitive_path_findings") || []
    findings << "sensitive_path_names=#{sensitive_paths.length}" unless sensitive_paths.empty?
    (report["metadata_dispositions"] || {}).each do |key, entry|
      next unless entry["status"] == "UNRESOLVED"

      findings << "#{key}=#{entry["hits"]}"
    end
    findings
  end

  def print_summary(report, io = $stdout)
    io.puts "public-surface-audit: #{report["schema"]}"
    wt = report["working_tree"]
    io.puts "working tree: tracked=#{wt["tracked_files"]} text_scanned=#{wt["text_files_scanned"]}"
    wt["categories"].each do |cat, entry|
      io.puts format("  %-30s files=%d hits=%d", cat, entry["files"], entry["hits"])
    end
    io.puts format("  %-30s files=%d hits=%d", "accepted_historical_vendor_url", wt.dig("accepted_historical_vendor_url", "files"), wt.dig("accepted_historical_vendor_url", "hits"))
    io.puts format("  %-30s files=%d hits=%d", "non_public_url", wt.dig("non_public_url", "files"), wt.dig("non_public_url", "hits"))
    if (hist = report["history"])
      io.puts "history: commits=#{hist["commits"]} reachable_blobs=#{hist["reachable_blobs"]} unreachable_blobs=#{hist["unreachable_blobs"]} oversized_skipped=#{hist["oversized_blobs_skipped"]}"
      hist["categories"].each do |cat, entry|
        io.puts format("  %-30s files=%d hits=%d", cat, entry["files"], entry["hits"])
      end
      io.puts format("  %-30s files=%d hits=%d", "accepted_historical_vendor_url", hist.dig("accepted_historical_vendor_url", "files"), hist.dig("accepted_historical_vendor_url", "hits"))
      io.puts format("  %-30s files=%d hits=%d", "non_public_url", hist.dig("non_public_url", "files"), hist.dig("non_public_url", "hits"))
    end
    if (meta = report["git_metadata"])
      io.puts "git metadata: commits=#{meta["commits"]} personal_email_commits=#{meta["personal_email_commits"]} noreply_email_commits=#{meta["noreply_email_commits"]}"
      meta["commit_message_categories"].each do |cat, entry|
        io.puts format("  message %-24s commits=%d hits=%d", cat, entry["commits"], entry["hits"])
      end
    end
    if (pr = report["paths_and_refs"])
      io.puts "paths/refs: tracked=#{pr["tracked_files"]} paths_ever=#{pr["unique_paths_ever_in_reachable_history"]} branches=#{pr["local_branch_count"]} remote_tracking=#{pr["remote_tracking_ref_count"]} tags=#{pr["tag_refs"].length} sensitive_paths=#{pr["sensitive_path_findings"].length} tracked_archives=#{pr["tracked_archives_or_binaries"].length} submodules=#{pr["submodule_gitlinks"].length + (pr["has_gitmodules"] ? 1 : 0)} lfs=#{pr["lfs_filter_attributes"]}"
    end
    if (gh = report["github"])
      io.puts "github #{gh["repository"]}: issues_and_pulls=#{gh["issues_and_pulls"]} pulls=#{gh["pull_requests"]} issue_comments=#{gh["issue_comments"]} review_comments=#{gh["review_comments"]} reviews=#{gh["reviews"]} text_items=#{gh["text_items_scanned"]} releases=#{gh["releases"]} tags=#{gh["tags"]}"
      gh["categories"].each do |cat, entry|
        io.puts format("  %-30s items=%d hits=%d", cat, entry["files"], entry["hits"])
      end
      io.puts format("  %-30s items=%d hits=%d", "accepted_historical_vendor_url", gh.dig("accepted_historical_vendor_url", "files"), gh.dig("accepted_historical_vendor_url", "hits"))
      io.puts format("  %-30s items=%d hits=%d", "non_public_url", gh.dig("non_public_url", "files"), gh.dig("non_public_url", "hits"))
      a = gh["actions"]
      io.puts "  actions runs=#{a["runs"]} artifacts=#{a["artifacts"]} expired=#{a["expired_artifacts"]} bytes=#{a["artifact_bytes"]} caches=#{a["caches"]}"
    end
    unless report["metadata_dispositions"].nil? || report["metadata_dispositions"].empty?
      accepted = report["metadata_dispositions"].count { |_, v| v["status"] == "ACCEPTED" }
      unresolved = report["metadata_dispositions"].count { |_, v| v["status"] == "UNRESOLVED" }
      reviewed = report["metadata_dispositions"].count { |_, v| v["status"] == "REVIEWED_FALSE_POSITIVE" }
      io.puts "metadata dispositions: accepted=#{accepted} reviewed_false_positive=#{reviewed} unresolved=#{unresolved}"
      report["metadata_dispositions"].each do |key, entry|
        io.puts format("  %-45s %s files=%d hits=%d", key, entry["status"], entry["files"], entry["hits"])
      end
    end
    io.puts "security_findings: #{report["security_findings"].empty? ? "NONE" : report["security_findings"].join(",")}"
  end

  def self_test
    failures = []
    Dir.mktmpdir("public-surface-audit") do |dir|
      git = lambda do |*args|
        out, err, status = Open3.capture3("git", "-C", dir, *args)
        raise "fixture git failed: #{err}" unless status.success?

        out
      end
      git.call("init", "-q")
      git.call("config", "user.name", "Audit Fixture")
      fake_email = ["fixture.audit", "@", "gmail.com"].join
      git.call("config", "user.email", fake_email)
      fake_home = "/" + "Users" + "/fixture-user/work"
      fake_token = ["ghp", "A" * 32].join("_")
      fake_spike = ["spi" + "ke", "fixture-private"].join("-")
      fake_org = ["ttbc" + "-dev", "fixture-private"].join("/")
      fake_vendor = ["blac" + "k" + "smith", "runner"].join("-")
      fake_deleted_token = ["ghp", "D" * 32].join("_")
      fake_private_url = "https://" + "private.fixture-host" + ".invalid/internal"
      fake_other_email = ["thirdparty.audit", "@", "gmail.com"].join
      File.write(File.join(dir, "note.md"),
                 "local #{fake_home} ref #{fake_spike} #{fake_org} #{fake_vendor} #{fake_token} #{fake_private_url} #{fake_other_email}\n")
      File.write(File.join(dir, ".env"), "secret=#{fake_deleted_token}\n")
      git.call("add", ".")
      git.call("commit", "-q", "-m", "add fixture")
      deleted_sha = git.call("rev-parse", "HEAD").strip
      git.call("rm", "-q", ".env")
      git.call("commit", "-q", "-m", "remove fixture env")
      git.call("update-index", "--add", "--cacheinfo", "160000,#{deleted_sha},linked-repo")
      git.call("commit", "-q", "-m", "Merge pull request #1 from #{fake_org}")
      File.write(File.join(dir, "clean.md"), "public link https://example.com/ok\n")
      git.call("add", "clean.md")
      git.call("commit", "-q", "-m", "add clean note referencing #{fake_org} #{fake_private_url}")

      report = scan(dir)
      serialized = JSON.generate(report)
      if report.dig("working_tree", "categories", "secret_token", "hits").to_i.positive?
        puts "PASS self-test detects working-tree secret token"
      else
        failures << "fixture working-tree secret token not detected"
      end
      if report.dig("history", "categories", "secret_token", "hits").to_i.positive? &&
         report.dig("history", "categories", "secret_token", "paths", ".env").to_i.positive?
        puts "PASS self-test detects deleted-file history secret token"
      else
        failures << "fixture deleted-file history secret token not detected"
      end
      if report.dig("paths_and_refs", "submodule_gitlinks") == ["linked-repo"]
        puts "PASS self-test records submodule gitlink path"
      else
        failures << "fixture submodule gitlink path malformed: #{report.dig("paths_and_refs", "submodule_gitlinks").inspect}"
      end
      unless report.dig("paths_and_refs", "sensitive_path_findings").include?(".env")
        failures << "fixture sensitive .env path not detected"
      else
        puts "PASS self-test detects sensitive path name in history"
      end
      if report.dig("working_tree", "categories", "local_home_path", "hits").to_i.positive?
        puts "PASS self-test detects local home path"
      else
        failures << "fixture local home path not detected"
      end
      if report.dig("working_tree", "categories", "internal_spike_repo_ref", "hits").to_i.positive? &&
         report.dig("working_tree", "categories", "private_org_repo_ref", "hits").to_i.positive? &&
         report.dig("working_tree", "categories", "private_ci_vendor_ref", "hits").to_i.positive?
        puts "PASS self-test detects private/internal reference categories"
      else
        failures << "fixture private reference categories not detected"
      end
      if report.dig("git_metadata", "personal_email_commits").to_i.positive?
        puts "PASS self-test detects personal email in commit metadata"
      else
        failures << "fixture personal commit email not detected"
      end
      if report.dig("git_metadata", "commit_message_categories", "private_org_repo_ref", "hits") == 1
        puts "PASS self-test excludes GitHub merge branch refs from commit message findings"
      else
        failures << "fixture commit message private reference detection/exclusion wrong: #{report.dig("git_metadata", "commit_message_categories").inspect}"
      end
      [fake_token, fake_deleted_token, fake_email, fake_other_email, fake_home, fake_spike, fake_org, fake_vendor, fake_private_url].each do |value|
        if serialized.include?(value)
          failures << "redaction failure: matched value leaked in report"
        end
      end
      failures << "redaction failure: matched value leaked in report" if serialized.include?("fixture.audit")
      if failures.none? { |failure| failure.start_with?("redaction") }
        puts "PASS self-test report omits matched values"
      end
      personal_content_unresolved = %w[working_tree history].all? do |section|
        report.dig("metadata_dispositions", "#{section}:personal_email", "status") == "UNRESOLVED" &&
          report["security_findings"].any? { |item| item.include?("#{section}:personal_email") }
      end
      history_url_unresolved =
        report.dig("history", "non_public_url", "hits").to_i.positive? &&
        report.dig("metadata_dispositions", "history:non_public_url", "status") == "UNRESOLVED" &&
        report["security_findings"].any? { |item| item.include?("history:non_public_url") }
      commit_url_unresolved =
        report.dig("git_metadata", "commit_message_categories", "non_public_url", "hits").to_i.positive? &&
        report.dig("metadata_dispositions", "commit_messages:non_public_url", "status") == "UNRESOLVED" &&
        report["security_findings"].any? { |item| item.include?("commit_messages:non_public_url") }
      if report["security_findings"].any? { |item| item.include?("working_tree:secret_token") } &&
         report.dig("metadata_dispositions", "working_tree:local_home_path", "status") == "ACCEPTED" &&
         report.dig("metadata_dispositions", "git_metadata:personal_email_commits", "status") == "ACCEPTED" &&
         report.dig("metadata_dispositions", "working_tree:non_public_url", "status") == "UNRESOLVED" &&
         report["security_findings"].any? { |item| item.include?("working_tree:non_public_url") } &&
         personal_content_unresolved && history_url_unresolved && commit_url_unresolved
        puts "PASS self-test fail-closed security finding and accepted-metadata disposition reported"
      else
        failures << "fixture security finding/metadata disposition not reported"
      end
    end

    Dir.mktmpdir("public-surface-clean") do |dir|
      Open3.capture3("git", "-C", dir, "init", "-q")
      Open3.capture3("git", "-C", dir, "config", "user.name", "Audit Fixture")
      Open3.capture3("git", "-C", dir, "config", "user.email", "fixture@example.com")
      File.write(File.join(dir, "note.md"), "clean public note https://example.com/ok\n")
      Open3.capture3("git", "-C", dir, "add", ".")
      Open3.capture3("git", "-C", dir, "commit", "-q", "-m", "clean")
      report = scan(dir)
      if report["security_findings"].empty? &&
         report.dig("working_tree", "categories").values.all? { |entry| entry["hits"].zero? }
        puts "PASS self-test clean fixture reports no findings"
      else
        failures << "clean fixture reported findings"
      end
    end

    if failures.empty?
      puts "public-surface-audit self-test: PASS"
      0
    else
      failures.each { |failure| puts "FAIL self-test: #{failure}" }
      puts "public-surface-audit self-test: FAIL (#{failures.length})"
      1
    end
  end

  def main(argv)
    options = { root: File.expand_path("..", __dir__), github: nil, out: nil, self_test: false }
    OptionParser.new do |opts|
      opts.banner = "Usage: ruby tools/public_surface_audit.rb [options]"
      opts.on("--root DIR", "Repository root (default: this checkout)") { |v| options[:root] = File.expand_path(v) }
      opts.on("--out PATH", "Write redacted JSON report to PATH") { |v| options[:out] = v }
      opts.on("--github OWNER/REPO", "Also scan read-only GitHub surfaces via gh") { |v| options[:github] = v }
      opts.on("--self-test", "Run fixture self-tests (no network)") { options[:self_test] = true }
    end.parse!(argv)

    if options[:self_test]
      exit self_test
    end

    report = scan(options[:root], options[:github])
    print_summary(report)
    if options[:out]
      FileUtils.mkdir_p(File.dirname(File.expand_path(options[:out])))
      File.write(options[:out], JSON.pretty_generate(report) + "\n")
      puts "wrote redacted report: #{options[:out]}"
    end
    unless report["security_findings"].empty?
      warn "public-surface-audit: FAIL — secret-material/sensitive-path findings present"
      exit 1
    end
    0
  rescue StandardError => e
    warn "public-surface-audit: FAIL — #{e.message}"
    1
  end
end

if $PROGRAM_NAME == __FILE__
  exit PublicSurfaceAudit.main(ARGV)
end
