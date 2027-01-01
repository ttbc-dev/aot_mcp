# Experiment result: v0.2.0-J integration, API freeze review, docs and verification gate

Status: **PASS** on CRuby 3.4.13 / 4.0.10 / 4.1.0, both
frozen-string-literal product oracles, and both required pinned-Spinel
native targets (macOS 15 arm64 and Ubuntu 24.04 x86-64) with m3-readiness
join PASS at tested product/package source revision
`c9eded7513855e4577f104ef2493c51630e74dcd`; final docs/evidence-only PR
delta noted honestly below.

Issue: #120 — v0.2.0-J: v0.2.0 integration, API freeze review, docs and
verification gate.

## Reproduction

- Date/time: 2027-01-01 (UTC). Local host: macOS arm64 (`Darwin 25.6.0
  arm64`, macOS 26 non-target development host). Required native targets:
  macOS 15 arm64 (`macos-15`, `darwin-arm64`) and Ubuntu 24.04 x86-64
  (`ubuntu-24.04`, `linux-x86_64`) via GitHub-hosted runners.
- Exact tested product/package source revision:
  `c9eded7513855e4577f104ef2493c51630e74dcd` (`issue-120-agent`, native
  workflow head and local check source). This revision includes merged
  #115/#116/#117/#118/#119 code and the reconciled #120 packaged docs
  (`lib/**`, `examples/**`, `README.dist.txt`,
  `docs/embedded-component-inventory.md`, `tools/notice_inventory.rb`,
  `tools/embedded_inventory.rb`, native workflow). The final evidence
  final #120 evidence delta changes only non-packaged ADR 0012
  reconciliation and `docs/results/` result/logs (including this record)
  relative to that product/package source; `lib/**`, `examples/**`,
  `README.dist.txt`, `docs/embedded-component-inventory.md`,
  `tools/notice_inventory.rb`, `tools/embedded_inventory.rb` and the
  native workflow are identical to `c9eded7`, so native/package evidence
  remains bound to `c9eded7`. Exact final PR head and CI scaffold result
  are recorded in PR #141/CI.
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  revision `2025-11-25` (`f440e1ea`); CRuby supported/tested series
  `3.4.13`, `4.0.10`, `4.1.0`; frozen-string-literal semantic oracle
  `4.1.0` with retained `4.0.10` comparison; pinned Spinel
  `master-22e95820` / `22e9582018369e9156ac36a2ccf599dede7916c3`;
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1,
  legacy 2025-11-25 mode); pinned MCP Inspector `2.13.0`.
- Input/fixture provenance: all tests, fixtures, scripts, docs and logs
  are original repository-authored work. Merged dependency issue evidence
  is in `docs/results/2027-01-01-v020-d-tools-list-pagination.md`,
  `...-e-content-blocks.md`, `...-f-progress-context.md`,
  `...-g-cancellation-deadlines.md`, `...-h-logging.md`,
  `...-c-public-api-contract.md` and
  `2027-01-01-schema-subset-expansion-feasibility.md`. No third-party
  code/tests/fixtures copied; pinned SDK and Inspector are harness-only.
  No golden file was regenerated; historical v0.1.x result docs/assets
  were not edited.
- Exact local commands (run from the issue worktree, logs under
  `logs/`; logs record source revision, host, interpreter version and
  exact invocation):

```sh
RUBY34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby
RUBY40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY41=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby

RUBY="$RUBY34" "$RUBY34" tools/check.rb
RUBY="$RUBY40" "$RUBY40" tools/check.rb
RUBY="$RUBY41" "$RUBY41" tools/check.rb

RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY41" "$RUBY41" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$RUBY40" "$RUBY40" tools/product_test.rb

# Supplemental local non-target pinned-Spinel checks at the same source:
make native-smoke RUBY="$RUBY41" SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel"
make native-probes RUBY="$RUBY41" SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel"
make server-test RUBY="$RUBY41" SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel"

# Final-head docs/notice/link/API spot checks (repeat after evidence commit):
ruby tools/notice_inventory.rb
ruby test/cruby_only/docs_commands_test.rb
ruby test/cruby_only/license_notice_test.rb
ruby -Ilib test/server/logging_test.rb
ruby -Ilib test/server/progress_test.rb
ruby -Ilib test/api/public_api_test.rb
```

