# Decision record: M3-A compatibility and distribution verification contract

Status: PASS (contract frozen for M3 implementation) on CRuby 4.0.10 and
3.4.13 `make check`; native product tests **NOT RUN** for this issue (no
`lib/`/`test/` code change — the M2-H native evidence at `80ebc43`
remains the native evidence).

Issue: #60 — M3-A: Freeze the product compatibility and distribution
verification contract. Verified source revision: `5111df9` (main after
PR #59/#74 merged; this contract and its results doc are committed after
that revision with no `lib/`, `test/` or `examples/` changes).

## Reproduction

- Date: 2026-12-21; host: macOS arm64 (`arm64-darwin25`).
- Pins: [docs/pins/toolchain.json](../pins/toolchain.json) — protocol
  `2025-11-25` @ `f440e1ea`, CRuby 4.0.10 / 3.4.13, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3`, ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Inputs: M2-H hand-off
  [2026-12-21-m2-h-wire-gate.md](2026-12-21-m2-h-wire-gate.md), M2-F/G
  evidence, M0-F cross-platform evidence
  [2026-12-15-cross-platform.md](2026-12-15-cross-platform.md), actual
  `lib/` API and [examples/stdio_server.rb](../../examples/stdio_server.rb).
- Exact commands:

```sh
RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby ruby tools/check.rb
RUBY=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby ruby tools/check.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| M3 contract committed | target matrix, oracles, artifact shape/identity, clean runtime, allowlist, license inventory, measurements, negative controls, owners | [docs/m3-distribution-contract.md](../m3-distribution-contract.md) | PASS | [m3-distribution-contract.md](../m3-distribution-contract.md) |
| M3 execution graph in roadmap/AGENTS | `#60 → #61 → #62 → {#63, #64, #65} → #66` and M3 working agreement | recorded in [roadmap](../roadmap.md) and [AGENTS](../../AGENTS.md) | PASS | [roadmap.md](../roadmap.md), [AGENTS.md](../../AGENTS.md) |
| M2 hand-off reconciled | actual API/tests/pins cited, not restated from memory | 18/18 product tests, 13-case wire matrix + 24 controls, ruby-sdk `87cb94cc` v1.13.1, Spinel `22e95820`, pins file | PASS | [m3-distribution-contract.md](../m3-distribution-contract.md) § "M2 hand-off reconciliation" |
| M2 conditions classified | ping limit, completed-ID policy, consumer security, protocol subset carried as limits | classified table; escalated in #66, none silently upgraded | PASS | [m3-distribution-contract.md](../m3-distribution-contract.md) § "M2 conditions carried forward" |
| Second independent client named | pinned version + required leg + negotiated-revision check | MCP Inspector `2.13.0` CLI (stdio, legacy-compatible), required on both platforms, negotiated `2025-11-25` recorded | PASS | [m3-distribution-contract.md](../m3-distribution-contract.md) § "Target matrix and oracles" |
| `ruby tools/check.rb` (CRuby 4.0.10) | all green | all green; 18/18 product tests | PASS | [check-cruby-4.0.10.txt](2026-12-21-m3-a-contract/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` (CRuby 3.4.13) | all green | all green; 18/18 product tests | PASS | [check-cruby-3.4.13.txt](2026-12-21-m3-a-contract/check-cruby-3.4.13.txt) |
| Native product tests for #60 | not required (docs/contract only) | not executed for this issue | NOT RUN | M2-H native evidence at `80ebc43` stands |

## Compatibility and maintenance cost

- Contract-only issue: no library, test, example or CI code changes; no
  new dependency. The M3 work adds packaging/verification machinery in
  #61–#65 on top of the existing M0-F `dist_*` tools (product deltas:
  product-lib binary instead of the M0 slice, `RubyMCP::VERSION` as the
  version source, product wire matrix and both real clients against the
  packaged binary, Linux Inspector leg now required).
- The two real clients stay harness-only; the pinned ruby-sdk checkout
  is enforced by `sdk_checkout_is_pin` and the Inspector pin/negotiated
  revision must be recorded per run.
- M2's open conditions are carried explicitly; no support claim beyond
  the synchronous single-reader/single-writer 2025-11-25 stdio subset.

## Bounded conclusion

Proven: the M3 contract is frozen against the actual M2-H hand-off and
pins, with every target, oracle, artifact identity rule, required vs
informational leg, negative control and owner explicit, and the issue
graph executable (`#61`–`#66` depend only on `#60`/`#61`/`#62`). Not
proven here: any distribution artifact, clean-runtime session,
measurement or Inspector leg — those are the deliverables of #61–#66.
M2 sign-off conditions (synchronous ping limit, completed-ID policy,
consumer security review) remain escalated to the maintainer in #66.
