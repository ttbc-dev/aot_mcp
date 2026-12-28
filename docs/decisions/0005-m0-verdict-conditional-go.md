# ADR 0005 — M0 verdict: CONDITIONAL GO

Status: accepted 2026-12-17. Committed record of the M0 feasibility
decision reached in
[issue #8](https://github.com/ttbc-dev/ruby-mcp/issues/8)
(M0-G, closed). This document carries the issue's verdict, conditions,
and evidence links into the repository; it re-runs no M0 evidence and
changes no historical result.

## Decision

**CONDITIONAL GO.** A Spinel-compilable Ruby MCP library is feasible
within the tested scope. Proceed with M1–M4, and unblock development of
the internal `ttbc-dev/dan` repository (private internal reference) in
parallel — dan must not wait for ruby-mcp M4 and keeps the MCP
dependency behind an adapter boundary.

This decision proves feasibility, not readiness: M0's vertical slice is
experiments code and evidence, not a public API. No public API is
frozen by this record.

## Evidence

Every claim below cites the committed results doc — the final record of
each M0 issue, not the PR summaries that led there.

| Area | Issue | Results doc | Headline result |
| --- | --- | --- | --- |
| Reference inventory and reuse audit | #1 | [results/2026-12-13-reference-inventory.md](../results/2026-12-13-reference-inventory.md) | SDK inventory re-measured at `87cb94cc` (100 lib files / 22,549 lines); 48-file stdio-server load closure traced; all 12 recorded Spinel blockers statused against the candidate (1 fixed-in-candidate, 7 likely-fixed, 3 partially-fixed, 1 unverified→#2) — commit-ancestry into `355f03cb` plus ambient-`b3719ce6` probes (ambient informational, not the pin); #3's compat suite later reproduced the recorded divergences on the pin (28 PASS / 4 FAIL); spike-asset reuse audit completed with per-item sanitization duties |
| Toolchain | #2 | [results/2026-12-13-toolchain-candidate.md](../results/2026-12-13-toolchain-candidate.md) | Pinned Spinel `355f03cb` (tag 2026.11.29) builds reproducibly on macOS arm64 (~8.2 min, `-j1`) and passes every scaffold gate; R01 `Set#select` defect verified **present** on the pin (avoidable, workaround recorded); yield+`ensure` misdelivery and I02 do not reproduce |
| JSON/messages | #3 | [results/2026-12-14-json-messages.md](../results/2026-12-14-json-messages.md) | **134/134 matrix cells** (75 `json_parity_probe` + 59 `messages_probe`) byte-identical on CRuby 3.3.6 and the pin; D01 `Hash#inspect` divergence isolated and classified |
| stdio transport | #4 | [results/2026-12-14-stdio-transport.md](../results/2026-12-14-stdio-transport.md) | **16/16 cases** on both runtimes: bounded LF framing, interactive flush, partial/split input, oversize/invalid-UTF-8 policy, clean EOF, clean stdout |
| Registration/dispatch | #5 | [results/2026-12-14-static-dispatch.md](../results/2026-12-14-static-dispatch.md) | **28/28 registration cells** on both runtimes: static registration, seal, duplicate rejection, dispatch to `call(arguments)`, handler raise → in-band `isError`, unknown name → `-32602`, consumer tool via one new class |
| Vertical slice | #6 | [results/2026-12-15-vertical-slice.md](../results/2026-12-15-vertical-slice.md) | **24/24 integrated cases** on both runtimes over stdio (`initialize`, `tools/list`, `tools/call`, full error surface) plus the official ruby-sdk client smoke (8/8 checks) on both runtimes |
| Cross-platform | #7 | [results/2026-12-15-cross-platform.md](../results/2026-12-15-cross-platform.md) | Packaged native binaries on **macOS arm64 and Linux x86-64**: `env -i` clean-runtime sessions, allowlisted shared-library dependency gates, 24/24 protocol cases and 8/8 SDK checks per platform; MCP Inspector verified on macOS; build-once-verify-many SHA256-bound harness |
| Decision | #8 | this document | CONDITIONAL GO with the named conditions below |

Prior-spike evidence (devflow-spike, cMCP route, SDK-compile
iterations) fed this verdict through
[reference-implementation.md](../reference-implementation.md) and the
M0-A audit; it is input, not a substitute for this project's own runs.

## Validated assumptions

From [feasibility-plan.md](../feasibility-plan.md):

- **H1 (toolchain)**: holds with a named constraint — the pin builds
  reproducibly and compiles the required static Ruby subset; R01 is
  present and avoidable by lexical ordering / `Set` avoidance.
- **H2 (JSON/messages)**: holds — JSON parse/generate and the
  message-classification semantics MCP needs are byte-identical on both
  runtimes across the full matrix.
- **H3 (stdio)**: holds — bounded UTF-8 LF framing, flush discipline,
  partial input, EOF, and clean stdout on the same source under both
  runtimes.
- **H4 (registration/dispatch)**: holds — static classes and a fixed
  `call` signature dispatch correctly; a consumer adds a tool with one
  new class file and zero library edits.
- **H5 (vertical slice)**: holds — one statically-written Ruby source
  serves the 2025-11-25 lifecycle on both runtimes and under the real
  ruby-sdk client (legacy mode).
- **H6 (distribution)**: holds on both target platforms — clean-runtime
  packaged binaries serving real clients, linking only system
  libraries.

## Unverified scope

Explicitly **not** established by M0; none of these is a hidden
precondition for M1:

- Schema validation semantics (M1-E/F), method payload/result contracts
  beyond the slice (M1-G), an executable product-contract gate on
  library code (M1-B), integration of the M1 components (M1-H).
- `analyze_program` termination on the full SDK graph (blocker 12) —
  moot under the independent-implementation strategy; relevant only if
  the SDK-compile route is revisited.
- S09–S11 (String API gaps, large-unit compile cost), Monitor API
  surface, reduced `psych` API, `const_missing` undispatched — all
  recorded; none required by the tools-only stdio server scope.
- Requests interleaved with a real client's notification stream
  (concurrency), `ping`, pagination, prompts/resources/sampling, the
  2026-07-28 protocol generation, public packaging/signing, performance
  budgets (M0 numbers are observations), production API stability.
- MCP Inspector on Linux (the pinned ruby-sdk client is the
  cross-platform real-client oracle).

## Required workarounds and their maintenance cost

| Constraint | Cost | Tracking |
| --- | --- | --- |
| R01 `Set#select` mis-dispatch (PRESENT on pin `355f03cb`) | Avoid the trigger window: keep constants/`Struct.new` lexically before `initialize`, or keep `Set` out of it; regression repros committed in `experiments/toolchain/` | Recorded defect [#12](https://github.com/ttbc-dev/ruby-mcp/issues/12); pin-bump follow-up [#14](https://github.com/ttbc-dev/ruby-mcp/issues/14) (matz/spinel#15024) |
| D01 `Hash#inspect` `"k" => v` rendering | Display-layer only; wire bytes through `JSON.generate`, never `Hash#inspect` | Resolved as expected Ruby-version behavior by [#15](https://github.com/ttbc-dev/ruby-mcp/issues/15) / [ADR 0004](0004-runtime-compatibility-and-oracles.md) |
| Literal-class `rescue` operands; no `autoload`, `Proc#/Method#parameters`, `define_singleton_method`, `const_get`-loading, `extend self` externals; no non-literal splats | Source-level discipline in `AGENTS.md`; zero observed workaround code in M0 — natural style compiled clean | `AGENTS.md` Spinel constraints; [reference-implementation.md](../reference-implementation.md) |
| Runtime-chosen exception messages may differ between runtimes | Wire-visible error text must be program-supplied literals | [results/2026-12-14-static-dispatch.md](../results/2026-12-14-static-dispatch.md) |

The same-frame `begin/rescue` restructure (no stored-block + `ensure`
reliance) stays a preferred shape in `AGENTS.md` but is **not** a
required workaround: the I02 stored-block + `ensure` compile defect and
the yielded-block + `ensure` misdelivery were verified not to reproduce
on pin `355f03cb`
([toolchain result](../results/2026-12-13-toolchain-candidate.md)).

## Implementation strategy and provenance

**Independent implementation** per [ADR 0001](0001-independent-implementation.md)
and the M0-A reuse audit: all `lib/` code is original, written against
the pinned spec; the official SDK stays the behavior reference and
interop client, not a compile target or API template.

- Third-party code, tests, and fixtures enter only through the
  per-file provenance record in [THIRD_PARTY.md](../../THIRD_PARTY.md)
  and the license checks in [licensing.md](../licensing.md) — the SDK
  is in an MIT→Apache-2.0 transition, so file-level provenance is
  mandatory. Nothing from `modelcontextprotocol/*` or the spikes is
  copied without that record.
- `ttbc-dev/dan`, `spike-spinel-devflow`, `spike-eval-free-mcp`,
  matz/spinel, and `modelcontextprotocol/*` remain read-only
  references; spike-derived assets already in the repo are recorded in
  THIRD_PARTY.md with sanitization duties before publication.

## Reusable artifacts handed to M1+

- Probe/golden corpus (`probes/`, `experiments/spinel-compat/`,
  `experiments/toolchain/`, `experiments/stdio-transport/`,
  `experiments/vertical-slice/`) — regression evidence and case seeds
  to re-derive product tests from; **not** a substitute for tests of
  the M1 library.
- Verification tooling: `tools/check.rb`, `make native-probes` /
  `native-smoke`, the dist-verify harness (`dist_verify.sh`,
  `verify_session.rb` semantic oracle, `inspect_package.sh` dependency
  gate, `clean_runtime_smoke.sh`, `measure.py`), pin resolvers
  (`spinel_pin.sh`, `sdk_pin.sh`).
- The slice's classifier, error emitters, registry, and serve loop as a
  validated skeleton — experiments code; M1/M2 re-derive, not import.
- Protocol decisions already made on evidence (id echo rules,
  notification silence, `-3260x` surface) — superseded where
  [protocol-core.md](../protocol-core.md) states the pinned contract;
  differences are recorded there, not treated as regressions.

## Conditions and follow-ups

The six #8 conditions, carried forward:

1. Retain the verified compiler pin until a candidate passes the
   compatibility and native regression gates; preserve R01 avoidance
   and D01 JSON-serialization discipline; re-evaluate on pin changes.
   → Follow-up: [#14](https://github.com/ttbc-dev/ruby-mcp/issues/14)
   (pin bump when upstream ships the R01 fix) — a tracked follow-up,
   not a blocker.
2. Document the supported MCP revision (2025-11-25); track newer
   protocol support separately. → ADR 0002 + [protocol-core.md](../protocol-core.md).
3. M1: schema validation, message/result validation, and protocol error
   semantics with authored contract tests and CRuby/native parity.
   → The M1 issue graph (#23–#30).
4. M2: public library API and real consumer-defined handlers in a
   separate consumer entry point.
5. M3: artifact-bound cross-platform verification and independent
   review; missing reviews or untested compatibility are not PASS.
6. M4: license/attribution, private-reference sanitization,
   documentation, release packaging, and the Blacksmith →
   GitHub-hosted runner switch.

Other open follow-ups, classified — none is an implicit blocker:

- [#14](https://github.com/ttbc-dev/ruby-mcp/issues/14) — R01 pin bump
  (see condition 1).
- [#21](https://github.com/ttbc-dev/ruby-mcp/issues/21) — CI spend
  policy: the dedup/gating legs landed via PR #22; the issue stays open
  for remaining spend discipline. Orthogonal to protocol work.
- [#12](https://github.com/ttbc-dev/ruby-mcp/issues/12) (closed),
  [#15](https://github.com/ttbc-dev/ruby-mcp/issues/15) (closed) —
  recorded compiler findings, resolved by classification/workaround.

## Consequences

- The roadmap's active milestone is M1 — Protocol Core; the M0 issue
  graph is complete and no new feasibility spike precedes M1.
- dan development is unblocked in parallel on the stated terms.
- The runtime policy moves to the shared TTBC baseline for M1: initial
  compatibility targets CRuby 3.4.x/4.0.x with the latest stable CRuby
  as the exactly-pinned development runtime — see
  [product-direction.md](../product-direction.md) and ADR 0004. The
  3.3.6 development/check policy is superseded for M1; M0's historical
  results and pins remain untouched.
