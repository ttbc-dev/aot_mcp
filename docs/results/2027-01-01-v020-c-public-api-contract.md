# Decision result: v0.2.0-C public API, protocol and compatibility contract

Status: **PASS** for the docs-only contract and CRuby checks (CRuby
3.4.13, 4.0.10 and 4.1.0 `tools/check.rb`, plus the separate 4.1.0 and
retained 4.0.10 frozen-string-literal product oracles). Native product
tests **NOT RUN** because no product source, test, example or tooling
changed for this docs-only contract (the pinned Spinel toolchain is not
invoked and no native result is claimed).

Issue: #114 — v0.2.0-C: v0.2.0 public API, protocol, and compatibility
contract revision. Deliverable:
[ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md)
with additive scoped contract text in
[api-reference.md](../api-reference.md), localized pointers in
[post-v010-architecture-impact.md](../post-v010-architecture-impact.md),
[post-v010-roadmap.md](../post-v010-roadmap.md) and
[roadmap.md](../roadmap.md), and the exact living-doc digest update in
`tools/notice_inventory.rb` (no license conclusion change).

## Reproduction

- Date: 2027-01-01 (UTC). Host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  revision `2025-11-25` (`f440e1ea`), CRuby supported series
  `3.4.13` / `4.0.10` / `4.1.0` (exact commands/versions in logs),
  frozen-string-literal oracle `4.1.0` (4.0.10 comparison retained),
  pinned Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`master-22e95820`), pinned ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Working tree: `issue-114-agent` at the branch base `origin/main`
  `4897f5a50506d494dfe568d298ed44d5c7f4d9f1` (docs-only changes on
  top; no `lib/`, `examples/`, `test/`, `probes/`, pin, release-note or
  workflow file changed; `tools/notice_inventory.rb` changed only its
  pinned `docs/roadmap.md` SHA256).
- Inputs: issue #114 specification references, required outputs and
  acceptance criteria; [api-reference.md](../api-reference.md),
  [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md),
  [ADR 0009](../decisions/0009-execution-model-and-concurrency.md),
  [ADR 0010](../decisions/0010-transport-and-client-server-boundary.md),
  [ADR 0011](../decisions/0011-schema-subset-expansion-feasibility.md),
  [protocol-core.md](../protocol-core.md),
  [protocol-boundary.md](../protocol-boundary.md),
  [server-contract.md](../server-contract.md),
  [server-composition.md](../server-composition.md),
  [session-request-accounting.md](../session-request-accounting.md),
  [post-v010-architecture-impact.md](../post-v010-architecture-impact.md),
  [post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md),
  [post-v010-roadmap.md](../post-v010-roadmap.md) and the current
  `lib/` public surface.
- Exact commands (run sequentially from the issue worktree; explicit
  mise-install interpreter paths; logs normalize the local home prefix
  to `$HOME`):

```sh
RUBY410=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby

RUBY="$RUBY34" "$RUBY34" tools/check.rb
RUBY="$RUBY40" "$RUBY40" tools/check.rb
RUBY="$RUBY410" "$RUBY410" tools/check.rb

RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY410" "$RUBY410" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb
```

