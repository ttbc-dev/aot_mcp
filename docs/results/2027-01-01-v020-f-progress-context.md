# Decision result: v0.2.0-F outbound progress notifications and handler notification context

Status: **PASS** for CRuby 3.4.13/4.0.10/4.1.0 checks, the separate
4.1.0 and retained 4.0.10 frozen-string-literal product oracles, the
authored wire driver on CRuby and local pinned-Spinel (macOS 26 arm64
non-target host), and the pinned ruby-sdk progress-token smoke.
Independent pi review round 1 findings are fixed; round 2 timed out
after 600s and is recorded as **blocked review** (not CONVERGED).
Native CI run 1 failed at embedded inventory before the coordinator-
approved MT variant fix; native CI run 2 on the fixed revision is
recorded separately below (updated in the follow-up docs commit once
both target legs complete).

Issue: #117 — v0.2.0-F: Implement outbound progress notifications and
handler notification context. Contract authority:
[ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md)
(issue #114). Deferred contract methods are explicitly documented and
not stubbed: `#cancelled?`, `#deadline_at`, `#deadline_exceeded?` and
bounded execution belong to #118; `#log` and logging utility belong to
#119; final api-reference reconciliation belongs to #120.

## Reproduction

- Date: 2027-01-01 (UTC). Host: macOS arm64 (`arm64-darwin25`, macOS
  26 non-target local host).
- Source revision for CRuby/local evidence:
  `73fceac1c474d43103ff6c9c991ef9826405c3eb` (code/docs/tests/tooling;
  base `origin/main` `4a5aff5fcc84b7a57ba54479b43a479003c11879`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  revision `2025-11-25` (`f440e1ea`), CRuby supported series
  `3.4.13` / `4.0.10` / `4.1.0`, frozen-string-literal oracle `4.1.0`
  (4.0.10 comparison retained), pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`),
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1,
  legacy 2025-11-25 mode).
- Inputs: issue #117 scope/Required Tests/Deliverables; ADR 0012
  handler-context and outbound-progress contract; ADR 0009/0010;
  [api-reference.md](../api-reference.md),
  [server-contract.md](../server-contract.md),
  [session-request-accounting.md](../session-request-accounting.md),
  [server-composition.md](../server-composition.md),
  [tool-dispatch.md](../tool-dispatch.md),
  [embedded-component-inventory.md](../embedded-component-inventory.md);
  authored tests/fixtures under `test/server/progress_test.rb`,
  `test/protocol/progress_payload_test.rb`,
  `test/server/fixtures/wire_fixture.rb`,
  `test/cruby_only/stdio_wire_driver.rb`,
  `test/server/fixtures/progress_fixture.rb`,
  `test/cruby_only/progress_client_smoke.rb`, and updated registry/API/
  server tests. No third-party code/tests/fixtures copied; no goldens
  regenerated; historical result docs untouched.
- Exact CRuby/local commands (run sequentially from the issue worktree;
  logs normalize the local home prefix to `$HOME`):

```sh
RUBY341=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby
SPINEL=$HOME/.local/spinel-master-22e95820/bin/spinel

RUBY="$RUBY34" "$RUBY34" tools/check.rb
RUBY="$RUBY40" "$RUBY40" tools/check.rb
RUBY="$RUBY341" "$RUBY341" tools/check.rb

RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY341" "$RUBY341" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb

"$RUBY341" test/cruby_only/stdio_wire_driver.rb --runtime cruby \
  --server test/server/fixtures/wire_fixture.rb --out .tmp/final-evidence/wire-cruby
"$SPINEL" test/server/fixtures/wire_fixture.rb -I lib -o .tmp/final-evidence/nativecheck/wire_fixture
"$RUBY341" test/cruby_only/stdio_wire_driver.rb --runtime native \
  --bin .tmp/final-evidence/nativecheck/wire_fixture --out .tmp/final-evidence/wire-native

"$SPINEL" test/protocol/progress_payload_test.rb -I lib -o .tmp/final-evidence/nativecheck/progress_payload_test
.tmp/final-evidence/nativecheck/progress_payload_test
"$SPINEL" test/server/progress_test.rb -I lib -o .tmp/final-evidence/nativecheck/progress_test
.tmp/final-evidence/nativecheck/progress_test

"$SPINEL" test/server/fixtures/progress_fixture.rb -I lib -o .tmp/final-evidence/nativecheck/progress_fixture
"$RUBY341" -I "$HOME/.local/src/ruby-sdk/lib" test/cruby_only/progress_client_smoke.rb \
  --runtime cruby --server test/server/fixtures/progress_fixture.rb
"$RUBY341" -I "$HOME/.local/src/ruby-sdk/lib" test/cruby_only/progress_client_smoke.rb \
  --runtime native --bin .tmp/final-evidence/nativecheck/progress_fixture
```

Native target commands (dispatched on pushed branch heads; exact run
IDs/revisions in the observation table and follow-up commit):

```sh
gh workflow run native.yml --ref issue-117-agent
gh run view <run-id> --json databaseId,headSha,status,conclusion,url,workflowName,jobs
```

## Observations

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. Every cited
artifact resolves to a tracked file.

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Scope contract (#117 only) | Additive exact arity-2 `call(arguments, context)`; legacy/optional/variadic unchanged; `HandlerContext` `request_id`/`progress_token`/`progress`; `notifications/progress` validation/monotonicity/ordering/bounds/cleanup; no #118 cancellation/deadline/bounded or #119 logging; deferred methods documented not stubbed | Implemented and tested; capabilities stay exactly `{"tools":{}}`; `respond_to?` guard confirms deferred methods absent | PASS | [progress_test.rb](../../test/server/progress_test.rb), [progress_payload_test.rb](../../test/protocol/progress_payload_test.rb), [api-reference.md](../api-reference.md) |
| Handler signature/context/token exactness | Legacy `call(arguments)` and optional/variadic remain legacy; exact arity-2 receives `HandlerContext`; request_id/progress_token frozen owned exact String/Integer (0, negative, large, empty, no-token); invalid signatures reject atomically | All assertions pass; token/raw notification bytes exact including string/integer/0/negative/large/empty | PASS | [progress_test.rb](../../test/server/progress_test.rb), [tool_registry_test.rb](../../test/registry/tool_registry_test.rb), [public_api_test.rb](../../test/api/public_api_test.rb) |
| Progress validation, monotonicity, optional total/message, inactive/no-token | Invalid/non-finite/non-increasing/total<value/message invalid raise `ArgumentError` before write/state advance; no-token/inactive/closed/detached valid calls return false/write nothing; first value unconstrained | All passed; rejected over-bound/non-increasing did not advance; retained contexts inert | PASS | [progress_test.rb](../../test/server/progress_test.rb), [progress_payload_test.rb](../../test/protocol/progress_payload_test.rb) |
| Ordering, handler raise/invalid result, cleanup, retained contexts, handler-thread serialization | Progress before terminal reply; raise/result-invalid map to sanitized D-7/-32603 after committed progress; state released; handler-scope close at call return/raise; threads serialized without interleaving | All passed; `ThreadedProgressHandler` covers thread-main order, contended equal (one true + one ArgumentError), and post-return deferred worker false/no write | PASS | [progress_test.rb](../../test/server/progress_test.rb) |
| Token reuse/collision and wire exactness/stdout purity | Token reuse fresh sequence; String `"0"` vs Integer `0` distinct; active collision unreachable under one-active model preserving existing `-32600`; no id on notification, no reply to inbound notification, id-bearing -32601 | All passed; direct tracker collision preserves first active id/token and rejects second active `-32600`; collision disposition documented | PASS | [progress_test.rb](../../test/server/progress_test.rb), [session-request-accounting.md](../session-request-accounting.md) |
| Output bound and fatal writer failure | Exact 8,388,608-byte envelope accepted + LF; over-bound raises before write no partial/advance; write/flush failure fatal status 1 no retry/no terminal reply even if rescued; terminal failure after progress; recovery | All passed on CRuby and pinned Spinel local | PASS | [progress_test.rb](../../test/server/progress_test.rb) |
| CRuby 3.4.13 `tools/check.rb` | Full check green: syntax, smoke, probes, product tests (23 entries), pins, gemspec allowlist, tool self-tests, public API consumption, doc links | `check: all green` | PASS | [cruby-3.4.13-check.log](2027-01-01-v020-f-progress-context/logs/cruby-3.4.13-check.log) |
| CRuby 4.0.10 `tools/check.rb` | Same full check | `check: all green` | PASS | [cruby-4.0.10-check.log](2027-01-01-v020-f-progress-context/logs/cruby-4.0.10-check.log) |
| CRuby 4.1.0 `tools/check.rb` (primary development runtime) | Same full check | `check: all green` | PASS | [cruby-4.1.0-check.log](2027-01-01-v020-f-progress-context/logs/cruby-4.1.0-check.log) |
| CRuby 4.1.0 frozen-string-literal oracle | Product contract tests pass under `RUBYOPT=--enable-frozen-string-literal` | 23/23 product entries PASS | PASS | [cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-f-progress-context/logs/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 frozen-string-literal oracle comparison | Retained comparison product contract tests pass | 23/23 product entries PASS | PASS | [cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-f-progress-context/logs/cruby-4.0.10-frozen-string-literal.log) |
| Authored wire driver (CRuby, real pipes) | Exact notifications/progress raw bytes/no id/token echo/no-token silence/ordering/handler raise/reuse/inbound silence/clean exit & stdout purity; verifier self-test | Self-test 25 ok; 14 PASS / 0 FAIL including `progress_notifications` | PASS | [wire-driver-cruby.log](2027-01-01-v020-f-progress-context/logs/wire-driver-cruby.log), [summary](2027-01-01-v020-f-progress-context/logs/wire-driver-cruby-summary.json), [transcript](2027-01-01-v020-f-progress-context/logs/wire-driver-cruby-transcript.jsonl) |
| Local pinned Spinel (macOS 26 arm64 non-target) progress product tests | `progress_payload_test.rb` and `progress_test.rb` compile and pass | Both compile and print PASS | PASS | [compile payload](2027-01-01-v020-f-progress-context/logs/spinel-local-progress-payload-compile.log), [run payload](2027-01-01-v020-f-progress-context/logs/spinel-local-progress-payload-run.log), [compile progress](2027-01-01-v020-f-progress-context/logs/spinel-local-progress-test-compile.log), [run progress](2027-01-01-v020-f-progress-context/logs/spinel-local-progress-test-run.log) |
| Local pinned Spinel wire driver (macOS 26 arm64 non-target) | Compiled fixture passes all 14 external-pipe cases including progress exact bytes | `wire driver (native): 14 PASS / 0 FAIL` | PASS (local non-target only) | [native log](2027-01-01-v020-f-progress-context/logs/wire-driver-native-local-macos26.log), [summary](2027-01-01-v020-f-progress-context/logs/wire-driver-native-local-macos26-summary.json), [transcript](2027-01-01-v020-f-progress-context/logs/wire-driver-native-local-macos26-transcript.jsonl), [compile](2027-01-01-v020-f-progress-context/logs/spinel-local-wire-fixture-compile.log) |
| Pinned ruby-sdk real-client progress-token smoke (CRuby + local pinned Spinel) | Legacy-mode SDK client sends string/integer/no progressToken calls against progress fixture, tolerates interleaved notifications, receives exact final results; SDK commit matches pin | Both runs PASS; exact progress observation limitation recorded (SDK stdio skips notification frames and exposes no progress callback; authored wire driver owns exact bytes) | PASS | [sdk CRuby](2027-01-01-v020-f-progress-context/logs/sdk-progress-cruby.json), [sdk native local](2027-01-01-v020-f-progress-context/logs/sdk-progress-native-local-macos26.json) |
| Native CI run 1 (macOS 15 arm64 + Ubuntu 24.04 x86-64) | Compile/run product tests, dist verify, clean runtime/embedded inventory, wire-test, sdk-smoke | **FAIL** on both targets at clean-runtime embedded inventory: unexpected linked package object `packages/json/sp_json_mt.o` caused by HandlerContext/ToolDispatch `Mutex` selecting pinned Spinel MT runtime (`libspinel_rt_mt.a` + `sp_json_mt.o`). Coordinator decision accepted pinned MT variant with unchanged source/license; fixed in `73fceac` with dynamic actual-path inventory and MT/unknown-object fixtures | FAIL (fixed in follow-up revision) | [native run 1 summary](2027-01-01-v020-f-progress-context/logs/native-run-1-53129895878.json), [review disposition](2027-01-01-v020-f-progress-context/review-disposition.log) |
| Native CI run 2 on `73fceac` (macOS 15 arm64 + Ubuntu 24.04 x86-64) | Same required native legs on fixed revision | Run `53132202286` dispatched on `73fceac1c474d43103ff6c9c991ef9826405c3eb`; status/statuses updated in follow-up docs commit | NOT RUN / pending at initial PR commit (being monitored; updated in follow-up commit) | [review disposition](2027-01-01-v020-f-progress-context/review-disposition.log) |
| Embedded inventory MT variant + unknown rejection | Accept exactly one of `packages/json/sp_json.o` / `sp_json_mt.o` and one of `libspinel_rt.a` / `libspinel_rt_mt.a`; record actual object/archive/source paths; reject unknown object/archive and both JSON objects; docs/digests updated | `clean_runtime_test: PASS` with MT, unknown object, both-object and unexpected-archive controls; `notice_inventory: PASS (source)` and self-test 40/40; check runs all green | PASS | [embedded-component-inventory.md](../embedded-component-inventory.md), [complete logs](2027-01-01-v020-f-progress-context/logs/cruby-4.1.0-check.log) |
| Independent pi review round 1 | Manifest/invariant/risk/test alignment; report only material findings | 3 findings: FIND-001 medium fixed (`close_handler_scope` + handler-thread tests); FIND-002 low docs fixed; FIND-003 low manifest behavior_changes fixed; manifest check with findings passed | PASS (findings fixed) | [review disposition](2027-01-01-v020-f-progress-context/review-disposition.log) |
| Independent pi review round 2 (findings recheck) | Confirm fixes and close findings | Reviewer timed out after 600s under host load; classified **blocked review** (not CONVERGED), no blind retry; local self-review + manifest check confirm fixes | NOT RUN / TIMEOUT (blocked review) | [review disposition](2027-01-01-v020-f-progress-context/review-disposition.log) |
| Scope/docs/limits/packaging | api-reference, server-contract, session-request-accounting, server-composition, tool-dispatch, README limits, embedded inventory, gem allowlist, notice digest updated; deferred #118/#119 documented; docs links pass | All updated; check doc links pass all three CRuby series; notice inventory source pass | PASS | [api-reference.md](../api-reference.md), [server-contract.md](../server-contract.md), [README.md](../../README.md), [logs](2027-01-01-v020-f-progress-context/logs/cruby-4.1.0-check.log) |

Statuses summary: CRuby 3.4.13/4.0.10/4.1.0 PASS; 4.1.0 and
4.0.10 frozen-string-literal product oracles PASS; local pinned-Spinel
macOS 26 arm64 (non-target) progress tests/wire driver/sdk smoke PASS;
native run 1 FAIL on both targets at embedded inventory (root cause
fixed); native run 2 on `73fceac` pending/in-progress at this initial PR
commit and updated in the follow-up docs commit. A CRuby or local
non-target pass is never claimed as a required native target pass.

## Compatibility and maintenance cost

- Additive v0.2.0 API: existing v0.1.x `call(arguments)` handlers,
  error channels, capabilities (`{"tools":{}}`), token admission and
  server behavior are unchanged. New `call(arguments, context)` exact
  arity-2 handlers receive `AotMCP::HandlerContext`; optional/variadic
  signatures remain legacy. `ProgressParams`,
  `validate_progress_params` and `build_progress_params` are additive
  payload helpers per ADR 0012.
- New internal concurrency/ordering cost: per-request `HandlerContext`
  owns a `Mutex` coordinating progress emissions, handler-scope close and
  terminal commit; pinned Spinel therefore selects its MT runtime/JSON
  variant (`libspinel_rt_mt.a` + `sp_json_mt.o`, compiled from the same
  source with `-DSP_THREADS`) with unchanged source/license obligations.
  The embedded inventory now records the actual variant paths/digests and
  fails closed on other objects/archives; fresh candidate distribution
  inventory is carried to #120.
- Deferred contract surface is explicit: `#cancelled?`, `#deadline_at`,
  `#deadline_exceeded?` and bounded execution belong to #118; `#log` and
  logging utility belong to #119; final API reference reconciliation and
  release-note/README consolidation belong to #120. No placeholder
  methods are shipped.
- Review cost: pi round 1 fixed three findings; round 2 blocked on
  timeout under host load; PR review and subsequent CI/shadow review
  remain required before merge.

## Bounded conclusion

Proven on the tested CRuby series and local pinned non-target Spinel:
context-aware handler invocation, exact request ID/token ownership,
progress argument validation (finite number, total >= value, String
message), strict monotonicity and fresh token reuse sequences, canonical
no-id `notifications/progress` envelopes with exact token echo through
the single synchronous writer before the terminal reply, no-token and
inactive/closed/detached suppression, handler-thread serialization and
handler-scope closure at call return/raise, cleanup on raise/invalid
result/close, 8 MiB envelope bound and pre-write rejection, fatal
writer/flush failure status 1 with no retry/terminal reply even when
rescued, and recovery after non-fatal errors; legacy handler/error/
token/capability behavior remains unchanged. The embedded inventory
accepts only the pinned Spinel non-MT or MT runtime/JSON variant with
dynamic actual paths and rejects unknown variants, verified by fixtures
and focused self-tests.

Not yet proven at this initial PR commit: required native target CI on
macOS 15 arm64 and Ubuntu 24.04 x86-64 for the fixed `73fceac` revision
(run `53132202286` is monitored and will be recorded in the follow-up
docs commit/PR body); external pi review round 2 did not return
(blocked/timeout) and is reported honestly rather than as CONVERGED.
