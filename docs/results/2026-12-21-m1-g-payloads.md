# Experiment result: M1-G — method payload and result contracts

Status: **PASS** on CRuby 4.0.10 and CRuby 3.4.13 (local); **PASS** on
pinned Spinel `22e95820` (`master-22e95820`) for macOS arm64 locally;
Linux x86-64 **NOT RUN** locally.

Issue: #29 — M1-G: Implement MCP 2025-11-25 method payload and result
contracts. Delivers `lib/ruby_mcp/protocol/payload.rb`
(`RubyMCP::Protocol::Payload`) — transport-independent validators and
builders for `initialize`, `notifications/initialized`, `ping`/empty
result, `tools/list`, `tools/call`, `notifications/cancelled`, Tool
metadata, and `CallToolResult`, implementing docs/protocol-core.md
§6–§7 on top of the M1-D envelope and M1-E schema declaration
boundaries. Shape validation only: no lifecycle, registry, transport,
cursor state, handler invocation, or schema instance evaluation.

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0).
- Source: branch `issue-29-agent` (base `origin/main` `974692d`; head
  SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m1-g-payloads/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m1-g-payloads/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m1-g-payloads/spinel-version.txt).
- Contract surface (authored before implementation, per
  docs/protocol-core.md §6/§7 and the pinned schema.ts `f440e1ea`):
  `Protocol::Payload` outcomes `InvalidParams` (→ `-32602`),
  `InvalidResult` (→ `-32603`, D-8), `Unsupported` (valid-but-outside-
  subset), `UnsupportedMethod` (→ `-32601`), `MethodContract` (request
  vs notification kind, lookup only), plus typed frozen payload objects
  (`InitializeParams`, `InitializeResult`, `InitializedParams`,
  `CancelledParams`, `PingParams`, `EmptyResult`, `ListToolsParams`,
  `ListToolsResult`, `ToolMetadata`, `CallToolParams`, `CallToolResult`,
  `Implementation`, `Icon`, `Annotations`, `ToolAnnotations`,
  `TextContent`). Supported subset and example fixtures are documented
  in [docs/protocol-payloads.md](../protocol-payloads.md).
- Test provenance: [test/protocol/payload_test.rb](../../test/protocol/payload_test.rb)
  and [test/protocol/tool_metadata_test.rb](../../test/protocol/tool_metadata_test.rb)
  are new product-contract entries re-deriving the authored pinned
  cases as literal assertions (paths and outcome classes asserted, never
  `inspect`). They do not re-run M0 probe code.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | all green incl. 7 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m1-g-payloads/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m1-g-payloads/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel) | every entry compiled+ran | 7/7 PASS — `payload_test.rb` and `tool_metadata_test.rb` compiled and ran natively | PASS | [native-test-darwin-arm64.log](2026-12-21-m1-g-payloads/native-test-darwin-arm64.log), [payload compile](2026-12-21-m1-g-payloads/payload_test.compile.log)/[run](2026-12-21-m1-g-payloads/payload_test.run.log), [tool_metadata compile](2026-12-21-m1-g-payloads/tool_metadata_test.compile.log)/[run](2026-12-21-m1-g-payloads/tool_metadata_test.run.log) |
| `make native-smoke` | `smoke: PASS` | PASS | PASS | [native-smoke-darwin-arm64.log](2026-12-21-m1-g-payloads/native-smoke-darwin-arm64.log) |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes-darwin-arm64.log](2026-12-21-m1-g-payloads/native-probes-darwin-arm64.log) |
| `make native-test` @ Linux x86-64 | required native leg | **NOT RUN** locally (no Linux host) | NOT RUN | — |

Case coverage (all inside the two product test entries, executed on
CRuby 4.0.10, CRuby 3.4.13, and the pinned Spinel build above):

