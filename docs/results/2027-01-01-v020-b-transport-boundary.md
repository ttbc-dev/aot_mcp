# Decision result: v0.2.0-B transport abstraction and client/server boundary

Status: **PASS** for the docs-only decision record and CRuby checks
(CRuby 3.4.13, 4.0.10 and 4.1.0 `ruby tools/check.rb`, plus separate
4.1.0 and 4.0.10 frozen-string-literal product oracles). Native product
tests **NOT RUN** because no product source, test or tooling changed for
this docs-only decision (the pinned Spinel toolchain is not invoked and
no native result is claimed).

Issue: #112 — v0.2.0-B: Transport abstraction and client/server boundary
decision. Deliverable:
[ADR 0010](../decisions/0010-transport-and-client-server-boundary.md)
with localized architecture-reference pointers in
[post-v010-architecture-impact.md](../post-v010-architecture-impact.md)
sections B and C.

## Reproduction

- Date: 2027-01-01 (UTC). Host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  revision `2025-11-25` (`f440e1ea`), CRuby supported series
  `3.4.13` / `4.0.10` / `4.1.0`, frozen-string-literal oracle `4.1.0`
  (4.0.10 comparison retained), pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`),
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Working tree: `issue-112-agent` at the branch base
  `origin/main` `ca4cf72` (docs-only changes on top; no `lib/`,
  `examples/`, `test/`, `tools/`, pin or release file changed).
- Inputs: issue #112 specification references and acceptance criteria;
  [docs/api-reference.md](../api-reference.md),
  [docs/protocol-core.md](../protocol-core.md),
  [docs/protocol-boundary.md](../protocol-boundary.md),
  [docs/server-composition.md](../server-composition.md),
  [docs/product-direction.md](../product-direction.md),
  [docs/post-v010-architecture-impact.md](../post-v010-architecture-impact.md),
  [docs/post-v010-roadmap.md](../post-v010-roadmap.md),
  [docs/post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md),
  [ADR 0001](../decisions/0001-independent-implementation.md),
  [ADR 0002](../decisions/0002-protocol-revision-2025-11-25.md),
  [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md), and
  the current `lib/` tree (18 files).
- Exact commands (run from the issue worktree; `RUBY410`/`RUBY40`/`RUBY34`
  are the explicit mise-install paths below; logs normalize the local home
  prefix to `$HOME`):

```sh
RUBY410=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby

RUBY=$RUBY34 "$RUBY34" tools/check.rb
RUBY=$RUBY40 "$RUBY40" tools/check.rb
RUBY=$RUBY410 "$RUBY410" tools/check.rb

RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY410" "$RUBY410" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb

# full + partial module path/file:line audit for ADR 0010; the exact
# Ruby script and output are recorded in cited-path-line-audit.log and
# can be rerun from the log with:
ruby -e "$(sed -n '/^--- script ---$/,/^--- output ---$/p' \
  docs/results/2027-01-01-v020-b-transport-boundary/cited-path-line-audit.log \
  | sed '1d;$d')" \
  > /tmp/cited-path-line-audit.rerun.log
