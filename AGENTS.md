# Working agreement

aot_mcp is an independent TTBC project with future OSS publication in
mind. All code, documentation, issues, and pull requests are in English.

## Development principles

- Ruby-first, explicit over implicit, static structure over runtime
  metaprogramming, minimal dependencies, protocol correctness, testable
  behavior, native-compilation compatibility, CRuby compatibility.
- No `eval`, `method_missing`-based dispatch, runtime code generation,
  dynamic requires, or reflection-driven handler lookup in `lib/`.
- Spinel compatibility is a design constraint, not the whole design.
  Keep Spinel-specific workarounds local, annotated, and regression
  covered; never let them shape the public API.
- Keep protocol core, lifecycle, transport, tool registry, schema
  validation, and consumer/domain logic in separate modules. A new
  consumer tool must never require edits inside protocol or transport
  internals.

## Agent responsibilities

- Work through GitHub issues assigned to the active milestone; the M1
  issue graph (issues #23–#31) closed on 2026-12-21. M2 uses the
  issue graph (#40–#47, plus the M1 contract corrections #49 and #51)
  in [docs/roadmap.md](docs/roadmap.md), starting
  with the decision gate in [docs/server-contract.md](docs/server-contract.md).
  Feature implementation starts after approval of #40 and each issue's
  dependencies. Do not implement MCP behavior outside an issue's scope.
- The frozen M1 contract is [docs/protocol-core.md](docs/protocol-core.md);
  behavior it fixes is not open for re-decision inside implementation
  issues. Changes to the contract go through its own issue.
- Read the issue's Dependencies section before starting; a prerequisite
  may hand off a documented blocker — carry the condition forward, never
  silently downgrade it.
- Do not modify `ttbc-dev/dan`, `spike-spinel-devflow`,
  `spike-eval-free-mcp`, matz/spinel, or `modelcontextprotocol/*`. Those
  are read-only references.
- Never copy third-party code, tests, or fixtures without the provenance
  record required by [THIRD_PARTY.md](THIRD_PARTY.md) and
  [docs/licensing.md](docs/licensing.md).

## Verification requirements

- Follow [ADR 0004](docs/decisions/0004-runtime-compatibility-and-oracles.md):
  CRuby support checks and Spinel semantic comparisons have distinct
  oracles. Record exact versions and classify known Ruby-version display
  differences before treating them as compiler defects. MCP wire checks
  use JSON, never `Hash#inspect`.
- `ruby tools/check.rb` (or `make check`) must pass before every PR:
  syntax of all `.rb`, the smoke test, probe goldens, pins structure,
  and local doc links.
- Native targets (`make native-probes`, `make native-smoke`) are
  separate from `check`. A CRuby pass never implies a native pass; an
  absent toolchain reports NOT RUN — record it, never fake it.
- Test files use plain-Ruby assertions, not a test framework — framework
  compatibility must not become a product dependency, and `test/*.rb`
  files must stay compilable under Spinel. Tests needing CRuby-only
  facilities go in `test/cruby_only/`.
- Golden files (`probes/*.out`, future wire fixtures) are authored
  expectations. Never regenerate them from current output.

## Spinel compatibility constraints

Known upstream behaviors from the devflow-spike evidence (summarized in
[docs/reference-implementation.md](docs/reference-implementation.md)).
Items verified against the pinned toolchain (`22e95820`, post-2026.11.29
master snapshot carrying the R01 fix — see
[docs/results/2026-12-18-toolchain-bump.md](docs/results/2026-12-18-toolchain-bump.md);
earlier verification ran against tag 2026.11.29 per
[docs/results/2026-12-13-toolchain-candidate.md](docs/results/2026-12-13-toolchain-candidate.md))
are marked accordingly.

- Prefer literal-class `rescue` operands; `rescue <variable>` and
  `is_a?`/`===` on variable class operands are unreliable.
- **D01 (recorded by M0-B, issue #3):** `Hash#inspect` renders hash
  rockets as `"k" => v` under the pin where CRuby renders `"k"=>v`.
  Display-layer only — `JSON.generate` wire output is identical. Never
  emit `Hash#inspect` where byte-identical output is required;
  serialize through `JSON.generate`. Repro:
  `experiments/spinel-compat/compat_hash_inspect.rb`.
- Yielded-block + `ensure` unwinding misdelivery: recorded on
  `112bae85`; verified **not reproduced** on the pin (both minimal and
  recorded harness shapes). The same-frame `begin/rescue` restructure
  remains the safer shape but is no longer a hard constraint.
- Do not rely on `autoload`, `Proc#/Method#parameters`,
  `define_singleton_method`, `const_get`-driven loading, or `extend self`
  + external calls.
- Avoid splatting non-literal arrays into calls.
- Reflection inventories overstate missing APIs; verify by invocation.

## Scope management

- M0 proved feasibility (CONDITIONAL GO — see
  [docs/decisions/0005-m0-verdict-conditional-go.md](docs/decisions/0005-m0-verdict-conditional-go.md)).
  M1 delivers the protocol core against
  [docs/protocol-core.md](docs/protocol-core.md); the public API is
  still not frozen (M4 owns the v0.x API freeze).
- M3 work follows the frozen
  [docs/m3-distribution-contract.md](docs/m3-distribution-contract.md)
  (#60): candidate distribution artifacts are SHA256-bound, verified
  build-once-verify-many on CRuby 3.4.13/4.0.10 (plus the separate
  4.0.10 frozen-string-literal oracle) and pinned Spinel `22e95820`
  native binaries on macOS arm64 and Linux x86-64, with the pinned
  ruby-sdk and MCP Inspector 2.13.0 as harness-only real clients. M2's
  carried conditions (synchronous ping limit, consumer security
  responsibilities) stay named limits and are never silently upgraded;
  issue #79 removed the lifetime completed-ID history cap and rejection
  (bounded outstanding-request accounting only, completed-ID reuse
  documented as a sender violation with no server lifetime detection),
  and final #63/#64/#65 evidence must come from candidate artifacts
  rebuilt after #79 under #62's immutable binding. M3 produces
  candidates only — no tag, release, license adoption or API freeze
  before M4.
- Do not expand scope: no HTTP transports, OAuth, MCP client,
  Resources/Prompts/sampling support, or multi-protocol-generation
  support unless an issue explicitly says so.
- M3 status (2026-12-23): #60–#65 implemented/merged and #66 M3-G
  readiness gate PASS on the required CI macOS 15 arm64 + Linux x86-64
  candidates at source `fba0d61` (same packaged source tree
  `021212ef…`; 62 joined distribution cases + 19/19 native product tests
  per target). Evidence, support matrix, limits and M4 hand-off are in
  [docs/results/2026-12-23-m3-readiness.md](docs/results/2026-12-23-m3-readiness.md).
  The synchronous ping/cancellation/EOF limitation is maintainer-accepted
  for v0.1.0; completed-ID reuse is a sender obligation with no lifetime
  detection/replay protection (#79). Embedded license/notice blockers
  were resolved by #69 (see [docs/licensing.md](docs/licensing.md),
  [docs/provenance-audit.md](docs/provenance-audit.md) and ADR 0007);
  build-host path metadata in compiled binary strings is accepted as
  non-sensitive static metadata under #98 and rechecked for the final
  candidate under #73; it is not a license blocker. #98 also granted
  MIT OR Apache-2.0 for the 13 TTBC-owned historical spike files and
  recorded the B1–B8 public-visibility decisions/remediation. #67–#73
  own API freeze, licensing, history/artifact audit, docs, public
  CI/release mechanics and final publication. No tag, release, license
  adoption, API freeze or repository visibility change is authorized in
  M3.
- Issue #68 (2026-12-24) froze the v0.x public Ruby consumer API in
  [docs/api-reference.md](docs/api-reference.md) and
  [docs/decisions/0006-v0x-public-consumer-api-freeze.md](docs/decisions/0006-v0x-public-consumer-api-freeze.md)
  (public vs internal surface, explicit errors, ownership/mutation,
  0.x compatibility policy; product source `lib/**`/`examples/**`
  unchanged). New consumer-facing work must use only the documented
  surface; changes to it require a reviewed decision and release-note
  migration entry. #69 license/notice implementation/evidence is recorded;
  #70 closed with the M4-D audit record and #98 completed the
  maintainer-approved remediation (13-file dual-license grant, B1–B8
  dispositions, retained CI log/artifact scan, webhook disposition, local
  restricted evidence storage outside the repository); #71 public docs/
  examples/onboarding and #72 public CI/release automation evidence are
  recorded; #73 remains open for candidate freeze and release approval.
- M4 preparation follows the reviewed
  [docs/m4-release-contract.md](docs/m4-release-contract.md) and
  [docs/m4-release-checklist.md](docs/m4-release-checklist.md) (issue
  #67): initial release scope/tag proposal v0.1.0, public GitHub source
  plus verified native example binaries for macOS arm64 and Linux
  x86-64, RubyGems out of scope, 0.x breaking changes documented, and
  MIT OR Apache-2.0 copyright/NOTICE policy decisions implemented via
  #68–#72 (including the #98 TTBC-owned spike-file dual-license grant)
  and gated by #73. The repository remains private while
  preparing; any license/rights gap, unsafe history/public surface,
  unverified platform/asset, unresolved required M3 condition or missing
  explicit maintainer approval blocks release. Agents may prepare,
  verify and recommend GO/BLOCKED only; tags, releases, visibility
  changes and external publication require explicit maintainer
  authorization for the exact frozen source/tag/assets recorded in #73;
  any history rewrite/removal/redaction requires separate explicit
  maintainer authorization for that exact operation before it runs
  (the restricted #70 remediation path) and must complete before #73
  candidate freeze; no rewrite occurs under a frozen or approved
  candidate, and new exposure after freeze blocks release and requires
  fresh explicit #70 approval for that exact operation followed by
  rebuild/re-freeze/reapproval. Sensitive #70 details stay in a
  maintainer-approved private store outside surfaces becoming public and
  are redacted/removed from public-scope surfaces with re-audit before
  visibility change.
- `experiments/` holds validation code; `lib/` holds the library. Keep
  them separated.

## Evidence requirements

- Pin exact revisions before recording results; `docs/pins/` is the
  source of truth.
- Every result lives under `docs/results/` using
  [docs/results/TEMPLATE.md](docs/results/TEMPLATE.md): reproduction
  inputs, exact commands, and an observation table with statuses
  PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN — independently per
  platform.
- A FAIL result is a valid deliverable when it carries the evidence.
- Every artifact a results doc cites must resolve to a tracked file.

- Current runtime support (2026-12-30, issue #103): primary CRuby
  development runtime and frozen-string-literal oracle are 4.1.0;
  supported series are 3.4.x / 4.0.x / 4.1.x (tested 3.4.13 / 4.0.10 /
  4.1.0). The pinned Spinel compiler (`22e95820`) and its CRuby 4.0.10
  build host remain unchanged; v0.1.0 tag/release assets and release notes
  remain immutable. Evidence:
  [docs/results/2026-12-30-ruby-41-support.md](docs/results/2026-12-30-ruby-41-support.md).
- Project identity rename (2026-12-30, issue #124): repository destination,
  RubyGem/gemspec, require entry point and public namespace are `aot_mcp`,
  `aot_mcp.gemspec`, `require "aot_mcp"` (`lib/aot_mcp.rb`) and `AotMCP`
  (renamed from `ruby-mcp`/`ruby_mcp`/`RubyMCP` before the first RubyGems
  release). MCP wire identifiers/protocol `2025-11-25` are unchanged;
  historical v0.1.0 notes/assets/evidence keep their original identifiers.
  No alias/shim is shipped and no name claim/publication occurs without
  #104 approval; see [docs/decisions/0008-rename-to-aot-mcp.md](docs/decisions/0008-rename-to-aot-mcp.md).