| Case group | Covered | Result |
| --- | --- | --- |
| Outcomes | `InvalidParams` / `InvalidResult` / `Unsupported` / `UnsupportedMethod` distinct classes with deterministic path + reason; non-object params, missing result member, unknown method | PASS |
| initialize params (pc-init-valid, pc-init-missing-fields, D-6) | full valid params with every known client capability (`roots`, `sampling`, `elicitation`, `experimental`, `tasks`) plus unknown capability/extension tolerance; required `protocolVersion`/`capabilities`/`clientInfo`; malformed capabilities (wrong subfield types, non-object experimental values), malformed clientInfo/icon; `_meta` object + typed `progressToken`; `pc-init-version-negotiate` request version preserved without negotiation | PASS |
| initialize result (D-9, D-12) | builder emits `protocolVersion:"2025-11-25"`, `capabilities:{"tools":{}}`, validated `serverInfo`, optional `instructions`/`_meta`, omits absent optionals, accepts a validated Implementation; validator rejects other version string (`Unsupported`), non-string version, unsupported server capabilities (`logging`, `tools.listChanged`, `resources`), missing/non-object tools capability, missing/invalid serverInfo, non-string instructions, non-object `_meta`; unknown result member tolerated; codec round-trip | PASS |
| notifications / ping / tools/list shapes | `notifications/initialized` absent/object/`_meta`/unknown member; `notifications/cancelled` `requestId` string-or-integer (float/null rejected), `reason` string, params required, unknown member tolerated; ping params optional + typed `progressToken`; `EmptyResult` `{}` + optional `_meta` + unknown member; tools/list params optional cursor (`null`/number invalid), `_meta`, unknown member; tools/list result required tools array, optional `nextCursor` string, unknown member, nested tool failure propagation, builder never emits `nextCursor` | PASS |
| tools/call params (pc-call-malformed, D-11) | object params + string `name` required (empty name well-formed); missing vs explicit-null arguments (`arguments_present?`, `invocation_arguments` fresh `{}` only when absent); non-object/array/string/non-string-key arguments rejected; `_meta`/`progressToken`; `task` object + finite-number `ttl`; unknown params member tolerated | PASS |
| Tool metadata | minimal/full tool (name, title, description, inputSchema, outputSchema, all 5 annotation hints incl. explicit false, icons, `execution.taskSupport:"forbidden"`, `_meta`) through `validate_tool` and `build_tool`; name 1–128 chars `[A-Za-z0-9_.-]` boundaries (1/128 accepted, 129/empty/space/slash/non-ASCII rejected); schema declarations through M1-E `declare_tool_root` (missing/null/non-object/non-object-root/malformed keyword → `InvalidResult`; unsupported keyword/dialect → `Unsupported`; optional outputSchema); unknown Tool/ToolAnnotations/ToolExecution members rejected explicitly; `taskSupport` optional/required → `Unsupported`, invalid enum/non-string → `InvalidResult`; `_meta`; input immutability and deep-frozen schema copy; codec round-trip | PASS |
| CallToolResult | empty and multiple text content; text annotations (audience/priority 0..1/lastModified) + `_meta`; unsupported variants image/audio/resource_link/resource → `Unsupported`; missing/non-string/unknown `type`, missing/non-string `text`, non-object block → `InvalidResult`; unknown text-block/annotation members → `Unsupported`; `structuredContent` object accepted, `null`/non-object rejected; `isError` true/false accepted (explicit false preserved), `null`/non-string rejected; unknown top-level result member tolerated; builder with raw blocks and validated TextContent objects; codec round-trip | PASS |
| Method contract lookup | supported requests (`initialize`, `ping`, `tools/list`, `tools/call`), notification-only (`notifications/initialized`, `notifications/cancelled`), unsupported names (`resources/list`, `prompts/list`, `logging/setLevel`, `notifications/progress`, `notifications/tools/list_changed`, `server/discover`), non-string/empty name → `UnsupportedMethod` | PASS |
| Domain admission | `==` spoof, Hash/Array/String subclasses, hiding Hash subclass (`key?`/`[]` override), `is_a?` spoof, `BasicObject` descendant, Symbol key/value, non-finite numbers (`NaN`/`Infinity`), boolean-as-number, binary/invalid-UTF-8 strings all rejected deterministically | PASS |
| Immutability | validated payload objects/strings/arrays/hashes frozen; caller input unfrozen and unmutated; top-level caller mutation cannot reach validated payloads; `to_h` string keys and codec round-trip | PASS |

## Compatibility and maintenance cost

- Zero new runtime dependencies. One new library file
  (`protocol/payload.rb`), one require line in `protocol.rb`, two
  product test entries, one documentation page.
- Mirrors the M1-E domain-admission pattern (exact-class JSON domain,
  bound base-class probes) because the same Spinel/CRuby spoofing
  concerns apply; no metaprogramming, no eval, no dynamic require, no
  regex, no engine forks. All helpers compiled without warnings at the
  pinned Spinel.
- Recorded SDK interop notes (pinned Ruby SDK `87cb94cc`, legacy mode):
  initialize validation matches the SDK's required set
  (`protocolVersion`/`capabilities`/`clientInfo`) and adds typed checks
  for known capability subfields while tolerating unknown capabilities;
  `CallToolResult` is always validated (the SDK's
  `validate_tool_call_results` defaults off — recorded disagreement
  D-8), and handler-error channel mapping stays M1-H's (D-7).
- M0 slice differences carried forward as contract decisions, not
  regressions: strict `initialize` required fields (D-6), single-version
  result (D-12), `ping` payload `{}` (D-9; serving is M2).

## Bounded conclusion

Proven: `Protocol::Payload` validates and builds the pinned M1 method
payload and result shapes with stable outcome classes, paths, and
reasons on both supported CRuby series and the pinned native build
(macOS arm64); it is shape validation only, with schema instance
evaluation, lifecycle, registry, transport, and serving explicitly left
to M1-F/M1-H/M2. Remaining unverified: Linux x86-64 native execution
(local NOT RUN; covered by the required native CI leg on manual
dispatch) and the M1-H composition of these outcomes with M1-F instance
validation.
