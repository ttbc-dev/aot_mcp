# Experiment result: M4-C project licensing, notices and provenance audit

Status: **PASS** on macOS arm64 local (CRuby 4.0.10, CRuby 3.4.13,
CRuby 4.0.10 `--enable-frozen-string-literal`, pinned Spinel
`22e95820` native tests/smoke/probes and candidate package build);
Linux x86-64 native **NOT RUN** locally and **NOT RUN** in PR checks
(`native.yml` runs only on push to main or workflow_dispatch, not on PR
pushes; required Linux native/package verification remains unrun for
this PR until a main/manual native run).

Issue: #69 — M4-C: Resolve project licensing and complete redistribution
notices. Prerequisite hand-off: #67 M4-A contract and maintainer policy
decisions in [m4-release-contract.md](../m4-release-contract.md) §1 and
issue #69 comments (2026-12-23/2026-12-24). Tested implementation
revision: `8463b0333f125d14802c9ba5082da0eec95ac32a` on
`issue-69-agent` (base `origin/main` `4c4ff71`). Evidence commit follows
this tested revision (docs/results evidence only; no product source
change).

## Reproduction

- Date: 2026-12-25; host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  `2025-11-25` @ `f440e1ea`, CRuby development pin 4.0.10 / supported
  series 3.4.13, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`).
- Upstream license/provenance evidence recorded in the repository:
  - Spinel `LICENSE` @ `22e95820…` →
    [licenses/spinel-MIT.txt](../../licenses/spinel-MIT.txt) (SHA256
    `a5584a3689ec35004d1f33c8bc13d0495c36541bb42acae922532c3841b59f86`);
  - mruby `LICENSE` @ `91c180eb5f21a4274b2eddb2725abe5947d8c2e8`
    (imported into Spinel at `7c4cc2a5f554…`) →
    [licenses/mruby-MIT.txt](../../licenses/mruby-MIT.txt) (SHA256
    `07dc3c033f3f0ee600f76ac52211a04cbb67e722f8da44767687e86151586170`);
  - ruby/json v2.18.0 (`1cdd2122d537d93b32d554dd013f607148291ba4`)
    `COPYING`/`BSDL`/`LEGAL` →
    [licenses/ruby-json-COPYING.txt](../../licenses/ruby-json-COPYING.txt)
    (SHA256 `f5eb1b2956d5f7a67b2e5722a3749bc2fe86f9c580f2e3f5a08519cf073b5864`),
    [licenses/ruby-json-BSDL.txt](../../licenses/ruby-json-BSDL.txt)
    (SHA256 `36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0`),
    [licenses/ruby-json-LEGAL.txt](../../licenses/ruby-json-LEGAL.txt)
    (SHA256 `e888ee7fedf28a18fa722ab3fb698c4fe722b92fcbfe3d21fb338446c8edfcc7`);
  - Per-file provenance:
    [docs/provenance-audit.md](../provenance-audit.md),
    [THIRD_PARTY.md](../../THIRD_PARTY.md);
  - Policy/decision record:
    [ADR 0007](../decisions/0007-project-license-and-redistribution.md),
    [docs/licensing.md](../licensing.md), [NOTICE](../../NOTICE),
    [LICENSE-MIT](../../LICENSE-MIT), [LICENSE-APACHE](../../LICENSE-APACHE).
- Exact commands (with `$HOME` normalized in logs):

```sh
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.0.10 -- ruby tools/product_test.rb
make native-smoke
make native-probes
mise exec ruby@4.0.10 -- ruby tools/native_test.rb --require \
  --out .tmp/native-test
ruby tools/notice_inventory.rb
ruby tools/notice_inventory.rb --self-test
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make dist
bash tools/inspect_package.sh "$(./tools/dist_name.sh)"
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" \
  bash tools/dist_verify.sh "$(./tools/dist_name.sh)" \
  --out .tmp/m4c-dist-verify
