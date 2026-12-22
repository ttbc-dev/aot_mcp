# Experiment result: M2-H wire contracts, real MCP client interop and M2 gate evidence

Status: PASS on every executed leg — CRuby 4.0.10, CRuby 3.4.13, the
4.0.10 frozen-string-literal oracle, pinned Spinel `22e95820` native
product tests, the authored wire matrix and the real pinned ruby-sdk
client on macOS arm64 (local + CI) and Linux x86-64 (CI). **M2 sign-off
is not claimed by this document**: two scoped conditions named under
"Open conditions for sign-off" require explicit maintainer acceptance.

Issue: #47 — M2-H: Gate M2 with product wire contracts and real MCP
client interop. Verified source revision: `80ebc43` plus the
shadow-verdict fix commits `239a475`/`0101500` closing verdict
`dcd82060e50b`, plus the round-2 verdict-fix commit closing verdict
`41b73412c0a8` (branch `issue-47-agent`, stacked on `issue-46-agent`
`a9cd171` and `issue-45-agent` `68572c6` because PR #57/#59 are
converged but unmerged and the user directed implementing the next
task as a hand-off). The round-1 fix commit changes product behavior
and the wire driver: `serve_admitted` in `lib/ruby_mcp/server.rb` now
answers the rejections decidable from the M1 params-validation
outcome (invalid or unsupported params, validator failure,
task-augmented call) without consuming an active record, with
regression assertions added to `test/server/server_test.rb`; and the
wire driver's `Session#write` raises on deadline expiry or
EPIPE/IOError instead of returning an ignored `false`, covered by a
new write-deadline self-test control (24 → 25 controls). The round-2
fix adds `RequestTracker#discard` — the pending-ID consumption
transition for requests answered without active work — and calls it
on every no-start reply path (the pre-dispatch gate, `Lifecycle::Error`
and the defensive outcome branch in `handle_request`), with unit and
composition coverage in `test/session/request_tracker_test.rb` and
`test/server/server_test.rb`. Evidence recency: every local leg below
was re-recorded at the round-2 fix head — `ruby tools/check.rb` on
CRuby 4.0.10 and 3.4.13, the frozen-string-literal oracle product
tests, the pinned-Spinel native product tests, the wire driver
(25/25 self-test, 13/13 CRuby and 13/13 native) and the real SDK
client smoke (CRuby 4.0.10/3.4.13 and the compiled native binary).
The deterministic legs re-produced byte-identical logs at the
round-2 fix head (`b25d36c`), so a local-leg file below that is
unchanged from `efecbf2` is itself the fix-head recording (the CI
logs cited in the table remain the pre-fix `80ebc43` recordings).
Versus the original `efecbf2` evidence the differences are
exactly two kinds: the wire-driver log gained the round-1
driver's 25th self-test control (one new control case plus the
24 → 25 count line), and the timing-bearing artifacts
(`summary-{cruby,native}.json`, `transcript-{cruby,native}.jsonl`)
carry new timings. The dispatched CI legs still cite the pre-fix
`80ebc43` run and are annotated pre-fix in the table (their
self-test counts show 24/24). The evidence commit `efecbf2` itself
added no `lib/`, `test/`, `examples/` or workflow changes on top of
`80ebc43`; the product-changing verdict fixes described above landed
after it, which is why local legs were re-recorded at the fix head
and the dispatched CI legs are annotated pre-fix.

## Reproduction

- Date: 2026-12-21; local legs re-recorded at the round-2 verdict-fix
  head on 2026-12-22.
- Hosts: local macOS arm64 (`arm64-darwin25`); CI legs
  `blacksmith-6vcpu-macos-15` (macOS arm64) and
  `blacksmith-2vcpu-ubuntu-2404` (Linux x86-64) from the dispatched
  pinned-Spinel run
  [50802353876](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50802353876)
  on `issue-47-agent` at `80ebc43` (workflow_dispatch, #21 spend
  policy).
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  CRuby 4.0.10 (development pin and frozen-string-literal oracle),
  CRuby 3.4.13 (compatibility series), Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`), Ruby
  SDK `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1, legacy
  2025-11-25 client mode, harness-only; `json_schemer` 2.5.0 as its
  client dependency).
