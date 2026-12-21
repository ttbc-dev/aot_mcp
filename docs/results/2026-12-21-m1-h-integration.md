# Experiment result: M1-H — protocol-core composition, integration matrix and M2 hand-off

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, and pinned Spinel
`22e95820` (`master-22e95820`) — macOS arm64 locally, plus Linux
x86-64 and darwin-arm64 via manual dispatch (`workflow_dispatch` run
[50713747481](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50713747481)
on branch `issue-30-agent` at head `afa2dd6`; 10/10 PASS on both native
legs, 2 CRuby-only entries excluded). Earlier dispatches (`50687563568`
at head `fec79c9`, `50689394752` at head `abfd567`, `50691374650` at
head `de5404b`, `50693253088` at head `0ce24e4`, `50695495196` at head
`373bdcd`, `50699045218` at head `0da986e`, `50701529572` at head
`3a1afa1`, `50703869037` at head `8a9e707`, `50708511274` at head `12f49ce`)
passed identically; each was superseded by a post-review dispatch
because review findings changed `lib/` and `test/`.

Issue: #30 — M1-H: Integrate protocol-core contracts and gate the M2
hand-off. Delivers
`lib/ruby_mcp/protocol/boundary.rb` (`RubyMCP::Protocol::Boundary`)
composing M1-C codec, M1-D envelope, M1-G payload, M1-E declaration and
M1-F instance validation, the in-memory contract matrix
[test/protocol/boundary_test.rb](../../test/protocol/boundary_test.rb),
and the M2 hand-off contract
[docs/protocol-boundary.md](../../docs/protocol-boundary.md).

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Source: branch `issue-30-agent` (base `origin/main` `665d7d4`, merge
  of PR #39; head SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m1-h-integration/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m1-h-integration/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m1-h-integration/spinel-version.txt).
- Contract surface: `Boundary.handle_text` / `Boundary.handle_value`
  returning `Reply` or `Silence`, with `Boundary::Surface` (validated
  server view) and `Boundary::Handler` (invocation contract). Channel
  mapping and the M1-H policy choices (P-1..P-9) are pinned in
  [docs/protocol-boundary.md](../../docs/protocol-boundary.md).
- Test provenance:
  [test/protocol/boundary_test.rb](../../test/protocol/boundary_test.rb)
  is a new product-contract entry with independently authored literal
  expectations derived from docs/protocol-core.md §§1–7, §9, §10 and the
  pinned spec/schema `f440e1ea`. The consumer side is a test-only
  fixture (statically declared `echo`/`status`/`lookup` tools with
  authored JSON Schemas and synthetic arguments/results, plus an
  invocation-counting handler); no production registry, dispatch,
  transport or session state is involved. No third-party code, tests or
  fixtures were copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/protocol/boundary_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | all green incl. 10 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m1-h-integration/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green incl. 10 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m1-h-integration/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel, darwin-arm64) | every entry compiled+ran | 10/10 PASS — `boundary_test.rb` compiled and ran natively, no warnings | PASS | [native-test-darwin-arm64.log](2026-12-21-m1-h-integration/native-test-darwin-arm64.log), [boundary compile](2026-12-21-m1-h-integration/native-test/protocol/boundary_test.compile.log)/[run](2026-12-21-m1-h-integration/native-test/protocol/boundary_test.run.log) logs |
