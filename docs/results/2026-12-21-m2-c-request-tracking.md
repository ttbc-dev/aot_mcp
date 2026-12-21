# Experiment result: M2-C session request tracking and notification routing

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13 and CRuby 4.0.10
`--enable-frozen-string-literal` locally; **PASS** on pinned Spinel
`22e95820` (`master-22e95820`) for macOS arm64 locally; Linux x86-64
**NOT RUN** locally.

Issue: #42 — M2-C: Implement bounded session request tracking and
notification routing. Delivers `RubyMCP::Session::RequestTracker`
(`lib/ruby_mcp/session/request_tracker.rb`, required from
`lib/ruby_mcp/session.rb` / `lib/ruby_mcp.rb`) implementing the
transport- and registry-independent request accounting and notification
routing contract in
[server-contract.md](../server-contract.md) "Execution and request
accounting". Contract notes and open gate dispositions are recorded in
[session-request-accounting.md](../session-request-accounting.md).

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0).
- Source: branch `issue-42-agent`, merged with `origin/main` at
  `18a8cdf` after the review pass; head SHA recorded in the PR. The
  review fixes were applied on top of the merge.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m2-c-request-tracking/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m2-c-request-tracking/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m2-c-request-tracking/spinel-version.txt).
- Inputs/contract: [server-contract.md](../server-contract.md)
  "Identity and bounded history" / "Cancellation, progress and ping",
  [protocol-core.md](../protocol-core.md) §10,
  [protocol-payloads.md](../protocol-payloads.md) (progressToken
  correction #49 already merged), [protocol-boundary.md](../protocol-boundary.md).
- Test provenance:
  [test/session/request_tracker_test.rb](../../test/session/request_tracker_test.rb)
  is a new authored product-contract entry exercising the actual
  `lib/` tracker (plain-Ruby assertions, no test framework, Spinel
  compilable). No third-party code, tests or fixtures were copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/session/request_tracker_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green, 13 product entries | all green incl. 13 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m2-c-request-tracking/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green, 13 product entries | all green incl. 13 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m2-c-request-tracking/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel, macOS arm64) | every entry compiled+ran | 13/13 PASS; `request_tracker_test` compiled and ran natively | PASS | [native-test log](2026-12-21-m2-c-request-tracking/native-test-darwin-arm64.log), [request_tracker compile](2026-12-21-m2-c-request-tracking/request_tracker_test.compile.log)/[run](2026-12-21-m2-c-request-tracking/request_tracker_test.run.log) |
| `make native-smoke` (pinned Spinel, macOS arm64) | `smoke: PASS` | PASS | PASS | [native-smoke log](2026-12-21-m2-c-request-tracking/native-smoke-darwin-arm64.log) |
| `make native-probes` (pinned Spinel, macOS arm64) | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes log](2026-12-21-m2-c-request-tracking/native-probes-darwin-arm64.log) |
| CRuby 4.0.10 frozen-string-literal oracle (`request_tracker_test`) | entry PASS | `request_tracker: PASS` | PASS | [fsl request_tracker](2026-12-21-m2-c-request-tracking/cruby-4.0.10-fsl-request-tracker.log) |
| `make native-test` @ Linux x86-64 | required native leg | **NOT RUN** locally (no Linux host; per #21 the heavy `native.yml` legs are main-push/manual-dispatch only and were not dispatched for this PR) | NOT RUN | — |

Case coverage (all inside `test/session/request_tracker_test.rb`,
executed on CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10 FSL and the pinned
Spinel build above):

| Case group | Covered | Result |
| --- | --- | --- |
| Exact ID identity | `0`, negative and large integers (`±9_007_199_254_740_993` and a 30-digit bignum), empty string, `"0"`, non-empty strings, non-ASCII string; string-vs-integer distinctness; completed-ID reuse rejected `-32600`; owned byte accounting | PASS |
| In-flight collision and cleanup | duplicate in-flight ID rejected `-32600` with original active intact; second active request at direct session boundary rejected `-32600` without altering original; wrong-ID and repeated `finish` no-ops; release exactly once; 100 repeated error-path cycles retain seen history and release active | PASS |
| Ownership | caller mutation of String ID and progress token after `record`/`start` cannot change active keys/tokens; exact match still works | PASS |
| Unreadable / invalid input | float ID, String-subclass ID, ASCII-8BIT ID rejected `-32600` with no history/active; Envelope-invalid frame refused and creates no active state; `start` without `record`/after consumed pending ID and subclass/ASCII-8BIT `method_name` rejected `-32600`; wrong outcome classes raise `ArgumentError` in open and closed states | PASS |
| Bounds and burn-on-reject | 4,096-ID count limit with `close_after_flush`; exact 4 MiB byte limit then next byte rejected `-32600` with `close_after_flush`; recorded-never-started ID consumes history; non-String/Integer token passed directly is a programmer error (`ArgumentError`) without active work while ID stays consumed (M1 owns the wire token type) | PASS |
| Cancellation routing | malformed/absent/unknown/float/string-vs-integer/duplicate cancellation and initialize cancellation silent with no state change; matching active non-initialize cancellation marks cancellation-requested with non-cancellable policy without releasing work; stale cancellation after finish ignored | PASS |
| Progress routing | active token stored and owned; `notifications/progress` silent for matching/different/absent tokens and never mutates active state; token reuse after completion permitted; M1 owns the token-type rule and the tracker does not re-check it | PASS |
| Responses and notifications | well-formed and malformed response-shaped frames consumed silently with no state change/handler dispatch; initialized/unknown notifications silent | PASS |
| Close and isolation | close clears active, seen history and bytes and rejects further record/start/routing; a new tracker starts empty | PASS |

## Compatibility and maintenance cost

The tracker is a self-contained `RubyMCP::Session` module with no new
dependency, no `eval`/metaprogramming/dynamic require, and no
runtime-specific branch. It consumes M1 `Envelope` outcomes and
`Payload.validate_cancelled_params` rather than re-implementing M1
classification or payload validation; progress tokens are accepted
from the M1 payload validator outcome without a local type re-check
(a non-admitted token passed directly is a programmer error). Spinel compatibility required a
local workaround: bound unbound-method invocation of `Integer#to_s` /
`Integer#==` raises `RangeError` on Spinel bignums, so the tracker uses
plain `id.to_s` and `==` on exact Integer values (immutable, no
singleton overrides); the 30-digit bignum ID case compiles and runs
natively at the pin.

## Bounded conclusion

CRuby 3.4.13 and 4.0.10 compatibility checks, the 4.0.10
frozen-string-literal oracle, and pinned-Spinel compile+execution on
macOS arm64 all pass for the M2-C tracker and its authored cases.
Linux x86-64 native execution is NOT RUN locally and remains unverified
for this change; it needs explicit maintainer disposition or a later
`native.yml` dispatch. The module implements the proposed #40 policy
(burn-on-reject, 4,096-ID/4 MiB hard cap, completed-ID rejection) and
documents the open gate dispositions (burn/cap policy, token uniqueness
under one-active execution, prompt ping/cancellation limits); no claim
of concurrent cancellation or prompt ping during long work is made.
