# Experiment result: toolchain bump — R01-fix revision (22e95820, untagged master)

Status: **PASS** for build + scaffold probes + product tests + all four
R01 repros on macOS arm64. Linux x86-64: NOT RUN (covered by native.yml
on merge).

Issue: #14 — Bump pinned Spinel to a revision carrying the R01 fix
(matz/spinel#15024). Closes the residual verification #12 was closed
before completing.

## Reproduction

- Date, host: 2026-12-18, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- New pin: `matz/spinel` commit
  `22e9582018369e9156ac36a2ccf599dede7916c3` — the merge commit of
  [matz/spinel#15024](https://github.com/matz/spinel/pull/15024)
  ("A call bound to a version entry binds its arguments to the arms'
  parameters"; merged 2026-12-13). Chosen per **Option B** in the
  issue: no `2026.12.xx` dated tag existed upstream (`git ls-remote
  --tags` newest = 2026.11.29), so an untagged commit is pinned as a
  recorded deviation from the dated-tag policy — recorded in
  [docs/decisions/0003-spinel-candidate-pin.md](../decisions/0003-spinel-candidate-pin.md).
  The merge commit itself is pinned, not a later master head: minimal
  delta carrying the fix.
- Build recipe (same shape as the previous pin's, adjusted for an
  untagged commit — no tag fetch; the build stamps `unreleased`):

```sh
mkdir ~/.local/src/spinel-master-22e95820 && cd ~/.local/src/spinel-master-22e95820
git init . && git remote add origin https://github.com/matz/spinel
git fetch --depth 1 origin 22e9582018369e9156ac36a2ccf599dede7916c3
git checkout FETCH_HEAD

export PATH="$HOME/.local/share/mise/installs/ruby/4.0.10/bin:$PATH"
make deps        # vendored prism 1.9.0 + rbs 4.0.1 (same pins)
make -j1         # serialized for the 8 GB host
make install PREFIX=$HOME/.local/spinel-master-22e95820
```

- `spinel --version`: `spinel unreleased (22e95820) [apple clang 21.0.0
  (cc)]` — `unreleased` is the expected stamp for an untagged pin: a
  depth-1 commit fetch gives `git describe` no reachable tag (CI's
  fetch recipe is identical, so CI stamps the same). Recorded in
  [spinel-version.txt](2026-12-18-toolchain-bump/spinel-version.txt).
- Gates run from the repo root with the installed binary:
  `make native-probes` / `native-smoke` /
  `ruby tools/native_test.rb --spinel <bin>` and
  `experiments/toolchain/run_repros.sh --require <bin>` — all under
  [2026-12-18-toolchain-bump/](2026-12-18-toolchain-bump/).

### Tarball verification

Tarball
`https://github.com/matz/spinel/archive/22e95820….tar.gz` fetched
2026-12-18, sha256
`8150ecd7d9e28447f4d56869d8f1ff16b25ea84f2c08b4217699434d5a493372`.
Extracted tree verified **byte-identical** to the `git fetch --depth 1`
checkout (`diff -r`, no differences) — tree equality is the pinning
property; the served byte hash can drift on re-generation (recorded on
the previous pin). One expected deviation: upstream `.gitattributes`
marks `fluxpinel export-ignore`, so `fluxpinel/` is tracked in git but
deliberately absent from the archive. Full record:
[tarball-verification.txt](2026-12-18-toolchain-bump/tarball-verification.txt).

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Tarball fetch + verify | tree matches commit | sha256 `8150ecd7…9372`; tree identical to commit `22e95820` (fluxpinel/ export-ignored) | PASS | [tarball-verification.txt](2026-12-18-toolchain-bump/tarball-verification.txt) |
| `make deps` | vendored parsers fetched | prism 1.9.0 + rbs 4.0.1 (recorded checksums re-verified); 22.1 s recorded at build time — deps output was not captured into build.log, fetch re-verified post-build | PASS | [deps.log](2026-12-18-toolchain-bump/deps.log), [gem-checksums.txt](2026-12-18-toolchain-bump/gem-checksums.txt) |
| `make -j1` | completes | Apple clang 21.0.0, `-O2` defaults; 371.2 s | PASS | [build.log](2026-12-18-toolchain-bump/build.log) |
| `make install` | isolated prefix | `$HOME/.local/spinel-master-22e95820` (ambient `~/.local/bin/spinel` untouched), 24.6 s | PASS | [install.log](2026-12-18-toolchain-bump/install.log) |
| `spinel --version` | stamps revision | `spinel unreleased (22e95820) [apple clang 21.0.0 (cc)]` | PASS | [spinel-version.txt](2026-12-18-toolchain-bump/spinel-version.txt) |
| native probes (json_parity_probe, messages_probe, json, registration, exceptions, streams) | golden output | all PASS | PASS | [native-probes.log](2026-12-18-toolchain-bump/native-probes.log) |
| `make native-smoke` | `smoke: PASS` | `smoke: PASS` | PASS | [native-smoke.log](2026-12-18-toolchain-bump/native-smoke.log) |
| `tools/native_test.rb` (module_contract_test, smoke_test) | all PASS | 2 PASS / 0 FAIL | PASS | [native-test.log](2026-12-18-toolchain-bump/native-test.log) |
| R01 `set_select_dispatch_fail` | `[1, 2, 3]` | `[1, 2, 3]`, exit 0 | PASS — defect absent | [toolchain-repros.log](2026-12-18-toolchain-bump/toolchain-repros.log), [repro/](2026-12-18-toolchain-bump/repro/) |
| R01 `set_select_dispatch_include_fail` | `[1, 2, 3]` | `[1, 2, 3]`, exit 0 | PASS — defect absent | same |
| R01 `set_select_via_implicit_caller` | `[1, 2, 3]` | `[1, 2, 3]`, exit 0 | PASS — defect absent | same |
| R01 `set_select_dispatch_ordered_pass` (control) | `[1, 2, 3]` | `[1, 2, 3]`, exit 0 | PASS | same |
| yield+ensure repros (3) + I02 `stored_block_ensure` | correct delivery / `clean` | all correct | PASS | same |
| Linux x86-64 | out of scope | — | NOT RUN | native.yml on merge to main |

Note on `build.log`: the captured log covers `make -j1` only — it begins
mid-compile (the `make deps` section and the first compile lines were
not captured at build time) and ends with `real 6m11.166s`, the
recorded 371.2 s `make -j1` timing. The deps fetch was re-verified
post-build by re-running `make deps` in the build checkout: the
re-fetched vendored trees are byte-identical (`diff -r`) to the
build-time trees — see
[deps.log](2026-12-18-toolchain-bump/deps.log) and
[gem-checksums.txt](2026-12-18-toolchain-bump/gem-checksums.txt).

## Compatibility and maintenance cost

- The pin is an **untagged commit** — a recorded deviation
  (ADR-0003 Amendment). `tools/spinel_pin.sh` resolves
  `ref: master-22e95820` → `$HOME/.local/spinel-master-22e95820`;
  native.yml's fetch recipe (depth-1 fetch of the commit) needs no
  change. Revert to a dated tag once upstream ships a `2026.12.xx`+
  tag carrying this fix.
- `run_repros.sh` expectations were flipped with the bump: R01-fixed
  verdicts are now the expected green; a reappearing `private method
  'select'` NoMethodError lands in faults under `--require`.
- The R01 lexical-ordering workaround is removed from AGENTS.md's
  Spinel compatibility constraints — the defect no longer exists on
  the pin. The repros stay as regression coverage.
- Installed layout vs the previous pin is unchanged — archives under
  `lib/spinel/lib/` including both `*_nogc.a` were already installed on
  2026.11.29. The new pin additionally installs `sp_bigint_none.o`,
  `sp_dsend.h`, `sp_errno_names.h`, and the `newlib/` header tree under
  `lib/spinel/lib/` (the two `install.log`s diff cleanly to those
  additions).

## Bounded conclusion

- Proven: commit `22e95820` fetches, verifies (tree equality), builds
  reproducibly (~6.2 min at `-j1` on this host), and compiles + runs
  every scaffold probe, the smoke test, and both product tests
  byte-identically on macOS arm64.
- Proven: R01 is **fixed** on this revision — all four repros print
  `[1, 2, 3]`; the yield+`ensure` and I02 checks stay green.
- Not verified here: Linux x86-64 (native.yml covers it on merge);
  packaged-dist legs (`dist_verify`) — the tarball machinery is
  unchanged, but the pin bump forces a rebuild on next `make dist` by
  design.
