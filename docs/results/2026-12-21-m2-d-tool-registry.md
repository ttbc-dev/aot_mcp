# Result: M2-D static tool registry and metadata isolation

Status: **PASS** on macOS arm64 for CRuby 3.4.13, CRuby 4.0.10, the
CRuby 4.0.10 frozen-string-literal language oracle, and the pinned
Spinel `22e95820`; Linux x86-64 **NOT RUN** locally.

Issue: #43 — M2-D: Implement static tool registry and metadata isolation.
Verified source revision: `fb3e86b259b86c1c1168ba79f82a60d1a347a745`
(library and product tests after closing the manifest-review and shadow
review findings); this results document and its evidence files are
committed after that revision.

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin arm64).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby 4.0.10 (development/check pin), CRuby 3.4.13 (minimum supported
  series), Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`~/.local/spinel-master-22e95820/bin/spinel`). No pin change.
- Protocol contract: MCP 2025-11-25 at `f440e1ea`; M2-A contract
  [docs/server-contract.md](../server-contract.md) (PR #50 at base
  `0b20257`); M1 interfaces from merged PR #48.
- Fixtures: authored product tests
  [test/registry/tool_registry_test.rb](../../test/registry/tool_registry_test.rb)
  and
  [test/registry/consumer_handlers_test.rb](../../test/registry/consumer_handlers_test.rb),
  with three independently authored consumer handler classes under
  [test/support/consumer_tools/](../../test/support/consumer_tools/).
  No third-party code or fixtures reused.
- Exact commands (run from the worktree at the verified revision):

```sh
RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  ruby tools/check.rb
RUBY=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby \
  ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  $HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby tools/product_test.rb
ruby tools/native_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `ruby tools/check.rb` (CRuby 4.0.10) | all green | all green; 12/12 product test entries PASS | PASS | [check-cruby-4.0.10.txt](2026-12-21-m2-d-tool-registry/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` (CRuby 3.4.13) | all green | all green; 12/12 product test entries PASS | PASS | [check-cruby-3.4.13.txt](2026-12-21-m2-d-tool-registry/check-cruby-3.4.13.txt) |
| Product tests, CRuby 4.0.10 frozen-string-literal oracle | 12/12 PASS | 12/12 PASS | PASS | [product-tests-cruby-4.0.10-frozen-oracle.txt](2026-12-21-m2-d-tool-registry/product-tests-cruby-4.0.10-frozen-oracle.txt) |
| Native product tests, pinned Spinel `22e95820`, macOS arm64 | 12/12 PASS | 12/12 PASS | PASS | [native-product-tests-macos-arm64.txt](2026-12-21-m2-d-tool-registry/native-product-tests-macos-arm64.txt) |
| Native `tool_registry_test` | PASS | `tool_registry: PASS` | PASS | [tool_registry_test.native.run.log](2026-12-21-m2-d-tool-registry/tool_registry_test.native.run.log), [compile log](2026-12-21-m2-d-tool-registry/tool_registry_test.native.compile.log) |
| Native `consumer_handlers_test` | PASS | `consumer_handlers: PASS` | PASS | [consumer_handlers_test.native.run.log](2026-12-21-m2-d-tool-registry/consumer_handlers_test.native.run.log), [compile log](2026-12-21-m2-d-tool-registry/consumer_handlers_test.native.compile.log) |
| CRuby `tool_registry_test` | PASS | `tool_registry: PASS` | PASS | [tool_registry_test.cruby.log](2026-12-21-m2-d-tool-registry/tool_registry_test.cruby.log) |
| CRuby `consumer_handlers_test` | PASS | `consumer_handlers: PASS` | PASS | [consumer_handlers_test.cruby.log](2026-12-21-m2-d-tool-registry/consumer_handlers_test.cruby.log) |
| Linux x86-64 CRuby and native legs | PASS | not executed on this host | NOT RUN | — |

Per-case coverage in the two new product test entries (each case is an
authored assertion in the tracked test files; a failing assertion exits
nonzero and never prints the sentinel):

