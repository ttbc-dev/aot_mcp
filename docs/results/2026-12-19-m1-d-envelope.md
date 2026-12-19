# Experiment result: M1-D — JSON-RPC message classification, envelope validation and error builders

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, and pinned Spinel
`22e95820` (`master-22e95820`) — macOS arm64 locally; Linux x86-64
**NOT RUN** locally, **PASS via manual dispatch**: `workflow_dispatch`
run
[50497821584](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50497821584)
on branch `issue-26-agent` at head `afde994` passed the required
product-test step on both native legs (4/4 PASS each).

Issue: #26 — M1-D: Implement JSON-RPC message classification, envelope
validation and error builders. Delivers
`lib/ruby_mcp/protocol/envelope.rb` (`RubyMCP::Protocol::Envelope`) on
top of the M1-C codec — transport-independent classification and reply
envelopes implementing docs/protocol-core.md §§1–5 and decisions
D-1..D-4, D-10, D-13.

## Reproduction

- Date, host: 2026-12-19, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Source: branch `issue-26-agent` (base `origin/main` `5fd4150`; head
  SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-19-m1-d-envelope/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-19-m1-d-envelope/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-19-m1-d-envelope/spinel-version.txt).
- Contract surface (authored before implementation, per
  docs/protocol-core.md): `Envelope.classify(value)` /
  `Envelope.process(text)` return one of four tagged outcomes —
  `Request` / `Notification` / `InboundResponse` / `Invalid` — plus the
  builders `result_envelope`, `error_envelope`, `parse_error`,
  `invalid_request`, `method_not_found`, `invalid_params`,
  `internal_error`, `reply_json`.
- Test provenance:
  [test/protocol/envelope_test.rb](../../test/protocol/envelope_test.rb)
  is a new product-contract entry re-deriving the authored
  `docs/protocol-core/cases.jsonl` envelope cases (every `pc-cls-*`,
  `pc-id-*`, `pc-params-*`, `pc-err-*`, `pc-rsp-*`, `pc-sil-*` id in
  scope for M1-D) as executable assertions. It does not re-run probe
  code; expectations are authored literals.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | all green incl. 4 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-19-m1-d-envelope/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-19-m1-d-envelope/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel) | every entry compiled+ran | 4/4 PASS — `envelope_test.rb` exercised the classifier natively | PASS | [native-test-darwin-arm64.log](2026-12-19-m1-d-envelope/native-test-darwin-arm64.log), [envelope compile](2026-12-19-m1-d-envelope/envelope_test.compile.log)/[run](2026-12-19-m1-d-envelope/envelope_test.run.log) logs |
| `make native-smoke` | `smoke: PASS` | PASS | PASS | [native-smoke-darwin-arm64.log](2026-12-19-m1-d-envelope/native-smoke-darwin-arm64.log) |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes-darwin-arm64.log](2026-12-19-m1-d-envelope/native-probes-darwin-arm64.log) |
| `make native-test` @ Linux x86-64 (dispatched run) | required product-test step passes on the leg | `workflow_dispatch` run [50497821584](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50497821584) at head `afde994` — 4/4 PASS | PASS | [native-test.log](2026-12-19-m1-d-envelope/linux-x86_64-ci/native-test.log), [envelope compile](2026-12-19-m1-d-envelope/linux-x86_64-ci/native-test/protocol/envelope_test.compile.log)/[run](2026-12-19-m1-d-envelope/linux-x86_64-ci/native-test/protocol/envelope_test.run.log) logs, [provenance](2026-12-19-m1-d-envelope/linux-x86_64-ci/README.md) |
| `make native-test` @ darwin-arm64 (dispatched run) | required product-test step passes on the leg | same run `50497821584`, `blacksmith-6vcpu-macos-15` leg — 4/4 PASS | PASS | [native-test.log](2026-12-19-m1-d-envelope/darwin-arm64-ci/native-test.log), [envelope compile](2026-12-19-m1-d-envelope/darwin-arm64-ci/native-test/protocol/envelope_test.compile.log)/[run](2026-12-19-m1-d-envelope/darwin-arm64-ci/native-test/protocol/envelope_test.run.log) logs, [provenance](2026-12-19-m1-d-envelope/darwin-arm64-ci/README.md) |

