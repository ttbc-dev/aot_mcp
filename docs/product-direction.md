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

Ruby 3.3 remains the candidate minimum series, with CRuby 3.3.6 as the
current development/check pin. The released support matrix is not yet
final. Spinel semantic comparisons use a separately recorded CRuby 4.0
oracle with `--enable-frozen-string-literal`; this does not raise the
candidate minimum or replace CRuby compatibility checks.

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
  prospective future consumer, not a design driver.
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
