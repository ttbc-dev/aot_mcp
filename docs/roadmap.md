# Roadmap

M1 onward is provisional and will be revised based on the M0 verdict.
Only M0 has executable issues today.

## M0 — Feasibility Validation

Verify that a Spinel-compilable Ruby MCP library is achievable. Resolve
the main technical uncertainties and produce a
GO / CONDITIONAL GO / NO-GO decision.

Done when: the decision record ([feasibility-plan.md](feasibility-plan.md))
is written with evidence, including validated assumptions, unverified
items, required workarounds, maintenance cost, and the recommended
implementation strategy.

## M1 — Protocol Core

The foundation: JSON-RPC and the target MCP revision's message model —
representation, serialization, validation, error handling.

Done when: the core passes authored protocol cases on CRuby, compiles
and behaves identically under Spinel, and error semantics match the
pinned contract.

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
