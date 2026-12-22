# Experiment result: M3-B product distribution artifact build

Status: PASS (macOS arm64 local + CI) / PASS (Linux x86-64 CI) —
per-leg details in the observation tables below.

Issue: #61 — Build versioned distribution artifacts from the product
server (candidate artifacts per the frozen contract
[docs/m3-distribution-contract.md](../m3-distribution-contract.md);
M3 produces candidates only — no tag, release, license adoption or
API freeze).

## Reproduction

- Date: 2026-12-22
- Hosts: macOS arm64 (Darwin 25.6.0, local) and Linux x86-64 (Ubuntu
  24.04, `blacksmith-2vcpu-ubuntu-2404`, CI run
  [51004524025](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51004524025))
- Source revision: `9d021c6898ad8db41433c9e71a72f6cd3a4d2d8d` (clean
  tree — `package.sh` refuses a dirty tree, the policy named in the
  frozen contract)
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  Spinel `master-22e95820` (commit `22e9582018369e9156ac36a2ccf599dede7916c3`,
  resolved binary SHA256 `0be86c3a…3c9490fa`), CRuby 4.0.10 / 3.4.13
- Commands:

  ```sh
  make dist && make dist-inspect && make dist-smoke && make dist-verify
  make slice-dist && make slice-dist-inspect && make slice-dist-smoke
  ruby tools/check.rb            # CRuby 4.0.10 and 3.4.13
  RUBYOPT=--enable-frozen-string-literal ruby tools/product_test.rb
  ruby test/cruby_only/dist_packaging_test.rb
  ```

- Artifact: `build/dist/mcp-example-server-0.0.0-<os>-<arch>.tar.gz`,
  version from `RubyMCP::VERSION` (lib/ruby_mcp/version.rb) — the same
  constant the reference server reports as `serverInfo.version`. The
  tarball itself is a candidate artifact, not committed (build/
  is gitignored); its identity is recorded by the tracked manifests
  below and reproducible via `make dist` from the same commit.

## Observations (macOS arm64, local, source `9d021c6`, tree clean)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product artifact build | versioned name, product-lib binary, manifest.json inside package (incl. source_tree_sha256), atomic write, stale removal | `mcp-example-server-0.0.0-darwin-arm64.tar.gz`, tarball sha256 `bb156b68…ee175685`, binary sha256 `25ac3158…4b5cb2f2`, build manifest committed | PASS | [dist-build-inspect.log](2026-12-22-m3-b-distribution/dist-build-inspect.log), [package-manifest.json](2026-12-22-m3-b-distribution/package-manifest.json) |
| Contents inspection + dependency gate | product whitelist + host ABI gate + otool allowlist (libSystem only) | whitelist ok; host ABI gate PASS; `/usr/lib/libSystem.B.dylib` only; binary Mach-O arm64 | PASS | [dist-build-inspect.log](2026-12-22-m3-b-distribution/dist-build-inspect.log) |
| Clean-runtime smoke | env -i, empty PATH, cwd outside checkout, product oracle | initialize + tools/list + 3× tools/call verified semantically | PASS | [dist-smoke.log](2026-12-22-m3-b-distribution/dist-smoke.log) |
| dist-verify (build once, verify many) | all checks against ONE tarball, SHA256-bound manifest; identity binding runs before any packaged code is inspected or executed | build-manifest → inspect → clean-smoke → cruby-source all PASS, bound to tarball `bb156b68…` | PASS | [dist-verify.log](2026-12-22-m3-b-distribution/dist-verify.log), [verification-manifest.json](2026-12-22-m3-b-distribution/verification-manifest.json) |
| CRuby source-layout consumer | extracted package runs `ruby examples/stdio_server.rb` (require_relative lib) | product oracle PASS on the extracted tree | PASS | [dist-verify.log](2026-12-22-m3-b-distribution/dist-verify.log) (cruby-source) |
| Build once per identity | repeated `make dist` no-op; any transitive input / pin / compiler change rebuilds | no-op on repeat; rebuild on `touch` of a tool source and of `tools/dist_layout.sh` (shared gate) | PASS | [dist-build-once.log](2026-12-22-m3-b-distribution/dist-build-once.log) |
| M0 slice preservation | historical slice artifact + verify chain unchanged under `slice-dist*` | `mcp-slice-server-0.0.0-darwin-arm64.tar.gz` built, inspected, smoked | PASS | [slice-dist.log](2026-12-22-m3-b-distribution/slice-dist.log) |
| Negative controls (no toolchain needed) | stale archive, compiler exit-0-without-output (missing/empty), old/unpinned compiler identity, wrong version/arch name, wrong binary format, dirty tree, traversal archive member, invalid archive layout, tampered manifest binding, different source commit, cruby-source exit 1 | 32/32 controls behave as contracted | PASS | [dist-negative-controls.txt](2026-12-22-m3-b-distribution/dist-negative-controls.txt) |
| `make check` CRuby 4.0.10 | all green | all green | PASS | [check-cruby-4.0.10.txt](2026-12-22-m3-b-distribution/check-cruby-4.0.10.txt) |
| `make check` CRuby 3.4.13 | all green | all green | PASS | [check-cruby-3.4.13.txt](2026-12-22-m3-b-distribution/check-cruby-3.4.13.txt) |
| Product tests under frozen-string-literal oracle | 18/18 PASS (separate language oracle, ADR 0004) | 18/18 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-22-m3-b-distribution/check-cruby-4.0.10-frozen-string-literal.txt) |