Native commands (`make native-test REQUIRE=1`, `make native-smoke`) were
not run; see the observation table for the honest NOT RUN reason.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| ADR 0012 contract record | Complete public-surface table (new/changed/unchanged/internal), exact handler-context signatures/semantics, pagination cursor/page-size, five content block shapes/bounds, progress, cancellation/deadline/execution model with sync default and opt-in bounded mode, logging capability/level/state/emission, capability advertisement, error mappings, ordering/bounds invariants, unsupported/limits, release-note migration notes, spec references and per-feature required tests/evidence | ADR 0012 created with all required sections and carried #111/#112/#113 constraints | PASS | [0012-v020-public-api-protocol-contract.md](../decisions/0012-v020-public-api-protocol-contract.md) |
| API reference additive contract | Keep frozen v0.x surface valid; add clearly scoped v0.2.0 contract text and hand final reconciliation to #120 | Additive `## v0.2.0 contract addition (planned; issue #114)` section and ADR link added to [api-reference.md](../api-reference.md); existing frozen entries/tables unchanged | PASS | [api-reference.md](../api-reference.md) |
| Planning/architecture/roadmap references | Minimal links recording #112/#113/#114 outcomes and #114 contract without authorizing code | Pointers added/updated in [post-v010-architecture-impact.md](../post-v010-architecture-impact.md), [post-v010-roadmap.md](../post-v010-roadmap.md) and [roadmap.md](../roadmap.md) | PASS | [post-v010-architecture-impact.md](../post-v010-architecture-impact.md), [post-v010-roadmap.md](../post-v010-roadmap.md), [roadmap.md](../roadmap.md) |
| Living-doc notice digest | If `docs/roadmap.md` changes, `tools/notice_inventory.rb` pins the exact SHA256; no license conclusion change | SHA256 `826891aadec0d8977ffb1d6026a2c60e18de31cfe7ae07fb507a1a03a04d27b7` pinned for `docs/roadmap.md`; notice self-test and check pass | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-c-public-api-contract/cruby-4.1.0-check.log) |
| CRuby 3.4.13 `tools/check.rb` | Syntax, smoke, probes, product tests, pins, gemspec, tool self-tests, public API consumption and doc links all pass | `check: all green` | PASS | [cruby-3.4.13-check.log](2027-01-01-v020-c-public-api-contract/cruby-3.4.13-check.log) |
| CRuby 4.0.10 `tools/check.rb` | Same full check | `check: all green` | PASS | [cruby-4.0.10-check.log](2027-01-01-v020-c-public-api-contract/cruby-4.0.10-check.log) |
| CRuby 4.1.0 `tools/check.rb` (primary development runtime) | Same full check | `check: all green` | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-c-public-api-contract/cruby-4.1.0-check.log) |
| CRuby 4.1.0 frozen-string-literal oracle (separate language oracle) | Product contract tests pass under `RUBYOPT=--enable-frozen-string-literal` | All product entries PASS | PASS | [cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-c-public-api-contract/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 frozen-string-literal oracle comparison (retained evidence) | Product contract tests pass under previous oracle comparison | All product entries PASS | PASS | [cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-c-public-api-contract/cruby-4.0.10-frozen-string-literal.log) |
| Native product tests macOS 15 arm64 (pinned Spinel) | Compile/run only if product source/tooling changed; otherwise NOT RUN honestly | NOT RUN — docs-only issue: no `lib/`, `test/`, `examples/` or product tooling changed; issue #114 allows honest NOT RUN when no product source/tooling changed; CRuby pass is not a native pass | NOT RUN | [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md) |
| Native product tests Ubuntu 24.04 x86-64 (pinned Spinel) | Same honest recording; no x86-64 host run claimed | NOT RUN — docs-only issue, no product source/tooling change; no native claim made | NOT RUN | [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md) |
| Scope guard | Diff limited to contract/result/planning docs and required roadmap notice digest | `lib/`, `examples/`, `test/`, `probes/`, `docs/pins/`, release notes, workflows/packaging untouched; no product behavior or v0.x entry removed | PASS | [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md) |
| Prerequisite/limit carry-forward | #111 required-target probe gate before #118, sync default preserved, #112 boundary respected, #113 pattern/patternProperties NO-GO/format policy recorded, no silent CRuby-only/schema expansion | Explicit prerequisite table, limits and per-feature required tests/evidence in ADR 0012; result record repeats them | PASS | [0012-v020-public-api-protocol-contract.md](../decisions/0012-v020-public-api-protocol-contract.md) |
| Docs links and cited references | Every relative Markdown link and cited file resolves under `tools/check.rb` | Doc-link checks pass on all three CRuby runs; cited project docs/pins/logs are tracked | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-c-public-api-contract/cruby-4.1.0-check.log) |
| Review and approval record | Independent local review disposition and any blocked external review recorded honestly; maintainer approval not claimed before PR review/merge | Independent pi manifest-contract review returned no findings (0 CRITICAL/CONSIDER/MINOR); three context requests verified against pins/current lifecycle/API and documented in ADR 0012; no blocked external review/outage. External shadow review posted 3 low docs findings (cancelled? on EOF/write failure, deadline vs pre-handler errors, untracked findings ledger citation); all 3 fixed in ADR 0012/result record and recorded in the tracked review disposition log; maintainer approval remains the #114 PR review/merge gate | PASS (maintainer approval pending PR) | [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md), [review-disposition.log](2027-01-01-v020-c-public-api-contract/review-disposition.log) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No native
result is claimed for this issue.

## Compatibility and maintenance cost

- No runtime/product behavior changes, no new dependency, no product
  API implementation and no protocol-pin or release change in #114.
- The ADR records v0.2.0 contract decisions that downstream issues
  #115–#119 must implement and #120 must reconcile with the final
  `api-reference.md`, README/support-limits and release-note migration
  entries. The frozen v0.x surface remains valid; the two explicitly
  reviewed behavior changes (invalid-cursor rejection and opt-in
  `:bounded` timing/suppression) have migration notes and alternatives.
- Cost of adopting the contract: implementation issues must add the
  handler context and bounded-mode internals/threads/queues on both
  required native targets, run the #111 required-target probe battery
  before #118, preserve static/Spinel-compatible structure, and keep
  text/logging/default sync paths backward compatible. Schema expansion
  stays separately gated by ADR 0011.

## Bounded conclusion

Proven: ADR 0012 records the complete reviewed v0.2.0 public API,
protocol and compatibility contract with additive/opt-in surface,
handler context, pagination, content blocks, progress, cancellation/
deadline/execution model, logging, capabilities, errors, bounds,
limits, migration notes, spec references and per-feature required
tests/evidence; frozen v0.x entries remain valid; the contract carries
#111/#112/#113 conditions and the required-target native probe gate;
`docs/api-reference.md` has scoped additive contract text with final
reconciliation owned by #120; planning/architecture/roadmap pointers
are updated; all three supported CRuby series pass `tools/check.rb`
including doc links and notice digest checks; both separate
frozen-string-literal product oracles pass; native product tests are
honestly NOT RUN for this docs-only issue.

Not proven/authorized here: any product implementation (pagination,
content types, progress, cancellation/deadline, logging or schema
expansion), native Spinel execution of this contract, a maintainer
approval/tag/release/publication, or final v0.2.0 API freeze; those
remain with #115–#120 and separate maintainer decisions.
