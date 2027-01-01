# Experiment result: v0.2.0-D bounded cursor pagination for tools/list

Status: **PASS** for the implementation and local/native evidence with one
explicit **NOT RUN** row noted below (Linux real-client SDK pagination
smoke was not executed on a Linux host; the same authored product
pagination/wire test passed under the Linux x86-64 native workflow leg).

Issue: #115 — v0.2.0-D: Implement bounded cursor pagination for
`tools/list`. Contract source:
[ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md)
(docs-only prerequisite #114, merged to `origin/main` at
`4a5aff5`).

## Reproduction

- Date: 2027-01-01 (UTC). Local host: macOS arm64
  (`arm64-darwin25`). CI targets: macOS 15 arm64 (`macos-15`) and
  Ubuntu 24.04 x86-64 (`ubuntu-24.04`).
- Pins:
  [docs/pins/toolchain.json](../pins/toolchain.json): protocol
  revision `2025-11-25` (`f440e1ea`); CRuby supported/tested series
  `3.4.13`, `4.0.10`, `4.1.0`; CRuby frozen-string-literal oracle
  `4.1.0` with the retained `4.0.10` comparison; pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`master-22e95820`, `spinel unreleased (22e95820)`); pinned
  ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Tested product source revision:
  `c9b6841808d369a36f0ad518cedbc10b192ce76a` (`issue-115-agent`;
  implementation, tests, docs and initial result record; parent
  `origin/main` `4a5aff5`). The native workflow ran at this exact SHA.
  Subsequent commits (`8b5ca92` and the review-fix evidence commit)
  change only `docs/results/` evidence and the CRuby-only SDK harness
  assertion; product `lib/`, `test/**/*_test.rb`, fixtures, tools and
  packaging are identical to the tested revision.
- Inputs: issue #115, ADR 0012 pagination contract, docs/api-reference,
  protocol-core/boundary/tool-dispatch/server-contract, existing product
  tests, pinned ruby-sdk client page iteration API. Commands below were
  run from the issue worktree; logs normalize the local home prefix to
  `$HOME`.

```sh
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY41=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby
SDK_LIB=$HOME/.local/src/ruby-sdk/lib
SPINEL=$HOME/.local/spinel-master-22e95820/bin/spinel

# Per-series full checks (run separately; exact tested source tree):
RUBY="$RUBY34" "$RUBY34" tools/check.rb
RUBY="$RUBY40" "$RUBY40" tools/check.rb
RUBY="$RUBY41" "$RUBY41" tools/check.rb

# Frozen-string-literal product oracles:
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY41" "$RUBY41" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb

# Local pinned-Spinel pagination product test and fixture:
"$SPINEL" test/pagination/list_pagination_test.rb -I lib \
  -o .tmp/pagination-native/list_pagination_test
.tmp/pagination-native/list_pagination_test
"$SPINEL" test/server/fixtures/pagination_fixture.rb -I lib \
  -o .tmp/pagination-native/pagination_fixture

# Real pinned ruby-sdk client page iteration over stdio (page_size 2, 7 tools):
"$RUBY41" -I "$SDK_LIB" test/cruby_only/sdk_pagination_smoke.rb \
  --runtime cruby --server test/server/fixtures/pagination_fixture.rb
"$RUBY41" -I "$SDK_LIB" test/cruby_only/sdk_pagination_smoke.rb \
  --runtime native --bin .tmp/pagination-native/pagination_fixture

# Required native workflow dispatch after pushing tested commit:
gh workflow run native.yml --ref issue-115-agent
```

