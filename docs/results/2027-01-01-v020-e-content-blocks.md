# Implementation result: v0.2.0-E tool result content block types and bounds

Status: **PASS on CRuby / local review; native product tests IN PROGRESS (run 53133487262, updated after completion)**

Issue: #116 — v0.2.0-E: Expand tool result content types and bounds.
Contract: [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md)
"Tool result content block contract". Implementation participates in the
v0.2.0-E scope without adding resources capability/endpoints or schema
expansion; final api-reference/README/release-note reconciliation across
all v0.2.0 issues remains #120.

## Reproduction

- Date: 2027-01-01 (UTC). Host: macOS arm64 (`arm64-darwin25`) for local
  CRuby/real-client checks. Working tree: `issue-116-agent`.
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  revision `2025-11-25` (`f440e1ea`), CRuby supported series
  `3.4.13` / `4.0.10` / `4.1.0`, frozen-string-literal oracle `4.1.0`
  (retained 4.0.10 comparison), pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`), pinned
  ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
- Base: merged `origin/main` `4a5aff5fcc84b7a57ba54479b43a479003c11879`
  (#114/#132 + #133) into the branch; implementation commit `fd83af2`;
  merge commit `4cce8c9`; review-finding fixes `28ed3e2` and final code
  commit `330cdbfdd00b93aacd2f3c68e1fbcc205d1024a3` (base64 padding fix
  + text-bound docs/digests). Result record/logs are added as a
  docs-only follow-up; required native run 53133487262 and PR scaffold
  CI run are bound to the final code tree (`lib/`, `test/` unchanged by
  result docs).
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
  alphabet/padding/zero-pad-bit rules (no whitespace/newlines, empty
  valid), non-empty `mimeType`/`name`/`uri`, non-negative integer `size`,
  existing `annotations`/`_meta` rules, embedded resource exactly one of
  `text`/`blob`, compact UTF-8 JSON byte bounds, fail-closed
  `InvalidResult`/`Unsupported` mapping to sanitized `-32603` never
  partial, module-owned frozen copies and unchanged 8 MiB reply
  replacement/original id, text wire, `structuredContent`/`outputSchema`/
  `isError`, and tools-only capability advertisement. No decoding, MIME
  sniffing, URI validation/fetch, resources capability/endpoints or
  schema expansion.
- Exact local commands (run from the issue worktree; explicit mise paths;
  logs normalize the local home prefix to `$HOME`):

```sh
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY410=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby

# Full checks (logs captured at initial implementation tree 28ed3e2;
# review-fix delta 330cdbf is code-localized and covered by focused/
# frozen/native/PR-CI evidence below):
RUBY=$RUBY34 "$RUBY34" tools/check.rb
RUBY=$RUBY40 "$RUBY40" tools/check.rb
RUBY=$RUBY410 "$RUBY410" tools/check.rb

# Separate frozen-string-literal product oracles (at final code 330cdbf):
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY410" "$RUBY410" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb

# Final code focused product/wire/notice/docs checks (330cdbf):
$RUBY410 -Ilib test/protocol/content_blocks_test.rb
$RUBY410 -Ilib test/server/content_wire_test.rb
$RUBY410 -Ilib test/server/output_bound_test.rb
$RUBY410 -Ilib test/protocol/boundary_test.rb
$RUBY410 -Ilib test/protocol/payload_test.rb
$RUBY410 -Ilib test/api/public_api_test.rb
$RUBY410 -Ilib test/api/quickstart_example_test.rb
$RUBY410 tools/notice_inventory.rb
$RUBY410 test/cruby_only/license_notice_test.rb
$RUBY410 test/cruby_only/clean_runtime_test.rb
$RUBY410 test/cruby_only/stdio_wire_driver.rb --self-test
$RUBY410 test/cruby_only/stdio_wire_driver.rb --runtime cruby \
  --server test/server/fixtures/wire_fixture.rb --out .tmp/content116/final-wire-cruby

