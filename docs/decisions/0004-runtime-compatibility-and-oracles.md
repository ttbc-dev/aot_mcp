# ADR 0004 — Runtime compatibility and comparison oracles

Status: accepted 2026-12-14. Resolves [D01 / issue #15](https://github.com/ttbc-dev/ruby-mcp/issues/15).
Amended 2026-12-17 ([issue #23](https://github.com/ttbc-dev/ruby-mcp/issues/23),
aligned with [ttbc-dev/dan#1](https://github.com/ttbc-dev/dan/issues/1)):
the "CRuby support" row below — Ruby 3.3 candidate minimum, CRuby 3.3.6
development/check pin — is **superseded for M1** by the shared TTBC
runtime policy recorded in
[../product-direction.md](../product-direction.md#runtime-compatibility).
The rest of this ADR stands unchanged: distinct CRuby/Spinel/semantic
oracles, D01's reclassification, and the display-difference rules are not
affected. The superseded policy remains the historical context for M0 —
M0 results and pins recorded under CRuby 3.3.6 keep their meaning and are
not rewritten.

## Context

The development pin is CRuby 3.3.6. Spinel's upstream contribution
contract compares behavior with CRuby 4.0 using
`--enable-frozen-string-literal`. A difference between these two Ruby
versions is not by itself a compiler defect or an MCP incompatibility.

D01 illustrates the distinction: CRuby 3.3.6 prints `{"k"=>1}`, while
the pinned Spinel prints `{"k" => 1}`. Ruby **3.4** introduced the spaces
around hash rockets and the newer Symbol-key display, as recorded in
[Ruby's 3.4 NEWS](https://github.com/ruby/ruby/blob/v3_4_0/NEWS.md).
The observed Spinel output agrees with the newer format. The investigation
and native observations remain in issue #15; this ADR does not claim a
new runtime test run.

## Decision

Treat the following as separate compatibility decisions:

| Area | Policy |
| --- | --- |
| CRuby support | **Superseded for M1** (2026-12-17): initial supported-series checks on CRuby 3.4.x and 4.0.x; the latest stable CRuby (4.0.10 as of 2026-12-17) is the primary development runtime, pinned exactly. See [../product-direction.md](../product-direction.md#runtime-compatibility). Historical: Ruby 3.3 candidate minimum / 3.3.6 development pin, still governing M0 evidence. A local development version alone is not a supported-version matrix. |
| Spinel support | Use the exact compiler revision recorded in [toolchain.json](../pins/toolchain.json). Compiler pin updates require their own validation; D01 does not require one. |
| Spinel semantic comparisons | Use a separately recorded CRuby 4.0 oracle with `--enable-frozen-string-literal`, matching [Spinel's upstream contract](https://github.com/matz/spinel/blob/master/CONTRIBUTING.md). Record the exact patch version, flags, compiler revision, and platform for each comparison. |
| Library compatibility | Verify public API behavior and protocol-visible results on the CRuby versions and native builds being evaluated. Passing on the semantic oracle does not establish compatibility with the candidate minimum. |
| MCP compatibility | Judge messages against the pinned MCP specification, JSON schema, and defined wire expectations. Do not use `Hash#inspect` as serialization. |
| Diagnostic display | Do not require byte-identical `inspect` output across Ruby versions. A known version-dependent display difference is not an upstream compiler defect. |

The CRuby 4.0 comparison oracle does not replace the CRuby
development/check pin (now the 4.0.x line under the M1 policy — the
3.3.6 pin this sentence originally named is superseded for M1) and does
not by itself establish support for a series. Introducing the oracle
into automation, expanding CI coverage, and finalizing the released
support matrix require explicit validation; no documentation change
claims those steps are complete. Continue to report CRuby and native
checks independently.

## Consequences

- Reclassify D01 as an expected Ruby-version display difference.
  No Spinel fix, output-rewriting workaround, or compiler pin update is
  needed for it.
- Keep the original observations and exact version information. Correct
  the defect classification rather than rewriting historical results.
- Do not hide arbitrary output differences with whitespace normalization.
  Restrict exemptions to understood display differences; protocol and
  application behavior still require validation.
- Use JSON for protocol serialization and explicit assertions for API
  behavior. Where exact wire bytes are part of a test contract, compare
  those bytes rather than an object's diagnostic representation.
- Classify future differential findings against the intended Ruby
  version before proposing an upstream fix.