Native workflow run: `53128632297`
(<https://github.com/ttbc-dev/aot_mcp/actions/runs/53128632297>),
event `workflow_dispatch`, head SHA
`c9b6841808d369a36f0ad518cedbc10b192ce76a`, conclusion `success`;
jobs `native (darwin-arm64, macos-15, Darwin, arm64)` (164519853514)
and `native (linux-x86_64, ubuntu-24.04, Linux, x86_64)`
(164519853630) both `completed/success`, plus `m3-readiness`
`completed/success`. The native product-test step on both targets
discovered 22 entries and reported `test/pagination/list_pagination_test.rb:
PASS` and `22 PASS / 0 FAIL`. See the workflow metadata and filtered
native-test summary logs below.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Registry page boundaries/order/completeness | page_size 1, exact one page, final partial page, empty/single registry; insertion order; `nextCursor` only when later tools exist | 5 tools page_size 2 -> 2/2/1, 7 tools page_size 3 -> 3/3/1, 1 tool and empty pages omit `nextCursor`; 256-tool registry page_size 1 yields 256 pages with every tool exactly once in insertion order | PASS | [logs/pagination-test-native-darwin-arm64.run.log](2027-01-01-v020-d-tools-list-pagination/logs/pagination-test-native-darwin-arm64.run.log), [cruby-4.1.0-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-check.log) |
| Cursor opacity/round-trip/idempotence | opaque non-empty UTF-8/US-ASCII <=256 bytes no LF/whitespace; repeated use returns same page; deterministic unchanged registry | issued cursor `v1-2-2-<fp8>-<mac8>` (<=26 bytes ASCII, frozen); repeated cursor returned identical page and deterministic issuance; repeated cursor chain no gaps/duplicates | PASS | [logs/cruby-4.0.10-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.0.10-check.log), [logs/cruby-3.4.13-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-3.4.13-check.log) |
| Invalid cursor policy | empty/forged/tampered/truncated/wrong-registry/wrong-page-size/misaligned/out-of-range/wrong-type strings rejected; direct `InvalidCursorError`; wire `-32602` exact ID no `data`; null/non-string M1 `-32602`; no handler | all invalid cases raised `ToolRegistry::InvalidCursorError` directly and mapped to exact `-32602` JSON-RPC error on dispatch/surface/server wire with exact string/integer ID echo, no `data`, no result member, zero handler calls; subsequent valid request recovers | PASS | [test/pagination/list_pagination_test.rb](../../test/pagination/list_pagination_test.rb), [logs/cruby-4.1.0-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-check.log) |
| Page/options bounds and over-limit failure/recovery | `page_size` exact Integer 1..256 across Server/Dispatch/Surface/list_result; 256-tool and 1 MiB caps; page result <=1 MiB no truncation; atomic rejection then recovery | invalid page_size values (`0,257,-1,1.5,"1",true,false,nil,:two`) all raised `ArgumentError` eagerly; exact 1 MiB two-tool registry page with cursor fit bound; over-limit registration left registry unchanged then valid registration/list recovered; over-limit Surface page emitted sanitized `-32603` with exact ID/no data then subsequent valid cursor page succeeded | PASS | [logs/cruby-4.0.10-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.0.10-check.log), [logs/pagination-test-native-darwin-arm64.run.log](2027-01-01-v020-d-tools-list-pagination/logs/pagination-test-native-darwin-arm64.run.log) |
| Wire envelope/id echo/response bounds | exact JSON-RPC 2.0 envelope, single result/error, exact ID, no `data`, bounded result/output, no `nextCursor` on last page, JSON serialization only | dispatch/surface/server tests decoded JSON and asserted exact key sets, exact ID types/values (including string/integer IDs), `nextCursor` absent on last page, result <= `MAX_LIST_BYTES`, writes <= output bound; JSON codec only (no `Hash#inspect`) | PASS | [logs/cruby-3.4.13-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-3.4.13-check.log), [logs/cruby-4.1.0-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-check.log) |
| No handler invocation/state mutation/immutability | tools/list never invokes handlers; metadata frozen/isolated; no resources/prompts/caching/list_changed added | pagination tests assert zero handler calls across page enumeration/errors, frozen metadata/results, returned copy mutation cannot change registry, and no out-of-scope endpoints/capabilities | PASS | [test/pagination/list_pagination_test.rb](../../test/pagination/list_pagination_test.rb) |
| v0.1 compatibility and migration | default page_size 256 single page without `nextCursor`; no-arg `list_result` and existing payload builder calls unchanged; only invalid cursor rejection changed with migration docs | existing registry/dispatch/server/api tests pass unchanged for default output; updated invalid-cursor tests assert `-32602`; docs api-reference/server-contract/tool-dispatch/README record migration | PASS | [logs/cruby-4.1.0-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-check.log), [docs/api-reference.md](../../docs/api-reference.md) |
| Real pinned ruby-sdk client pagination over stdio (CRuby 4.1.0) | pinned SDK `87cb94cc` legacy 2025-11-25 page iteration against > page_size tools | `list_tools` pages `alpha,beta` -> `gamma,delta` -> `epsilon,zeta` -> `eta` with `next_cursor` nil on last; repeated cursor identical; `client.tools` auto-paged all 7 in order; forged cursor rejected `-32602`; all checks PASS | PASS | [logs/sdk-pagination-cruby.json](2027-01-01-v020-d-tools-list-pagination/logs/sdk-pagination-cruby.json) |
| Real pinned ruby-sdk client pagination over stdio (local pinned-Spinel macOS arm64 binary) | same SDK page iteration against compiled fixture binary | identical four pages, repeated cursor idempotence, auto-paged 7 tools, invalid cursor rejection; all checks PASS | PASS | [logs/sdk-pagination-native-darwin-arm64.json](2027-01-01-v020-d-tools-list-pagination/logs/sdk-pagination-native-darwin-arm64.json) |
| Real pinned ruby-sdk client pagination over stdio (Linux x86-64) | required per-target client smoke if a Linux host were available | NOT RUN — local host is macOS arm64; no Linux real-client SDK pagination run claimed. The authored product pagination/wire test is compiled and run on Linux x86-64 by the native workflow and passed | NOT RUN | [logs/native-workflow-native-test-summary.txt](2027-01-01-v020-d-tools-list-pagination/logs/native-workflow-native-test-summary.txt) |
| CRuby 3.4.13 `tools/check.rb` | syntax, smoke, probes, product tests, pins, gemspec, tool self-tests, public API consumption, doc links all green | `check: all green` (22 product tests PASS, 19 cruby-only excluded) | PASS | [logs/cruby-3.4.13-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-3.4.13-check.log) |
| CRuby 4.0.10 `tools/check.rb` | same full check | `check: all green` (22 product tests PASS) | PASS | [logs/cruby-4.0.10-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.0.10-check.log) |
| CRuby 4.1.0 `tools/check.rb` (primary runtime) | same full check | `check: all green` (22 product tests PASS) | PASS | [logs/cruby-4.1.0-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-check.log) |
| CRuby 4.1.0 frozen-string-literal oracle | product tests pass under `RUBYOPT=--enable-frozen-string-literal` | 22 PASS / 0 FAIL | PASS | [logs/cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 frozen-string-literal oracle comparison | retained comparison oracle | 22 PASS / 0 FAIL | PASS | [logs/cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.0.10-frozen-string-literal.log) |
| Local pinned-Spinel pagination product test (macOS arm64) | compile and run new pagination test under exact pin | compile succeeded; `list_pagination: PASS` | PASS | [logs/pagination-test-native-darwin-arm64.compile.log](2027-01-01-v020-d-tools-list-pagination/logs/pagination-test-native-darwin-arm64.compile.log), [logs/pagination-test-native-darwin-arm64.run.log](2027-01-01-v020-d-tools-list-pagination/logs/pagination-test-native-darwin-arm64.run.log) |
| Native product tests macOS 15 arm64 (pinned Spinel workflow) | compile/run affected product tests; 22 entries; pagination test PASS; no fake pass | 22 PASS / 0 FAIL; `test/pagination/list_pagination_test.rb: PASS`; run `53128632297` job 164519853514 success | PASS | [logs/native-workflow-run-53128632297.json](2027-01-01-v020-d-tools-list-pagination/logs/native-workflow-run-53128632297.json), [logs/native-workflow-native-test-summary.txt](2027-01-01-v020-d-tools-list-pagination/logs/native-workflow-native-test-summary.txt) |
| Native product tests Ubuntu 24.04 x86-64 (pinned Spinel workflow) | compile/run affected product tests; 22 entries; pagination test PASS; no fake pass | 22 PASS / 0 FAIL; `test/pagination/list_pagination_test.rb: PASS`; run `53128632297` job 164519853630 success | PASS | [logs/native-workflow-run-53128632297.json](2027-01-01-v020-d-tools-list-pagination/logs/native-workflow-run-53128632297.json), [logs/native-workflow-native-test-summary.txt](2027-01-01-v020-d-tools-list-pagination/logs/native-workflow-native-test-summary.txt) |
| Distribution/wire/SDK regression gates in native workflow | existing dist/wire/SDK gates keep passing with updated invalid-cursor policy | workflow run `53128632297` completed `success` including both native legs and m3-readiness; `tools/dist_wire_driver.rb` invalid-cursor case updated to `-32602` and self-tests pass in all three CRuby checks | PASS | [logs/native-workflow-run-53128632297.json](2027-01-01-v020-d-tools-list-pagination/logs/native-workflow-run-53128632297.json) |
| Docs and scoped surface | update API reference, server contract, tool dispatch, README limits/support notes, notice digest, gem allowlist for new internal lib file | docs updated with exact v0.2.0 pagination surface/migration; `tools/notice_inventory.rb` README SHA256 updated; `packaging/gem_files.txt` includes `lib/aot_mcp/protocol/list_pagination.rb`; doc links and notice/gem self-tests pass all CRuby checks | PASS | [logs/cruby-4.1.0-check.log](2027-01-01-v020-d-tools-list-pagination/logs/cruby-4.1.0-check.log) |
| Scope guard | only ADR 0012 pagination contract; no resources/prompts lists, client loop, caching hints, schema expansion, list_changed or v0.2 concurrency/content/progress/logging features | diff adds only pagination implementation/tests/fixture/harness, required docs/result evidence, notice digest and gem allowlist entry; frozen v0.x entries preserved | PASS | [docs/api-reference.md](../../docs/api-reference.md), [test/pagination/list_pagination_test.rb](../../test/pagination/list_pagination_test.rb) |
| Independent manifest review findings closed | findings reproduced/fixed and manifest traceability complete; no unaddressed critical/medium/low review finding | FIND-001 manifest INV-006/INV-007 risk/test mapping added and manifest check passes; FIND-002 SDK harness Hash-path error now requires exact `-32602` and no `data`, with negative-control fake `-32601` server making the harness FAIL and real server PASS | PASS | [logs/sdk-pagination-cruby.json](2027-01-01-v020-d-tools-list-pagination/logs/sdk-pagination-cruby.json), [logs/sdk-pagination-native-darwin-arm64.json](2027-01-01-v020-d-tools-list-pagination/logs/sdk-pagination-native-darwin-arm64.json) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. The Linux
real-client SDK pagination smoke is explicitly NOT RUN; no Linux client
result is claimed. All cited logs/artifacts are tracked files.

## Review disposition

Independent pi manifest-contract review (`packet-only`, no session,
reviewed diff `origin/main...8b5ca92` with the impact manifest and ADR
0012 pagination contract) returned two non-code-blocking findings and
six context requests:

- **FIND-001 (medium, manifest traceability):** INV-001..INV-008 were
  declared directly affected but `risks[]` only carried INV-001..005 and
  INV-008, leaving INV-006 (immutable validated page results) and
  INV-007 (exact JSON wire envelope/ID/no-data/bounds) unmapped.
  **Fixed:** manifest risks now explicitly map INV-006 and INV-007 to
  their existing immutable-result and exact-wire-envelope assertions in
  `test/pagination/list_pagination_test.rb`; `check-manifest.py` passes.
- **FIND-002 (low, evidence assertion looseness):**
  `test/cruby_only/sdk_pagination_smoke.rb` accepted any error hash in
  the Hash-return branch instead of requiring `-32602` and no `data`,
  weakening the real-client invalid-cursor claim. **Fixed:** the Hash
  branch now requires `error["code"] == -32602 && !error.key?("data")`.
  Negative-control reproduction: running the harness against a temporary
  fake stdio server returning `-32601` for the forged cursor produced
  `invalid_cursor_rejected=false` and harness `status=FAIL`, exit 1;
  the real fixture server produced `status=PASS`, exit 0 (logs
  regenerated in `logs/sdk-pagination-cruby.json` and
  `logs/sdk-pagination-native-darwin-arm64.json`).

Context requests were verified against the current tree and earlier
revision: (1) INV-006/INV-007 definitions and tests are now mapped in
manifest risks; (2) `git diff --stat c9b6841..8b5ca92` touched only
`docs/results/` evidence, and the follow-up review-fix commit changes
only the CRuby-only harness plus result evidence; product source/tests
match native-tested revision `c9b6841`; (3) the prior private
`ToolRegistry#build_list_result` had no seal/guard precondition and
remains used by `preflight_list!`; unsealed `list_result` behavior is
unchanged; (4) `lib/aot_mcp/server.rb` has exactly one
`ToolDispatch.new` call (in `serve_stdio`) and it propagates
`page_size`; (5) `Payload.validate_tool` rejects an inputSchema without
root `type: "object"`, so the minimal tool JSON is 44 bytes, larger
than the 42-byte max `,"nextCursor":"<26-byte-cursor>"` addition;
non-final pages therefore fit the same 1 MiB total cap by construction
and are additionally preflight-checked; (6) the pinned ruby-sdk raises
on `-32602`, while the harness Hash branch is now strict and
negative-controlled.

## Compatibility and maintenance cost

- Default `Server.new(page_size: 256)` and no-arg
  `ToolRegistry#list_result` preserve the v0.1.x single-page result with
  no `nextCursor` for every legal registry. The one documented observable
  change is invalid/empty/unissued string cursors now returning `-32602`
  (direct `InvalidCursorError`) instead of being ignored; clients must
  omit `cursor` on the first page and replay only server-issued cursors.
  Migration notes are in ADR 0012, api-reference, server-contract,
  tool-dispatch and README.
- Cursors are stateless deterministic opaque strings (at most 26 bytes
  in the current encoding, contract cap 256) carrying offset, page size,
  registry metadata fingerprint and a deterministic integrity check; no
  server/connection history, queue or ledger is introduced. The check is
  an integrity/fingerprint check, not a secret-keyed MAC: a party who
  knows the algorithm can only synthesize aligned in-range page
  boundaries for the same sealed registry/page size, never mutate,
  inject or reorder tools. A different registry metadata fingerprint or
  page size is rejected.
- New internal module/file `lib/aot_mcp/protocol/list_pagination.rb` is
  not documented public API; packaging/gem allowlist updated so the pure
  Ruby artifact stays complete. No runtime dependency, eval,
  metaprogramming, dynamic require or engine fork was added.
- Page results stay bounded by the existing 256-tool and 1 MiB compact
  validated result caps; the compact cursor keeps non-final pages within
  the same cap, and page validation fail-closed never truncates or emits
  a partial page.

## Bounded conclusion

Proven on CRuby 3.4.13, 4.0.10 and 4.1.0 full checks plus both
frozen-string-literal oracles; proven on pinned Spinel `22e95820` native
product tests on macOS 15 arm64 and Ubuntu 24.04 x86-64 through workflow
run `53128632297`; proven with the pinned ruby-sdk client page iteration
over stdio on CRuby 4.1.0 and the local pinned-Spelin macOS arm64 binary.
The only unexecuted checked row is the Linux-host real-client SDK
pagination smoke, recorded honestly as NOT RUN; Linux product/wire
pagination behavior is covered by the native workflow's product test.
Resources/prompts pagination, client page iteration loops, caching hints,
list_changed and the remaining #116–#119 v0.2.0 features stay out of
this issue; final v0.2.0 API/docs reconciliation remains #120.
