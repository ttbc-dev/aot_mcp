# Probes

Seed-level behavior probes shared by the CRuby and Spinel verification
paths. Each `*.rb` is a self-contained program with deterministic output;
optional `*.in` provides stdin and `*.out` is the expected stdout.

| Probe | Pins |
| --- | --- |
| `json.rb` | parse/generate, nested values, string vs integer ids, null vs absent, UTF-8, malformed-input error class |
| `registration.rb` | static handler registration, name lookup, dispatch to `call(arguments)`, unknown-tool result |
| `exceptions.rb` | literal-class rescue, custom error classes, ensure ordering |
| `streams.rb` | newline framing, blank/malformed lines, flush, clean EOF exit |

Rules:

- No metaprogramming in the seed probes above: those programs must stay
  compilable under whole-program analysis (`make native-probes`).
- Golden files are authored expectations, never regenerated from current
  output.
- These are primitive probes, not MCP acceptance tests — MCP behavior is
  verified by the M0 issues and lives under `test/`.

## Compat probes (`compat_*.rb`)

A second family added for M0-A (issue #1): each `compat_*.rb` exercises
exactly one Ruby construct that the devflow spike recorded as a Spinel
blocker or semantic divergence (autoload, `extend self`, reflection,
rescue shapes, previously absent packages, …). They intentionally use
metaprogramming — the "no metaprogramming" rule does not apply to them.

- `*.out` is the CRuby-authored expectation; a probe whose output differs
  under Spinel, or that fails to compile natively, is the recorded
  divergence itself — a COMPILE-FAIL/FAIL here is the deliverable, not a
  suite defect.
- `fixtures/` holds the two autoload targets (`foo_top.rb` top-level,
  `holder_foo.rb` namespaced — the SDK's `module MCP; autoload` shape).
- Ambient results are recorded in
  [../docs/results/2026-12-13-reference-inventory.md](../docs/results/2026-12-13-reference-inventory.md);
  re-running this battery on the built candidate is toolchain issue #2
  scope.