- Required native workflow commands (exact final product/package source
  head `c9eded7513855e4577f104ef2493c51630e74dcd`; run
  `53208654336`):

```sh
gh workflow run native.yml --ref issue-120-agent
gh run view 53208654336 --json databaseId,headSha,status,conclusion,url,jobs
gh run download 53208654336 -n cross-platform-linux-x86_64 -D ...
# darwin-arm64 first attempt was externally cancelled; after Linux completed:
gh run rerun 53208654336 --job 164772141306
gh run download 53208654336 -n cross-platform-darwin-arm64 -D ...
```

  `native.yml` (at this head) runs on each target: pinned Spinel build and
  version record; native smoke; probe goldens (`make native-probes`);
  example server pipe driver (`make server-test`); #111 v0.2.0 concurrency
  probe battery (17 inputs); fresh-checkout quickstart; pinned ruby-sdk
  fetch + `json_schemer` harness gem; fresh distribution candidate build
  once (`make dist`); leg identity/artifact digests; `dist_verify.sh` with
  inspect/clean-smoke/CRuby-source/manifest binding + clean-runtime +
  wire-parity (authored wire matrix on CRuby 3.4.13/4.0.10/4.1.0 + native,
  pinned ruby-sdk and MCP Inspector 2.13.0 clients) + measurement;
  toolchain divergence repros; 29 product contract tests under pinned
  Spinel (`tools/native_test.rb --require --report`); repeated bounded
  execution binary 5 fresh processes; product wire driver
  (`make wire-test`); real SDK smoke incl. logging (`make sdk-smoke`); SDK
  cancellation smoke (`make sdk-cancel-smoke`); M3-G candidate evidence
  join; per-target artifact upload; `m3-readiness` joins both targets.

