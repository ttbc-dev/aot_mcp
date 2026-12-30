# Result: CRuby 4.1 support and primary runtime migration (#103)

Status: **PASS on local macOS arm64 (CRuby 3.4.13 / 4.0.10 / 4.1.0 and
pinned Spinel 22e95820); CI-linked Linux/macOS evidence is recorded in
the matrix below and completed by the push/PR native and scaffold runs.**

Issue: #103 — Support Ruby 4.1 and migrate the primary CRuby development
runtime. Non-goals observed: the v0.1.0 frozen release/tag/assets,
`docs/release-notes/v0.1.0.md`, historical M3 inventory
(`docs/results/2026-12-23-m3-readiness/evidence-inventory.json`) and M3/M4
candidate evidence snapshots are unchanged; the documented living-notice
digest refresh in `docs/results/2026-12-24-m4-c-licensing*` carries an
explicit refresh note (same precedent as #71/#98). The Spinel pin and its
CRuby 4.0.10 build host are unchanged; no v0.1.1 tag/release/publication
is performed.

## Reproduction

- Date: 2026-12-30 (local macOS arm64; UTC timestamps in logs).
- Base: `origin/main` `3ab464ae3876e625a231863fbbc0d09bc7daaab4` (post
  v0.1.0 publication record). Tested product implementation revision:
  `39b1dd580ba238515309168bf17ccf628309e39d` (tree
  `bc813cb40558f7ac018a23e9beb829fd61f8ff21`, pins SHA256
  `1e2acfde5d2d63345b7977af939ee3cf7d824a6387d338d3a25915d1602aaf9f`);
  the local combined distribution-evidence run was rebuilt at docs/evidence
  commit `317ecf3e2eaaebf43d44c28694a470df8abd5bd4` (same packaged
  source-tree SHA256
  `86d2d73c4f1f4085d95f149730122b817a83d6f71c2efd5a71b13bc5d0304e80`).
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  CRuby development pin and semantic oracle `4.1.0`; supported series
  `3.4.13`, `4.0.10`, `4.1.0`; Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`,
  compiler SHA256 `0be86c3a…`) built with its recorded CRuby `4.0.10`
  build host; protocol `2025-11-25`; ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` and MCP Inspector `2.13.0`
  (harness-only).
- Installed runtimes (local mise; [versions.txt](2026-12-30-ruby-41-support/versions.txt)):
  `ruby 3.4.13 (2026-11-19 revision 48857d6f2e) +PRISM [arm64-darwin25]`
  / json 2.9.1, `ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM
  [arm64-darwin25]` / json 2.18.3, `ruby 4.1.0 (2026-12-25 revision
  149c31e378) +PRISM [arm64-darwin25]` / json 3.3.2.
- Ruby 4.1.0 source verification: release announcement
  https://www.ruby-lang.org/en/news/2026/12/25/ruby-4-1-0-released/ and
  `ruby-4.1.0.tar.gz` re-downloaded locally with SHA256
  `26d71377347b7d8c608b562684ebdcd052737586da1b0891c4766ec65a6be2d3`.
- CI product/evidence runs were executed at source `317ecf3` (local
  evidence commit; same product/package source tree
  `86d2d73c4f1f4085d95f149730122b817a83d6f71c2efd5a71b13bc5d0304e80`);
  follow-up commits `9faa256` and `840df4b` added build-host workflow
  assertions, tests, pins/README wording and docs/evidence; follow-up
  PR #110 aligns the #105 advisory compatibility lane
  (workflow/tool/tests/docs) and corrects this result's CI references.
  None of these change `lib/**`/`examples/**`. CRuby
  3.4.13/4.0.10/4.1.0 local checks verify them. The completed all-6-leg
  scaffold CI evidence is run `52617486836` at source `317ecf3` (same
  packaged source tree); later PR-final-head scaffold runs observed
  Linux 3/3 and macOS 4.1.0 PASS, while some macOS 3.4.13/4.0.10 legs
  were cancelled while queued for GitHub-hosted runner capacity and are
  not claimed as PASS.
- Exact local commands:

```sh
mise exec ruby@3.4.13 -- ruby tools/check.rb
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@4.1.0 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.0.10 -- ruby tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.1.0 -- ruby tools/product_test.rb
make native-probes
make native-smoke
ruby tools/native_test.rb --require --spinel "$(./tools/spinel_pin.sh --bin)"
make wire-test
make server-test
make transport-test
make sdk-smoke
ruby tools/native_quickstart_check.rb --require --spinel "$(./tools/spinel_pin.sh --bin)"
make dist
make dist-inspect
make dist-verify REQUIRE=1
make dist-clean-runtime REQUIRE=1
make dist-wire-parity REQUIRE=1
make dist-measure REQUIRE=1
```

## Pre-change baseline (clean tree at base `3ab464a`)

- CRuby 3.4.13 and 4.0.10 `tools/check.rb`: `check: all green` (all product
  tests, probes, pins, negative controls, packaging/release automation
  self-tests, public API consumption, docs links).
- Pinned Spinel `22e95820` on macOS arm64: 6/6 probes, native smoke, 21/21
  native product tests, wire 13/13 (CRuby+native), server 9/9
  (CRuby+native), transport 19/19 (CRuby+native), pinned ruby-sdk smoke
  (CRuby+native) all PASS before any change.
- Ruby 4.1.0 pre-change baseline: `tools/check.rb` failed on the old
  runtime-series gate (expected) and on the real JSON
  duplicate-key probe/codec tests; after those fixes the complete suite
  passes below without relaxing any assertion.

## Ruby 4.1 changes affecting the supported subset

- Bundled `json` moved from 2.18.3 to 3.3.2: duplicate object keys are
  rejected by default in both parser and generator. ruby-mcp's documented
  codec contract is last-occurrence-wins, so `Protocol::JSONCodec.decode`
  now passes `allow_duplicate_key: true` explicitly (accepted by CRuby
  3.4/4.0 json, CRuby 4.1 json, and the pinned Spinel json package) and
  the JSON parity probe requests the same documented mode. The golden
  output is unchanged; no assertion was relaxed. Focused duplicate-key
  regression assertions (simple, escaped/decoded key, nested) were added
  to `test/protocol/json_codec_test.rb`.
- `Regexp` instances are frozen and `Symbol#to_s` returns a frozen string;
  no shared product source mutates them (full suite PASS, including the
  frozen-string-literal oracle).
- `Set#to_set` no longer accepts arguments; product source has no such
  call (only no-argument experiment probes).
- `prism`, `tsort`, `win32-registry` became bundled gems and net-ftp /
  net-pop were removed; ruby-mcp depends only on stdlib `json` at runtime
  and its tooling requires no removed gem.
- More void-value syntax forms are rejected; all tracked `.rb` files pass
  syntax checks under 4.1.0.

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| CRuby 3.4.13 `tools/check.rb` | all legs green | `check: all green` | PASS | [check-cruby-3.4.13.log](2026-12-30-ruby-41-support/check-cruby-3.4.13.log) |
| CRuby 4.0.10 `tools/check.rb` | all legs green | `check: all green` | PASS | [check-cruby-4.0.10.log](2026-12-30-ruby-41-support/check-cruby-4.0.10.log) |
| CRuby 4.1.0 `tools/check.rb` | all legs green | `check: all green` | PASS | [check-cruby-4.1.0.log](2026-12-30-ruby-41-support/check-cruby-4.1.0.log) |
| 4.0.10 frozen-string-literal oracle | product tests PASS | `product tests: 21 PASS / 0 FAIL` | PASS | [frozen-oracle-4.0.10.log](2026-12-30-ruby-41-support/frozen-oracle-4.0.10.log) |
| 4.1.0 frozen-string-literal oracle | product tests PASS | `product tests: 21 PASS / 0 FAIL` | PASS | [frozen-oracle-4.1.0.log](2026-12-30-ruby-41-support/frozen-oracle-4.1.0.log) |
| Pinned Spinel native probes (darwin-arm64) | 6/6 goldens | 6 PASS | PASS | [native-suite-darwin-arm64.txt](2026-12-30-ruby-41-support/native-suite-darwin-arm64.txt) |
| Pinned Spinel native smoke (darwin-arm64) | `smoke: PASS` | `native smoke: PASS` | PASS | same |
| Pinned Spinel native product tests (darwin-arm64) | 21/21 PASS | `21 PASS / 0 FAIL` | PASS | same |
| Pinned Spinel wire/server/transport tests (darwin-arm64) | 13/13, 9/9, 19/19 each runtime | all PASS | PASS | same |
| Pinned ruby-sdk real-client smoke (CRuby 4.1.0 + native) | PASS | both PASS, pinned commit | PASS | same |
| Fresh-checkout native quickstart (darwin-arm64) | both README examples PASS | 2/2 PASS | PASS | [native-quickstart-darwin-arm64.log](2026-12-30-ruby-41-support/native-quickstart-darwin-arm64.log) |
| Distribution build/inspect (darwin-arm64, combined candidate at `317ecf3`) | archive built, whitelist/ABI/notice PASS | PASS, binary SHA256 `a5913ca9…` (2,757,712 bytes), tarball `930f6034…` (1,164,736 bytes), minos 26.0 local note | PASS | [dist-build-inspect-darwin-arm64.txt](2026-12-30-ruby-41-support/dist-build-inspect-darwin-arm64.txt) |
| Distribution `dist-verify` combined with all hooks (darwin-arm64) | 7 verification checks PASS | build-manifest/inspect/clean-smoke/cruby-source/clean-runtime/wire-parity/measurement all PASS | PASS | [dist-verify-darwin-arm64.log](2026-12-30-ruby-41-support/dist-verify-darwin-arm64.log), [manifest](2026-12-30-ruby-41-support/dist-verify-manifest-darwin-arm64.json) |
| Distribution clean-runtime/ABI/inventory gate (darwin-arm64) | 5/5 checks PASS | PASS, 0 blockers | PASS | [gate](2026-12-30-ruby-41-support/dist-clean-runtime-gate-darwin-arm64.json) |
| Distribution wire parity + real clients (darwin-arm64) | 3.4.13/4.0.10/4.1.0/native legs + SDK/Inspector each PASS | 60/60 checks PASS, parity PASS | PASS | [gate](2026-12-30-ruby-41-support/dist-wire-parity-gate-darwin-arm64.json) |
| Distribution measurement gate (darwin-arm64) | workloads + negative controls PASS | PASS | PASS | [gate](2026-12-30-ruby-41-support/dist-measure-gate-darwin-arm64.json) |
| Distribution evidence join (darwin-arm64) | 74/74 inventory cases PASS | `dist-evidence: PASS (74 case(s) joined...)` | PASS | [aggregate](2026-12-30-ruby-41-support/dist-evidence-aggregate-darwin-arm64.json) |
| Scaffold PR CI run `52617486836` (source `317ecf3`, 3.4.13/4.0.10/4.1.0 × Ubuntu 24.04/macOS 15) | all 6 legs green | all 6 legs PASS (macOS 4.0.10/3.4.13/4.1.0 and Linux 3.4.13/4.0.10/4.1.0; two macOS legs were rerun after initial queue cancellation and completed success) | PASS | https://github.com/ttbc-dev/ruby-mcp/actions/runs/52617486836 |
| Final-head Scaffold PR CI run `52632893380` (source `840df4b`) | all 6 legs green | Linux x86-64 3.4.13/4.0.10/4.1.0 PASS; macOS arm64 4.1.0 PASS; macOS arm64 3.4.13 and 4.0.10 NOT RUN (cancelled in runner queue before execution; never completed PASS at this head). All-6-leg PASS evidence remains run `52617486836` at source `317ecf3` and local macOS 3.4.13/4.0.10/4.1.0 checks. | NOT RUN | https://github.com/ttbc-dev/ruby-mcp/actions/runs/52632893380 |
| Native CI run `52617493637` Linux x86-64 leg (source `317ecf3`) | pinned Spinel build (4.0.10 build host), 21/21 native tests, quickstart, wire parity 3.4.13/4.0.10/4.1.0/native, real clients, clean-runtime, measurement, 74/74 inventory | PASS — Spinel compiler `spinel unreleased (22e95820) [gcc 13.3.0]`, 21/21 native tests, 60/60 wire-parity checks, 74/74 aggregate join, 0 blockers | PASS | [leg identity](2026-12-30-ruby-41-support/ci-linux-leg-identity.json), [native report](2026-12-30-ruby-41-support/ci-linux-native-test-report.json), [aggregate](2026-12-30-ruby-41-support/ci-linux-evidence-aggregate.json), [verify log](2026-12-30-ruby-41-support/ci-linux-dist-verify.log), [job](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52617493637/job/162846267542) |
| Native CI run `52617493637` macOS arm64 leg (source `317ecf3`) | pinned Spinel build (4.0.10 build host), 21/21 native tests, quickstart, wire parity 3.4.13/4.0.10/4.1.0/native, real clients, clean-runtime, measurement, 74/74 inventory | PASS — Spinel compiler `spinel unreleased (22e95820) [apple clang 17.0.0 (cc)]`, 21/21 native tests, 60/60 wire-parity checks, 74/74 aggregate join, 0 blockers, macOS 15 arm64 candidate tarball `fc869cba…` / binary `b03fa56a…` | PASS | [leg identity](2026-12-30-ruby-41-support/ci-darwin-leg-identity.json), [native report](2026-12-30-ruby-41-support/ci-darwin-native-test-report.json), [aggregate](2026-12-30-ruby-41-support/ci-darwin-evidence-aggregate.json), [verify log](2026-12-30-ruby-41-support/ci-darwin-dist-verify.log), [job](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52617493637/job/162846264538) |
| Native CI m3-readiness (source `317ecf3`) | both targets joined, same source tree/commit/pins | PASS — 74/74 cases on both targets, same source tree/commit/pins, 0.1.0 | PASS | [m3 readiness report](2026-12-30-ruby-41-support/ci-m3-readiness-report.json), [run log](2026-12-30-ruby-41-support/ci-m3-readiness-run.log), [job](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52617493637/job/162858935895) |

## Divergence classification

- **(a) CRuby semantic/version change:** Ruby 4.1's bundled `json` 3.3.2
  rejects duplicate object keys by default (minimal reproducer:
  `mise exec ruby@4.1.0 -- ruby -rjson -e 'p JSON.parse(%q[{"a":1,"a":2}])'`
  raises `JSON::ParserError: duplicate key "a" at line 1 column 1`;
  CRuby 3.4.13/4.0.10 and pinned Spinel return `{"a"=>2}`). This is an
  upstream library default change, not a ruby-mcp or Spinel regression.
  ruby-mcp preserves its documented last-wins contract by passing
  `allow_duplicate_key: true` explicitly in `JSONCodec.decode` and the
  probe, with focused regression tests; no upstream bug report is needed
  (behavior is intentional and documented upstream).
- **(b) ruby-mcp/dependency regression:** none observed.
- **(c) Spinel limitation/compiler/runtime issue:** none observed. The
  unchanged pinned Spinel `22e95820` compiles and runs the same product
  tests and 74-case distribution evidence with wire/server/transport
  parity against CRuby 3.4.13, 4.0.10 and 4.1.0 on macOS arm64 (local)
  and Linux x86-64 (CI).
- **(d) Test/tooling issue:** living notice digests, documentation/CI
  policy tests, current 74-case evidence inventory and the M4-C
  candidate evidence refresh were updated; no product behavior was
  masked or skipped.

## Compatibility and maintenance cost

- CRuby 4.1.0 becomes the primary development/oracle runtime; 3.4.13 and
  4.0.10 stay required compatibility series in every CI matrix and in
  wire-parity/client verification (74-case inventory: 62 prior cases +
  10 `wire:cruby-4.1.0:*` + 2 `client-*:cruby-4.1.0`).
- The pinned Spinel compiler remains `22e95820` and its build-host CRuby
  remains 4.0.10 (ADR 0004 role separation); no speculative compiler or
  dependency update is introduced.
- The historical M3 inventory
  (`docs/results/2026-12-23-m3-readiness/evidence-inventory.json`) is
  unchanged; active workflows/release promotion use the current 74-case
  inventory in this result directory.
- Living notice digests (`README.md`, `README.dist.txt`,
  `CONTRIBUTING.md`) were refreshed with the documented M4-C evidence
  refresh note; no license/notice conclusion changed. The frozen
  M3/M4 contract documents remain historical v0.1.0 snapshots; current
  support policy is recorded in `docs/product-direction.md`,
  `docs/pins/toolchain.json`, README/CONTRIBUTING and this result.
- The Spinel build-host mechanism changed from "default setup Ruby" to
  an explicit `RUBY_40` PATH override with a fail-closed
  `RUBY_VERSION == "4.0.10"` assertion in all three Spinel build steps
  (native workflow, release build job, release verify job);
  `release_automation_test.rb` asserts the per-step count and contents
  for both workflow files.

## Bounded conclusion

Verified locally on macOS arm64: all three CRuby series pass the complete
check suite, both frozen-string-literal oracle runs pass, Ruby 4.1's json
3.x duplicate-key default is compensated explicitly without relaxing
assertions, and the unchanged Spinel pin compiles/runs all 21 product
tests, probes, wire/server/transport, real-client and distribution gates.
Linux x86-64 and cross-platform evidence status is completed by the CI
run links above when available; no unresolved product regression or
Spinel divergence was observed.
