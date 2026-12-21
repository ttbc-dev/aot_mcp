# Decision result: M2-A server contract draft

Status: PASS for CRuby checks of the M1 source and decision documents.
M2 product native tests NOT RUN. Independent decision review recorded on
PR #50 (`pr-review-v2 quick` pass on `9c7f6c7`; 7 findings fixed at
`ded0708` and threads resolved); issue #40 closed and PR #50 merged at
`0b20257` on 2026-12-21.

Issue: #40 — define the contract and execution graph for M2.

## Reproduction

- Date and host: 2026-12-21, macOS arm64.
- Source: M1-H candidate `373bdcd0c7dcb6c514d98d5b9d7a2cb03b263bbc`
  plus evidence-only M1 commit `7c4678923b4b7bc173d86e1d54e0bb79aaf0b0c8`
  and the documentation changes for #40 through
  `9c7f6c712a7f66511da1acb72c078dd2c6cbc0e8` (docs-only on top of
  `7c46789`). No product code or tests changed.
- Pins: [toolchain.json](../pins/toolchain.json). CRuby
  [4.0.10](2026-12-21-m2-a-contract/cruby-4.0.10-version.txt) and
  [3.4.13](2026-12-21-m2-a-contract/cruby-3.4.13-version.txt), native
  target `22e9582018369e9156ac36a2ccf599dede7916c3`.
- Inputs: [M1 core](../protocol-core.md), [M1 payloads](../protocol-payloads.md),
  [M1 boundary](../protocol-boundary.md), [M1-H results](2026-12-21-m1-h-integration.md),
  [M0-C](2026-12-14-stdio-transport.md), [M0-D](2026-12-14-static-dispatch.md)
  and [M0-E](2026-12-15-vertical-slice.md) results, pinned MCP 2025-11-25
  prose and schema. The draft
  decision table and exact source/evidence reconciliation are in
  [server-contract.md](../server-contract.md).
- Commands from the issue worktree:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
```

`tools/check.rb` output over unchanged `lib/` and `test/` is stable
apart from a known environment-sensitive `clean_runtime_smoke`
self-test; the harvested logs coincide byte-for-byte with the M1-H logs
apart from the recorded command line. Both logs were re-verified against
fresh `ruby tools/check.rb` runs at
`9c7f6c712a7f66511da1acb72c078dd2c6cbc0e8` (one `clean_runtime_smoke`
self-test flake observed under 3.4.13, cleared on retry).

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| CRuby 4.0.10 `make check` | All checks and 10 product tests pass | 10 PASS / 0 FAIL, `check: all green` | PASS | [log](2026-12-21-m2-a-contract/cruby-4.0.10-check.log) |
| CRuby 3.4.13 `make check` | All checks and 10 product tests pass | 10 PASS / 0 FAIL, `check: all green` | PASS | [log](2026-12-21-m2-a-contract/cruby-3.4.13-check.log) |
| M2 product native macOS arm64 | Actual product server compiles and executes | M2 implementation pending | NOT RUN | #41–#47 |
| M2 product native Linux x86-64 | Actual product server compiles and executes | M2 implementation pending | NOT RUN | #41–#47 |
| Independent contract and graph review | Review and findings disposition | `pr-review-v2 quick` pass on PR #50 (`9c7f6c7`); 7 findings fixed at `ded0708`, threads resolved; #40 closed 2026-12-21 | PASS | [server-contract.md](../server-contract.md) |

## Compatibility and maintenance cost

The draft reuses the M1 boundary and documents the state, memory, and I/O
limits for M2. The proposed synchronous model introduces a mandatory
prompt-ping gate for long-running tools. Issue #49 tracks the discovered
progress-token discrepancy as a separate M1 contract correction.

## Bounded conclusion

The existing core checks pass on both required CRuby series. The contract
was reviewed against the exact M1 source and accepted via #40 (PR #50
merged at `0b20257`; independent review findings fixed at `ded0708`).
Issue #30 closed on 2026-12-21. The remaining gate-table dispositions
still govern M2 sign-off. Product behavior remains subject to #41–#47
verification and the named open conditions.
