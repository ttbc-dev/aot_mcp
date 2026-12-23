# Experiment result: remove lifetime request-ID history cap before v0.1.0

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10
`--enable-frozen-string-literal` and pinned Spinel `22e95820`
(`master-22e95820`) native macOS arm64; Linux x86-64 **NOT RUN**
locally; post-change #63/#64/#65 candidate reruns **NOT RUN** (those
issues are still open — their final evidence must consume a candidate
rebuilt after this change under #62's immutable binding).

Issue: #79 — M3: Remove lifetime request-ID history cap before v0.1.0.
Replaces the provisional #40/#42 completed-ID rejection and lifetime
4,096-ID / 4 MiB seen-history cap with bounded outstanding-request
accounting only (one pending ID slot, one active record), per the
maintainer direction of 2026-12-23. Contract updates:
[protocol-core.md](../protocol-core.md) (`pc-id-uniqueness`, D-5),
[server-contract.md](../server-contract.md) "Identity and bounded
outstanding accounting", [session-request-accounting.md](../session-request-accounting.md),
[m3-distribution-contract.md](../m3-distribution-contract.md),
[server-composition.md](../server-composition.md),
[roadmap.md](../roadmap.md), [AGENTS.md](../../AGENTS.md),
[README.md](../../README.md) and the packaged support boundary in
[tools/package.sh](../../tools/package.sh).

## Reproduction