| `make native-smoke` | `smoke: PASS` | PASS | PASS | [native-smoke-darwin-arm64.log](2026-12-21-m1-h-integration/native-smoke-darwin-arm64.log) |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes-darwin-arm64.log](2026-12-21-m1-h-integration/native-probes-darwin-arm64.log) |
| CRuby 4.0.10 `--enable-frozen-string-literal` (Spinel semantic oracle) | `boundary: PASS` | PASS | PASS | [cruby-4.0.10-fsl-boundary.log](2026-12-21-m1-h-integration/cruby-4.0.10-fsl-boundary.log) |
| `make native-test` @ Linux x86-64 (dispatched run) | every entry compiled+ran at the dispatched head `afa2dd6` | `workflow_dispatch` run 50713747481, `blacksmith-2vcpu-ubuntu-2404` leg — 10/10 PASS, gcc 13.3.0, 2 CRuby-only excluded | PASS @ `afa2dd6` | [native-test.log](2026-12-21-m1-h-integration/linux-x86_64-ci/native-test.log), [boundary compile](2026-12-21-m1-h-integration/linux-x86_64-ci/native-test/protocol/boundary_test.compile.log)/[run](2026-12-21-m1-h-integration/linux-x86_64-ci/native-test/protocol/boundary_test.run.log) logs, [provenance](2026-12-21-m1-h-integration/linux-x86_64-ci/README.md) |
| `make native-test` @ darwin-arm64 (dispatched run) | every entry compiled+ran at the dispatched head `afa2dd6` | same run 50713747481, `blacksmith-6vcpu-macos-15` leg — 10/10 PASS, 2 CRuby-only excluded | PASS @ `afa2dd6` | [native-test.log](2026-12-21-m1-h-integration/darwin-arm64-ci/native-test.log), [boundary compile](2026-12-21-m1-h-integration/darwin-arm64-ci/native-test/protocol/boundary_test.compile.log)/[run](2026-12-21-m1-h-integration/darwin-arm64-ci/native-test/protocol/boundary_test.run.log) logs, [provenance](2026-12-21-m1-h-integration/darwin-arm64-ci/README.md) |
| M0 dist-verify + toolchain repros in the dispatched run (both legs) | no regression | `dist-verify: PASS` (battery + packaged SDK smoke) and `toolchain repros: 0 fault/unexpected verdict(s)` on both legs | PASS | [linux dist-verify](2026-12-21-m1-h-integration/linux-x86_64-ci/dist-verify.log), [linux repros](2026-12-21-m1-h-integration/linux-x86_64-ci/toolchain-repros.log), [darwin dist-verify](2026-12-21-m1-h-integration/darwin-arm64-ci/dist-verify.log), [darwin repros](2026-12-21-m1-h-integration/darwin-arm64-ci/toolchain-repros.log) |
| External `json_schemer` oracle | optional CRuby-only cross-check | gem absent in the pinned runtimes; not a dependency; authored expectations used | NOT RUN | (no oracle artifact; recorded here) |
| M0 gates (`make check` probes, `native-probes`, `native-smoke`) | no regression | all PASS on both runtimes | PASS | the logs above |
| CRuby-only Array/class-override spoof regression | `boundary_surface_spoof: PASS` on both supported CRuby series | PASS | PASS | [cruby-only-boundary-surface-spoof.log](2026-12-21-m1-h-integration/cruby-only-boundary-surface-spoof.log), [test/cruby_only/boundary_surface_spoof_test.rb](../../test/cruby_only/boundary_surface_spoof_test.rb) |

Case coverage (`boundary_test.rb`, executed on all runtimes):