candidate=$(mktemp -d)
mkdir -p "$candidate"
cp -R lib examples licenses "$candidate/"
cp LICENSE-MIT LICENSE-APACHE NOTICE THIRD_PARTY.md "$candidate/"
cp README.dist.txt "$candidate/README.txt"
ruby tools/embedded_inventory.rb \
  --binary build/bin/mcp-example-server \
  --spinel-src "$HOME/.local/src/spinel-master-22e95820" \
  --spinel-prefix "$HOME/.local/spinel-master-22e95820" \
  --pins docs/pins/toolchain.json --repo-root . --source-root "$candidate" \
  --out docs/results/2026-12-24-m4-c-licensing/embedded-inventory.json
rm -rf "$candidate"
```

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Project license decision/files | MIT OR Apache-2.0 (either at user's option), Copyright (c) 2026 TTBC; LICENSE-MIT/LICENSE-APACHE/NOTICE + ADR/README/CONTRIBUTING consistent | all added/recorded; README explicitly says either license at the user's option; third-party material separated and not dual-licensed | PASS | [LICENSE-MIT](../../LICENSE-MIT), [LICENSE-APACHE](../../LICENSE-APACHE), [NOTICE](../../NOTICE), [ADR 0007](../decisions/0007-project-license-and-redistribution.md), [licensing.md](../licensing.md), [README.md](../../README.md) |
| Per-file provenance audit | Every copied/derived/embedded component has upstream URL+full SHA, paths, copyright/license, notice, modifications; reference-only SDK/spec/conformance not copied; distributed archive provenance contains no private references | audit records repository-only private spike derivations, 15 `json/add/*.rb` files (11 identical, 4 modified), adapted `json.rb`, original `sp_json.c`, Spinel runtime/builtins, mruby-derived regexp/bigint/dtoa/table-decoding files; distributed `THIRD_PARTY.md` is repository-only for spike assets and carries no private TTBC references; no SDK/spec/conformance copied | PASS | [provenance-audit.md](../provenance-audit.md), [THIRD_PARTY.md](../../THIRD_PARTY.md) |
| Embedded M3-E notice blockers | mruby notice gap, bundled `json` provenance, product license/notices resolved; unresolved materials still block; inventory tracks all documented mruby-derived components and separates Spinel regexp shim; notice clearance bound to canonical distinct candidate source root (realpath/inode guard) not checkout | `embedded_inventory.rb` exits nonzero on recorded blockers and clean_runtime_gate marks FAIL unless status PASS/blockers empty; resolved candidate run reports 0 release blockers on a distinct `--source-root` candidate tree (not `--repo-root`); mruby/dtoa blockers clear only from resolved candidate notice materials when all documented pinned mruby files are present (incomplete/missing file sets record accurate UNRESOLVED messages) (pinned-tree notice alone stays UNRESOLVED; missing mruby sources stay blocked); candidate notice files require regular non-symlink path components under source-root; `notice_resolution` all true with `notice_material_root=source-root` and exact SHA256-verified `candidate_notice_files` including NOTICE/README.txt/THIRD_PARTY.md (no checkout-default path); inventory includes mruby-regexp/bigint/dtoa/table-decoding and Spinel regexp-shim component entries plus `lib/mruby_shim.h`/`lib/sp_str_cold.c`; build-only list includes pinned Inspector 2.13.0; historical M3 artifacts remain unchanged | PASS | [embedded-inventory.json](2026-12-24-m4-c-licensing/embedded-inventory.json), [embedded-component-inventory.md](../embedded-component-inventory.md) |
| Source notice inventory check | required legal texts/hashes, pinned NOTICE/THIRD_PARTY/living-doc/README.dist.txt digests, private-reference/dangling-doc checks, package README.txt digest+markers/stale checks and provenance/README/CONTRIBUTING markers pass; missing/mutated/stale/marker-preserving drift conditions fail | source PASS; 40/40 self-test checks PASS; license_notice_test PASS | PASS | [notice-inventory-source.txt](2026-12-24-m4-c-licensing/notice-inventory-source.txt), [notice-inventory-self-test.txt](2026-12-24-m4-c-licensing/notice-inventory-self-test.txt) |
| `ruby tools/check.rb` @ CRuby 4.0.10 | all legs green including notice inventory and packaging/clean-runtime negative controls | all green (20/20 product tests, 10 cruby_only excluded, all self-tests PASS including 40/40 notice self-test and embedded component pins structure, doc links PASS; refreshed from current check.rb) | PASS | [check-cruby-4.0.10.txt](2026-12-24-m4-c-licensing/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` @ CRuby 3.4.13 | all legs green | all green (20/20 product tests, 10 cruby_only excluded, all self-tests PASS including 40/40 notice self-test and embedded component pins structure, doc links PASS; refreshed from current check.rb) | PASS | [check-cruby-3.4.13.txt](2026-12-24-m4-c-licensing/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 20/20 product entries PASS | 20/20 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-24-m4-c-licensing/check-cruby-4.0.10-frozen-string-literal.txt) |
| Pinned Spinel native smoke/probes/product tests | smoke PASS; 6 probes PASS; 20/20 product entries PASS | all PASS | PASS | [native-smoke.log](2026-12-24-m4-c-licensing/native-smoke.log), [native-probes.log](2026-12-24-m4-c-licensing/native-probes.log), [native-test.log](2026-12-24-m4-c-licensing/native-test.log) |
| Candidate package build (macOS arm64) | clean tree at `8463b03`; deterministic name; tarball/binary built | `mcp-example-server-0.0.0-darwin-arm64.tar.gz` sha256 `4ddf9277bc065cb573b3b016783eaec8c15abbc425f04a0c507eec6627b9319a` (1,166,552 B); binary sha256 `7d53645fbada6d30b6521d59e3071d065769edb72ba77801fabeddeebab66c97` (2,757,696 B) | PASS | [dist-build.log](2026-12-24-m4-c-licensing/dist-build.log), [package-manifest.json](2026-12-24-m4-c-licensing/package-manifest.json) |
| Archive contents/notice inventory gate | whitelist + notice_inventory --package PASS; unmodified package generated by package.sh passes inspect/notice; mandatory license/notice/provenance files present, sanitized without private references; missing/mutated/drift conditions rejected | whitelist ok; notice-inventory PASS; unmodified archive PASS; host ABI/dependency gates PASS; specific negative controls reject missing LICENSE-MIT, README license/stale mutations, mutated/marker-preserving NOTICE or THIRD_PARTY drift, and private-reference leaks | PASS | [inspect.log](2026-12-24-m4-c-licensing/inspect.log), [dist_packaging_test.rb](../../test/cruby_only/dist_packaging_test.rb) |
| Candidate-bound verification (`dist_verify --out`) | build-manifest → inspect → clean-smoke → cruby-source all PASS on one candidate | all PASS, manifest bound to tarball/binary/source tree | PASS | [dist-verify.log](2026-12-24-m4-c-licensing/dist-verify.log), [verification-manifest.json](2026-12-24-m4-c-licensing/verification-manifest.json) |
| Build-host path metadata | recorded separately; not runtime file access | still present in compiled binary strings (repo 13, prefix 58, HOME 71 occurrences); remains #70/#73 public-surface item, not a license blocker | PASS (item carried) | [embedded-inventory.json](2026-12-24-m4-c-licensing/embedded-inventory.json) |
| Linux x86-64 native/package notice verification | required release target; not executable on this macOS-only host | not executed locally and not executed by PR scaffold checks (`native.yml` runs only on push to main or workflow_dispatch, not PR pushes); platform-neutral source notice checks/CRuby legs pass; required Linux native leg remains NOT RUN for this PR until a main/manual native run | NOT RUN | — |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No Linux
native result is claimed from macOS execution. One transient
`dist_verify_test.rb` timeout-control flake was observed once under
CRuby 4.0.10 and passed on rerun; both full `check.rb` runs above are
green.

**Evidence refresh note (2026-12-26, #71 M4-E):** the candidate notice
evidence [embedded-inventory.json](2026-12-24-m4-c-licensing/embedded-inventory.json)
was regenerated after #71 updated the living `README.dist.txt` digest
(the notice gate pins it). Its binary/source-root identity therefore
corresponds to the #71 candidate, not the #69 package row above; no
license/notice conclusion changed (`status` PASS, 0 release blockers,
candidate notice digests current).

**Evidence refresh note (2026-12-29, #98 M4-D remediation):** the
embedded-inventory evidence was regenerated again after #98 updated the
living `NOTICE` and `THIRD_PARTY.md` digests for the TTBC-owned spike-file
dual-license grant (the notice gate pins them), using a local native
candidate binary built from the unchanged product source. `status` remains
PASS with 0 release blockers and only the pinned notice/binary digests
changed; the historical #69/#71 candidate rows above remain preserved.

**Evidence refresh note (2026-12-30, #103 Ruby 4.1 support):** the
pinned notice digests for the living `README.md`, `README.dist.txt` and
`CONTRIBUTING.md` were updated after #103 documented verified CRuby 4.1
support (and the Spinel build-host pin), and
[embedded-inventory.json](2026-12-24-m4-c-licensing/embedded-inventory.json)
was regenerated from a local #103 native candidate at the updated
source (same Spinel pin; `README.txt` digest refreshed; binary/bootstrap
path counts recorded for that candidate). The notice gate is unchanged;
`status` remains PASS with 0 release blockers. Historical #69/#71/#98
candidate rows remain preserved.

**Evidence refresh note (2026-12-30, #109 macOS scaffold consolidation):**
the pinned notice digest for the living `CONTRIBUTING.md` was updated
after #109 added the CI runner policy pointer and consolidated macOS
scaffold description (the notice gate pins the living file digest).
Source notice inventory and self-test remain PASS; no license/notice
conclusion changed. Historical evidence rows above remain preserved.

**Post-#98 clarification (2026-12-29):** the historical observation above
that build-host path metadata remains a #70/#73 public-surface item is
superseded for policy purposes by the #98 decision accepting it as
non-sensitive static metadata; the final v0.1.0 candidate rebuild/recheck
remains #73 work. The historical #69 observation row is preserved
unchanged as a dated record.

## Compatibility and maintenance cost

- Adds two project license files (`LICENSE-MIT`, `LICENSE-APACHE`), five
  third-party license texts under `licenses/`, `NOTICE`, provenance/ADR
  docs (`THIRD_PARTY.md`, `docs/provenance-audit.md`, ADR 0007), and
  header license wording in the packaged `README.txt`; package archives
  grow slightly (legal texts).
- `tools/notice_inventory.rb` runs in source mode (`make check`) and
  package mode (inside `inspect_package.sh`); any new embedded/copied
  component must update `THIRD_PARTY.md`/`docs/provenance-audit.md`,
  `licenses/`, NOTICE and the pinned SHA256 table in the tool.
- Product source (`lib/**`, `examples/**`) and runtime behavior are
  unchanged; candidate source-tree digest is unchanged from M3-G
  `021212ef…`. Historical M3 artifacts/evidence are preserved unchanged.

## Bounded conclusion

Proven on macOS arm64 local: the repository now carries the approved
MIT OR Apache-2.0 (TTBC) license files, separated third-party notices
with exact upstream license texts, a per-file provenance audit, and
source/archive notice inventory gates; `make check` passes on CRuby
4.0.10 and 3.4.13, the frozen-string-literal oracle and pinned Spinel
native tests pass, and a fresh macOS arm64 candidate archive passes
whitelist, notice inventory, dependency/ABI gates and candidate-bound
verification with `embedded_inventory.rb` reporting 0 license/notice
blockers. Not proven locally: Linux x86-64 native candidate notice
verification (CI required leg) and public-release approval/visibility
(remains #73; see post-#98 clarification above for the accepted
static metadata policy). Build-host path metadata was accepted as
non-sensitive static metadata under #98; only the final candidate recheck
remains #73 work.
