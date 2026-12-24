# M4 initial OSS release checklist

Status: preparation checklist for the M4 initial release contract
([m4-release-contract.md](m4-release-contract.md), issue #67).
Repository remains **private** while preparing. **Do not perform any
irreversible or public operation** (visibility change, tag push, GitHub
release/asset upload, package publication, history rewrite/deletion)
without the explicit maintainer approval required by #73 and §8 of the
contract. Checked boxes require a tracked evidence link and independent
review, not assertion alone.

## A. Preparation gates (must all pass before #73 preflight is GO)

- [ ] **#67 M4-A** — release contract, issue graph, freeze rules and
  approval gates reviewed and committed ([contract](m4-release-contract.md)).
- [ ] **#68 M4-B** — public consumer API frozen; public vs internal/
  experimental surface documented in ADR/reference; authored API/
  compatibility tests pass on CRuby 3.4.13, CRuby 4.0.10 and pinned
  Spinel native binaries; no hidden dependency/dynamic loading; changed
  product source has new candidate evidence.
- [ ] **#69 M4-C** — maintainer license/copyright decisions recorded;
  `LICENSE-MIT` and `LICENSE-APACHE` added for MIT OR Apache-2.0 (TTBC)
  with explicit README/gemspec wording; copyright/NOTICE/attribution
  files added; per-file provenance audit complete (including copied/
  derived material and MCP/SDK transition rules); embedded Spinel/
  mruby-derived notice gap and bundled `json`/ruby/json provenance
  resolved; source and native archive notice inventory checks pass;
  independent review confirms original vs third-party obligations and no
  unknown/conflicting rights remain.
- [ ] **#70 M4-D** — public-surface/history/artifact audit complete:
  tracked tree, all history/branches/tags entering public scope, Issues/
  PRs/comments, wiki/releases, Actions logs/artifacts, `docs/results`
  transcripts and generated archives inspected; private TTBC paths/
  personal identifiers/private URLs/credentials/local paths remediated
  or restricted; outbound links/build paths work without private access;
  sensitive findings tracked privately (never copied into public issues/
  evidence); maintainer reviewed audit and any required irreversible
  operation; candidate rechecked after remediation.
- [ ] **#71 M4-E** — public documentation and examples complete: README
  quickstart on actual public API, static registration/schema/result/
  error/stdio/CRuby + pinned Spinel compile, independent multi-tool
  example; supported Ruby series/OS/ABI/pins/install/source/tag/example
  binary/checksum verification/build/test/limits/security bounds/
  unsupported features/troubleshooting documented; contribution guide
  with inbound dual license, bug/security reporting route, CHANGELOG and
  release notes ready for exact version, API reference/attribution links;
  every command verified from fresh checkout/extracted package on CRuby
  and both native targets; docs independently reviewed and links tested.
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
  no published release/tag/visibility change before approval.

## B. Release freeze and preflight (#73)

- [ ] Reconcile #67–#72 and all M3 conditions/limitations; confirm no
  hard blocker in contract §6 remains open.
- [ ] Lock exact release candidate source commit/tree, version and tag
  (`v0.1.0` proposal; maintainer confirms exact), toolchain pins and
  release manifest fields/assets/digests.
- [ ] Rebuild/reverify from frozen inputs after any source/packaging/
  license/docs/CI change; do not reuse stale M3 candidate hashes.
- [ ] Run required CRuby 3.4.13 and 4.0.10 checks (+ separate 4.0.10
  frozen-string-literal oracle), native product tests at pinned Spinel,
  both native package targets (macOS 15 arm64 + Linux x86-64), real
  clients, clean-runtime/dependency allowlist, embedded license/notice
  inventory, measurements and evidence-bound release verification.
- [ ] Prove release asset bytes match the frozen release manifest
  (SHA256/bytes/source commit/source tree); no wrong/missing platform,
  manifest/hash substitution, stale/absent results, timeout or failed
  job can pass.
- [ ] Independent review of checklist, evidence, negative controls,
  public audit and distribution claims; record GO/BLOCKED recommendation
  with exact approved asset names/digests, open limitations and blockers.
- [ ] Record explicit maintainer approval in #73 for exact version/tag/
  source commit, asset filenames/SHA256 digests, visibility change and
  publication channels. **If approval is absent or any blocker remains:
  STOP — release is BLOCKED and repository remains private.**

## C. Execution (only after explicit maintainer approval in B)

- [ ] Authorized operator executes only the approved operations via
  supported GitHub mechanisms: repository visibility change per approved
  scope, tag creation/push at exact approved commit, GitHub release
  creation with exactly the approved assets/checksums/manifest/notices/
  release notes. No unauthorized channel (RubyGems/npm/other registries),
  no retagging, no asset rebuild/substitution, no history rewrite/delete.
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
- [ ] Record the release result (date, version/tag/commit, asset SHA256s,
  evidence links, exercised commands, outcome) under `docs/results/` and
  update `docs/roadmap.md`/README with honest support claims; if any
  post-release check fails, record BLOCKED/FAIL and remediate via a new
  approved release (never mutate published immutable assets).