| Case group | Contract coverage | Result |
| --- | --- | --- |
| Valid method matrix | `initialize` (`pc-init-valid`, `pc-init-version-negotiate`, `pc-init-missing-fields`, params null), `ping` (`pc-req-ping`, params null, bad `progressToken`), `tools/list` (full page, no `nextCursor`, cursor tolerated/shape-checked), `tools/call` (`echo` with arguments, `status` with absent arguments normalized to `{}` at the invocation boundary, `arguments: null` → `-32602`, `lookup` with conforming `structuredContent`, task-augmented `params.task` (object, empty object, non-object, `null`) → `-32602` explicit rejection per P-9, handler never invoked) | PASS |
| Ids | `pc-id-echo`/`pc-id-format`/`pc-id-magnitude`: string/integer ids (`"req-0"`, `0`, `-3`, `""`, `"日本語-ok"`, `9007199254740993`) echoed byte-exact; invalid id → `-32600` without `id` member (never `null`) | PASS |
| Error classes | invalid JSON / invalid UTF-8 → `-32700`; `{}`/non-object/array/`jsonrpc:1.0`/float id/null id/both response+method members/`rpc.` prefix/non-string method → `-32600`; unknown method and notification-only method with id → `-32601` (D-4); params non-object, missing `name`, non-string `name`, unregistered/empty tool name → `-32602`; tool-result channels → `-32603` | PASS |
| Silence | notifications (`initialized`, `cancelled`, unknown method, id-less request method not dispatched per D-3) and inbound responses (well-formed and malformed, D-2) always yield `Silence`; notification-shaped envelope failure → `-32600` without id (`pc-sil-notify-invalid`); notification payload failures (float/nested `requestId`, non-object `_meta`, array `progressToken`) dropped silently and fail-closed (P-1) | PASS |
| `tools/call` channels | schema-invalid argument values (wrong type, missing required, closed extra property, `minLength`, `maximum`, array item type) → in-band `isError: true` with deterministic text, handler never invoked (`pc-call-schema-invalid`, D-11); handler raise → in-band `isError: true` fixed text, secret marker/class never on the wire (`pc-call-handler-error`, D-7); invalid/unsupported/non-conforming handler results (`content` non-array, `image` block, non-boolean `isError`, `structuredContent` violating `outputSchema`, missing `structuredContent` with declared `outputSchema`) → `-32603` sanitized, never serialized (`pc-call-bad-result`, D-8); `isError` results exempt from `outputSchema` (P-4); typed `Payload::CallToolResult` handler results accepted | PASS |
| Schema gate | unsupported keyword, unsupported dialect, malformed schema, non-object root, missing `inputSchema`; unsupported keyword, malformed, non-object root and `null` `outputSchema`; unsupported `execution.taskSupport`; duplicate tool names; non-`Handler` handler incl. an `is_a?`-spoofing object and a duck-typed `#invoke` object; invalid `server_info`/`instructions`; non-Array tools → `ArgumentError` at `Surface` construction; `tools/list` output revalidates through M1-G | PASS |
| Bounds / internal failure | over-bound handler result (nested beyond the codec depth bound) → `-32603` sanitized (P-8); argument evaluation over the M1-F instance depth bound → `-32603`, handler never invoked (P-2); forged result whose `to_h` raises → `-32603` sanitized; recovery: valid frames before and after errors, only the valid call reaches the handler; identical frame yields identical outcome (stateless) | PASS |
| Ownership | caller frame/arguments unmutated; outcomes and surface frozen; absent arguments give a distinct fresh frozen `{}` per call (asserted with object identity and successful results, not only `@seen`); the handler receives a deeply frozen module-owned copy of the admitted argument tree (in-place mutation at top level or nested raises `FrozenError`, caller frame unchanged at every depth; a propagated `FrozenError` becomes the sanitized in-band `isError` result); an unimplemented handler (`Boundary::Handler` without `#invoke`) maps in-band via `HandlerContractError` (a `StandardError`) and never escapes the boundary | PASS |
| Error-oracle negative cases | wrong code (each class keeps its pinned code; known method bad params is `-32602` not `-32601`); missing/changed id (echoed or absent, never null); result+error never coexist; wrong channel (argument values in-band, params shape out-of-band); invalid schema never silently accepted; notification never yields a reply | PASS |
| Divergence classification | D-1/D-7/D-8/D-10 recorded SDK disagreements restated, not adopted; language oracle (CRuby 4.0.10 +fsl, 3.4.13, 4.0.10, pinned Spinel) identical, nothing normalized or skipped; external oracle NOT RUN | PASS |

## Review findings closed

The independent manifest review (pi, packet-only) ran three rounds and
returned five findings; the PR's shadow review (coding-worker-shadow-review
bot) added findings across subsequent rounds. All are closed with a
recorded scenario and a regression case (the findings ledger is
agent-side, not tracked):

