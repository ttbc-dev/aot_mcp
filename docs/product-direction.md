# Product direction

## Purpose

ruby-mcp is an independent MCP library written in Ruby. It targets the
Model Context Protocol server surface so that TTBC applications — and
eventually any Ruby program — can expose tools to MCP clients as either
a CRuby program or an ahead-of-time-compiled native binary.

## Scope

- MCP **server** surface: lifecycle, JSON-RPC message handling, stdio
  transport, tool registry/dispatch, schema-validated arguments.
- One protocol revision initially: **2025-11-25** (see
  [decisions/0002](decisions/0002-protocol-revision-2025-11-25.md)).
- Two runtimes from one source: CRuby (development + compatibility) and
  Spinel (native compilation/distribution).
- Target platforms for native distribution: macOS arm64 and Linux
  x86-64.

## Runtime compatibility

ruby-mcp adopts the shared TTBC runtime policy with dan (M1; supersedes
the M0-era 3.3 candidate policy for new work — historical M0 evidence
recorded under CRuby 3.3.6 is preserved, never rewritten):

- **Supported series**: target Ruby series under *normal upstream
  maintenance* per
  [Ruby maintenance status](https://www.ruby-lang.org/en/downloads/branches/).
  Supported series are CRuby **3.4.x, 4.0.x and 4.1.x** (current tested
  patches as of 2026-12-30: 3.4.13, 4.0.10, 4.1.0 — see
  [stable releases](https://www.ruby-lang.org/en/downloads/) and
  [pins/toolchain.json](pins/toolchain.json)). These are targets, not a
  guarantee: support for a series is claimed only after the compatibility
  checks pass on it. 3.3 is legacy maintenance and is no longer a product
  support target. No blanket guarantee is made for future series; each
  is evaluated after stable release and validation (4.1 was added through
  issue #103 with full-suite and native verification).
- **Development runtime**: the latest stable CRuby, pinned exactly —
  4.1.0 as of this update (`.ruby-version`, `docs/pins/toolchain.json`,
  CI). The 3.4.x and 4.0.x series remain required compatibility-check
  targets.
- **Oracles stay distinct** ([ADR 0004](decisions/0004-runtime-compatibility-and-oracles.md)):
  CRuby compatibility checks (3.4.x + 4.0.x + 4.1.x), Spinel native
  verification against the exact pinned compiler, and the upstream
  semantic oracle — CRuby 4.1.0 with `--enable-frozen-string-literal`
  (migrated explicitly by issue #103; the 4.0.10 oracle run is retained
  in that issue's evidence) — are three separate roles with separately
  recorded results. Spinel's build-host Ruby remains recorded separately
  (CRuby 4.0.10 for the pinned compiler) and is not the product
  development runtime.
- **Review**: the matrix is reviewed when upstream maintenance status
  or stable releases change, and validated before support is claimed.

Compatibility covers library behavior and MCP messages. Version-dependent
diagnostic output such as `Hash#inspect` need not be byte-identical.
See [ADR 0004](decisions/0004-runtime-compatibility-and-oracles.md) for
the verification policy and D01's reclassification.

## Non-goals

- Not Spinel-only: it must remain a good CRuby library. Spinel
  workarounds are scoped, not architectural.
- Not an API-compatible reimplementation of the official Ruby MCP SDK,
  and not a mechanical port of its source.
- Not an official or endorsed project — independence is stated in the
  README.
- Initially out of scope: MCP client, HTTP/SSE transports, OAuth,
  Resources, Prompts, sampling, tasks, the modern 2026-07-28 discovery
  generation, gem publication, and Dan-specific features. Dan is a
  prospective future consumer, not a design driver. Post-v0.1.0
  milestones and conditional scope expansion are tracked in
  [post-v010-roadmap.md](post-v010-roadmap.md); a later milestone does
  not change the current v0.1.x scope until its issues are approved and
  implemented.
- ruby-mcp's completion must not block Dan's development.

## Design principles

| Principle | Consequence |
| --- | --- |
| Ruby-first | idiomatic Ruby a maintainer can read top to bottom |
| Explicit over implicit | declared schemas, declared dispatch tables, declared errors |
| Static structure over runtime metaprogramming | no eval, `method_missing` dispatch, runtime class generation, autoload, or reflection-driven handlers |
| Minimal dependencies | zero runtime dependencies today; each addition needs license + native review |
| Protocol correctness | behavior defined by the pinned spec revision and schema, verified on the wire |
| Testable behavior | plain-Ruby assertions; both runtimes run the same tests |
| Native compilation compatibility | whole-program-analysis-friendly code from day one |
| CRuby compatibility | one source, no engine `#ifdef` sprawl |

Dynamic code generation and reflection are avoided as a matter of
course; where the design genuinely wants them, the alternative is a
design conversation, not an exception.
