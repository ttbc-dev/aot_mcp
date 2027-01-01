# Implementation result: v0.2.0-E tool result content block types and bounds

Status: **PASS on all required targets and checks** (CRuby 3.4.13 / 4.0.10 / 4.1.0,
4.1.0 and 4.0.10 frozen-string-literal oracles, pinned Spinel macOS 15 arm64 and
Ubuntu 24.04 x86-64 native product/wire/client gates, and PR scaffold CI).

Issue: #116 — v0.2.0-E: Expand tool result content types and bounds.
Contract: [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md)
"Tool result content block contract". Implementation participates in the
v0.2.0-E scope without adding resources capability/endpoints or schema
expansion; final api-reference/README/release-note reconciliation across
all v0.2.0 issues remains #120.

## Reproduction

- Date: 2027-01-01 (UTC). Local host: macOS arm64 (`arm64-darwin25`); required
  native GitHub runners: `macos-15` macOS arm64 and `ubuntu-24.04` Linux x86-64.
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  revision `2025-11-25` (`f440e1ea`), CRuby supported series
  `3.4.13` / `4.0.10` / `4.1.0`, frozen-string-literal oracle `4.1.0`
  (retained 4.0.10 comparison), pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`), pinned
  ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Base: merged `origin/main` `4a5aff5fcc84b7a57ba54479b43a479003c11879`
  (#114/#132) and later merged #115 pagination merge `0d1623f` at `74c00e6`;
  implementation commit `fd83af2`; review fixes `330cdbf` (base64
  padding), `55f5cd8`/`4962946`/`5041ec8` (docs/evidence/shadow-review
  fixes); final code commit
  `5041ec851564c102b765cf1122707ec8523b5014`. Result-record/docs-only
  updates in follow-up commits preserve the tested `lib/`/`test/` tree
  `5041ec8`.
- Inputs: issue #116 specification references and required tests;
  [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md),
  [api-reference.md](../api-reference.md),
  [protocol-core.md](../protocol-core.md) §6/§7,
  [protocol-boundary.md](../protocol-boundary.md),
  [protocol-payloads.md](../protocol-payloads.md),
  [server-contract.md](../server-contract.md),
  [tool-dispatch.md](../tool-dispatch.md); pinned MCP 2025-11-25
  `ContentBlock`/`Annotations`/`ResourceLink`/`EmbeddedResource` schema
  families.
- Implementation summary: `Protocol::Payload` adds frozen
  `ImageContent`, `AudioContent`, `ResourceLink`, `TextResourceContents`,
  `BlobResourceContents`, `EmbeddedResource` value classes and
  `MAX_CONTENT_BLOCKS = 256`, `MAX_CONTENT_BLOCK_BYTES = 1_048_576`,
  `MAX_CONTENT_TOTAL_BYTES = 4_194_304`. `validate_call_tool_result` /
  `build_call_tool_result` accept all five 2025-11-25 content types with
  exact member-set/type validation, standard RFC 4648 base64
  alphabet/padding/zero-pad-bit rules (padding only at the final quartet,
  no data after padding, no whitespace/newlines, empty valid), non-empty
  `mimeType`/`name`/`uri`, non-negative integer `size`, existing
  `annotations`/`_meta` rules, embedded resource exactly one of
  `text`/`blob`, exact per-block and total compact UTF-8 JSON byte bounds
  accumulated from per-block sizes (no combined array generation),
  fail-closed `InvalidResult`/`Unsupported` mapping to sanitized `-32603`
  never partial, module-owned frozen copies and unchanged 8 MiB reply
  replacement/original id, text wire, `structuredContent`/`outputSchema`/
  `isError`, and tools-only capability advertisement. No decoding, MIME
  sniffing, URI validation/fetch, resources capability/endpoints or
  schema expansion. Merged #115 pagination remains intact (24 product
  tests including pagination and content suites).
- Exact local commands (run from the issue worktree; explicit mise paths;
  logs normalize local home/runner prefixes to `$HOME`):

```sh
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY410=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby

# Full checks locally captured at initial implementation tree 28ed3e2:
RUBY=$RUBY34 "$RUBY34" tools/check.rb
RUBY=$RUBY40 "$RUBY40" tools/check.rb
RUBY=$RUBY410 "$RUBY410" tools/check.rb

