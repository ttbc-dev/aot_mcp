# Roadmap

M0 completed 2026-12-16 with verdict **CONDITIONAL GO** — recorded in
[issue #8](https://github.com/ttbc-dev/ruby-mcp/issues/8) and decided in
[decisions/0005-m0-verdict-conditional-go.md](decisions/0005-m0-verdict-conditional-go.md).
M1 is the active milestone: its issues are executable and unblocked
as of 2026-12-17, against the frozen contract in
[protocol-core.md](protocol-core.md). M1 implementation is complete as
of 2026-12-21 (issues #23–#30) and the M2 hand-off contract is
[protocol-boundary.md](protocol-boundary.md); M2 onward is provisional
and will be revised based on the M1 outcome.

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

stdio transport + MCP server lifecycle; tool registration, tools/list,
tools/call.

Done when: a real MCP client can initialize, list, and call tools over
stdio on both runtimes.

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
