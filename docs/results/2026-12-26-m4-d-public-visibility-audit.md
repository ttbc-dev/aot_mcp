# Experiment result: M4-D public-surface, history and artifact audit

Status: **FAIL** (audit executed; unresolved public-visibility
blockers remain pending maintainer-approved restricted remediation) on
macOS arm64 local.

Post-audit reconciliation (2026-12-28): this document is preserved as
the historical baseline at `3a50ffd`. Re-evaluation after #71/#72 is
recorded in
[2026-12-28-m4-d-visibility-reconciliation.md](2026-12-28-m4-d-visibility-reconciliation.md)
with maintainer decision/remediation tracked in follow-up #98; the
public-visibility gate remains FAIL/BLOCKED pending those decisions and
restricted remediation. Final release-candidate/native recheck: **NOT RUN**
(the release candidate is rebuilt in #73; this audit covers the tracked
tree, all reachable history/refs, GitHub surfaces and recorded M3/M4-C
artifacts). Repository visibility remains **private**; no deletion,
history rewrite, credential change or visibility change was performed.

Issue: #70 — M4-D: Audit repository history and artifacts for safe
public visibility. Dependencies: #67 M4-A release contract and #69 M4-C
licensing/notices (both closed with evidence). Tested baseline revision:
`3a50ffd0e2f6d80b6f8f5126b448490da27acbb0` (`origin/main`, merge of PR
#92). The committed machine report describes that baseline snapshot in
an isolated checkout of `3a50ffd0` (1,315 tracked files, 353 reachable
commits), so it excludes this issue's tool, test and evidence files;
those additions are exercised separately by `tools/check.rb`. The audit
tool, test and evidence docs are the only changes in this issue; no
product source (`lib/**`, `examples/**`), packaging, license files or
toolchain pins changed.

## Reproduction

- Date: 2026-12-26; host: macOS arm64 (`arm64-darwin25`).
- Tooling pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  protocol `2025-11-25` @ `f440e1ea`; CRuby development pin 4.0.10 /
  supported compatibility series 3.4.13. No Spinel toolchain build or
  native test was required for this repository-surface audit.
- Audit implementation: [tools/public_surface_audit.rb](../../tools/public_surface_audit.rb)
  (redacted scanner; fixture self-tests), [test/cruby_only/public_surface_audit_test.rb](../../test/cruby_only/public_surface_audit_test.rb).
- Evidence artifacts in this directory:
  - [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json)
    (redacted machine-readable report);
  - [audit-self-test.txt](2026-12-26-m4-d-public-visibility-audit/audit-self-test.txt);
  - [audit-summary.txt](2026-12-26-m4-d-public-visibility-audit/audit-summary.txt);
  - [check-cruby-4.0.10.txt](2026-12-26-m4-d-public-visibility-audit/check-cruby-4.0.10.txt)
    (HOME-normalized run log);
  - [check-cruby-3.4.13.txt](2026-12-26-m4-d-public-visibility-audit/check-cruby-3.4.13.txt)
    (HOME-normalized run log).
- Exact commands (with `$HOME` normalized; read-only GitHub API calls):

```sh
ruby tools/public_surface_audit.rb --self-test
audit_root="$(mktemp -d)"
git init -q "$audit_root"
git -C "$audit_root" fetch -q --no-tags "$PWD" \
  3a50ffd0e2f6d80b6f8f5126b448490da27acbb0:refs/remotes/origin/main
git -C "$audit_root" checkout -q -b main FETCH_HEAD
ruby tools/public_surface_audit.rb --root "$audit_root" \
  --github ttbc-dev/ruby-mcp \
  --out docs/results/2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json \
  | tee docs/results/2026-12-26-m4-d-public-visibility-audit/audit-summary.txt
git ls-remote origin 'refs/pull/*/head' 'refs/heads/*' 'refs/tags/*'
gh api 'repos/ttbc-dev/ruby-mcp/actions/runs?per_page=100' --paginate --slurp
gh api 'repos/ttbc-dev/ruby-mcp/actions/artifacts?per_page=100' --paginate --slurp
gh api 'repos/ttbc-dev/ruby-mcp/actions/caches?per_page=100' --paginate --slurp
gh api repos/ttbc-dev/ruby-mcp/actions/permissions
gh api repos/ttbc-dev/ruby-mcp/actions/permissions/workflow
gh api repos/ttbc-dev/ruby-mcp/actions/permissions/artifact-and-log-retention
gh api repos/ttbc-dev/ruby-mcp/branches/main/protection
gh api repos/ttbc-dev/ruby-mcp/hooks
gh api repos/ttbc-dev/ruby-mcp/actions/secrets
gh api repos/ttbc-dev/ruby-mcp/environments
gh api repos/ttbc-dev/ruby-mcp/keys
gh api repos/ttbc-dev/ruby-mcp/collaborators
gh api repos/ttbc-dev/ruby-mcp/vulnerability-alerts
gh api repos/ttbc-dev/ruby-mcp/automated-security-fixes
gh api 'repos/ttbc-dev/ruby-mcp/secret-scanning/alerts?per_page=1'
gh api 'repos/ttbc-dev/ruby-mcp/code-scanning/alerts?per_page=1'
# One representative latest macOS cross-platform artifact (API id
# 17840369762) and one Scaffold run log archive (run id 51764929902)
# were downloaded to a temporary directory, inspected for redacted
# path/category counts, and discarded.
mise exec ruby@4.0.10 -- ruby tools/check.rb 2>&1 \
  | sed "s|${HOME}|\\\$HOME|g" \
  | tee docs/results/2026-12-26-m4-d-public-visibility-audit/check-cruby-4.0.10.txt
mise exec ruby@3.4.13 -- ruby tools/check.rb 2>&1 \
  | sed "s|${HOME}|\\\$HOME|g" \
  | tee docs/results/2026-12-26-m4-d-public-visibility-audit/check-cruby-3.4.13.txt
```

- Input/fixture provenance: the baseline scan covers every tracked
  file in the isolated `3a50ffd0` checkout and every blob in that
  checkout's git object database (353 reachable commits, 2,697
  reachable blobs, 0 unreachable blobs), its local/remote-tracking refs
  and commit metadata/messages. GitHub scan covers all Issues/PRs (93),
  issue comments (105), PR review comments (854), PR reviews (572) and
  all repository Actions/release/tag/settings endpoints listed above
  (a live snapshot on the audit date, including this PR's own
  discussion). The tool self-test uses synthetic temporary git
  fixtures; no sensitive value is copied into repository evidence.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Secret-material scan (working tree, all reachable history blobs, baseline object DB, commit messages, GitHub text) | Zero token prefixes, auth-header values, private-key blocks, credential assignments or credential/dotenv path names | Zero in every scope (`security_findings: NONE`); no rotation is indicated by repository content | PASS | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json), [audit-summary.txt](2026-12-26-m4-d-public-visibility-audit/audit-summary.txt) |
