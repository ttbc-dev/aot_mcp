# Experiment result: M3-C immutable candidate verification binding

Status: PASS (macOS arm64 local) / NOT RUN (Linux x86-64 native leg in
this evidence run) — per-leg details in the observation tables below.

Issue: #62 — Bind distribution verification to immutable candidate
artifacts and reject corrupted, substituted, missing or incomplete
evidence (frozen contract
[docs/m3-distribution-contract.md](../m3-distribution-contract.md);
M3 produces candidates only — no tag, release, license adoption or API
freeze).

## Reproduction

- Date: 2026-12-22
- Host (local leg): macOS arm64 (Darwin 25.6.0, arm64-darwin25)
- Source revision: `7f86226f3bbe1ee5d4d70401bd6f2ac6c098c361` (clean
  tree — `package.sh` refuses a dirty tree; the verification manifests
  record this as `artifact_source_git_commit` / `source_git_commit`)
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  Spinel `master-22e95820` (commit
  `22e9582018369e9156ac36a2ccf599dede7916c3`, resolved binary SHA256
  `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`),
  CRuby 4.0.10 / 3.4.13, protocol `2025-11-25`
- Commands:

  ```sh
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make dist
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make dist-inspect
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make dist-smoke
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" REQUIRE=1 make dist-verify
  # re-verify the same archive against its recorded manifest
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" ./tools/dist_verify.sh \
    "$(./tools/dist_name.sh)" \
    --manifest docs/results/2026-12-22-m3-c-verification-binding/verification-manifest.json \
    --out .tmp/dist-verify-recorded --require
  # final evidence join against the expected case inventory
  "$(mise exec ruby@4.0.10 -- which ruby)" tools/dist_evidence.rb \
    --manifest docs/results/2026-12-22-m3-c-verification-binding/verification-manifest.json \
    --inventory docs/results/2026-12-22-m3-c-verification-binding/evidence-inventory.json \
    --report docs/results/2026-12-22-m3-c-verification-binding/verification-manifest.json \
    --out docs/results/2026-12-22-m3-c-verification-binding/evidence-aggregate.json \
    --require
  mise exec ruby@4.0.10 -- make check
  mise exec ruby@3.4.13 -- make check
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" \
    RUBYOPT=--enable-frozen-string-literal ruby tools/product_test.rb
  mise exec ruby@4.0.10 -- make native-test
  ruby test/cruby_only/dist_verify_test.rb
  ruby tools/dist_evidence.rb --self-test
  ruby tools/verify_session.rb --profile product --self-test
  ```

- Artifact: `build/dist/mcp-example-server-0.0.0-darwin-arm64.tar.gz`
  (tarball sha256
  `610ba442b9a522a0156128e21c605b640d80ae5a6872ee0bd88776431c739f61`,
  1,154,504 bytes; extracted binary sha256
  `a23a53d85c1c0f98551a8ed89c621d45d6b047ab61537b7d73c4dc822885fba1`,
  2,758,096 bytes; packaged source tree sha256
  `9fa9352fa32df48bfe416c17ecc3feabf6a4b148a1ca17c5184dd47d4b917b58`).
  The tarball itself is a candidate artifact, not committed (`build/`
  is gitignored); its identity is recorded by the tracked manifests
  below and reproducible via `make dist` from the same commit.

