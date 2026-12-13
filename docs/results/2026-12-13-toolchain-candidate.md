# Experiment result: M0 toolchain — candidate build verification (355f03cb / tag 2026.11.29)

Status: **PASS** for build + scaffold probes on macOS arm64; **FAIL** for
the R01 `Set#select` regression check (the defect reproduces on this
tag); **PASS** for the yielded-block + `ensure` check (does not
reproduce). Linux x86-64: NOT RUN (M0-F scope).

Issue: #2 — M0 toolchain: reproduce and verify the pinned Spinel build.

## Reproduction

- Date, host: 2026-12-13, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Candidate: `matz/spinel` tag `2026.11.29` → commit
  `355f03cb3c2b2fa2ce345dce8986419a0e8b815d`
  ([pins/toolchain.json](../pins/toolchain.json)).
- Build recipe (recorded, from the devflow spike's pins):

```sh
# fetch + verify tarball content
curl -fSL -o spinel-355f03cb.tar.gz \
  https://github.com/matz/spinel/archive/355f03cb3c2b2fa2ce345dce8986419a0e8b815d.tar.gz
shasum -a 256 spinel-355f03cb.tar.gz        # see Tarball verification below

# build tree (version stamping needs git metadata a plain tarball lacks)
mkdir ~/.local/src/spinel-2026.11.29 && cd ~/.local/src/spinel-2026.11.29
git init . && git remote add origin https://github.com/matz/spinel
git fetch --depth 1 origin 355f03cb3c2b2fa2ce345dce8986419a0e8b815d
git checkout FETCH_HEAD
git fetch --depth 1 origin tag 2026.11.29   # makes `git describe` resolve the tag

export PATH="$HOME/.local/share/mise/installs/ruby/3.3.6/bin:$PATH"
make deps        # vendored prism 1.9.0 + rbs 4.0.1
make -j1         # serialized for the 8 GB host
make install PREFIX=$HOME/.local/spinel-2026.11.29   # isolated prefix
```

- `spinel --version`: `spinel 2026.11.29 (355f03cb) [apple clang 21.0.0
  (cc)]`. Installed binary sha256
  `884c46a6…4fcb0c` (`lib/spinel/spinel`); hashes for `spinel`, `spin`,
  and the two runtime archives (`libspinel_rt.a`, `libspinel_rt_mt.a`)
  in the pins file.
- Native gates run from the repo root with the installed binary:

```sh
make native-probes SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
make native-smoke  SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
```

- Regression repros: `experiments/toolchain/*.rb` (sources and
  provenance in [THIRD_PARTY.md](../../THIRD_PARTY.md)), each compiled
  with `spinel <file> -o out` and run; CRuby 3.3.6 baseline in
  `repro/cruby-baseline.txt` (all under
  [2026-12-13-toolchain-candidate/](2026-12-13-toolchain-candidate/)).

### Tarball verification (sha256 anomaly — recorded, resolved)

The tarball served today hashes
`e84be4760cebe4c6831f35fcb18e49e6e2d13e187fd4682fc8465333f312381a`,
**not** the bootstrap-recorded
`cfaf7b73…0b1d19` (two independent downloads agree). GitHub archive
tarballs are generated artifacts whose byte hash is not stable across
re-generation. The extracted tree was verified **byte-identical** to a
`git fetch --depth 1` checkout of the pinned commit (`diff -r`, no
differences) — tree equality is the pinning property the sha256 was a
proxy for. Full record:
[tarball-verification.txt](2026-12-13-toolchain-candidate/tarball-verification.txt);
the pins file now carries both hashes.

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Tarball fetch + verify | sha match or honest anomaly | bytes differ from bootstrap-recorded sha256; extracted tree identical to commit `355f03cb` | PASS (verified by tree equality) | [tarball-verification.txt](2026-12-13-toolchain-candidate/tarball-verification.txt) |
| `make deps` | vendored parsers fetched | prism 1.9.0 `7b530c6a…`, rbs 4.0.1 `e237fd49…` (match spike-recorded checksums — re-verified), 13.8 s | PASS | [build.log](2026-12-13-toolchain-candidate/build.log), [gem-checksums.txt](2026-12-13-toolchain-candidate/gem-checksums.txt) |
| `make -j1` | completes | Apple clang 21.0.0, `-O2` defaults, openssl@3 auto-detected; 494.7 s | PASS | [build.log](2026-12-13-toolchain-candidate/build.log) |
| `make install` | isolated prefix | `$HOME/.local/spinel-2026.11.29` (ambient `~/.local/bin/spinel` = b3719ce6 untouched), 12.8 s | PASS | [install.log](2026-12-13-toolchain-candidate/install.log) |
| `spinel --version` | tag-stamped | `spinel 2026.11.29 (355f03cb) [apple clang 21.0.0 (cc)]` | PASS | this doc; pins |
| native-probe `json` | golden output | PASS | PASS | [json.compile.log / .run.log](2026-12-13-toolchain-candidate/) |
| native-probe `registration` | golden output | PASS | PASS | same dir |
| native-probe `exceptions` | golden output | PASS | PASS | same dir |
| native-probe `streams` | golden output | PASS | PASS | same dir |
| `make native-smoke` | `smoke: PASS` | compiled `test/smoke_test.rb -I lib`; printed `smoke: PASS` | PASS | [native-smoke.txt](2026-12-13-toolchain-candidate/native-smoke.txt), smoke.compile.log |
| R01 `set_select_dispatch_fail` | `[1, 2, 3]` (CRuby/old-pin) | `private method 'select' called for an instance of Set (NoMethodError)`, exit 1 | **FAIL — defect present on this tag** | [repro/](2026-12-13-toolchain-candidate/repro/) logs |
| R01 `set_select_dispatch_include_fail` | `[1, 2, 3]` | same NoMethodError, exit 1 | **FAIL — defect present** | same |
| R01 `set_select_via_implicit_caller` | `[1, 2, 3]` | same NoMethodError, exit 1 | **FAIL — defect present** | same |
| R01 `set_select_dispatch_ordered_pass` (control) | `[1, 2, 3]` | `[1, 2, 3]`, exit 0 | PASS — order-sensitivity confirmed | same |
| yield+ensure `yield_ensure_raise` | stderr `boom (RuntimeError)`, exit 1 | `ensure ran` + `boom (RuntimeError)`, exit 1 | PASS — correct delivery | same |
| yield+ensure `yield_ensure_nested_rescue` (recorded trigger shape) | 4 lines, exit 0 | all lines, exit 0 | PASS — misdelivery absent | same |
| yield+ensure `yield_ensure_control` (no yield boundary) | raise propagates | `ensure ran` + RuntimeError, exit 1 | PASS | same |
| I02 `stored_block_ensure` (recorded COMPILE-FAIL on 112bae85) | compiles, `clean`, exit 0 | compiles, `clean`, exit 0 | PASS | same |
| Linux x86-64 | out of scope | — | NOT RUN | M0-F owns the second platform |

## Named regression verdicts

1. **`Set#select` packaged-smoke regression (R01): PRESENT on the
   candidate.** All three recorded failing repros raise the recorded
   `private method 'select' called for an instance of Set
   (NoMethodError)` under `355f03cb`; the order-control passes — the
   order-sensitive signature matches the spike's characterization
   exactly. Consequence: **the ADR-0003 argument that tag 2026.11.29
   "predates the regression observed under b3719ce6" is falsified** —
   the tag carries the same defect. The trigger window is the recorded
   one: an `Enumerable` call on a `Set`-package-built receiver, in a
   method defined after a class-body `Struct.new`, reached only through
   an implicit caller.
2. **Yielded-block + `ensure` misdelivery: does NOT reproduce on the
   candidate.** Both the minimal form (`yield_ensure_raise`) and the
   recorded spike shape (a `with_env`-style `begin/ensure`+`yield`
   wrapper around an `assert_raises`-style inner rescue,
   `yield_ensure_nested_rescue`) deliver the exception correctly.
   The related I02 stored-block + `begin/ensure` compile defect
   (recorded as COMPILE-FAIL on `112bae85`) also compiles and runs
   cleanly — consistent with its "likely-fixed" ambient status.

## Fallback evaluation (per ADR-0003)

- `2026.09.12` (proven fallback): does **not** carry R01, but predates
  the ~3 months of upstream work that fixed every SDK-compile blocker
  the M0-A inventory re-checked — falling back re-opens that entire
  finding class for a single, workaround-able defect.
- `b3719ce6` (devflow-adopted): carries R01 identically (the recorded
  evidence is from this commit); offers +231 commits vs the tag but is a
  moving-target master ref, and the spike itself judged R01
  workaround-able rather than blocking when it adopted that commit.
- **Decision: keep `2026.11.29` as the M0 pin.** H1 holds — the build is
  reproducible and compiles every scaffold gate. R01 is a real defect
  but a *constraint*, not a blocker, for this repo: its trigger window
  is narrow and avoidable (define constants/`Struct.new` before
  `initialize`, or avoid `Set` in that window), and it is now carried
  forward in AGENTS.md's Spinel constraints and tracked as
  [issue #12](https://github.com/ttbc-dev/ruby-mcp/issues/12)
  (`compiler` label).

## Compatibility and maintenance cost

- The pin carries one live whole-program defect (R01). ruby-mcp code
  must not put a `Set`/`to_set`/`-`-produced receiver's Enumerable call
  inside the recorded trigger window; the spike's workaround is trivial
  lexical ordering. Constraint added to AGENTS.md.
- GitHub archive sha256 is unstable — verify source fetches by tree
  equality against the pinned commit, not by byte hash. Both recorded
  hashes stay in the pins file.
- The ambient `~/.local/bin/spinel` remains `b3719ce6`; the verified pin
  lives at `$HOME/.local/spinel-2026.11.29`. Any native make target must
  pass `SPINEL=` explicitly (as above) or put that prefix on PATH.
- `spinel --version` stamps correctly because the build tree is a git
  checkout of the tag; a bare GitHub tarball carries no git metadata, so
  the Makefile's stamp recipe resolves to `unreleased` — recipe requires
  the git form. Mechanism check:
  [tarball-version-check.txt](2026-12-13-toolchain-candidate/tarball-version-check.txt).

## Bounded conclusion

- Proven: the pinned candidate fetches, builds reproducibly (≈8.2 min —
  494.7 s — at `-j1` on this host), and compiles + runs all four
  scaffold probes and
  the smoke test byte-identically on macOS arm64. The pin flips from
  "candidate" to **verified** in `docs/pins/toolchain.json`.
- Proven against a prior assumption: R01 is present on tag 2026.11.29 —
  the tag does **not** predate the regression; it shares it with
  `b3719ce6`.
- Resolved on the pin: the yielded-block + `ensure` misdelivery and the
  I02 stored-block + `ensure` compile defect do not reproduce.
- Not verified here (hand-offs): `analyze_program` termination on the
  ~48-file SDK graph (blocker 12 — M0-A/#2 bounded re-attempt is a
  separate decision), S09–S11 API/perf gaps, Linux x86-64 (M0-F).