## Observations

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. Every cited
artifact resolves to a tracked file under this result directory or the
directory of a tracked feature result record; immutable run/artifact
identities are recorded below.

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| CRuby 3.4.13 `tools/check.rb` (local non-target host) | syntax, smoke, probes, 29 product tests, pins, gemspec, tool self-tests incl. docs/API/notice, public API consumption, doc links all green | `check: all green`, exit 0 (29 product tests PASS) | PASS | [logs/cruby-3.4.13-check.log](2027-01-01-v020-j-integration/logs/cruby-3.4.13-check.log) |
| CRuby 4.0.10 `tools/check.rb` | same full check | `check: all green`, exit 0 (29 product tests PASS) | PASS | [logs/cruby-4.0.10-check.log](2027-01-01-v020-j-integration/logs/cruby-4.0.10-check.log) |
| CRuby 4.1.0 `tools/check.rb` (primary runtime) | same full check | `check: all green`, exit 0 (29 product tests PASS) | PASS | [logs/cruby-4.1.0-check.log](2027-01-01-v020-j-integration/logs/cruby-4.1.0-check.log) |
| CRuby 4.1.0 `--enable-frozen-string-literal` product oracle | product contract tests pass under separate language oracle | 29 PASS / 0 FAIL, exit 0 | PASS | [logs/cruby-4.1.0-frozen-string-literal.log](2027-01-01-v020-j-integration/logs/cruby-4.1.0-frozen-string-literal.log) |
| CRuby 4.0.10 `--enable-frozen-string-literal` comparison oracle | retained product contract tests pass | 29 PASS / 0 FAIL, exit 0 | PASS | [logs/cruby-4.0.10-frozen-string-literal.log](2027-01-01-v020-j-integration/logs/cruby-4.0.10-frozen-string-literal.log) |
| Docs link checks/tool self-tests/public API contract+consumption | docs links, notice/license/docs-command self-tests, `test/api/public_api_test.rb`, `--disable-gems` consumption pass | all PASS in all three `tools/check.rb` logs; `notice_inventory` PASS; `docs_commands_test` PASS; `license_notice_test` PASS; public API/quickstart tests included in product 29 PASS | PASS | [logs/cruby-4.1.0-check.log](2027-01-01-v020-j-integration/logs/cruby-4.1.0-check.log), [tools/notice_inventory.rb](../../tools/notice_inventory.rb) |
| Supplemental local pinned-Spinel macOS 26 arm64 (non-target) smoke/probes/server driver | compile/run smoke, six golden probes, CRuby+native 9-case server driver | `native smoke: PASS`; 6/6 probes PASS; server driver cruby 9 PASS/native 9 PASS | PASS (non-target supplemental, not a required target claim) | recorded in transcript; required-target equivalents are in the per-target native logs below |
| Native product tests + all native gates macOS 15 arm64 (`darwin-arm64`, required target) | 29 product tests PASS; all required native/distribution/clean-runtime/wire/SDK/Inspector/measurement/probes/repeats gates PASS | rerun job `164784144616` completed success at source `c9eded7`; 29 native product tests PASS; native smoke PASS; probes 6/6; server-test CRuby 9/native 9; v020 probes 17/17; bounded repeat 5/5; toolchain repros 0 faults; dist verify all 7 checks PASS (tarball 1,427,952 B SHA256 `d79be804…`; binary 3,578,128 B SHA256 `a7763fca…`; source tree `84959b58…`); clean-runtime all 5 checks PASS; wire-parity 60/60 checks PASS incl. SDK + Inspector 2.13.0 on CRuby 3 legs + native; measurement PASS; MT variant inventory PASS no release blockers | PASS | [native-run-53208654336/darwin-arm64/native-test-report.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/native-test-report.json), [native-test.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/native-test.log), [native-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/native-smoke.log), [native-probes.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/native-probes.log), [server-test.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/server-test.log), [v020-probes/summary.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/v020-probes/summary.log), [bounded-execution-repeat.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/bounded-execution-repeat.log), [toolchain-repros.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/toolchain-repros.log), [manifest.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/manifest.json), [gate-clean-runtime.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/gate-clean-runtime.json), [gate-wire-parity.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/gate-wire-parity.json), [gate-measurement.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/gate-measurement.json), [embedded-inventory.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/embedded-inventory.json), [sdk-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/sdk-smoke.log), [sdk-cancel-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/sdk-cancel-smoke.log), [wire-test.log](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/wire-test.log), [leg-identity.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/leg-identity.json), [evidence-aggregate.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/evidence-aggregate.json) |
| macOS 15 arm64 fresh candidate artifact measurements | same SHA256-bound candidate + measurements | tarball `mcp-example-server-0.1.1-darwin-arm64.tar.gz` 1,427,952 B SHA256 `d79be804…`; binary 3,578,128 B SHA256 `a7763fca…`; source tree SHA256 `84959b58…`; MT variant `libspinel_rt_mt.a` + `sp_json_mt.o` PASS/no blockers; cold-start initialize median 4.985 ms (min 4.392/max 7.033 timing), idle ping median 0.106 ms, echo call median 0.245 ms, peak RSS after init/list/call median 7,847,936 B (~7,664 KiB), repeated 200 calls median wall 27.160 ms | PASS | [manifest.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/manifest.json), [leg-identity.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/leg-identity.json), [measurement-details.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/measurement-details.json), [embedded-inventory.json](2027-01-01-v020-j-integration/native-run-53208654336/darwin-arm64/embedded-inventory.json) |
| Native workflow aggregate + m3-readiness join | both required target jobs + m3-readiness PASS at same source/tree/pins with 74-case current-schema inventory | run `53208654336` completed success at `headSha c9eded7`; darwin job `164784144616` success, linux job `164772141746` success, `m3-readiness` job `164792198300` success report status PASS, source tree `84959b58…` | PASS | [native-workflow-run-53208654336.json](2027-01-01-v020-j-integration/native-run-53208654336/native-workflow-run-53208654336.json), [m3-readiness-report.json](2027-01-01-v020-j-integration/native-run-53208654336/m3-readiness/m3-readiness-report.json), [m3-readiness-run.log](2027-01-01-v020-j-integration/native-run-53208654336/m3-readiness/m3-readiness-run.log) |
| Native target Ubuntu 24.04 x86-64 (`linux-x86_64`, required target) | 29 product tests PASS; all required native/distribution/clean-runtime/wire/SDK/Inspector/measurement probes/repeats gates PASS | job `164772141746` completed success at source `c9eded7`; 29 native product tests PASS; native smoke PASS; probes 6/6; server-test CRuby 9/native 9; v020 probes 17/17; bounded repeat 5/5; toolchain repros 0 faults; dist verify all 7 checks PASS; clean-runtime all 5 checks PASS; wire-parity 60/60 checks PASS incl. SDK and Inspector 2.13.0 4 legs each; measurement PASS; candidate source tree `84959b58...`; MT variant inventory PASS no release blockers | PASS | [native-run-53208654336/linux-x86_64/native-test-report.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/native-test-report.json), [native-test.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/native-test.log), [native-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/native-smoke.log), [native-probes.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/native-probes.log), [server-test.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/server-test.log), [v020-probes/summary.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/v020-probes/summary.log), [bounded-execution-repeat.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/bounded-execution-repeat.log), [toolchain-repros.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/toolchain-repros.log), [manifest.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/manifest.json), [gate-clean-runtime.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/gate-clean-runtime.json), [gate-wire-parity.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/gate-wire-parity.json), [gate-measurement.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/gate-measurement.json), [embedded-inventory.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/embedded-inventory.json), [sdk-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/sdk-smoke.log), [sdk-cancel-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/sdk-cancel-smoke.log), [wire-test.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/wire-test.log), [leg-identity.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/leg-identity.json), [evidence-aggregate.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/evidence-aggregate.json) |
| Linux x86-64 fresh candidate artifact identity/measurements | one SHA256-bound candidate per target; inspect/clean-smoke/CRuby-source/clean-runtime/wire-parity/measurement PASS; artifact/size/RSS/latency recorded | tarball `mcp-example-server-0.1.1-linux-x86_64.tar.gz` 1,841,632 B SHA256 `2f7b451d…`; binary 4,746,400 B SHA256 `e068e249…`; source tree SHA256 `84959b58…`; MT variant `libspinel_rt_mt.a` + `sp_json_mt.o` PASS/no blockers; cold-start initialize median 3.455 ms (wall median 4.590 ms; min 2.774/max 5.231 timing), idle ping median 0.058 ms, echo call median 0.227 ms, peak RSS after init/list/call median 9,105,408 B (~8,892 KiB), repeated 200 calls median wall 28.366 ms, extracted install 5,172,161 B | PASS | [manifest.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/manifest.json), [leg-identity.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/leg-identity.json), [measurement-details.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/measurement-details.json), [clean-runtime-details.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/clean-runtime-details.json), [embedded-inventory.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/embedded-inventory.json) |
| Linux x86-64 real-client interop (pinned ruby-sdk + MCP Inspector 2.13.0) | SDK pin match, lifecycle/tools/call/logging/cancel smoke PASS; Inspector 2.13.0 CRuby 3 legs + native leg negotiate `2025-11-25` and pass; Inspector node/npm versions recorded | SDK smoke 4/4 PASS incl. logging smoke; cancel smoke CRuby+native PASS; Inspector 4/4 PASS; no skipped required native check | PASS | [sdk-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/sdk-smoke.log), [sdk-cancel-smoke.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/sdk-cancel-smoke.log), [gate-wire-parity.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/gate-wire-parity.json), [wire-parity-details.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/wire-parity-details.json) |
| Negative controls (wire/clean-runtime/measurement/distribution) | verifier/wire/clean-runtime/dependency/embedded/measurement negative controls reject mutations/corruption | all recorded PASS per target gate reports (`negative-controls:dist-wire`, `negative-controls:m2h-wire`, clean-runtime negative controls, measurement negative controls, inspect/clean-smoke/integrity controls) | PASS | [gate-wire-parity.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/gate-wire-parity.json), [gate-clean-runtime.json](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/gate-clean-runtime.json), [clean-runtime-negative-controls.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/clean-runtime-negative-controls.log), [measurement-negative-controls.log](2027-01-01-v020-j-integration/native-run-53208654336/linux-x86_64/measurement-negative-controls.log) |
| Docs/API/README/CHANGELOG reconciliation | public API reference matches implemented #115–#119 surface exactly; migration notes; ADR 0006/0011/0012 records; README/limits/unsupported; CHANGELOG/release-note draft without overwriting v0.1.x | `docs/api-reference.md` reconciled; ADR 0006/0011/0012 updated; README/support/limits/unsupported updated; `docs/release-notes/v0.2.0.md` draft and CHANGELOG draft added with v0.1.0/v0.1.1 preserved; roadmap/gap/embedded inventory updated; notice digests pinned; docs links 0 bad | PASS | [docs/api-reference.md](../api-reference.md), [README.md](../../README.md), [docs/release-notes/v0.2.0.md](../release-notes/v0.2.0.md), [CHANGELOG.md](../../CHANGELOG.md), [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md), [ADR 0011](../decisions/0011-schema-subset-expansion-feasibility.md), [ADR 0012](../decisions/0012-v020-public-api-protocol-contract.md), [docs/embedded-component-inventory.md](../embedded-component-inventory.md) |
| #113 schema expansion disposition | NOT implemented in v0.2.0; explicit maintainer deferral request recorded; `pattern`/`patternProperties` NO-GO/Unsupported; M1 subset unchanged | documented in ADR 0011 v0.2.0 disposition, ADR 0012 reconciliation, `docs/api-reference.md`, README, release-note draft and this record; no schema keyword added; schema tests pass | PASS (deferral requested; not implemented) | [ADR 0011](../decisions/0011-schema-subset-expansion-feasibility.md), [docs/api-reference.md](../api-reference.md), [README.md](../../README.md) |
| Scope/release guard | no tag, release, publication, visibility change, toolchain pin change, v0.1.x artifact/historical edit, #104/#109 release file edit, or v0.3+ feature | diff scope is reconciliation/evidence/native test workflow/logging integration test only; no `docs/pins`/release-note v0.1 edits; `AotMCP::VERSION` stays 0.1.1; no publication/tag command | PASS | `git diff --name-only origin/main...HEAD`, [docs/results/2027-01-01-v020-j-integration.md](2027-01-01-v020-j-integration.md) |

