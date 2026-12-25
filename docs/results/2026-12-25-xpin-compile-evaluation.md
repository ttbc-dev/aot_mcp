# Experiment result: Fluxpinel `xpin compile` as a ruby-mcp distribution build path

Status: **PASS** on macOS arm64 for the evaluated `xpin compile` build path
(compile, binary identity, clean-runtime session), with one bounded
packaging gap **FAIL** (no manifest or compile log emitted); Linux
x86-64 `xpin compile` **NOT RUN** (direct Spinel build and clean run
PASS); proper Fluxpinel installation and Fluxpinel built with pinned
Spinel `22e95820` **NOT RUN**. Decision: keep pinned `spinel -o` as the
main distribution build path for now; `xpin compile` is a future
integration candidate.

Issue: #89 — Record the Fluxpinel `xpin compile` build-path evaluation
(2026-12-25). Evaluated ruby-mcp revision:
`9d29250a706a09df8a5686b443509f517af00504` (2026-12-23, merge of
PR #82). Evaluation only: no repository code, toolchain pin, packaging
or CI change is made by this result record, and no Fluxpinel upstream
issue was filed.

## Reproduction

- Date: 2026-12-25.
- Hosts:
  - local macOS arm64 — macOS 26.7.1, Darwin 25.6.0 (`arm64-darwin25`,
    Apple A18 Pro), host load average around 5.
  - Linux x86-64 — Ubuntu 24.04-class host (kernel 6.8,
    4 cores / 7 GB, load average around 10), reached over SSH as a
    throwaway evaluation host.
- Evaluated revision: ruby-mcp `9d29250a706a09df8a5686b443509f517af00504`
  (tracked `lib/` and `examples/` exported with `git archive HEAD lib
  examples`; working tree otherwise unchanged except existing untracked
  `.devflow/`).
- Toolchain identities (recorded by invocation, not committed as new
  pins; [docs/pins/toolchain.json](../pins/toolchain.json) is unchanged):
  - Fluxpinel: `fluxpinel 1` (`VERSION=1`, no semver), checkout build
    `/tmp/fp-invest/fluxpinel/build/xpin` built 2026-12-25 11:09 from a
    copy of the `fluxpinel/` subtree of Spinel worktree commit
    `bfdaf3511fd4af68be24f3a923932a76c002feee` (2026-12-25 07:41 +0900,
    `fluxpinel/VERSION` = `1`); `xpin -v` reports `fluxpinel 1 (spinel
    bfdaf3511, ruby 4.0.10) [aarch64-darwin]`. No standalone Fluxpinel
    release archive or archive SHA256 was produced or recorded for this
    ephemeral checkout build, so the Fluxpinel side is **not** a pinned
    release identity (see Unverified or not measured).
  - Spinel bundled in the evaluated Fluxpinel: the same worktree
    checkout at `bfdaf3511fd4af68be24f3a923932a76c002feee`
    (`spinel 2026.12.22+2685 (bfdaf3511f) [apple clang 21.0.0 (cc)]`).
    This is not ruby-mcp's pinned Spinel and not Spinel `origin/master`.
  - ruby-mcp pinned Spinel: `22e9582018369e9156ac36a2ccf599dede7916c3`
    (`master-22e95820`, `spinel unreleased (22e95820)`, resolved
    compiler SHA256
    `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`).
  - Linux evaluation Spinel: master
    `4db4faafefec885632b0f9ba07cc04e442a59772`
    (`spinel unreleased (4db4faaf) [gcc 13.3.0 (cc)]`, built
    2026-12-25 06:18). Fluxpinel was not built on Linux.
  - CRuby development/check pins: 4.0.10 and 3.4.13.
- Evaluatee program: the fixed three-tool reference server
  [examples/stdio_server.rb](../../examples/stdio_server.rb) with its
  `lib/` and `examples/stdio_server/tools/`; session fixture
  [examples/stdio_server/session.jsonl](../../examples/stdio_server/session.jsonl).
  All observations below use original ruby-mcp files and an ephemeral
  copy of the evaluated revision; no third-party code or fixtures were
  copied.
- Environment caveat: the Fluxpinel build under evaluation was a
  checkout build made before `make libs`, so `build/gem_dirs.h` was
  empty and the prism gem directory was not in the load path.
  `xpin compile` still unconditionally runs `require "prism"` via
  `lib/fluxpinel/xpin/gems.rb`, so the evaluated commands set
  `RUBYLIB=/tmp/fp-invest/fluxpinel/deps/libs/prism/lib`. This is an artifact of
  the ephemeral checkout build and is listed under Unverified items for
  a proper install.
- Evaluation environments were ephemeral and are not committed; raw
  transcripts were not preserved as tracked evidence files. The
  observations below are recorded in this document (itself tracked);
  the evidence paths cite the tracked repository inputs and comparison
  artifacts referenced by each check. Exact commands as executed in the
  ephemeral environments (paths are the recorded throwaway locations; no
  placeholders stand in for output paths):

  ```sh
  # source copy used for the evaluation (revision 9d29250)
  mkdir -p /tmp/xpin-eval/rmcp
  git archive 9d29250a706a09df8a5686b443509f517af00504 lib examples \
    | tar -x -C /tmp/xpin-eval/rmcp

  # xpin compile from the ephemeral Fluxpinel checkout build
  cd /tmp/xpin-eval/rmcp
  export RUBYLIB=/tmp/fp-invest/fluxpinel/deps/libs/prism/lib
  XPIN=/tmp/fp-invest/fluxpinel/build/xpin
  "$XPIN" compile --select --dry-run examples/stdio_server.rb
  "$XPIN" compile examples/stdio_server.rb -o /tmp/xpin-eval/rmcp_server_nosel
  "$XPIN" compile --select examples/stdio_server.rb -o /tmp/xpin-eval/rmcp_server_sel
  "$XPIN" compile examples/stdio_server.rb -o /tmp/xpin-eval/rmcp_same_bin
  "$XPIN" compile --select examples/stdio_server.rb -o /tmp/xpin-eval/rmcp_same_bin
  "$XPIN" compile examples/stdio_server.rb -o /tmp/xpin-eval/same_path_bin
  "$XPIN" compile examples/stdio_server.rb -o /tmp/xpin-eval/same_path_bin  # repeat

  # direct Spinel comparison (Fluxpinel worktree and ruby-mcp pin builds)
  WORKTREE_SPINEL="$HOME/.herdr/worktrees/spinel/fix-safe-nav-priority-nil/bin/spinel"
  PINNED_SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel"
  "$WORKTREE_SPINEL" examples/stdio_server.rb -I lib -o /tmp/xpin-eval/new_out
  "$WORKTREE_SPINEL" examples/stdio_server.rb -I lib -o /tmp/xpin-eval/same_path_bin
  "$PINNED_SPINEL" examples/stdio_server.rb -I lib -o /tmp/xpin-eval/pinned_out
  "$PINNED_SPINEL" examples/stdio_server.rb -o /tmp/xpin-eval/pinned_noI

  # output-path determinism probes
  "$XPIN" compile examples/stdio_server.rb -o /tmp/xpin-eval/pathA
  "$XPIN" compile examples/stdio_server.rb -o /tmp/xpin-eval/pathBB

  # clean-runtime session (binary copied to /tmp/xpin-eval/clean as mcp-example-server)
  env -i HOME=/tmp/xpin-eval/clean PATH=/usr/bin:/bin \
    /tmp/xpin-eval/clean/mcp-example-server \
    < /tmp/xpin-eval/rmcp/examples/stdio_server/session.jsonl

  # Linux x86-64 direct Spinel only (xpin compile NOT RUN)
  /home/spinel/spinel/bin/spinel examples/stdio_server.rb -I lib -o /tmp/rmcp-eval/server
  env -i HOME=/tmp/rmcp-eval PATH=/usr/bin:/bin /tmp/rmcp-eval/server \
    < /tmp/rmcp-eval/examples/stdio_server/session.jsonl
  ```

## Observations

### Build result and identity (macOS arm64, source `9d29250`, clean tree)

- `xpin compile --select --dry-run examples/stdio_server.rb` prints
  `xpin: spinel compiles examples/stdio_server.rb, and the binary has
  no interpreter` and exits 0. Spinel's load graph is 24 files / 51
  sites with no unresolved requires (`require "json"` resolves to
  Spinel's bundled `packages/json`).
- The reference server takes the pure-Spinel success path: the
  compiled binary contains no interpreter. `xpin compile` is a thin
  wrapper in this case. With the same source revision, absolute source
  path, Spinel build and output path, its output is **byte-identical**
  to direct `spinel examples/stdio_server.rb -I lib -o /tmp/xpin-eval/same_path_bin`;
  `--select` is a
  no-op for this program (same bytes and same stderr with and without
  it).

Each row below names the exact output path used for that run: hashes
from different output paths are not comparable (see Determinism).

| Check (run / output path) | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `xpin compile` no `--select` → `/tmp/xpin-eval/rmcp_server_nosel` | pure Spinel binary, no interpreter | 3,033,584 bytes, SHA256 `2ba94c2f…d1a9b`; stderr only `examples/stdio_server.rb -> /tmp/xpin-eval/rmcp_server_nosel` | PASS | recorded in this document; source [examples/stdio_server.rb](../../examples/stdio_server.rb) |
| `xpin compile --select` → `/tmp/xpin-eval/rmcp_server_sel` (different output path) | same size class; result independent of output path | 3,033,584 bytes, SHA256 `e9ca9022…6da3e`; stderr only the one-line status | PASS | recorded in this document |
| `xpin compile` with and without `--select`, same output path `/tmp/xpin-eval/rmcp_same_bin` | if `--select` changes anything, different bytes/time | 3,033,584 bytes; both runs SHA256 `2936c10b…870bf`; stderr identical — byte-identical, no extra Spinel run | PASS (no-op) | recorded in this document |
| `xpin compile` repeated, output `/tmp/xpin-eval/same_path_bin` | repeated run deterministic | 3,033,584 bytes; both runs SHA256 `71823e88…8a9` | PASS | recorded in this document |
| Direct Spinel `bfdaf3511f` `-I lib` → `/tmp/xpin-eval/new_out` (other output path) | size comparable to `xpin` | 3,033,576 bytes, SHA256 `dcefcd7e…c1cf` | PASS | recorded in this document |
| Direct Spinel `bfdaf3511f` `-I lib` → `/tmp/xpin-eval/same_path_bin` (same output path as `xpin`) | same bytes as `xpin compile` at this path | 3,033,584 bytes, SHA256 `71823e88…8a9` — matches the `xpin compile` run at `/tmp/xpin-eval/same_path_bin` exactly | PASS | recorded in this document |
| Direct Spinel pinned `22e95820` `-I lib` → `/tmp/xpin-eval/pinned_out` | pinned build size near existing artifact | 2,741,160 bytes, SHA256 `c824af5e…09cb` | PASS | [toolchain.json](../pins/toolchain.json), recorded in this document |
| Direct Spinel pinned `22e95820` without `-I` → `/tmp/xpin-eval/pinned_noI` | `-I` does not change the result | 2,741,160 bytes, SHA256 `e2adc55d…1b7f5` | PASS | [toolchain.json](../pins/toolchain.json), recorded in this document |
| Existing candidate distribution binary identity (M3-D, manifest source `20e410a`) | reference size | 2,741,200 bytes, SHA256 `bc49da1d…ec1dd` | reference | [2026-12-23 M3-D wire parity](2026-12-23-m3-d-wire-parity.md), [package manifest](2026-12-23-m3-d-wire-parity/package-manifest.json) |
| Size difference `xpin` vs pinned | attribute to xpin wrapper or Spinel version | 3,033,584 − 2,741,200 = +292,384 bytes (+10.7%); direct `bfdaf3511f` at `/tmp/xpin-eval/same_path_bin` is also 3,033,584, so difference is Spinel version, xpin adds 0 bytes | PASS | recorded in this document |
| `xpin compile --select --dry-run` | report pure-compilable without building | stdout `xpin: spinel compiles examples/stdio_server.rb, and the binary has no interpreter`, exit 0 | PASS | recorded in this document |
| `--select` implementation path | select-specific follow-up run | source and measurement agree: on compile success `xpin` returns before the select/interpreter path; `--select`/no-`--select` at the same output path are byte-identical with identical stderr | PASS (observed) | recorded in this document |

Timing values were single-shot on heavily loaded hosts (local load ~5,
Linux ~10) and varied widely (for example 6.7 s to 23.9 s for the same
class of build); they are **not** used to claim a build-time advantage.

### Spinel selection by `xpin compile`

- `xpin compile` uses the Spinel recorded in Fluxpinel's build-time
  `build/kit.conf` (`spinel=`, `stamp=1 bfdaf3511` for the evaluated
  Fluxpinel; loaded by `lib/fluxpinel/xpin/kit.rb`).
- Fluxpinel's `spin.toml` `[fluxpinel]` settings and environment
  variables cannot select or override the Spinel used by `xpin compile`;
  `xpin compile` does not read `spin.toml` at all.
- Checkout builds take the Spinel from the `SPINEL` Make variable at
  Fluxpinel build time; source-archive and rbenv installs pin the
  bundled Spinel. There is no per-invocation override.
- `GEM_HOME`/`GEM_PATH` only affect programs that require gems;
  ruby-mcp requires no gems. Linking in the interpreter path uses fixed
  `kit.conf` flags rather than ambient `CC`.

### Clean runtime, dependencies and schemas

`env -i HOME=/tmp/xpin-eval/clean PATH=/usr/bin:/bin` from an empty
directory outside the checkout with only the binary present:

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Session `initialize` → `tools/list` → 3× `tools/call` (echo, word_count, status) | valid MCP stdio responses, clean exit | 5 stdout frames, stderr 0 bytes, exit 0; stdout byte-identical to the pinned `22e95820` build | PASS | [session.jsonl](../../examples/stdio_server/session.jsonl), recorded in this document |
| Empty stdin | clean exit, no output | exit 0, stdout/stderr 0 bytes | PASS | recorded in this document |
| Invalid input | parse/tool errors without crashing | `not json` → `{"jsonrpc":"2.0","error":{"code":-32700,"message":"Parse error"}}`; unknown tool → `-32602 Invalid params`; exit 0 and session continues | PASS | recorded in this document |
| Sibling schema files | none required next to binary | no sibling files needed; schemas are Ruby source (`lib/ruby_mcp/schema/*.rb`, payload schemas) compiled into the binary; no runtime `File.read`/`Dir` in `lib/` | PASS | [examples/stdio_server.rb](../../examples/stdio_server.rb), recorded in this document |
| macOS shared libraries (`otool -L`) | libSystem allowlist only | xpin, pinned, existing distribution binary all Mach-O 64-bit arm64 with only `/usr/lib/libSystem.B.dylib`; all ad-hoc linker-signed (`flags=0x20002(adhoc,linker-signed)`, `Signature=adhoc`) | PASS | [m3-distribution-contract.md](../m3-distribution-contract.md) §Clean runtime, recorded in this document |
| `xpin compile` manifest/compile log | parity with existing package manifest needs | none emitted: no manifest, no compile log; success stderr is only Spinel's one-line input-to-output status; temp logs are deleted | FAIL (for drop-in packaging; bounded) | [tools/package.sh](../../tools/package.sh), recorded in this document |

### Determinism and reproducibility

- Same source absolute path `/tmp/xpin-eval/rmcp` and output path
  `/tmp/xpin-eval/same_path_bin`: repeated `xpin compile` runs produce
  the same SHA256 (`71823e88…8a9`, 3,033,584 bytes).
- Same source and same output path `/tmp/xpin-eval/same_path_bin`:
  direct Spinel `bfdaf3511f` and `xpin compile` agree
  (`71823e88…8a9`). `xpin` does not change bytes. The cross-hash values
  in the identity table (`2ba94c2f…`, `e9ca9022…`, `2936c10b…`) are
  runs with different output paths (`rmcp_server_nosel`,
  `rmcp_server_sel`, `rmcp_same_bin`) and are not expected to match
  each other; the two runs at the same path (`rmcp_same_bin`) agree
  (`2936c10b…`), as do the runs at `same_path_bin` (`71823e88…`).
- Changing only the output path changes `LC_UUID` (`/tmp/xpin-eval/pathA`
  vs `/tmp/xpin-eval/pathBB` gave `8B43D0CD-…` vs `B2EEE9D7-…` and
  different SHA256s; both 3,033,576 bytes) and can shift size by 8
  bytes for another output path (for example `/tmp/xpin-eval/rmcp_server_nosel`
  was 3,033,584 bytes), i.e. path-dependent metadata/layout.
- Changing the source tree copy path (`/tmp/xpin-eval/rmcp` vs
  `/tmp/xpin-eval/rmcp2`, same output path) changed the embedded
  absolute paths and the SHA256 (`7751b6d8…` vs `0ebae83a…`).
- Embedded absolute source paths and Spinel package paths are present
  in the binary (`strings`), the same general property as the pinned
  `22e95820` build. Spinel `bfdaf3511f` has `--file-prefix-map`, but
  `xpin compile` offers no way to pass Spinel flags and the pinned
  `22e95820` does not have that flag.
- Result: **deterministic under fixed absolute paths and output path**,
  not bit-identical across checkout locations or output names. The
  existing M3 contract does not claim cross-build bit-identical output
  either, but a distribution manifest's `binary_sha256` remains
  per-build.

### CLI error behavior (macOS arm64)

| Input | Exit code | Behavior |
| --- | --- | --- |
| Normal compile | 0 | binary written, Spinel's one-line status on stderr |
| `--select --dry-run` | 0 | one-line verdict on stdout |
| `--dry-run` without `--select` | 1 | stderr `xpin: --dry-run goes with --select (xpin compile [--select ...])` |
| No arguments | 1 | `xpin: compile takes one file (...)` |
| Missing file | 1 | `xpin: missing.rb is not a file` |
| Syntax error | 1 | Spinel syntax error plus `xpin: spinel failed on bad.rb`; no output file created |
| `-o` equals input Ruby file | 1 | `xpin: examples/stdio_server.rb is the Ruby file itself: give the binary another name with -o` |

### Linux x86-64

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Direct Spinel master `4db4faaf` compile (Linux host) | Linux ELF for reference server | ELF 64-bit LSB pie executable x86-64, `BuildID[sha1]=06e4b291…`, stripped, 4,424,184 bytes, SHA256 `1b8799d3…e45b6` | PASS | recorded in this document |
| ELF shared-library allowlist (`ldd`) | `{linux-vdso.so.1, libm.so.6, libc.so.6, ld-linux-x86-64.so.2}` only | exactly those four entries | PASS | [m3-distribution-contract.md](../m3-distribution-contract.md) §Clean runtime, recorded in this document |
| Clean-runtime session (`env -i`, binary only) | valid session, exit 0, stderr empty | exit 0, 5 stdout lines, stderr 0 bytes; empty stdin exit 0; first two lines matched macOS | PASS | [session.jsonl](../../examples/stdio_server/session.jsonl), recorded in this document |
| `xpin compile` on Linux x86-64 | measure the evaluated build path on the second release platform | not executed: the Linux host had Spinel source/binary only, no Fluxpinel build, and building Fluxpinel (libs + libprism + runtime) on a 4-core loaded host was avoided | NOT RUN | — |

Linux direct-Spinel size is not directly comparable to macOS because
Spinel revision, compiler and output path/OS differ. Fluxpinel's
upstream workflow runs interpreter and host-build checks on Ubuntu, but
`make test-xpin` / `test/xpin.rb` is not in that workflow, so no
upstream Linux `xpin compile` evidence covers this.

## Compatibility and maintenance cost

### Benefits if adopted

- One build command (`xpin compile FILE -o <binary>`) produces the same pure
  Spinel binary, no interpreter, no added runtime size or runtime
  dependencies, same clean-runtime behavior, schemas embedded, no
  sibling files.
- Future automatic fallback: if ruby-mcp later gains dynamic code
  (`load` at runtime, runtime `define_method`, etc.), `xpin compile`
  can fall back to an interpreter-containing binary or a `--select`
  hybrid, and aligns with the `xpin run`/`xpin build` development
  workflow.
- Toolchain bundling: a proper Fluxpinel install ships Spinel compiler,
  runtime, build kit and prism, so consumers do not install Spinel
  separately; rbenv pins a Fluxpinel version/archive.
- Follows Fluxpinel's intended single-binary Ruby distribution path.

### Costs and limitations observed

- **No added value for current ruby-mcp**: the product is pure-Spinel
  compilable today, so output is byte-identical to direct `spinel -o`
  and `--select` is a no-op. The only present value is build-command
  unification or future fallback.
- **Double pin management**: `xpin compile` uses Fluxpinel's build-time
  Spinel (`bfdaf3511f` here, a non-master worktree), not ruby-mcp's
  pinned `22e95820`. Adoption requires either bumping ruby-mcp's pin to
  Fluxpinel's bundled Spinel or rebuilding Fluxpinel with `SPINEL=`
  pointing at `22e95820` (compatibility unverified). No per-run override
  exists.
- **Heavy Fluxpinel dependency and install sensitivity**: installing
  Fluxpinel needs a C compiler, `make` and libffi; checkout builds need
  two stages / `make libs`. The evaluated pre-`make libs` build needed
  `RUBYLIB` for `require "prism"` even for pure compilation. A proper
  install is expected to fix this (`gem_dirs.h` populated), but that
  was not tested.
- **No Spinel flag passthrough**: flags such as `--file-prefix-map`,
  `--strict-require`, `-w` or `--int-overflow` cannot be passed through
  `xpin compile`.
- **No manifest or compile log**: the manifest fields and compiler
  identity gate in [tools/package.sh](../../tools/package.sh) cannot be
  used unchanged. Necessary extension points include Fluxpinel
  version, archive SHA256, Spinel commit, `kit.conf` stamp/hash,
  `compile_command`, and toolchain fields; compiler identity would
  verify Fluxpinel/kit identity instead of `spinel --version` containing
  `22e95820`. Source-tree SHA, dirty-tree refusal, distribution layout,
  clean-runtime, otool/ldd allowlist and embedded-component inventory
  gates can be reused (inventory/NOTICE re-audit needed for the new
  Spinel commit's embedded components such as `packages/json`).
- **Path-dependent binary**: source absolute path, Spinel package path
  and output path affect bytes; CI and local `binary_sha256` differ.
- **Upstream maturity**: Fluxpinel is `VERSION=1` with no semver; its
  workflow is not a required check; `make test-xpin` is absent from CI;
  observed gaps include `--select` not executing its select path on a
  pure-compilable program and the checkout-build prism load path.
- **Size increase from Spinel bump**: moving `22e95820` →
  `bfdaf3511f` adds +292 KB (+10.7%); that bump itself needs full M0/M3
  validation (product/native tests, clean runtime, wire parity).
- **Stripping is not performed** by either path; stripping experiments
  changed size and signing/symbol assumptions and would require
  redefining `binary_sha256` and codesign verification in packaging.

### Validations required before adoption

1. Pin a clean Fluxpinel release (source archive with `.fluxpinel-dist`
   Spinel commit, `rbenv install fluxpinel-1` or `make install`), and
   record Fluxpinel version, archive SHA256, Spinel commit and
   `kit.conf` content in [docs/pins/toolchain.json](../pins/toolchain.json)
   and the package manifest. Do not use the evaluated worktree build as
   a distribution basis.
2. Align Spinel pins: either raise ruby-mcp's pin to the Fluxpinel
   bundled Spinel and run the full native/wire/SDK/dist/CI gates, or
   build Fluxpinel against `22e95820` and verify compatibility.
3. Verify `xpin compile` under a proper install: works without
   `RUBYLIB`, clean `PATH`/`HOME`, `cc` and kit path resolution.
4. Measure Linux x86-64 `xpin compile`: build Fluxpinel on Linux,
   generate the ELF, check `ldd` allowlist, `env -i` clean run, wire
   parity and real clients; include `make test-xpin`-equivalent checks.
5. Update CI and packaging: obtain/build Fluxpinel on both CI legs,
   extend [tools/package.sh](../../tools/package.sh) manifest and
   compiler identity gates, cross-validate `tools/spinel_pin.sh` and
   `tools/check.rb`.
6. Update docs/evidence: pins, distribution contract, embedded
   component inventory and license/provenance re-audit for the new
   Spinel commit, result evidence, `THIRD_PARTY.md`, README.
7. Decide determinism/size policy (strip, path normalization; note
   `--file-prefix-map` cannot be passed via `xpin compile`) and keep
   per-build binary SHA recording if required.

### Upstream feedback candidates (not filed in this evaluation)

- Checkout builds before `make libs` leave `xpin compile` unable to
  resolve prism.
- For pure-compilable programs, the `--select` `as_interpreter` branch
  appears unreachable (source reading plus identical bytes/stderr).
- No way to pass Spinel flags such as `--file-prefix-map` through
  `xpin compile`.
- `make test-xpin` is not run in the Fluxpinel CI workflow.

## Recommendation

- **Keep pinned `spinel -o` (`tools/package.sh`) as the main
  distribution build path for now.** For current ruby-mcp code,
  `xpin compile` produces a byte-identical binary to direct Spinel with
  no added runtime benefit, while pin alignment, proper-install
  verification, Linux measurement, manifest/CI rework and upstream
  immaturity remain open.
- Treat `xpin compile` as a **future integration candidate / secondary
  path**. If adopted later, do it as one wave with a pinned Fluxpinel
  release (archive SHA256 fixed) plus the corresponding ruby-mcp Spinel
  pin update and full validation; do not base distribution on the
  evaluated worktree build.
- Re-evaluate when ruby-mcp gains dynamic features needing interpreter
  fallback, Fluxpinel publishes semver/stable releases and tests
  `xpin compile` on Linux CI, or ruby-mcp consolidates build tooling.

## Unverified or not measured

- Fluxpinel-side provenance is **not a pinned release identity**: the
  evaluated Fluxpinel was an ephemeral checkout build associated with
  Spinel worktree `bfdaf3511fd4af68be24f3a923932a76c002feee`
  (`fluxpinel/VERSION` = `1`); no standalone Fluxpinel source archive or
  archive SHA256 was recorded, and binary hashes are path-dependent.
  Exact binary reproduction therefore requires the same source/worktree
  and absolute source/output paths, not a published artifact; a pinned
  Fluxpinel release remains required before adoption.
- Proper Fluxpinel installation (`rbenv install fluxpinel-1` /
  `make install`) was **not tested**; only a checkout build was
  evaluated, and it required `RUBYLIB` for prism because `gem_dirs.h`
  was generated before `make libs`.
- Fluxpinel built with ruby-mcp's pinned Spinel `22e95820` was **not
  tested** (neither Fluxpinel build compatibility nor use through kit).
- `xpin compile` on Linux x86-64 was **not run**; only direct Spinel
  master `4db4faaf` compilation and clean run were verified on Linux.
- Non-pure `xpin compile` paths (interpreter fallback, `--select`
  hybrid, gem embedding, `--with-irb`, `--rewritten`, `--ext-class`)
  were not exercised on ruby-mcp because the program compiles purely;
  their behavior is known from source reading and prior investigation.
- The apparent unreachability of the `as_interpreter` branch under
  `--select` is inferred from source and identical outputs, not
  confirmed by upstream intent.
- Runtime performance (startup time, RSS, throughput) was not measured;
  identical bytes to direct Spinel suggest equivalent runtime behavior
  but do not substitute for measurement.
- Timing numbers are single-shot on loaded hosts and are not a basis for
  build-time comparisons; sizes, hashes and pass/fail outcomes were
  rechecked.
- Byte reproduction of the existing distribution binary was not
  attempted (manifest source commit `20e410a` and evaluation revision
  `9d29250` differ, as do checkout paths); the 2,741,200 vs 2,741,160
  byte difference and the +292 KB itemization between Spinel revisions
  were not broken down.
- Existing distribution binary and Fluxpinel binary behavior under
  other OS versions, architectures, or musl remain unclaimed.

## Bounded conclusion

Proven on macOS arm64: ruby-mcp's reference server compiles through
Fluxpinel `xpin compile` into a pure Spinel binary with no interpreter;
for the evaluated revision it is byte-identical to direct `spinel -o`
with the same Spinel build and paths (`--select` included, a no-op);
`xpin compile` selects the Spinel fixed in Fluxpinel's build-time
`kit.conf` (evaluated `bfdaf3511f`, distinct from ruby-mcp's `22e95820`);
the 3,033,584 vs 2,741,200 byte difference is Spinel version difference,
with xpin adding 0 bytes; clean-runtime behavior, embedded schemas and
macOS shared-library dependencies match the existing build; and builds
are deterministic only under fixed absolute source and output paths
(output path changes `LC_UUID`/hash). On Linux x86-64, direct Spinel
compilation and clean runtime PASS within the dependency allowlist;
`xpin compile` itself is NOT RUN. `xpin compile` emits no manifest or
compile log, so existing package identity gates need rework.

Not proven/claimed here: a pinned Fluxpinel release/archive identity, a
proper Fluxpinel install, Fluxpinel with pinned Spinel `22e95820`,
Linux `xpin compile`, non-pure compile paths, runtime performance, or
cross-path bit-identical binaries. No product
code, toolchain pin, packaging, CI or distribution contract change is
made; pinned `spinel -o` remains the main path. Next work, if pursued,
is the adoption prerequisite list above under a dedicated issue.
