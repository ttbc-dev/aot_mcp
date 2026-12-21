# Experiment result: M1 classified-frame boundary seam

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13 and CRuby 4.0.10
`--enable-frozen-string-literal` locally; **PASS** on pinned Spinel
`22e95820` (`master-22e95820`) for macOS arm64 locally; Linux x86-64
**NOT RUN** locally.

Issue: #51 — M1 contract correction: expose the classified-frame boundary
seam for M2 session routing. Makes
`RubyMCP::Protocol::Boundary.handle_classified(classified, surface)`
public so M2 can classify each complete frame once with
`Envelope.process` / `Envelope.classify`, route `Invalid` /
`InboundResponse` / `Notification` itself, and hand `Request` to the
existing boundary pipeline without a second parser or classification
pass. Routing is the single existing implementation used by
`handle_text` / `handle_value`; a non-`Envelope` value fails closed as
sanitized `-32603` with no `id` member. No session, registry, transport
or dispatch state is added.

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin 25.6.0).
- Source: branch `issue-51-agent` (base `origin/main` `567dd05`,
  merge of PR #52; head SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-21-m1-classified-seam/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-21-m1-classified-seam/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-21-m1-classified-seam/spinel-version.txt).
- Contract and tests: the public seam is recorded in
  [docs/protocol-boundary.md](../protocol-boundary.md) (entry-point
  table and M2 hand-off),
  [docs/protocol-core.md](../protocol-core.md) (M1-H boundary
  composition interface entry points) and
  [docs/server-contract.md](../server-contract.md) (composition
  ownership and gate disposition). Authored product cases in
  [test/protocol/boundary_test.rb](../../test/protocol/boundary_test.rb)
  cover `Invalid`, `InboundResponse`, `Notification` and `Request`
  (ping and `tools/call` through the surface handler), equivalence with
  `handle_value`, and fail-closed handling of a non-`Envelope` value.
  Expectations are authored from the M2-A contract and M1-H contract;
  no third-party code, tests or fixtures were copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby --enable-frozen-string-literal -Ilib test/protocol/boundary_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green, 10 product entries | all green incl. 10 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-21-m1-classified-seam/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green, 10 product entries | all green incl. 10 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-21-m1-classified-seam/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel, macOS arm64) | every entry compiled+ran | 10/10 PASS; `boundary_test` compiled and ran natively | PASS | [native-test log](2026-12-21-m1-classified-seam/native-test-darwin-arm64.log), [boundary compile](2026-12-21-m1-classified-seam/boundary_test.compile.log)/[run](2026-12-21-m1-classified-seam/boundary_test.run.log) |
| `make native-smoke` (pinned Spinel, macOS arm64) | `smoke: PASS` | PASS | PASS | [native-smoke log](2026-12-21-m1-classified-seam/native-smoke-darwin-arm64.log) |
| `make native-probes` (pinned Spinel, macOS arm64) | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes log](2026-12-21-m1-classified-seam/native-probes-darwin-arm64.log) |
| CRuby 4.0.10 frozen-string-literal oracle (`boundary_test`) | entry PASS | `boundary: PASS` | PASS | [fsl boundary](2026-12-21-m1-classified-seam/cruby-4.0.10-fsl-boundary.log) |
| `make native-test` @ Linux x86-64 | required native leg | **NOT RUN** locally (no Linux host; per #21 the heavy `native.yml` legs are main-push/manual-dispatch only and were not dispatched for this PR) | NOT RUN | — |

Case coverage (all inside `test/protocol/boundary_test.rb`, executed on
CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10 FSL and the pinned Spinel build
above):

| Case group | Covered | Result |
| --- | --- | --- |
| Public seam availability | `Boundary.respond_to?(:handle_classified)` true; callable with a classified outcome and a `Surface` | PASS |
| `Invalid` outcome | `Envelope.process("{not json")` handed to seam → `-32700` with no `id` member | PASS |
| `InboundResponse` outcome | `Envelope.classify` response-shaped frame → `Silence` reason `"inbound-response"` | PASS |
| `Notification` outcome | `Envelope.classify` notification → `Silence` reason `"notification"` | PASS |
| `Request` outcome | `Envelope.classify` ping → `{}` result with id echoed; `tools/call` → surface handler invoked exactly once with authored arguments | PASS |
| Equivalence with existing pipeline | `handle_classified(Envelope.classify(frame))` JSON equals `handle_value(frame)` for the same request | PASS |
| Fail-closed non-`Envelope` input | arbitrary value, object spoofing `class`/`is_a?`/`kind_of?`, and `BasicObject` descendant → sanitized `-32603`, no `id` member, never raises | PASS |
| Unencodable id through the seam | `Envelope.classify` Request with an ASCII-8BIT id → `-32600` with the `id` member absent (same fail-closed rule as `handle_value`) | PASS |

## Compatibility and maintenance cost

The change removes `handle_classified` from the private-method list and
documents it; it adds no wrapper, no duplicate routing, no dependency,
no metaprogramming, and no runtime-specific branch. Existing
`handle_text` / `handle_value` behavior and every M1-H policy
(sanitization, silence rules, id echo/omission) are unchanged.

## Bounded conclusion

CRuby 3.4.13 and 4.0.10 compatibility checks, the 4.0.10
frozen-string-literal oracle, and pinned-Spinel compile+execution on
macOS arm64 all pass for the public classified-frame seam and its
authored cases. Linux x86-64 native execution is NOT RUN locally and
remains unverified for this change; per #51's acceptance note this
missing leg needs explicit maintainer disposition or a later
`native.yml` dispatch. M2 dispatch/composition (#44/#46) can now consume
the seam without a second classification pass.
