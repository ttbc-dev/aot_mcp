# Result: in-place GitHub repository rename and infrastructure migration (aot_mcp)

Status: **PASS** — live repository renamed in place to `ttbc-dev/aot_mcp`;
post-rename verification and CI recorded below. Maintainer-owned external
hand-offs (organization profile PR merge, RubyGems Trusted Publisher
binding) are listed explicitly.

Issue: #124 — rename `ruby-mcp` to `aot_mcp` before the first RubyGems
release. This record covers the operator-owned live GitHub repository
rename and repo-bound infrastructure migration that followed the merged
code rename PR #125; it does not publish, tag, claim a RubyGems name or
modify any published artifact.

## Reproduction

- Date: 2026-12-30 (UTC). Operator host: macOS arm64; GitHub API/CLI
  (`gh`) authenticated as the maintainer account.
- Base: merged PR #125 on `main`, merge commit
  `96fd53df130a5b926a2cf01d1bd1211f7558ba8f`, tree
  `e85d11e60b33024166748fa778053f2413db8e46`.
- Decision and execution plan: [ADR 0008](../decisions/0008-rename-to-aot-mcp.md);
  code rename evidence: [2026-12-30-aot-mcp-rename.md](2026-12-30-aot-mcp-rename.md).
- Commands are representative; internal endpoints, webhook URLs, secrets
  and credentials are deliberately withheld from this public record.

```sh
# Pre-rename preflight / inventory (read-only)
gh run view 52818506936 --repo ttbc-dev/ruby-mcp
gh run view 52818507328 --repo ttbc-dev/ruby-mcp
gh api repos/ttbc-dev/ruby-mcp
gh api repos/ttbc-dev/ruby-mcp/releases
gh api repos/ttbc-dev/ruby-mcp/environments/release
gh api repos/ttbc-dev/ruby-mcp/hooks
ruby tools/release_environment_gate.rb --repository ttbc-dev/ruby-mcp \
  --environment release --branch main --reviewer shimpeiws

# In-place rename (same repository ID; no replacement repository)
gh api -X PATCH repos/ttbc-dev/ruby-mcp -f name=aot_mcp

# Post-rename verification
gh api repos/ttbc-dev/aot_mcp
gh api repos/ttbc-dev/aot_mcp/releases
gh api repos/ttbc-dev/aot_mcp/tags
gh api repos/ttbc-dev/aot_mcp/environments/release
ruby tools/release_environment_gate.rb --repository ttbc-dev/aot_mcp \
  --environment release --branch main --reviewer shimpeiws
GIT_TERMINAL_PROMPT=0 git clone --depth 1 https://github.com/ttbc-dev/aot_mcp.git
GIT_TERMINAL_PROMPT=0 git clone --depth 1 https://github.com/ttbc-dev/ruby-mcp.git

# Post-rename CI (new canonical repository identity)
gh run rerun 52818506936 --repo ttbc-dev/aot_mcp      # Scaffold
gh run rerun 52818507328 --repo ttbc-dev/aot_mcp      # Native (pinned Spinel)
gh workflow run spinel-compatibility.yml --repo ttbc-dev/aot_mcp \
  --ref main -f track=master -f source_mode=main
gh workflow run rubygems.yml --repo ttbc-dev/aot_mcp --ref main \
  -f version=0.1.1 -f tag=v0.1.1 \
  -f source_commit=96fd53df130a5b926a2cf01d1bd1211f7558ba8f \
  -f mode=dry-run

# Isolated Hermes / shadow-review authorization checks (temp state only)
HERMES_STATE_DIR=/tmp/... DEVIN_KANBAN_CONFIG=/tmp/.../devin-kanban.yaml \
  python3 ~/.hermes/scripts/shadow-review-only.py <<<"<synthetic payload>"
```

## Preflight and pre-rename inventory (sanitized, read-only snapshot)

- PR #125 `Rename ruby-mcp to aot_mcp before the first RubyGems release`
  merged (merge commit `96fd53df130a5b926a2cf01d1bd1211f7558ba8f`).
  Issues #124 and #104 were open; issue #98 in `ttbc-dev/dan` was open.
- Dan v0.1.1 was published (GitHub release `v0.1.1`, 4 assets); Dan
  source/pins/releases were not modified by upstream.