- Date: 2026-12-23
- Host (local legs): macOS arm64 (Darwin 25.6.0, arm64-darwin25)
- Source revision: `e9ab46caa3bf15e51d9a4149611d2f40bbaf50a1` (clean
  tree at the candidate build; later commits in this PR touch only
  `test/cruby_only/long_session_rss.rb` and `docs/results/**`, not the
  packaged `lib/**` / `examples/**` source tree or packaging inputs;
  ancestry, later-diff and `tools/package.sh` last-change commit are
  recorded in
  [git-ancestry.txt](2026-12-23-request-id-history-removal/git-ancestry.txt)).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.13, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel` (resolved binary SHA256
  `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`),
  protocol `2025-11-25`. Runtime versions:
  [cruby-versions.txt](2026-12-23-request-id-history-removal/cruby-versions.txt).
- Exact commands:

  ```sh
  mise exec ruby@4.0.10 -- make check
  mise exec ruby@3.4.13 -- make check
  RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.0.10 -- ruby tools/product_test.rb
  mise exec ruby@4.0.10 -- make native-test REQUIRE=1
  mise exec ruby@4.0.10 -- make native-smoke
  mise exec ruby@4.0.10 -- make native-probes
  mise exec ruby@4.0.10 -- make server-test
  mise exec ruby@4.0.10 -- make wire-test
  mise exec ruby@4.0.10 -- make sdk-smoke
  mise exec ruby@4.0.10 -- ruby test/cruby_only/long_session_rss.rb
  mise exec ruby@3.4.13 -- ruby test/cruby_only/long_session_rss.rb
  mise exec ruby@4.0.10 -- ruby test/cruby_only/long_session_rss.rb \
    --bin build/dist/mcp-example-server-0.0.0-darwin-arm64/bin/mcp-example-server
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" mise exec ruby@4.0.10 -- make dist
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" mise exec ruby@4.0.10 -- make dist-inspect
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" mise exec ruby@4.0.10 -- make dist-smoke
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" REQUIRE=1 mise exec ruby@4.0.10 -- make dist-verify
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" ./tools/dist_verify.sh \
    "$(./tools/dist_name.sh)" \
    --manifest docs/results/2026-12-23-request-id-history-removal/verification-manifest.json \
    --out .tmp/dist-verify-recorded --require
  ruby tools/dist_evidence.rb \
    --manifest docs/results/2026-12-23-request-id-history-removal/verification-manifest.json \
    --inventory docs/results/2026-12-23-request-id-history-removal/evidence-inventory.json \
    --report docs/results/2026-12-23-request-id-history-removal/verification-manifest.json \
    --out docs/results/2026-12-23-request-id-history-removal/evidence-aggregate.json \
    --require
  ```

- Authored test provenance: all tests are original plain-Ruby assertions
  against the actual `lib/` modules; no third-party code, tests or
  fixtures were copied. New:
  [test/server/long_session_test.rb](../../test/server/long_session_test.rb)
  (wire regression through `Server`/`Transport::Stdio`) and
  [test/cruby_only/long_session_rss.rb](../../test/cruby_only/long_session_rss.rb)
  (CRuby-only RSS observation harness). Intentionally changed tests
  (documented contract change: completed-ID reuse is no longer
  rejected; duplicate pending/active IDs remain `-32600`):
  [test/session/request_tracker_test.rb](../../test/session/request_tracker_test.rb),
  the completed-ID section of
  [test/server/server_test.rb](../../test/server/server_test.rb), and
  the `duplicate_ids` / `duplicate_ids_and_types` /
  `invocation_negative_controls` cases of
  [test/cruby_only/stdio_server_driver.rb](../../test/cruby_only/stdio_server_driver.rb)
  and
  [test/cruby_only/stdio_wire_driver.rb](../../test/cruby_only/stdio_wire_driver.rb)
  (case names kept for the recorded case list; expectations now assert
  fresh-request handling).

## Observations (macOS arm64, local)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green, 19 product entries | all green incl. 19 product entries | PASS | [check-cruby-4.0.10.txt](2026-12-23-request-id-history-removal/check-cruby-4.0.10.txt) |
| `make check` @ CRuby 3.4.13 | all legs green, 19 product entries | all green incl. 19 product entries | PASS | [check-cruby-3.4.13.txt](2026-12-23-request-id-history-removal/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 19/19 product entries PASS (separate language oracle, ADR 0004) | 19/19 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-23-request-id-history-removal/check-cruby-4.0.10-frozen-string-literal.txt) |
| `make native-test REQUIRE=1` (pinned Spinel, macOS arm64) | every entry compiled+ran | 19/19 PASS (4 cruby_only excluded); `long_session_test` and `request_tracker_test` compiled and ran natively | PASS | [native-test.log](2026-12-23-request-id-history-removal/native-test.log) |
| `make native-smoke` (pinned Spinel) | `smoke: PASS` | PASS | PASS | [native-smoke.log](2026-12-23-request-id-history-removal/native-smoke.log) |
| `make native-probes` (pinned Spinel) | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes.log](2026-12-23-request-id-history-removal/native-probes.log) |
| `make server-test` (CRuby + native external pipes) | 9 cases each runtime | 9/9 CRuby PASS, 9/9 native PASS (updated completed-ID expectations) | PASS | [server-test.log](2026-12-23-request-id-history-removal/server-test.log) |
| `make wire-test` (CRuby + native external pipes) | 25 self-test controls + 13 cases each runtime | 25/25 controls PASS, 13/13 CRuby PASS, 13/13 native PASS (updated completed-ID expectations) | PASS | [wire-test.log](2026-12-23-request-id-history-removal/wire-test.log) |
| `make sdk-smoke` (pinned ruby-sdk `87cb94cc` v1.13.1, CRuby + native) | connect/list/call/error/close checks PASS | 12/12 checks PASS on CRuby and native | PASS | [sdk-smoke.log](2026-12-23-request-id-history-removal/sdk-smoke.log) |
| Long-session wire regression (`long_session_test`) | one uninterrupted initialized session: 4,300 valid distinct requests (>4,096), cumulative ID bytes 4,545,190 (>4 MiB), mixed ping/tools calls + invalid classified requests + string/integer/large/Unicode IDs + reused early IDs + final valid tool call; every reply exact ID/channel; clean EOF status 0; no pending/active state at any frame boundary or after EOF; handler always under its own active record with no pending ID | all assertions PASS on CRuby 4.0.10, 3.4.13, FSL and native | PASS | included in [check-cruby-4.0.10.txt](2026-12-23-request-id-history-removal/check-cruby-4.0.10.txt), [native-test.log](2026-12-23-request-id-history-removal/native-test.log) |
| Long-session RSS observation — CRuby 4.0.10 in-process | post-GC RSS observation at checkpoints, separate from hard state bounds | 20,528 KiB start; 23,344 KiB @100, 23,344 @1,000, 23,488 @2,000, 23,568 @3,000, 23,904 @4,200; 23,968 KiB end (≈3.4 MiB total growth incl. runtime/allocator warm-up; ≈0.6 MiB from 100→4,200 requests) | PASS (observation) | [long-session-rss-cruby-4.0.10.json](2026-12-23-request-id-history-removal/long-session-rss-cruby-4.0.10.json) |
| Long-session RSS observation — CRuby 3.4.13 in-process | same | 18,848 KiB start; 21,824 @100, 21,968 @1,000, 22,240 @2,000, 22,240 @3,000, 22,256 @4,200; 22,256 KiB end (≈3.3 MiB warm-up; ≈0.4 MiB from 100→4,200) | PASS (observation) | [long-session-rss-cruby-3.4.13.json](2026-12-23-request-id-history-removal/long-session-rss-cruby-3.4.13.json) |
| Long-session RSS observation — native binary macOS arm64 | time-sampled child RSS after initialize reply while the session runs (observation, not a hard bound) | samples `[5024, 5584, 5712, 5728, 5728]` KiB (steady ≈5.6 MiB); exit 0; 4,302 replies | PASS (observation) | [long-session-rss-native-darwin-arm64.json](2026-12-23-request-id-history-removal/long-session-rss-native-darwin-arm64.json) |
| Rebuilt candidate artifact (clean tree `e9ab46c`) | deterministic name, product-lib binary, build manifest | `mcp-example-server-0.0.0-darwin-arm64.tar.gz` sha256 `c4db02ab94b318c8166f395f87c7d6b6c3a786d4ef38b790554e555887513ba3` (1,153,545 bytes); binary sha256 `dbe95d938dad472e0f0a8f84ac7549ae5b4d9d7b29918a922ada4050b54188da` (2,757,696 bytes); source tree sha256 `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2` | PASS | [dist-build.log](2026-12-23-request-id-history-removal/dist-build.log), [package-manifest.json](2026-12-23-request-id-history-removal/package-manifest.json) |
| Packaged support boundary text | rebuilt candidate README.txt states bounded pending/active ID accounting and client-side non-reuse with no lifetime detection/replay protection | extracted README support section contains the updated text | PASS | [packaged-support-boundary.txt](2026-12-23-request-id-history-removal/packaged-support-boundary.txt) |
| Rebuilt candidate inspect + clean smoke | whitelist, host ABI, dependency allowlist, `env -i` outside-checkout product session | whitelist ok; host ABI gate PASS; Mach-O arm64; libSystem only; product oracle PASS | PASS | [dist-inspect.log](2026-12-23-request-id-history-removal/dist-inspect.log), [dist-smoke.log](2026-12-23-request-id-history-removal/dist-smoke.log) |
| Rebuilt candidate `dist-verify REQUIRE=1` (#62 binding) | build-manifest → inspect → clean-smoke → cruby-source all PASS bound to one candidate, before/after integrity unchanged | 4/4 checks PASS; tarball/binary/source-tree before/after hashes equal; `integrity.unchanged: true` | PASS | [dist-verify.log](2026-12-23-request-id-history-removal/dist-verify.log), [verification-manifest.json](2026-12-23-request-id-history-removal/verification-manifest.json) |
| Rebuilt candidate re-verified against its recorded manifest | same archive bound via `--manifest` + `--require` | all checks PASS, candidate manifest recorded | PASS | [dist-verify-recorded-manifest.log](2026-12-23-request-id-history-removal/dist-verify-recorded-manifest.log), [verification-manifest-recheck.json](2026-12-23-request-id-history-removal/verification-manifest-recheck.json) |
| Rebuilt candidate evidence join (#62) | all expected cases joined to one candidate identity | 4 cases joined to tarball `c4db02ab…`, binary `dbe95d93…`, source `e9ab46ca…` | PASS | [dist-evidence.log](2026-12-23-request-id-history-removal/dist-evidence.log), [evidence-aggregate.json](2026-12-23-request-id-history-removal/evidence-aggregate.json), [evidence-inventory.json](2026-12-23-request-id-history-removal/evidence-inventory.json) |

## Observations (Linux x86-64 and pending M3 evidence)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `make check` / native product + wire tests @ Linux x86-64 | required per-platform leg | not executed in this local evidence run (no Linux host/runner here); platform-neutral legs are wired into `make check`/CI per #21 | NOT RUN | — |
| #63 / #64 / #65 reruns against the rebuilt candidate | post-#79 candidate evidence per platform under #62 | #63/#64/#65 are still open (not yet implemented); old pre-fix artifact evidence does not satisfy them. Their final evidence must be generated from candidate artifacts rebuilt after #79 under #62's immutable binding. | NOT RUN | — |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No Linux
native result is claimed from macOS execution; RSS values are
process-level observations recorded separately from the hard
outstanding-state bounds asserted by the product tests.

## Contract change and coverage

- **Removed**: session-lifetime completed-ID history (`seen_count`,
  `seen_bytes`, `seen?`), the 4,096-ID / 4 MiB cumulative caps, the
  `close_after_flush` history-limit rejection, and completed-ID reuse
  rejection.
- **Preserved**: exact string-vs-integer identity and owned immutable
  copies; duplicate **pending or active** ID rejection `-32600` with the
  exact ID and unchanged state; one active request and one bounded
  pending slot; exactly-once `record`/`start`/`discard`/`finish` and
  stale-transition safety; unreadable-ID fail-closed; notification and
  response silence; exact error ID/channel rules; lifecycle admission;
  pre-dispatch rejection ordering; synchronous cancellation behavior;
  frame (1 MiB) and result (8 MiB / 1 MiB initialize) bounds.
- **Added**: per-ID direct-seam bound (`MAX_ID_BYTES = 1_048_576`,
  matching the transport frame bound) rejecting an over-bound ID
  `-32600` with no id echoed and no state retained; `pending?` /
  `pending_id` tracker queries; long-session unit and wire regression
  tests; RSS observation harness.
- **Negative coverage**: duplicate pending/active IDs, second pending
  request while the slot is occupied, wrong/stale start and discard,
  double finish/start/discard, rejected start/bad-token/method-guard
  pending consumption, unreadable and over-bound IDs at `record` and
  `start` (no id echoed, no state, pending ID not consumed by an
  over-bound stale start; over-bound `discard`/`finish` no-ops),
  invalid request or handler exception, failed write/flush,
  unknown/stale/duplicate cancellation, EOF cleanup, and no history
  accumulation from rejected requests.

## Review dispositions

- **pi manifest conformance review (round 1, low×2)**: `start` did not
  apply the per-ID `MAX_ID_BYTES` bound (could echo an over-bound ID on
  the direct seam); the third reused ID in `long_session_test.rb` was
  not an actually generated ID. Both fixed with regression tests
  (commit `e9ab46c`).
- **pi manifest conformance review (round 2, medium×1)**: the impact
  manifest still named the first rebuilt candidate `8afa027` while all
  evidence bound `e9ab46c`. Fixed; added ancestry / `tools/package.sh`
  timing / packaged README support-boundary evidence (commit `0b85298`).
- **GitHub shadow review**: (1) snapshot CI failure on Ubuntu 24.04 /
  CRuby 3.4.13 was a flaky `dist_verify_test.rb` negative-control
  self-test; rerun passed all four scaffold legs (Linux x86-64 / macOS
  arm64 × CRuby 3.4.13 / 4.0.10) and the test passes locally on both
  CRuby series; dismissed as infra flake. (2) PR title language was
  Japanese; renamed to English per `AGENTS.md`. Both replied on PR #80.

## Compatibility and maintenance cost

`RubyMCP::Session::RequestTracker`'s internal interface changed
(`seen_count` / `seen_bytes` / `seen?` removed; `pending?` /
`pending_id` added; `Rejected#close_after_flush?` removed); the public
consumer API (`RubyMCP::Server`, `ToolRegistry`, `ToolDispatch`,
`Transport::Stdio`, `Protocol::*`, `Schema::*`) is unchanged. No engine
forks, no new runtime dependencies, no metaprogramming or
runtime-specific branch added. Dated historical evidence docs
(2026-12-13 through 2026-12-22) are preserved unchanged; this doc records
the post-#79 state and the rebuilt candidate identity.

## Bounded conclusion

Proven: bounded outstanding-request accounting replaces the lifetime
history cap and completed-ID rejection in the tracker and server
composition, with exact pending/active state bounds and cleanup,
duplicate pending/active rejection, unchanged protocol/error/cancellation
behavior, and a verified long uninterrupted session (4,300 valid
distinct requests, 4,545,190 cumulative ID bytes) with clean EOF and no
retained completed-ID set on CRuby 4.0.10, CRuby 3.4.13, the
frozen-string-literal oracle and pinned Spinel native macOS arm64; the
candidate distribution artifact was rebuilt and re-verified under #62's
immutable binding. Not verified here: Linux x86-64 native execution and
the #63/#64/#65 post-#79 candidate evidence (pending those issues and
platform runners).