- Inputs: authored wire driver
  [test/cruby_only/stdio_wire_driver.rb](../../test/cruby_only/stdio_wire_driver.rb)
  (13 cases + 25 verifier self-test controls; the CI legs ran the
  pre-fix 24-control driver), library-backed wire
  fixture [test/server/fixtures/wire_fixture.rb](../../test/server/fixtures/wire_fixture.rb)
  composing the real `RubyMCP::Server`, real-client smoke
  [test/cruby_only/sdk_client_smoke.rb](../../test/cruby_only/sdk_client_smoke.rb)
  driving [examples/stdio_server.rb](../../examples/stdio_server.rb)
  (and its compiled native binary). Expectations are authored from the
  pinned 2025-11-25 spec and [server-contract.md](../server-contract.md)
  / [protocol-core.md](../protocol-core.md); the `-32700/-32600` omitted
  `id` expectation is the pinned M1 policy `pc-rsp-unreadable-id`
  (D-1: `id` member absent, never `null` — an explicit recorded
  divergence from the JSON-RPC 2.0 null convention). M0-E slice code is
  not loaded.

Exact commands:

```sh
RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY=$RUBY ruby tools/check.rb
RUBY=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby \
  ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  RUBY=$RUBY $RUBY tools/product_test.rb
ruby tools/native_test.rb
RUBY=$RUBY make wire-test
RUBY=$RUBY make sdk-smoke
RUBY=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby \
  -I $HOME/.local/src/ruby-sdk/lib test/cruby_only/sdk_client_smoke.rb \
  --runtime cruby --server examples/stdio_server.rb
gh workflow run native.yml --ref issue-47-agent   # Linux + macOS CI legs
```