- Destination `ttbc-dev/aot_mcp` resolved as absent (HTTP 404) before the
  rename; RubyGems API returned HTTP 404 for `aot_mcp`, `aot-mcp`,
  `aotmcp` and `AotMCP`.
- Required pre-rename CI on `96fd53d`:
  - Scaffold run [52818506936](https://github.com/ttbc-dev/aot_mcp/actions/runs/52818506936)
    attempt 1 **PASS** (Linux CRuby 3.4.13 / 4.0.10 / 4.1.0, macOS
    consolidated matrix, `scaffold-required`).
  - Native (pinned Spinel) run [52818507328](https://github.com/ttbc-dev/aot_mcp/actions/runs/52818507328)
    attempt 1: Linux x86-64 **PASS**; macOS arm64 job was **cancelled
    before any step** (runner acquisition, zero steps executed — not a
    product failure); rerun attempt 2 **PASS** for macOS arm64, Linux
    x86-64 and `m3-readiness`. Rename proceeded only after required CI
    passed.

| Surface (pre-rename) | Observed state |
| --- | --- |
| GitHub repository | `ttbc-dev/ruby-mcp`; ID `1494470284`; public; default branch `main`; Issues enabled; Projects enabled; wiki disabled; not archived/fork |
| Refs / tags | `main` `96fd53df130a5b926a2cf01d1bd1211f7558ba8f`; tag `v0.1.0` `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0` |
| Issues / PRs / milestones | 65 issues, 60 PRs, 11 milestones |
| Releases / assets | Release ID `502346831`, `v0.1.0` (`ruby-mcp v0.1.0`), 14 assets; immutable publication record in [2026-12-29-m4-g-release-publication.md](2026-12-29-m4-g-release-publication.md) |
| Actions | Enabled; `allowed_actions: all`; `sha_pinning_required: false`; 5 active workflows |
| Branch protection / rulesets | Rulesets `[]`; `main` protection API 404 (unprotected) |
| Protected `release` environment | Required reviewer `shimpeiws`; `prevent_self_review: false`; `can_admins_bypass: false`; custom branch policy `main` only; 0 environment secrets; 0 variables |
| Private Vulnerability Reporting | Enabled |
| Repository webhook | 1 active `pull_request` hook; JSON content type; secret configured (value withheld) |
| GitHub App installations (org) | 7: coding-worker-fresh-coder (all), coding-worker-clone-token (all), coding-worker-shadow-review (all), chatgpt-codex-connector (all), devin-ai-integration (selected), blacksmith-sh (all), meta-muse-ai (all) |
| Hermes allowlist | `~/.hermes/devin-milestone.yaml` had `ttbc-dev/ruby-mcp` (`reviewer: shadow`, `shadow_pr_policy: same_repo`, `shadow_executor: coding-worker-cloud`, profile `ruby-mcp.json`) |
| Hermes profile / converge | `~/.hermes/coding-worker-profiles/ruby-mcp.json` pointed at old canonical/location; `~/.hermes/shadow-converge.json` had repo `ttbc-dev/ruby-mcp`, slug `ruby-mcp`; state dir `~/.hermes/state/ruby-mcp-converge` |
| Local Git remotes | `~/src-jj/github.com/ttbc-dev/ruby-mcp` origin `ssh://git@github.com/ttbc-dev/ruby-mcp`; existing worktrees share it |
| Organization profile | `ttbc-dev/.github` main PR #3 added `ruby-mcp` entry/links (profile PR #4 later created for rename) |
| RubyGems Trusted Publishing | Not configured/claimed; no local RubyGems credentials or `RUBYGEMS_*` environment present; `/api/v1/me.json` unauthenticated HTTP 404 |

No live GitHub settings, webhooks, environments, branch protections or
state were changed before the required CI pass.

## Rename execution and post-rename verification

The existing repository was renamed in place with
`gh api -X PATCH repos/ttbc-dev/ruby-mcp -f name=aot_mcp` (no new
repository, copy, delete/recreate or history rewrite).

| Check | Expected | Actual | Result |
| --- | --- | --- | --- |
| Repository identity | Same repository ID; public; default `main`; Issues enabled | `ttbc-dev/aot_mcp`, ID `1494470284`, public, default `main`, Issues enabled | PASS |
| Canonical URL | `https://github.com/ttbc-dev/aot_mcp` resolves | HTTP 200 | PASS |
| Old URL redirect | Old web URL redirects to canonical | HTTP 301 `https://github.com/ttbc-dev/aot_mcp`; followed final HTTP 200 | PASS |
| Old API URL | Redirects to repository by ID | HTTP 301 to `https://api.github.com/repositories/1494470284` | PASS |
| Anonymous clone/fetch | New and old clone URLs resolve | `git ls-remote` new and old return `main` `96fd53d…` and tag `v0.1.0` `1c701a8…`; anonymous `git clone --depth 1` new and old both succeed at `96fd53d…` | PASS |
| Main commit / tree | Unchanged | `main` `96fd53df130a5b926a2cf01d1bd1211f7558ba8f`; tree `e85d11e60b33024166748fa778053f2413db8e46` (matches pre-rename) | PASS |
| Issues / PRs / milestones | Preserved | 65 issues, 60 PRs, 11 milestones; normalized pre/post snapshots identical | PASS |
| Existing local clone | Remote updated to new canonical; fetch works | origin set to `ssh://git@github.com/ttbc-dev/aot_mcp`; fetch succeeds; `origin/main` matches `96fd53d…` / tree `e85d11e…` | PASS |
| `v0.1.0` tag | Unchanged | `refs/tags/v0.1.0` -> `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0` | PASS |
| `v0.1.0` release / assets | Same release ID, name, timestamp, asset IDs/sizes/SHA256 digests; no retag/re-upload | Release ID `502346831`, `ruby-mcp v0.1.0`, published `2026-12-29T12:21:16Z`, 14 assets; normalized pre/post diff empty; asset URL HTTP 200 | PASS |
| Actions settings/workflows | Preserved | Enabled; `allowed_actions: all`; `sha_pinning_required: false`; same 5 active workflows (Native, Release candidate, RubyGems release candidate, Scaffold, Spinel upstream compatibility) | PASS |
| Branch protection / rulesets | Preserved | Rulesets `[]`; `main` protection API 404 (unprotected, unchanged) | PASS |
| Private Vulnerability Reporting | Preserved | Enabled | PASS |
| Protected `release` environment | Required reviewer `shimpeiws`; self-review prevented false; admin bypass false; branch `main` only; wait timer 0; no secrets | Matches; deployment branch policies = `main`; secrets/vars 0; `release_environment_gate.rb --repository ttbc-dev/aot_mcp --environment release --branch main --reviewer shimpeiws` PASS | PASS |
| GitHub Apps / hook | Installations and hook remain attached | 7 org installations unchanged; hook ID `726150106` active, `pull_request`, JSON, secret configured (withheld) | PASS |

## Infrastructure migration matrix

| Integration | Pre-rename dependency | Change / verification | Status |
| --- | --- | --- | --- |
| GitHub repository | `ttbc-dev/ruby-mcp` | In-place rename to `ttbc-dev/aot_mcp`; same ID/history/metrics/settings; old URLs redirect | DONE |
| Local Git clone/worktrees | old origin URL | `~/src-jj/github.com/ttbc-dev/ruby-mcp` origin updated to `ssh://git@github.com/ttbc-dev/aot_mcp`; fetch verified; worktree remote shares updated config | DONE |
| Hermes repository allowlist | `ttbc-dev/ruby-mcp` key | `~/.hermes/devin-milestone.yaml` updated to `ttbc-dev/aot_mcp` with `reviewer: shadow`, `shadow_pr_policy: same_repo`, `shadow_executor: coding-worker-cloud`, `cw_profile` `aot_mcp.json`; old key removed so old-name payloads fail closed | DONE |
| Coding-worker profile | `ruby-mcp.json`, old canonical/location | `~/.hermes/coding-worker-profiles/aot_mcp.json` with `name: aot_mcp`, canonical `github.com/ttbc-dev/aot_mcp`, location `https://github.com/ttbc-dev/aot_mcp.git`; old profile removed; `cw_profile_problem` empty | DONE |
| Shadow-converge watcher | repo `ttbc-dev/ruby-mcp`, slug `ruby-mcp` | `~/.hermes/shadow-converge.json` updated to repo `ttbc-dev/aot_mcp`, slug `aot_mcp`; state dir migrated `ruby-mcp-converge` -> `aot_mcp-converge`; config parsing verified | DONE |
| Webhook receiver route | Generic `pull_request` route; allowlist by payload `repository.full_name` | No endpoint/URL hard-coded in route; hook preserved; new repo recognized by allowlist; old name rejected; no production execution triggered by synthetic tests | DONE |
| Shadow-review authorization | `same_repo`; fork/foreign/missing provenance fail closed | Isolated pure gate + synthetic payload tests: accepted same-repo `ttbc-dev/aot_mcp`; fork/foreign rejected; missing provenance rejected; old repo name no event; draft no event; no wake spawned | PASS |
| Event ledger / reconcile | Old repo `cw-shadow-events` records keyed by old repo | 0 pending old-repo events; historical records left intact; new events use new repo key; no pending old event to reconcile; 0 open PRs at rename | VERIFIED |
| Local/remote/cloud review dispatch | Cards/profiles carrying old repo name | Profile canonical/location updated; new cards created after rename use `ttbc-dev/aot_mcp`; historical `cw-runs` records left untouched; worktree main-checkout resolution via existing herdr worktree group verified | DONE |
| Organization profile | `ttbc-dev/.github` `profile/README.md` entry `ruby-mcp` | PR [#4](https://github.com/ttbc-dev/.github/pull/4) created: `aot_mcp` title/links and tagline **An AOT-first MCP library for Ruby.**; existing image/other projects/design unchanged | PR OPEN (owner review) |
| Dan downstream | `ttbc-dev/dan#98`; pin `docs/pins/ruby-mcp.json` at commit `aa671053…` | Handoff comment posted to [dan#98](https://github.com/ttbc-dev/dan/issues/98#issuecomment-8232331106); old/new archive URLs for pin commit return HTTP 200; existing Dan v0.1.1 release/assets untouched; no Dan source/pin change | HANDOFF DONE |
| RubyGems Trusted Publishing | No binding for old or new name | New identity prepared: gem `aot_mcp`, owner `ttbc-dev`, repository `aot_mcp`, workflow `.github/workflows/rubygems.yml`, environment `release`; name still unclaimed (HTTP 404); no credentials created/logged, no upload/claim | MAINTAINER ACTION REQUIRED (before first publish) |

Operator backups of changed local Hermes configuration and converge state
were taken before editing (not committed; outside the repository).

## Webhook / shadow-review verification (isolated, no production execution)

The webhook filter reads the repository allowlist from
`~/.hermes/devin-milestone.yaml` and compares the payload
`repository.full_name` and `pull_request.head.repo.full_name`
structurally (never `author_association`). With the updated config:

| Case | Expected | Observed isolated result | Result |
| --- | --- | --- | --- |
| Same-repo PR on `ttbc-dev/aot_mcp` | Authorized; pending shadow event recorded | Pure gate `shadow_pr_source_problem("same_repo", ...) == ""`; isolated script wrote pending event for repo `ttbc-dev/aot_mcp`; no wake process (temp kanban config disabled lane) | PASS |
| Fork/foreign head repo | Fail closed, dropped | Pure gate `shadow_pr_foreign_head_repo`; script recorded dropped disposition `shadow_pr_foreign_head_repo` | PASS |
| Missing/empty `head.repo` | Fail closed, dropped | Pure gate `shadow_pr_head_repo_missing`; script recorded dropped disposition `shadow_pr_head_repo_missing` | PASS |
| Missing/cross-repo provenance (`isCrossRepository`/`headRepository`) | Fail closed | Pure `shadow_pr_gh_source_problem`: `shadow_pr_fork`, `shadow_pr_foreign_head_repo`, `shadow_pr_head_repo_missing`; invalid policy `shadow_pr_policy_invalid` | PASS |
| Old repository name `ttbc-dev/ruby-mcp` | Not authorized; no event | Allowlist returns false; isolated script created no event for old repo | PASS |
| Draft PR / non-review action | Ignored | Isolated script created no event | PASS |

The temporary state directory was removed after the test. No production
review dispatch, comment/check posting or wake-up was triggered by these
checks.

## Post-rename CI

| Workflow | Run | Ref / commit | Result |
| --- | --- | --- | --- |
| Scaffold (rerun under new repo identity) | [52818506936](https://github.com/ttbc-dev/aot_mcp/actions/runs/52818506936) attempt 2 | `main` `96fd53d…` | PASS (Linux CRuby 3.4.13/4.0.10/4.1.0, macOS consolidated matrix, `scaffold-required`) |
| Native (pinned Spinel) (rerun under new repo identity) | [52818507328](https://github.com/ttbc-dev/aot_mcp/actions/runs/52818507328) attempt 3 | `main` `96fd53d…` | PASS (macOS arm64, Linux x86-64, `m3-readiness`) |
| Spinel upstream compatibility (advisory) | [52825923986](https://github.com/ttbc-dev/aot_mcp/actions/runs/52825923986) | `main` `96fd53d…` | PASS (discover, Linux probe, macOS probe, summary) |
| RubyGems release candidate (dry-run) | [52825923874](https://github.com/ttbc-dev/aot_mcp/actions/runs/52825923874) | `main` `96fd53d…` | PASS (preflight/build/stage; publish-gem skipped) |

The Scaffold workflow runs `ruby tools/check.rb` (including public-surface
audit, license/notice inventory and release-automation negative controls),
the isolated gem install/wire/Bundler checks and packaging negative
controls on Linux CRuby 3.4.13/4.0.10/4.1.0 plus the consolidated macOS
matrix. The RubyGems dry-run verifies the new canonical repository
workflow identity and stages exact verified gem bytes without upload;
`publish-gem` is skipped in dry-run mode. Existing CI security gates and
required checks were not weakened.

## RubyGems Trusted Publishing preparation (no claim/upload)

- Intended identity: gem `aot_mcp`; GitHub owner `ttbc-dev`; GitHub
  repository `aot_mcp`; workflow `.github/workflows/rubygems.yml`;
  environment `release`.
- Current observed state: RubyGems API returns HTTP 404 for `aot_mcp`
  and confusing variants (`aot-mcp`, `aotmcp`, `AotMCP`); no local
  RubyGems credential file or `RUBYGEMS_*` environment was present; no
  upload, name claim or credential creation was performed.
- Maintainer action required before the first authorized publish under
  #104:
  1. Sign in to RubyGems.org with the TTBC-owned account and confirm MFA
     is enabled and ownership/access is correct.
  2. Read the account ID from the account profile
     (`https://rubygems.org/profile/edit` or the account API with the
     maintainer's own credential — do not paste credentials into logs,
     issues or repository files).
  3. Create a **pending trusted publisher** for gem `aot_mcp` with GitHub
     owner `ttbc-dev`, repository `aot_mcp`, workflow filename
     `rubygems.yml`, environment `release` (and the account ID if the
     form requests it). Do not create a long-lived API token for this
     repository.
  4. Confirm the existing protected `release` environment settings remain
     as verified above, then pass the account ID to the authorized
     `rubygems.yml` `rubygems-publish` dispatch under #104.
  The workflow's `publish-gem` job fails closed unless
  `GITHUB_REPOSITORY == ttbc-dev/aot_mcp` and re-verifies the protected
  environment before obtaining short-lived OIDC credentials.

## Bounded conclusion and remaining work

Proven: in-place rename preserved repository ID, main commit/tree,
issues/PRs/milestones, `v0.1.0` tag/release/all 14 assets and visibility;
canonical/redirect URLs, anonymous clone/fetch, Actions/environment/
webhook/PVR settings are verified; local Hermes allowlist/profile/
converge config is migrated and isolated same-repo fail-closed tests
pass; org profile PR and Dan #98 handoff are recorded; RubyGems
Trusted Publishing steps are prepared without claiming or publishing.

Remaining before v0.1.1 Candidate Freeze (under #104, not #124):
maintainer review/merge of organization profile PR #4; maintainer
RubyGems.org Trusted Publisher setup and account ID; refresh/regenerate
the superseded v0.1.1 approval package for `aot_mcp` from the final common
candidate; complete final candidate rebuild/staging (gem + macOS arm64/
Linux x86-64 native archives) and explicit publication approvals; #104
stays open and #124 is closed after post-rename required CI passes.