## Observations (macOS arm64, local, source `7f86226`, tree clean)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Product artifact build | versioned name, product-lib binary, strict package manifest.json (schema/pins/source tree), atomic write | `mcp-example-server-0.0.0-darwin-arm64.tar.gz`, build manifest committed | PASS | [dist-build.log](2026-12-22-m3-c-verification-binding/dist-build.log), [package-manifest.json](2026-12-22-m3-c-verification-binding/package-manifest.json) |
| Verification with required mode (`make dist-verify REQUIRE=1`) | package manifest binding (binary/source-tree/platform/version/pins) + before/after integrity; `--require` fails on missing evidence | build-manifest → inspect → clean-smoke → cruby-source all PASS, bound to tarball `610ba442…` / binary `a23a53d8…` / source tree `9fa9352f…`; before/after hashes equal; integrity unchanged; `candidate_manifest: null` (this run did not pass `--manifest`) | PASS | [dist-verify.log](2026-12-22-m3-c-verification-binding/dist-verify.log), [verification-manifest.json](2026-12-22-m3-c-verification-binding/verification-manifest.json) |
| Explicit candidate manifest binding + re-verification | `--manifest` binds tarball/binary/source-tree SHA256, source commit, version, platform and pins and refuses any mismatch; the produced verification manifest is reusable as a candidate manifest | same archive re-verified against `verification-manifest.json` with `--manifest` + `--require`, all checks PASS, `candidate_manifest` recorded with path/sha256; negative controls reject modified tarball, swapped binary and wrong architecture before extraction | PASS | [dist-verify-recorded-manifest.log](2026-12-22-m3-c-verification-binding/dist-verify-recorded-manifest.log), [verification-manifest-recheck.json](2026-12-22-m3-c-verification-binding/verification-manifest-recheck.json), [dist-verify-negative-controls.txt](2026-12-22-m3-c-verification-binding/dist-verify-negative-controls.txt) |
| Final evidence join | all expected cases joined to one candidate identity; missing/cross-candidate evidence rejected | 4 cases joined to tarball `610ba442…`, binary `a23a53d8…`, source `7f86226…`; missing expected case rejected by self-test/controls | PASS | [dist-evidence.log](2026-12-22-m3-c-verification-binding/dist-evidence.log), [evidence-aggregate.json](2026-12-22-m3-c-verification-binding/evidence-aggregate.json), [evidence-inventory.json](2026-12-22-m3-c-verification-binding/evidence-inventory.json) |
| Contents inspection + dependency gate + clean smoke | whitelist, host ABI gate, dependency allowlist, env -i outside-checkout product session | whitelist ok; host ABI gate PASS; Mach-O arm64; libSystem only; product oracle PASS | PASS | [dist-inspect-smoke.log](2026-12-22-m3-c-verification-binding/dist-inspect-smoke.log) |
| Product session oracle M2 semantics | exact ID echo, notification silence, result XOR error, -32601/-32602 channels, product tools/structuredContent; no M0 slice allowance for unknown-tool result | 21/21 product oracle cases PASS (includes unknown tool result `isError:true` rejected, -32602 error frame accepted) | PASS | [product-session-oracle-selftest.txt](2026-12-22-m3-c-verification-binding/product-session-oracle-selftest.txt) |
| Verification negative controls (no toolchain needed) | missing artifact/candidate manifest/package manifest, altered digest, modified tarball, swapped binary, wrong architecture/version, malformed/incomplete/substituted manifests/reports, stale manifest/log/gate report (including cross-check-name leftovers), fake PASS/zero-exit/invalid stdout, NOT RUN vs required mode (flag and `DIST_VERIFY_REQUIRE`), invalid deadline, timeout + orphan cleanup, tarball/binary/source-tree mutation during verification, stale evidence aggregate removal on failed join, composable hook + gate-report join, source-commit authority policy, candidate checks binding, built-in exit 125 stays FAIL, missing packaged binary (no source-tree fallback), TMPDIR extraction cleanup | 44/44 controls behave as contracted | PASS | [dist-verify-negative-controls.txt](2026-12-22-m3-c-verification-binding/dist-verify-negative-controls.txt) |
| Evidence-join self-test | expected case inventory completeness, duplicate/unexpected cases, cross-candidate identity fields, malformed/missing reports, per-check binding, failed/mismatched verification integrity, strict candidate manifest schema, required/optional statuses | 38/38 self-test cases PASS | PASS | [dist-evidence-selftest.txt](2026-12-22-m3-c-verification-binding/dist-evidence-selftest.txt) |
| `make check` CRuby 4.0.10 | all green (includes new `dist_verify_test` + `dist_evidence --self-test` wired in `tools/check.rb`) | all green | PASS | [check-cruby-4.0.10.txt](2026-12-22-m3-c-verification-binding/check-cruby-4.0.10.txt) |
| `make check` CRuby 3.4.13 | all green | all green | PASS | [check-cruby-3.4.13.txt](2026-12-22-m3-c-verification-binding/check-cruby-3.4.13.txt) |
| Product tests under frozen-string-literal oracle | 18/18 PASS (separate language oracle, ADR 0004) | 18/18 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-22-m3-c-verification-binding/check-cruby-4.0.10-frozen-string-literal.txt) |
| Native product tests at pinned Spinel | 18/18 PASS on macOS arm64 | 18/18 PASS (4 cruby_only excluded) | PASS | [native-test.log](2026-12-22-m3-c-verification-binding/native-test.log) |

