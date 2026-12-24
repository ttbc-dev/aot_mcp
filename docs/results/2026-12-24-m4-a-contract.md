# Decision record: M4-A initial OSS release contract and approval gates

Status: PASS (contract, release checklist, issue graph and freeze/approval
rules committed) on CRuby 4.0.10 and 3.4.13 `make check`; CRuby 4.0.10
frozen-string-literal product oracle PASS; native product tests **NOT RUN**
for this issue (contract/docs change with license-status notice text only:
no `lib/`, `test/` or `examples/` product code changed — `tools/package.sh`
and `tools/embedded_inventory.rb` license-status strings were aligned to the
recorded policy; the M3-G native evidence at `fba0d61` remains historical
and changed packaging input requires #73 rebuild/reverification).
Repository visibility remains **PRIVATE**; no tag, release, asset upload,
license-file adoption, history rewrite or publication occurred.

Issue: #67 — M4-A: Define the initial OSS release contract and approval
gates. Tested revision: PR #85 (`issue-67-agent`) working tree based on
`569bf73bae5bbcdfe80ab3248850ecf3680a6418` with this change's
contract/docs/evidence edits applied (PR base main
`82173122419f0b27a78ae55dd23e4d6b13533de5`, after PR #84 merged). The
`make check` transcripts below were captured from that PR working tree,
not from `8217312`. Prerequisite hand-off:
M3-G readiness result
[2026-12-23-m3-readiness.md](2026-12-23-m3-readiness.md) (merged via
PR #84 at `8217312`).

## Reproduction

- Date: 2026-12-24; host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  `2025-11-25` @ `f440e1ea`, CRuby 4.0.10 / 3.4.13, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`),
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Inputs:
  - M3-G hand-off [2026-12-23-m3-readiness.md](2026-12-23-m3-readiness.md)
    and tracked per-platform evidence under `2026-12-23-m3-readiness/`
    (required candidates macOS 15 arm64 + Linux x86-64 at source
    `fba0d61`, same packaged source tree `021212ef…`; 62/62 joined
    distribution cases + 19/19 native product tests each; CI run
    `51473833332`);
  - [docs/m3-distribution-contract.md](../m3-distribution-contract.md),
    [docs/product-direction.md](../product-direction.md),
    [docs/protocol-core.md](../protocol-core.md),
    [docs/protocol-boundary.md](../protocol-boundary.md),
    [docs/server-contract.md](../server-contract.md),
    [ADR 0004](../decisions/0004-runtime-compatibility-and-oracles.md),
    [ADR 0005](../decisions/0005-m0-verdict-conditional-go.md),
    [docs/embedded-component-inventory.md](../embedded-component-inventory.md),
    [docs/licensing.md](../licensing.md), [CONTRIBUTING.md](../../CONTRIBUTING.md);
  - maintainer policy decisions recorded in issue #67 (comment
    2026-12-23) and issue #69 (comments 2026-12-23 and 2026-12-24):
    v0.1.0 tag/version proposal, public GitHub source + verified native
    example binaries for macOS arm64/Linux x86-64 (RubyGems excluded),
    0.x documented breaking changes, MIT OR Apache-2.0 for original code,
    copyright holder TTBC, NOTICE/attribution separation policy.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  "$(mise exec ruby@4.0.10 -- which ruby)" tools/product_test.rb
gh repo view ttbc-dev/ruby-mcp --json nameWithOwner,isPrivate,visibility
gh api repos/ttbc-dev/ruby-mcp/tags --paginate
gh api repos/ttbc-dev/ruby-mcp/releases --paginate
```

New check transcripts normalize the local home-directory prefix to
`$HOME` so no personal local path is recorded in new evidence.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| M4 release contract committed | scope, M3-G reconciliation, artifacts/channels, API/compatibility policy, acceptance matrix, blockers, freeze rules, approval owner/timing | [docs/m4-release-contract.md](../m4-release-contract.md) | PASS | [m4-release-contract.md](../m4-release-contract.md) |
| Release checklist committed | preparation #67–#72, freeze/preflight #73, explicit approval, execution, post-release checks; checkboxes require tracked evidence | [docs/m4-release-checklist.md](../m4-release-checklist.md) | PASS | [m4-release-checklist.md](../m4-release-checklist.md) |
| Issue graph mapped to M4 issues with prerequisites | #67 → #68/#69; #68 → #71/#72; #69 → #70/#71/#72; #70+#71+#72 → #73; explicit prerequisites/acceptance per issue | matrix + graph in contract §5; mirrored in [roadmap](../roadmap.md) | PASS | [m4-release-contract.md](../m4-release-contract.md), [roadmap.md](../roadmap.md) |
| M3-G hand-off reconciled | actual candidate identities/support matrix/limits/blockers/commands from M3-G evidence, not memory | reconciled table: required macOS 15 arm64 + Linux x86-64 candidates at `fba0d61`; 62/62 cases + 19/19 native tests; source tree `021212ef…`; M3-G blockers/limits named | PASS | [m4-release-contract.md](../m4-release-contract.md) §2, [2026-12-23-m3-readiness.md](2026-12-23-m3-readiness.md) |
| Release scope/version proposal/channels | bounded v0.1.0 proposal; GitHub source + native example archives only; RubyGems and other registries excluded; exact assets/published vs unpublished defined | contract §1/§3: v0.1.0 (`v0.1.0` tag), deterministic example tarballs + checksums/manifest/notices, repo/evidence public only after #70 audit; harness/private/M0 slice/unlisted assets excluded | PASS | [m4-release-contract.md](../m4-release-contract.md) |
| API stability/breaking-change/disclosure policy | v0.x breaking changes documented in release notes; supported vs experimental modules defined in #68; disclosure requirements explicit | contract §4: 0.y breaking changes with migration notes, supported surface frozen in #68, wire/runtime/OS/ABI/limits/attribution disclosure required | PASS | [m4-release-contract.md](../m4-release-contract.md) |
| Hard blockers and fail-closed rules | missing license decision/rights, unsafe history, unverified platform/asset/stale evidence, unresolved required M3 condition, missing approval or failed automation prevents release | contract §6 enumerates six blocker classes; contract §2/§6 record unresolved mruby/json/notice/build-path/license-file items and open #69/#70 as blockers; no silent waiver | PASS | [m4-release-contract.md](../m4-release-contract.md) |
| Living license guidance matches recorded policy | README, licensing doc, embedded inventory, contract and generated candidate NOTICE/inventory state MIT OR Apache-2.0/TTBC policy pending #69 (no "undecided" wording) | updated README, embedded inventory, contract caveats, M3 distribution contract M4 policy note (superseding living/generated notice wording), package NOTICE template and embedded_inventory license string; historical M3 results/artifacts preserved | PASS | [README.md](../../README.md), [embedded-component-inventory.md](../embedded-component-inventory.md), [m3-distribution-contract.md](../m3-distribution-contract.md), [package.sh](../../tools/package.sh), [embedded_inventory.rb](../../tools/embedded_inventory.rb) |
| Freeze rules, maintainer checkpoints and approval owner/timing | preparation separated from final maintainer-approved execution; exact candidate/asset freeze; checkpoints for license/copyright, public-history audit, CI runner switch, exact tag/manifest, visibility/publishing; approval owner/timing explicit; repository private while preparing | contract §7/§8: preparation #67–#72, candidate freeze/#73 preflight, post-approval asset freeze, explicit maintainer checkpoints table + exact approval required before irreversible ops; checklist has explicit STOP gate; repo visibility check PRIVATE | PASS | [m4-release-contract.md](../m4-release-contract.md), [m4-release-checklist.md](../m4-release-checklist.md), [repo-visibility.json](2026-12-24-m4-a-contract/repo-visibility.json) |
| Roadmap/AGENTS updated with M4 contract scope/status | issue graph, scope, blockers, approval gate recorded without claiming release authorization | updated M4 roadmap section + AGENTS scope management | PASS | [roadmap.md](../roadmap.md), [AGENTS.md](../../AGENTS.md) |
| `ruby tools/check.rb` (CRuby 4.0.10) | all green including doc links | all green | PASS | [check-cruby-4.0.10.txt](2026-12-24-m4-a-contract/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` (CRuby 3.4.13) | all green | all green | PASS | [check-cruby-3.4.13.txt](2026-12-24-m4-a-contract/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 19/19 product entries PASS (separate language oracle) | 19/19 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-24-m4-a-contract/check-cruby-4.0.10-frozen-string-literal.txt) |
| Native product tests for #67 | not required (contract/docs and license-status notice text only; no lib/test/examples behavior change) | not executed for this issue; M3-G native evidence at `fba0d61` remains historical, and changed packaging notice text requires #73 candidate rebuild/reverification | NOT RUN | [2026-12-23-m3-readiness.md](2026-12-23-m3-readiness.md) |
| No publication/visibility change | repository remains private; zero tags; zero GitHub releases/assets; no LICENSE files adopted | GitHub API snapshot: visibility PRIVATE, `tags: []`, `releases: []` (zero assets); no LICENSE files added; diff is contract/docs/evidence + generated notice/inventory license-status text only | PASS | [repo-visibility.json](2026-12-24-m4-a-contract/repo-visibility.json), [repo-publication-state.json](2026-12-24-m4-a-contract/repo-publication-state.json) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No native result
is claimed for #67; no release/publication result is claimed here.

## Compatibility and maintenance cost

- Contract/docs issue with license-status notice text: no `lib/`, `test/`,
  `examples/`, Makefile or CI code changed; only generated NOTICE/inventory
  license-status strings in `tools/package.sh` and
  `tools/embedded_inventory.rb` were aligned to the recorded policy; no new
  dependency. The contract becomes the governing release document for
  #68–#73 and the checklist becomes the preflight/approval record for #73.
- Maintainer policy inputs are recorded with their issue-comment sources;
  implementation/audit work remains in #68 (API freeze), #69
  (LICENSE/NOTICE/provenance, embedded mruby/json blockers), #70
  (history/public-surface audit), #71 (public docs), #72 (public CI and
  release automation) and #73 (final audit + explicit approval/execution).
- Accepted M3 limitations (synchronous execution/ping/cancellation/EOF;
  completed-ID sender obligation; two legacy clients; fixed three-tool
  reference server; platform/ABI boundaries) are carried as explicit
  disclosure/limit requirements, never silently upgraded.
- Any changed product source, packaging, license/NOTICE, docs/release
  input or toolchain pin invalidates M3/M4 candidate evidence; #73 must
  rebuild/reverify the frozen release candidate and approve exact asset
  digests before publication.

## Bounded conclusion

Proven: the initial OSS release contract is bounded, maps release scope,
version/tag proposal (v0.1.0 proposal recorded by maintainer; exact
version/tag/commit remain for #73 confirmation), intended GitHub
source/native example assets and channels,
support claims, API/breaking-change/disclosure policy, acceptance matrix
and prerequisites to #68–#73; hard blockers fail closed on missing/
inconsistent license/rights, unsafe history, unverified/stale
platform/assets, unresolved M3 conditions or missing approval; freeze
rules separate preparation from final maintainer-approved execution; the
maintainer approval owner/timing is explicit and the repository remains
private while preparing. Not proven/authorized here: any M4
implementation/audit gate (#68–#72), final #73 preflight/approval,
license-file adoption, public visibility, tag/release/assets or external
publication. Missing approval or any open blocker leaves #73 blocked and
the repository private.
