# ruby-mcp

An MCP library for Ruby, designed with simplicity, explicit behavior, and
native compilation compatibility in mind.

**Status: M1 protocol core complete (2026-12-21); M2 stdio tool server
complete (M2-H gate evidence 2026-12-21); M3 compatibility and
distribution readiness PASS (2026-12-23); M4 initial OSS release
preparation active (#67 contract, #68 v0.x consumer API freeze and #69
license/notice implementation recorded; #70–#73 open, repository private).**
M0 feasibility validation completed 2026-12-16 with verdict CONDITIONAL GO
([ADR 0005](docs/decisions/0005-m0-verdict-conditional-go.md)). M1
delivered the in-memory protocol core — JSON codec, envelope
classification and error envelopes, method payload contracts, schema
declaration/instance validation, and the transport-independent boundary
that composes them — against the frozen contract in
[docs/protocol-core.md](docs/protocol-core.md). M2 adds the session
lifecycle, request accounting, sealed tool registry, validated dispatch,
bounded LF stdio transport and the product server composition behind a
`RubyMCP::Server` API with a runnable example server
([docs/server-composition.md](docs/server-composition.md)). The v0.x
public consumer API is frozen by [ADR 0006](docs/decisions/0006-v0x-public-consumer-api-freeze.md)
and [docs/api-reference.md](docs/api-reference.md) (#68); 0.x breaking
changes are permitted but must be recorded in release notes with
migration notes. The M2-H
wire gate evidence — an authored spec-derived wire matrix with negative
controls on both runtimes and real pinned ruby-sdk client interop on
both platforms — is recorded
([results/2026-12-21-m2-h-wire-gate.md](docs/results/2026-12-21-m2-h-wire-gate.md)).
The synchronous single-reader/single-writer execution model and its
documented ping/cancellation/EOF limitations are accepted for v0.1.0;
issue #79 removed the provisional lifetime 4,096-ID / 4 MiB request-ID
history cap and completed-ID rejection, leaving bounded
outstanding-request accounting only (a client MUST NOT reuse an ID in a
session; the server promises no lifetime detection or replay
protection) — evidence in
[results/2026-12-23-request-id-history-removal.md](docs/results/2026-12-23-request-id-history-removal.md).

## Motivation

TTBC builds native applications that can be used as CLIs and MCP servers.
We want both Ruby's authoring experience and ahead-of-time native
compilation and binary distribution via [Spinel](https://github.com/matz/spinel).

Prior feasibility work (spike, 2026-11-28) showed that compiling the
official Ruby MCP SDK (`mcp` gem 1.10.0) under Spinel `112bae85`
(2026.09.12) runs into dynamic method generation, reflection, dependency,
and compiler-analysis walls (eleven enumerated construct blockers plus a
whole-program analysis non-termination). A C-library + FFI route works
but keeps the long-term maintenance of a second, non-Ruby protocol
implementation.

Fluxpinel merged into Spinel on 2026-12-07 (matz/spinel `553ca94e`),
adding an interpreter that supports `eval`, `define_method`,
`method_missing`, `binding`, `autoload` and gem directory lookup. The
2026-12-25 re-verification recorded that the official `mcp` gem 1.10.0
and 1.13.1 do run under the Fluxpinel interpreter with one
application-side `Psych::TreeBuilder` stub class (SDK unmodified):
stdio `initialize`, `tools/list` and `tools/call` were verified on both
versions, with `define_tool` echo and `server/discover` verified on
1.13.1 — while skills (SEP-2640) remain
unusable on Fluxpinel's reduced `psych`, which has no `Psych.parse`,
`TreeBuilder` or `Nodes` (source inspection; the skills runtime path was
not exercised). Spinel AOT still cannot compile the official
SDK (verified with the 2026-12-25 re-verification build spinel
`bfdaf3511f`, macOS arm64; the pinned toolchain remains
`master-22e95820`): compilation is rejected at `regexp_parser` 2.13.4
`expression/methods/construct.rb:23`, and `xpin compile`'s fallback
interpreter-embedded binary fails at runtime with `NameError:
uninitialized constant MCP::ResultType` (evidence:
[results/2026-12-25-fluxpinel-reverification.md](docs/results/2026-12-25-fluxpinel-reverification.md);
further detail in
[docs/reference-implementation.md](docs/reference-implementation.md)).

ruby-mcp explores the third option: an independent, statically
understandable Ruby implementation for CRuby and full Spinel AOT native
binaries — no interpreter, zero runtime dependencies, a small single
binary (~3 MB measured for the example server), an auditable static
design, and a server surface scoped to MCP 2025-11-25 stdio tools.
Fluxpinel's `xpin compile --select` also builds the ruby-mcp example
into an interpreter-free Spinel binary (3,033,592 bytes on 2026-12-25,
run under `env -i`); evaluating that as a distribution path is a
separate follow-up and does not change the current Spinel pin.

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
| MCP protocol core (M1) | Implemented in memory — codec, envelope, payload, schema, boundary ([protocol-boundary.md](docs/protocol-boundary.md)); evidence [results/2026-12-21-m1-h-integration.md](docs/results/2026-12-21-m1-h-integration.md) |
| MCP stdio server (M2) | Lifecycle, bounded outstanding-request accounting (no lifetime completed-ID history, #79), registry, validated dispatch, bounded stdio transport and `RubyMCP::Server` composition implemented with a runnable example server ([server-composition.md](docs/server-composition.md); evidence [results/2026-12-21-m2-g-composition.md](docs/results/2026-12-21-m2-g-composition.md), [results/2026-12-23-request-id-history-removal.md](docs/results/2026-12-23-request-id-history-removal.md)). Public consumer API frozen for v0.x by [ADR 0006](docs/decisions/0006-v0x-public-consumer-api-freeze.md) and [docs/api-reference.md](docs/api-reference.md) (#68); wire matrix and real-client interop evidence recorded ([results/2026-12-21-m2-h-wire-gate.md](docs/results/2026-12-21-m2-h-wire-gate.md)); the synchronous execution limits are accepted for v0.1.0. No HTTP/OAuth/client/resources/prompts/sampling/tasks |
| Scaffold checks (`make check`) | Passing on CRuby 4.0.10 (development pin; supported series 3.4.x/4.0.x, out-of-series runtimes fail) — see [docs/results/2026-12-17-m1-runtime-migration.md](docs/results/2026-12-17-m1-runtime-migration.md) |
| Native (Spinel) compilation | Verified on macOS arm64 — the pinned toolchain builds and runs the product tests (same results doc; see also [docs/results/2026-12-15-cross-platform.md](docs/results/2026-12-15-cross-platform.md)); Linux x86-64 covered by the required native CI leg, which runs on merge to main and manual `workflow_dispatch` — not per-PR (#21 cost gate) |
| License | **MIT OR Apache-2.0** (dual; either license at the user's option) for original ruby-mcp code, copyright holder **TTBC** — see [LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE), [NOTICE](NOTICE), [docs/licensing.md](docs/licensing.md) and [docs/provenance-audit.md](docs/provenance-audit.md). Third-party/embedded components keep their own terms and notices. Repository remains private until #73 release approval |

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

## Running the example server

The bundled consumer entry point is
[examples/stdio_server.rb](examples/stdio_server.rb) (three tools:
`echo`, `status` with structured content, and `word_count` from its own
file). The `RubyMCP::Server` consumer API is **frozen for v0.x**
([docs/api-reference.md](docs/api-reference.md), [ADR 0006](docs/decisions/0006-v0x-public-consumer-api-freeze.md);
0.x breaking changes are documented in release notes with migration
notes). Only the MCP 2025-11-25 server surface above is implemented — no
HTTP transport, OAuth, client, resources, prompts, sampling or tasks.

```sh
# CRuby (pinned development runtime 4.0.10; supported series 3.4.x/4.0.x)
ruby examples/stdio_server.rb

# Exact pinned native compilation (docs/pins/toolchain.json)
SPINEL=$(./tools/spinel_pin.sh --bin)
mkdir -p .tmp/native
"$SPINEL" examples/stdio_server.rb -I lib -o .tmp/native/stdio_server
.tmp/native/stdio_server
```

Both commands read LF-delimited JSON-RPC from stdin and write only MCP
messages to stdout, e.g.:

```sh
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"demo","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi"}}}' \
  | ruby examples/stdio_server.rb
```

## Development

```sh
ruby tools/check.rb      # or: make check — syntax, smoke, probes, product tests, pins, doc links
make native-probes       # M0 probes under the pinned Spinel (tools/spinel_pin.sh); reports NOT RUN when the pinned install is absent
make native-smoke        # smoke test under the pinned Spinel — same, NOT RUN when the pinned install is absent
make native-test         # product tests compiled+run under the pinned Spinel — same NOT RUN rule
make transport-test      # M2-F transport pipe driver (CRuby + pinned Spinel; NOT RUN when absent)
make server-test         # M2-G example server pipe driver (CRuby + pinned Spinel; NOT RUN when absent)
make wire-test           # M2-H authored wire matrix + verifier self-test (CRuby + pinned Spinel; NOT RUN when absent)
make sdk-smoke           # M2-H real pinned ruby-sdk client smoke (MCP_SDK_LIB or recorded checkout; NOT RUN if absent)
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and
[AGENTS.md](AGENTS.md) for the working agreement agents must follow.

## License

Original ruby-mcp code is licensed under **MIT OR Apache-2.0** (dual
licensing; either license at the user's option), copyright holder
**TTBC**. See [LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE),
[NOTICE](NOTICE), [docs/licensing.md](docs/licensing.md) and
[docs/provenance-audit.md](docs/provenance-audit.md). Third-party and
embedded components (Spinel, mruby-derived runtime portions, bundled
`json` from ruby/json) keep their own copyright, license texts and
notices under [`licenses/`](licenses/) and are not dual-licensed under
the project license. Contributions are inbound under the same dual
license. The repository remains private until the #73 release approval.
