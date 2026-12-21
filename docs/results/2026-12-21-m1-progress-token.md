# Experiment result: M1 progress-token type correction

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13 and CRuby 4.0.10
`--enable-frozen-string-literal` locally; **PASS** on pinned Spinel
`22e95820` (`master-22e95820`) for macOS arm64 locally; Linux x86-64
**NOT RUN** locally.

Issue: #49 — M1 contract correction: enforce integer or string
`progressToken`. Aligns `RubyMCP::Protocol::Payload.check_request_meta`
and the M1 contract documents with the pinned MCP 2025-11-25 progress
utility prose (progress tokens are strings or integers), narrowing the
schema's `ProgressToken = string | number` the same way request IDs are
narrowed in `pc-cls-id-float`. Invalid tokens are `InvalidParams`
(`-32602` on a request, before dispatch; notification payload failures
remain silent per P-1). No server/session state, transport, registry or
handler behavior is added.

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0).
- Source: branch `issue-49-agent` (base `origin/main` `0b20257`,
  merge of PR #50; head SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m1-progress-token/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m1-progress-token/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m1-progress-token/spinel-version.txt).
- Contract and fixtures: interpretation recorded in
  [docs/protocol-core.md](../protocol-core.md) §3
  (`pc-params-progress-token`) and §9 (D-14), mirrored in
  [docs/protocol-payloads.md](../protocol-payloads.md) and
  [docs/server-contract.md](../server-contract.md); fixture line added
  to [docs/protocol-core/cases.jsonl](../protocol-core/cases.jsonl).
  Authored test cases live in
  [test/protocol/payload_test.rb](../../test/protocol/payload_test.rb)
  (valid strings including empty, integers including 0, negative and
  large values; invalid fractional/integral floats, `null`, booleans,
  arrays and objects across `initialize`, `ping`, `tools/list` and
  `tools/call`) and
  [test/protocol/boundary_test.rb](../../test/protocol/boundary_test.rb)
  (invalid `progressToken` yields `-32602` with the id echoed and the
  handler is never invoked). Expectations are authored from the pinned
  prose/schema; no third-party code, tests or fixtures were copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/protocol/payload_test.rb
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/protocol/boundary_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green, 10 product entries | all green incl. 10 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m1-progress-token/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green, 10 product entries | all green incl. 10 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m1-progress-token/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel, macOS arm64) | every entry compiled+ran | 10/10 PASS; `payload_test` and `boundary_test` compiled and ran natively | PASS | [native-test log](2026-12-21-m1-progress-token/native-test-darwin-arm64.log), [payload compile](2026-12-21-m1-progress-token/payload_test.compile.log)/[run](2026-12-21-m1-progress-token/payload_test.run.log), [boundary compile](2026-12-21-m1-progress-token/boundary_test.compile.log)/[run](2026-12-21-m1-progress-token/boundary_test.run.log) |
| `make native-smoke` (pinned Spinel, macOS arm64) | `smoke: PASS` | PASS | PASS | [native-smoke log](2026-12-21-m1-progress-token/native-smoke-darwin-arm64.log) |
| `make native-probes` (pinned Spinel, macOS arm64) | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes log](2026-12-21-m1-progress-token/native-probes-darwin-arm64.log) |
| CRuby 4.0.10 frozen-string-literal oracle (`payload_test`, `boundary_test`) | both entries PASS | `payload: PASS`, `boundary: PASS` | PASS | [fsl payload](2026-12-21-m1-progress-token/cruby-4.0.10-fsl-payload.log), [fsl boundary](2026-12-21-m1-progress-token/cruby-4.0.10-fsl-boundary.log) |
| `make native-test` @ Linux x86-64 | required native leg | **NOT RUN** locally (no Linux host; per #21 the heavy `native.yml` legs are main-push/manual-dispatch only and were not dispatched for this PR) | NOT RUN | — |

Case coverage (all inside the two product test entries, executed on
CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10 FSL and the pinned Spinel
build above):

| Case group | Covered | Result |
| --- | --- | --- |
| Valid progress tokens across `initialize` / `ping` / `tools/list` / `tools/call` | empty string, non-empty string, `0`, negative integer, `9_007_199_254_740_993`, 30-digit integer accepted and preserved in `_meta` | PASS |
| Invalid progress tokens across all four request methods | fractional float (`1.5`), integral float (`1.0`), `null`, `true`, `false`, array, empty object, nested object → `InvalidParams` at `$._meta.progressToken` with reason `progressToken must be a string or integer` | PASS |
| Unknown `_meta` and result/notification metadata | unknown `_meta` keys preserved; result `_meta` and notification payload behavior unchanged | PASS |
| Boundary channel and handler isolation | invalid `progressToken` on `ping`/`tools/call` → `-32602` with id echoed; invocation-counting handler confirms zero handler calls; integer token `0` accepted on `ping` | PASS |

## Compatibility and maintenance cost

The change narrows a single M1 type check
(`Payload.check_request_meta`) to the existing exact-class string/integer
probes already used for request IDs. It adds no dependency, no
metaprogramming, no runtime-specific branch, and no session state. The
contract records the pinned prose-over-schema interpretation explicitly
so M2 (#42) consumes the corrected M1 outcome instead of reinterpreting
the token type in a server module.

## Bounded conclusion

CRuby 3.4.13 and 4.0.10 compatibility checks, the 4.0.10
frozen-string-literal oracle, and pinned-Spinel compile+execution on
macOS arm64 all pass for the corrected payload contract and its authored
cases. Linux x86-64 native execution is NOT RUN locally and remains
unverified for this change; per #49's acceptance note this missing leg
needs explicit maintainer disposition or a later `native.yml` dispatch.
No M2 server/session behavior is claimed here; #42's token correlation
can now consume the corrected M1 `InvalidParams` outcome.
