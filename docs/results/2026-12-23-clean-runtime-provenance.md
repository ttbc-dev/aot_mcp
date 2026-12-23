# Experiment result: M3-E clean-runtime execution and native dependency provenance

Status: PASS (macOS arm64 local, macOS 15 arm64 CI, Linux x86-64 CI) —
per-platform details and artifact digests in the observation tables
below; CI run
[51260094302](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51260094302)
(`workflow_dispatch` on `issue-64-agent` at source `ad4c10d`).

Issue: #64 — Prove clean-runtime execution and audit native dependency
provenance (frozen contract
[docs/m3-distribution-contract.md](../m3-distribution-contract.md);
candidate artifacts only — no tag, release, license adoption or API
freeze).

## Reproduction

- Date: 2026-12-23
- Hosts: local macOS arm64 (macOS 26.7.1, Darwin 25.6.0, arm64-darwin25);
  CI `blacksmith-6vcpu-macos-15` (macOS 15 arm64) and
  `blacksmith-2vcpu-ubuntu-2404` (Ubuntu 24.04 x86-64), CI run
  [51260094302](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51260094302)
- Source revision: `ad4c10d22049d9625de2b244c3a539629012b698` (clean
  tree at candidate build; `package.sh` refuses a dirty tree). All
  three legs below (local macOS, CI macOS 15, CI Linux) are bound to
  this revision.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  Spinel `master-22e95820` (commit
  `22e9582018369e9156ac36a2ccf599dede7916c3`, resolved compiler binary
  SHA256 `0be86c3a…3c9490fa`), CRuby 4.0.10 / 3.4.13, pinned ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1), protocol
  `2025-11-25`.
- Commands (local macOS arm64):

  ```sh
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make dist
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" REQUIRE=1 make dist-clean-runtime
  # standalone gate re-verification bound to the recorded candidate manifest
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" bash tools/clean_runtime_gate.sh \
    "$(./tools/dist_name.sh)" \
    --manifest docs/results/2026-12-23-clean-runtime-provenance/verification-manifest.json \
    --out .tmp/clean-runtime-recorded --require
  ruby tools/dist_evidence.rb \
    --manifest docs/results/2026-12-23-clean-runtime-provenance/verification-manifest.json \
    --inventory docs/results/2026-12-23-clean-runtime-provenance/evidence-inventory.json \
    --report docs/results/2026-12-23-clean-runtime-provenance/verification-manifest.json \
    --report docs/results/2026-12-23-clean-runtime-provenance/gate-clean-runtime.json \
    --out docs/results/2026-12-23-clean-runtime-provenance/evidence-aggregate.json \
    --require
  mise exec ruby@4.0.10 -- ruby tools/check.rb
  mise exec ruby@3.4.13 -- ruby tools/check.rb
  RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.0.10 -- ruby tools/product_test.rb
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" mise exec ruby@4.0.10 -- make native-test REQUIRE=1
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" mise exec ruby@4.0.10 -- make native-smoke
  ```

- Candidate artifact (macOS arm64):
  `build/dist/mcp-example-server-0.0.0-darwin-arm64.tar.gz`, tarball
  sha256 `8f63991d2d308ca22e9c038fb1d9ac5b413ab4c0fdb950dea2ddb6229a233098`
  (1,146,971 bytes); extracted binary sha256
  `8195456cf819ca66526690f9afe7a99053c7f02d183321735e8ddb234614954e`
  (2,741,184 bytes); packaged source tree sha256
  `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`.
  Candidate tarball is not committed (`build/` is gitignored); identity is
  recorded by the tracked manifests and reproducible via `make dist` from
  the same clean commit.
- New harness provenance (all original plain Ruby/shell; no third-party
  code copied): `tools/clean_runtime_lib.rb`,
  `tools/clean_runtime_relay.rb`, `tools/clean_runtime_client.rb`,
  `tools/clean_runtime_gate.rb`, `tools/clean_runtime_gate.sh`,
  `tools/embedded_inventory.rb`, `test/cruby_only/clean_runtime_test.rb`;
  `tools/inspect_package.sh` extended with Darwin deployment load-command
  and Linux loader/RPATH/GLIBC-version gates. Embedded inventory and
  release blockers: [docs/embedded-component-inventory.md](../embedded-component-inventory.md).

