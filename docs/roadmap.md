# Roadmap

M0 completed 2026-12-16 with verdict **CONDITIONAL GO** — recorded in
[issue #8](https://github.com/ttbc-dev/aot_mcp/issues/8) and decided in
[decisions/0005-m0-verdict-conditional-go.md](decisions/0005-m0-verdict-conditional-go.md).
M1 was implemented against the frozen contract in
[protocol-core.md](protocol-core.md) and is complete as
of 2026-12-21 (issues #23–#31); the M2 hand-off contract is
[protocol-boundary.md](protocol-boundary.md). M2 and M3 are complete
(M2-H gate evidence 2026-12-21; M3-G readiness gate PASS 2026-12-23).
**M4 is the active milestone** and starts from the reviewed M4-A release
contract ([m4-release-contract.md](m4-release-contract.md), issue #67);
#68 froze the v0.x public consumer API; #69 resolved licensing/notices;
#70 closed with the M4-D audit record and #98 completed the
maintainer-approved public-visibility remediation (13-file dual-license
grant, B1–B8 dispositions, retained CI log/artifact scan, webhook
disposition, local restricted evidence storage); #71 and #72 are
implemented/closed; #73 completed with Gate 1/Gate 2 maintainer approvals,
the repository public transition, and the `v0.1.0` release published on
2026-12-29 at tag `v0.1.0` / source commit `1c701a8`.
Issue #30, required to close with reconciled evidence or an explicit
maintainer-approved hand-off before M2 activation, closed on
2026-12-21.

## M0 — Feasibility Validation (complete)

Verify that a Spinel-compilable Ruby MCP library is achievable. Resolve
the main technical uncertainties and produce a
GO / CONDITIONAL GO / NO-GO decision.

Done when: the decision record
([decisions/0005-m0-verdict-conditional-go.md](decisions/0005-m0-verdict-conditional-go.md))
is written with evidence, including validated assumptions, unverified
items, required workarounds, maintenance cost, and the recommended
implementation strategy.

## M1 — Protocol Core (implementation complete; M2 hand-off recorded)

The foundation: JSON-RPC and the target MCP revision's message model —
representation, serialization, validation, error handling.

Delivered: bounded JSON value codec (`Protocol::JSONCodec`), message
classification and error envelopes (`Protocol::Envelope`), method
payload and result contracts (`Protocol::Payload`), JSON Schema
declaration and instance validation (`Schema::Definition`,
`Schema::Validator`), and the transport-independent boundary that
composes them (`Protocol::Boundary`) with the M2 hand-off contract in
[protocol-boundary.md](protocol-boundary.md). Evidence:
[results/2026-12-21-m1-h-integration.md](results/2026-12-21-m1-h-integration.md).

Done when: the core passes authored protocol cases on CRuby, compiles
and behaves identically under Spinel, and error semantics match the
pinned contract. There is still no runnable MCP server — that is M2.

## M2 — Stdio Tool Server

stdio transport and MCP server lifecycle, tool registration, `tools/list`,
and `tools/call`. The proposed [server/session contract](server-contract.md)
records the M1 source, conditional native gate, and M2 execution decisions.

Execution graph (pending approval of #40):

- #40 M2-A (depends on #30): freeze the server contract and decision gate.
- #41 M2-B, #42 M2-C, #43 M2-D, #45 M2-F (depend on #40): lifecycle,
  request accounting, registry, and framing. #42 token correlation also
  depends on the M1 contract correction #49 (after #30).
- #44 M2-E (depends on #43; the classified-frame seam correction #51):
  validated tool dispatch.
- #46 M2-G (depends on #41, #42, #44, #45; #51): product server composition.
- #47 M2-H (depends on #46): wire and real-client evidence, M3 hand-off.

Evidence status (2026-12-21): #41–#46 implemented with per-issue
evidence; #47 recorded the M2-H gate evidence — the authored wire matrix
(13 cases + verifier negative controls) passing on both runtimes, real
pinned ruby-sdk client interop on CRuby 3.4.13/4.0.10 and the compiled
native binaries, and per-platform legs
([results/2026-12-21-m2-h-wire-gate.md](results/2026-12-21-m2-h-wire-gate.md)).
Done when: the M2 product gates pass on both supported CRuby series and
the pinned native binary on macOS arm64 and Linux x86-64, and the scoped
open conditions receive explicit maintainer disposition before sign-off.
The maintainer direction of 2026-12-23 accepts the synchronous
single-reader/single-writer execution model and its documented
ping/cancellation/EOF limitations for v0.1.0, and rejects the completed-ID
rejection and lifetime 4,096-ID / 4 MiB history cap as release
limitations: issue #79 removes the lifetime history ceiling (bounded
outstanding-request accounting only; completed-ID reuse documented as a
sender violation with no server lifetime detection) before v0.1.0.

## M3 — Compatibility and Distribution

CRuby↔Spinel behavior parity, real-client interoperability, and
packaging/distribution on macOS arm64 and Linux x86-64 (clean-runtime
execution of the native binary).

The frozen contract is
[m3-distribution-contract.md](m3-distribution-contract.md) (#60,
2026-12-21). It reconciles the M2-H hand-off (actual API, 18/18 product
tests, 13-case wire matrix, pinned ruby-sdk interop, pins), defines the
target matrix and oracles (CRuby 3.4.13/4.0.10, 4.0.10
frozen-string-literal oracle, pinned Spinel `22e95820` macOS arm64 and
Linux x86-64, pinned ruby-sdk `87cb94cc` plus MCP Inspector 2.13.0),
the candidate artifact shape and SHA256-bound identity, clean-runtime
isolation, dependency allowlist, embed/license inventory, measurement
workloads and the negative-control matrix. M2's remaining scoped
conditions (synchronous ping limit, consumer security responsibilities)
stay classified limits and are never silently upgraded; the
completed-ID history cap is removed by #79 (bounded outstanding
accounting only; #63/#66 state the sender-side non-reuse rule and that
the server promises no lifetime detection or replay protection).

Execution graph: `#60 → #61 → #62 → {#63, #64, #65} → #66`, with #79 as
the release-blocker correction before final #63/#64/#65 evidence:
harness-only work may proceed against the existing interfaces, but final
evidence must come from candidate artifacts rebuilt after #79 under #62's
immutable binding.

- #61 M3-B: build versioned candidate distribution artifacts from the
  product server (product-lib reference binary, deterministic name and
  version source, manifest.json, stale-artifact removal).
- #62 M3-C: bind distribution verification to immutable candidate
  artifacts (SHA256 manifest, mismatched/stale artifact negative
  controls).
- #63 M3-D: verify cross-runtime wire parity and independent MCP client
  interoperability on the packaged binary (wire matrix + ruby-sdk +
  Inspector 2.13.0, negotiated revision recorded).
- #64 M3-E: prove clean-runtime execution and audit native dependency
  provenance (`env -i`, outside checkout, dependency allowlist,
  embed/license inventory).
- #65 M3-F: measure package size, startup and runtime resource usage
  (the contract's five workloads, both platforms).
- #66 M3-G: gate M3 distribution readiness and hand off verified
  candidates to M4 (required legs PASS or explicit maintainer
  acceptance; support matrix and limitations; M2 conditions escalated).

Done when: the SHA256-bound candidate artifacts serve the authored wire
matrix and both real clients in a clean environment on both platforms,
with measured startup/size evidence and the M4 hand-off recorded.
Candidate distribution only — no public release, tag, license adoption
or API freeze in M3 (those are M4).

Evidence status (2026-12-23): #60–#65 implemented and merged; #66 M3-G
readiness gate PASS on the two required CI targets (macOS 15 arm64 +
Linux x86-64) from one source revision `fba0d61` (same source tree
`021212ef…`), joining 62 required gate cases + native product-test
reports per target; see [results/2026-12-23-m3-readiness.md](results/2026-12-23-m3-readiness.md).
The maintainer-accepted synchronous execution limitation is a recorded
support limit; #79 removed the lifetime completed-ID cap; #69 resolved
the embedded license/notice obligations (see M4 evidence status below);
build-host path metadata in compiled binary strings is accepted as
non-sensitive static metadata under #98 and rechecked for the final
candidate under #73, not a license blocker. No tag, release,
license adoption, API
freeze or repository visibility change occurred. M4 hand-off scope,
candidate verification commands and blockers are recorded in that
result doc; M4 open issues are #67–#73.

## M4 — Initial OSS Release

API freeze for v0.x, complete documentation and examples, adopted
license + attribution, distribution mechanics, repository made public.

The reviewed contract for the initial release is
[m4-release-contract.md](m4-release-contract.md) with its
[m4-release-checklist.md](m4-release-checklist.md) (issue #67). It
records the maintainer policy decisions (v0.1.0 tag proposal, public
GitHub source + verified native example-binaries for macOS arm64 and
Linux x86-64, RubyGems out of scope, 0.x breaking changes documented,
MIT OR Apache-2.0 / TTBC / notice policy), the release scope and
publication exclusions, the acceptance matrix and hard blockers, release
freeze rules, and the explicit maintainer approval owner/timing for
irreversible operations. The repository remains private while preparing;
no tag, release, visibility change or publication is authorized without
#73 approval, and any history rewrite/removal/redaction requires the
separate explicit maintainer approval for the exact restricted #70
remediation before it runs and must complete before #73 candidate freeze;
no history rewrite occurs under a frozen or approved candidate, and new
exposure after freeze blocks release and requires fresh #70 approval and a
new candidate freeze/approval. Sensitive #70 details stay in a
maintainer-approved private store outside surfaces becoming public.

M4 execution graph:

- #67 M4-A: define the initial OSS release contract and approval gates.
- #68 M4-B: freeze and verify the v0.x public Ruby consumer API (depends
  on #67).
- #69 M4-C: resolve project licensing and complete redistribution notices
  (depends on #67).
- #70 M4-D: audit repository history and artifacts for safe public
  visibility (audit recorded; maintainer decisions and remediation
  completed under follow-up #98; depends on #67, #69).
- #71 M4-E: complete public documentation, examples and contributor
  onboarding (depends on #68, #69).
- #72 M4-F: prepare public GitHub Actions CI and artifact-bound release
  automation (depends on #68, #69).
- #73 M4-G: complete the pre-release audit and publish the first approved
  OSS release (depends on #70, #71, #72; explicit maintainer approval
  required before any visibility change, tag, release or publication).

Evidence status (2026-12-24): #67 M4-A contract, checklist, issue graph
and freeze/approval gates recorded; #68 M4-B froze and documented the
v0.x public consumer API ([api-reference.md](api-reference.md),
[ADR 0006](decisions/0006-v0x-public-consumer-api-freeze.md); evidence
[results/2026-12-24-m4-b-api-freeze.md](results/2026-12-24-m4-b-api-freeze.md))
with documented-API-only contract tests on both supported CRuby series
and pinned Spinel, and explicit public/internal surface and 0.x
breaking-change policy; no product source (`lib/**`, `examples/**`)
changed. Evidence status (2026-12-24, #69 M4-C): project license
(MIT OR Apache-2.0, Copyright (c) 2026 TTBC), LICENSE/NOTICE files,
per-file provenance and embedded Spinel/mruby/json notices are
implemented and enforced by source/archive notice inventory checks
([ADR 0007](decisions/0007-project-license-and-redistribution.md),
[provenance-audit.md](provenance-audit.md), results under `docs/results/`).
Evidence status (2026-12-26, #70 M4-D): the public-surface/history/artifact
audit is recorded in
[results/2026-12-26-m4-d-public-visibility-audit.md](results/2026-12-26-m4-d-public-visibility-audit.md)
with a redacted scanner report; secret-material scanning is clean
(working tree, reachable history/object DB, commit metadata/messages,
GitHub text), while the public-visibility gate is **FAIL** because
tracked content/full history, GitHub Issues/PRs/comments, Actions
artifacts/logs, outbound private references/CI runners, repository
webhook/settings and carried binary build-path metadata require
maintainer review and explicit approval for restricted remediation
(including any history rewrite/deletion or separate public mirror)
before #73 candidate freeze or visibility change. Evidence status
(2026-12-26, #71 M4-E): public README/quickstart/support matrix,
independent multi-tool example, stdio client setup, native/archive usage,
limits/security responsibilities/troubleshooting, contributor guide,
security route, CHANGELOG/release notes and API/attribution links are
recorded with fresh-checkout/extracted-package command verification
([results/2026-12-26-m4-e-public-docs.md](results/2026-12-26-m4-e-public-docs.md));
evidence status (2026-12-26, #72 M4-F): active workflows now use
standard GitHub-hosted runners for the actual target architectures
(ubuntu-24.04 x86-64 and macos-15 arm64) with least-privilege
permissions, pinned actions, bounded timeouts, no secrets for public
test gates and untrusted-PR isolation; the dispatch-only release
pipeline builds a reviewed candidate manifest, verifies the exact
archive with the M3 suite on both native targets, and fails closed when
promoting exact verified bytes to release staging/publication gates
([results/2026-12-26-m4-f-public-ci-release.md](results/2026-12-26-m4-f-public-ci-release.md));
at that 2026-12-26 checkpoint the repository remained private and #70
remediation and #73 were open (superseded by the 2026-12-29 remediation
record below). Evidence status (2026-12-28, M4-D reconciliation): the baseline audit was
re-evaluated against `0c379f7` after #71/#72 in
[results/2026-12-28-m4-d-visibility-reconciliation.md](results/2026-12-28-m4-d-visibility-reconciliation.md);
repository content/history secret scanning was clean (one GitHub prose
false positive reviewed), the active CI runner dependency was resolved,
and the public-visibility gate was **FAIL** pending the maintainer
decisions tracked in #98 (historical baseline; superseded by the 2026-12-29
remediation record below). Evidence status (2026-12-29, #98/M4-D
remediation): the maintainer decisions for B1–B8 were applied and
re-audited in
[results/2026-12-29-m4-d-public-visibility-remediation.md](results/2026-12-29-m4-d-public-visibility-remediation.md):
the 13 TTBC-owned historical spike files are licensed under MIT OR
Apache-2.0 with provenance preserved; non-secret historical metadata is
explicitly accepted while actual secret/confidential findings remain
fail-closed; retained Actions logs/artifacts were scanned and accepted as
non-confidential with recorded coverage/limitations; the active internal
webhook was preserved as an active/uncertain integration with required
security measures documented and carried as a pre-visibility confirmation;
detailed evidence is held in a local restricted store outside the
repository; and the public-surface re-audit is **PASS** on the updated
tracked tree, reachable history and GitHub surfaces while repository
visibility change remains **BLOCKED** at that checkpoint on the carried
webhook/release-environment maintainer confirmations (superseded by the
#73 infrastructure handoff: Track A PASS; Track B deferred until
immediately after approved public visibility) and #73
final-candidate/approval. The repository remains private; #73 candidate
freeze follows the recorded amendment/approvals.
Evidence status (2026-12-29, #73 release preparation): the repository
version constant, README, CHANGELOG, release notes, API reference and
asset naming are reconciled to `0.1.0`. The infrastructure handoff
records Track A webhook authorization improvements **PASS** and Track B
protected `release` environment **Decision Complete / Deferred Until
Public Visibility** on GitHub Free (`release-draft` prohibited while
private; approved environment protection configured/verified immediately
after public visibility and before `release-draft`). The maintainer
approved the two-gate contract/checklist amendment direction on
2026-12-29 with two corrections applied in PR #102: GitHub private
vulnerability reporting enablement/verification is a post-public-
visibility setting (not a Gate 1 precondition; the `SECURITY.md`
fallback reporting route remains documented), and the §6 hard-blocker and
single-approval wording is reconciled so Gate 2 or post-visibility-only
settings never block Gate 1. The amendment separates
repository-public-visibility approval (Gate 1) from publication
approval of the actual `release-draft` staged artifact (Gate 2),
prohibits reuse of dry-run/earlier-build artifact approval, and records
that tag creation may occur after staging completes and before
environment approval. Candidate freeze and publication remain
**BLOCKED** pending the amendment landing in `main`, final candidate
verification, the applicable post-visibility configuration/verification,
and the two maintainer gates. Evidence:
[results/2026-12-29-m4-g-release-preparation.md](results/2026-12-29-m4-g-release-preparation.md).
Release scope/claims map to issues with prerequisites and hard blockers (missing license/rights, unsafe history, unverified
asset/platform or unresolved required M3 condition prevents release).
The repository is now public following the approved Gate 1/Gate 2
execution and `v0.1.0` publication (final evidence status below).
Evidence status (2026-12-29, #73 Gate 2 execution and publication):
maintainer Gate 1 approval changed the repository to public and
verified the protected `release` environment (`shimpeiws` required
reviewer, `prevent_self_review:false`, `can_admins_bypass:false`,
`main`-only branch policy, wait timer 0, no environment secrets) plus
GitHub private vulnerability reporting; maintainer Gate 2 approval
named the actual `release-draft` run `52510912383` / staging artifact
`18143735773` and all 14 asset digests. Tag `v0.1.0` was created at
`1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`; `publish-draft` created
and the approved draft was published on 2026-12-29T12:21:16Z as
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.0 (the repository
was renamed in place from `ttbc-dev/ruby-mcp` on 2026-12-30; old URLs
redirect and the historical publication record keeps the original URL)
without rebuild,
substitution or retagging. Post-release anonymous access, tag target,
14-asset SHA256 re-download, macOS arm64 and Linux x86-64 native archive
execution, CRuby 3.4.13/4.0.10 public quickstarts, docs/license links and
GitHub-hosted CI all passed; see
[results/2026-12-29-m4-g-release-publication.md](results/2026-12-29-m4-g-release-publication.md). No external package registry
was published.

Done when: the repository is public with a tagged release and a
consumable package/entry point, **and** CI runs on standard
GitHub-hosted runners per the runner policy in
[../CONTRIBUTING.md](../CONTRIBUTING.md).


Post-v0.1.0 maintenance (2026-12-30, issue #103): CRuby 4.1.0 is the
primary development runtime and frozen-string-literal oracle; supported
series are CRuby 3.4.x / 4.0.x / 4.1.x (tested 3.4.13 / 4.0.10 / 4.1.0).
The pinned Spinel compiler `22e95820` and its CRuby 4.0.10 build host are
unchanged, and the published v0.1.0 tag/assets/release notes remain
immutable. Evidence: [results/2026-12-30-ruby-41-support.md](results/2026-12-30-ruby-41-support.md).

Project identity rename (2026-12-30, issue #124): the project, RubyGem
name, repository destination and public Ruby namespace are `aot_mcp` /
`AotMCP` (`require "aot_mcp"`, `lib/aot_mcp.rb`, `aot_mcp.gemspec`).
The repository was renamed in place from `ruby-mcp` / `ruby_mcp` /
`RubyMCP` to `ttbc-dev/aot_mcp` on 2026-12-30 before the first RubyGems
release; old URLs redirect. MCP wire identifiers/protocol `2025-11-25`
are unchanged; historical v0.1.0 release notes/assets/evidence and prior
`ruby-mcp` identifiers are retained. Repo-bound infrastructure/webhook
migration status, organization profile PR and downstream Dan hand-off
are recorded in
[results/2026-12-30-aot-mcp-repository-migration.md](results/2026-12-30-aot-mcp-repository-migration.md);
see [decisions/0008-rename-to-aot-mcp.md](decisions/0008-rename-to-aot-mcp.md)
and [results/2026-12-30-aot-mcp-rename.md](results/2026-12-30-aot-mcp-rename.md).

## Post-v0.1.0 roadmap (2026-12-30)

The post-v0.1.0 plan is recorded in
[post-v010-roadmap.md](post-v010-roadmap.md), supported by
[post-v010-feature-gap-analysis.md](post-v010-feature-gap-analysis.md),
[post-v010-spinel-feasibility.md](post-v010-spinel-feasibility.md) and
[post-v010-architecture-impact.md](post-v010-architecture-impact.md). It
was prepared against main `bd20a03`, MCP 2025-11-25 (target) and
2026-07-28 (latest published stable), and ruby-sdk v1.15.0 as behavior
reference; an isolated pinned-Spinel probe is recorded in
[results/2026-12-30-post-v010-spinel-feasibility-probe.md](results/2026-12-30-post-v010-spinel-feasibility-probe.md).
The v0.2.0-A execution-model decision (#111) is recorded in
[decisions/0009-execution-model-and-concurrency.md](decisions/0009-execution-model-and-concurrency.md)
with its probe battery in
[results/2027-01-01-v020-a-execution-model-probe.md](results/2027-01-01-v020-a-execution-model-probe.md):
Option 2 (bounded reader/worker + single writer + cooperative context)
is the target model, synchronous v0.x default behavior is preserved;
probes PASS on the non-target local macOS 26 arm64 host, and macOS 15
arm64 + Linux x86-64 required-target probe execution is NOT RUN and
carried as a gate for #118. The v0.2.0-B transport/client boundary
(#112) is recorded in
[decisions/0010-transport-and-client-server-boundary.md](decisions/0010-transport-and-client-server-boundary.md)
with [results/2027-01-01-v020-b-transport-boundary.md](results/2027-01-01-v020-b-transport-boundary.md);
the v0.2.0-I schema feasibility decision (#113) is recorded in
[decisions/0011-schema-subset-expansion-feasibility.md](decisions/0011-schema-subset-expansion-feasibility.md)
with [results/2027-01-01-schema-subset-expansion-feasibility.md](results/2027-01-01-schema-subset-expansion-feasibility.md)
(bounded non-regexp expansion GO as separately gated follow-up;
`pattern`/`patternProperties` NO-GO; format annotation-only). The
v0.2.0-C public API/protocol/compatibility contract (#114) is recorded
in [decisions/0012-v020-public-api-protocol-contract.md](decisions/0012-v020-public-api-protocol-contract.md)
with [results/2027-01-01-v020-c-public-api-contract.md](results/2027-01-01-v020-c-public-api-contract.md):
additive/opt-in v0.2.0 surface with `:sync` default, no v0.x entry
removal and no product source change.

Created GitHub milestones (existing M0–M4 remain unchanged):

- [v0.1.1 — Ecosystem Readiness (#6)](https://github.com/ttbc-dev/aot_mcp/milestone/6)
  — existing release work (#103/#104/#105/#109/#110); no new feature
  issues created.
- [v0.2.0 — Server Core Expansion (#7)](https://github.com/ttbc-dev/aot_mcp/milestone/7)
  — active feature-planning milestone with issues
  [#111](https://github.com/ttbc-dev/aot_mcp/issues/111),
  [#112](https://github.com/ttbc-dev/aot_mcp/issues/112),
  [#113](https://github.com/ttbc-dev/aot_mcp/issues/113),
  [#114](https://github.com/ttbc-dev/aot_mcp/issues/114),
  [#115](https://github.com/ttbc-dev/aot_mcp/issues/115),
  [#116](https://github.com/ttbc-dev/aot_mcp/issues/116),
  [#117](https://github.com/ttbc-dev/aot_mcp/issues/117),
  [#118](https://github.com/ttbc-dev/aot_mcp/issues/118),
  [#119](https://github.com/ttbc-dev/aot_mcp/issues/119),
  [#120](https://github.com/ttbc-dev/aot_mcp/issues/120).
- [v0.3.0 — Server Capability Expansion (#8)](https://github.com/ttbc-dev/aot_mcp/milestone/8)
  — milestone-level plan only.
- [v0.4.0 — MCP Client Foundation (#9)](https://github.com/ttbc-dev/aot_mcp/milestone/9)
  — milestone-level plan only.
- [v0.5.0 — Modern Protocol 2026-07-28 (#10)](https://github.com/ttbc-dev/aot_mcp/milestone/10)
  — milestone-level plan only.
- [v0.6.0 — Remote MCP (#11)](https://github.com/ttbc-dev/aot_mcp/milestone/11)
  — milestone-level plan only; requires an HTTP/TLS Spinel feasibility
  gate.

Milestone-level planning does not authorize implementation outside the
created issues, and no tag, release, publication, support-matrix change
or API freeze is implied.

## v0.2.0 published release (2027-01-02, release tracking issue #154)

All Milestone #7 v0.2.0 issues (#111–#120) and the release-automation
alignment issue #126 are closed. The #120 integration gate recorded its
verification evidence at tested product/package source revision
`c9eded7513855e4577f104ef2493c51630e74dcd` (CRuby 3.4.13/4.0.10/4.1.0,
both frozen-string-literal product oracles, and both required pinned-
Spinel native targets with fresh candidate distribution, clean-runtime,
wire parity/real clients, measurement and 29 native product tests per
target); those historical records are unchanged.

A new maintainer approval record (2027-01-02 comment on #120; release
tracking issue #154) approved, as product-specification decisions, the
implemented/verified v0.2.0 Public API, compatibility policy and migration
notes (#114–#120 and related ADR 0006/0009/0010/0011/0012), deferred the
#113 / ADR 0011 bounded non-regexp JSON Schema expansion beyond v0.2.0 to
v0.3.0 or later (bounded M1/v0.1 subset and `pattern`/`patternProperties`
NO-GO maintained), and approved the documented remaining limitations.

**v0.2.0 is published** (2027-01-02 UTC) from release source commit
`dd3385a210e1434593a5e881c3ccf735d3667f18` (source tree
`d54a485c92c4abeb957f79aa50af5b6b7755b6593b03b92021c47998f894b8d6`) on:
- GitHub Release `v0.2.0` (Release ID `507606118`, annotated tag object
  `18498a547a4d3dc171a67a359ce85991326d4e16`, latest, 14 verified assets):
  https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.2.0
- RubyGems.org `aot_mcp` `0.2.0` (`aot_mcp-0.2.0.gem`, 139,264 B, SHA256
  `aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`):
  https://rubygems.org/gems/aot_mcp

Publication used the mandatory #126 byte-bound candidate/promotion flow
(candidate run `53294363481` attempt 1, artifact
`release-candidate-53294363481-1`, approval digest
`214ccdd419d5a194afe7894f5998471fdf974e036d233dd72b270191b0cea9bb`) with
explicit Gate 1, Gate 2 and separate RubyGems channel approvals recorded
in #154. Post-release anonymous fetch/install/Bundler/minimal stdio smoke
and native archive verification are recorded in
[results/2027-01-02-v020-publication.md](results/2027-01-02-v020-publication.md).
`v0.1.0`/`v0.1.1` historical releases remain immutable. Milestone #8
(v0.3.0) remains milestone-level planning only; no v0.3.0 implementation
is included.
