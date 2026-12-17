# Experiment result: M1 runtime migration and the product-contract test gate

Status: **PASS** on CRuby 3.4.13, CRuby 4.0.10, and pinned Spinel (macOS
arm64) — with one **FAIL** cell on the `compat_hash_inspect` golden
under the 4.0-series oracle, classified as the recorded D01 display
difference (not a compiler defect). Linux x86-64 native: **NOT RUN**
locally — covered by the required CI leg via manual `workflow_dispatch`
(the native workflow runs on merge to main and dispatch only, per the
#21 cost gate — never per-PR): run
[50060105444](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50060105444)
at head a9a87aab passed on both matrix legs, following earlier passing
run
[49978639907](https://github.com/ttbc-dev/ruby-mcp/actions/runs/49978639907)
at head ee1145d5.

Issue: #24 — executable CRuby+Spinel product-contract gate plus the
#31/#23 runtime migration.

## Reproduction

- Date: 2026-12-17; host: macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  Spinel `355f03cb3c2b2fa2ce345dce8986419a0e8b815d` (tag 2026.11.29,
  installed `~/.local/spinel-2026.11.29` — see
  [spinel-version.txt](2026-12-17-m1-runtime-migration/spinel-version.txt));
  CRuby development pin 4.0.10, supported series 3.4.x / 4.0.x;
  semantic oracle CRuby 4.0.10 run with `--enable-frozen-string-literal`.
- Exact runtimes (verified upstream latest-stable at implementation):
  - `ruby 3.4.13 (2026-11-19 revision 48857d6f2e) +PRISM [arm64-darwin25]`
    — [cruby-3.4.13-version.txt](2026-12-17-m1-runtime-migration/cruby-3.4.13-version.txt)
  - `ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM [arm64-darwin25]`
    — [cruby-4.0.10-version.txt](2026-12-17-m1-runtime-migration/cruby-4.0.10-version.txt)
  - Tarball sha256 recorded in the pins file was verified by download:
    `b53eef…d9f1` (4.0.10), `d0d3bf…351a` (3.4.13).
- Exact commands:

  ```sh
  mise exec ruby@4.0.10 -- make check                    # 4.0.x series gate
  mise exec ruby@3.4.13 -- make check                    # 3.4.x series gate
  mise exec ruby@4.0.10 -- make native-test REQUIRE=1    # required native product gate
  mise exec ruby@4.0.10 -- make native-probes            # M0 probes under Spinel
  mise exec ruby@4.0.10 -- make native-smoke             # M0 smoke under Spinel
  RUBY=<4.0.10> RUBYOPT="--enable-frozen-string-literal" \
      make spinel-compat-cruby                           # flagged semantic oracle
  make spinel-compat                                     # same battery under Spinel
  RUBY=/usr/bin/ruby ruby tools/check.rb                 # out-of-series negative case
  ```

- Evidence provenance: the check logs, native-test logs, per-entry
  compile/run logs, and native-probes/smoke logs below were re-captured
  at head `298567a` — the product-test runners now print repo-relative
  entry names and key-derived artifact paths (e.g.
  `test/protocol/module_contract_test.rb`,
  `.tmp/native-test/protocol/module_contract_test.run.log`); earlier
  basename-only captures were superseded.
- Input provenance: probe goldens in `probes/*.out` and compat goldens
  in `experiments/spinel-compat/*.out` are authored expectations
  (CRuby 3.3.6 for the compat battery); the scaffold contract test
  `test/protocol/module_contract_test.rb` is new in this change.

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | `check: all green`, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-17-m1-runtime-migration/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-17-m1-runtime-migration/cruby-3.4.13-check.log) |
| product tests @ 4.0.10 (check leg) | 2 entries PASS | `test/protocol/module_contract_test.rb`, `test/smoke_test.rb` PASS | PASS | inside check log above |
| product tests @ 3.4.13 (check leg) | 2 entries PASS | `test/protocol/module_contract_test.rb`, `test/smoke_test.rb` PASS | PASS | inside check log above |
| `make native-test REQUIRE=1` | every entry PASS under pinned Spinel | 2 entries compiled+ran, PASS | PASS | [native-test-darwin-arm64.log](2026-12-17-m1-runtime-migration/native-test-darwin-arm64.log), per-entry [compile](2026-12-17-m1-runtime-migration/module_contract_test.compile.log)/[run](2026-12-17-m1-runtime-migration/module_contract_test.run.log) logs |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS, exit 0 | PASS | [native-probes-darwin-arm64.log](2026-12-17-m1-runtime-migration/native-probes-darwin-arm64.log) |
| `make native-smoke` | smoke PASS under Spinel | PASS, exit 0 | PASS | [native-smoke-darwin-arm64.log](2026-12-17-m1-runtime-migration/native-smoke-darwin-arm64.log) |
| `spinel-compat-cruby` @ 4.0.10 `--enable-frozen-string-literal` | oracle reproduces authored goldens | 31 PASS / 1 FAIL | FAIL on `compat_hash_inspect` — classified below | [spinel-compat-cruby-4.0.10-fsl.log](2026-12-17-m1-runtime-migration/spinel-compat-cruby-4.0.10-fsl.log) |
| `make spinel-compat` (pinned Spinel) | battery outcome recorded | 28 PASS / 4 FAIL / 0 COMPILE-FAIL, infra exit 0 | PASS (results = recorded divergences) | [spinel-compat-darwin-arm64.log](2026-12-17-m1-runtime-migration/spinel-compat-darwin-arm64.log) |
| `tools/check.rb` under out-of-series runtime (2.6.10) | runtime leg FAILs loudly | `FAIL runtime is a supported CRuby series — 2.6.10` plus `FAIL syntax compat_kwargs_transform.rb` (2.6 grammar); `check: 2 failure(s)`, exit 1 | PASS (gate behaves) | [cruby-2.6.10-outofseries-check.log](2026-12-17-m1-runtime-migration/cruby-2.6.10-outofseries-check.log) |
| runner `--self-test`s | every fabricated failure mode rejected | `product-test self-test: 11 ok / 0 bad`; `native-test self-test: 15 ok / 0 bad` | PASS | [product-test-selftest.log](2026-12-17-m1-runtime-migration/product-test-selftest.log), [native-test-selftest.log](2026-12-17-m1-runtime-migration/native-test-selftest.log) — `make check` captures `--self-test` output and prints only the PASS leg, so the counts are not inside the check logs |
| Linux x86-64 native legs | required CI leg covering the branch | local run impossible; `workflow_dispatch` run [50060105444](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50060105444) at head a9a87aab passed on `blacksmith-2vcpu-ubuntu-2404` (earlier run [49978639907](https://github.com/ttbc-dev/ruby-mcp/actions/runs/49978639907) at ee1145d5 also passed) | NOT RUN locally / PASS via dispatch | run links inline |

## Version-difference classification

- `compat_hash_inspect` is the **D01** display difference (ADR 0004):
  the authored golden carries the 3.3.6 rendering `{"k"=>1}`; both the
  pinned Spinel and the flagged 4.0.10 oracle print the 4.0-series
  `{"k" => 1}`. The two 4.0-era outputs are byte-identical — Spinel
  *agrees with its semantic oracle*; the FAIL is against the
  historical 3.3.6 golden, narrowly classified, never normalized.
- The other three native battery FAILs (`compat_const_missing`,
  `compat_ractor_noenc`, `compat_requires`) PASS under the oracle —
  i.e. they are real Spinel divergences already in the M0 finding
  inventory, unchanged by the migration.
- No probe golden was edited; M0 results and the 3.3.6 pins record are
  preserved (`cruby.superseded` in the pins file keeps the 3.3.6 source
  and digest as build-host provenance).

## Compatibility and maintenance cost

- One new permanent CI step inside `native.yml` (product contract
  tests) at the existing main-push/manual triggers — no new per-PR
  spend. The scaffold workflow now runs the CRuby gate on both series
  (2 OS × 2 series = 4 cheap legs).
- `make check` now fails under an interpreter outside the supported
  series — intentional: a green run on an unsupported runtime verifies
  nothing about the product.
- The frozen-literal oracle needs no separate build: it is the same
  4.0.10 runtime invoked with `--enable-frozen-string-literal`
  (`RUBYOPT`), per the upstream Spinel contract.

## Bounded conclusion

- Proven on macOS arm64: the same authored assertion source executes
  under CRuby 3.4.13, CRuby 4.0.10, and the pinned Spinel; broken
  entries return nonzero on both gates; the runner self-tests reject
  every fabricated failure mode (failing assertion, nonzero process,
  sentinel-without-status, status-without-sentinel, sentinel appearing
  only as a substring of another line, compile failure, compile/run
  timeout, a descendant outliving a timed-out leader, same-basename
  entries in different directories, missing compiler, zero entries,
  zero entries with an absent compiler, stale binary).
- Recorded separately per policy: unflagged series checks (PASS on
  both), flagged-oracle comparison (31/1 with the D01 classification),
  and native execution (PASS under `--require` semantics locally).
- Linux x86-64 legs: verified via manual `workflow_dispatch` run
  50060105444 at head a9a87aab — the required product-test step passed
  on both matrix legs (`blacksmith-2vcpu-ubuntu-2404`,
  `blacksmith-6vcpu-macos-15`). No M1 protocol behavior is implied
  beyond the scaffold contract.
