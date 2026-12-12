# M0 — Feasibility validation plan

M0 is not an implementation of the library. It resolves the technical
uncertainties around compiling a Ruby MCP implementation under Spinel
and produces a decision.

## Hypotheses

- **H1 (toolchain)**: A pinned Spinel toolchain (candidate
  `matz/spinel@355f03cb`, tag 2026.11.29) builds reproducibly on macOS
  arm64 and Linux x86-64, and can compile programs using only the static
  Ruby subset ruby-mcp requires.
- **H2 (JSON/messages)**: JSON parse/generate with the semantics MCP
  needs (nested heterogeneous values, string/integer ids, null vs
  absent, UTF-8, malformed-input errors) behaves identically on CRuby
  and Spinel.
- **H3 (stdio)**: Newline-delimited bounded framing, flush discipline,
  partial input, EOF, and clean stdout are achievable on Spinel without
  dropping to C.
- **H4 (registration/dispatch)**: Tools can be registered and dispatched
  through explicitly declared classes and a fixed `call` signature — no
  `eval`, `method_missing`, dynamic class generation, or reflection.
- **H5 (vertical slice)**: A minimal MCP server (initialize,
  notifications/initialized, tools/list, tools/call, one echo tool,
  basic JSON-RPC errors) works end-to-end on both runtimes and talks to
  a real client.
- **H6 (distribution)**: The slice compiles to a native binary on macOS
  arm64 and Linux x86-64 that runs in a clean environment.

## Validation areas and issue mapping

| Area | Issue hypothesis | Already-evidenced by prior spike? |
| --- | --- | --- |
| A. Reference implementation inventory | Confirm SDK structure/deps/dynamic surface; classify reusable vs rewrite; audit spike assets for reuse | Partially — SDK inventory exists at an older pin; re-verify on current |
| B. JSON and message representation | H2 | Fresh validation required on the new candidate |
| C. Stdio transport | H3 | Partially — native I/O slice passed, but MCP-specific framing/flush/EOF needs its own probes |
| D. Static registration and dispatch | H4 | Seed probe exists; heterogeneous-schema dispatch unverified |
| E. Minimal vertical slice | H5 | Only via the cMCP route; a pure-Ruby slice is unproven |
| F. Cross-platform and client validation | H6 | cMCP route proved packaging/clients; the Ruby slice needs its own pass |
| G. Feasibility decision | Aggregation | — |

Prior-spike evidence (see
[reference-implementation.md](reference-implementation.md)) counts as
input. Items already proven there — e.g., that *some* native MCP server
can be packaged — are not re-verified; items that depend on this
project's own Ruby code are.

## Acceptance criteria (per issue)

Each M0 issue carries its own acceptance criteria. Globally:

- Every claim cites committed evidence under `docs/results/`, with
  reproduction inputs, pins, and exact commands.
- Statuses PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN are honest and
  per-platform; a FAIL is a complete deliverable.
- No capability is claimed that no executed artifact demonstrates.

## Evidence requirements

- Exact toolchain pins in `docs/pins/`; source tarballs verified by
  sha256 before build.
- Wire transcripts or probe logs committed for every behavioral claim.
- CRuby and Spinel runs from the same source wherever a parity claim is
  made.
- Clean-environment execution (`env -i` or equivalent) for distribution
  claims.

## Decision gate (G)

The decision issue aggregates results into:

- **GO / CONDITIONAL GO / NO-GO** with named conditions.
- Validated technical assumptions and remaining unverified items.
- Workarounds required, with their maintenance cost.
- Protocol implementation strategy (independent implementation vs any
  bounded reuse decided per the license audit).
- Artifacts reusable by M1+ and the hand-off list.