| Finding | Severity | Resolution |
| --- | --- | --- |
| FIND-001 evidence provenance: dispatched native evidence head vs reviewed head | medium | The first dispatch (`50687563568`, head `fec79c9`) had only docs/evidence commits after it (`git diff fec79c9..524f8dc -- lib/ test/` empty). Each review round that changed `lib/` or `test/` was followed by a fresh `native.yml` dispatch (`abfd567` run `50689394752`; `de5404b` run `50691374650`; `0ce24e4` run `50693253088`; `373bdcd` run `50695495196`; `0da986e` run `50699045218`; `3a1afa1` run `50701529572`; `8a9e707` run `50703869037`; `12f49ce` run `50708511274`; `afa2dd6` run `50713747481`), re-harvested into this document's evidence directory. |
| FIND-002 INV-010 coverage gap: handler mutation of provided arguments | low | Added regression cases: provided arguments are the frozen module copy (`FrozenError` on in-place mutation, caller frame unchanged) and a propagated `FrozenError` becomes the sanitized in-band `isError` result. |
| FIND-003 fail-closed asymmetry in `handle_notification` | low | `handle_notification` now wraps notification validation in `rescue StandardError` → `Silence`; P-1 updated. Injection of a raising validator is not testable without stubbing, so the guard is covered by code review plus the silent invalid-payload cases. |
| FIND-004 (round 2) `outputSchema` gate not covered at `Surface` | low | Added `Surface` rejection cases for unsupported-keyword, malformed, non-object-root and `null` `outputSchema` (the M1-E gate already covered it; now regression-covered at the boundary). Round 2 also prompted pinning P-9 (task-augmented `tools/call` rejected explicitly). |
| FIND-005 (round 3) manifest/docs drift: P-9 and finding count stale | low | Manifest and this document updated to P-1..P-9 and five findings; added the `task: null` params-shape case and the P-8 guard location (`result_reply` rescuing `result_envelope`'s eager encodability check) to `docs/protocol-boundary.md`. |
| FIND-006 (shadow review) results doc still said P-1..P-8 in one place | low | Fixed the remaining `P-1..P-8` reference in this document. |
| FIND-007 (shadow review) caller-frame isolation only top-level | high (bot) → fixed | The handler now receives a deeply frozen module-owned copy of the admitted argument tree (`Boundary.isolate_json`), so in-place mutation at any depth raises `FrozenError` and cannot touch the caller's frame; nested-isolation regression cases added. |
| FIND-008 (shadow review round 2) P-6 has no fixture case | low | `docs/protocol-boundary.md` now states that every reachable choice has a fixture and P-6 is a fail-loud guard covered by code review. |
| FIND-009 (shadow review round 2) unimplemented handler escapes as `NotImplementedError` | high (bot) → fixed | The default `Handler#invoke` now raises `Boundary::HandlerContractError < StandardError`, so the D-7 in-band rescue catches it; regression case added (bare `Boundary::Handler`, sanitized `isError`, internal text not on the wire). |
| FIND-010 (shadow review round 2) absent-arguments test was stale | high (bot) → fixed | The test now asserts both calls return successful results, the handler sees `{}` each call, the fresh `{}` is frozen (`FrozenError` on mutation), and each call receives a distinct object. |
| FIND-024 (shadow review round 9) CRuby-only excluded count stale (1 vs 2) | low | All counts corrected to "2 CRuby-only entries excluded" (`validator_identity_test.rb` + `boundary_surface_spoof_test.rb`). |
| FIND-025 (shadow review round 9) `reply_id` echoed the caller's String object | high (bot) → fixed | `reply_id` validates with bound `String#encoding`/`valid_encoding?` and returns a module-owned plain frozen `String.new(id)` copy, so a caller String with singleton `encoding`/`is_a?` can never reach the Envelope builders or codec; CRuby-only regression added (singleton `encoding` id is echoed from a plain copy). |
| FIND-026 (shadow review round 9) `guard_container` used overridable `#equal?` | high (bot) → fixed | Cycle detection now binds `Object#equal?` on the ancestor container (same pattern as `Schema::Validator.enter_container`), so a plain Hash/Array with a singleton `equal?` cannot spoof cycle detection; CRuby-only regression added (nested Hash with singleton `equal?` is still served). |
| FIND-027 (shadow review round 10) Surface `tools` member type misdocumented | low (bot) → fixed | `docs/protocol-boundary.md` now states `Surface#tools` is a frozen Array of validated `Payload::ToolMetadata` objects (`#name`/`#input_schema`/`#meta` accessors), not the declaration Hashes the constructor accepts — the type the M2 hand-off consumer actually receives. |
| FIND-028 (shadow review round 10) stale `isolate_arguments` name in a code comment | low (bot) → fixed | The comment in `handle_tools_call` now names `Boundary.isolate_json` (the same stale name was previously corrected in this ledger as FIND-017; no references to `isolate_arguments` remain). |
| FIND-029 (shadow review round 10) `isolate_json` silently collapsed object keys | medium (bot) → fixed | `isolate_json` now counts iterated pairs and raises `NonJsonValue` when the plain-Hash copy shrinks (a `compare_by_identity` Hash can carry string-equal-but-distinct keys no decoded JSON object can contain — same admission rule as M1-E's `copy_json_value`; a plain Hash cannot hold them because String keys are duplicated+frozen at insertion); a collapsing nested handler-result/tool `_meta` becomes sanitized `-32603`/`ArgumentError` instead of silently losing members. CRuby-only regressions added (collapsing `compare_by_identity` result → `-32603`; collapsing tool `_meta` → `ArgumentError`; unique-key `compare_by_identity` normalized and served). |
| FIND-023 (shadow review round 8) `isolate_json` had no cycle/depth guard | high (bot) → fixed | `isolate_json` now tracks the container path by identity and enforces `MAX_ISOLATE_DEPTH = 256` (matching M1-E's JSON depth bound so a legitimately deep schema is not rejected); a cyclic or over-deep handler result (`_meta`/`structuredContent`) becomes sanitized `-32603` instead of an uncaught `SystemStackError`, and a cyclic tool declaration `_meta` is rejected at `Surface` construction with `ArgumentError`. Regression cases added (cyclic `_meta`, cyclic `structuredContent`, 300-deep `_meta`, cyclic tool `_meta`). |
| FIND-022 (shadow review round 7) `Surface` tool `_meta` was only shallow-copied | data (bot) → fixed | `Surface` re-validates a deep-frozen module-owned copy of each tool (`Payload.validate_tool(Boundary.isolate_json(outcome.to_h))`), so mutating a nested `_meta` value or nested `inputSchema` property in the caller's declaration after `Surface.new` cannot change later `tools/list` replies; regression case added (request 51). |
| FIND-021 (shadow review round 7) stale results-doc details (`ancestors` workaround, counts) | low | FIND-011 row and the Compatibility section now describe the final bound `Kernel#is_a?` check and the remaining Spinel workarounds; counts no longer claim a fixed round total. |
| FIND-014 (shadow review round 5) `Surface` handler gate dispatched `ancestors`/`==` on the candidate class | high (bot) → fixed | `handler_contract?` now uses bound `Kernel#is_a?` against the literal `Handler` class (no dispatch on the candidate or its class); a class with singleton `ancestors`/`==` is rejected (CRuby-only regression `test/cruby_only/boundary_surface_spoof_test.rb`, because a singleton `==` override in a product test file trips Spinel's whole-program `Class#==` inference, the same limitation recorded for M1-F). |
| FIND-015 (shadow review round 5) `Surface` read the caller Array via `length`/`[]` | high (bot) → fixed | `Surface` now reads `tools` through bound `Array#each` into a module-owned list before validation, so singleton `length`/`[]`/`each` overrides can neither hide a bad tool nor substitute fake entries (CRuby-only regression, Spinel refuses singleton methods on an Array receiver). |
| FIND-016 (shadow review round 6) results doc claimed every P-1..P-9 choice has a fixture | low | Wording aligned with `docs/protocol-boundary.md`: every reachable choice has a fixture; P-6 is a fail-loud guard covered by code review. |
| FIND-017 (shadow review round 6) stale findings-section intro and `isolate_arguments` name | low | Intro no longer says "five findings over three rounds"; FIND-007 now names `Boundary.isolate_json`. |
| FIND-018 (shadow review round 6) `isolate_json` passed nested subclasses through | data (bot) → fixed | `isolate_json` now raises `Boundary::NonJsonValue` on any non-exact-class value (Hash/Array/String subclasses, non-finite floats, non-encodable strings, arbitrary objects); a handler result containing one becomes `-32603` sanitized and is never serialized. Regression cases added (nested Hash/String/Array subclass results, request 49). |
| FIND-019 (shadow review round 6) malformed `Implementation` object raised inside `Surface.new` | high (bot) → fixed | `Surface.new` wraps `Payload.build_initialize_result` in a rescue and raises `ArgumentError` for any malformed `server_info`/`instructions` (e.g. `Implementation` with non-string name or non-Array icons). Regression cases added. |
| FIND-020 (shadow review round 6) absent-arguments distinctness used `object_id` without retaining refs | high (bot) → fixed | The handler now retains the argument objects and distinctness is asserted with `equal?` on the retained references (no GC `object_id` reuse flake). |
| FIND-012 (shadow review round 4) handler results shared after Reply construction | data (bot) → fixed | `Reply#initialize` now takes a deep-frozen module-owned copy of the envelope (`Boundary.isolate_json`), so a handler retaining and mutating its returned Hash (top level or nested `structuredContent`/`_meta`) cannot change a built reply; regression case added (retained result mutated after the call, `Reply#json` unchanged, nested envelope values frozen). |
| FIND-013 (shadow review round 4) unencodable request id escaped as CodecError | high (bot) → fixed | `Boundary.reply_id` only echoes an Integer or an encodable String; an unencodable `id` (e.g. ASCII-8BIT String through `handle_value`) yields `-32600` with the `id` member absent, and error/result reply builders can no longer raise while echoing an id. Regression cases added (ASCII-8BIT id on ping, tools/call and invalid envelope; US-ASCII id still echoed). |
| FIND-011 (shadow review round 3) `Surface` handler gate used overridable `is_a?` | high (bot) → fixed | `Surface` no longer dispatches on the candidate: the handler contract is checked with bound `Kernel#is_a?` against the literal `Handler` class (superseding the intermediate `Kernel#class` + `ancestors` check, see FIND-014); an object overriding `is_a?`/`kind_of?` and a duck-typed `#invoke` object are rejected, while real `Handler` subclasses (including two levels down) are accepted. |

## Compatibility and maintenance cost

- Zero new runtime dependencies; no metaprogramming, eval, dynamic
  requires, or reflection-driven dispatch in `lib/` (`Boundary` uses the
  same bound `Kernel#class` probe as M1-E/M1-F and a literal-class
  `rescue StandardError`).
- The boundary owns composition and channel mapping only; every shape,
  schema and envelope decision stays in its M1 module (composition map
  in [docs/protocol-boundary.md](../../docs/protocol-boundary.md)).
- M1-H pins nine open channel choices (P-1..P-9) with rationale; every
  reachable choice has an authored fixture case, and P-6 is a fail-loud
  guard no current params validator can trigger (covered by code review,
  not a fixture). They are the only new policy surface and are recorded
  in protocol-core.md and protocol-boundary.md.
- The `Surface` tool lookup is a linear name scan with eager
  validation at construction; M2 replaces the seam's data source with
  its registry without touching the boundary.
- The compiled native test emits no Spinel warnings at `22e95820`.
- Spinel workarounds kept local and annotated: `Surface#handler_contract?`
  uses bound `Kernel#is_a?` against the literal `Handler` class (the
  earlier bound `Module#ancestors` probe raised `TypeError` on a Class
  receiver at `22e95820` and was removed). A class-level singleton `==`
  override in a product test file trips Spinel's whole-program
  `Class#==` inference, and Spinel refuses singleton methods on an Array
  receiver — the class-override and Array-override regressions therefore
  live in `test/cruby_only/boundary_surface_spoof_test.rb`.

## Bounded conclusion

M1-H proves the M1 library components compose across the protocol
boundary in memory: valid `initialize`/`ping`/`tools/list`/`tools/call`
payloads and results, exact ids, the full error-class separation
(`-32700`/`-32600`/`-32601`/`-32602`/`-32603`/in-band `isError`),
notification and inbound-response silence, unsupported/malformed schema
rejection at the surface, argument `inputSchema` and declared
`outputSchema` enforcement, handler-error and invalid-result policies,
sanitization, bounds, recovery and statelessness — on CRuby 3.4.13,
CRuby 4.0.10, the CRuby 4.0.10 frozen-string-literal oracle and the
pinned Spinel compiler (macOS arm64 locally; Linux x86-64 and
darwin-arm64 legs are harvested from the dispatched `native.yml` run
recorded in the Observations table).

Not proven here (named, not hidden): no runnable MCP server, stdio
transport, lifecycle state, registry/dispatch or real-client session
(M2/M3); no local Linux x86-64 host (dispatch artifact only); no
external `json_schemer` oracle run (gem absent, not a dependency); the
pinned SDK server behavior is not executed, so D-7/D-8/D-10 remain
recorded decisions rather than runtime parity claims.
