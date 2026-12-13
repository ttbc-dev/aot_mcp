# ADR 0001 — Independent implementation, not an SDK port

Status: accepted (bootstrap). Revisit if M0 evidence contradicts it.

## Context

Two candidate routes to a Ruby MCP library compatible with Spinel:

1. Port/adapt the official Ruby MCP SDK.
2. Write an independent implementation against the spec, using the SDK
   as a behavior reference and interop client.

The devflow spike attempted route 1 concretely: nine compile iterations
produced eleven enumerated construct blockers (autoload, `extend self`,
`IO#set_encoding`, nested-proc `&block` capture, `Proc#/Method#parameters`,
absent native packages, `case…end.new`, regexp_parser's reflection
bootstrap, `unicode_normalize`, `Class.new`/`define_singleton_method`,
`Ractor` references) plus a whole-program analysis non-termination —
all on the previous Spinel pin.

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
- Risk: protocol maintenance burden is ours. Mitigation: pin a single
  protocol revision, keep the surface explicitly scoped (server/stdio/
  tools only).
