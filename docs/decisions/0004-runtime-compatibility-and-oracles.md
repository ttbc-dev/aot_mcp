# ADR 0004 — Runtime compatibility and comparison oracles

Status: accepted 2026-12-14; amended 2026-12-17 for the M1 runtime
policy (issues #23/#31, implemented in #24, aligned with
[ttbc-dev/dan#1](https://github.com/ttbc-dev/dan/issues/1)). Resolves
[D01 / issue #15](https://github.com/ttbc-dev/ruby-mcp/issues/15).
The "CRuby support" row below — originally Ruby 3.3 candidate minimum,
CRuby 3.3.6 development/check pin — is **superseded for M1** by the
shared TTBC runtime policy recorded in
[../product-direction.md](../product-direction.md#runtime-compatibility).
The rest of this ADR stands unchanged: distinct CRuby/Spinel/semantic
oracles, D01's reclassification, and the display-difference rules are not
affected. The superseded policy remains the historical context for M0 —
M0 results and pins recorded under CRuby 3.3.6 keep their meaning and are
not rewritten.

## Context

At acceptance the development pin was CRuby 3.3.6; the M1 runtime
policy (issues #23/#31) moved it to 4.0.10 with supported series 3.4.x
and 4.0.x. Spinel's upstream contribution contract compares behavior
with CRuby 4.0 using `--enable-frozen-string-literal`. A difference
between two Ruby versions is not by itself a compiler defect or an MCP
incompatibility.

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
| CRuby support | Supported series are 3.4.x and 4.0.x (M1 policy #23/#31 — see [../product-direction.md](../product-direction.md#runtime-compatibility)); the development/check pin is the exact 4.0.10 recorded in [toolchain.json](../pins/toolchain.json). Ruby 3.3.6 is superseded — retained as the recorded Spinel build host and M0 evidence runtime, not a support target. Confirm any future minimum/series change against implementation features, dependencies, and CI evidence before publishing a support guarantee; a local development version alone is not a supported-version matrix. |
| Spinel support | Use the exact compiler revision recorded in [toolchain.json](../pins/toolchain.json). Compiler pin updates require their own validation; D01 does not require one. |
| Spinel semantic comparisons | Use the CRuby 4.0.x oracle recorded in [toolchain.json](../pins/toolchain.json) (4.0.10 under the M1 policy) with `--enable-frozen-string-literal`, matching [Spinel's upstream contract](https://github.com/matz/spinel/blob/master/CONTRIBUTING.md). Record the exact patch version, flags, compiler revision, and platform for each comparison. |
| Library compatibility | Verify public API behavior and protocol-visible results on the CRuby versions and native builds being evaluated. Passing on the semantic oracle does not establish compatibility with the minimum supported series (3.4.x). |
| MCP compatibility | Judge messages against the pinned MCP specification, JSON schema, and defined wire expectations. Do not use `Hash#inspect` as serialization. |
| Diagnostic display | Do not require byte-identical `inspect` output across Ruby versions. A known version-dependent display difference is not an upstream compiler defect. |

The flagged comparison oracle does not replace the unflagged series
checks, and a latest-stable bump does not implicitly change it. The M1
amendment adopts the oracle into documented automation, sets the
supported series to 3.4.x/4.0.x, and moves the development/check pin to
4.0.10 — superseding the 3.3 minimum this ADR originally kept
(evidence: [docs/results/2026-12-17-m1-runtime-migration.md](../results/2026-12-17-m1-runtime-migration.md)).
Finalizing a released support matrix still requires explicit validation
of its own. Continue to report CRuby and native checks independently.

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
