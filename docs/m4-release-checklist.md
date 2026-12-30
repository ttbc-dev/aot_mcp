# M4 initial OSS release checklist

Status: preparation checklist for the M4 initial release contract
([m4-release-contract.md](m4-release-contract.md), issue #67).
Repository remains **private** while preparing. **Do not perform any
irreversible or public operation** (visibility change, tag push, GitHub
release/asset upload, package publication) without the explicit
maintainer approval required by #73 and §8 of the contract. History
rewrite/deletion/redaction requires the separate explicit maintainer
approval for that exact restricted #70 remediation under §7/§8 before it
runs and must complete before #73 candidate freeze (never a #73
execution operation). Checked boxes require a tracked evidence link and
independent review, not assertion alone.

## A. Preparation gates (must all pass before #73 preflight is GO)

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

## B. Release freeze and preflight (#73)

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

## C. Execution (only after explicit maintainer approval in B)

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

## D. Post-release verification (#73)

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

Status: packaging implementation/verification prepared; **publication is
BLOCKED pending the final v0.1.1 candidate freeze/staging (the #103 Ruby
4.1 integration is merged on this branch), the explicit maintainer
approval package and channel authorization.** The frozen v0.1.0 release
assets/tags are unchanged. The earlier v0.1.0 RubyGems exclusion remains
historical; this section is the v0.1.1 amendment.

- [ ] Maintainer approves the gem name/namespace `ruby-mcp` (with require
  name `ruby_mcp`) and ownership claim plan after reviewing the read-only
  RubyGems.org availability/collision check and alternatives
  ([results/2026-12-30-rubygems-packaging.md](results/2026-12-30-rubygems-packaging.md)).
  No name claim, ownership/account change or publication occurs before
  this approval.
- [ ] Common v0.1.1 candidate integrates #103 Ruby 4.1 verification with
  the packaging branch; supported CRuby lines (3.4, 4.0, 4.1) have fresh
  install/wire/uninstall/reinstall/Bundler evidence, and all native
  targets/source-tree/native archive checks are re-run from the same
  frozen source commit/tree/version.
- [ ] Clean-checkout gem build binds `RubyMCP::VERSION` (`0.1.1`), tag
  `v0.1.1`, `packaging/gem_files.txt` allowlist, manifest SHA256, gem
  bytes/SHA256, dependency metadata (zero runtime/development deps,
  stdlib `json` default gem review) and public surface; negative controls
  (unexpected files, forbidden allowlist entries, version/dependency/
  digest/content tamper, manifest substitution, missing/failed install
  reports) pass on all supported CRuby series (3.4, 4.0, 4.1).
- [ ] Dual-channel staging (`release.yml` native artifacts + `rubygems.yml`
  gem artifact) verifies exact bytes/SHA256SUMS and records source/tag/
  version, artifact IDs and digests before any upload; no rebuild or
  substitution after approval.
- [ ] Security configuration verified before any `publish-gem` run:
  public repository, protected `release` environment (required reviewer,
  no admin bypass, wait timer 0, `main`-only branch policy, no environment
  secrets), RubyGems MFA on the owning account, and Trusted Publishing
  configured (pending trusted publisher for the first upload or an
  existing trusted publisher for repository/workflow filename/environment
  `release`); least-privilege OIDC `id-token: write` only on
  `publish-gem`; no long-lived API token in logs or repository files.
- [ ] Maintainer gives explicit v0.1.1 RubyGems channel approval in the
  approval package naming the exact gem bytes/SHA256, manifest and
  install-report digests, common source commit/tag/version, matching
  GitHub native assets/notes and publication order; absent approval =>
  BLOCKED (no publication/name claim/ownership change).
- [ ] Publication order: staged/verified dual-channel artifacts ->
  explicit approval -> GitHub release from exact staged bytes (existing
  two-gate flow) and RubyGems `publish-gem` with exact authorization text
  `authorize-rubygems v0.1.1 <source_commit>` under protected environment
  -> never yank/retag/republish a version as a workaround.
- [ ] Post-publication verification of both channels: anonymous
  `gem fetch`/`gem install ruby-mcp -v 0.1.1`, Bundler install, checksum/
  provenance/metadata, docs/license links, GitHub release native assets
  and quickstart, public CI green; record evidence and only then announce
  availability.
- [ ] Partial-failure/recovery plan applied: if either channel fails
  after approval, stop, do not mutate approved immutable bytes/tags or
  yank/retag silently; record the exact failed stage/run/artifact digest
  and use a new version or explicitly approved remediation only.