# Final code 5041ec8 focused product/wire/notice/docs checks:
$RUBY410 -Ilib test/protocol/content_blocks_test.rb
$RUBY410 -Ilib test/server/content_wire_test.rb
$RUBY410 -Ilib test/server/output_bound_test.rb
$RUBY410 -Ilib test/protocol/boundary_test.rb
$RUBY410 -Ilib test/protocol/payload_test.rb
$RUBY410 -Ilib test/pagination/list_pagination_test.rb
$RUBY410 -Ilib test/api/public_api_test.rb
$RUBY410 -Ilib test/api/quickstart_example_test.rb
$RUBY410 tools/notice_inventory.rb
$RUBY410 test/cruby_only/license_notice_test.rb
$RUBY410 test/cruby_only/docs_commands_test.rb
$RUBY410 test/cruby_only/stdio_wire_driver.rb --self-test
$RUBY410 test/cruby_only/stdio_wire_driver.rb --runtime cruby \
  --server test/server/fixtures/wire_fixture.rb --out .tmp/content116/final-wire-cruby

# Separate frozen-string-literal product oracles at final code 5041ec8:
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY410" "$RUBY410" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb

# Real client (pinned ruby-sdk legacy 2025-11-25 mode) on all CRuby series:
for v in 3.4.13 4.0.10 4.1.0; do
  $HOME/.local/share/mise/installs/ruby/$v/bin/ruby \
    -I "$HOME/.local/src/ruby-sdk/lib" \
    test/cruby_only/content_blocks_client_driver.rb \
    --runtime cruby --server test/server/fixtures/wire_fixture.rb
done