- Deadlines (M2-A): idle ping reply 1 s, silence window 1 s, ordinary
  reply/write/exit 10 s; write nonblocking with 10 s deadline. Wire
  bounds: 1 MiB input, 8,388,608 output bytes excluding LF.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `ruby tools/check.rb` (CRuby 4.0.10) | all green | all green; 18/18 product tests PASS | PASS | [check-cruby-4.0.10.txt](2026-12-21-m2-h-wire-gate/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` (CRuby 3.4.13) | all green | all green; 18/18 product tests PASS | PASS | [check-cruby-3.4.13.txt](2026-12-21-m2-h-wire-gate/check-cruby-3.4.13.txt) |
| Product tests, CRuby 4.0.10 frozen-string-literal oracle | 18/18 PASS | 18/18 PASS | PASS | [product-tests-cruby-4.0.10-frozen-oracle.txt](2026-12-21-m2-h-wire-gate/product-tests-cruby-4.0.10-frozen-oracle.txt) |
| Native product tests, pinned Spinel `22e95820`, macOS arm64 (local) | 18/18 PASS | 18/18 PASS | PASS | [native-product-tests-macos-arm64.txt](2026-12-21-m2-h-wire-gate/native-product-tests-macos-arm64.txt) |
| Native product tests, pinned Spinel, macOS CI leg | 18/18 PASS | 18/18 PASS — recorded at pre-fix `80ebc43` | PASS (pre-fix head; local leg re-run at fix head) | [ci-macos-native-test.log](2026-12-21-m2-h-wire-gate/ci-macos-native-test.log) |
| Native product tests, pinned Spinel, Linux x86-64 CI leg | 18/18 PASS | 18/18 PASS (`x86_64-linux`) — recorded at pre-fix `80ebc43` | PASS (pre-fix head) | [ci-ubuntu-native-test.log](2026-12-21-m2-h-wire-gate/ci-ubuntu-native-test.log) |
| Authored wire driver + verifier self-test, CRuby fixture (macOS arm64 local) | 25/25 self-test; 13/13 PASS | 25/25; 13/13 PASS | PASS | [wire-driver-macos-arm64.txt](2026-12-21-m2-h-wire-gate/wire-driver-macos-arm64.txt), [summary](2026-12-21-m2-h-wire-gate/summary-cruby.json), [transcript](2026-12-21-m2-h-wire-gate/transcript-cruby.jsonl) |
| Authored wire driver, compiled pinned Spinel fixture (macOS arm64 local) | 13/13 PASS | 13/13 PASS | PASS | [wire-driver-macos-arm64.txt](2026-12-21-m2-h-wire-gate/wire-driver-macos-arm64.txt), [summary](2026-12-21-m2-h-wire-gate/summary-native.json), [transcript](2026-12-21-m2-h-wire-gate/transcript-native.jsonl), [compile log](2026-12-21-m2-h-wire-gate/native.compile.log) |
| Authored wire driver + self-test, macOS CI leg | 24/24; 13/13 CRuby; 13/13 native | all PASS — recorded at pre-fix `80ebc43` | PASS (pre-fix head; local leg re-run at fix head) | [ci-macos-wire-test.log](2026-12-21-m2-h-wire-gate/ci-macos-wire-test.log) |
| Authored wire driver + self-test, Linux x86-64 CI leg | 24/24; 13/13 CRuby; 13/13 native | all PASS — recorded at pre-fix `80ebc43` | PASS (pre-fix head) | [ci-ubuntu-wire-test.log](2026-12-21-m2-h-wire-gate/ci-ubuntu-wire-test.log) |
| Real SDK client smoke, CRuby 4.0.10 (macOS arm64 local) | PASS | PASS (SDK 1.13.1 @ `87cb94cc`, pin match) | PASS | [sdk-smoke-cruby-4.0.10.json](2026-12-21-m2-h-wire-gate/sdk-smoke-cruby-4.0.10.json) |
| Real SDK client smoke, CRuby 3.4.13 (macOS arm64 local) | PASS | PASS | PASS | [sdk-smoke-cruby-3.4.13.json](2026-12-21-m2-h-wire-gate/sdk-smoke-cruby-3.4.13.json) |
| Real SDK client smoke, compiled pinned native binary (macOS arm64 local) | PASS | PASS | PASS | [sdk-smoke-native-macos-arm64.json](2026-12-21-m2-h-wire-gate/sdk-smoke-native-macos-arm64.json), [compile log](2026-12-21-m2-h-wire-gate/sdk-native.compile.log) |
| Real SDK client smoke, macOS CI leg (CRuby + native) | 2× PASS | 2× PASS — recorded at pre-fix `80ebc43` | PASS (pre-fix head; local leg re-run at fix head) | [ci-macos-sdk-smoke.log](2026-12-21-m2-h-wire-gate/ci-macos-sdk-smoke.log) |
| Real SDK client smoke, Linux x86-64 CI leg (CRuby + native) | 2× PASS | 2× PASS — recorded at pre-fix `80ebc43` | PASS (pre-fix head) | [ci-ubuntu-sdk-smoke.log](2026-12-21-m2-h-wire-gate/ci-ubuntu-sdk-smoke.log) |
| Wire driver measurements (macOS arm64 local) | idle ping < 1 s; slow reply ≈ 1.5 s; ping during work ≥ 1.4 s | CRuby: idle 0 ms, slow 1506 ms, ping-during-work 1506 ms; native: 0 ms / 1506 ms / 1504 ms | PASS (limit recorded) | [summary-cruby.json](2026-12-21-m2-h-wire-gate/summary-cruby.json), [summary-native.json](2026-12-21-m2-h-wire-gate/summary-native.json) |
| Linux x86-64 local host run | PASS | not executed on this host (CI leg above covers it) | NOT RUN (local only) | — |

### Wire matrix cases (13 cases × CRuby and compiled native fixture)

`handshake_and_duplicate_init`, `ping_idle_latency`,
`listing_and_calls`, `validated_inputs_and_error_channels`,
`invocation_negative_controls`, `handler_failure_isolation`,
`bad_result_sanitized`, `silence_frames`, `frame_recovery`,
`duplicate_ids_and_types`, `cancellation_race`, `ping_during_long_work`,
`clean_shutdown`. Negative controls (`--self-test`, 25 checks) prove
every expectation predicate rejects wrong ID, wrong code, wrong channel,
`result`+`error`, malformed error objects, invalid results, missing
replies within deadline and unexpected extra replies.

## Compatibility and maintenance cost

- The M2-H gate work is verification tooling — the new Makefile targets
  (`wire-test`, `sdk-smoke`) and two required pinned-Spinel CI steps
  (native.yml, main-push/dispatch only per #21) add one fixture compile
  + ~4 s of measured handler sleep per platform — but the branch is not
  verification-only: the shadow-verdict fix commits change product
  behavior in `lib/ruby_mcp/server.rb` (params-outcome rejections are
  answered without consuming an active record) and
  `lib/ruby_mcp/session/request_tracker.rb` (the new `discard`
  pending-ID consumption transition), and add regression assertions in
  `test/server/server_test.rb` and
  `test/session/request_tracker_test.rb`. The
  `make check` product-test entry count still stays 18/18 (the new
  assertions live inside the existing test entries).
- The SDK client is a harness-only dependency at the recorded pin; the
  smoke enforces `sdk_checkout_is_pin` (resolved checkout HEAD must
  equal `docs/pins/toolchain.json` `research.ruby_sdk.commit`) so a
  drifted checkout fails loudly. SDK success is interop evidence, not
  conformance — the authored wire driver owns protocol conformance.
- Synchronous execution limits are empirically confirmed, not assumed:
  an idle ping answers in ~0 ms, while a ping queued behind or sent
  during 1.5 s of handler work is answered only after the tool reply
  (~1.51 s), and a cancellation notification received during work stays
  unread until the reply is flushed (the slow reply still arrives and
  the session stays usable).

## Open conditions for sign-off

| Condition | Evidence | Disposition needed |
| --- | --- | --- |
| Prompt ping during long/blocked handler work | Measured above: idle 0 ms; during 1.5 s work 1506 ms (queued behind the reply). The M2-A contract calls this a mandatory gate, not an approved deviation. | Maintainer acceptance of the scoped synchronous-model limit (or a revised execution model) before M2 sign-off. |
| Completed-ID reuse rejection and 4,096-ID / 4 MiB seen-history cap | Implemented as proposed #40 policy (server rejects completed IDs `-32600`, hard cap closes after final flush); beyond the pinned spec's sender-side rule. | Maintainer disposition of the policy before sign-off. |
| Pinned tools security requirements (access control, rate limiting, output sanitization) | #44/#46 own validation and sanitized wire outcomes; consumers remain responsible for access control/rate limits in trusted local stdio. | Review/acceptance at the M2 gate. |

## Bounded conclusion and M3 hand-off

Proven on every required leg: the M2 product server (actual
`RubyMCP::Server` composition) satisfies the authored wire contract with
exact IDs and channels, silence semantics, frame recovery, invocation
isolation, sanitization and clean shutdown on CRuby 3.4.13/4.0.10, the
frozen-string-literal oracle and the pinned Spinel native binary on
macOS arm64 and Linux x86-64; and the pinned official ruby-sdk client
completes initialize → initialized → list → call against the product
example server on both CRuby series and both native platforms.

**M3 hand-off (actual surface at the round-2 verdict-fix head on
`issue-47-agent`)**:
- Public entry points (provisional until M4): `RubyMCP::Server`
  (`new(server_info:, instructions:)`, `register`, `seal`, `serve_stdio`
  returning 0/1), `RubyMCP::ToolRegistry`, `RubyMCP::ToolDispatch`,
  `RubyMCP::Transport::Stdio`, `RubyMCP::Session::Lifecycle`,
  `RubyMCP::Session::RequestTracker`, and `RubyMCP::Protocol::*` /
  `RubyMCP::Schema::*`; example consumer entry point
  `examples/stdio_server.rb` with three tools (`echo`, `status`,
  `word_count`).
- Feature limits: MCP 2025-11-25 stdio server surface only
  (`initialize`, `notifications/initialized`, `ping`, `tools/list`,
  `tools/call`, `notifications/cancelled`, `notifications/progress`);
  text-only content blocks; single-page `tools/list` (cursor tolerated,
  never emitted); one active request; synchronous single-reader/writer
  loop; 1 MiB input / 8 MiB output bounds; 4,096-ID / 4 MiB seen-history
  cap; no HTTP/OAuth/client/resources/prompts/sampling/tasks/new
  discovery generation.
- Runtime support claims: CRuby 3.4.x and 4.0.x (3.4.13 and 4.0.10
  tested); pinned Spinel `22e95820` native binaries on macOS arm64 and
  Linux x86-64 (executed, not only compiled).
- Open conditions carried to M3: the table above (ping limit,
  completed-ID policy, consumer security responsibilities); M3 owns
  packaging/distribution, clean-runtime verification, measurement and
  the broader external-client/parity matrix (#60–#66); M4 owns API
  freeze, licensing and public release (#67–#73). No M3 distribution
  claim is made here.
