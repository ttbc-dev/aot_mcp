# Experiment result: M3-G distribution readiness gate and M4 hand-off

Status: **PASS on both required distribution targets** — macOS 15
arm64 (CI `blacksmith-6vcpu-macos-15`) and Linux x86-64 (CI
`blacksmith-2vcpu-ubuntu-2404`) candidates built from one source
revision `849e2fbf2546b0845a11ce6c5ca98bb7fba5092f`; local macOS 26
arm64 validation is recorded separately as an additional platform
observation. This is an M3 **candidate** readiness result only: no tag,
GitHub release, package publication, license adoption, API freeze or
repository visibility change is made or implied. Unresolved
embedded-license/notice obligations remain explicit M4 release blockers.

Issue: #66 — M3-G: Gate M3 distribution readiness and hand off
verified candidates to M4. Frozen contract:
[m3-distribution-contract.md](../m3-distribution-contract.md). Candidate
distribution commits included: #79 (request-ID lifetime cap removal),
#62 (immutable candidate binding), #63 (wire parity/real clients), #64
(clean runtime/dependency/embedded inventory), #65 (measurements).

## Reproduction

- Date: 2026-12-23
- Source revision: `849e2fbf2546b0845a11ce6c5ca98bb7fba5092f` (clean tree
  at every candidate build; `package.sh` refuses a dirty tree). All
  three recorded candidate builds share source tree SHA256
  `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`
  and record the same commit in their package/verification manifests.
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  Spinel `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`,
  compiler SHA256
  `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`),
  CRuby development pin 4.0.10 / compatibility series 3.4.13, protocol
  `2025-11-25`. Harness-only clients: pinned ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` v1.13.1 (`json_schemer`
  2.5.0) and MCP Inspector `2.13.0` npm package with pinned integrity;
  Node `v24.22.1` / npm `11.19.1`.
- Hosts / runner observations (independent per platform):
  - CI `blacksmith-6vcpu-macos-15` — macOS 15.7.4, Darwin 24.6.0,
    arm64, 6 CPUs; candidate Mach-O `minos=15.0 sdk=15.5`.
  - CI `blacksmith-2vcpu-ubuntu-2404` — Ubuntu 24.04.4 LTS, Linux
    6.6.141 x86-64, 2 CPUs; candidate ELF x86-64, interpreter
    `/lib64/ld-linux-x86-64.so.2`, max `GLIBC_2.38`, stripped.
  - local macOS arm64 — macOS 26.7.1, Darwin 25.6.0, 6 CPUs; candidate
    Mach-O `minos=26.0 sdk=26.5` (separate observation; not used as the
    required macOS 15 readiness target).
- CI run:
  [51446106974](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51446106974)
  (`workflow_dispatch` on `issue-66-agent` at `849e2fb`, #21 spend
  policy): `native (blacksmith-6vcpu-macos-15)` PASS,
  `native (blacksmith-2vcpu-ubuntu-2404)` PASS, `m3-readiness` PASS.
- Exact commands:
  - CI per platform (`.github/workflows/native.yml`):
    ```sh
    make dist
    # verify one artifact with all three composable M3 gates:
    DIST_WIRE_RUBIES="3.4.13=$RUBY_34;4.0.10=$RUBY_40" \
      ./tools/dist_verify.sh "$(tools/dist_name.sh)" --require \
        --check 'clean-runtime=bash "$DIST_REPO_ROOT/tools/clean_runtime_gate.sh" --from-env --require' \
        --check 'wire-parity=$RUBY "$DIST_REPO_ROOT/tools/wire_parity_gate.rb" --from-env --require' \
        --check 'measurement=$RUBY "$DIST_REPO_ROOT/tools/measure_gate.rb" --from-env --require' \
        --out .tmp/evidence
    ruby tools/native_test.rb --require \
      --report .tmp/evidence/native-test-report.json \
      --out .tmp/evidence/native-test
    make wire-test
    make sdk-smoke
    ruby tools/dist_evidence.rb --manifest .tmp/evidence/manifest.json \
      --inventory docs/results/2026-12-23-m3-readiness/evidence-inventory.json \
      --report .tmp/evidence/manifest.json \
      --report .tmp/evidence/gate-clean-runtime.json \
      --report .tmp/evidence/gate-wire-parity.json \
      --report .tmp/evidence/gate-measurement.json \
      --out .tmp/evidence/evidence-aggregate.json --require
    ```
    The following `m3-readiness` CI job downloads both platform
    artifacts and runs:
    ```sh
    ruby tools/m3_readiness_gate.rb \
      --inventory docs/results/2026-12-23-m3-readiness/evidence-inventory.json \
      --target darwin-arm64=.tmp/m3-artifacts/macos15/evidence-aggregate.json,.tmp/m3-artifacts/macos15/native-test-report.json \
      --target linux-x86_64=.tmp/m3-artifacts/linux/evidence-aggregate.json,.tmp/m3-artifacts/linux/native-test-report.json \
      --out .tmp/m3-readiness/m3-readiness-report.json --require
    ```
  - Local macOS arm64 evidence assembly (after `make dist` and the same
    three-hook `dist_verify.sh --out .tmp/m3g-local-verify` command):
    ```sh
    ruby tools/native_test.rb --require \
      --report .tmp/m3g-local-native-test-report.json \
      --out .tmp/m3g-local-native-test
    ruby tools/dist_evidence.rb \
      --manifest docs/results/2026-12-23-m3-readiness/local-verification-manifest.json \
      --inventory docs/results/2026-12-23-m3-readiness/evidence-inventory.json \
      --report docs/results/2026-12-23-m3-readiness/local-verification-manifest.json \
      --report docs/results/2026-12-23-m3-readiness/local-gate-clean-runtime.json \
      --report docs/results/2026-12-23-m3-readiness/local-gate-wire-parity.json \
      --report docs/results/2026-12-23-m3-readiness/local-gate-measurement.json \
      --out docs/results/2026-12-23-m3-readiness/local-evidence-aggregate.json --require
    mise exec ruby@4.0.10 -- make check
    mise exec ruby@3.4.13 -- make check
    RUBYOPT=--enable-frozen-string-literal ruby tools/product_test.rb
    make native-smoke
    ```
  - Tracked readiness report reproduction (CI artifacts copied to
    `docs/results/2026-12-23-m3-readiness/`): `make m3-readiness`.
- Authored inputs/provenance: all new tooling is original plain
  Ruby/shell/Python; no third-party code copied. New for #66:
  `tools/m3_readiness_gate.rb`, `test/cruby_only/m3_readiness_test.rb`,
  and the optional `--report` JSON output of `tools/native_test.rb`;
  `THIRD_PARTY.md` is unchanged because no third-party material was
  added. Existing authored wire/clean-runtime/measurement harnesses are
  recorded in their M3-D/E/F result docs and `THIRD_PARTY.md`.

## Candidate artifacts (not committed; identity in manifests)

| Target / leg | Tarball SHA256 / bytes | Binary SHA256 / bytes | Install bytes | Source tree / commit |
| --- | --- | --- | --- | --- |
| Required macOS 15 arm64 (CI) | `b156530b7de4e819845b18be1f52d47d2041ef9ba1fd4c05c9a49c63568bf145` / 1,137,641 | `a3f1ebee7b246dddc0160feb1058b0a11b47df9bf5d9992013fbf0c257a3475d` / 2,707,824 | 2,961,239 | `021212ef0fc3…b975ea2` / `849e2fbf…` |
| Required Linux x86-64 (CI) | `670eab24af2e7b71cafe90eb91386cfc1c0d207be2bd1122f57c8ae545e4b6e7` / 1,481,324 | `c3d750b5ac2d1270a65678f20983e80444695308f4f4385f38c8767a7040ba5f` / 3,729,320 | 3,982,899 | same |
| Local macOS 26 arm64 (additional) | `41ef2e3b8cad6bc9c2b47858c1803eeaa16ac01813a761df778fbfeb7dd8dded` / 1,154,122 | `19a9fe5f2779d4bc08c0bfd7ebce8be5a262785bd11cc5f82407a1b874f98b02` / 2,757,696 | 3,011,109 | same |

The packaged `examples/session.jsonl` SHA256 is
`8b52d225b1ad316f8c0aec1c6505c3c18d0a056d3462cffba9c017d9f2b0cd8f` (559
bytes) on all legs. Candidate tarballs are gitignored and not
committed; their identity is preserved by the tracked manifests and
reproducible via `make dist` on the matching runner/toolchain.

## Required gates joined per target

Each target's `*-evidence-aggregate.json` joins the verification
manifest and the three gate reports against the 62-case required
inventory (`evidence-inventory.json`) — no cross-candidate, missing,
unexpected or non-PASS case is accepted. Each native report is bound to
the same source tree SHA256, source commit, pins and platform.

| Required evidence | macOS 15 arm64 (CI) | Linux x86-64 (CI) | Evidence |
| --- | --- | --- | --- |
| Candidate build + manifest binding | PASS | PASS | [macos15-verification-manifest.json](2026-12-23-m3-readiness/macos15-verification-manifest.json), [linux-verification-manifest.json](2026-12-23-m3-readiness/linux-verification-manifest.json) |
| Package inspect + clean-smoke + cruby-source | PASS | PASS | same manifests + [macos15-inspect.log](2026-12-23-m3-readiness/macos15-inspect.log), [linux-inspect.log](2026-12-23-m3-readiness/linux-inspect.log) |
| Clean-runtime gate (5 checks: isolated env/real client/ABI/inventory/negative controls) | PASS | PASS | [macos15-gate-clean-runtime.json](2026-12-23-m3-readiness/macos15-gate-clean-runtime.json), [linux-gate-clean-runtime.json](2026-12-23-m3-readiness/linux-gate-clean-runtime.json) |
| Wire parity + both pinned clients (10 cases × 3 legs, 10 parity, 6 client legs, negative controls 42+25) | PASS | PASS | [macos15-gate-wire-parity.json](2026-12-23-m3-readiness/macos15-gate-wire-parity.json), [linux-gate-wire-parity.json](2026-12-23-m3-readiness/linux-gate-wire-parity.json) |
| Product measurements (7 workloads, n=30 + warmup, semantic validation, sizes, RSS bytes/KiB) | PASS | PASS | [macos15-gate-measurement.json](2026-12-23-m3-readiness/macos15-gate-measurement.json), [linux-gate-measurement.json](2026-12-23-m3-readiness/linux-gate-measurement.json) |
| Native product tests under pinned Spinel (19/19 entries) | PASS | PASS | [macos15-native-test-report.json](2026-12-23-m3-readiness/macos15-native-test-report.json), [linux-native-test-report.json](2026-12-23-m3-readiness/linux-native-test-report.json) |
| 62-case evidence join (distribution gates) | PASS 62/62 | PASS 62/62 | [macos15-evidence-aggregate.json](2026-12-23-m3-readiness/macos15-evidence-aggregate.json), [linux-evidence-aggregate.json](2026-12-23-m3-readiness/linux-evidence-aggregate.json) |
| M3-G readiness gate (both required targets, same source/pins/commit) | PASS | PASS | [m3-readiness-report.json](2026-12-23-m3-readiness/m3-readiness-report.json), [m3-readiness-run.log](2026-12-23-m3-readiness/m3-readiness-run.log); CI job report [ci-m3-readiness-report.json](2026-12-23-m3-readiness/ci-m3-readiness-report.json) |
| CI native workflow auxiliary checks | PASS | PASS | `wire-test` 13/13 native + 13/13 CRuby, `sdk-smoke` PASS (both runtimes), toolchain repros 0 unexpected, `--report` native 19/19: [macos15-wire-test.log](2026-12-23-m3-readiness/macos15-wire-test.log), [macos15-sdk-smoke.log](2026-12-23-m3-readiness/macos15-sdk-smoke.log), [linux-wire-test.log](2026-12-23-m3-readiness/linux-wire-test.log), [linux-sdk-smoke.log](2026-12-23-m3-readiness/linux-sdk-smoke.log) |

The readiness gate validates both target labels exactly once, platform
matches the label, candidate version/pins/source tree match the
checkout and `docs/pins/toolchain.json`, every required inventory case
is PASS and bound to the target tarball/binary/source/commit, and the
native report matches the candidate source tree/commit/pins/compiler.
`--require` makes missing evidence FAIL (optional mode is NOT RUN, exit
125); stale reports are removed before validation and output is written
atomically only on success.

Local additional validation (source `849e2fb`, same source tree):
`local-evidence-aggregate.json` joins 62/62 cases to tarball
`41ef2e3b…` / binary `19a9fe5f…`; `local-native-test-report.json`
records 19/19 native entries; `make check` on CRuby 4.0.10 and 3.4.13
all green; frozen-string-literal oracle 19/19; local native smoke PASS.
See [local-verification-manifest.json](2026-12-23-m3-readiness/local-verification-manifest.json),
[local-evidence-aggregate.json](2026-12-23-m3-readiness/local-evidence-aggregate.json),
[local-native-test-report.json](2026-12-23-m3-readiness/local-native-test-report.json),
[check-cruby-4.0.10.txt](2026-12-23-m3-readiness/check-cruby-4.0.10.txt),
[check-cruby-3.4.13.txt](2026-12-23-m3-readiness/check-cruby-3.4.13.txt),
[check-cruby-4.0.10-frozen-string-literal.txt](2026-12-23-m3-readiness/check-cruby-4.0.10-frozen-string-literal.txt).

## Measurement observations (candidate artifacts, observations only)

From the joined measurement gate reports (`n=30` measured samples + 1
recorded warmup per workload, milliseconds, peak RSS KiB; raw samples in
[macos15-measurement-details.json](2026-12-23-m3-readiness/macos15-measurement-details.json),
[linux-measurement-details.json](2026-12-23-m3-readiness/linux-measurement-details.json),
[local-measurement-details.json](2026-12-23-m3-readiness/local-measurement-details.json)):

| Workload (median ms / p95 ms) | macOS 15 arm64 CI | Linux x86-64 CI | Local macOS 26 arm64 |
| --- | --- | --- | --- |
| `cold-start-eof` | 1.742 / 1.941 | 0.876 / 1.014 | 8.960 / 13.077 |
| `cold-start-initialize` | 1.673 / 1.767 | 0.841 / 1.111 | 7.405 / 10.696 |
| `idle-ping` | 0.055 / 0.067 | 0.017 / 0.022 | 0.153 / 0.785 |
| `reference-call-echo` | 0.104 / 0.111 | 0.070 / 0.085 | 0.292 / 0.880 |
| `representative-session` | 1.960 / 2.057 | 1.196 / 1.345 | 9.968 / 19.170 |
| `initialize-list-one-call` (workload 3) | 1.974 / 2.935 | 1.137 / 1.314 | 9.110 / 17.607 |
| `repeated-calls` (200 calls) | 6.495 / 6.767 | 6.977 / 7.194 | 27.109 / 47.083 |

Peak RSS (median KiB): macOS 15 4,160–4,576 KiB across workloads;
Linux 24,604 KiB; local macOS 4,176–4,720 KiB. Sizes/exits: all
samples exit 0 with empty stderr and semantic validation PASS;
7 workloads per platform; artifact sizes are in the table above.
These remain observations, not performance guarantees or budgets; no
runtime-overhead or CRuby-consumer comparison is inferred.

## Support matrix

| Area | Supported / observed in M3 candidates | Explicit limits / not claimed |
| --- | --- | --- |
| Protocol | MCP `2025-11-25`, JSON-RPC 2.0 over stdio, server surface; initialize/initialized, ping, tools/list, tools/call, error channels, notifications | No HTTP/SSE, OAuth, client features, Resources/Prompts/sampling/tasks, modern 2026-07-28 discovery generation; single page list, text content, 3 fixed reference tools (`echo`, `status`, `word_count`) |
| Runtimes | CRuby 3.4.13 and 4.0.10 source (19/19 product tests, `make check` green); CRuby 4.0.10 `--enable-frozen-string-literal` oracle separate status; pinned Spinel `22e95820` native binaries | No blanket support for other Ruby/Spinel versions; Spinel results never imply CRuby support and vice versa |
| Native targets | macOS 15 arm64 (CI, minos 15.0 sdk 15.5) and Linux x86-64 (Ubuntu 24.04.4, glibc 2.38, stripped); macOS 26 arm64 local observation (minos 26.0 sdk 26.5) | No macOS 14 or earlier claim; no glibc <2.38, musl, other architectures/OS; native compilation is not static linking |
| Dependencies | Zero runtime gem dependencies; extracted binary runs from isolated directory under exact `HOME`/`PATH`/`TMPDIR` clean env outside checkout; macOS links only `/usr/lib/libSystem.B.dylib`; Linux allowlist `linux-vdso.so.1`, `libm.so.6`, `libc.so.6`, `ld-linux-x86-64.so.2`; embedded inventory recorded | Harness-only Node/npm/Inspector, ruby-sdk, json_schemer, CPython and Spinel/CRuby build tools are not product dependencies; build-host path metadata remains a hygiene release blocker |
| Real clients | Pinned ruby-sdk `87cb94cc` v1.13.1 legacy stdio mode (CRuby 3.4.13/4.0.10 + native) and MCP Inspector 2.13.0 CLI legacy stdio mode (same three legs) both negotiate `2025-11-25` and complete list/calls/errors; clean-runtime real client also PASS | Only these two clients/modes exercised; modern client modes, HTTP/SSE/OAuth and broad ecosystem compatibility are not claimed; SDK success is interoperability evidence, not conformance |
| Execution model | Synchronous single-reader/single-writer stdio server; authored wire matrix 10 cases × 3 legs parity PASS, clean error recovery, silence/frame limits | **Maintainer-accepted limitation (2026-12-23)**: delayed ping during handler work, no concurrent cancellation/EOF processing during handler execution, no library-enforced handler deadline; documented as v0.1.0 support limitation, not full ping/cancellation conformance |
| Request IDs | Bounded outstanding-request accounting only (#79); duplicate pending/active IDs `-32600`; completed-ID reuse accepted as fresh request in matrix | **Sender obligation, not compliance/idempotence**: client MUST NOT reuse an ID in a session; server promises no lifetime duplicate detection, replay protection, history cap or completed-ID rejection; reuse is a sender violation, not a server guarantee |
| Security | Wire outcomes sanitized; consumer access control, rate limits and result sizing are consumer responsibilities; no network/credentials/files written by reference binary | Packaged server is a fixed-tool reference consumer, not a generic tool discovery runtime; no claim of authentication/authorization enforcement |
| Licensing/redistribution | Embedded component inventory recorded for product, Spinel MIT runtime, mruby-derived files and bundled `json` package; M4 #69 owns license adoption and notices | Project license **UNDECIDED — ALL RIGHTS RESERVED**; redistribution not authorized until M4 #69; unresolved mruby notice, bundled `json` provenance and build-path metadata blockers below |

## Package contract and reproducible use

- **Candidate artifact**: `build/dist/mcp-example-server-<RubyMCP::VERSION>-<os>-<arch>.tar.gz`
  (version single-sourced from `lib/ruby_mcp/version.rb`,
  `RubyMCP::VERSION = "0.0.0"`). Contains native binary
  `bin/mcp-example-server`, packaged source `lib/ruby_mcp/**`,
  `examples/stdio_server.rb`, `examples/stdio_server/tools/*.rb`,
  `examples/session.jsonl`, `README.txt`, `NOTICE.txt`, and
  `manifest.json` (commit/toolchain/binary/source-tree identity). It is
  a fixed three-tool reference server, not a generic runtime tool
  discovery server.
- **Build**: clean checkout at the recorded source commit + pinned
  Spinel build/install (`docs/pins/toolchain.json`, CRuby 4.0.10 build
  host) then `make dist` (reproducible recipe in `tools/package.sh`;
  stale artifacts removed first; dirty tree, wrong compiler, missing
  output, wrong ABI/symlink/traversal member all fail closed).
- **Consume native**: `./bin/mcp-example-server < examples/session.jsonl`
  (MCP stdio only; no Ruby required). **From packaged source under
  CRuby**: `ruby examples/stdio_server.rb < examples/session.jsonl`.
  **Verify**: `make check`, `make dist-verify REQUIRE=1` plus composable
  `--check` gates shown above, `make dist-clean-runtime`,
  `make dist-wire-parity`, `make dist-measure`, `make m3-readiness`,
  and CI `workflow_dispatch` on `native.yml` per #21 spend policy.
- **Identity/verification**: every gate joins to one SHA256-bound
  candidate tarball/binary/source tree/commit and pins; changing any
  product input invalidates stale verification and requires rebuild +
  fresh evidence. Candidate manifests are preserved for later
  release-candidate revalidation but certify only this exact source
  commit/artifacts, not a future changed source or tag.

## M2/M3 condition dispositions

| Condition / finding | Disposition |
| --- | --- |
| Synchronous ping/cancellation/EOF during handler work | **Maintainer-accepted support limitation** (issue #66 comment 2026-12-23); carried as named v0.1.0 limitation, not a full conformance claim. |
| Completed-ID rejection and 4,096-ID / 4 MiB lifetime history cap | **Not accepted; resolved by #79**: lifetime history removed, bounded outstanding accounting only; sender MUST NOT reuse IDs, no lifetime detection/replay protection; re-verified in post-#79 candidate evidence. |
| Consumer security responsibilities (access control, rate limits, result sizing) | **Carried forward as documented consumer responsibility**; reference server fixed three-tool scope; no security waiver. |
| Embedded license/notice and build-path metadata blockers | **Unresolved M4 release blockers** (see below); candidate-only, no license adoption or redistribution authorization. |

## Independent review and negative controls

- Verifier/harness negative controls exercised in this candidate run:
  `dist_evidence` 38+ self-tests, `dist_verify` 44 controls,
  `dist_wire_driver` 42 controls, M2-H wire 25 controls,
  clean-runtime 18 controls per target, measurement 19 controls per
  target, `measure.py --self-test` 49/49, `measure_gate.rb --self-test`
  21/21, `native_test.rb --self-test` 17/17 (including packaged source
  closure report mapping), `m3_readiness_gate.rb --self-test` 5/5 and
  `m3_readiness_test.rb` 29/29 CLI controls. Gate results are PASS on
  both required targets and local macOS.
- Independent review of verifier negative controls and candidate
  evidence: PR shadow review findings and dispositions are recorded
  below after review on the PR head; no finding is silently waived.
- Review findings/dispositions: **to be recorded after PR review**
  (this initial M3-G evidence commit; updated before merge with each
  finding's disposition).

## Known limitations and unresolved obligations

- Protocol/client surface limits as listed in the support matrix; no
  HTTP/OAuth/client/resources/prompts/sampling/tasks/modern discovery;
  only two pinned real clients in legacy stdio mode; synchronous model
  limitation accepted for v0.1.0; completed-ID reuse sender obligation.
- OS/ABI: macOS 15 arm64 minos 15.0 and Ubuntu 24.04 glibc 2.38 only;
  local macOS 26 candidate is separate and not a macOS 15 claim; no
  older macOS, older glibc, musl, other architectures/OS.
- Package/consumer security: fixed three-tool reference server; access
  control, rate limits, result sizing and tool discovery are not
  provided by the library/reference consumer.
- **Embedded license/redistribution blockers (M4 #69/#70/#73)**:
  project license undecided — ALL RIGHTS RESERVED; mruby-derived
  runtime files (`lib/regexp/**`, `lib/sp_bigint.*`, `lib/mruby_bigint.inc`,
  `lib/sp_dtoa.c`, `lib/mruby_dtoa.inc`) reference an absent mruby
  copyright/license notice; bundled `packages/json` has unresolved
  provenance/notice and references ruby/json; candidate binary embeds
  build-host absolute paths in method/backtrace metadata strings (not
  runtime file accesses, but normalize or explicitly accept). Full
  inventory: [embedded-component-inventory.md](../embedded-component-inventory.md)
  and target `*-embedded-inventory.json` artifacts.
- Candidate identity caveat: evidence binds exact source commit
  `849e2fb` and per-runner artifacts; future unchanged-source rebuild on
  a different OS/toolchain is a new candidate requiring fresh
  verification, and any changed product input invalidates all evidence.

## M4 hand-off

M4 owns **explicit** API freeze, license adoption and release mechanics;
this M3 gate grants none of them. Maintainer policy decisions already
recorded (v0.1.0, GitHub source + native example binaries, 0.x breaking
changes disclosed in release notes, MIT OR Apache-2.0 for original code)
are inputs to M4, not an M3 waiver or adoption here.

- **M4 scope / open issues**: #67 M4-A initial OSS release contract and
  approval gates; #68 M4-B freeze and verify v0.x public Ruby consumer
  API; #69 M4-C resolve project licensing/redistribution notices; #70
  M4-D audit repository history/artifacts for safe public visibility;
  #71 M4-E public documentation/examples/onboarding; #72 M4-F public
  GitHub Actions CI + artifact-bound release automation (including
  runner switch from Blacksmith to standard GitHub-hosted runners per
  CONTRIBUTING); #73 M4-G pre-release audit and first approved OSS
  release. No tag, release, gem publication or repository visibility
  change is authorized by this result.
- **Embedded-license inventory**: [docs/embedded-component-inventory.md](../embedded-component-inventory.md)
  with the blocker list above; resolve in #69 before redistribution,
  audit build-path metadata in #70/#73, and preserve attribution/NOTICE
  obligations (Spinel MIT) when license files are adopted.
- **Candidate verification commands for M4**: start from a clean tree at
  the recorded commit and run the commands in [Reproduction](#reproduction)
  (`make check` on CRuby 3.4.13/4.0.10 + frozen oracle; `make dist`;
  three-hook `dist_verify.sh --require`; `native_test.rb --require
  --report`; `dist_evidence.rb --require`; both target legs; then
  `m3_readiness_gate.rb --require` / `make m3-readiness`). Preserve the
  recorded candidate manifests (`*-verification-manifest.json`,
  `*-package-manifest.json` not committed but manifests in results and
  package tarball) and re-run this full evidence chain for any future
  source/tag; do not claim these hashes certify changed source.

## Bounded conclusion

M3-G is **PASS** for the two required candidate targets at one
post-#79 source revision `849e2fb`: macOS 15 arm64 and Linux x86-64
artifacts, each SHA256-bound to one tarball/binary/source-tree identity,
join 62 required gate cases and 19/19 native product tests to the same
candidate; M3-G readiness gate PASS on both targets in CI
(`51446106974`) and against tracked evidence; local macOS 26 arm64
validation is also PASS; CRuby 3.4.13/4.0.10 checks and separate
frozen-string-literal oracle PASS. Not proven or authorized: broader
protocol/client/OS/ABI surfaces, full synchronous ping/cancellation
conformance, lifetime completed-ID detection, or redistribution
licensing. M4 starts with the explicit API freeze, license/notice
resolution and release/visibility gates in #67–#73; repository remains
private and no release/license adoption occurs in M3.