# Required native workflow (both required target legs) at final code 5041ec8:
gh workflow run native.yml --ref issue-116-agent
# PR scaffold CI on PR #135 (3 CRuby matrix legs + gem packaging + required gate):
gh pr view 135 --json statusCheckRollup
```

Native evidence comes from the dispatched GitHub workflow `native.yml`
run `53139217578` at final code `5041ec851564c102b765cf1122707ec8523b5014`
(both required legs and `m3-readiness` completed success). The earlier
dispatches (`53131455872` at `28ed3e2`, `53133487262` at `330cdbf`,
`53136256079` at `74c00e6`) were superseded by subsequent code changes
(initial implementation -> review fixes/merge #115 -> shadow-review fix).
The local pinned-Spinel macOS 26 arm64 run is explicitly supplemental,
never claimed as one of the required targets.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Five content block types and typed value classes (`text` unchanged, `image`, `audio`, `resource_link`, embedded `resource` text/blob) | Valid shapes/readers/to_h/frozen copies; exact member sets; no decode/MIME sniff/URI fetch | Implemented in `Protocol::Payload`; valid image/audio (incl. empty base64), resource_link fields/icons/size, embedded text/blob; mixed/empty arrays round-trip | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [final-focused-tests-cruby-4.1.0.log](2027-01-01-v020-e-content-blocks/final-focused-tests-cruby-4.1.0.log) |
| Invalid/unknown/unsupported shapes, annotations/_meta bounds, base64 syntax, text/blob both/neither, size/type errors | Fail closed as `InvalidResult`/`Unsupported` with deterministic path; padding only at final quartet and canonical zero pad bits; no data after padding | All invalid cases rejected; FIND-001 regression cases `"Zg==AAAA"`, `"Zg==Zg=="`, `"AAA=AAAA"`, `"AA==AA=="` added and rejected after fix | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log) |
| Content bounds 256 blocks / 1 MiB block / 4 MiB content total | Exact limits accepted, limit+1 rejected fail-closed (`-32603` at boundary); text bounded too; accumulation uses per-block sizes without full array generation (shadow FIND-005) | Exact/over-bound cases for block count, text block, base64 block, total content array, 256 blocks over total all asserted; combined array not generated | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [content_wire_test.rb](../../test/server/content_wire_test.rb) |
| Boundary/wire exact `-32603` channel, no partial output, output-bound replacement with original id, recovery | Invalid/unsupported/over-bound results return sanitized `-32603` exact id no `data`; 8 MiB replacement keeps id; no huge payload on wire; subsequent requests recover | Server + Boundary cases pass; retained-result mutation cannot change `Reply#json`; outputSchema/structuredContent/isError unchanged; tools-only capabilities and `resources/list` `-32601` | PASS | [content_wire_test.rb](../../test/server/content_wire_test.rb), [output_bound_test.rb](../../test/server/output_bound_test.rb) |
| Real client parsing (pinned ruby-sdk v1.13.1 `87cb94cc`, legacy 2025-11-25) | All five returned content types parse exactly at client, text result unchanged, tools-only capabilities, SDK checkout is pin | PASS on CRuby 3.4.13 / 4.0.10 / 4.1.0 at final code 5041ec8: returned types `text,image,audio,resource_link,resource,resource`; raw JSON content blocks parsed exactly (SDK returns raw Hash, no typed renderer — recorded limitation) | PASS | [ruby-sdk-content-client-cruby-3.4.13.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-cruby-3.4.13.log), [ruby-sdk-content-client-cruby-4.0.10.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-cruby-4.0.10.log), [ruby-sdk-content-client-cruby-4.1.0.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-cruby-4.1.0.log) |
| MCP Inspector 2.13.0 checking content blocks | Same client harness coverage or recorded client limitation | NOT RUN for content-block fixture: existing pinned Inspector harness targets fixed example server declarations; authored wire driver + pinned ruby-sdk assertion cover exact wire shape (and required native run includes example-server Inspector/wire-parity gates). Not claimed as Inspector content rendering evidence | NOT RUN | [content_wire_test.rb](../../test/server/content_wire_test.rb) |
| CRuby 3.4.13 `tools/check.rb` | Syntax, smoke, probes, product/pagination/content tests, pins, gemspec, notice/embedded digest, public API consumption, doc links all green | Full local `check: all green` captured at initial implementation revision 28ed3e2; final code 5041ec8 verified by PR scaffold CI run 53139223322 (Linux 3.4.13 job PASS) plus focused/frozen tests | PASS | [cruby-3.4.13-check.log](2027-01-01-v020-e-content-blocks/cruby-3.4.13-check.log), [pr-135-scaffold-run-53139223322-summary.json](2027-01-01-v020-e-content-blocks/pr-135-scaffold-run-53139223322-summary.json) |
| CRuby 4.0.10 `tools/check.rb` | Same full check | Full local `check: all green` at 28ed3e2; final code 5041ec8 verified by PR scaffold CI run 53139223322 (Linux 4.0.10 job PASS) plus focused/frozen tests | PASS | [cruby-4.0.10-check.log](2027-01-01-v020-e-content-blocks/cruby-4.0.10-check.log), [pr-135-scaffold-run-53139223322-summary.json](2027-01-01-v020-e-content-blocks/pr-135-scaffold-run-53139223322-summary.json) |
| CRuby 4.1.0 `tools/check.rb` (primary development runtime) | Same full check | Full local `check: all green` at 28ed3e2; final code 5041ec8 verified by PR scaffold CI run 53139223322 (Linux 4.1.0 + consolidated macOS 3.4.13/4.0.10/4.1.0 + scaffold-required PASS) plus focused/frozen tests | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-e-content-blocks/cruby-4.1.0-check.log), [pr-135-scaffold-run-53139223322-summary.json](2027-01-01-v020-e-content-blocks/pr-135-scaffold-run-53139223322-summary.json) |
| CRuby 4.1.0 frozen-string-literal oracle (separate language oracle) | Product contract tests pass at final code 5041ec8 | 24 PASS / 0 FAIL | PASS | [cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-e-content-blocks/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 frozen-string-literal oracle comparison (retained) | Product contract tests pass at final code 5041ec8 | 24 PASS / 0 FAIL | PASS | [cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-e-content-blocks/cruby-4.0.10-frozen-string-literal.log) |
| Exact RFC 4648 base64 padding regression (FIND-001) | `"Zg==AAAA"`, `"Zg==Zg=="`, `"AAA=AAAA"`, `"AA==AA=="` rejected; valid padded/empty cases preserved | Red before fix, green after; CRuby focused tests and local pinned-Spinel compile/run pass; required native content tests include regression PASS | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [pinned-spinel-local-nontarget-content-tests.log](2027-01-01-v020-e-content-blocks/pinned-spinel-local-nontarget-content-tests.log), [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log) |
| Supplemental local non-target pinned Spinel macOS 26 arm64 (NOT one of required targets) | Compile/run wire fixture and content tests under pinned Spinel for development signal | `wire driver (native): 14 PASS / 0 FAIL`; pinned ruby-sdk content client PASS; content_blocks/content_wire PASS. Not claimed as macOS 15 arm64 / Ubuntu 24.04 x86-64 evidence | PASS (supplemental, non-target) | [wire-driver-local-nontarget-macos26-arm64.log](2027-01-01-v020-e-content-blocks/wire-driver-local-nontarget-macos26-arm64.log), [ruby-sdk-content-client-local-nontarget-macos26-arm64.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-local-nontarget-macos26-arm64.log), [pinned-spinel-local-nontarget-content-tests.log](2027-01-01-v020-e-content-blocks/pinned-spinel-local-nontarget-content-tests.log) |
| Native product/wire/client tests macOS 15 arm64 (pinned Spinel, required) | `native.yml` required job compiles/runs 24 product tests including content_blocks/content_wire/pagination/output_bound, wire driver CRuby+native 14/14, SDK smoke, m3-readiness join | Run 53139217578 at final code 5041ec8: darwin-arm64 job completed success; native product tests 24 PASS / 0 FAIL (`test/protocol/content_blocks_test.rb: PASS`, `test/server/content_wire_test.rb: PASS`); wire driver 14 PASS CRuby + 14 PASS native; sdk-smoke PASS; 74 distribution cases/native report PASS in m3-readiness | PASS | [native-5041ec8-darwin-arm64-native-test.log](2027-01-01-v020-e-content-blocks/native-5041ec8-darwin-arm64-native-test.log), [native-5041ec8-darwin-arm64-native-test-report.json](2027-01-01-v020-e-content-blocks/native-5041ec8-darwin-arm64-native-test-report.json), [native-5041ec8-darwin-arm64-wire-test.log](2027-01-01-v020-e-content-blocks/native-5041ec8-darwin-arm64-wire-test.log), [native-5041ec8-darwin-arm64-sdk-smoke.log](2027-01-01-v020-e-content-blocks/native-5041ec8-darwin-arm64-sdk-smoke.log), [native-5041ec8-darwin-arm64-leg-identity.json](2027-01-01-v020-e-content-blocks/native-5041ec8-darwin-arm64-leg-identity.json) |
| Native product/wire/client tests Ubuntu 24.04 x86-64 (pinned Spinel, required) | Same required job on linux-x86_64 | Run 53139217578 at final code 5041ec8: linux-x86_64 job completed success; native product tests 24 PASS / 0 FAIL; wire driver 14 PASS CRuby + 14 PASS native; sdk-smoke PASS; m3-readiness gate PASS across both targets | PASS | [native-5041ec8-linux-x86_64-native-test.log](2027-01-01-v020-e-content-blocks/native-5041ec8-linux-x86_64-native-test.log), [native-5041ec8-linux-x86_64-native-test-report.json](2027-01-01-v020-e-content-blocks/native-5041ec8-linux-x86_64-native-test-report.json), [native-5041ec8-linux-x86_64-wire-test.log](2027-01-01-v020-e-content-blocks/native-5041ec8-linux-x86_64-wire-test.log), [native-5041ec8-linux-x86_64-sdk-smoke.log](2027-01-01-v020-e-content-blocks/native-5041ec8-linux-x86_64-sdk-smoke.log), [native-5041ec8-linux-x86_64-leg-identity.json](2027-01-01-v020-e-content-blocks/native-5041ec8-linux-x86_64-leg-identity.json) |
| Native workflow aggregate and m3-readiness across both required targets | Both native jobs + m3-readiness success at same source commit/tree | Run 53139217578 completed success: both target jobs + m3-readiness PASS at source commit `5041ec851564...`, source tree `2e3142494311...`; tracked summary and report | PASS | [native-run-53139217578-summary.json](2027-01-01-v020-e-content-blocks/native-run-53139217578-summary.json), [native-5041ec8-m3-readiness-report.json](2027-01-01-v020-e-content-blocks/native-5041ec8-m3-readiness-report.json) |
| PR scaffold CI CRuby matrix + gem packaging (3.4.13 / 4.0.10 / 4.1.0 + consolidated macOS + required gate) | `tools/check.rb` and packaging/installation all green on final code 5041ec8 | Run 53139223322 completed success at head 5041ec8: scaffold-linux 3.4.13/4.0.10/4.1.0 PASS, scaffold-macos PASS (all three versions), scaffold-required PASS | PASS | [pr-135-scaffold-run-53139223322-summary.json](2027-01-01-v020-e-content-blocks/pr-135-scaffold-run-53139223322-summary.json) |
| Scope/capability guard | No resources capability/endpoints, no decoding/MIME sniff/URI fetch/schema expansion, existing text/structuredContent/outputSchema/isError semantics unchanged, no new dependency/reflection/eval/dynamic require | Protocol/wire tests assert tools-only capabilities and `resources/list` `-32601`; docs/README/API record policy; `lib/aot_mcp/protocol/payload.rb` only static require_relative | PASS | [content_wire_test.rb](../../test/server/content_wire_test.rb), [api-reference.md](../api-reference.md), [README.md](../../README.md) |
| Docs and notice digests | API reference/protocol payloads/boundary/core/server contract/tool dispatch/feature-gap/README limits updated; notice/embedded digest refreshed; doc links resolve | Updated docs/README; `tools/notice_inventory.rb`, `license_notice_test.rb`, `docs_commands_test.rb` PASS in final-focused log; PR scaffold CI doc-link checks PASS | PASS | [final-focused-tests-cruby-4.1.0.log](2027-01-01-v020-e-content-blocks/final-focused-tests-cruby-4.1.0.log), [license_notice_test.rb](../../test/cruby_only/license_notice_test.rb) |
| Independent manifest review (2 rounds) | pi packet-only review against ADR 0012 and manifest; findings closed red→green | Round 1 FIND-001 medium base64 padding data + FIND-002 low manifest/docs omitted text-bound; fixed in 330cdbf. Round 2 FIND-003/FIND-004 low manifest/evidence wording + protocol-boundary/core text-bound precision; fixed. No critical/blocked review | PASS (4 fixed) | [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log) |
| External shadow review (advisory PR #135 bot) | Findings dispositioned with original scenarios, fixes, tests, commit references | Reviewed heads 49629467 and 74c00e64: 5 findings (FIND-005 high/red total-array unbounded serialization; FIND-006 low docs_commands log citation; FIND-007/FIND-009 low tool-dispatch text-bound caveat; FIND-008 low feature-gap summary staleness). All fixed in 5041ec8 with regression tests/docs; shadow review at 5041ec8 verified earlier code fixes and recorded only result-record update items addressed in this record commit | PASS (5 fixed) | [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log), [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. Every cited
result-doc evidence artifact resolves to a tracked file in this
directory (GitHub run links accompany tracked summaries/logs). No native
or PR-CI PASS is claimed beyond the recorded run IDs/commits.

## Compatibility and maintenance cost

- Text-only in-bound results keep the identical wire shape; the v0.2.0
  per-block 1 MiB and total 4 MiB content bounds apply to text blocks/
  content arrays too, so v0.1 oversized text results (previously accepted
  up to the 8 MiB reply bound) now fail closed `-32603`; recorded as a
  limits/migration note for #120 release notes.
- Previously rejected `image`/`audio`/`resource_link`/`resource` handler
  results are now accepted when exactly shaped and bounded; `structuredContent`
  object validation, `outputSchema` conformance (with explicit `isError`
  exemption) and `tools`-only capabilities are unchanged.
- Content total byte validation accumulates exact per-block sizes rather
  than generating the full content array, preventing unbounded validation
  allocation (shadow FIND-005); exact limit/over-limit tests and the
  256-block over-total regression lock the behavior.
- Embedded resource/resource_link results are accepted without advertising
  a `resources` capability or implementing resources endpoints (explicit
  ADR 0012 SHOULD deviation); no client may infer resources endpoints from
  these content blocks. Resources/prompts remain v0.3.0.
- No image/audio decoding, MIME sniffing, URI validation/fetch, schema
  keyword expansion, resource endpoints, HTTP/OAuth/client/modern features,
  new dependency or dynamic loading was added; public content constants/
  value classes match ADR 0012 and final api-reference reconciliation remains
  #120. #115 pagination implementation/evidence is preserved by the merge.

## Bounded conclusion

Proven at final code `5041ec851564c102b765cf1122707ec8523b5014`: the five
2025-11-25 content block types and typed value classes are validated/
serialized with strict shapes, RFC 4648 base64 syntax, annotations/`_meta`
rules and fixed bounds accumulated without combined-array generation;
invalid/unknown/unsupported/over-bound results fail closed sanitized
`-32603` with original id and no partial serialization; text wire,
structuredContent/outputSchema/isError and tools-only capabilities are
unchanged; frozen/ownership isolation holds; authored product/wire tests,
all three CRuby series (materialized in PR scaffold run `53139223322`),
both frozen-string-literal oracles, pinned ruby-sdk real-client parsing,
and pinned-Spinel native product/wire/client gates on both required
targets (`native.yml` run `53139217578`, 24/24 product tests and 14/14
wire cases per target plus m3-readiness) pass; review findings from both
pi rounds and external shadow review are fixed with regression evidence
and honest disposition.

Not claimed here: Inspector 2.13.0 content-fixture rendering (authored
wire + ruby-sdk cover it; limitation recorded); resources capability or
endpoints; image/audio decoding or MIME/URI verification; schema expansion
(ADR 0011); final v0.2.0 API freeze/release (#120); maintenance of PR #135
beyond this issue.