## Observations (Linux x86-64, CI leg, run 51004524025)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product artifact build | versioned name + manifest, clean tree | `mcp-example-server-0.0.0-linux-x86_64.tar.gz`, tarball sha256 `24f4de82…24ce4d6d`, binary sha256 `ade1d819…b45cee41`, source commit `9d021c6` | PASS | [linux-dist-build.log](2026-12-22-m3-b-distribution/linux-dist-build.log), [linux-verification-manifest.json](2026-12-22-m3-b-distribution/linux-verification-manifest.json) |
| dist-verify | build-manifest → inspect → clean-smoke → cruby-source PASS, SHA256-bound | all four checks PASS, bound to tarball `24f4de82…` | PASS | [linux-dist-verify.log](2026-12-22-m3-b-distribution/linux-dist-verify.log), [linux-verification-manifest.json](2026-12-22-m3-b-distribution/linux-verification-manifest.json) |
| Contents inspection + dependency gate | whitelist + host ABI gate + ldd allowlist (vdso/libm/libc/ld-linux) | whitelist ok; host ABI gate PASS; `ELF 64-bit LSB pie executable, x86-64`; allowlist deps only | PASS | [linux-dist-build.log](2026-12-22-m3-b-distribution/linux-dist-build.log) |
| CRuby source-layout consumer | extracted package runs under CRuby | PASS | PASS | [linux-dist-verify.log](2026-12-22-m3-b-distribution/linux-dist-verify.log) |

## Cross-build identity

No bit-identical cross-build claim is made (frozen contract): the two
per-platform tarballs were built independently and their identities are
recorded separately in the two package manifests. Not measured — no
claim.

## Compatibility and maintenance cost

- `RubyMCP::VERSION` is now the single authoritative version source:
  the tarball name and the example server's `serverInfo.version` both
  derive from it, and `tools/check.rb` cross-validates the resolver
  against the constant. A version bump is one edit to the constant plus
  a rebuild, and it also requires updating the authored literal test
  pins that assert `serverInfo.version` (`stdio_server_driver.rb`,
  `sdk_client_smoke.rb`, `dist_packaging_test.rb` — deliberate literal
  expectations per the project convention).
- `package.sh` refuses a dirty git tree — dist builds must run from a
  committed state (the manifest's commit names the packaged source).
- The example server's wire-visible version changed 0.1.0 → 0.0.0
  (`RubyMCP::VERSION`); the driver/SDK smoke expectations were updated
  accordingly.
- The dist tool family is now split: product (`package.sh`,
  `dist_name.sh`, `dist_verify.sh`, `product_clean_smoke.sh`,
  `dist_manifest_check.rb`) vs preserved experiment
  (`package_slice.sh`, `slice_dist_name.sh`, `slice_dist_verify.sh`,
  `clean_runtime_smoke.sh`). The dependency gate and layout resolver
  stay shared in `tools/dist_layout.sh` / `inspect_package.sh`.

## Bounded conclusion

Proven: both supported native targets build the versioned candidate
distribution from the actual product server source, with the frozen
contract's identity/manifest/atomicity/safety requirements, negative
controls for the refusal paths, and preserved M0 experiment
reproducibility. Downstream issues consume the explicit tarball +
manifests (#62 binds verification immutably; #63/#64/#65 verify wire
parity/real clients, clean-runtime provenance and measurements on this
artifact). Not verified here: packaged-binary wire matrix, SDK and
Inspector interop (#63), embed/licensing audit (#64), the five
measurement workloads (#65), and any claim outside the MCP 2025-11-25
stdio subset.
