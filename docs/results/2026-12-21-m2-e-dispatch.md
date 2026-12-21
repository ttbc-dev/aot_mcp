# Experiment result: M2-E registry-backed tool dispatch

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13 and CRuby 4.0.10
`--enable-frozen-string-literal` locally; **PASS** on pinned Spinel
`22e95820` (`master-22e95820`) for macOS arm64 locally; Linux x86-64
**NOT RUN** locally.

Issue: #44 — M2-E: Implement tools/list and tools/call dispatch with M1
validation. Delivers `RubyMCP::ToolDispatch`
(`lib/ruby_mcp/tool_dispatch.rb`, required from `lib/ruby_mcp.rb`)
connecting the sealed product `RubyMCP::ToolRegistry` to M1-H
`Protocol::Boundary` through a `Boundary::Handler` adapter, without
transport or lifecycle state. Contract notes are recorded in
[tool-dispatch.md](../tool-dispatch.md).

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0).
- Source: branch `issue-44-agent`; base `origin/main`
  `343fe8cb43f8c97942329ee15566684804fa35c6` (merge of PR #55);
  implementation commit
  `d7782e2c19be85ae683e8ffb03aa86dab2fdef15` (library, product tests
  and contract notes); verification and evidence rerun at merge commit
  `394cf8c79a330d486f4f9dfff3e35981b1ac5f6b`. This results document is
  documentation-only after that tested source revision.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m2-e-dispatch/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m2-e-dispatch/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m2-e-dispatch/spinel-version.txt).
- Inputs/contract: [protocol-core.md](../protocol-core.md) §§6–7 and §9
  (D-7/D-8/D-11), [protocol-payloads.md](../protocol-payloads.md),
  [protocol-boundary.md](../protocol-boundary.md),
  [server-contract.md](../server-contract.md) "Static registry and
  consumer boundary", and the merged M2-D registry
  ([tool_registry.rb](../../lib/ruby_mcp/tool_registry.rb)).
- Test provenance:
  [test/dispatch/tool_dispatch_test.rb](../../test/dispatch/tool_dispatch_test.rb)
  is a new authored product-contract entry exercising the real sealed
  registry through production `ToolDispatch` (plain-Ruby assertions, no
  test framework, Spinel compilable). It also uses the independently
  authored consumer handlers under
  [test/support/consumer_tools/](../../test/support/consumer_tools/). No
  third-party code, tests or fixtures were copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/dispatch/tool_dispatch_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green, 14 product entries | all green incl. 14 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m2-e-dispatch/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green, 14 product entries | all green incl. 14 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m2-e-dispatch/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel, macOS arm64) | every entry compiled+ran | 14/14 PASS; `tool_dispatch_test` compiled and ran natively | PASS | [native-test log](2026-12-21-m2-e-dispatch/native-test-darwin-arm64.log), [dispatch compile](2026-12-21-m2-e-dispatch/tool_dispatch_test.compile.log)/[run](2026-12-21-m2-e-dispatch/tool_dispatch_test.run.log) |
| `make native-smoke` (pinned Spinel, macOS arm64) | `smoke: PASS` | PASS | PASS | [native-smoke log](2026-12-21-m2-e-dispatch/native-smoke-darwin-arm64.log) |
| `make native-probes` (pinned Spinel, macOS arm64) | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes log](2026-12-21-m2-e-dispatch/native-probes-darwin-arm64.log) |
| CRuby 4.0.10 frozen-string-literal oracle (`tool_dispatch_test`) | entry PASS | `tool_dispatch: PASS` | PASS | [fsl dispatch](2026-12-21-m2-e-dispatch/cruby-4.0.10-fsl-dispatch.log) |
| `make native-test` @ Linux x86-64 | required native leg | **NOT RUN** locally (no Linux host; per #21 the heavy `native.yml` legs are main-push/manual-dispatch only and were not dispatched for this PR) | NOT RUN | — |

Case coverage (all inside `test/dispatch/tool_dispatch_test.rb`,
executed on CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10 FSL and the pinned
Spinel build above):

| Case group | Covered | Result |
| --- | --- | --- |
| Construction and adapter | unsealed/wrong-type registry and invalid server_info rejected `ArgumentError`; adapter subclasses `Boundary::Handler`; direct missing-handler invocation fails closed `HandlerContractError` | PASS |
| Empty registry and cursor policy | `tools/list` returns `{"tools"=>[]}` with no `nextCursor`; omitted/empty/unrecognized/unicode string cursors return the same page; `null` and non-string cursors `-32602` exact IDs | PASS |
| Multiple consumer tools | real registry with EchoTool/SumTool/ShoutTool preserves insertion order, validates as M1 ListToolsResult, exposes only Tool metadata (no handler/call/internal fields/class names); non-empty string cursor returns the same full page without nextCursor; calls reach each consumer handler through `call(arguments)` | PASS |
| `tools/call` params/arguments | valid arguments invoke once with frozen arguments; omitted arguments normalize to a fresh frozen `{}` per call; explicit null/array/string arguments, missing/non-string name, non-object/null params, task-augmented call, unknown/empty name all `-32602` with zero invocations | PASS |
| Schema/budget validation | wrong type/missing required/extra closed/minLength are in-band `isError:true` with pinned sanitized text and zero invocations; 105-deep argument budget exhaustion is sanitized `-32603 Internal error` with zero invocations | PASS |
| Result validation | structured success conforms to outputSchema; explicit `isError` tool error is in-band and exempt from outputSchema; output-schema mismatch, missing structuredContent, malformed content and non-JSON structuredContent are sanitized `-32603` and never serialized | PASS |
| Handler raise and recovery | raise maps in-band to `Tool execution failed` with no exception text/class on wire and one invocation; same dispatch serves subsequent successful call with exact empty-string ID, result/error exclusivity and no stray/retried invocations | PASS |

## Compatibility and maintenance cost

`ToolDispatch` is a thin registry-to-M1-H seam: it adds no protocol,
schema or error-mapping logic, no dependency, no `eval`/metaprogramming,
no dynamic require and no runtime-specific branch. It uses the public
`Boundary.handle_classified` seam (#51) and the merged `ToolRegistry`
(#43), passing registry metadata declarations into `Boundary::Surface`
(which revalidates and deep-isolates them) and a `Boundary::Handler`
adapter that calls the exact registered handler's fixed
`call(arguments)` interface once. No Spinel-specific workaround was
needed.

## Bounded conclusion

CRuby 3.4.13 and 4.0.10 compatibility checks, the 4.0.10
frozen-string-literal oracle, and pinned-Spinel compile+execution on
macOS arm64 all pass for registry-backed dispatch and its authored
cases. Linux x86-64 native execution is NOT RUN locally and remains
unverified for this change; it needs explicit maintainer disposition or
a later `native.yml` dispatch. Transport, lifecycle gating, request
tracking and server composition remain #45/#41/#42/#46.