| Case | CRuby 3.4.13 / 4.0.10 / oracle | Spinel `22e95820` (macOS arm64) |
| --- | --- | --- |
| Valid multiple tools, optional outputSchema, full metadata | PASS | PASS |
| tools/list conforms to M1 ListToolsResult, no nextCursor, no handler/internal leakage | PASS | PASS |
| Invalid names (empty, >128, space, slash, non-ASCII, non-string, missing) | PASS | PASS |
| Invalid schema/metadata (missing/null/array/union inputSchema, malformed keyword, null/array outputSchema, bad annotation, non-JSON/cyclic `_meta`) | PASS | PASS |
| Unsupported schema/metadata (pattern, dialect, allOf, taskSupport optional, unknown tool/annotation member) | PASS | PASS |
| Atomic rejection leaves names, order, list and size unchanged | PASS | PASS |
| Invalid handlers (nil, no call, private call, respond_to spoof, exploding respond_to_missing, arity 0 or 2 required, keyword-only/required-keyword call signatures) | PASS | PASS |
| Optional/variadic/one-required-optional/optional-keyword call signatures accepted | PASS | PASS |
| Duplicate name rejected with stable order | PASS | PASS |
| Caller mutation of declaration isolated at every depth | PASS | PASS |
| Returned lookup/list metadata immutable at every depth | PASS | PASS |
| Empty registry lists `{"tools":[]}` and seals | PASS | PASS |
| Seal idempotent; post-seal registration raises and leaves unchanged | PASS | PASS |
| Lookup hit/miss, exact-case and non-string keys | PASS | PASS |
| 256 tools accepted; 257th rejected atomically | PASS | PASS |
| Exact 1 MiB compact list result admitted; one byte over rejected atomically | PASS | PASS |
| Three consumer handler classes registered/sealed and called through `call(arguments)` | PASS | PASS |
| Registry exposes no wire dispatch methods | PASS | PASS |

## Compatibility and maintenance cost

- The registry consumes M1 `Payload.validate_tool`,
  `Payload.build_list_tools_result` / `validate_list_tools_result`,
  `Schema::Definition` (through `Payload`), `Protocol::Boundary.isolate_json`
  and `Protocol::JSONCodec.encode`; no M1 shape/schema rule was
  re-implemented and no workaround was added for Spinel.
- The handler contract check uses bound `Kernel#public_methods` plus
  `public_method(:call).arity` (arity 1, -1, or -2) and
  `Method#parameters` to reject keyword-only or required-keyword
  signatures rather than `Kernel#respond_to?`; this rejects
  private/missing call methods and non-`call(arguments)` signatures under
  both runtimes (the pinned Spinel's `public_method` alone admits a
  private method, so the public-method inventory check is required).
  `Method#parameters` is used locally only for this handler gate; the
  pinned Spinel `compat_proc_parameters` probe and the native product
  tests cover it. The compile warning in the native evidence is emitted
  by Spinel's bundled `packages/json/json.rb:703`, not by library code.
- The public class `RubyMCP::ToolRegistry` is provisional until M4.
  M2-E (#44) and M2-G (#46) still own the registry-to-`Boundary::Handler`
  adapter, cursor/params routing, wire dispatch and server composition.
- Limits are fixed M2 policy constants (`MAX_TOOLS = 256`,
  `MAX_LIST_BYTES = 1_048_576`); the complete list preflight runs on
  every registration and again at seal, so the O(n²) startup cost is
  bounded by the 256-tool and 1 MiB caps.

## Bounded conclusion

Proven on CRuby 3.4.13, CRuby 4.0.10, the CRuby 4.0.10
frozen-string-literal oracle, and the pinned Spinel on macOS arm64:
startup registration validates declarations through M1, owns deep
canonical metadata, rejects failures atomically, seals once, preserves
insertion order and exact lookup, preflights the single-page
`tools/list` result under the M2-A bounds, and reaches multiple
independently authored consumer handlers through the fixed
`call(arguments)` interface. Not verified here: Linux x86-64 legs,
wire dispatch of `tools/list`/`tools/call` (#44), and server/session
composition (#46).