## Observations (Linux x86-64)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Linux native dist build + verification | same immutable binding on Linux x86-64 | not executed in this local evidence run (no Linux host/runner here); the platform-neutral controls are wired into `make check`, which the PR scaffold CI runs on Linux, and the Linux native leg remains required per the #21 spend policy / #66 gate | NOT RUN | — |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No Linux
native result is claimed from macOS execution.

## Interfaces handed to M3-D/E/F and M3-G

- **Composable gate hooks (`tools/dist_verify.sh --check NAME=COMMAND`,
  repeatable)**: runs after the binding + inspect gates against the SAME
  extracted candidate without rebuilding. CMD runs in an isolated empty
  cwd and receives `DIST_REPO_ROOT`, `DIST_TARBALL`,
  `DIST_TARBALL_SHA256`, `DIST_TARBALL_BYTES`, `DIST_BINARY`,
  `DIST_BINARY_SHA256`, `DIST_BINARY_BYTES`,
  `DIST_SOURCE_TREE_SHA256`, `DIST_SOURCE_GIT_COMMIT`, `DIST_VERSION`,
  `DIST_PLATFORM_SYSTEM`, `DIST_PLATFORM_MACHINE`, `DIST_PINS_FILE`,
  `DIST_CANDIDATE_MANIFEST`, `DIST_OUT_DIR`, `DIST_CHECK_NAME`,
  `DIST_CHECK_DIR`, `DIST_GATE_REPORT`, `DIST_CHECK_DEADLINE` and
  `RUBY`. Exit 0 = PASS, 125 = NOT RUN (external hooks only — built-in
  checks treat 125 as FAIL), 124/TIMEOUT marker = TIMEOUT, any other
  nonzero = FAIL. Every hook is deadline-bounded
  (`DIST_VERIFY_CHECK_DEADLINE`, accepted range 1..3600 seconds,
  default 300s; invalid values exit 2 before side effects) with
  process-group kill and its check record is bound to the candidate
  identity. Required mode can be enabled by `--require` or
  `DIST_VERIFY_REQUIRE=1|yes|true` (Makefile `REQUIRE=1` forwards
  `--require`) and makes any SKIPPED/NOT RUN evidence nonzero.
- **Gate report schema (`ruby-mcp-gate-report/1`, kind `gate`)**:
  candidate identity fields (`artifact.tarball_sha256`,
  `artifact.binary_sha256`, `artifact_source_tree_sha256`,
  `artifact_source_git_commit`, `version`, `platform {system,machine}`,
  `pins {spinel_ref, spinel_commit, cruby_development,
  cruby_minimum_series, protocol_revision}`) plus `gate` and `checks[]`
  records with `name`, `status` and
  `verified_{tarball,binary,source_tree}_sha256` +
  `verified_source_git_commit` (null bindings only for SKIPPED/NOT RUN).
  The verification manifest produced by `dist_verify.sh` is accepted as
  a report directly.
