# Result: M4-D public-visibility remediation (#98)

Status: **BLOCKED** for repository visibility change/publication on
carried pre-visibility conditions (webhook receiver security confirmation
and release environment protection); the public-surface remediation
re-audit itself is **PASS** for the updated tracked tree, reachable Git
history and GitHub surfaces under the recorded #98 accepted-metadata
policy and licensing grant, and the final release candidate is **NOT RUN**
(belongs to #73 candidate freeze/rebuild). Repository remains **PRIVATE**;
no tag, release, visibility change, history rewrite, Actions log/artifact
deletion, credential rotation or settings change was performed. No sensitive values, private webhook endpoints or
credential excerpts are recorded in this document or its tracked
evidence; detailed evidence is held in the local restricted store
reported directly to the maintainer.

Issue: #98 (follow-up to #70, which remains closed with its historical
record). Baseline: `origin/main` `d21b265` including the #96 follow-up
verification report, reproducer fixtures and logs merged via PR #100.
Prior baseline records preserved:
[2026-12-26-m4-d-public-visibility-audit.md](2026-12-26-m4-d-public-visibility-audit.md)
and
[2026-12-28-m4-d-visibility-reconciliation.md](2026-12-28-m4-d-visibility-reconciliation.md).

## Reproduction

- Date: 2026-12-29; host: macOS arm64 local + read-only GitHub API.
- Redacted scanner: [tools/public_surface_audit.rb](../../tools/public_surface_audit.rb)
  (schema `public-surface-audit/2`): still detects every metadata/secret
  category across the working tree, reachable history blobs, commit
  messages and GitHub text, fails closed on secret material, sensitive
  path names, unrecognized non-public URLs and unresolved metadata
  (including email addresses in content), and records explicit
  dispositions for maintainer-accepted metadata plus exact-body-hash
  reviewed false positives.
- Commands (local paths normalized; restricted-store path omitted):

```sh
ruby tools/public_surface_audit.rb --self-test
audit_root=$(mktemp -d)
git init -q "$audit_root"
git -C "$audit_root" fetch -q --no-tags "$PWD" \
  "$(git rev-parse HEAD):refs/heads/issue-98-agent"
git -C "$audit_root" fetch -q --no-tags "$PWD" \
  'refs/remotes/origin/*:refs/remotes/origin/*'
git -C "$audit_root" checkout -q issue-98-agent
ruby tools/public_surface_audit.rb --root "$audit_root" \
  --out docs/results/2026-12-29-m4-d-public-visibility-remediation/tracked-audit.json
tmp=$(mktemp -d)
git init -q "$tmp"
git -C "$tmp" -c user.email=audit@example.com -c user.name=audit \
  commit -q --allow-empty -m audit-root
ruby tools/public_surface_audit.rb --root "$tmp" \
  --github ttbc-dev/ruby-mcp --out <evidence>/github-audit.json
gh api 'repos/ttbc-dev/ruby-mcp/actions/runs?per_page=100' --paginate --slurp
gh api 'repos/ttbc-dev/ruby-mcp/actions/artifacts?per_page=100' --paginate --slurp
gh api 'repos/ttbc-dev/ruby-mcp/actions/caches?per_page=100' --paginate --slurp
# Each accessible run log/artifact was downloaded through the read-only
# GitHub API into the restricted local store and scanned recursively
# (zip/tar/gz/bz2/xz; nested archive depth <= 6; per-entry cap 128 MiB)
# for credential, private-key, auth, URL and metadata categories.
ruby tools/notice_inventory.rb
ruby tools/notice_inventory.rb --self-test
ruby test/cruby_only/license_notice_test.rb
ruby test/cruby_only/public_surface_audit_test.rb
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
```

## B1–B8 reconciliation