### Native cancellation/rerun history (honest record)

- Run `53208654336` at head `c9eded7513855e4577f104ef2493c51630e74dcd`:
  darwin-arm64 job `164772141306` was externally cancelled at
  `2027-01-01T22:36:49Z` (infrastructure/runner cancellation, not a test
  failure; no FAIL/COMPILE-FAIL/TIMEOUT occurred in completed steps; it
  is **not** claimed PASS from that attempt). Linux job `164772141746`
  completed success at `22:53:47Z`.
- After Linux completed, `gh run rerun 53208654336 --job 164772141306`
  produced replacement darwin-arm64 job `164784144616` (queued at
  `22:54:20Z`, started `22:59:24Z`, completed success `23:16:21Z`);
  `m3-readiness` job `164792198300` completed success at `23:16:39Z` and
  the workflow run concluded `success` for both required targets with
  the same source commit/tree pins. The first cancelled attempt is not
  claimed PASS; the rerun result is the recorded darwin-arm64 PASS.
- Earlier #119 native run `53199402033` (head `d3be7c8`) completed
  success on both targets and is historical #119 evidence; it is not
  substituted for this #120 source revision. Only jobs completed success
  on run `53208654336` at `c9eded7` count as this gate's PASS.
- Earlier #119 native run `53199402033` is historical evidence owned by
  #119; this result record does not reinterpret any prior cancellation or
  substitute a non-target host for a required target. Only jobs completed
  success at this exact source revision count as PASS.