- **Final evidence join (`tools/dist_evidence.rb`)**: joins verification
  manifests and gate reports against one candidate manifest and a
  `ruby-mcp-evidence-inventory/1` expected case list; rejects
  cross-candidate, malformed, substituted, duplicate, unexpected,
  missing or non-PASS required evidence, and verification manifests
  whose `integrity.unchanged` is not true, whose `integrity` block is missing, or
  whose before/after hashes do not match the candidate identity (`--require` also rejects
  missing/non-PASS optional cases) and can write a
  `ruby-mcp-evidence-report/1` aggregate.
- **Manifest schema extension**: verification manifests now also record
  `artifact_source_tree_sha256`, per-check source-tree/source-commit
  bindings, tarball/binary/source-tree before/after integrity hashes
  (rehash after all checks), optional `candidate_manifest`
  reference and `required` mode. Candidate manifests passed with
  `--manifest` must carry the source tree SHA256 and, when `checks[]` is
  present, per-check binding fields matching the candidate identity; the
  historical #61 verification manifests predate those fields and are not
  accepted as complete #62 candidate manifests (preserved unchanged as
  historical evidence). With `--manifest`, the candidate manifest's
  `artifact_source_git_commit` is the source-commit authority (checked
  against the package manifest source commit, source tree SHA256 and
  binary SHA256), so a recorded candidate can be re-verified from a later
  checkout; without `--manifest`, #61's gate requiring package source
  commit == current HEAD is preserved.

## Compatibility and maintenance cost

- `dist_verify.sh` remains backwards compatible for callers that pass
  only the tarball; `--manifest`, `--require` and `--check` are additive
  (the Makefile forwards `DIST_MANIFEST=` and `REQUIRE=1`).
- Package manifests are now validated strictly (required field set,
  exact pins match, internal version/name/target consistency); the
  existing packaging fixture was updated to the full schema. The
  committed #61 package manifest already contains those fields; the
  historical #61 verification manifest, however, lacks the new
  `artifact_source_tree_sha256`, integrity block and per-check source
  bindings, so it is not accepted as a complete #62 candidate manifest
  (historical #61 evidence is preserved unchanged, not retroactively
  rewritten).
- `--out` cleanup now removes this tool's whole `check-*` / `gate-*`
  output namespace regardless of the current `--check` name set, and the
  per-run extraction/scratch tree is created under
  `${TMPDIR:-/tmp}/ruby-mcp-dist-verify.XXXXXX` and removed on exit.
- The product session oracle now enforces the M2 `pc-call-unknown`
  `-32602` error channel and rejects the historical M0 slice allowance
  of an in-band `isError:true` result for an unknown tool. The M0 slice
  profile keeps its historical behavior.
- Each verification now runs every check through a bounded subprocess
  wrapper (`tools/bounded_exec.rb`, shared `BoundedRun` process-group
  cleanup) and extracts into a per-run `mktemp` tree removed on exit.
- A descendant that detaches into a new session/process group escapes
  POSIX process-group cleanup — the recorded `BoundedRun` limit.

## Bounded conclusion

Proven on macOS arm64: M3-B packaging output is verified against an
explicit immutable candidate manifest (tarball, binary, source tree,
source commit, version, platform, pins), every check record carries that
binding, before/after hashes detect mutation during verification,
unbound content is never inspected/executed, checks are deadline-bounded
with orphan cleanup, required mode fails on missing evidence, and
verification/gate reports join against one candidate and expected case
inventory with cross-candidate/incomplete evidence rejected. M2 product
session semantics are preserved and tightened for the product profile.
Not verified here: Linux x86-64 native dist build/verification in this
local run (required CI/#66 leg), M3-D wire/client parity (#63), M3-E
clean-runtime/provenance audit (#64), M3-F measurements (#65), and any
claim outside the MCP 2025-11-25 stdio subset.
