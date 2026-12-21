# Experiment result: M2-B session lifecycle and version negotiation

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13 and CRuby 4.0.10
`--enable-frozen-string-literal` locally; **PASS** on pinned Spinel
`22e95820` (`master-22e95820`) for macOS arm64 locally; Linux x86-64
**NOT RUN** locally.

Issue: #41 — M2-B: Implement server lifecycle and version negotiation.
Delivers `RubyMCP::Session::Lifecycle`
(`lib/ruby_mcp/session/lifecycle.rb`, required from `lib/ruby_mcp.rb`)
implementing the transport- and registry-independent lifecycle and
method admission contract in
[server-contract.md](../server-contract.md) "Lifecycle and method
admission". Contract notes are recorded in
[session-lifecycle.md](../session-lifecycle.md).

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0).
- Source: branch `issue-41-agent`; merged with `origin/main` at
  `343fe8cb43f8c97942329ee15566684804fa35c6` (PR #55, including
  PR #53/#54); implementation commit
  `b4458e8ed36e4d677180ff822606983fd2e96aa9`. Verification and evidence
  were rerun at that merged revision (head SHA recorded in the PR). This
  results document is documentation-only after that tested source
  revision.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m2-b-lifecycle/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m2-b-lifecycle/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m2-b-lifecycle/spinel-version.txt).
- Inputs/contract: [server-contract.md](../server-contract.md)
  "Lifecycle and method admission" and "Execution and request
  accounting", [protocol-core.md](../protocol-core.md) §10,
  [protocol-payloads.md](../protocol-payloads.md),
  [protocol-boundary.md](../protocol-boundary.md).
- Test provenance:
  [test/session/lifecycle_test.rb](../../test/session/lifecycle_test.rb)
  is a new authored product-contract entry exercising the actual `lib/`
  lifecycle (plain-Ruby assertions, no test framework, Spinel
  compilable). No third-party code, tests or fixtures were copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/session/lifecycle_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green, 14 product entries | all green incl. 14 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m2-b-lifecycle/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green, 14 product entries | all green incl. 14 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m2-b-lifecycle/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel, macOS arm64) | every entry compiled+ran | 14/14 PASS; `lifecycle_test` compiled and ran natively | PASS | [native-test log](2026-12-21-m2-b-lifecycle/native-test-darwin-arm64.log), [lifecycle compile](2026-12-21-m2-b-lifecycle/lifecycle_test.compile.log)/[run](2026-12-21-m2-b-lifecycle/lifecycle_test.run.log) |
| `make native-smoke` (pinned Spinel, macOS arm64) | `smoke: PASS` | PASS | PASS | [native-smoke log](2026-12-21-m2-b-lifecycle/native-smoke-darwin-arm64.log) |
| `make native-probes` (pinned Spinel, macOS arm64) | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes log](2026-12-21-m2-b-lifecycle/native-probes-darwin-arm64.log) |
| CRuby 4.0.10 frozen-string-literal oracle (`lifecycle_test`) | entry PASS | `lifecycle: PASS` | PASS | [fsl lifecycle](2026-12-21-m2-b-lifecycle/cruby-4.0.10-fsl-lifecycle.log) |
| `make native-test` @ Linux x86-64 | required native leg | **NOT RUN** locally (no Linux host; per #21 the heavy `native.yml` legs are main-push/manual-dispatch only and were not dispatched for this PR) | NOT RUN | — |

Case coverage (all inside `test/session/lifecycle_test.rb`, executed on
CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10 FSL and the pinned Spinel build
above):

| Case group | Covered | Result |
| --- | --- | --- |
| Construction and bound | valid `server_info`/`instructions`; invalid server_info/instructions rejected `ArgumentError`; >1 MiB compact initialize result rejected before serving | PASS |
| Fresh admission | ping EmptyResult `{}` unchanged; bad ping params `-32602` exact ID; tools/list and tools/call admitted pre-init; unknown request and notification-only method with ID `-32601` exact IDs; premature/malformed initialized, id-less request, unknown notification and response-shaped frames silent and unchanged | PASS |
| Valid initialize and commit | `InitializePending` does not mutate state before commit; result protocolVersion `2025-11-25`, capabilities exactly `{"tools"=>{}}`, serverInfo/instructions; offered version; owned deep-frozen client info/capabilities unaffected by caller mutation; commit enters `initialize_accepted`; foreign/repeated commit rejected; failed write close never enters accepted | PASS |
| Unsupported offered version | offered `1999-01-01` accepted, result and negotiated version always `2025-11-25`, capabilities exactly tools | PASS |
| Invalid initialize | missing capabilities/clientInfo, null params, fractional progressToken -> `-32602` exact ID, fresh state and no captured client data | PASS |
| Initialize accepted / duplicate initialize | duplicate initialize with valid/invalid/null payloads -> `-32600` `Server already initialized` exact IDs (0, string, negative large integer), state and client info/capabilities unchanged; ping/tools admitted; invalid initialized notification silent unchanged; valid initialized -> ready; duplicate initialized silent | PASS |
| Ready admission | ping EmptyResult, tools/list and tools/call admitted; duplicate initialize `-32600` message exact; unknown/notification-only requests `-32601`; cancelled/id-less/response frames silent; state and client info unchanged | PASS |
| Close and isolation | close clears state/version/client data/pending; idempotent; cannot reopen; closed transitions return `Closed`; wrong outcome classes raise `ArgumentError`; two sessions never share state; new session starts fresh | PASS |
| Ownership | returned `client_info` and nested `client_capabilities` frozen (mutation raises `FrozenError`) | PASS |

## Compatibility and maintenance cost

The lifecycle is a self-contained `RubyMCP::Session` class with no new
dependency, no `eval`/metaprogramming/dynamic require, and no
runtime-specific branch. It reuses M1 `Payload` validators/builders,
`Envelope` error codes, `JSONCodec` for the initialize result size bound
and `Boundary.isolate_json` for owned client data rather than
duplicating protocol logic. No Spinel-specific workaround was needed.

## Bounded conclusion

CRuby 3.4.13 and 4.0.10 compatibility checks, the 4.0.10
frozen-string-literal oracle, and pinned-Spinel compile+execution on
macOS arm64 all pass for the M2-B lifecycle and its authored cases.
Linux x86-64 native execution is NOT RUN locally and remains unverified
for this change; it needs explicit maintainer disposition or a later
`native.yml` dispatch. Actual write/flush failure handling and wire
timing belong to the serving composition (#46) and M2 gate (#47); this
module exposes `commit_initialize` and `close` for that contract.