| Git surface inventory | Tracked tree, refs, PR heads, tags, LFS/submodules, archives identifiable | Baseline 1,315 tracked files; 353 reachable commits; 2,697 reachable blobs (0 unreachable in the isolated baseline object set); isolated baseline checkout has 1 local branch and 1 remote-tracking ref, while `git ls-remote` inventories the live remote heads/PR refs; 0 tags; no LFS attributes, no submodule gitlinks, no tracked archives/binaries; baseline checkout clean | PASS | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json), `git ls-remote` command above |
| Tracked working-tree public hygiene | No private/local references in surfaces becoming public | Local home-directory paths in 309 files (822 hits, concentrated in historical results logs/JSON; this issue's check logs are HOME-normalized); historical internal spike repository references in 13 files (29 hits); private TTBC repository references in 6 files (9 hits); private CI provider references in 38 files (90 hits); 0 personal webmail matches in file content | FAIL (blocker B1) | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json) |
| Reachable history hygiene and commit metadata | No private/local identifiers exposed by full visibility | History blobs: local home-directory paths in 616 paths (1,683 hits); internal spike references in 87 paths (227 hits); private TTBC repository references in 50 paths (64 hits); private CI provider references in 238 paths (576 hits); the baseline object DB has the same category classes and no secret material (0 unreachable blobs in the isolated baseline checkout); 335 of 353 baseline commits carry a personal webmail-domain author/committer address (48 commits use noreply); commit messages mention the CI provider in 2 commits and private TTBC repository references in 0 after excluding GitHub merge branch-name refs | FAIL (blocker B2) | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json) |
| GitHub Issues/PRs/comments/reviews/releases/tags/wiki/discussions | No private/local references in public-visible text; no releases/tags/wiki surprises | 93 issues+PRs, 45 PRs, 105 issue comments, 854 review comments, 572 reviews (1,624 text items): 3 review comments with local home-directory paths (7 hits), 2 items with internal spike references (2 hits), 33 items with private TTBC repository references (46 hits), 36 items with private CI provider references (83 hits), 31 items with non-public URLs (64 hits); 0 secret material; 0 releases, 0 tags; wiki/pages/discussions disabled | FAIL (blocker B3) | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json) |
| Actions runs, logs, artifacts, caches | No retained private-visible logs/artifacts; retention bounded | 436 completed runs (406 success, 22 cancelled, 8 failure; 231 PR, 143 push, 62 dispatch); 246 artifacts, 0 expired, 2,471,828,610 bytes (117 Linux + 117 macOS cross-platform + 12 readiness artifacts); 0 caches; retention 90 days; sampled latest macOS artifact contains 172 local home-directory path occurrences; sampled Scaffold log archive names private CI runner labels | FAIL (blocker B4) | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json), [audit-summary.txt](2026-12-26-m4-d-public-visibility-audit/audit-summary.txt) |
| Outbound dependencies and links | Baseline local dev/CI usable without private access or secrets; links resolve publicly | Local `ruby tools/check.rb` and `make check` use CRuby stdlib only; native CI fetches public `matz/spinel`, `modelcontextprotocol/ruby-sdk`, RubyGems and npm Inspector only, and workflow files reference no secrets; however active workflows target private CI provider runners (owned by #72) and docs link/mention private TTBC repositories; no public-repo-only baseline is yet in place | FAIL (blocker B5) | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json), `.github/workflows/native.yml`, `.github/workflows/scaffold.yml` |
| Repository settings and security posture | Least-privilege public-ready settings; no private webhook; protection/alerts configured | Private repo, default branch `main`, issues/projects enabled, wiki/pages/discussions disabled, `allow_forking` false, no branch protection (private-plan API 403), Actions enabled with `allowed_actions: all` and `sha_pinning_required: false`, default workflow token read-only, 0 secrets/environments/deploy keys, 1 admin collaborator, 1 active repository webhook to an internal host for `pull_request` (URL/secret redacted), vulnerability alerts/Dependabot disabled or unavailable, secret/code scanning unavailable/disabled, 90-day artifact/log retention | FAIL (blocker B6) | [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json) |
| Generated artifacts and final candidate | No tracked generated archives; final binary metadata normalized or explicitly accepted | No tracked archives/binaries and no build/tmp output in the checkout; historical M3/M4-C evidence preserved; recorded M4-C candidate inventory shows build-host path metadata in compiled binary strings (repo-root 13, Spinel-prefix 58, home 71 occurrences); the #73 release candidate does not exist yet and must be rebuilt after remediation and re-audited | FAIL (carried item B7) / NOT RUN (final candidate) | [embedded-inventory.json](2026-12-24-m4-c-licensing/embedded-inventory.json) |
| M4-C (#69) coordination | License/notice evidence preserved; no private references in distributed archives; repository-only provenance reconciled | #69 source/archive notice gates pass and distributed `NOTICE`/`THIRD_PARTY`/`README.dist.txt` exclude private references; repository-only provenance/AGENTS/tests/tooling still encode private repository names and historical source links and are included in blocker B1/B2; provenance claims must be preserved when redacting (neutral repository-only wording or a restricted provenance store) | FAIL (coordination blocker B1/B2) | [docs/provenance-audit.md](../provenance-audit.md), [docs/licensing.md](../licensing.md), [public-surface-audit.json](2026-12-26-m4-d-public-visibility-audit/public-surface-audit.json) |
| `ruby tools/check.rb` @ CRuby 4.0.10 | all legs green including new audit self-test/test | all green (syntax, smoke, probes, product tests, pins, self-tests including public-surface audit, doc links) | PASS | [check-cruby-4.0.10.txt](2026-12-26-m4-d-public-visibility-audit/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` @ CRuby 3.4.13 | all legs green | all green | PASS | [check-cruby-3.4.13.txt](2026-12-26-m4-d-public-visibility-audit/check-cruby-3.4.13.txt) |
| Final native candidate / Linux x86-64 re-audit | Re-run after #73 rebuild and after remediation | Not executed: no product source/native artifact changed here and the release candidate is not built until #73 | NOT RUN | — |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. Note that
the FAIL status is the honest public-visibility gate result while the
listed blockers await maintainer-approved restricted remediation; the
audit itself, its fixture self-tests and both CRuby check legs PASS.

## Blocker findings and restricted remediation proposals

No sensitive values (actual private repository names, local paths,
email addresses, private/internal URLs, webhook endpoints, comment
text or matched line contents) are recorded in this document or its
tracked evidence. Detailed sensitive audit evidence must be held in a
maintainer-approved private store outside surfaces becoming public
before any visibility change; that store is not yet designated, which
is part of the required maintainer checkpoint.

- **B1 — Tracked tree contains non-public references.** Current tracked
  docs/provenance, tests, tooling and historical evidence carry private
  TTBC repository names, historical private spike repository names,
  local home-directory paths and private CI provider references.
  Remediation options requiring explicit maintainer decision:
  (a) sanitize the working tree (neutral provenance wording, remove
  private names/links, normalize local paths while preserving evidence
  claims — do not falsify historical results and keep license/notice
  provenance honest); and (b) rewrite history or publish from a new
  sanitized public mirror so earlier revisions do not retain the same
  strings. Either option changes public-history identity; preserved
  M0/M1/M2 evidence claims and commit-SHA citations must be reconciled.
- **B2 — Full history and commit metadata expose identifiers.**
  Visibility exposes all 353 reachable baseline commits plus PR refs (and
  GitHub may retain old commit/PR objects after a same-repo rewrite).
  The history contains the same private/path categories in 616 paths
  and a personal webmail-domain address in 335 commit metadata entries.
  A same-repository history rewrite alone may not remove objects
  reachable through PR refs/cached views. Recommended decision:
  evaluate a **fresh public mirror** (sanitized tracked tree plus
  rewritten/squashed history or an approved replacement history) while
  keeping the original private repository as the restricted archive,
  versus an approved `git filter-repo`-style rewrite plus GitHub cache/
  PR-ref cleanup. Either way, do not rewrite/deletion until the
  maintainer approves that exact operation, and complete it before #73
  candidate freeze. If author metadata exposure is not accepted,
  replace commit identity with the maintainer-approved public identity
  in the same approved rewrite.
- **B3 — GitHub Issues/PRs/comments/reviews contain non-public
  references.** 93 issues/PRs and their comment/review bodies contain
  local paths, private-repository/CI references and internal URLs.
  Remediation: edit/remove or move to a sanitized public mirror before
  visibility, under maintainer-approved restricted remediation; keep a
  restricted copy of the original discussion record outside the public
  surface. Preserve non-sensitive decision records and approval text.
- **B4 — Actions logs/artifacts remain attached and unexpired.**
  246 artifacts (~2.47 GB) and 436 run log records are within the
  90-day retention window; sampled artifact/log content contains
  local home-directory paths and private CI runner metadata. Before
  visibility, approve deletion/expiry of all artifacts (and caches,
  currently 0) and log cleanup/sanitization; a clean public mirror
  avoids retaining them. Deletion is irreversible and requires explicit
  maintainer approval for the exact operations; no artifacts/logs were
  deleted here.
- **B5 — Outbound links and CI runner dependency.** Documentation links
  to a private TTBC repository and references private repositories;
  the active workflows require private CI provider runner labels until
  #72 replaces them with standard GitHub-hosted runners (verifying
  target architectures). Baseline local/CRuby builds use only public
  dependencies and no secrets; preserve that property when #70/#71/#72
  land. No secret or privileged access is required for `make check`
  once the pinned native toolchain is installed from public upstreams.
- **B6 — Repository settings/webhook/security posture.** Remove or
  redirect/rotate the active internal webhook before visibility (its
  URL/secret are redacted), configure branch protection and security
  features after publication eligibility (the private-plan API cannot
  query protection), review Actions `allowed_actions`/SHA-pinning
  (owned by #72 least-privilege hardening), and confirm no webhook
  secret or internal endpoint becomes reachable/abused by public
  events. No credential value was found in repository content, but the
  webhook secret/endpoint remains a settings-side review item.
- **B7 — Build-host metadata carried from #69/M3.** The recorded M4-C
  candidate compiles absolute build-host path strings into method/
  backtrace metadata (13 repo-root, 58 Spinel-prefix, 71 HOME
  occurrences); not runtime file access and not a license blocker, but
  a public-surface hygiene item. Normalize/strip these strings or have
  the maintainer explicitly accept the residual metadata, then rebuild
  the final candidate and re-run the inventory + this audit in #73.
- **B8 — Restricted evidence store not yet established.** The
  maintainer must designate a private store outside surfaces becoming
  public for the detailed audit findings (matched identifiers, local
  paths, comment excerpts, webhook host, personal email) and record
  the audit/irreversible operation approval in #70 without sensitive
  details. This agent did not create, copy to, or commit any sensitive
  detail into this record.

## Out of scope and limitations

- The audit is bounded by documented pattern classes and structural
  inventory + representative content samples; it is not a proof that
  no unknown secret or semantic private-business detail exists. Manual
  maintainer review of the flagged surfaces is required before
  visibility change.
- GitHub Actions logs/artifacts were inventoried across all runs and
  artifacts; one latest macOS cross-platform artifact and one
  representative Scaffold run log archive were downloaded and content-
  sampled, not every byte of all 246 artifacts/436 run log archives. All
  retained artifacts/logs are therefore treated as unsafe until
  deleted/cleaned under approved remediation.
- Organization-level GitHub settings, installed GitHub Apps/SSO/IP
  allowlists, billing/runner credentials and the internal webhook
  receiver service are outside this repository audit; maintainer
  review is required. Private reference repositories are read-only
  and were not accessed or modified.
- External/public upstream repositories (`matz/spinel`,
  `modelcontextprotocol/*`, `ruby/json`, etc.) and their histories are
  not audited; only links/dependencies outbound from this repository
  were inspected.
- The final release candidate (`v0.1.0`), rebuilt archives/manifest
  and Linux x86-64 package verification are NOT RUN here; #73 must
  rebuild after remediation and recheck this audit against the frozen
  candidate.

## Compatibility and maintenance cost

- Adds `tools/public_surface_audit.rb` (stdlib-only scanner with
  synthetic fixture self-test, ~5 s local scan and optional read-only
  `gh` surface scan) and `test/cruby_only/public_surface_audit_test.rb`
  wired into `tools/check.rb`. No runtime dependencies, no product API
  or protocol change.
- The audit detects and redacts private-reference categories and fails
  closed on secret material or sensitive path names; it intentionally
  emits only counts/paths/item identifiers. Future public surfaces
  should run it before visibility and after remediation/final-candidate
  rebuild.

## Bounded conclusion

Proven: the repository/history/GitHub/Actions surfaces were inventoried,
secret-material scanning found no token/credential/private-key/dotenv
material in the working tree, all reachable history, local object DB,
commit messages or GitHub text, and the redacted audit tooling passes
its fixture self-tests and both CRuby 3.4.13/4.0.10 `ruby tools/check.rb`
legs. The repository is **not yet safe for public visibility**: tracked
content, full history, Issues/PRs/comments, Actions artifacts/logs,
outbound private references, repo webhook/settings and carried binary
build-path metadata contain unresolved findings. They require
maintainer review plus explicit approval for the exact restricted
remediation (including any history rewrite/deletion or separate public
mirror) before #73 candidate freeze and before any visibility change.
