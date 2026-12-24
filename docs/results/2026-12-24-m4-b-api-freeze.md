# Experiment result: M4-B freeze and verify the v0.x public Ruby consumer API

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, CRuby 4.0.10
`--enable-frozen-string-literal` and pinned Spinel `22e95820`
(`master-22e95820`) native macOS arm64; Linux x86-64 native **NOT RUN**
locally; no fresh candidate artifact was built for #68 because product
source (`lib/**`, `examples/**`) and the packaged source closure are
unchanged from M3-G `fba0d61` (the #67 notice-text packaging change
still requires #73 to rebuild/reverify the release candidate).

Issue: #68 — M4-B: Freeze and verify the v0.x public Ruby consumer API.
Tested revision: `issue-68-agent` working tree based on `origin/main`
`dfa63a86c6ba276599f4072945f3ed7f82511220` (PR #85 merge) with this
issue's docs/tests/check-harness changes applied. Prerequisite hand-off:
#67 M4-A contract
([2026-12-24-m4-a-contract.md](2026-12-24-m4-a-contract.md)) and
maintainer policy decisions in [m4-release-contract.md](../m4-release-contract.md)
§1/§4 (breaking changes permitted during 0.x and documented in release
notes; #68 defines and tests the supported consumer API separately from
internal modules; v0.1.0/GitHub-source-native-binary scope; license
policy untouched by #68).

## Reproduction

- Date: 2026-12-24; host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  `2025-11-25` @ `f440e1ea`, CRuby development pin 4.0.10 / supported
  series 3.4.13, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`),
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1).
  Observed runtime/compiler identities:
  [cruby-versions.txt](2026-12-24-m4-b-api-freeze/cruby-versions.txt),
  [spinel-version.txt](2026-12-24-m4-b-api-freeze/spinel-version.txt).
- Inputs / authored deliverables:
  - [docs/api-reference.md](../api-reference.md) — authoritative
    versioned public surface, compatibility policy, errors,
    ownership/mutation behavior and explicit internal surface;
  - [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md) —
    reviewed freeze decision and accidental-surface dispositions;
  - [test/api/public_api_test.rb](../../test/api/public_api_test.rb) —
    standalone documented-API-only consumer/API contract test with
    consumer tool classes under
    [test/support/public_api_tools/](../../test/support/public_api_tools/)
    (multiple tool classes, valid/invalid registration and invocation,
    output validation, errors, explicit startup/seal/close and the
    supported lower-level building blocks);
  - [test/cruby_only/public_api_consumption_test.rb](../../test/cruby_only/public_api_consumption_test.rb)
    — ordinary CRuby external consumption (`--disable-gems`, checkout
    `lib/` only, clean env) plus static policy scan of `lib/` for
    relative-only loading and forbidden metaprogramming/dynamic loading;
  - [tools/check.rb](../../tools/check.rb) — runs the CRuby-only
    consumption check under both supported CRuby interpreters in
    `make check`;
  - product source unchanged: `lib/**` and `examples/**` are identical
    to M3-G `fba0d61`, packaged source-tree SHA256
    `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`
    ([source-tree.txt](2026-12-24-m4-b-api-freeze/source-tree.txt)).
    All evidence is original work; no third-party code, tests or
    fixtures copied.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.0.10 -- ruby tools/product_test.rb
make native-smoke
make native-probes
mise exec ruby@4.0.10 -- ruby tools/native_test.rb --require \
  --out .tmp/native-test \
  --report docs/results/2026-12-24-m4-b-api-freeze/native-test-report.json
ruby -I tools -e \
  'require "native_test"; puts NativeTest.source_tree_sha256(".")'
git diff --name-only fba0d6110451ff98a1200bd1c418d0d8bfadded3 -- lib examples
```

Check logs normalize the local home-directory prefix to `$HOME`.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| API inventory and public/internal classification | distinguish supported consumer API, advanced building blocks and internal core/tests/experiments/compiler workarounds; reviewed decisions for accidental surface | inventory + two-tier supported surface + explicit internal dispositions (`Server#registry`, `ToolRegistry#handler_for`, `ToolDispatch` adapter/references, `Transport::Stdio#pending_bytesize`, `Boundary.isolate_json`/`Surface#tool_named`/`#tool_names`, `RequestTracker` internal mutator/direct outcome construction, unlisted `Payload`/`Schema` helpers/constants; experiments/probes/tests/tools/historical results/harness dependencies excluded) recorded in reference + ADR | PASS | [api-reference.md](../api-reference.md), [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md) |
| v0.x compatibility policy and no-false-compatibility claim | 0.x breaking changes documented in release notes; patch preserves documented behavior; no claim of official SDK or unverified runtime compatibility | policy explicitly recorded; independent implementation, pinned CRuby 3.4.x/4.0.x + pinned Spinel macOS arm64/Linux x86-64 only, accepted M3 synchronous/ping/cancellation/completed-ID limits carried as limits | PASS | [api-reference.md](../api-reference.md) "Compatibility policy", [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md) |
| Public API contract test authored | documented-API-only tests: multiple tool classes, valid/invalid registration, invocation, output validation, errors, explicit startup/seal/close, no internal helper shapes | [test/api/public_api_test.rb](../../test/api/public_api_test.rb) covers `RubyMCP::Server` + `ToolRegistry` errors/read views, four consumer tool classes, metadata/schema/result ownership, outputSchema success/mismatch/missing/malformed/non-text, handler raise sanitization, explicit error result, unknown/task/method/parse/duplicate-init errors, fresh connection/reopen, read/write/flush failures and the documented building blocks | PASS | [public_api_test.rb](../../test/api/public_api_test.rb), [support tools](../../test/support/public_api_tools/) |
| Ordinary CRuby consumption + static loading/dynamic-loading check | fresh CRuby process from outside checkout, `--disable-gems`, checkout `lib/` only; `lib/` has only static relative requires plus stdlib `json` and no forbidden metaprogramming/dynamic loading | external consumer loaded `require "ruby_mcp"` and served the documented session over pipes with exit 0/no stderr; static scan passed across all `lib/**/*.rb` | PASS | [check-cruby-4.0.10.txt](2026-12-24-m4-b-api-freeze/check-cruby-4.0.10.txt), [check-cruby-3.4.13.txt](2026-12-24-m4-b-api-freeze/check-cruby-3.4.13.txt), [public_api_consumption_test.rb](../../test/cruby_only/public_api_consumption_test.rb) |
| `ruby tools/check.rb` @ CRuby 4.0.10 | all legs green, 20 product entries including the new API contract test and public API consumption check | all green (20/20 product tests, 9 cruby_only excluded, public API consumption PASS) | PASS | [check-cruby-4.0.10.txt](2026-12-24-m4-b-api-freeze/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` @ CRuby 3.4.13 | all legs green, 20 product entries including the new API contract test and public API consumption check | all green (20/20 product tests, 9 cruby_only excluded, public API consumption PASS) | PASS | [check-cruby-3.4.13.txt](2026-12-24-m4-b-api-freeze/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 20/20 product entries PASS (separate language oracle, ADR 0004) | 20/20 PASS including `test/api/public_api_test.rb` | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-24-m4-b-api-freeze/check-cruby-4.0.10-frozen-string-literal.txt) |
| `make native-smoke` (pinned Spinel) | `smoke: PASS` | PASS | PASS | [native-smoke.log](2026-12-24-m4-b-api-freeze/native-smoke.log) |
| `make native-probes` (pinned Spinel) | 6 M0 probes match authored goldens | 6 PASS | PASS | [native-probes.log](2026-12-24-m4-b-api-freeze/native-probes.log) |
| Pinned Spinel whole-program native compile + run of product/API tests | every discovered product entry compiles and runs; new `test/api/public_api_test.rb` PASS | 20/20 PASS (9 cruby_only excluded), report status PASS, source-tree SHA256 `021212ef…`, Spinel `22e95820` | PASS | [native-test.log](2026-12-24-m4-b-api-freeze/native-test.log), [native-test-report.json](2026-12-24-m4-b-api-freeze/native-test-report.json) |
| Product source / package closure unchanged | no `lib/**`/`examples/**` change in #68; source-tree digest still M3-G `021212ef…` | digest `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`; `git diff --name-only fba0d61 -- lib examples` empty | PASS | [source-tree.txt](2026-12-24-m4-b-api-freeze/source-tree.txt) |
| Example consumer uses documented API only | `examples/stdio_server.rb` + static tool classes need no internal API/library edits per tool | example pattern unchanged and uses only `RubyMCP::Server`, `RubyMCP::VERSION`, `call(arguments)` and Hash metadata/results; matching pattern exercised independently by the API test | PASS | [examples/stdio_server.rb](../../examples/stdio_server.rb), [api-reference.md](../api-reference.md), [public_api_test.rb](../../test/api/public_api_test.rb) |
| Linux x86-64 native/API run | required release target; not executable on this macOS-only host | not executed locally; platform-neutral CRuby/FSL legs pass and the new product test is auto-discovered by `tools/native_test.rb` for the Linux CI leg; final release candidates remain subject to #73 rebuild/reverification | NOT RUN | — |
| Fresh candidate distribution artifact for #68 | required only when product source changes | not built: product source and packaged closure unchanged from M3-G; #67's notice-text packaging edit still requires #73 to rebuild/reverify before release | NOT RUN (not required) | [source-tree.txt](2026-12-24-m4-b-api-freeze/source-tree.txt) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No Linux
native result is claimed from macOS execution; no release candidate or
publication result is claimed here.

## Compatibility and maintenance cost

- Docs/tests/check-harness-only change: no `lib/**`, `examples/**`,
  packaging, dependency or toolchain pin changed; zero runtime
  dependencies remain. The API freeze is documentation + explicit
  tests, not a rename or behavior change, so the M2/M3 wire contract is
  preserved and existing consumers remain source-compatible.
- The supported surface is explicit and small at the consumer boundary
  (`Server`, handler contract, metadata/schema/result/error
  representations, `VERSION`, example pattern), with a documented
  advanced building-block tier for in-process integration. Previously
  visible helper/implementation methods are marked internal by reviewed
  decision rather than removed, avoiding gratuitous breakage while
  withdrawing stability expectations.
- Future changes to listed public entry points require a reviewed
  decision, release-note migration entry where breaking, and the
  contract's fresh-evidence rules; any product source change requires
  rebuilding/reverifying the candidate under #73.
- New contract tests run in both the existing CRuby product-test gate
  and the pinned Spinel native product-test gate automatically, plus the
  CRuby-only external consumption check in `make check`.

## Bounded conclusion

Proven: the v0.x public Ruby consumer API is explicitly frozen in a
versioned reference and reviewed ADR with clear supported-versus-internal
surface, public errors and ownership/mutation guarantees; a
documented-API-only consumer can implement multiple tools, register and
seal, invoke tools with schema/output validation and sanitization
channels, and observe clean startup/shutdown on ordinary CRuby
(`--disable-gems`) and pinned whole-program Spinel native compilation;
all 20 product/API tests pass on CRuby 3.4.13, CRuby 4.0.10, the 4.0.10
frozen-string-literal oracle and pinned Spinel `22e95820` macOS arm64,
with native smoke/probes green; `lib/` has only static relative loading
plus stdlib `json` and no forbidden metaprogramming/dynamic loading.
Not proven/claimed here: Linux x86-64 native execution on this host
(NOT RUN locally; final release candidate evidence remains #73),
any fresh candidate artifact (product source unchanged), license/NOTICE
work (#69), public-surface history audit (#70), public docs/examples
completion (#71), public CI/automation (#72), or final release approval
(#73); no tag, release, publication, visibility change, license
adoption or official-SDK compatibility claim is made.