Envelope case coverage (all inside `envelope_test.rb`, executed on all
three runtimes by the gates above; the dispatched native legs ran the
file at `afde994` — cases added after that head are covered by the
CRuby gates pending a native re-dispatch):

| Case group | Covered | Result |
| --- | --- | --- |
| Classification | `pc-cls-request`, `pc-cls-notification`, `pc-cls-response`, `pc-cls-both` (method+result, method+error, both), `pc-cls-nonobject` (scalar/null), `pc-cls-array` (no batching), `pc-cls-version` (missing/wrong jsonrpc), `pc-cls-method-type` (non-string/absent members), `pc-cls-rpc-prefix` (request and notification shape), `pc-cls-extension` | PASS |
| Id rules | `pc-id-echo` (0, -3, "", "req-0", "日本語-ok", 2^53+1, 30-digit bignum — verbatim echo), `pc-id-format`, `pc-id-magnitude` (byte-exact wire), `pc-cls-id-float`/`pc-cls-id-null` (float/1.0/null/boolean/array/object ids → `-32600`, id member absent — never echoed, never null) | PASS |
| Params shapes | `pc-params-object` (array/string/integer/boolean → `-32602` with echoed id; `null` ≡ absent), notification-shaped bad params → `-32600`, `pc-params-meta` (`_meta` passed through) | PASS |
| Silence (D-2/D-3) | `pc-cls-response`, `pc-rsp-inbound`, malformed response shapes (both result+error, bad jsonrpc, scalar result, missing id on result response, non-object/code/message error, invalid id) → `InboundResponse`, never `Invalid` — no reply loop; `pc-sil-notify`, `pc-sil-notify-request-method` → `Notification` | PASS |
| Error replies | `pc-err-parse` (`process` → `-32700`, no id member), `pc-err-invalid` (`{}` → `-32600`), `pc-sil-notify-invalid` (`-32600`, no id), `pc-rsp-unreadable-id` (invalid id → `-32600`, member omitted — D-1, never `null`) | PASS |
| Builder contract | `result_envelope`/`error_envelope`/`parse_error`/`invalid_request`/`method_not_found`/`invalid_params`/`internal_error`/`reply_json`; never both result+error; id absent iff unreadable; fixed messages (no exception text, CWE-209); optional `data` eagerly checked encodable; argument validation (`ArgumentError` on bad id/result/code/message types) | PASS |

## Compatibility and maintenance cost

- No new runtime dependencies; stdlib `json` only via the M1-C codec.
- Outcome objects are plain frozen classes — no `Struct`/`Data.define`,
  no metaprogramming, no reflection-driven dispatch; compiled and ran
  under the pinned Spinel unchanged.
- `Request#method_name` (not `#method`) avoids colliding with
  `Object#method` — a recorded naming decision, visible in the API.
- A `Notification`-shaped frame with non-object `params` classifies
  `Invalid -32600` (invalid message family, matching
  `pc-sil-notify-invalid`); the `-32602` code is reserved for
  id-bearing requests per `pc-params-object`. The contract pins only
  the request case; the notification case is documented in the
  implementation comment and test.

## Bounded conclusion

M1-D's envelope layer is proven at the pinned toolchains: all four
tagged-outcome classifications, version/method/id/params validation,
response-shape silence (D-2), absent-not-null error ids (D-1), array
rejection (D-10), and the `-32600..-32700/-32601/-32602/-32603` +
success envelope builders with byte-exact id echo.

Not proven here: method dispatch and `-32601` selection (M1-G/H,
deliberately not blanket-rejected by the decoder), in-flight id
uniqueness and notification/cancelled routing (M2, D-5), `ping`
serving and lifecycle gating (M2). Linux x86-64 and darwin-arm64
native legs run via the dispatched native workflow (run `50497821584`
at head `afde994`), evidence under
[linux-x86_64-ci](2026-12-19-m1-d-envelope/linux-x86_64-ci/) and
[darwin-arm64-ci](2026-12-19-m1-d-envelope/darwin-arm64-ci/). Commits
after `afde994` (the `pc-sil-*` assertions and the builder boundary
eager-check) are covered by the CRuby gates only; a native re-dispatch
at the merge head is pending.