### Maintainer disposition and sign-off request

No maintainer approval is self-claimed. Requested maintainer disposition
for v0.2.0 completion (issue #120 gate):
1. Review and accept the reconciled additive/opt-in v0.2.0 public API
   surface in `docs/api-reference.md` and ADR 0006/0012 review records
   (#115 pagination invalid-cursor migration, #116 content types/bounds
   incl. tightened text bounds, #117 progress/context, #118 cooperative
   cancellation/deadline/opt-in bounded execution, #119 opt-in logging).
2. Confirm the explicit **#113 deferral**: bounded non-regexp schema
   expansion is NOT implemented in v0.2.0; `pattern`/`patternProperties`
   remain NO-GO/Unsupported; any ADR 0011 follow-up requires separate
   maintainer acceptance and implementation/native evidence.
3. Confirm remaining limits/unsupported behavior documented in README,
   release-note draft and api-reference (default `:sync` limits,
   bounded-mode cooperative non-preemptive limits, no resources
   capability/endpoints for resource content, no log redaction/
   persistence/modern logLevel, no schema expansion, no v0.3+ features).
4. Confirm this integration gate evidence and authorize any separate
   tag/release/publication path (not authorized or performed here). No
   tag, GitHub Release, RubyGems/npm publication or repository visibility
   change occurred in #120.

## Compatibility and maintenance cost

- v0.2.0 additions are additive/opt-in with preserved v0.x defaults;
  migration notes record invalid `tools/list` cursor rejection, tightened
  oversized-text content bounds, opt-in logging capability, opt-in
  deadline and opt-in bounded execution timing/cancellation behavior.
  Frozen v0.1.x entries remain valid; historical v0.1.0/v0.1.1 notes/
  artifacts unchanged.
- The pinned Spinel MT runtime/JSON variant (`libspinel_rt_mt.a` +
  `sp_json_mt.o`, same source/license/notice obligations) is selected
  automatically for v0.2.0 thread/Mutex use; inventory acceptance and
  notice digests are updated; no new embedded component or runtime gem
  dependency was added (stdlib `json` only).
- #120 adds test-only native workflow steps for required native smoke/
  probe-goldens/server-driver coverage and a bounded-mode logging
  integration test; no tag/release/visibility/pin change.

## Bounded conclusion

Proven on the exact tested product/package source revision
`c9eded7513855e4577f104ef2493c51630e74dcd`: complete CRuby
3.4.13/4.0.10/4.1.0 checks (29 product tests each, docs/API/tool
self-tests/links/notice), both frozen-string-literal product oracles
(29/29), and both required pinned-Spinel native targets — macOS 15 arm64
and Ubuntu 24.04 x86-64 — with fresh SHA256-bound candidate
distribution (same source tree SHA256 `84959b58…`), clean-runtime, 29
native product tests per target, wire parity/interop (pinned ruby-sdk +
MCP Inspector 2.13.0; 60/60 gate checks per target), measurements, #111
probes 17/17, repeated bounded runs 5/5, negative controls and MT-variant
inventory PASS, plus m3-readiness join PASS. The darwin-arm64 first
attempt was externally cancelled and the recorded success comes from the
replacement job `164784144616`; cancellation/rerun history is recorded
honestly above. Reconciled docs/API/ADR/README/CHANGELOG/release-note
draft, explicit #113 deferral and maintainer sign-off request are
recorded; no tag/release/publication/API freeze beyond reviewed v0.2.0
additions is claimed. The final #120 docs/evidence delta after
`c9eded7` changes only non-packaged ADR 0012 reconciliation and
`docs/results/` result/logs, not product/package inputs; final PR head
CI scaffold result is tracked on PR #141.
