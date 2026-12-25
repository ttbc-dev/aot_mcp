# ADR 0001 — Independent implementation, not an SDK port

Status: accepted (bootstrap). Revisit if M0 evidence contradicts it.

## Context

Two candidate routes to a Ruby MCP library compatible with Spinel:

1. Port/adapt the official Ruby MCP SDK.
2. Write an independent implementation against the spec, using the SDK
   as a behavior reference and interop client.

The devflow spike attempted route 1 concretely: nine compile iterations
(2026-11-28) against the official `mcp` gem 1.10.0 on Spinel `112bae85`
(2026.09.12) produced eleven enumerated construct blockers (autoload,
`extend self`, `IO#set_encoding`, nested-proc `&block` capture,
`Proc#/Method#parameters`, absent native packages, `case…end.new`,
regexp_parser's reflection bootstrap, `unicode_normalize`,
`Class.new`/`define_singleton_method`, `Ractor` references) plus a
whole-program analysis non-termination — all on the previous Spinel pin.

Re-verified on 2026-12-25 after Fluxpinel merged into Spinel on
2026-12-07 (matz/spinel `553ca94e`), adding an interpreter that supports
`eval`, `define_method`, `method_missing`, `binding`, `autoload` and gem
directory lookup:

- The official `mcp` gem 1.10.0 and 1.13.1 run under the Fluxpinel
  interpreter with a single application-side `Psych::TreeBuilder` stub
  class (SDK unmodified): stdio `initialize`, `tools/list` and `tools/call`
  were verified on both versions, with `define_tool` echo and
  `server/discover` verified on 1.13.1. Skills (SEP-2640)
  remain unusable on Fluxpinel's reduced `psych`, which has no
  `Psych.parse`, `TreeBuilder` or `Nodes` (source inspection; the skills
  runtime path was not exercised).
- Spinel AOT still cannot compile the official SDK: compilation is
  rejected at `regexp_parser` 2.13.4
  `expression/methods/construct.rb:23`, and `xpin compile` falls back to
  an interpreter-embedded binary that fails at runtime with `NameError:
  uninitialized constant MCP::ResultType` (re-verification build spinel
  `bfdaf3511f`, macOS arm64; the product pin remains `master-22e95820`,
  recorded in
  [results/2026-12-25-fluxpinel-reverification.md](../results/2026-12-25-fluxpinel-reverification.md)).
- ruby-mcp's remaining differentiation is a full Spinel AOT native
  binary with no interpreter, zero runtime dependencies, a small single
  binary (~3 MB), an auditable static design, and a server surface
  scoped to MCP 2025-11-25 stdio tools. (Fluxpinel's `xpin compile
  --select` also built the ruby-mcp example into an interpreter-free
  binary of 3,033,592 bytes that ran under `env -i`; evaluating that
  build path is a separate follow-up and does not change the Spinel pin
  here.)

## Decision

Route 2. ruby-mcp is an original codebase:

- `lib/` contains no SDK-derived code.
- The SDK is the behavior reference (spec compliance, wire transcripts)
  and the real-client interop target — never a compile target.
- Per-file reuse of SDK tests/fixtures is a licensed exception, not a
  strategy: it requires the `THIRD_PARTY.md` record and license check.

## Consequences

- We own protocol correctness; the spec + schema are the contract.
- The SDK's dependency graph (json_schemer → regexp_parser/simpleidn/
  bigdecimal) stays out of the compile surface entirely.
- Bounded pieces (a bounded JSON-Schema subset, the wire-test corpus)
  still get built — that is M0/M1 scope.
- The rationale is not that the official SDK cannot run anywhere on
  Spinel: it runs under the Fluxpinel interpreter (with a
  `Psych::TreeBuilder` stub) as of 2026-12-25. Spinel AOT still rejects
  it (`regexp_parser`), so the no-interpreter, zero-dependency, small
  single-binary and static-audit posture is what ruby-mcp retains.
- Risk: protocol maintenance burden is ours. Mitigation: pin a single
  protocol revision, keep the surface explicitly scoped (server/stdio/
  tools only).