# Real client (pinned ruby-sdk legacy 2025-11-25 mode) on all CRuby series:
for v in 3.4.13 4.0.10 4.1.0; do
  $HOME/.local/share/mise/installs/ruby/$v/bin/ruby \
    -I "$HOME/.local/src/ruby-sdk/lib" \
    test/cruby_only/content_blocks_client_driver.rb \
    --runtime cruby --server test/server/fixtures/wire_fixture.rb
done

# Required native workflow (both required target legs):
gh workflow run native.yml --ref issue-116-agent
```

Native commands in this result are the dispatched GitHub workflow
`native.yml` at final code commit `330cdbf` (run ID recorded below), not
a local non-target run; the local macOS 26 arm64 Spinel run is recorded
separately as supplemental only and is never claimed as a required
target.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Five content block types and typed value classes (`text` unchanged, `image`, `audio`, `resource_link`, embedded `resource` text/blob) | Valid shapes/readers/to_h/frozen copies; exact member sets; no decode/MIME sniff/URI fetch | Implemented in `Protocol::Payload`; valid image/audio (incl. empty base64), resource_link fields/icons/size, embedded text/blob; mixed/empty arrays round-trip | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [final-focused-tests-cruby-4.1.0.log](2027-01-01-v020-e-content-blocks/final-focused-tests-cruby-4.1.0.log) |
| Invalid/unknown/unsupported shapes, annotations/_meta bounds, base64 syntax, text/blob both/neither, size/type errors | Fail closed as `InvalidResult`/`Unsupported` with deterministic path; base64 padding only final quartet and canonical zero pad bits | All invalid cases rejected; FIND-001 regression cases `"Zg==AAAA"`, `"Zg==Zg=="`, `"AAA=AAAA"`, `"AA==AA=="` added and rejected after fix | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log) |
| Content bounds 256 blocks / 1 MiB block / 4 MiB content total | Exact limits accepted, limit+1 rejected fail-closed (`-32603` at boundary); text also bounded (v0.1 oversized text now `-32603`) | Exact and over-bound cases for block count, text block bytes, base64 block bytes, total content array all asserted | PASS | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [content_wire_test.rb](../../test/server/content_wire_test.rb) |
| Boundary/wire exact `-32603` channel, no partial output, output-bound replacement with original id, recovery | Invalid/unsupported/over-bound results return sanitized `-32603` exact id no `data`; 8 MiB replacement keeps id; no huge payload on wire; subsequent requests recover | Server + Boundary cases pass; retained-result mutation cannot change `Reply#json`; outputSchema/structuredContent/isError unchanged; tools-only capabilities and `resources/list` `-32601` | PASS | [content_wire_test.rb](../../test/server/content_wire_test.rb), [output_bound_test.rb](../../test/server/output_bound_test.rb) |
| Real client parsing (pinned ruby-sdk v1.13.1 `87cb94cc`, legacy 2025-11-25) | All five returned content types parse exactly at client, text result unchanged, tools-only capabilities, SDK checkout is pin | PASS on CRuby 3.4.13 / 4.0.10 / 4.1.0: returned types `text,image,audio,resource_link,resource,resource`; raw JSON content blocks parsed exactly (SDK returns raw Hash, no typed renderer — recorded limitation) | PASS | [ruby-sdk-content-client-cruby-3.4.13.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-cruby-3.4.13.log), [ruby-sdk-content-client-cruby-4.0.10.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-cruby-4.0.10.log), [ruby-sdk-content-client-cruby-4.1.0.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-cruby-4.1.0.log) |
| MCP Inspector 2.13.0 checking content blocks | Same client harness coverage or recorded client limitation | NOT RUN for content-block fixture: existing pinned Inspector harness targets fixed example server declarations; authored wire driver + pinned ruby-sdk assertion cover exact wire shape. Not claimed as Inspector content rendering evidence | NOT RUN | [content_wire_test.rb](../../test/server/content_wire_test.rb) |
| CRuby 3.4.13 `tools/check.rb` | Syntax, smoke, probes, product tests, pins, gemspec, notice/embedded digest, public API consumption, doc links all green | `check: all green` at implementation revision 28ed3e2; final 330cdbf delta verified by focused tests/frozen/PI + PR scaffold CI (below) | PASS | [cruby-3.4.13-check.log](2027-01-01-v020-e-content-blocks/cruby-3.4.13-check.log) |
| CRuby 4.0.10 `tools/check.rb` | Same full check | `check: all green` at 28ed3e2; final 330cdbf focused/frozen/PI + PR scaffold CI | PASS | [cruby-4.0.10-check.log](2027-01-01-v020-e-content-blocks/cruby-4.0.10-check.log) |
| CRuby 4.1.0 `tools/check.rb` (primary development runtime) | Same full check | `check: all green` at 28ed3e2; final 330cdbf focused/frozen/PI + PR scaffold CI | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-e-content-blocks/cruby-4.1.0-check.log) |
| CRuby 4.1.0 frozen-string-literal oracle (separate language oracle) | Product contract tests pass at final code 330cdbf | 23 PASS / 0 FAIL | PASS | [cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-e-content-blocks/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 frozen-string-literal oracle comparison (retained) | Product contract tests pass at final code 330cdbf | 23 PASS / 0 FAIL | PASS | [cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-e-content-blocks/cruby-4.0.10-frozen-string-literal.log) |
| Exact RFC 4648 base64 padding regression (FIND-001) | `"Zg==AAAA"`, `"Zg==Zg=="`, `"AAA=AAAA"`, `"AA==AA=="` rejected; valid padded/empty cases preserved | Red before fix, green after; CRuby focused tests and local pinned-Spinel compile/run pass (tracked log); required-target native run still pending | PASS (CRuby/local non-target) | [content_blocks_test.rb](../../test/protocol/content_blocks_test.rb), [pinned-spinel-local-nontarget-content-tests.log](2027-01-01-v020-e-content-blocks/pinned-spinel-local-nontarget-content-tests.log), [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log) |
| Supplemental local non-target pinned Spinel macOS 26 arm64 (NOT one of required targets) | Compile/run wire fixture and content tests under pinned Spinel for development signal | `wire driver (native): 14 PASS / 0 FAIL`; pinned ruby-sdk content client PASS; content tests PASS. Not claimed as macOS 15 arm64 / Ubuntu 24.04 x86-64 evidence | PASS (supplemental, non-target) | [wire-driver-local-nontarget-macos26-arm64.log](2027-01-01-v020-e-content-blocks/wire-driver-local-nontarget-macos26-arm64.log), [ruby-sdk-content-client-local-nontarget-macos26-arm64.log](2027-01-01-v020-e-content-blocks/ruby-sdk-content-client-local-nontarget-macos26-arm64.log) |
| Native product tests macOS 15 arm64 (pinned Spinel, required) | `tools/native_test.rb --require --report ...` + wire-test/sdk-smoke etc in `native.yml` both required legs; per-target status recorded from run | Run 53133487262 dispatched at final code `330cdbf`; status in progress at initial record (updated in follow-up commit after completion) | NOT RUN (in progress) | [native workflow run 53133487262](https://github.com/ttbc-dev/aot_mcp/actions/runs/53133487262) |
| Native product tests Ubuntu 24.04 x86-64 (pinned Spinel, required) | Same run both legs; honest per-target status | Run 53133487262 (`330cdbf`); status in progress at initial record | NOT RUN (in progress) | [native workflow run 53133487262](https://github.com/ttbc-dev/aot_mcp/actions/runs/53133487262) |
| PR scaffold CI CRuby matrix (3.4.13 / 4.0.10 / 4.1.0 + gem checks) | `tools/check.rb` and packaging/installation all green on final PR head | Dispatched/triggered by PR creation; run ID/status added in follow-up commit | NOT RUN (pending PR) | PR scaffold workflow run (recorded in follow-up) |
| Scope/capability guard | No resources capability/endpoints, no decoding/MIME sniff/URI fetch/schema expansion, existing text/structuredContent/outputSchema/isError semantics unchanged, no new dependency/reflection/eval/dynamic require | Protocol/wire tests assert tools-only capabilities and `resources/list` `-32601`; docs/README/API record policy; `lib/aot_mcp/protocol/payload.rb` only static require_relative | PASS | [content_wire_test.rb](../../test/server/content_wire_test.rb), [api-reference.md](../api-reference.md), [README.md](../../README.md) |
| Docs and notice digests | API reference/protocol payloads/boundary/server contract/tool dispatch/README limits updated; notice/embedded digest refreshed; doc links resolve | Updated docs/README; `tools/notice_inventory.rb` + `license_notice_test.rb` + `docs_commands_test.rb` + `clean_runtime_test.rb` PASS; notice self-test PASS | PASS | [final-focused-tests-cruby-4.1.0.log](2027-01-01-v020-e-content-blocks/final-focused-tests-cruby-4.1.0.log) |
| Independent manifest review | pi packet-only review against ADR 0012 and manifest; findings closed red→green | Round 1: FIND-001 medium base64 padding accepted data, FIND-002 low manifest/docs omitted text-bound tightening; both fixed in 330cdbf. Round 2 at 55f5cd8 confirmed both resolved, raised FIND-003 low manifest/revision wording and FIND-004 low protocol-boundary/protocol-core text-bound precision; both fixed in docs/manifest follow-up. No critical findings; no blocked review | PASS (4 fixed, 0 open) | [review-disposition.log](2027-01-01-v020-e-content-blocks/review-disposition.log) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. Native required
targets and PR scaffold CI are in progress/pending at this initial record
and will be updated in the follow-up docs-only commit; no PASS is claimed
before completion. The local macOS 26 arm64 supplemental result is not
a required target.

## Compatibility and maintenance cost

- Text-only results keep the identical wire shape; the v0.2.0 per-block
  1 MiB and total 4 MiB content bounds apply to text blocks/content
  arrays too, so v0.1 oversized text results (previously accepted up to
  the 8 MiB reply bound) now fail closed `-32603`; recorded as a
  limits/migration note for #120 release notes.
- Previously rejected `image`/`audio`/`resource_link`/`resource` handler
  results are now accepted when exactly shaped and bounded; `structuredContent`
  object validation, `outputSchema` conformance (with explicit `isError`
  exemption) and `tools`-only capabilities are unchanged.
- Embedded resource/resource_link results are accepted without advertising
  a `resources` capability or implementing resources endpoints (explicit
  ADR 0012 SHOULD deviation); no client may infer resources endpoints from
  these content blocks. Resources/prompts remain v0.3.0.
- No image/audio decoding, MIME sniffing, URI validation/fetch, schema
  keyword expansion, resource endpoints, HTTP/OAuth/client/modern features,
  new dependency or dynamic loading was added; public content constants/
  value classes match ADR 0012 and final api-reference reconciliation remains
  #120.

## Bounded conclusion

Proven at final code `330cdbf`: the five 2025-11-25 content block types
and typed value classes are validated/serialized with strict shapes,
RFC 4648 base64 syntax, annotations/`_meta` rules and fixed bounds;
invalid/unknown/unsupported/over-bound results fail closed sanitized
`-32603` with original id and no partial serialization; text wire,
structuredContent/outputSchema/isError and tools-only capabilities are
unchanged; frozen/ownership isolation holds; authored product/wire tests,
all three CRuby series, both frozen-string-literal oracles and pinned
ruby-sdk real-client parsing pass; independent pi review findings are
fixed with regression tests. Required pinned-Spinel macOS 15 arm64 +
Ubuntu 24.04 x86-64 native run 53133487262 and PR scaffold CI are being
monitored and will be recorded honestly in the follow-up docs-only commit.

Not claimed here: any PASS for required native targets before their run
completes; Inspector 2.13.0 content rendering; resources capability or
endpoints; image/audio decoding or MIME/URI verification; schema expansion
(ADR 0011); final v0.2.0 API freeze/release (#120).
