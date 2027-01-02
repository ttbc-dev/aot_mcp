# M4 initial OSS release contract and approval gates

Status: **frozen for M4 preparation**, 2026-12-24 ([issue #67](https://github.com/ttbc-dev/aot_mcp/issues/67)).
This contract defines the bounded first public release prepared from M3's
verified candidate distribution and the explicit maintainer approval
gates. It separates release preparation from final public execution; it
does **not** authorize a tag, GitHub release, asset upload, package
publication, history rewrite or repository visibility change.

Authority: maintainer policy decisions recorded in issue #67 (comment
2026-12-23), issue #69 (comments 2026-12-23 and 2026-12-24) and issue
#98 (decision comment 2026-12-28), plus the
frozen M3 distribution contract ([m3-distribution-contract.md](m3-distribution-contract.md)),
the actual M3-G hand-off ([results/2026-12-23-m3-readiness.md](results/2026-12-23-m3-readiness.md)),
and the repository working agreement ([AGENTS.md](../AGENTS.md)).

**Current state (2026-12-30, post-v0.1.0):** the repository is public and
`v0.1.0` was published on GitHub on 2026-12-29 with immutable native
assets. The next candidate is **`v0.1.1`**: Ruby 4.1 support from #103 is
complete and merged on `main`, and the `v0.1.1` scope adds the pure-Ruby
RubyGem channel from #104 alongside the retained GitHub Release native
archives (**dual-channel publication**: GitHub Release + RubyGems). The
existing protected `release` environment is reused and re-verified by the
release environment gate before publication. Explicit maintainer approval
must name the **actual staged artifacts** (gem bytes/manifest/install
reports and the matching GitHub native assets/release notes) before any
tag, GitHub release, RubyGems first name claim, ownership/account change,
or upload. The historical v0.1.0 preparation, visibility, execution and
audit records below are retained as provenance; sections describing the
`v0.1.0` candidate, private-repository preparation, Gate 1 visibility
change and the initial RubyGems exclusion are historical records and are
not repeated for `v0.1.1`. Current `v0.1.1` procedure is the #104
amendment in §1, the checkpoints in §8 and section E of the release
checklist. For the first RubyGems upload the maintainer must also confirm
the `aot_mcp` name claim, RubyGems account ownership, MFA and Trusted
Publishing / pending trusted publisher configuration bound to the new
canonical owner/repository `ttbc-dev/aot_mcp`, workflow `rubygems.yml` and
environment `release` (with the account ID needed for a pending publisher)
before any claim or upload. The repository rename plan and operator-owned
infrastructure checklist are recorded in
[ADR 0008](decisions/0008-rename-to-aot-mcp.md) and the #124 results; the
executed in-place rename and migration verification are recorded in
[results/2026-12-30-aot-mcp-repository-migration.md](results/2026-12-30-aot-mcp-repository-migration.md).

## 1. Maintainer policy inputs (decisions, not publication approval)

These are recorded maintainer decisions for the initial v0.1.0 release
(retained as historical provenance) together with the v0.1.1 #104
amendment below. They authorize preparation only; the maintainer retains
final publication approval for the actual staged candidate artifacts.

| Policy item | Decision | Source |
| --- | --- | --- |
| Initial release version / tag proposal | **v0.1.0** (tag `v0.1.0`); exact source commit, tag object/target and release manifest remain for #73 approval | #67 maintainer comment 2026-12-23 |
| Distribution channels | Public GitHub source at the approved tag and GitHub release assets with verified native reference/example-server binaries for macOS arm64 and Linux x86-64; **RubyGems, npm, Docker, Homebrew and other package registries are out of scope** unless separately approved | #67 comment 2026-12-23 |
| Public API compatibility | Breaking changes permitted during 0.x and must be documented in release notes; #68 must define and test the supported consumer API separately from internal modules | #67 comment 2026-12-23 |
| Project license for original aot_mcp code | **MIT OR Apache-2.0** (dual; either at user's option), copyright holder **TTBC**; README must state "MIT OR Apache-2.0" (no gemspec/gem artifact is in scope while RubyGems publication is excluded; add gemspec wording only if a later RubyGems release is separately approved); contributions inbound under the same dual license (recorded in CONTRIBUTING; #71 expands the public contributor guide) | #69 comments 2026-12-24 and 2026-12-23 |
| NOTICE / attribution policy | Third-party and bundled/distributed components are documented separately; preserve each applicable copyright, license text and required notice in the relevant source and native binary archives; do not imply third-party material is dual-licensed or that the project notice overrides it | #69 comment 2026-12-23 |
| Scope boundary | MCP 2025-11-25 stdio tools server only, one Ruby source, zero runtime dependencies; no engine-specific fork, dynamic require, reflection dispatch or protocol expansion | [product-direction.md](product-direction.md), [protocol-core.md](protocol-core.md), [server-contract.md](server-contract.md) |

**State update (issue #69 implementation):** the administrative
implementation — `LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE`, per-file
provenance audit, resolved embedded Spinel/mruby/json notices and
source/archive notice inventory checks — is implemented and recorded in
[ADR 0007](decisions/0007-project-license-and-redistribution.md),
[provenance-audit.md](provenance-audit.md) and the M4-C results doc.
The repository/artifacts now carry the recorded MIT OR Apache-2.0 /
Copyright (c) 2026 TTBC policy with third-party notices separated;
historical M3 candidate artifacts/evidence at their original revisions
remain unchanged and a fresh candidate must be rebuilt/reverified
(#73) before release. Repository remains private and release still
requires all §6 gates and the #73 Gate 1/Gate 2 approvals.

**State update (issue #73 release preparation, 2026-12-29):** the
repository version constant is set to `0.1.0`, and README, CHANGELOG,
release notes, API reference and asset naming are reconciled to that
version and the recorded v0.1.0 support scope. The infrastructure
handoff recorded in #73 records Track A (webhook receiver authorization
improvements) **PASS** and Track B (protected `release` environment)
**Decision Complete / Deferred Until Public Visibility**: on GitHub Free
private-period environment protections are unavailable, `release-draft`
execution is prohibited while the repository is private, and the
approved protected environment settings are applied and verified
immediately after the approved public visibility change and before any
`release-draft` run. The maintainer approved this contract/checklist
amendment direction on 2026-12-29 with two corrections applied here:
GitHub private vulnerability reporting enablement/verification is a
post-public-visibility setting (not a Gate 1 precondition; the
`SECURITY.md` fallback reporting route remains documented), and the §6
hard-blocker and single-approval wording is reconciled with the two-gate
model so Gate 2 or post-visibility-only features never block Gate 1.
This amendment separates repository-public-visibility approval (Gate 1)
from publication approval for the actual `release-draft` staged artifact
(Gate 2), prohibits reuse of dry-run/earlier-build artifact approval, and
records the tag-creation order. Candidate freeze/verification and
publication remain **BLOCKED** pending final candidate verification and
the applicable maintainer gates; this amendment must land in `main`
before candidate freeze. See
[results/2026-12-29-m4-g-release-preparation.md](results/2026-12-29-m4-g-release-preparation.md).

**State update (issue #98 public-visibility remediation):** the maintainer
decisions recorded in issue #98 were applied: the 13 TTBC-owned historical
spike files are licensed under MIT OR Apache-2.0 with provenance
preserved; non-secret historical metadata is explicitly accepted while
actual secrets/confidential material remain fail-closed; retained Actions
logs/artifacts were scanned with recorded coverage/limitations and accepted
as non-confidential; the active internal webhook was preserved after
ownership/dependency review with required security measures documented
and carried as a pre-visibility confirmation condition; detailed evidence
is held in a local restricted store outside the repository; and the
redacted public-surface re-audit passes on the updated tracked tree,
reachable history and GitHub surfaces. Repository visibility change
remained **BLOCKED** at that checkpoint on the carried webhook receiver
security confirmation and release environment protection
approval/configuration; those conditions were superseded by the issue
#73 infrastructure handoff and state update above (Track A PASS; Track B
deferred until public visibility). The final candidate rebuild/re-audit
remains #73 preflight. This update does not authorize publication, tags,
history rewrite, or visibility change.

**State update (issue #104 v0.1.1 packaging amendment, 2026-12-30):**
the frozen v0.1.0 release, tag, source and GitHub assets are unchanged.
v0.1.1 adds a second distribution channel: a pure-Ruby RubyGem named
`aot_mcp` (require name `aot_mcp`; renamed from the provisional `ruby-mcp`
identity by issue #124) for stock CRuby, together with the retained
source-checkout and pinned-Spinel native example archive paths.
This amendment **proposes** the RubyGems channel for v0.1.1 and requires
its own explicit maintainer approval; the earlier RubyGems exclusion for
the initial v0.1.0 release remains recorded and unchanged. The packaging
implementation and evidence ([results/2026-12-30-rubygems-packaging.md](results/2026-12-30-rubygems-packaging.md))
do not authorize claiming the name, publishing, changing account/
ownership settings, tagging or creating a GitHub release. The v0.1.1
approval package must bind the exact gem bytes/SHA256, the exact native
archive bytes/SHA256 and the exact release-notes bytes from one common
source commit/version/tree (including #103 Ruby 4.1 verification) and be
published only after explicit Gate 2-style authorization for each channel.
The stop conditions, exact-artifact binding, fail-closed staging and
post-publication verification rules in §6–§8 apply to the RubyGems
channel in addition to GitHub; automatic publication on arbitrary pushes
or tags is forbidden, RubyGems versions are non-overwritable (no yank/
retag/republish workaround), and Trusted Publishing OIDC with a protected
GitHub environment is preferred over long-lived tokens. `lib/aot_mcp/version.rb`
is set to `0.1.1` for v0.1.1 preparation; the common candidate must be
rebuilt/re-frozen with both channels' evidence before approval.

**State update (issue #124 rename, 2026-12-30):** the project, gem,
repository destination and public Ruby namespace were renamed from
`ruby-mcp` / `ruby_mcp` / `RubyMCP` to `aot_mcp` / `aot_mcp` / `AotMCP`
before the first RubyGems release. The frozen `v0.1.0` release, tag,
assets and historical evidence keep their original identifiers. The
GitHub repository was renamed in place to `ttbc-dev/aot_mcp` on
2026-12-30 (same repository ID/history; old URLs redirect), and the
branch protections/rulesets/environments, webhooks/same-repo policy and
downstream hand-off are verified in
[results/2026-12-30-aot-mcp-repository-migration.md](results/2026-12-30-aot-mcp-repository-migration.md).
The organization profile PR merge and RubyGems Trusted Publisher binding
remain owner/maintainer actions; no credential, name claim, tag, release
or publication is authorized by this code change. Final v0.1.1 candidate
artifact generation and publication approvals remain under #104.

## 2. M3-G hand-off reconciliation

The M3-G gate ([results/2026-12-23-m3-readiness.md](results/2026-12-23-m3-readiness.md),
merged via PR #84 at `8217312`) PASSed on both required CI targets:

| Hand-off item | Verified state at M3-G |
| --- | --- |
| Required native targets | macOS 15 arm64 (`blacksmith-6vcpu-macos-15`, Mach-O `minos=15.0 sdk=15.5`) and Linux x86-64 (`blacksmith-2vcpu-ubuntu-2404`, ELF, max `GLIBC_2.38`, stripped), candidate source commit `fba0d6110451ff98a1200bd1c418d0d8bfadded3`, packaged source-tree SHA256 `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2` |
| Candidate artifacts | macOS tarball `37b5e997ac6065d2ff671c303e55e8bf65c3dd7dca02fa673dfb022272059ea0` (1,137,647 B), binary `a3f1ebee7b246dddc0160feb1058b0a11b47df9bf5d9992013fbf0c257a3475d` (2,707,824 B); Linux tarball `1bfa3bce18e59aece9ccba973231dbcf4483c5d68f067dda871076d4d3e7da0a` (1,481,072 B), binary `c3d750b5ac2d1270a65678f20983e80444695308f4f4385f38c8767a7040ba5f` (3,729,320 B); local macOS 26 arm64 observation `d1dc66cc…` / `19a9fe5f…` (minos 26.0) is additional only |
| Required gates joined | 62/62 distribution cases (verification manifest, inspect/clean-smoke/CRuby source, clean-runtime/ABI/embedded inventory, wire parity + both pinned clients, measurements, negative controls) + 19/19 native product tests per required target; M3-G readiness report PASS; CI run [51473833332](https://github.com/ttbc-dev/aot_mcp/actions/runs/51473833332) |
| Toolchain pins | Spinel `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`; compiler build host remains CRuby 4.0.10), CRuby 4.1.0 development pin / supported series 3.4.13, 4.0.10 and 4.1.0 (+ separate 4.1.0 `--enable-frozen-string-literal` oracle; earlier 4.0.10 oracle comparison retained), protocol `2025-11-25`, pinned ruby-sdk `87cb94cc…` v1.13.1, MCP Inspector `2.13.0` (harness-only) ([pins/toolchain.json](pins/toolchain.json)) |
| Packaging / evidence commands | `make check` on CRuby 3.4.13/4.0.10/4.1.0; `make dist`; three-hook `tools/dist_verify.sh --require`; `tools/native_test.rb --require --report`; `tools/dist_evidence.rb --require`; `make m3-readiness`; full commands and tracked evidence under `docs/results/2026-12-23-m3-readiness/` |
| Accepted M3 limitation carried forward | Synchronous single-reader/single-writer stdio execution: delayed ping during handler work, no concurrent cancellation/EOF processing during handler execution, no library-enforced handler deadline; maintainer-accepted for v0.1.0 and must be disclosed as a support limitation (not full prompt-ping/cancellation conformance) |
| Completed-ID policy carried forward | Bounded outstanding-request accounting only (#79): client MUST NOT reuse an ID in a session; no lifetime duplicate detection, history cap or replay protection; reuse is a sender violation, not compliance or idempotence |
| Other named limits carried forward | Only MCP 2025-11-25 stdio tools subset; no HTTP/SSE, OAuth, client features, Resources/Prompts/sampling/tasks, modern 2026-07-28 discovery; only pinned ruby-sdk legacy mode and MCP Inspector CLI legacy mode exercised; no macOS 14 or earlier claim, no glibc < 2.38, musl or other architectures; fixed three-tool reference server (not generic tool discovery); consumer owns access control, rate limits and result sizing |
| Open distribution blockers | #69 license/notice implementation resolves the product license/notice and embedded mruby/json notice gaps; #98 grants the 13 TTBC-owned historical spike files MIT OR Apache-2.0 and accepts non-sensitive static build-host path metadata (rechecked for the final candidate); Track A webhook authorization improvements PASS; Track B protected `release` environment and GitHub private vulnerability reporting (with `SECURITY.md` fallback route retained) are post-public-visibility settings configured/verified immediately after Gate 1 (environment before `release-draft`; vulnerability reporting before publication) and are not Gate 1 preconditions; fresh candidate rebuild/reverification and the Gate 1/Gate 2 approvals remain required for release |

**Important:** M3-G candidate artifacts are evidence for M3 only. Any
change in M4 to product source (`lib/**`, `examples/**`), version,
packaging,
dependencies, license/notices, docs/release inputs or toolchain pin
invalidates those candidate hashes; #73 must rebuild and reverify the
final release candidate and bind new evidence to the exact approved
commit/tree.

## 3. Release scope, artifacts and channels

**Historical v0.1.0 release scope (published 2026-12-29; preserved as a
record).** The current `v0.1.1` dual-channel scope is defined by the §1
#104 amendment and §8; the GitHub native archive path is retained and
the RubyGem channel is added for `v0.1.1` under separate approval.

- **Release**, if and only if all gates in §5/#73 pass and the §8
  Gate 1/Gate 2 approvals are recorded:
  - public GitHub repository at the approved source commit with tag
    `v0.1.0` (exact version/tag/commit locked in the release manifest;
    source remains one Ruby codebase with zero runtime dependencies);
  - public GitHub release assets for the two required native targets:
    - `mcp-example-server-0.1.0-darwin-arm64.tar.gz`
    - `mcp-example-server-0.1.0-linux-x86_64.tar.gz`
    with deterministic version naming from `lib/ruby_mcp/version.rb`
    (`0.1.0` set during #73 release preparation; #73 confirms the
    approved release version before freezing the candidate commit/tree,
    and asset filenames, `tools/dist_name.sh` and `serverInfo.version`
    must report that same version),
    each archive verified unchanged from the preflight release manifest
    (candidate tarball/binary/source-tree SHA256 + release manifest),
    plus `SHA256SUMS` / release manifest and required license/NOTICE
    texts;
  - release notes/CHANGELOG for the exact version documenting supported
    API/protocol surface, runtime/platform support, known limitations and
    breaking changes.
- **Explicitly excluded from the initial release**: RubyGems/gem
  publication and all other package registries (RubyGems, npm, Docker,
  Homebrew, GitHub Packages), HTTP/OAuth/client/resources/prompts/
  sampling/tasks/new protocol generation features, generic/dynamic tool
  discovery servers, signed/notarized installers, and any asset not
  listed in the approved release manifest.
- **Published vs not published**: the public repository contains tracked
  source/tests/docs/evidence deemed safe by #70; release binary archives
  contain the product library source, reference consumer source/session,
  native binary, README/NOTICE/license files and manifest as built by
  packaging. Not published as product assets/installable dependencies
  and never embedded in release archives: harness-only ruby-sdk, MCP
  Inspector/Node/npm, `json_schemer`, Spinel compiler/libprism/RBS and
  other build-only tools, private TTBC fixtures/repositories/internal
  references, credentials, `.tmp`/build scratch, and unpromoted M0 slice
  artifacts. Historical M0/M3 evidence may become public only after the
  #70 public-surface audit/sanitization; it is not itself a supported
  release package. The reference server is an example consumer, not a
  generic runtime.

## 4. Public API, compatibility and disclosure policy

- **Supported vs experimental surface**: #68 defines and freezes the
  supported public Ruby consumer API. Candidate supported surface
  carried from M3 and subject to #68's reviewed freeze/name decision:
  `AotMCP::Server` (constructor, `register`, `seal`, `sealed?`,
  `serve_stdio`), `AotMCP::ToolRegistry`, `AotMCP::ToolDispatch`,
  `AotMCP::Transport::Stdio`, `AotMCP::Session::Lifecycle`,
  `AotMCP::Session::RequestTracker`, `AotMCP::Protocol::{JSONCodec,
  Envelope, Payload, Boundary}`, `AotMCP::Schema::{Definition,
  Validator}`, `AotMCP::VERSION` (the v0.1.0 historical name was
  `RubyMCP`), and the documented example consumer
  pattern (`examples/stdio_server.rb` + `examples/stdio_server/tools/*`).
  Internal/experimental (no stability guarantee; not part of the public
  contract): private/internal helper methods and classes, compiler
  workarounds, `experiments/**` (including historical M0 slice),
  `probes/**`, test harness/fixtures, `tools/**` harness, historical
  `docs/results/**`, private TTBC material and harness-only dependencies.
  #68 must record the authoritative list and any changes in its reviewed
  API freeze; documented API examples must use only the supported
  surface.
- **v0.x stability / breaking changes**: breaking changes are permitted
  during 0.x but MUST be documented in release notes/CHANGELOG with
  migration notes; patch releases preserve the same 0.x line's documented
  behavior, minor releases may contain breaking changes. **Explicit
  maintainer-approved exception (issue #124):** the v0.1.1 patch release
  carries the comprehensive `ruby-mcp`/`ruby_mcp`/`RubyMCP` ->
  `aot_mcp`/`AotMCP` rename as a documented breaking name/require/
  namespace change with migration notes; all other documented behavior
  is preserved and this exception does not relax patch stability
  generally. No implicit compatibility with the official MCP Ruby SDK or
  any unverified runtime is claimed.
- **Runtime/platform support**: CRuby 3.4.x, 4.0.x and 4.1.x (exact tested
  patches recorded in pins: 3.4.13, 4.0.10 and 4.1.0; separate 4.1.0
  frozen-string-literal oracle, with the earlier 4.0.10 oracle comparison
  retained; Spinel compiler build host remains CRuby 4.0.10);
  pinned Spinel macOS 15 arm64 (minos 15.0 / system libraries only) and
  Ubuntu 24.04 x86-64 (glibc 2.38, system library allowlist). No support
  claim outside these; M4 changes require fresh evidence and #73
  revalidation.
- **Disclosure requirements**: README, docs and release notes must state
  protocol subset, example-server scope (three fixed tools), synchronous
  execution limitation, completed-ID sender obligation, OS/ABI and
  client-mode limits, harness-only dependency separation, embedded
  component attribution/license notices, and unresolved items; failure
  to disclose an accepted limitation or an unresolved rights obligation
  is a release blocker.

## 5. Acceptance matrix mapped to M4 issues

**Issue graph** (dependency order; details in the matrix below):

```text
#67 M4-A release contract
 ├──> #68 M4-B API freeze ───────┬──> #71 M4-E public docs/examples ──┐
 │                               └──> #72 M4-F public CI/automation ──┤
 └──> #69 M4-C license/notices ──┬──> #70 M4-D history/public audit ──┼──> #73 M4-G preflight,
                                 ├──> #71 M4-E (also needs #68) ──────┤        explicit approval,
                                 └──> #72 M4-F (also needs #68) ──────┘        execution + verification
```


| Issue | Required deliverable / acceptance gate | Prerequisites | Evidence / exit condition |
| --- | --- | --- | --- |
| #67 M4-A | This release contract, issue graph, release checklist, freeze rules and approval gates committed | #66 closed (M3-G hand-off) | This document + [release checklist](m4-release-checklist.md) + [result record](results/2026-12-24-m4-a-contract.md); no product/test code change and no tag/release/visibility/publication change (only docs/contract/evidence and generated candidate NOTICE/inventory license-status text in `tools/package.sh` and `tools/embedded_inventory.rb` aligned with the recorded policy) |
| #68 M4-B | Freeze and verify v0.x public Ruby consumer API: explicit public/internal surface, documented consumer API, standalone compatibility/API tests (ordinary CRuby + pinned Spinel), reviewed ADR/reference; remove/mark accidental surface through reviewed decisions | #67 | Reviewed API freeze ADR/docs + authored API/compatibility test results on CRuby 3.4.13/4.0.10/4.1.0 and pinned Spinel native; no hidden dependency/dynamic loading; changed lib/** requires new candidate evidence |
| #69 M4-C | Resolve licensing/copyright and complete redistribution notices: add approved LICENSE-MIT/LICENSE-APACHE, copyright/NOTICE files, per-file provenance audit (including private TTBC spike derivations and MCP/SDK transition material), reconcile embedded Spinel runtime + mruby-derived notice gap + bundled `json` provenance, include mandatory texts in archives, validate notices | #67 | Human decision + LICENSE/NOTICE/attribution files consistent with MIT OR Apache-2.0 / TTBC; complete evidence-backed provenance for every copied/distributed component; archive/source notice inventory pass and independent review separating original/third-party obligations; unknown/conflicting rights = BLOCKED |
| #70 M4-D | Audit repository history/artifacts for safe public visibility: tracked tree/all history/branches/tags into public scope, Issues/PRs/comments, wiki/releases, Actions artifacts/logs, docs/results transcripts, archives; review private spike paths/personal identifiers/private URLs/credentials/local paths; outbound links usable without private access; restricted remediation plan; coordinate #69 | #67, #69 | Public-surface/history audit report with no unresolved exposure blocker in surfaces becoming public; sensitive details held only in a maintainer-approved private store outside surfaces becoming public (any sensitive detail in public-scope surfaces redacted/removed and re-audited); maintainer review of audit and any irreversible operation before visibility change; final candidate rechecked after remediation |
| #71 M4-E | Public documentation/examples/onboarding: rewrite README around actual API/support matrix; quickstart, static registration/schema/result/error/stdio/CRuby+pinned Spinel compile; independent multi-tool example; document runtimes/OS/ABI, pins, install/source/tag/example binary use, build/test/checksum verification, execution/cancellation/ping/resource/security bounds, unsupported features/troubleshooting/limitations; contribution guide incl. inbound dual license (#69), bug/security route, CHANGELOG/release notes, API reference/attribution; test every command from fresh checkout/extracted package on both native targets + CRuby | #68, #69 | Public quickstart works independently with documented dependencies; same example source across runtimes; public API/compat/limitations/license match approved scope/evidence; docs/links tested and independently reviewed; CHANGELOG/release notes ready for exact version |
| #72 M4-F | Public GitHub Actions CI and artifact-bound release automation: replace every active Blacksmith runner with suitable standard GitHub-hosted runners (verify actual architecture), preserve CRuby matrix/pins/native tests/artifact verification/#21 dedup policy; least-privilege permissions, pinned/reviewed actions, bounded timeouts, untrusted PR isolation, no secrets for public test gates; separate build/publication authority; exact reviewed commit/version candidate build with approved notices/checksums/manifest; verify extracted artifacts with M3 suite on both targets; promote exact verified bytes without rebuilding; private-safe dry run/negative controls (wrong/missing platform, mismatched tag/commit, manifest/hash substitution, absent results, timeout, failed job) | #68, #69 | Standard GitHub-hosted runner legs record architecture/pins/source/artifact digests; no active Blacksmith runner remains at release; fail-closed preparation with verified identities/notices; untrusted PR cannot exercise publish authority; dry run/negative controls complete; no published release/tag/visibility change before maintainer approval |
| #73 M4-G | Final pre-release audit and first approved release: reconcile #67–#72 and M3 conditions; confirm exact version/tag (`v0.1.0` proposal), update `lib/ruby_mcp/version.rb` (`RubyMCP::VERSION`) to the approved version, rebuild, then lock/freeze the exact candidate commit/tree, API/docs/licensing/public-surface audit; rebuild/reverify after any further input change; run both CRuby series + native package checks/real clients/clean runtime/inventory/evidence-bound release manifest; independent review of checklist/check runs/negative controls/audit/claims; issue GO/BLOCKED recommendation with candidate asset names, blockers and limitations; obtain Gate 1 explicit maintainer approval for the exact frozen source/tag/version/tree and repository public visibility change; after visibility configure/verify the protected `release` environment and GitHub private vulnerability reporting (or record its unavailable disposition with `SECURITY.md` fallback route retained); dispatch `release-draft`, obtain Gate 2 explicit maintainer approval naming the actual staged manifest/digests/tag target/channels, create the tag at the exact commit after staging and before environment approval, approve the protected environment, publish only the exact approved staged bytes, and verify repo public, tag target, asset SHA256s, quickstart/entry point/published package/docs/license links and GitHub-hosted CI green; record result/update roadmap/README | #70, #71, #72 | Reviewed preflight with all evidence tied to approved candidate and zero unresolved mandatory blockers; `RubyMCP::VERSION`, asset filenames and `serverInfo.version` match the approved version/tag version; Gate 1 approval recorded before visibility change and Gate 2 approval recorded before tag/publication from actual staged bytes; Gate 2 or post-visibility-only settings never block Gate 1; published repo/tag/release assets match manifest and docs/quickstart/license visible/working; public CI active/green; release outcome recorded; if applicable approval absent → BLOCKED and repo remains private |

## 6. Hard release blockers (fail-closed)

Any one of the following makes the release **BLOCKED**; no gate may be
silently waived, downgraded or bypassed, and no release/tag/visibility
change may proceed. These blockers apply at the gate/operation they
govern: a condition that can only be satisfied after Gate 1 (a
post-public-visibility setting or Gate 2 staged-artifact approval)
blocks only the associated post-visibility/publication operation and
never Gate 1 itself. Fail-closed conditions for actual
secrets/confidential exposure, licensing/rights, verification gaps and
artifact mismatch remain mandatory for the gate they govern.

1. **Missing/inconsistent license decision or rights**: no explicit
   maintainer license/copyright decision, missing or contradictory
   LICENSE/NOTICE/attribution files, unresolved third-party or embedded
   component provenance/notice obligations (including the M3-E mruby
   notice and bundled-`json`/ruby/json findings or any new unknown
   right), or redistribution not permitted for any shipped component.
2. **Unsafe public history/artifacts**: unresolved exposure in history,
   tracked content, Issues/PRs/comments, releases/wiki, Actions logs or
   artifacts, generated archives or external links requiring private
   access/credentials/secrets; unredacted sensitive findings, sensitive
   details recorded in any surface becoming public instead of a
   maintainer-approved private store; unresolved #70 audit blocker.
3. **Unverified platform/asset or stale evidence**: missing or non-PASS
   required M3/M4 gate on either required native target (macOS 15 arm64
   or Linux x86-64), mismatched/unbound candidate digests, missing
   required tests/clients/clean-runtime/dependency/notice verification,
   stale evidence after any changed product/packaging/license/docs
   release input, or an asset not matching the approved release manifest.
4. **Unresolved required M3 condition**: any M3 required condition not
   closed or not explicitly maintainer-accepted and disclosed; accepted
   limitations (synchronous execution, completed-ID sender obligation)
   must be disclosed as limits and never promoted to stronger support
   claims; unaccepted new conditions block.
5. **Missing approval or authorization**: no explicit maintainer approval
   for the exact frozen candidate source/tag/version/tree and the
   repository public visibility change (Gate 1); or no separate explicit
   maintainer publication approval naming the actual `release-draft`
   workflow run's staged release manifest/SHA256SUMS and asset digests,
   tag target commit and publication channels (Gate 2); approval of a
   dry-run or other earlier artifact reused for a later build; or no
   explicit maintainer approval for the exact restricted #70 history
   rewrite/removal/redaction operation required by §7/§8 before it runs.
   Each gate blocks only the operations it authorizes: absent Gate 1
   blocks the visibility change and repository remains private; absent
   Gate 2 blocks tag creation, release creation and publication only,
   and does not prevent Gate 1 or post-visibility configuration. Gate 2
   approval cannot be required as a Gate 1 precondition, and
   post-visibility-only settings cannot block Gate 1.
6. **Automation/infra failure**: public runner CI red, timeout, secret
   requirement for public test gates, unpinned/unreviewed action or
   dependency, active Blacksmith runner at release, failed release
   dry-run/negative controls, or `release-draft` execution while the
   repository is private or before the protected `release` environment is
   configured and verified. The release workflow enforces this
   technically in `release-draft` preflight (before build/promote) and
   re-verifies before `publish-draft` executes `release_publish.rb` via
   `tools/release_environment_gate.rb` (public repository, required
   reviewer, no admin bypass, wait-timer 0, `main`-only branch policy);
   failure blocks before any write authority runs. Post-visibility security controls (protected
   `release` environment before `release-draft`; GitHub private
   vulnerability reporting enablement/verification before publication,
   with the `SECURITY.md` fallback reporting route retained if GitHub
   reports the feature unavailable) are verified after Gate 1 and block
   only the associated post-visibility/publication operations, never
   Gate 1 itself. All fail-closed conditions for actual secrets,
   licensing/rights, verification gaps and artifact mismatch remain in
   force.

## 7. Release freeze rules

- **Preparation phase (#67–#72)**: source, API, license/NOTICE,
  documentation and release automation may change under their issues;
  repository remains private; no tags/releases/publication/visibility
  change; #72 dry runs and private rehearsals only; no external package
  registries. History rewrite/removal/redaction is forbidden during
  preparation except a restricted #70 remediation that the maintainer
  explicitly approves for that exact operation before it runs (never
  agent-initiated; the approval record is kept in #70 without sensitive
  details, while sensitive details are held in a maintainer-approved
  private store outside surfaces becoming public and must be
  redacted/removed from any public-scope surface before visibility
  change; completed before #73 candidate freeze).
- **Candidate freeze (#73 preflight lock)**: when #73 starts its
  preflight, it records the exact candidate source commit/tree, version,
  tag proposal, toolchain pins, artifact filenames, dependency/license
  notices, docs/release notes, public-surface audit and verification
  requirements in a release manifest. The approved version
  (`lib/aot_mcp/version.rb` / `AotMCP::VERSION`; historical v0.1.0 used
  `lib/ruby_mcp/version.rb` / `RubyMCP::VERSION`) MUST already be applied
  and rebuilt before the candidate commit/tree is recorded; any later
  version change invalidates the frozen evidence and requires a new
  candidate build, freeze and approval. After that point, **any** change
  to product source, version/tag, packaging, license/notices, public
  docs/release notes, dependency/toolchain pins or release automation
  input invalidates the frozen evidence; all required checks must be
  rebuilt and rerun and the release manifest/approval refreshed.
  Read-only dry-run release rehearsal artifacts are validation evidence
  only, not publication artifacts; they cannot be approved for
  publication or substituted for a later `release-draft` run's staged
  bytes. No history rewrite/removal/redaction may occur under a frozen
  candidate or approval; all approved #70 remediation must already be
  complete. If new exposure requiring rewrite is discovered after
  candidate freeze, the current candidate/approval is invalid and
  release is BLOCKED: returning to #70 preparation requires fresh
  explicit maintainer approval for that exact restricted operation,
  followed by a rebuilt candidate and new freeze/approval.
- **Approval freeze and two-gate publication**: Gate 1 is explicit
  maintainer approval in #73 naming the exact frozen candidate source
  commit/tree/version/tag and authorizing the repository public visibility
  change only (plus immediate post-visibility configuration/verification
  of the approved protected `release` environment and GitHub private
  vulnerability reporting, with the `SECURITY.md` fallback reporting
  route retained if the GitHub feature is unavailable). Gate 1 does not
  require Gate 2 approval or any feature available only after the
  repository becomes public; it does not authorize tag creation,
  `release-draft` execution before environment verification, or release
  publication. After visibility change, protected-environment
  verification and post-visibility vulnerability-reporting
  verification/record, an authorized operator dispatches `release-draft`
  for the exact frozen candidate; its read-only build/verify/promote jobs
  stage the actual publication candidate. Gate 2 is separate explicit
  maintainer approval in #73 naming the actual `release-draft` workflow
  run, staged release manifest/SHA256SUMS and asset digests, exact tag
  target commit and publication channels; approval of a dry-run artifact
  or an earlier build never carries over to a later build/staging run.
  After Gate 2, the approved staged bytes, tag target and manifest are
  frozen. No rebuild, substitution, retagging, history rewrite or asset
  mutation after approval; if anything changes, Gate 2 approval is invalid
  and a new `release-draft` run, staging and approval are required (plus
  returning to Gate 1/candidate freeze if a release input changed).
  History remediation requires returning to #70 preparation with fresh
  explicit maintainer approval for that exact operation, then a rebuilt
  candidate, new freeze and new approvals.
- **Execution boundary**: preparation/agents may produce evidence and
  recommend GO/BLOCKED only. Irreversible operations require explicit
  maintainer approvals recorded in #73 and are executed through supported
  GitHub mechanisms in this order:
  1. Obtain Gate 1 approval naming the exact frozen candidate
     source/tag/version/tree; then change repository visibility to public.
     Gate 1 requires neither Gate 2 approval nor any post-visibility-only
     feature already configured. No tag, release or publication occurs at
     this step. Gate 1 does not authorize `release-draft` before
     environment verification.
  2. Immediately after public visibility, create/configure the protected
     `release` environment with the approved settings (required reviewer
     `shimpeiws`, `prevent_self_review: false` for the sole maintainer,
     `can_admins_bypass: false`, deployment branch policy `main` only,
     wait timer `0`, no environment secrets) on GitHub Free and verify
     protection via read-only API/UI. Also enable/verify GitHub private
     vulnerability reporting for the now-public repository (or record the
     read-only unavailable disposition while retaining the `SECURITY.md`
     fallback reporting route). Private-period `release-draft` execution
     is prohibited; do not dispatch `release-draft` until protected
     environment verification succeeds, and do not publish until the
     vulnerability-reporting setting/record is verified. The release
     workflow `release-draft` preflight enforces this technically via
     `tools/release_environment_gate.rb` (read-only), failing closed
     before build/promote/publish-draft if the repository is private or
     the required reviewer/admin-bypass/wait-timer/branch-policy
     protections are not verified; `publish-draft` re-verifies the same
     gate before `release_publish.rb` creates the draft.
  3. Dispatch `release-draft` for the exact frozen version/tag/source
     commit with the exact authorization text. Its read-only
     preflight/build/verify/readiness/promote jobs stage the actual
     publication bytes; `publish-draft` waits for protected-environment
     approval. The workflow does not create tags.
  4. After staging completes and before environment approval, obtain
     Gate 2 publication approval naming that exact workflow run, staged
     release manifest/SHA256SUMS and asset digests, tag target commit and
     publication channels. Then create/push tag `v<version>` at the exact
     frozen source commit. This order is confirmed safe with the current
     workflow: preflight/promote accept an absent tag and reject a
     mismatched tag, and `release_publish.rb` requires the existing
     matching tag only when `publish-draft` executes after environment
     approval.
  5. Approve the protected `release` environment for that `publish-draft`
     job; `release_publish.rb` revalidates authorization, existing tag,
     staging digests/evidence and creates a draft release from exactly
     the approved staged bytes. Publish that approved draft release
     without rebuilding/substituting/retagging assets; no external
     package channel is authorized.
  6. Confirm no active Blacksmith runner remains, public CI is
     configured least-privilege, no secrets are required for public test
     gates, and release build/publish authority remains separated.
  Blanket or implied approval is insufficient; an approval recorded
  outside #73 cannot replace that record. History
  rewrite/removal/redaction is not a #73 execution operation: any
  approved #70 remediation is complete before candidate freeze, and if
  new exposure is found during execution the operator stops, marks
  release BLOCKED, invalidates the candidate/approval, and returns to #70
  preparation with fresh explicit maintainer approval before any
  rewrite/rebuild/re-freeze/reapproval.
- **Post-release**: after authorized publication, #73 verifies repository
  visibility, exact tag/commit, release assets vs manifest SHA256,
  quickstart/entry point accessibility without private access, published
  package run, docs/license links and GitHub-hosted CI green, then
  records the result and updates roadmap/README with honest support
  claims. No changes to an immutable published tag/assets; follow-up
  fixes use a new release with fresh evidence.

## 8. Approval owner and timing

- **Owner**: the repository maintainer (TTBC maintainer `@shimpeiws`),
  the human authority for policy decisions and irreversible operations.
  Agents and automated release jobs may prepare, verify, report and
  propose; they never self-approve or perform publication/visibility
  changes based solely on an issue or checklist.
- **Maintainer checkpoints (explicit human review/approval before release)**:

  | Checkpoint | Maintainer responsibility / required record | Timing |
  | --- | --- | --- |
  | License / copyright / notices | Confirm the MIT OR Apache-2.0 (TTBC) decisions, copyright holder, NOTICE/attribution separation; review #69 evidence that LICENSE files, per-file provenance and embedded Spinel/mruby/json notices are complete and consistent; no unknown/conflicting rights | Before #73 preflight GO and before any archive/source publication; #69 closure is a prerequisite to #70/#71/#72 |
  | Public-history / provenance audit | Review the #70 public-surface/history/artifact audit; approve any restricted remediation and explicitly approve any irreversible history rewrite/deletion/redaction operation for that exact operation before it runs; confirm no unresolved exposure blocker remains | Before any #70 history remediation runs and before #73 candidate freeze/GO; approval/decision record kept in #70 without sensitive details, sensitive details held in a maintainer-approved private store outside surfaces becoming public (and redacted/removed from public-scope surfaces with re-audit before visibility change), never copied into public issues/evidence |
  | CI runner switch and release automation | Approve the #72 standard GitHub-hosted runner configuration (verify actual target architectures, least privilege, no secrets in public test gates) and confirm no active Blacksmith runner remains; review dry-run and negative-control evidence | Before #73 GO and before public-release execution; current #21 spend policy applies during preparation |
  | Exact source / tag / version / release manifest | For the current `v0.1.1` candidate: confirm `v0.1.1` and exact tag `v0.1.1`, freeze commit/tree, version source (`AotMCP::VERSION` in `lib/aot_mcp/version.rb` set to `0.1.1` with asset names and `serverInfo.version` matching), the completed issue #124 `aot_mcp` rename and migration, asset filenames, manifest fields and verification requirements, common candidate with completed #103 Ruby 4.1 support and #104 gem packaging; review GO/BLOCKED recommendation and independent preflight review. The published `v0.1.0` candidate record remains immutable and is not re-frozen | At `v0.1.1` candidate freeze; any later input change requires new freeze/evidence and reapproval |
  | Repository public visibility change (Gate 1 — historical v0.1.0, completed) | Completed for `v0.1.0` on 2026-12-29; the repository is public. Retained as audit record; not repeated for `v0.1.1`, whose preparation and publication proceed under the current checkpoints in this table | Completed before the `v0.1.0` release; no visibility change is pending for `v0.1.1` |
  | Protected `release` environment | The existing protected `release` environment is configured and reused for both publication channels (`release.yml` `publish-draft` and `rubygems.yml` `publish-gem`): required reviewer `shimpeiws`, `prevent_self_review: false` (single maintainer), `can_admins_bypass: false`, deployment branch policy `main` only, wait timer `0`, no environment secrets. Re-verify via `tools/release_environment_gate.rb` before any `release-draft` or `publish-gem` execution | Re-verified immediately before the applicable publication job; absent verified protection => BLOCKED for that publication job |
  | GitHub private vulnerability reporting | Enabled and verified on the public repository (`SECURITY.md` fallback reporting route retained). Re-verify/record before publication if repository settings change | Before publication; absent verification/record => BLOCKED for publication |
  | Publication of actual staged artifacts (Gate 2 — current v0.1.1 dual-channel) | Give separate explicit approval in #104/#73 naming the actual staged artifacts: the `release-draft` workflow run/staging manifest/SHA256SUMS/GitHub asset digests and the staged RubyGems gem manifest/install-report digests, the exact common source commit/tree/version/tag, channels and publication order; authorizes creating/pushing tag `v0.1.1` at that exact commit after staging completes and before environment approval, approving the protected `release` environment for `publish-draft` and `publish-gem`, and publishing exactly those staged bytes; dry-run or earlier-artifact approval never carries over | After both channel stagings complete and before environment approval/publication; absent approval => no tag and no GitHub release/RubyGems publication |
  | v0.1.1 RubyGems channel and first-upload approval (issue #104 amendment, renamed by #124) | Confirm the `aot_mcp` name/namespace claim and first-publish plan, RubyGems account ownership, MFA and Trusted Publishing / pending trusted publisher configuration bound to canonical `ttbc-dev/aot_mcp`, workflow `rubygems.yml` and environment `release` (account ID for first upload), reuse of the existing protected `release` environment, exact common candidate source commit/tree/version/tag, exact `aot_mcp` gem filename/bytes/SHA256 and manifest/install-report digests (exact pinned Ruby patches 3.4.13/4.0.10/4.1.0), matching GitHub native archive/release-notes digests, and dual-channel publication order; authorizes running `rubygems.yml` staging and `publish-gem` for exactly those staged bytes only. Approval of `v0.1.0` GitHub publication or of a dry-run/earlier gem build never carries over. Name claiming, ownership/account changes, publication or any yank/retag/republish require explicit authorization; no push/tag trigger may publish | After common-candidate staging/verification and before any RubyGems claim/upload; absent approval => BLOCKED, no name claim and no RubyGems publication; RubyGems version is non-overwritable |
  | Post-release verification | Review the recorded publication result and verification evidence for both channels (repository public, tag target, GitHub asset SHA256s, RubyGems anonymous fetch/install/Bundler/checksum/metadata, native quickstart/entry point, docs/license links, public CI green); issue #104 remains open until both channels are published and verified; approve any follow-up release rather than mutating published assets | After authorized execution; record under `docs/results/` and update roadmap/README |

- **Approval timing**:
  1. **Policy decisions** — recorded for release scope/version proposal,
     channels, v0.x breaking-change policy, license/copyright/NOTICE
     policy (recorded in #67/#69 comments; API freeze and license/NOTICE
     implementation and evidence recorded via #68/#69 in ADR 0006 and
     ADR 0007).
  2. **Preflight GO/BLOCKED review** — for the current `v0.1.1`
     candidate after the common candidate, #103 Ruby 4.1 support and #104
     gem packaging evidence are ready; the frozen candidate/release
     manifest is reviewed and any unresolved blocker yields BLOCKED and no
     publication. This includes explicit maintainer approval of any
     contract/checklist amendment before candidate freeze.
  3. **Historical Gate 1 (v0.1.0 only, completed)** — repository public
     visibility was approved and completed on 2026-12-29; no Gate 1
     visibility step is pending or repeated for `v0.1.1`.
  4. **Gate 2 — approval for the actual staged v0.1.1 artifacts** — after
     the dual-channel staging complete, explicit maintainer approval must
     name the actual staged GitHub release manifest/SHA256SUMS/asset
     digests, the staged RubyGems gem/manifest/install-report digests, the
     exact tag target commit and both publication channels (GitHub Release
     + RubyGems). Approval of a dry-run or earlier build cannot be reused
     for a later build/staging result. A separate approval comment must
     name exact values/digests, the `aot_mcp` name/ownership/MFA/Trusted
     Publishing confirmation (canonical `ttbc-dev/aot_mcp` repository,
     `rubygems.yml`, `release` environment) and the existing protected `release`
     environment; blanket or implied approval is insufficient. Tag
     creation occurs only after staging completes and before protected-
     environment approval for `publish-draft` / `publish-gem`.
  5. **Execution and verification** — only after the applicable approval,
     by an authorized maintainer/operator through supported GitHub
     mechanisms: publish the GitHub release from exact staged bytes via
     the existing protected-environment flow and run `rubygems.yml`
     `publish-gem` for the exact staged gem under the protected `release`
     environment; verify both channels anonymously/read-only and record
     the result. #104 stays open until both channels are published and
     verified.
- **While preparing the next candidate**: the repository is public and
  `v0.1.0` is published with immutable assets; preparation of the
  `v0.1.1` candidate (including local/CI verification and dry-run
  rehearsals) may proceed, but no new tag, GitHub release, RubyGems name
  claim, ownership/credential change or package publication occurs
  without the explicit maintainer approval for the actual staged
  artifacts described above. Missing approval leaves publication BLOCKED
  and the frozen `v0.1.0` assets/tag unchanged. The release checklist is
  in [m4-release-checklist.md](m4-release-checklist.md).

## 9. Byte-bound candidate/promotion contract (issue #126; mandatory from the next release)

Status (2026-12-31): **mandatory for the next release (`v0.2.0`) and any
intervening patch release.** The historical sections above and all
`v0.1.0`/`v0.1.1` tags, releases, assets and publication records remain
immutable provenance. This section supersedes the historical same-run
publication path for future releases.

- **Read-only candidate generation**: `.github/workflows/release-candidate.yml`
  is manually dispatched on trusted `main` with exact version/tag/full
  source commit and pinned toolchains; default strict `dry-run` produces
  no tag, draft release, asset upload or registry publication. It builds
  and verifies both native example-server distributions (macOS arm64 and
  Linux x86-64) and the RubyGem from the same reviewed source/tree while
  preserving the required CRuby matrix, frozen-string-literal oracle,
  pinned Spinel/native tests, clean-runtime/wire/interop/distribution
  contracts, packaging negative controls and license/provenance checks.
  It stages exact verified bytes, manifests, checksums, release notes,
  verification records and a canonical, versioned approval package
  (`aot_mcp-release-approval-package/1`) with a deterministic canonical
  SHA256 `approval_digest` binding repository, version, tag, source
  commit/tree, toolchain, verification results, channel staging
  run/attempt/artifact identities and every artifact filename/size/SHA256.
  Incomplete, expired (168 hours), substituted, mismatched, unverified,
  overridden or non-publication-eligible packages are refused. The
  package and digest are downloadable/reviewable; verification-only
  material is staged separately from user-facing release assets/gem
  contents.
- **Separate promotion workflows**: `release.yml` (GitHub) and
  `rubygems.yml` consume the exact previously staged candidate artifact
  by approved run/attempt/artifact identity and approval digest; they
  never rebuild, repackage or substitute bytes in publication-mode jobs.
  Write-capable jobs use trusted workflow/control code from the
  dispatched commit, the protected `release` environment (required
  reviewer `shimpeiws`, no admin bypass, `main`-only deployment policy,
  no environment secrets), least-privilege permissions and full-SHA
  pinned actions. `release.yml` creates an annotated tag at the approved
  commit only after authorization, rejects conflicting/lightweight/wrong
  target tags, creates only a **draft** GitHub Release from approved
  assets/notes and verifies tag/draft identity/metadata/digests/downloaded
  bytes; final publication of the draft is a separate explicit maintainer
  action. `rubygems.yml` retains canonical `ttbc-dev/aot_mcp` / workflow
  `rubygems.yml` / environment `release` OIDC Trusted Publishing with no
  long-lived key/secret, requires explicit channel authorization and a
  matching already-published GitHub release, pushes only exact staged gem
  bytes, and never overwrites/yanks/auto-republishes. Required workflow
  identity changes require maintainer approval of a Trusted Publisher
  migration (stop condition).
- **Explicit authorization binding**: approval metadata and maintainer
  approval must name the exact candidate run/attempt/artifact,
  `approval_digest`, source commit/tree, tag/version and both channels.
  Promotion authorization strings are exact:
  `authorize-release-draft <tag> <source_commit> <approval_digest>` for
  GitHub draft promotion and
  `authorize-rubygems <tag> <source_commit> <approval_digest>` for
  RubyGems. Missing/wrong authorization, wrong source/tag/run/attempt/
  artifact/digest, altered package/asset/evidence, expired/missing
  evidence, failed verification, untrusted branch/source or tag/release
  conflicts fail closed with no write. A retry changing approved source
  or bytes requires a new candidate run and new package/approval.
- **Sequencing and partial success**: candidate staging/approval →
  GitHub annotated tag + draft → separate maintainer draft verification
  and final publication → RubyGems explicit publication. GitHub and
  RubyGems are non-atomic; if one channel already published exact bytes,
  verify and stop/preserve immutable bytes, never retag/overwrite/yank/
  auto-republish. Safe retry reuses matching annotated tag/draft and
  uploads only missing approved assets; mismatches fail closed.
- **Legacy path disabled**: the historical same-run workflow path and
  weak tag/source-only authorization are no longer authorized for future
  releases. `tools/release_publish.rb --execute` and
  `tools/gem_release.rb publish` fail closed; operator runbook and
  post-publication anonymous download/digest/clean-install/native-smoke
  and closure steps are in
  [release-candidate.md](release-candidate.md). Tests and mock promotion
  rehearsals do not claim a real publication was exercised; actual
  publication remains a separate explicit maintainer-approved release
  execution.

**State update (v0.2.0 release preparation, 2027-01-02, issue #154):**
the frozen historical v0.1.0/v0.1.1 records and the #67–#126 evidence
above remain unchanged as provenance. For v0.2.0, a new maintainer
approval record (issue #120 2027-01-02 comment; release tracking issue
#154) approves the product specification only: the v0.2.0 implemented and
verified Public API, compatibility policy and migration notes (#114–#120
and related ADR 0006/0009/0010/0011/0012); deferral of the #113 / ADR 0011
bounded non-regexp JSON Schema expansion beyond v0.2.0 to v0.3.0 or later
with the bounded M1/v0.1 subset unchanged and `pattern`/
`patternProperties` NO-GO maintained; and the documented remaining
limitations (default synchronous execution, opt-in bounded execution,
cooperative cancellation/deadline semantics, no forced handler
interruption, explicit protocol/content bounds, Resources/Prompts/
Completion not implemented, and MCP 2025-11-25 stdio tools server scope).
Release preparation sets `AotMCP::VERSION` to `0.2.0` and aligns release
notes/README/installation/support/compatibility/ADR status records; the
release candidate is generated through #126's read-only
`release-candidate.yml` strict dry-run from the exact reviewed `main`
source commit, and the canonical approval package/digest is verified with
`tools/release_candidate.rb verify-staging` for both GitHub Release and
RubyGems channels.

**State update (v0.2.0 published, 2027-01-02, issue #154):** the exact
staged v0.2.0 artifacts were published on GitHub Release (tag `v0.2.0`,
Release ID `507606118`, published `2027-01-02T12:47:56Z`, latest, 14
verified assets) and RubyGems.org (`aot_mcp` `0.2.0`, SHA256
`aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`) from
release source commit `dd3385a210e1434593a5e881c3ccf735d3667f18` after
explicit Gate 1, Gate 2 and separate RubyGems channel approvals recorded
in #154, under the protected `release` environment and OIDC Trusted
Publishing. No rebuild, substitution, retag, overwrite or yank occurred;
no `v0.1.0`/`v0.1.1` record or asset changed. Post-release verification
is recorded in
[results/2027-01-02-v020-publication.md](results/2027-01-02-v020-publication.md).
