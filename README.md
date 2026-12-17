# ruby-mcp

An MCP library for Ruby, designed with simplicity, explicit behavior, and
native compilation compatibility in mind.

**Status: M1 protocol core.** M0 feasibility validation completed
2026-12-16 with verdict CONDITIONAL GO
([ADR 0005](docs/decisions/0005-m0-verdict-conditional-go.md)). There is
no released MCP implementation yet — M1 builds the protocol core against
the frozen contract in [docs/protocol-core.md](docs/protocol-core.md).

## Motivation

TTBC builds native applications that can be used as CLIs and MCP servers.
We want both Ruby's authoring experience and ahead-of-time native
compilation and binary distribution via [Spinel](https://github.com/matz/spinel).

Prior feasibility work showed that compiling the official Ruby MCP SDK
under Spinel runs into dynamic method generation, reflection, dependency,
and compiler-analysis walls (eleven enumerated construct blockers plus a
whole-program analysis non-termination). A C-library + FFI route works
but keeps the long-term maintenance of a second, non-Ruby protocol
implementation.

ruby-mcp explores the third option: an independent, statically
understandable Ruby implementation that runs on CRuby and is designed to
compile under Spinel from the start.

## Design goals

- Ruby-first — idiomatic, readable, maintainable Ruby
- Explicit over implicit — declared structures over runtime convention
- Static structure over runtime metaprogramming — no eval, no
  `method_missing`-based dispatch, no runtime code generation
- Minimal dependencies — the library currently has zero runtime
  dependencies and intends to keep it that way
- Protocol correctness — against the MCP specification and its schema
- Testable behavior — plain-Ruby tests that both runtimes can execute
- Native compilation compatibility — a design constraint, not the whole
  design; Spinel-specific workarounds stay scoped and documented
- CRuby compatibility — the same source runs on stock CRuby

See [docs/product-direction.md](docs/product-direction.md) for scope and
non-goals.

## Reference implementations

ruby-mcp is developed with reference to the official
[MCP specification](https://github.com/modelcontextprotocol/modelcontextprotocol)
and the official [Ruby MCP SDK](https://github.com/modelcontextprotocol/ruby-sdk).
Exact inspected revisions are pinned in
[docs/pins/toolchain.json](docs/pins/toolchain.json); the inventory and
reuse policy are in
[docs/reference-implementation.md](docs/reference-implementation.md).

This is an independent implementation. It is not the official SDK, not a
fork of it, and not endorsed by the MCP project.

## Current status

| Area | State |
| --- | --- |
| MCP protocol / transports / tools | Not implemented — M1 issues (#23–#30) define the protocol-core work |
| Scaffold checks (`make check`) | Passing — M0 evidence recorded under CRuby 3.3.6; see [docs/results/](docs/results/). The M1 development pin migrates to CRuby 4.0.10 (issue #24) |
| Native (Spinel) compilation | Verified on the pinned toolchain (R01 PRESENT) — see [docs/results/2026-12-13-toolchain-candidate.md](docs/results/2026-12-13-toolchain-candidate.md) and [2026-12-15-cross-platform.md](docs/results/2026-12-15-cross-platform.md) |
| License | Undecided — proposal and open questions in [docs/licensing.md](docs/licensing.md) |

## Roadmap

| Milestone | Goal |
| --- | --- |
| M0 | Feasibility validation → GO / CONDITIONAL GO / NO-GO |
| M1 | Protocol core (JSON-RPC, message model, validation, errors) |
| M2 | Stdio tool server (lifecycle, tools/list, tools/call) |
| M3 | Compatibility and distribution (CRuby↔Spinel parity, real clients, macOS arm64 + Linux x86-64) |
| M4 | Initial OSS release |

Details in [docs/roadmap.md](docs/roadmap.md); the M0 validation plan is
[docs/feasibility-plan.md](docs/feasibility-plan.md).

## Development

```sh
ruby tools/check.rb      # or: make check — syntax, smoke, probes, pins, doc links
make native-probes       # runs under the pinned Spinel (tools/spinel_pin.sh); reports NOT RUN when the pinned install is absent
make native-smoke        # same — NOT RUN when the pinned install is absent
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and
[AGENTS.md](AGENTS.md) for the working agreement agents must follow.

## License

No license has been adopted yet — the repository is private and all
rights are reserved pending the decision recorded in
[docs/licensing.md](docs/licensing.md).