```

Native commands (`make native-test REQUIRE=1`, `make native-smoke`) were
not run; see the observation table for the NOT RUN reason.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| ADR 0010 decision record | Minimal transport contract, ownership matrix, client/server boundary, legacy vs modern revisions, rejected alternatives/non-goals, follow-ups | [ADR 0010](../decisions/0010-transport-and-client-server-boundary.md) created with accepted decision status and no implementation/public-API change | PASS | [0010-transport-and-client-server-boundary.md](../decisions/0010-transport-and-client-server-boundary.md) |
| Architecture references updated minimally | Point v0.2.0-B B/C recommendations to ADR 0010 without authorizing implementation | Two localized pointers added in [post-v010-architecture-impact.md](../post-v010-architecture-impact.md) sections B and C | PASS | [post-v010-architecture-impact.md](../post-v010-architecture-impact.md) |
| Cited module paths and file:line range audit | Every cited `.rb` path (full and partial references) exists and every cited line is within the file; reproducible script recorded in the log | 48 references audited (full-path `lib/...` references plus partial basenames mapped uniquely under `lib/`), 0 bad; exact Ruby script and output are in the log | PASS | [cited-path-line-audit.log](2027-01-01-v020-b-transport-boundary/cited-path-line-audit.log) |
| CRuby 3.4.13 `tools/check.rb` | Syntax, smoke, probes, product tests, pins, gemspec, tool self-tests, public API consumption and doc links all pass | `check: all green`; 21/21 CRuby product entries PASS including doc links | PASS | [cruby-3.4.13-check.log](2027-01-01-v020-b-transport-boundary/cruby-3.4.13-check.log) |
| CRuby 4.0.10 `tools/check.rb` | Same full check | `check: all green`; 21/21 CRuby product entries PASS including doc links | PASS | [cruby-4.0.10-check.log](2027-01-01-v020-b-transport-boundary/cruby-4.0.10-check.log) |
| CRuby 4.1.0 `tools/check.rb` (primary development runtime) | Same full check | `check: all green`; 21/21 CRuby product entries PASS including doc links | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-b-transport-boundary/cruby-4.1.0-check.log) |
| CRuby 4.1.0 frozen-string-literal oracle (separate language oracle) | Product contract tests pass under `RUBYOPT=--enable-frozen-string-literal` | 21/21 product entries PASS | PASS | [cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-b-transport-boundary/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 frozen-string-literal oracle comparison (retained contract evidence) | Product contract tests pass under the previous oracle comparison | 21/21 product entries PASS | PASS | [cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-b-transport-boundary/cruby-4.0.10-frozen-string-literal.log) |
| Native product tests macOS 15 arm64 (pinned Spinel) | Compile/run product tests only if product source/tooling changed; otherwise NOT RUN recorded honestly | NOT RUN — docs-only issue: no `lib/`, `test/`, `examples/` or tooling changed; issue #112 Required Tests allows honest NOT RUN when no product source/tooling changed; CRuby pass is not a native pass | NOT RUN | [ADR 0010](../decisions/0010-transport-and-client-server-boundary.md) |
| Native product tests Ubuntu 24.04 x86-64 (pinned Spinel) | Same honest recording; no local x86-64 host run claimed | NOT RUN — docs-only issue, no product source/tooling change; no native claim made | NOT RUN | [ADR 0010](../decisions/0010-transport-and-client-server-boundary.md) |
| Scope guard: no product/pin/release/frozen API changes | Diff limited to ADR/result/architecture references | `lib/`, `examples/`, `test/`, `tools/`, `docs/pins/`, release notes and other workers' files untouched; `Transport::Stdio`/`Server` behavior unchanged | PASS | [0010-transport-and-client-server-boundary.md](../decisions/0010-transport-and-client-server-boundary.md) |
| Legacy vs modern revision accounting | 2025-11-25 and 2026-07-28 boundaries separate, no modern support claimed | ADR revision-boundary table, lifecycle/MRTR sections, and non-goals explicitly separate revisions; HTTP/modern work remains gated | PASS | [0010-transport-and-client-server-boundary.md](../decisions/0010-transport-and-client-server-boundary.md) |
| Over-abstraction guards | Explicit no plugin framework/dynamic loading/generic async/public API break | Recorded in ADR non-goals/rejected alternatives; static `require_relative` layout matches `lib/aot_mcp.rb` | PASS | [0010-transport-and-client-server-boundary.md](../decisions/0010-transport-and-client-server-boundary.md) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No native
result is claimed for this issue.

## Compatibility and maintenance cost

- No runtime/product behavior changes, no new dependency, no public
  API addition or change, no protocol-pin or release change.
- This ADR is the v0.2.0-B input to `v0.2.0-C` (#114); implementation
  issues remain responsible for the internal seam, tests and native
  evidence they require. The architecture remains static and
  Spinel-compatible by construction; the deferred seams must be
  re-verified on the pinned Spinel when implementation issues land.
- `Transport::Stdio` frozen public methods/constants are preserved;
  future internal framing/channel extraction must stay behind that
  surface unless an API decision authorizes otherwise.

## Bounded conclusion

Proven: ADR 0010 records the minimal framing/channel/session transport
decision, the current shared/server/client ownership matrix with
verified file:line references, request-ID/pending ownership, capability
handling, legacy 2025-11-25 S2C vs 2026-07-28 MRTR boundaries, static
require layout, rejected alternatives and explicit non-goals; the only
shared-doc edits are localized pointers in
[post-v010-architecture-impact.md](../post-v010-architecture-impact.md);
no product source, frozen public API, pin or release artifact changed;
all three supported CRuby series pass `tools/check.rb` including doc
links, and the separate 4.1.0 (and retained 4.0.10 comparison)
frozen-string-literal product oracles pass. Independent manifest review
found no high/critical issues; its two low findings (frozen oracle command
reproduction text and cited-reference audit coverage/reproducibility) were
fixed in this record and the audit log.

Not proven/authorized here: any transport seam, client state machine,
HTTP adapter, modern protocol implementation or native Spinel run; those
remain gated by #114 and the v0.4.0/v0.5.0/v0.6.0 decisions and
verification requirements.
