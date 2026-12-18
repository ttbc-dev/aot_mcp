# Spinel compatibility experiments (`compat_*`)

**Compatibility experiments, not product tests.** Each `compat_*.rb`
exercises exactly one Ruby construct that the devflow spike recorded as
a Spinel blocker or semantic divergence (autoload, `extend self`,
reflection, rescue shapes, previously absent packages, …). They answer
"does the Spinel processor support this construct" — they say nothing
about whether ruby-mcp's own code is correct.

This separation is deliberate: `probes/` pins primitive behavior
ruby-mcp relies on, `test/` guarantees ruby-mcp's own behavior, and this
directory holds M0-A's processor-investigation material. They
intentionally use metaprogramming — the `probes/` "no metaprogramming"
rule does not apply here.

## Running

```sh
make spinel-compat          # Spinel experiment: compile + run each probe,
                            # diff against the CRuby golden
make spinel-compat-cruby    # CRuby oracle: each probe must reproduce its
                            # authored .out golden exactly
```

- `make spinel-compat` uses `$(SPINEL)` (default `spinel`; the recorded
  run used `SPINEL=$HOME/.local/bin/spinel`). Compile and run logs stay
  under `.tmp/spinel-compat/` (untracked working files).
- `make spinel-compat-cruby` uses `$(RUBY)`; the recorded goldens were
  authored on CRuby 3.3.6 (see `docs/pins/toolchain.json`).
- Neither target is part of `make check` or CI. Product verification is
  `make check` / `make native-probes` / `make native-smoke` — this
  battery is never a gate for them.

## Reading results

Per-probe statuses follow `docs/results/TEMPLATE.md`:

- **PASS** — native output matches the CRuby-authored `.out` golden.
- **FAIL** — the probe ran natively but output differed or exited
  nonzero. On this battery a FAIL is usually the recorded divergence
  itself (e.g. `compat_requires` showing `Psych.parse` absent) — the
  deliverable, not a defect.
- **COMPILE-FAIL** — the Spinel compiler refused the construct. Also a
  finding, not a defect.
- **NOT RUN** — the toolchain was absent; recorded, never faked.
- **ERROR** — a harness fault: missing golden, or the compiler claimed
  success but produced no binary. Only ERROR makes `make spinel-compat`
  exit nonzero — infrastructure breakage is distinguished from
  experiment results, and experiment results never fail the target.

`fixtures/` holds the two autoload targets (`foo_top.rb` top-level,
`holder_foo.rb` namespaced — the SDK's `module MCP; autoload` shape).

## Revisions and results

- Pinned Spinel: `22e9582018369e9156ac36a2ccf599dede7916c3`
  (untagged master commit `master-22e95820`,
  `docs/pins/toolchain.json`) — **verified built** under toolchain
  issue #14; installed at `~/.local/spinel-master-22e95820` (the
  ambient `~/.local/bin/spinel` remains `b3719ce6` — pass `SPINEL=`
  explicitly). Previous pin: tag 2026.11.29 (`355f03cb`, installed at
  `~/.local/spinel-2026.11.29`).
- Recorded run: ambient `spinel unreleased (b3719ce6)`, informational
  only — 28 PASS / 3 FAIL (`compat_const_missing`,
  `compat_ractor_noenc`, `compat_requires`), each FAIL the recorded
  divergence.
- `compat_hash_inspect` was added by M0-B (issue #3): it records a newly
  observed divergence first seen on the previous pin `355f03cb` and
  re-verified on the current pin `22e95820` — `Hash#inspect` renders
  `{"k" => 1}` under Spinel where CRuby renders `{"k"=>1}`. Expected
  status on the pin: FAIL (the recorded divergence itself); details and
  workaround classification in
  [../../docs/results/2026-12-14-json-messages.md](../../docs/results/2026-12-14-json-messages.md).
- Full per-blocker mapping and observations:
  [../../docs/results/2026-12-13-reference-inventory.md](../../docs/results/2026-12-13-reference-inventory.md).

## Lifecycle

These probes exist to support the M0 technical decision, not to become
a permanent Spinel compatibility suite — maintaining general
Spinel-vs-CRuby coverage is not ruby-mcp's responsibility. At M0
close-out:

- Constructs ruby-mcp's implementation actually depends on are promoted
  to product regression tests (under `test/` or `probes/`) as needed.
- The rest stay frozen here as reproducible experiment material.
- No new compat probes are added outside a concrete recorded divergence;
  upstream evolution is tracked via issue #2, not by growing this
  battery.

## Hand-off to issue #2

- Build the pinned candidate `355f03cb`, re-run this same battery on the
  built binary — the goldens and statuses are the comparison baseline.
- Bounded `analyze_program` re-attempt on the real SDK graph
  (blocker 12).
- Reproduce or clear the `Set#select` packaged-smoke regression in its
  recorded context (`compat_set_select.rb` covers only the simple
  shape).
