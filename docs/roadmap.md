# Roadmap

M0 completed 2026-12-16 with verdict **CONDITIONAL GO** — recorded in
[issue #8](https://github.com/ttbc-dev/ruby-mcp/issues/8) and decided in
[decisions/0005-m0-verdict-conditional-go.md](decisions/0005-m0-verdict-conditional-go.md).
M1 was implemented against the frozen contract in
[protocol-core.md](protocol-core.md) and is complete as
of 2026-12-21 (issues #23–#31); the M2 hand-off contract is
[protocol-boundary.md](protocol-boundary.md). M2 is the active milestone
and starts with the contract gate below. Issue #30, required to close
with reconciled evidence or an explicit maintainer-approved hand-off
before M2 activation, closed on 2026-12-21.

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
the pinned native binary on macOS arm64 and Linux x86-64, and the two
scoped open conditions (the synchronous ping limit measured by #47 and
the completed-ID reuse/history-cap policy) receive explicit maintainer
acceptance before sign-off.

## M3 — Compatibility and Distribution

CRuby↔Spinel behavior parity, real-client interoperability, and
packaging/distribution on macOS arm64 and Linux x86-64 (clean-runtime
execution of the native binary).

Done when: packaged binaries serve a real client in a clean environment
on both platforms, with measured startup/size evidence.

## M4 — Initial OSS Release

API freeze for v0.x, complete documentation and examples, adopted
license + attribution, distribution mechanics, repository made public.

Done when: the repository is public with a tagged release and a
consumable package/entry point, **and** CI has been switched from
Blacksmith runners to standard GitHub-hosted runners per the runner
policy in [../CONTRIBUTING.md](../CONTRIBUTING.md).
