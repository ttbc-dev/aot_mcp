# M4 release checklist

Status (2026-12-31, post-v0.1.1): the repository is **public** and
`v0.1.0` (2026-12-29) plus **`v0.1.1`** (2026-12-31, dual-channel GitHub
Release + RubyGems.org) are published with immutable assets. The v0.1.1
release includes Ruby 4.1 support (#103), the pure-Ruby RubyGem channel
(#104) and the comprehensive `aot_mcp` rename (#124). Publication used
the existing protected `release` environment and short-lived OIDC
Trusted Publishing; Gate 2 approval is recorded in [issue #104
comment](https://github.com/ttbc-dev/aot_mcp/issues/104#issuecomment-8238733022)
and post-release verification in
[results/2026-12-31-v0.1.1-publication.md](results/2026-12-31-v0.1.1-publication.md).
Historical status (2026-12-30, pre-v0.1.1): the next candidate was
`v0.1.1`; explicit maintainer approval was required for the actual staged
artifacts, and the first RubyGems upload additionally required
confirmation of the `aot_mcp` name claim, RubyGems account ownership,
MFA and Trusted Publishing / pending trusted publisher configuration.
History rewrite/deletion/redaction requires separate explicit maintainer
approval for that exact restricted #70 remediation under the contract
§7/§8 before it runs. Checked boxes require a tracked evidence link and
independent review, not assertion alone.

**Historical record:** sections A–D below preserve the completed
#67–#73 v0.1.0 preparation, execution and post-release evidence
(including the then-private repository visibility Gate 1 and the
initial RubyGems exclusion that was correct for v0.1.0). They are kept
as audit history and are not re-executed for `v0.1.1`. Current `v0.1.1`
procedure is section E. The release contract is
[m4-release-contract.md](m4-release-contract.md).

## A. Preparation gates (historical v0.1.0 record; #67–#72 completed)

- [ ] **#67 M4-A** — release contract, issue graph, freeze rules and
  approval gates reviewed and committed ([contract](m4-release-contract.md)).
- [ ] **#68 M4-B** — public consumer API frozen; public vs internal/
  experimental surface documented in ADR/reference; authored API/
  compatibility tests pass on CRuby 3.4.13, CRuby 4.0.10, CRuby 4.1.0 and
  pinned Spinel native binaries; no hidden dependency/dynamic loading; changed
  product source has new candidate evidence.
- [ ] **#69 M4-C** — maintainer license/copyright decisions recorded;
  `LICENSE-MIT` and `LICENSE-APACHE` added for MIT OR Apache-2.0 (TTBC)
  with explicit README wording (no gemspec/gem artifact in scope; RubyGems
  publication is excluded from the initial release); copyright/NOTICE/attribution
  files added; per-file provenance audit complete (including copied/
  derived material and MCP/SDK transition rules); embedded Spinel/
  mruby-derived notice gap and bundled `json`/ruby/json provenance
  resolved; source and native archive notice inventory checks pass;
  independent review confirms original vs third-party obligations and no
  unknown/conflicting rights remain.
- [ ] **#70 M4-D** — public-surface/history/artifact audit recorded in
  [results/2026-12-26-m4-d-public-visibility-audit.md](results/2026-12-26-m4-d-public-visibility-audit.md)
  (secret scan clean; public-visibility gate **FAIL** with tracked/reachability,
  GitHub-text, Actions, outbound-link, repo-setting and build-path metadata
  blockers pending maintainer-approved restricted remediation; detailed
  sensitive findings go only to a maintainer-approved private store). The
  remaining checklist condition applies once remediation is approved and
  completed: public-surface/history/artifact audit complete:
  tracked tree, all history/branches/tags entering public scope, Issues/
  PRs/comments, wiki/releases, Actions logs/artifacts, `docs/results`
  transcripts and generated archives inspected; private TTBC paths/
  personal identifiers/private URLs/credentials/local paths remediated
  or restricted; outbound links/build paths work without private access;
  sensitive details held only in a maintainer-approved private store
  outside repository surfaces becoming public; any sensitive detail
  present in Issues/PRs/comments, docs/results, releases/wiki, Actions
  logs/artifacts or archives redacted/removed and re-audited before
  visibility change (non-sensitive approval/decision record may stay in
  #70, never copy sensitive details into public issues/evidence);
  maintainer reviewed audit and any required irreversible
  operation; any required history rewrite/redaction explicitly approved
  by the maintainer for that exact operation before it runs and
  completed before #73 preflight; candidate rechecked after remediation.
  Re-evaluated after #71/#72 in
  [results/2026-12-28-m4-d-visibility-reconciliation.md](results/2026-12-28-m4-d-visibility-reconciliation.md)
  (follow-up #98), then reconciled with the recorded maintainer decisions
  and remediation evidence in
  [results/2026-12-29-m4-d-public-visibility-remediation.md](results/2026-12-29-m4-d-public-visibility-remediation.md):
  B1–B8 each have a recorded disposition; the 13 TTBC-owned historical
  spike files are licensed under MIT OR Apache-2.0 with provenance
  preserved; non-secret historical metadata (history, personal commit
  email, non-sensitive internal references, static build-host paths) is
  explicitly accepted while actual secrets/confidential material remain
  fail-closed; retained Actions logs/artifacts were scanned with recorded
  coverage/limitations; the active internal webhook is preserved as an
  active/uncertain integration with required security measures; detailed
  evidence is held in a local restricted store outside the repository;
  and the public-surface re-audit is **PASS** on the updated tracked tree,
  reachable history and GitHub surfaces. Per the later #73 infrastructure
  handoff, Track A webhook authorization improvements are **PASS**;
  protected `release` environment configuration and GitHub private
  vulnerability reporting (with the `SECURITY.md` fallback reporting
  route retained if the feature is unavailable) are post-public-visibility
  settings configured/verified immediately after Gate 1 and are not
  Gate 1 preconditions. This box remains unchecked only for the
  final-candidate rebuild/re-audit owned by #73 preflight and the
  applicable Gate 1/post-visibility/Gate 2 approvals.
- [ ] **#71 M4-E** — public documentation and examples complete: README
  quickstart on actual public API, static registration/schema/result/
  error/stdio/CRuby + pinned Spinel compile, independent multi-tool
  example; supported Ruby series/OS/ABI/pins/install/source/tag/example
  binary/checksum verification/build/test/limits/security bounds/
  unsupported features/troubleshooting documented; contribution guide
  with inbound dual license, bug/security reporting route, CHANGELOG and
  release notes ready for exact version, API reference/attribution links;
  every command verified from fresh checkout/extracted package on CRuby
  and both native targets; docs independently reviewed and links tested
  ([evidence](results/2026-12-26-m4-e-public-docs.md)). Fresh-checkout/
  extracted-package commands and docs review/links are verified on macOS
  arm64 (CRuby 4.0.10/3.4.13, frozen-string-literal oracle, pinned
  Spinel); Linux x86-64 native workflow run 51889053760 at source
  `3879dbb` (docs-only evidence normalization over tested revision
  `7491382`; same product source) PASS covers native product tests,
  package inspect/dist-verify/clean-runtime, wire parity, pinned real
  clients and M3 readiness, but that historical run did not run the
  CRuby-only `docs_commands_test` controls or fresh-checkout native
  quickstart command flows. #71 implementation merged (PR #94);
  standard-hosted Scaffold CI run 52282196091 at `0c379f7` later ran
  `tools/check.rb` (including `docs_commands_test`) on `ubuntu-24.04`
  for CRuby 3.4.13/4.0.10 and passed. #98 added the fresh-checkout
  pinned-Spinel quickstart compile/run check
  (`tools/native_quickstart_check.rb`) on both Native CI target legs;
  the current run evidence is recorded in
  [results/2026-12-29-m4-d-public-visibility-remediation.md](results/2026-12-29-m4-d-public-visibility-remediation.md).
  GitHub private vulnerability reporting enablement/verification is a
  post-public-visibility setting/check under #73 (not a Gate 1
  precondition); the existing `SECURITY.md` fallback reporting route is
  retained and verified in documentation.
- [ ] **#72 M4-F** — public GitHub Actions CI and artifact-bound release
  automation complete: no active Blacksmith runner (standard
  GitHub-hosted runners for actual target architectures), CRuby matrix/
  pins/native tests/artifact verification/#21 dedup preserved, least
  privilege/pinned reviewed actions/bounded timeouts/untrusted-PR
  isolation/no secrets for public test gates, build vs publish authority
  separated, exact-commit candidate build with approved notices/
  checksums/manifest, extracted-artifact verification on both targets,
  exact verified byte promotion without rebuild; private-safe dry run +
  negative controls (wrong/missing platform, mismatched tag/commit,
  manifest/hash substitution, absent results, timeout, failed job) pass;
  no published release/tag/visibility change before approval. Workflow
  policy, release tools and dry-run/negative-control evidence are
  recorded in [results/2026-12-26-m4-f-public-ci-release.md](results/2026-12-26-m4-f-public-ci-release.md);
  #72 implementation merged in PR #95. Actual standard GitHub-hosted
  Scaffold CI run 52282196091 and Native run 52282196239 at `0c379f7`
  completed success on the required targets; the final frozen-candidate
  rebuild/Native run remains NOT RUN and belongs to #73. #98 dispatched
  the actual read-only release workflow rehearsal on real native
  artifacts (dry-run mode, no publication) and current standard-hosted
  Scaffold/Native runs; results and exact run IDs are recorded in
  [results/2026-12-29-m4-d-public-visibility-remediation.md](results/2026-12-29-m4-d-public-visibility-remediation.md).
  Independent review, the maintainer runner-switch/release authorization
  checkpoints and the post-visibility M4-G recheck remain required before
  this box is checked. Per the #73 infrastructure handoff (2026-12-29),
  Track A webhook authorization improvements are **PASS**; Track B
  protected `release` environment configuration is **Decision Complete /
  Deferred Until Public Visibility** on GitHub Free (private-period
  environment protections are unavailable; `release-draft` execution is
  prohibited while private, and the approved settings are applied and
  verified immediately after the approved public visibility change and
  before any `release-draft` run).

## B. Release freeze and preflight (historical v0.1.0 #73 record)

- [ ] Record explicit maintainer approval of the #73 contract/checklist
  amendment (separate visibility/publication gates, deferred post-
  visibility release-environment protection, tag-creation order, and no
  reuse of dry-run artifact approval) before candidate freeze.
- [ ] Reconcile #67–#72 and all M3 conditions/limitations; confirm no
  hard blocker in contract §6 remains open under the two-gate model.
  Carried status: Track A webhook authorization improvements **PASS**;
  Track B protected `release` environment and GitHub private
  vulnerability reporting are deferred to immediately after approved
  public visibility (the latter retaining the `SECURITY.md` fallback
  route if unavailable) and are not Gate 1 preconditions; Gate 2 or
  post-visibility-only settings never block Gate 1.
- [ ] Confirm any approved #70 history remediation is complete and no
  new rewrite is required; if new exposure requiring history
  rewrite/redaction is found after candidate freeze/approval, STOP, mark
  release BLOCKED and invalidate the candidate/approval; returning to
  #70 preparation requires fresh explicit maintainer approval for that
  exact operation, then a rebuilt candidate, new freeze and reapproval.
- [ ] Confirm sensitive #70 details are held in a maintainer-approved
  private store outside repository surfaces becoming public, and any
  sensitive detail in public-scope surfaces is redacted/removed and
  re-audited before visibility change.
- [ ] Confirm the exact version and tag (`v0.1.0` proposal; maintainer
  confirms exact). `lib/ruby_mcp/version.rb` (`RubyMCP::VERSION`) is set
  to `0.1.0` in release preparation and `tools/dist_name.sh`, asset
  filenames and `serverInfo.version` match it; candidate rebuild/freeze
  remains pending the contract amendment landing in `main` and final
  candidate verification.
- [ ] Then lock/freeze the exact release candidate source commit/tree
  (after the version update and rebuild) with toolchain pins and release
  manifest fields/assets/digests; any later input change requires
  rebuild, re-freeze and reapproval.
- [ ] Rebuild/reverify from frozen inputs after any source/packaging/
  license/docs/CI change; do not reuse stale M3 candidate hashes.
- [ ] Run required CRuby 3.4.13, 4.0.10 and 4.1.0 checks (+ separate 4.1.0
  frozen-string-literal oracle; Spinel compiler build host remains 4.0.10; the
  earlier 4.0.10 oracle comparison is retained), native product tests at pinned Spinel,
  both native package targets (macOS 15 arm64 + Linux x86-64), real
  clients, clean-runtime/dependency allowlist, embedded license/notice
  inventory, measurements and evidence-bound release verification.
- [ ] Prove release asset bytes match the frozen release manifest
  (SHA256/bytes/source commit/source tree); no wrong/missing platform,
  manifest/hash substitution, stale/absent results, timeout or failed
  job can pass.
- [ ] Independent review of checklist, evidence, negative controls,
  public audit and distribution claims; record GO/BLOCKED recommendation
  with candidate asset names, open limitations and blockers. Actual
  publication asset digests are fixed at Gate 2 from the `release-draft`
  staging; dry-run artifact digests/approval are not reused.
- [ ] Record explicit maintainer **Gate 1** approval in #73 naming the exact
  frozen candidate source commit/tree/version/tag and authorizing the
  repository public visibility change (plus immediately following
  post-visibility configuration/verification of the protected `release`
  environment and GitHub private vulnerability reporting, retaining the
  `SECURITY.md` fallback route if unavailable). Gate 1 does not require
  Gate 2 approval or any feature available only after public visibility,
  does not authorize tag creation, and does not authorize publication.
  **If approval is absent or any applicable Gate 1 blocker remains: STOP
  — release is BLOCKED and repository remains private.**

## C. Execution (historical v0.1.0 record)

- [ ] **Gate 1 execution:** authorized operator changes repository
  visibility to public per approved scope (after confirming #70's
  sensitive-detail redaction/re-audit is complete). No tag, release or
  publication occurs at this step.
- [ ] Immediately after public visibility, create/configure the protected
  `release` environment with the approved settings (required reviewer
  `shimpeiws`, `prevent_self_review: false` for the sole maintainer,
  `can_admins_bypass: false`, deployment branch policy `main` only, wait
  timer `0`, no environment secrets) and verify protection via read-only
  API/UI. Do not execute `release-draft` before verification; the release
  workflow's `release-draft` preflight also runs
  `tools/release_environment_gate.rb` and fails closed unless the
  repository is public and the protected environment/branch policy are
  verified, before build/promote/publish-draft authority runs;
  `publish-draft` re-verifies the same gate before `release_publish.rb`
  creates the draft.
- [ ] Also immediately after public visibility, enable/verify GitHub
  private vulnerability reporting for the now-public repository and
  record the result; if GitHub reports the feature unavailable, record
  that read-only disposition and keep the documented `SECURITY.md`
  fallback reporting route. Do not publish the release until this
  verification/record is complete; this item never blocks Gate 1.
- [ ] After protected-environment verification and post-visibility
  vulnerability-reporting verification/record, dispatch `release-draft`
  for the exact frozen version/tag/source commit and exact authorization
  text; its read-only preflight/build/verify/readiness/promote jobs
  produce and stage the exact publication bytes. `release-draft` is
  prohibited while the repository is private.
- [ ] After staging completes and before environment approval, record
  explicit maintainer **Gate 2** publication approval in #73 naming that
  exact workflow run, staged release manifest/SHA256SUMS and asset
  digests, exact tag target commit and publication channels; do not reuse
  approval of a dry-run or earlier build artifact.
- [ ] After Gate 2 approval and staging completion, create/push the tag at
  the exact frozen source commit (tag creation occurs after staging and
  before environment approval; current workflow preflight/promote accept
  an absent tag and reject a mismatched tag, and `release_publish.rb`
  requires the existing matching tag only when `publish-draft` executes).
- [ ] Approve the protected `release` environment for that `publish-draft`
  job; `release_publish.rb` revalidates authorization, tag, staging
  digests/evidence and creates a draft release from exactly the approved
  staged assets. Publish that approved draft release with exactly the
  approved assets/checksums/manifest/notices/release notes. No
  unauthorized channel (RubyGems/npm/other registries), no retagging, no
  asset rebuild/substitution, and no history rewrite/delete during
  execution. Any approved #70 remediation was completed before candidate
  freeze; if new exposure requiring history rewrite appears during
  execution, STOP — do not rewrite; release is BLOCKED and the current
  candidate/approval is invalid; returning to #70 preparation requires
  fresh explicit maintainer approval for that exact operation, then
  rebuild/re-freeze/reapproval.
- [ ] Confirm no active Blacksmith runner remains, public CI is
  configured least-privilege, no secrets are required for public test
  gates, and release build/publish authority remains separated.

## D. Post-release verification (historical v0.1.0 record)

- [ ] Repository is publicly accessible; exact tag resolves to the
  approved source commit.
- [ ] GitHub release assets listed match approved filenames/SHA256/bytes;
  source/license/NOTICE/attribution files are accessible.
- [ ] Quickstart/source entry point works from a fresh public environment
  without private access/credentials; documented example server builds
  and serves the expected MCP 2025-11-25 responses on CRuby and native
  targets as applicable.
- [ ] Published native example packages run on the documented platforms
  (macOS 15 arm64, Ubuntu 24.04 x86-64) and match the manifest.
- [ ] Docs/license/attribution/release-note links resolve publicly and
  claims match verified evidence; known limitations are disclosed.
- [ ] Public GitHub-hosted CI workflows are active and green on the
  released source; no Blacksmith runner remains active.
- [ ] GitHub private vulnerability reporting is verified active on the
  public repository (or the recorded unavailable disposition and
  `SECURITY.md` fallback route are documented and accessible).
- [ ] Record the release result (date, version/tag/commit, asset SHA256s,
  evidence links, exercised commands, outcome) under `docs/results/` and
  update `docs/roadmap.md`/README with honest support claims; if any
  post-release check fails, record BLOCKED/FAIL and remediate via a new
  approved release (never mutate published immutable assets).

## E. v0.1.1 RubyGems packaging and dual-channel publication (issue #104)

Status (2026-12-31): **COMPLETE / published** — `aot_mcp` v0.1.1 was
published from exact approved staged artifacts on GitHub Release (tag
`v0.1.1`, commit `3298425be4127a0bd43b8f968291064de041306c`, 14 assets,
published `2026-12-31T00:02:32Z`) and RubyGems.org (`aot_mcp` 0.1.1,
SHA256 `b6c23331d36cba97ad6a5a611a9dde2c622aa6ce902f1860b79b53b66ed0937d`,
version created `2026-12-31T00:02:48.268Z`). Gate 2 approval: [issue #104
comment](https://github.com/ttbc-dev/aot_mcp/issues/104#issuecomment-8238733022).
Post-release verification and evidence:
[results/2026-12-31-v0.1.1-publication.md](results/2026-12-31-v0.1.1-publication.md).
The earlier v0.1.0 RubyGems exclusion remains a historical record in
sections A–D.

- [x] Maintainer approves the gem name/namespace `aot_mcp` (require name
  `aot_mcp`) and the first-claim/ownership plan after reviewing the
  read-only RubyGems.org availability/collision check and alternatives
  ([2026-12-30 packaging evidence](results/2026-12-30-rubygems-packaging.md)
  retained historically; renamed availability/migration evidence in
  [results/2026-12-30-aot-mcp-rename.md](results/2026-12-30-aot-mcp-rename.md)).
  Confirm RubyGems account ownership, MFA enabled, and Trusted Publishing
  (pending trusted publisher for the first upload with the account ID, or
  existing trusted publisher) bound to canonical `ttbc-dev/aot_mcp`,
  workflow `rubygems.yml`, environment `release`. No name claim,
  ownership/account change or publication occurs before this approval.
- [x] Common v0.1.1 candidate combines the completed #103 Ruby 4.1
  support (merged on `main`) with the #104 packaging branch; fresh
  install/wire/uninstall/reinstall/Bundler evidence covers pinned CRuby
  3.4.13, 4.0.10 and 4.1.0, and all native targets/source-tree/native
  archive checks are rebuilt and re-run from the same frozen source
  commit/tree/version.
- [x] Clean-checkout gem build binds `AotMCP::VERSION` (`0.1.1`), tag
  `v0.1.1`, allowlist `packaging/gem_files.txt`, manifest SHA256, gem
  bytes/SHA256, dependency metadata (zero runtime/development deps,
  stdlib `json` default gem review) and public surface. Release evidence
  is bound to the exact pinned patches in `docs/pins/toolchain.json`
  (3.4.13, 4.0.10, 4.1.0; same-series unverified patches, missing,
  duplicate or extra reports are rejected fail-closed), without
  conflating that evidence gate with the consumer gem requirement
  `>= 3.4`. Packaging negative and positive controls pass for all
  supported CRuby series.
- [x] Dual-channel staging (`release.yml` native artifacts + `rubygems.yml`
  gem artifact) verifies exact bytes/SHA256SUMS, records source/tag/
  version, artifact IDs and digests, and binds the gem manifest,
  install-report digests and matching GitHub native assets/release notes
  to one common source commit before any upload; no rebuild or
  substitution after approval.
- [x] Security configuration verified before any `publish-gem` run:
  public repository; existing protected `release` environment re-verified
  via `tools/release_environment_gate.rb` (required reviewer `shimpeiws`,
  no admin bypass, wait timer 0, `main`-only branch policy, no environment
  secrets); RubyGems account ownership and MFA; Trusted Publishing /
  pending trusted publisher configured for the first upload;
  least-privilege OIDC `id-token: write` only on `publish-gem`; no
  long-lived API token in logs or repository files.
- [x] Issue #124 repository rename and infrastructure migration executed and
  verified (2026-12-30): the live repository was renamed in place
  `ttbc-dev/ruby-mcp` -> `ttbc-dev/aot_mcp`; canonical URL/old redirects,
  clone/fetch, Issues/PRs, historical v0.1.0 release/tag/assets, protected
  `release` environment, webhooks (same-repo fail-closed) and branch
  protections/rulesets were verified; downstream Dan hand-off is linked.
  See [ADR 0008/rename plan](decisions/0008-rename-to-aot-mcp.md) and
  [migration evidence](results/2026-12-30-aot-mcp-repository-migration.md).
- [x] RubyGems Trusted Publisher configured (or pending trusted publisher
  with the account ID) for canonical owner `ttbc-dev`, repository
  `aot_mcp`, workflow `.github/workflows/rubygems.yml` and environment
  `release` before the first authorized `publish-gem` run
  ([migration evidence](results/2026-12-30-aot-mcp-repository-migration.md)).
- [x] Maintainer gives explicit approval naming the **actual staged
  artifacts** for `v0.1.1`: exact common source commit/tree/version/tag,
  exact gem filename/bytes/SHA256 plus manifest and install-report
  digests, exact GitHub native asset/release-note digests, the
  `aot_mcp` name/ownership/MFA/Trusted-Publishing confirmation (canonical
  owner/repository/workflow/environment), reuse of
  the existing protected `release` environment, and publication order.
  Absent approval => BLOCKED (no name claim, ownership change, tag,
  release, or upload).
- [x] Publication order: (1) complete both channel stagings from the
  exact frozen source; (2) explicit maintainer approval of those actual
  staged artifacts; (3) create/push tag `v0.1.1` at the exact source
  commit and publish the GitHub release from exact staged bytes through
  the existing protected `release` environment flow; (4) run RubyGems
  `publish-gem` with exact authorization text
  `authorize-rubygems v0.1.1 <source_commit>` under the existing
  protected `release` environment for the exact staged gem bytes; never
  yank/retag/republish a version as a workaround.
- [x] Post-publication verification of both channels: anonymous
  `gem fetch`/`gem install aot_mcp -v 0.1.1`, Bundler install, checksum/
  provenance/metadata, docs/license links, GitHub release native assets
  and quickstart, public CI green; record evidence and only then announce
  availability. Keep issue #104 open until both channels are published
  and verified.
- [x] Partial-failure/recovery plan applied: if either channel fails
  after approval, stop, do not mutate approved immutable bytes/tags or
  yank/retag silently; record the exact failed stage/run/artifact digest
  and use a new version or explicitly approved remediation only.

## F. Byte-bound candidate/promotion procedure (issue #126; mandatory from the next release)

Status (2026-12-31): mandatory for `v0.2.0` and any intervening patch
release. Historical `v0.1.0`/`v0.1.1` evidence above is unchanged. Full
operator commands, retention/expiry, rerun/recovery and post-publication
steps are in [release-candidate.md](release-candidate.md).

- [ ] Version/tag/release notes are committed on `main`; reviewed source
  commit is on trusted `main`; no existing conflicting tag/release.
- [ ] Dispatch read-only `release-candidate.yml` on `main` (`mode=dry-run`)
  with exact version/tag/source commit. Required CRuby matrix (`check.rb`
  on 3.4.13/4.0.10/4.1.0), 4.1.0 frozen-string-literal oracle, both
  native targets/pinned Spinel/M3 readiness, RubyGem install/wire tests
  and packaging/license/provenance controls PASS. Candidate completes
  before approval and stages `release-candidate-<run_id>-<run_attempt>`
  plus canonical `approval-package.json`/`approval_digest`.
- [ ] Download and review the staged package; verify it with
  `tools/release_candidate.rb verify-staging --require-publication-eligible`
  (all required verification results PASS, publication eligible, not
  expired, exact source/bytes). Record exact maintainer approval in the
  release issue naming candidate run/artifact, approval digest, source
  tree/commit, version/tag, channel artifact digests and both channels.
  Dry-run/branch-override (`publication_eligible: false`) packages are
  never approvable for promotion.
- [ ] Dispatch separate `release.yml` `mode=release-draft` with candidate
  run/artifact identity, approval digest and exact
  `authorize-release-draft <tag> <source_commit> <approval_digest>` under
  trusted `main`; approve the protected `release` environment only after
  package/staging identity and conflicts re-verify. It creates the
  annotated tag at the approved commit and a **draft** release only from
  exact staged bytes, then verifies downloaded draft bytes.
- [ ] Separately review the draft release (tag target, draft state,
  approved notes/assets, asset metadata/digests, downloaded bytes) and
  obtain separate explicit maintainer disposition/approval before manual
  final publication (`gh release edit ... --draft=false --latest`); no
  rebuild/substitution/retag/asset mutation after approval.
- [ ] After final GitHub publication, dispatch separate `rubygems.yml`
  `mode=rubygems-publish` with the same candidate package identity,
  approval digest and exact
  `authorize-rubygems <tag> <source_commit> <approval_digest>`; approve
  the protected `release` environment. Verify canonical
  `ttbc-dev/aot_mcp` + `rubygems.yml` + `release` Trusted Publishing
  identity; no long-lived key/secret; exact staged gem bytes pushed with
  no overwrite/yank/auto-republish (existing exact bytes stop; conflict
  fails closed). If identity migration is required, stop for explicit
  maintainer Trusted Publisher migration approval.
- [ ] Partial-failure/cross-channel recovery: verify already-published
  exact bytes and stop; never retag/yank/overwrite/auto-republish. Safe
  retry reuses matching annotated tag/draft; mismatches/corrupt state
  fail closed and require maintainer inspection/new candidate if source
  or bytes changed. Missing/expired artifacts (14-day retention; package
  168-hour validity) require a new candidate run and approval.
- [ ] Post-publication closure: run `verify-release --expect published`
  and anonymous re-download/digest checks, anonymous RubyGems
  fetch/checksum/clean-install/Bundler checks on pinned CRuby and native
  package quickstart/smoke as applicable; record PASS/FAIL/NOT RUN
  separately with exact commands/evidence under `docs/results/` and
  update roadmap/README. Local surfaces not executed are `NOT RUN`, never
  `PASS`. Never rewrite historical release evidence.

## G. v0.2.0 published release status (2027-01-02, issue #154)

Status: **COMPLETE** — v0.2.0 published on GitHub Release and RubyGems.org
from approved exact staged artifacts; post-release verification recorded
in [results/2027-01-02-v020-publication.md](results/2027-01-02-v020-publication.md).
History above (A–F) is retained unchanged. v0.2.0 procedure followed
section F and [release-candidate.md](release-candidate.md).

- [x] Release preparation PR #156 merged on `main` (version `0.2.0`,
  release notes/README/installation/support/compatibility/ADR/roadmap
  records, pinned notice digests) with required CI green; release control
  fixes PR #160 and PR #161 merged with main CI and regenerated candidate;
  final release source `dd3385a210e1434593a5e881c3ccf735d3667f18` recorded
  in #154.
- [x] Strict read-only `release-candidate.yml` `mode=dry-run` run
  `53294363481` attempt 1 success; CRuby 3.4.13/4.0.10/4.1.0,
  frozen-string-literal oracle, both required native targets and RubyGem
  verifications individually PASS.
- [x] Staged `release-candidate-53294363481-1` (artifact ID `18465547803`)
  downloaded and verified with `verify-staging --require-publication-eligible`
  for both GitHub Release and RubyGems channels; approval digest
  `214ccdd419d5a194afe7894f5998471fdf974e036d233dd72b270191b0cea9bb`
  and artifact inventory recorded in #154.
- [x] Gate 1 approval recorded (#154 comment `8307091035`); `release.yml`
  run `53299055194` created annotated tag `v0.2.0` and Draft Release
  `507606118`; independent Draft verification PASS (#154 comment
  `8307139794`).
- [x] Gate 2 approval recorded (#154 comment `8307167417`); GitHub Release
  `507606118` published `2027-01-02T12:47:56Z`, latest = `v0.2.0`, 14
  assets verified (`verify-release --expect published` PASS, anonymous
  14/14 digest checks OK).
- [x] Separate RubyGems publication authorization recorded (#154 comment
  `8307212585`); `rubygems.yml` run `53299766876` success (OIDC Trusted
  Publishing, exact staged `aot_mcp-0.2.0.gem` SHA256
  `aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`);
  anonymous fetch/install/Bundler/minimal stdio smoke and post-release
  verification recorded in
  [results/2027-01-02-v020-publication.md](results/2027-01-02-v020-publication.md).