| Finding | Maintainer decision (#98) | Completed disposition / evidence | Status |
| --- | --- | --- | --- |
| B1 tracked tree / private-source rights | Accept non-sensitive historical metadata; approve dual licensing of the 13 TTBC-owned historical spike files under MIT OR Apache-2.0. | Applied the 13-file grant in `NOTICE`, `THIRD_PARTY.md`, `docs/provenance-audit.md`, `docs/licensing.md`, ADR 0007 and automated notice/embedded inventory checks; exact 13-file inventory and provenance preserved; secret scan clean with only accepted non-secret metadata. | ACCEPTED |
| B2 Git history and personal commit email | Preserve existing history; accept maintainer personal author/committer email metadata only. | History preserved unmodified; re-audit found 374 personal-email commits in author/committer metadata classified ACCEPTED; email matches in file contents, GitHub text or commit message bodies remain unresolved/fail-closed; secret-material categories zero across reachable history and commit messages; no rewrite. | ACCEPTED |
| B3 Issues/PRs/comments/reviews | Preserve non-sensitive discussion/decision records; re-audit for genuinely sensitive content. | Re-scanned 101 issues+PRs / 1,784 text items across GitHub surfaces; secret categories zero except 2 prose regex matches in one PR #93 review comment reviewed as exact-body-hash false positive; accepted historical metadata only; no confidential values found. | PASS |
| B4 Actions logs/artifacts | Conditionally accept retention after additional confidential-information scan; no deletion; report coverage/limitations. | Full accessible inventory fetched and scanned recursively: 269/269 retained artifact archives and 470/470 run log archives downloaded and scanned (including 4 nested archive members); 0 inaccessible, 0 capped/truncated, 0 archive/read errors. No secret/credential/private-key/auth material or unknown non-public URLs found; only accepted local-path/vendor/internal-reference metadata. No logs/artifacts deleted. | PASS |
| B5 outbound links / CI dependency | Keep public GitHub-hosted CI/dependencies; preserve non-sensitive historical references/provenance. | Active workflows use standard GitHub-hosted `ubuntu-24.04`/`macos-15` runners, pinned actions, read-only defaults, no repository secrets, no private-runner dependency; current Scaffold/Native runs recorded below; residual historical references classified accepted metadata. | PASS |
| B6 internal webhook / security settings | Identify purpose/ownership/dependencies; disable only if confirmed unnecessary; other security settings remain approval-gated. | One active internal webhook receives `pull_request` events and returned recent deliveries (37×200, 10×500, 1×502); receiver ownership/consumers could not be proven unnecessary, so it was **preserved**. Required receiver security measures are **not yet confirmed complete** and are carried as mandatory pre-visibility conditions (see below); no endpoint/secret recorded; release environment protection proposal awaits explicit maintainer approval. | BLOCKED (maintainer confirmation required) |
| B7 embedded build-host path metadata | Accept non-sensitive static build-host path metadata; recheck final candidate. | Accepted as non-sensitive static compile-path metadata (not runtime private access); final v0.1.0 candidate rebuild and metadata recheck remain **NOT RUN** and belong to #73. | ACCEPTED |
| B8 restricted evidence storage | Use a local private directory outside the repository; never commit/post sensitive contents. | Created a local access-restricted directory outside the repository (mode 0700, files 0600) and stored detailed audit inputs/findings there; only redacted summaries/decisions are tracked in this record; location reported directly to the maintainer only. | PASS |

## Licensing remediation (13 files)

The maintainer-approved grant licenses the exact 13 TTBC-owned historical
spike files listed in `docs/provenance-audit.md` section 2 under the
project **MIT OR Apache-2.0** dual license (Copyright (c) 2026 TTBC):

- `experiments/toolchain/set_select_dispatch_fail.rb`
- `experiments/toolchain/set_select_dispatch_include_fail.rb`
- `experiments/toolchain/set_select_dispatch_ordered_pass.rb`
- `experiments/toolchain/set_select_via_implicit_caller.rb`
- `experiments/toolchain/stored_block_ensure.rb`
- `tools/slice_dist_name.sh`
- `tools/dist_name.sh`
- `tools/package_slice.sh`
- `tools/package.sh`
- `tools/inspect_package.sh`
- `tools/clean_runtime_smoke.sh`
- `tools/product_clean_smoke.sh`
- `tools/measure.py`

Consistency updates:

- `docs/provenance-audit.md` records the #98 grant, exact 13-file table
  with original source revisions/modifications and removes the obsolete
  repository-only reuse restriction while keeping repository-only
  provenance.
- `docs/licensing.md`, `NOTICE`, `THIRD_PARTY.md` and ADR 0007 apply the
  same grant consistently and keep third-party/embedded components under
  their own terms with exact upstream license texts.
- `tools/notice_inventory.rb`, `tools/embedded_inventory.rb` and
  `test/cruby_only/license_notice_test.rb` enforce the new markers/digests
  and the exact 13-file inventory; embedded inventory evidence was
  refreshed after the notice digest update and remains PASS with 0
  release blockers.
- Original authorship, source provenance and modification history are
  preserved; no third-party/conflicting rights were found in audited
  scope.

## Retained CI logs and artifacts scan

Inventory (read-only GitHub API snapshot captured after the implementation CI and release rehearsal, 2026-12-29T08:12 JST): 269 artifacts totaling 2,793,098,115 bytes (0 expired), 470 workflow runs (all completed), 0 caches, 90-day retention. Baseline snapshot before this remediation's verification runs was 259 artifacts/467 runs; the 10 artifact and 3 run-log deltas were scanned in the same pass. Subsequent docs/evidence-only follow-up pushes trigger only Scaffold logs for the same check invocation and are outside this bounded snapshot.

Coverage and limitations:

- All accessible retained archives were scanned member-by-member: 269/269 artifact zips (23,544 members including 4 nested archive members, 6,414,723,473 uncompressed bytes) and 470/470 run-log zips (3,110 members, 82,313,196 uncompressed bytes); 0 inaccessible, 0 capped/truncated entries, 0 read/archive errors. All member bytes including binaries and nested archive contents were scanned.
- Scanner inspects raw member bytes and recursively scans nested
  zip/tar/gzip/bzip2/xz archives up to depth 6 with a 128 MiB per-entry
  cap; unsupported/capped entries and download/status limitations are
  counted rather than treated as verified clean.
- No log or artifact was deleted; retention remains 90 days.
- Findings: No `secret_token`, `secret_auth_header`, `secret_private_key`, `secret_credential_assignment` or `secret_jwt` matches; no unknown non-public URL host classes. Detected non-secret metadata was limited to accepted categories: artifact local filesystem paths (239 archives, 242,700 hits) and historical CI vendor references (40 archives, 40 hits); run-log local paths (453 logs, 53,576 hits), historical vendor references (432 logs, 47,676 hits) and non-sensitive internal repository references (431 logs, 1,307 hits). Thirteen reviewed non-sensitive URL host classes (public GitHub blog and GitHub Actions results-storage endpoints without query credentials) were reviewed and accepted as non-sensitive GitHub infrastructure metadata. No genuinely sensitive information was found; detailed paths/hosts remain only in the restricted store.
- Redacted machine summary:
  [ci-retained-scan.json](2026-12-29-m4-d-public-visibility-remediation/ci-retained-scan.json).
  Detailed per-item/path/host review remains in the restricted store.

## Internal webhook investigation and disposition

- Current configuration summary (redacted): one active repository webhook
  with `content_type=json`, `insecure_ssl=0`, configured secret
  (`has_secret=true`), subscribed to `pull_request`, created
  2026-12-17; endpoint host/path and secret are not recorded here or in
  tracked evidence.
- Recent delivery metadata: 48 deliveries spanning 2026-12-25..28 with
  events/actions `closed`, `edited`, `labeled`, `milestoned`, `opened`,
  `synchronize`; status codes 200×37, 500×10, 502×1. An active receiver
  is responding to repository PR events, and repository/local
  configuration did not prove the integration unnecessary or identify a
  safe removal path.
- Disposition: **preserved** (do not disable when necessary/uncertain).
  Required security measures for the maintainer/owner before public
  visibility: confirm receiver ownership and that taisan/coding-worker or
  other TTBC automation still expects these events; verify and enforce
  `X-Hub-Signature-256` HMAC validation with the configured secret;
  restrict accepted events/actions and ignore untrusted PR payload fields
  or gate untrusted authors; protect the receiver from public fork-PR
  event abuse/rate limits; monitor failures (recent 500/502) and rotate
  the secret through the approved process if compromise is suspected.
  No endpoint, secret or setting was changed here. These security
  confirmations are carried as mandatory pre-visibility conditions; the
  public-visibility gate does not authorize visibility change until the
  maintainer/owner confirms and enforces them.

## Release verification and settings

| Check | Evidence | Status |
| --- | --- | --- |
| Historical baseline Scaffold/Native CI | Earlier records: Scaffold run 52282196091 and Native run 52282196239 at `0c379f7` PASS on required targets (preserved history). | PASS (historical) |
| Current standard GitHub-hosted Scaffold CI | Run [52398501772](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52398501772) at implementation commit `e6c1a56` completed success on all four `ubuntu-24.04`/`macos-15` × CRuby 3.4.13/4.0.10 matrix legs. | PASS (current) |
| Current standard GitHub-hosted Native CI | Run [52398518004](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52398518004) at implementation commit `e6c1a56` completed success for both required targets (`ubuntu-24.04` x86-64, `macos-15` arm64) including the new fresh-checkout native quickstart step and `m3-readiness`; selected evidence in [native-quickstart-current.txt](2026-12-29-m4-d-public-visibility-remediation/native-quickstart-current.txt). | PASS (current) |
| Linux x86-64 fresh-checkout native quickstart | `tools/native_quickstart_check.rb` exports committed HEAD via `git archive` and runs the README native compile/run commands for both examples; run 52398518004 PASS on Linux x86-64 (and macOS arm64), plus local macOS arm64 PASS. | PASS (current + local) |
| Actual release workflow rehearsal (read-only) | Run [52398522593](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52398522593) at `e6c1a56`, version `0.0.0`, tag proposal `v0.0.0`, mode `dry-run`: preflight/build/verify (both targets)/readiness/promote success, `publish-draft` skipped. Real archives staged with manifest digests: darwin-arm64 `6e9e51f7cf899015791e7316503913923e8847d491103ed3428313d9718f1841` (1,151,168 B), linux-x86_64 `c5eaf00157fd1bfc00280247261beb938905a001e254b0296596e03299ebc25d` (1,495,427 B); staged manifest/checksums preserved in [release-manifest.json](2026-12-29-m4-d-public-visibility-remediation/release-manifest.json) and [release-rehearsal-SHA256SUMS.txt](2026-12-29-m4-d-public-visibility-remediation/release-rehearsal-SHA256SUMS.txt). No tag/release/upload created. | PASS (current rehearsal) |
| Release environment protection | Current `environments` count 0. Proposed (not applied; awaits explicit maintainer approval): create protected `release` environment with required reviewer maintainer `shimpeiws` (user id 328893), custom deployment branch policy limited to `main` (and `v*` tags if release dispatch uses tags), existing `publish-draft` job already binds `environment: release`, dry-run default and exact `authorize-release <tag> <source_commit>` text; verify reviewer approval flow for the sole maintainer. Proposed API fields: `reviewers=[{type: User, id: 328893}]`, `deployment_branch_policy={protected_branches: false, custom_branch_policies: true}` with branch policy `main`. | NOT RUN (maintainer approval pending) |
| Final frozen v0.1.0 candidate rebuild/re-audit | Version remains `0.0.0`; #73 must update `RubyMCP::VERSION` to approved version, rebuild/reverify both native targets, recheck build-host metadata under the accepted static-metadata policy and lock the release manifest. Historical push run 52388452653 at `2c0697d` failed only at the `m3-readiness` artifact upload step due GitHub artifact storage quota while both native target legs passed; preserved as historical evidence, with the new quota-free rehearsal run above passing. | NOT RUN (#73) |

## Remaining maintainer decisions

- Confirm and enforce the preserved webhook receiver security measures
  before any repository visibility change (ownership/dependency
  confirmation, HMAC `X-Hub-Signature-256` verification, event/action
  restriction, untrusted fork-PR safeguards/rate limits and failure
  monitoring); until then the webhook must not receive public untrusted
  PR events.
- Release environment protection for `release`: proposed (see above)
  but not applied because repository/security settings remain subject
  to explicit maintainer approval.
- Enable/confirm GitHub private vulnerability reporting and post-public
  security settings (branch protection/alerts where plan permits) at #73
  visibility preflight.
- #73 exact version/tag/source commit, real-frozen-candidate rebuild and
  re-audit, explicit publication/visibility approval remain required;
  do not start candidate freeze before #98 closure.

## Created PR and evidence

- PR: [#101](https://github.com/ttbc-dev/ruby-mcp/pull/101) from branch `issue-98-agent`, referencing #98; no sensitive values.
- Tracked evidence:
  - [tracked-audit.json](2026-12-29-m4-d-public-visibility-remediation/tracked-audit.json)
    and [tracked-summary.txt](2026-12-29-m4-d-public-visibility-remediation/tracked-summary.txt)
  - [github-audit.json](2026-12-29-m4-d-public-visibility-remediation/github-audit.json)
    and [github-summary.txt](2026-12-29-m4-d-public-visibility-remediation/github-summary.txt)
  - [ci-retained-scan.json](2026-12-29-m4-d-public-visibility-remediation/ci-retained-scan.json)
    and [workflow-runs.json](2026-12-29-m4-d-public-visibility-remediation/workflow-runs.json)
  - [release-manifest.json](2026-12-29-m4-d-public-visibility-remediation/release-manifest.json),
    [release-rehearsal-SHA256SUMS.txt](2026-12-29-m4-d-public-visibility-remediation/release-rehearsal-SHA256SUMS.txt)
    and [native-quickstart-current.txt](2026-12-29-m4-d-public-visibility-remediation/native-quickstart-current.txt)
  - check logs under
    [2026-12-29-m4-d-public-visibility-remediation/](2026-12-29-m4-d-public-visibility-remediation/)
- Historical baseline records and M4-C/M4-E/M4-F verification evidence
  remain preserved as tracked.

## Verdict for #73

GO/BLOCKED verdict: **BLOCKED** for repository visibility change and
publication until the carried maintainer conditions are completed
(webhook receiver security confirmation, release environment protection,
and #73 exact candidate/approval); **GO** for #73 preflight/candidate-freeze
preparation to build the frozen candidate and close those gates.
The #98 remediation decisions are applied, re-audited and evidenced; no
B1–B8 unresolved confidentiality blocker remains beyond the explicitly
carried B6 pre-visibility condition, and actual standard-hosted CI plus
the read-only real-artifact release workflow rehearsal passed. This does
not authorize publication, tag creation, visibility change or candidate
freeze approval; the final version update/rebuild/re-audit remains #73
work.
