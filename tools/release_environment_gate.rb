#!/usr/bin/env ruby
# frozen_string_literal: true

# Release-draft preflight gate (M4-G, issue #73). Fail-closed check that
# the repository is public and that the approved protected "release"
# environment is configured before any release-draft build/promotion or
# publish-draft authority can run. GitHub Free private repositories cannot
# configure environment protections, so release-draft is prohibited while
# the repository is private and until the post-visibility protection is
# verified.
#
#   ruby tools/release_environment_gate.rb \
#     --repository OWNER/REPO [--environment release] [--branch main] \
#     [--reviewer shimpeiws] [--gh gh]
#
# Read-only GitHub API calls via gh:
#   - repos/OWNER/REPO must report private=false/public visibility;
#   - environments/ENV must require reviewer USER (prevent_self_review=false),
#     disallow admin bypass, wait_timer=0 and use custom branch policies;
#   - deployment-branch-policies must contain exactly the approved branch.
# Missing API access, malformed JSON or any mismatch fails closed.

require "json"
require "open3"

module ReleaseEnvironmentGate
  DEFAULT_ENVIRONMENT = "release"
  DEFAULT_BRANCH = "main"
  DEFAULT_REVIEWER = "shimpeiws"
  REPO_PATTERN = /\A[A-Za-z0-9_.-]+\/[A-Za-z0-9_.-]+\z/
  ENV_PATTERN = /\A[A-Za-z0-9_.-]+\z/

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  def api_json(gh, path)
    out, err, status = Open3.capture3(gh, "api", path)
    unless status.success?
      detail = (err + out).lines.first.to_s.strip
      fail!("gh api #{path} failed (exit #{status.exitstatus})#{detail.empty? ? '' : ": #{detail}"}")
    end
    doc = JSON.parse(out)
    fail!("gh api #{path} did not return a JSON object") unless doc.is_a?(Hash)
    doc
  rescue JSON::ParserError => e
    fail!("gh api #{path} returned invalid JSON: #{e.message.lines.first&.strip}")
  rescue SystemCallError => e
    fail!("cannot execute gh (#{gh}): #{e.message}")
  end

  def validate_repository!(repo_doc, opts)
    fail!("repository #{opts[:repository]} is private (must be public before release-draft)") unless repo_doc["private"] == false
    if repo_doc.key?("visibility") && repo_doc["visibility"] != "public"
      fail!("repository visibility is #{repo_doc['visibility'].inspect}, expected \"public\"")
    end
    nil
  end

  def validate!(repo_doc, env_doc, policies_doc, opts)
    env = opts[:environment]
    branch = opts[:branch]
    reviewer = opts[:reviewer]

    validate_repository!(repo_doc, opts)
    unless env_doc["can_admins_bypass"] == false
      fail!("environment #{env} can_admins_bypass must be false")
    end
    rules = env_doc["protection_rules"]
    unless rules.is_a?(Array) && !rules.empty?
      fail!("environment #{env} has no protection_rules")
    end
    wait_rules = rules.select { |entry| entry.is_a?(Hash) && entry["type"] == "wait_timer" }
    if wait_rules.any? { |entry| entry["wait_timer"] != 0 }
      fail!("environment #{env} wait_timer must be 0")
    end
    rule = rules.find { |entry| entry.is_a?(Hash) && entry["type"] == "required_reviewers" }
    fail!("environment #{env} missing required_reviewers protection rule") if rule.nil?
    unless rule["prevent_self_review"] == false
      fail!("environment #{env} prevent_self_review must be false for the sole maintainer")
    end
    reviewers = rule["reviewers"]
    unless reviewers.is_a?(Array) && !reviewers.empty?
      fail!("environment #{env} required_reviewers has no reviewers")
    end
    logins = reviewers.filter_map do |entry|
      entry.is_a?(Hash) ? entry.dig("reviewer", "login") : nil
    end
    unless logins.include?(reviewer)
      fail!("environment #{env} required reviewer #{reviewer.inspect} absent (found #{logins.inspect})")
    end

    policy = env_doc["deployment_branch_policy"]
    unless policy.is_a?(Hash) &&
           policy["custom_branch_policies"] == true &&
           policy["protected_branches"] == false
      fail!("environment #{env} deployment_branch_policy must use custom branch policies only")
    end

    branch_policies = policies_doc["branch_policies"]
    names = branch_policies.is_a?(Array) ? branch_policies.filter_map do |entry|
      entry.is_a?(Hash) ? entry["name"] : nil
    end : []
    unless names == [branch]
      fail!("environment #{env} deployment branch policies #{names.inspect} != #{[branch].inspect}")
    end
    nil
  end

  def parse_args(argv)
    opts = {
      repository: ENV["GITHUB_REPOSITORY"].to_s,
      environment: DEFAULT_ENVIRONMENT,
      branch: DEFAULT_BRANCH,
      reviewer: DEFAULT_REVIEWER,
      gh: "gh"
    }
    flags = {
      "--repository" => :repository,
      "--environment" => :environment,
      "--branch" => :branch,
      "--reviewer" => :reviewer,
      "--gh" => :gh
    }
    i = 0
    while i < argv.length
      flag = argv[i]
      key = flags[flag]
      raise ArgumentError, "unknown argument #{flag}" if key.nil?
      value = argv[i + 1]
      if value.nil? || value.empty? || value.start_with?("--")
        raise ArgumentError, "#{flag} requires a value"
      end
      opts[key] = value
      i += 2
    end
    unless opts[:repository].match?(REPO_PATTERN)
      raise ArgumentError, "--repository OWNER/REPO is required (or set GITHUB_REPOSITORY)"
    end
    unless opts[:environment].match?(ENV_PATTERN)
      raise ArgumentError, "--environment must be a valid environment name"
    end
    unless opts[:branch].match?(ENV_PATTERN)
      raise ArgumentError, "--branch must be a valid branch name"
    end
    unless opts[:reviewer].match?(/\A[A-Za-z0-9_.-]+\z/)
      raise ArgumentError, "--reviewer must be a valid GitHub login"
    end
    opts
  end

  def run(argv)
    opts = parse_args(argv)
    repo = opts[:repository]
    env = opts[:environment]
    repo_doc = api_json(opts[:gh], "repos/#{repo}")
    validate_repository!(repo_doc, opts)
    env_doc = api_json(opts[:gh], "repos/#{repo}/environments/#{env}")
    policies_doc = api_json(opts[:gh], "repos/#{repo}/environments/#{env}/deployment-branch-policies")
    validate!(repo_doc, env_doc, policies_doc, opts)
    puts "release-environment-gate: PASS (repository public, environment #{env} protected, branch policy #{opts[:branch]})"
    0
  rescue ArgumentError => e
    warn "release-environment-gate: FAIL - #{e.message}"
    2
  rescue Error => e
    warn "release-environment-gate: FAIL - #{e.message}"
    1
  end
end

if __FILE__ == $PROGRAM_NAME
  exit ReleaseEnvironmentGate.run(ARGV.dup)
end