## Observations (macOS arm64, local, source `ad4c10d`)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product artifact build | clean-tree build, deterministic name, package manifest | `mcp-example-server-0.0.0-darwin-arm64.tar.gz` built at `ad4c10d`; package manifest committed | PASS | [dist-build.log](2026-12-23-clean-runtime-provenance/dist-build.log), [package-manifest.json](2026-12-23-clean-runtime-provenance/package-manifest.json) |
| `clean-runtime-env` (isolated binary-only session) | ONLY extracted binary copied alone (no lib/examples/sibling files), exact env PATH=<empty>/HOME/TMPDIR=<throwaway>, cwd outside checkout, deadline-bound authored recovery session: pure stdout, error recovery after -32602/-32700/-32601, clean exit 0, empty stderr | env keys `HOME,PATH,TMPDIR` only; 7 stdout frames all MCP JSON; recovery PASS; exit 0; stderr 0 bytes | PASS | [clean-runtime-details.json](2026-12-23-clean-runtime-provenance/clean-runtime-details.json) (`clean-runtime-env`) |
| `clean-runtime-real-client` (pinned ruby-sdk `87cb94cc` v1.13.1) | SDK client (observer tooling) drives the isolated binary through the relay; handshake/list/3 calls, unknown-tool -32602 then valid call, bad-args isError then valid call, pure raw stdout, empty stderr, target exit 0 | SDK pin verified; 9 raw stdout frames all MCP JSON; all 21 checks true; target exitstatus 0; stderr 0 bytes | PASS | [clean-runtime-client.json](2026-12-23-clean-runtime-provenance/clean-runtime-client.json), [clean-runtime-details.json](2026-12-23-clean-runtime-provenance/clean-runtime-details.json) |
| `native-dependency-abi` (inspect package) | whitelist, host ABI, architecture/loader/deployment facts, shared-library allowlist | Mach-O 64-bit executable arm64; `/usr/lib/libSystem.B.dylib` only; `deployment: platform=macOS minos=26.0 sdk=26.5`; dependency gate PASS | PASS | [clean-runtime-inspect.log](2026-12-23-clean-runtime-provenance/clean-runtime-inspect.log), [inspect.log](2026-12-23-clean-runtime-provenance/inspect.log) |
| `embedded-component-inventory` | exact Spinel pin verified, build/link ingredients, runtime archive members, generated-C source list, embedded vs build-only split, license/notice status, unresolved obligations explicit | 42 runtime archive members (41 objects + SYMDEF); 24 generated-C sources (repo lib/examples + `spinel:builtins/enumerable.rb` + `spinel:packages/json/json.rb`); only `packages/json/sp_json.o` linked; build-only symbols absent; 5 component-level release blockers recorded (path-metadata blocker recorded separately) | PASS (blockers recorded) | [embedded-inventory.json](2026-12-23-clean-runtime-provenance/embedded-inventory.json), [clean-runtime-details.json](2026-12-23-clean-runtime-provenance/clean-runtime-details.json) |
| `clean-runtime-negative-controls` | fabricated controls: unexpected runtime dependency, wrong target, missing executable, invalid package (symlink), developer-path/source-tree reliance, clean env isolation, stdout contamination, missing/wrong error recovery, hanging subprocess with no orphan, inventory source-root binding, resolved linked-object digest, license-boolean consistency, symbol-inspection fail-closed, stale output cleanup, docs/JSON consistency | 18/18 controls behave as contracted | PASS | [clean-runtime-negative-controls.log](2026-12-23-clean-runtime-provenance/clean-runtime-negative-controls.log) |
| Candidate-bound verification (`dist-verify --require` + gate hook) | build-manifest → inspect → clean-smoke → cruby-source → clean-runtime all PASS bound to one tarball/binary/source tree; before/after hashes unchanged | all checks PASS, bound to tarball `8f63991d…`, binary `8195456c…`, source tree `021212ef…`, artifact commit `ad4c10d…` | PASS | [dist-clean-runtime.log](2026-12-23-clean-runtime-provenance/dist-clean-runtime.log), [verification-manifest.json](2026-12-23-clean-runtime-provenance/verification-manifest.json), [gate-clean-runtime.json](2026-12-23-clean-runtime-provenance/gate-clean-runtime.json) |
| Standalone gate re-verification against recorded manifest | candidate manifest binding (pre+package) then all 5 #64 checks PASS | `dist-candidate-check` pre/package PASS, `dist-manifest-check` PASS, all 5 gate checks PASS | PASS | [clean-runtime-recorded.log](2026-12-23-clean-runtime-provenance/clean-runtime-recorded.log), [gate-clean-runtime-recorded.json](2026-12-23-clean-runtime-provenance/gate-clean-runtime-recorded.json) |
| Evidence join (#62) | all expected #64 + verification cases joined to one candidate identity | 10/10 cases joined to tarball `8f63991d…`, binary `8195456c…`, source `ad4c10d…` | PASS | [dist-evidence.log](2026-12-23-clean-runtime-provenance/dist-evidence.log), [evidence-aggregate.json](2026-12-23-clean-runtime-provenance/evidence-aggregate.json), [evidence-inventory.json](2026-12-23-clean-runtime-provenance/evidence-inventory.json) |
| `make check` @ CRuby 4.0.10 | all green incl. new clean-runtime negative controls | all green | PASS | [check-cruby-4.0.10.txt](2026-12-23-clean-runtime-provenance/check-cruby-4.0.10.txt) |
| `make check` @ CRuby 3.4.13 | all green | all green | PASS | [check-cruby-3.4.13.txt](2026-12-23-clean-runtime-provenance/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 19/19 product entries PASS (separate language oracle) | 19/19 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-23-clean-runtime-provenance/check-cruby-4.0.10-frozen-string-literal.txt) |
| Pinned Spinel native product tests | 19/19 PASS | 19/19 PASS | PASS | [native-test.log](2026-12-23-clean-runtime-provenance/native-test.log) |
| Pinned Spinel native smoke | `smoke: PASS` | PASS | PASS | [native-smoke.log](2026-12-23-clean-runtime-provenance/native-smoke.log) |

## OS/ABI and deployment limits (actual, not assumed)

- **macOS arm64 (local candidate)**: `LC_BUILD_VERSION` reports
  `platform=macOS minos=26.0 sdk=26.5`. The binary is tested on macOS
  26.7.1 / Darwin 25.6.0 arm64. It is **not** verified on macOS 15
  (Darwin 24): a minos 26.0 binary cannot be claimed to run there.
- **macOS 15 arm64 (CI candidate)**: the CI-built candidate (macOS 15
  runner, `sdk 15.5`) reports `LC_BUILD_VERSION platform=macOS
  minos=15.0 sdk=15.5` and ran on that macOS 15 arm64 runner. The
  deployment floor is per-artifact: the local macOS 26 candidate is
  minos 26.0, the CI macOS 15 candidate is minos 15.0. No claim is made
  for macOS 14 or earlier, or for the local minos-26 artifact on macOS 15.
- **Linux x86-64 (CI candidate)**: ELF 64-bit LSB PIE executable,
  x86-64, little-endian, dynamically linked, interpreter
  `/lib64/ld-linux-x86-64.so.2`, `NEEDED` within the allowlist
  (`linux-vdso.so.1`, `libm.so.6`, `libc.so.6`, `ld-linux-x86-64.so.2`),
  maximum symbol version requirement `GLIBC_2.38`. The binary is
  **stripped** by the pinned toolchain (`nm` static symbols unavailable;
  dynamic symbols still confirm build-only dependencies absent). No
  claim is made for musl, older glibc (< 2.38), other architectures, or
  other OS versions.
- **Linked dependencies**: macOS arm64 links only
  `/usr/lib/libSystem.B.dylib` (no Homebrew/opt/local framework
  dependency); Linux x86-64 allowlist gate is the frozen contract's
  `{linux-vdso.so.1, libm.so.6, libc.so.6, ld-linux-x86-64.so.2}`.
  Native compilation is not equated with static linking; the loader
  evidence plus allowlist verdict is the claim.
- **Clean runtime**: the candidate binary ran from an isolated copy
  with no lib/examples/sibling files, `env -i`-equivalent exact env
  (`PATH` empty dir, throwaway `HOME`/`TMPDIR`), cwd outside the
  checkout, and no Ruby/Spinel/build tool on target `PATH`. Observer
  tooling (harness CRuby, pinned ruby-sdk, relay) is separate from the
  target process environment.

## Negative controls (artifact-bound run)

`clean-runtime-negative-controls` runs in the same gate report bound to
the candidate identity and covers: unexpected runtime dependency (real
linked non-system library rejected by inspect), wrong target format,
missing executable, invalid package (symlink archive member),
developer-path/source-tree reliance (relative source read fails in
isolated cwd; relay target env contains only `HOME,PATH,TMPDIR` and no
`RUBYLIB`/`RUBYOPT`/developer vars), stdout contamination, missing
post-error recovery reply, wrong error code, hanging subprocess
(deadline kill + no orphan), inventory source-root binding, resolved
linked-object digest, license/notice boolean consistency, symbol
inspection fail-closed behavior, stale gate output cleanup across
rejected runs, and recorded results-doc/JSON consistency. The frozen
contract's other negative
controls (altered digest, swapped binary, stale/missing artifact,
fake PASS/zero-exit) remain covered by the #62 verification suite run in
the same `make check` / `dist-verify` invocation.

## Embedded provenance findings and release blockers

Full inventory: [docs/embedded-component-inventory.md](../embedded-component-inventory.md)
and [embedded-inventory.json](2026-12-23-clean-runtime-provenance/embedded-inventory.json).
All three recorded inventory artifacts (local macOS, CI macOS 15 and CI
Linux) are from the `ad4c10d` candidates and record each linked package
object's `linked_package_objects[].resolved_path` and SHA256 measured
from that resolved `--print-build` path; generated-C sources are
compiled from the verified extracted candidate source root.

- Embedded: product `lib/**` + example consumer; Spinel runtime core
  (MIT, Spinel LICENSE); `builtins/enumerable.rb`; mruby-regexp,
  mruby-bigint and mruby `fp_uscale`-derived dtoa; bundled `json` package
  (`json.rb` + `sp_json.o`).
- Build-only/harness (not embedded/distributed): Spinel compiler,
  libprism, RBS, CRuby build host, OpenSSL/libffi probes, pinned
  ruby-sdk + `json_schemer`, build/verification tools.
- **Explicit M4 release blockers (not cleared here)** — the machine
  inventory records five component-level `release_blockers` entries
  (product, mruby-regexp, mruby-bigint, mruby dtoa, bundled json); they
  are grouped into blocker categories 1–3 below, and blocker 4 is
  recorded separately under `embedded_build_path_metadata`:
  1. project license undecided ("all rights reserved") — M4 #69;
  2. mruby copyright/license notice text absent from the pinned Spinel
     tree while mruby-derived files reference `See Copyright Notice in
     mruby.h`;
  3. bundled `packages/json` has no package-local license/notice and
     `DESIGN.md` references ruby/json 2.18.0 gem-derived parts;
  4. candidate artifact embeds absolute build-host source paths in
     method/backtrace metadata strings (not runtime file accesses; the
     isolated clean-runtime run proves no source-tree dependency, but
     normalize or explicitly accept before public release).

## Observations (Linux x86-64, CI run 51260094302, source `ad4c10d`)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product artifact build | clean-tree build, deterministic name, package manifest | `mcp-example-server-0.0.0-linux-x86_64.tar.gz` sha256 `cd787bc98eb23f063af8116c1365a53da62310d8548ff1872d12deca09996e36` (1,483,411 bytes); binary sha256 `c3d750b5ac2d1270a65678f20983e80444695308f4f4385f38c8767a7040ba5f` (3,729,320 bytes); source tree `021212ef…`; commit `ad4c10d` | PASS | [linux-verification-manifest.json](2026-12-23-clean-runtime-provenance/linux-verification-manifest.json), [linux-dist-verify.log](2026-12-23-clean-runtime-provenance/linux-dist-verify.log) |
| `clean-runtime-env` | isolated binary-only copy, exact env PATH/HOME/TMPDIR only, cwd outside checkout, pure stdout, error recovery, clean exit 0, empty stderr | env keys `HOME,PATH,TMPDIR` only; 7 stdout frames all MCP JSON; recovery PASS; exit 0; stderr 0 bytes | PASS | [linux-clean-runtime-details.json](2026-12-23-clean-runtime-provenance/linux-clean-runtime-details.json) |
| `clean-runtime-real-client` | pinned ruby-sdk `87cb94cc` v1.13.1 drives isolated binary via relay; recovery after -32602 and isError; pure raw stdout; clean exit | SDK pin verified; 9 raw stdout frames all MCP JSON; all 21 checks true; target exitstatus 0; stderr 0 bytes | PASS | [linux-clean-runtime-client.json](2026-12-23-clean-runtime-provenance/linux-clean-runtime-client.json), [linux-clean-runtime-details.json](2026-12-23-clean-runtime-provenance/linux-clean-runtime-details.json) |
| `native-dependency-abi` | whitelist, host ABI, ELF loader/deployment facts, dependency allowlist | ELF64 little-endian x86-64 PIE; interpreter `/lib64/ld-linux-x86-64.so.2`; `GLIBC_2.38` max; NEEDED allowlist PASS; ldd allowlist PASS | PASS | [linux-clean-runtime-inspect.log](2026-12-23-clean-runtime-provenance/linux-clean-runtime-inspect.log) |
| `embedded-component-inventory` | exact pin/build/link evidence, embedded vs build-only, license/notice status, explicit blockers | stripped binary: 41 runtime archive members (41 objects, no BSD SYMDEF on Linux), 24 generated-C sources, only `packages/json/sp_json.o` linked, string markers confirm runtime/JSON presence, dynamic symbols show build-only deps absent; 5 component-level release blockers recorded (path-metadata blocker recorded separately) | PASS (blockers recorded) | [linux-embedded-inventory.json](2026-12-23-clean-runtime-provenance/linux-embedded-inventory.json) |
| `clean-runtime-negative-controls` | same 18 fabricated controls | 18/18 behave as contracted | PASS | [linux-clean-runtime-negative-controls.log](2026-12-23-clean-runtime-provenance/linux-clean-runtime-negative-controls.log) |
| Candidate-bound verification + evidence join | build-manifest → inspect → clean-smoke → cruby-source → clean-runtime PASS bound to one candidate; 10-case join | all checks PASS; 10/10 cases joined to tarball `cd787bc9…`, binary `c3d750b5…`, source `ad4c10d…` | PASS | [linux-gate-clean-runtime.json](2026-12-23-clean-runtime-provenance/linux-gate-clean-runtime.json), [linux-dist-evidence.log](2026-12-23-clean-runtime-provenance/linux-dist-evidence.log), [linux-evidence-aggregate.json](2026-12-23-clean-runtime-provenance/linux-evidence-aggregate.json) |

## Observations (macOS 15 arm64, CI run 51260094302, source `ad4c10d`)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product artifact build | clean-tree build on macOS 15 runner | `mcp-example-server-0.0.0-darwin-arm64.tar.gz` sha256 `a095cbe84938a6719df4ad54ee3503ce01c57675f37e0d3f8f49f561aefb2c9c` (1,137,642 bytes); binary sha256 `a3f1ebee7b246dddc0160feb1058b0a11b47df9bf5d9992013fbf0c257a3475d` (2,707,824 bytes); source tree `021212ef…`; commit `ad4c10d` | PASS | [macos15-verification-manifest.json](2026-12-23-clean-runtime-provenance/macos15-verification-manifest.json), [macos15-dist-verify.log](2026-12-23-clean-runtime-provenance/macos15-dist-verify.log) |
| `clean-runtime-env` | isolated binary-only clean-env session, pure stdout, error recovery, clean exit | env keys `HOME,PATH,TMPDIR` only; 7 stdout frames all MCP JSON; recovery PASS; exit 0; stderr 0 bytes | PASS | [macos15-clean-runtime-details.json](2026-12-23-clean-runtime-provenance/macos15-clean-runtime-details.json) |
| `clean-runtime-real-client` | pinned ruby-sdk client session with error recovery and pure stdout | all 21 checks true; 9 raw stdout frames all MCP JSON; target exitstatus 0; stderr 0 bytes | PASS | [macos15-clean-runtime-client.json](2026-12-23-clean-runtime-provenance/macos15-clean-runtime-client.json) |
| `native-dependency-abi` | Mach-O architecture/loader/deployment facts + allowlist | Mach-O 64-bit executable arm64; `/usr/lib/libSystem.B.dylib` only; `deployment: platform=macOS minos=15.0 sdk=15.5` | PASS | [macos15-clean-runtime-inspect.log](2026-12-23-clean-runtime-provenance/macos15-clean-runtime-inspect.log) |
| `embedded-component-inventory` | exact pin/build/link evidence, embedded vs build-only, license/notice status, explicit blockers | unstripped binary: embedded symbols `sp_json_val`, `re_compile`, `sp_bigint_new_str` present; build-only symbols absent; 42 runtime members (41 objects + SYMDEF), 24 generated-C sources; 5 component-level release blockers recorded (path-metadata blocker recorded separately) | PASS (blockers recorded) | [macos15-embedded-inventory.json](2026-12-23-clean-runtime-provenance/macos15-embedded-inventory.json) |
| `clean-runtime-negative-controls` | same 18 fabricated controls | 18/18 behave as contracted | PASS | [macos15-clean-runtime-negative-controls.log](2026-12-23-clean-runtime-provenance/macos15-clean-runtime-negative-controls.log) |
| Candidate-bound verification + evidence join | all checks PASS bound to one candidate; 10-case join | all checks PASS; 10/10 cases joined to tarball `a095cbe8…`, binary `a3f1ebee…`, source `ad4c10d…` | PASS | [macos15-gate-clean-runtime.json](2026-12-23-clean-runtime-provenance/macos15-gate-clean-runtime.json), [macos15-dist-evidence.log](2026-12-23-clean-runtime-provenance/macos15-dist-evidence.log), [macos15-evidence-aggregate.json](2026-12-23-clean-runtime-provenance/macos15-evidence-aggregate.json) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No Linux
result is claimed from macOS execution; each platform leg is bound to
its own candidate artifact digest.

## Compatibility and maintenance cost

- New gate is composable through `dist_verify.sh --check` and writes a
  `ruby-mcp-gate-report/1` report joinable by `tools/dist_evidence.rb`;
  no rebuild is required for verification (`make dist-clean-runtime`).
- `tools/inspect_package.sh` now requires deployment/loader metadata
  (Darwin `LC_BUILD_VERSION`/`LC_VERSION_MIN_MACOSX`, Linux `readelf`
  interpreter/NEEDED/GLIBC symbol versions) and rejects `LC_RPATH`/
  `ELF RPATH/RUNPATH`; an uninspectable platform is a FAIL, not a silent
  skip.
- The clean-runtime gate requires the pinned ruby-sdk checkout for its
  real-client check and the pinned Spinel source/prefix for inventory;
  absent prerequisites are `NOT RUN` and fail required mode.
- Linux candidates are stripped by the pinned toolchain, so the
  inventory check records `stripped: true` and binds embedded content
  through build/link ingredients, runtime archive members, generated-C
  source list and runtime/JSON string markers instead of static `nm`
  symbols (macOS unstripped candidates still verify symbols directly).
  Symbol inspection now fails closed: nm/nm -D errors and partial symbol
  tables fail instead of being treated as stripped, a stripped
  classification requires an explicit stripped signal plus dynamic
  symbols for the build-only dependency absence check, and the gate
  details record the gate status separately from `inventory_status`.
- Packaging NOTICE.txt now records the audited components and the
  unresolved mruby/JSON notice blockers instead of the previous vague
  "Ruby standard library (JSON encoding)" claim.

## Bounded conclusion

Proven on macOS arm64 (local macOS 26 and CI macOS 15) and Linux x86-64
(CI Ubuntu 24.04): each digest-bound candidate runs from an isolated
extracted binary-only copy under an exact clean environment outside the
checkout, serving both an authored recovery session and a pinned real
MCP client session with pure stdout, error recovery and clean exit;
actual architecture/loader/deployment and dependency allowlist evidence
is recorded per artifact (macOS 26 local minos 26.0, macOS 15 CI minos
15.0, Linux GLIBC_2.38 floor); embedded components, build-only
dependencies and unresolved license/notice obligations are inventoried
with explicit release blockers; 10-case evidence joins pass for local
macOS, CI macOS 15 and CI Linux candidates. Not proven: other OS/ABI
versions (macOS 14-, glibc < 2.38, musl, other architectures) and
cleared redistribution licensing — those remain explicit limits/blockers.
