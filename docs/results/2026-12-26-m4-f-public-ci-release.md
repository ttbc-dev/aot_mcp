# Experiment result: M4-F public GitHub Actions CI and artifact-bound release automation

Status: **PASS (macOS arm64 local)** on the CRuby 3.4.13 and 4.0.10
`make check` gates and the private-safe release rehearsal/negative
controls (fabricated two-target candidate fixtures, no toolchain/network,
no publish). Linux x86-64 local `make check` is **NOT RUN** (macOS-only
host); the Linux x86-64 / macOS arm64 matrix is verified by the workflow
configuration controls and the actual standard GitHub-hosted CI legs
(PR CI records the runner-side result separately; no Linux local result
is claimed here). Actual standard GitHub-hosted native runner execution
of the updated workflows is **NOT RUN** for this issue (no workflow
dispatch was used while the repository remains private; M4-G rechecks
public CI after the approved visibility switch). Repository visibility
remains **PRIVATE**, tags and releases remain empty, and no
tag/release/asset/package publication or visibility change occurred.

Issue: #72 — M4-F: Prepare public GitHub Actions CI and artifact-bound
release automation. Dependencies #68 and #69 are closed; tested
implementation tree on `issue-72-agent` based on `origin/main` base
`e2b3963deb39b5f7693f51a565a4d00be147722e` (PR #94 merge). No product
source (`lib/**`, `examples/**`) or product behavior changed.

## Reproduction

- Date: 2026-12-26; host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  `2025-11-25`, CRuby development pin 4.0.10 / supported series 3.4.13,
  Spinel `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`),
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` v1.13.1
  (harness-only), MCP Inspector `2.13.0` (harness-only).
- Active runner architecture verified against the GitHub Runner Images
  label table (`actions/runner-images` README, fetched 2026-12-26):
  `ubuntu-24.04` is x86-64 and `macos-15` is macOS 15 arm64; both
  workflows also assert `uname -s`/`uname -m` on every leg and fail on a
  mismatch.
- Pinned workflow actions (full commit SHAs, reviewed):
  `actions/checkout` `11d5960a326750d5838078e36cf38b85af677262` (v4),
  `ruby/setup-ruby` `c04864c8440636611d91260c6d4f607989d5d39e`
  (v1.351.0), `actions/setup-node`
  `49933ea5288caeca8642d1e84afbd3f7d6820020` (v4),
  `actions/upload-artifact`
  `ea165f8d65b6e75b540449e92b4886f43607fa02` (v4),
  `actions/download-artifact`
  `d3f86a106a0bac45b974a628896c90dbdf5c8093` (v4).
- Deliverables:
  - [.github/workflows/scaffold.yml](../../.github/workflows/scaffold.yml)
    — standard runners (`ubuntu-24.04`, `macos-15`), CRuby matrix
    3.4.13/4.0.10 preserved, #21 push-main/pull_request head-SHA dedup,
    read-only permissions, pinned actions, bounded timeout, no secrets,
    no persisted checkout credentials, no bundler/node cache;
  - [.github/workflows/native.yml](../../.github/workflows/native.yml)
    — standard runners for the two required native targets, #21
    main/manual dispatch policy and docs-only skip preserved, `uname`
    architecture assertions, `leg-identity.json` recording architecture/
    pins/source/artifact digests, pinned actions, bounded timeouts,
    read-only permissions, no secrets, updated two-target artifact names
    for M3 readiness;
  - [.github/workflows/release.yml](../../.github/workflows/release.yml)
    — dispatch-only release pipeline (`preflight` → `build` → `verify`
    → `readiness` → `promote`, then a separate `publish-draft` job with
    `contents: write`, protected `release` environment and explicit
    authorization; default `dry-run`, read-only build/verify/promote,
    pinned actions, bounded timeouts, explicit `bash`/`pipefail` shell
    for tee'd required gates, no PR trigger, no registry publication);
  - [tools/release_build.rb](../../tools/release_build.rb) — exact
    reviewed commit/version/tag validation, actual host architecture
    check, clean/archive/manifest/notice binding, host-path-free
    `build_command` normalization (compiler prefix -> portable basename;
    any remaining host-absolute path fails closed) and candidate manifest
    + checksum output (removes stale outputs on failure);
  - [tools/release_promote.rb](../../tools/release_promote.rb) —
    fail-closed two-target promotion of exact verified archive bytes into
    release staging with `SHA256SUMS`, `release-manifest.json`, approved
    notices and release notes; validates candidate/verification manifests
    before any archive extraction, refuses unsafe arbitrary staging paths
    (only `<repo>/.tmp/` or the system temp root, no symlinked root or
    descendant components), rejects
    missing/wrong platform, mismatched tag/commit, manifest/hash
    substitution, absent/non-PASS/TIMEOUT/failed evidence and notice
    drift; stages notices with flat unique asset names matching GitHub
    release upload basenames;
  - [tools/release_publish.rb](../../tools/release_publish.rb) — publish
    authority gate requiring exact staged `release-draft` bytes, existing
    reviewed tag ref at the exact commit, approved notices and exact
    `authorize-release <tag> <commit>` text; dry-run invokes no `gh`, and
    `--execute` only creates a non-publishing draft release from the
    staged assets;
  - [test/cruby_only/release_automation_test.rb](../../test/cruby_only/release_automation_test.rb)
    — 131 workflow-policy/build/promotion/publish controls;
  - [CONTRIBUTING.md](../../CONTRIBUTING.md), [README.md](../../README.md),
    [docs/roadmap.md](../roadmap.md), [AGENTS.md](../../AGENTS.md) and
    [docs/m4-release-checklist.md](../m4-release-checklist.md) updated
    for the public runner/release policy; living-doc notice pins updated
    in [tools/notice_inventory.rb](../../tools/notice_inventory.rb) and
    the CLI guard added so release tools can share its checker module.
- Exact commands:

```sh
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make check
RUBY="$(mise exec ruby@3.4.13 -- which ruby)" make check
RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.0.10 -- ruby tools/product_test.rb
mise exec ruby@4.0.10 -- ruby test/cruby_only/release_automation_test.rb
gh repo view ttbc-dev/ruby-mcp --json isPrivate,visibility
gh api repos/ttbc-dev/ruby-mcp/tags --paginate
gh api repos/ttbc-dev/ruby-mcp/releases --paginate
```

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Active workflows use standard GitHub-hosted runners for target architectures | `ubuntu-24.04` (x86-64) and `macos-15` (arm64) only; uname assertions on every leg; no active Blacksmith/self-hosted/larger labels | scaffold/native/release validated by workflow test; no Blacksmith references; uname system/machine matrix asserted | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log), [.github/workflows/native.yml](../../.github/workflows/native.yml) |
| CRuby matrix, pin resolution, native tests, artifact verification and #21 policy preserved | CRuby 3.4.13/4.0.10 x both targets; native main+dispatch docs skip, head-SHA dedup; pinned Spinel/sdk/Node toolchain steps intact | 4 scaffold legs preserved; native triggers/matrix/artifact names and verification steps preserved; `leg-identity.json` records architecture/pins/source/candidate digests | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log), [.github/workflows/scaffold.yml](../../.github/workflows/scaffold.yml), [.github/workflows/native.yml](../../.github/workflows/native.yml) |
| Least privilege, pinned actions, bounded timeouts, cache identity, untrusted PR isolation, no public-gate secrets | top-level `contents: read`; all jobs explicit timeout and read permission except draft publish `contents: write`; actions full-SHA pinned; `bundler-cache: false`, no node cache; no `secrets.*`, no `pull_request_target`, no persisted credentials | all workflow assertions pass; publish-draft is the only write job with `environment: release` and explicit `release-draft` + authorization condition | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log), [release.yml](../../.github/workflows/release.yml) |
| Release build/verify/promote separation and exact-commit candidate build | read-only preflight/build/verify/readiness/promote; exact commit/version/tag; approved notices + SHA256SUMS + candidate manifest; `make dist` then M3 suite both targets | release workflow wires `release_build.rb` → `dist_verify.sh --manifest --require` + M3 gates/native tests/evidence join → `m3_readiness_gate.rb` → `release_promote.rb`; dry-run staging contains exact archive bytes, SHA256SUMS, manifest, notices and release notes | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log), [.github/workflows/release.yml](../../.github/workflows/release.yml), [tools/release_promote.rb](../../tools/release_promote.rb) |
| Release build input gates | wrong version/tag/commit, wrong/missing platform, dirty/missing archive, tag ref on another commit, archive missing approved notice and unexpected extra package archive entries outside the canonical product contents whitelist rejected; stale output removed | all controls rejected with named reasons; positive canonical candidate manifest/checksum emitted and bound to pins/commit/archive; extra top-level and bin archive entries rejected by shared archive inspection before extraction | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log) |
| Fail-closed promotion negative controls | wrong/missing platform, mismatched tag/commit, existing tag on wrong commit, manifest/hash substitution (rejected before archive extraction), absent results/checks, TIMEOUT, FAIL, native COMPILE-TIMEOUT, non-PASS readiness, missing archive notice, unexpected package archive entries, verification manifest `source_git_commit` mismatch/drift, extra/unsafe tokens folded into the compiler prefix, embedded single-token host-absolute compiler paths/dot traversal and unsafe arbitrary staging paths all block promotion and remove stale staging; staging manifest and staged evidence metadata have no host paths even from a realistic host-absolute package `compile_command`, while host-absolute paths outside the compiler prefix are refused | all controls behaved as contracted on macOS arm64 local; positive dry-run and release-draft staging passed byte/SHA256SUMS/manifest/flat-asset verification and normalized the `/Users/runner` compiler path to a portable basename in both release manifest and staged verification evidence, with readiness display paths normalized host-free; manifest binding before extraction avoids GNU/BSD tar differences | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log) |
| Publish authority separation | untrusted PR cannot reach publish (dispatch-only workflow, separate write job, protected environment, explicit exact tag/commit authorization); dry-run invokes no `gh`; tampered staging/dry-run staging/missing tag/wrong auth, extra archive entries and malformed staged release-manifest asset entries rejected with a fail-closed diagnostic; `--execute` creates only a draft from exact staged bytes | all negative controls invoked no fake `gh`; positive dry-run invoked none; malformed non-Hash/missing-name assets fail with `release-publish: FAIL - ...asset...` (no NoMethodError/backtrace); valid `--execute` invoked exactly one `gh release create ... --draft --verify-tag` with flat staged asset names matching SHA256SUMS/manifest | PASS | [release-automation-test.log](2026-12-26-m4-f-public-ci-release/release-automation-test.log), [tools/release_publish.rb](../../tools/release_publish.rb) |
| `make check` @ CRuby 4.0.10 (macOS arm64 local) | all legs green including new release automation controls, docs and notice inventory | all green on macOS arm64 local; 131 release automation controls PASS; Linux x86-64 local NOT RUN | PASS (macOS arm64) / NOT RUN (Linux local) | [check-cruby-4.0.10.txt](2026-12-26-m4-f-public-ci-release/check-cruby-4.0.10.txt) |
| `make check` @ CRuby 3.4.13 (macOS arm64 local) | all legs green | all green on macOS arm64 local; 131 release automation controls PASS; Linux x86-64 local NOT RUN | PASS (macOS arm64) / NOT RUN (Linux local) | [check-cruby-3.4.13.txt](2026-12-26-m4-f-public-ci-release/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle (macOS arm64 local) | product tests unchanged and passing | unchanged product source; 21/21 PASS on macOS arm64 local; Linux local NOT RUN | PASS (macOS arm64) / NOT RUN (Linux local) | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-26-m4-f-public-ci-release/check-cruby-4.0.10-frozen-string-literal.txt) |
| Actual standard GitHub-hosted native runner execution of updated workflows | run workflows on GitHub-hosted `ubuntu-24.04` and `macos-15` legs | NOT RUN for #72 — no workflow dispatch/PR checks executed here; configuration and uname/architecture policy validated offline, full native M3 suite wiring preserved from existing workflow; M4-G revalidates public CI after approved visibility switch | NOT RUN | [.github/workflows/native.yml](../../.github/workflows/native.yml), [.github/workflows/release.yml](../../.github/workflows/release.yml) |
| No externally published release/tag/visibility change | repository remains private; zero tags, zero releases, no asset/package publication | GitHub API snapshot: `isPrivate: true`, `visibility: PRIVATE`, `tags: []`, `releases: []`; local worktree has no new tags | PASS | [repo-publication-state.json](2026-12-26-m4-f-public-ci-release/repo-publication-state.json) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No native CI
run result is claimed for #72; existing M3 native evidence remains
historical and changed docs/CI/packaging inputs require #73 candidate
rebuild/reverification before release.

**Revision note (2026-12-26, shadow-review fixes):** candidate and
verification manifest hash/platform/check bindings now run before any
archive extraction (a tampered archive fails by tarball digest even when
GNU tar would reject trailing bytes differently from BSD tar); promotion
refuses arbitrary/unsafe `--staging` paths before deletion and restricts
staging to `<repo>/.tmp/` or the system temp root with no symlinked root
or descendant components; release notices are staged with flat unique
asset names so `SHA256SUMS`/release-manifest asset names match GitHub's
basename upload behavior; and `release.yml` pins `defaults.run.shell:
bash` so tee'd required gates propagate failures (matching `native.yml`)
instead of reaching promotion/publication after a masked failure; and
release build/promote/publish normalize a package manifest's
host-absolute compiler token to a portable basename before writing
candidate/release manifests (including whitespace-containing compiler
prefixes parsed by the server argument marker), fail closed on standalone
`$HOME`/`~` or attached-option host paths and on any other host-absolute
path in `build_command` (including quoted/unbalanced-quote arguments and
host paths embedded in option values such as `-Wl,-rpath,...` /
`-isystem/...`), accept legitimate relative hyphenated/quoted-relative
paths and `$ORIGIN`/relative segment names, and regression-test a realistic
`/Users/runner` compile command so release staging manifests carry no host
paths. Local verification evidence above is explicitly
qualified to the macOS arm64 host; Linux x86-64 execution remains a
separate CI/host result.

**Revision note (2026-12-27, shadow-review round 5 fixes):**
`release_build.rb` now compares the extracted package source-tree digest
against the clean checkout's packaged source closure before emitting a
candidate manifest, closing a fabricated-archive path whose lib/examples
source was rebound only inside the archive's own manifest. `release_build.rb` clears supplied
`--out`/`--checksums-out` at valid option positions before argument
parsing can fail (including unknown-argument/missing-value errors, while
stopping at the first malformed option so later tokens are not deletion
targets), and `release_promote.rb` clears supplied `--staging` at valid
option positions before parse/early required-argument/readiness failures
only after the existing safe-staging root/symlink validation, with
fail-closed named errors if a stale path cannot be removed.
`release_publish.rb` now accepts only archive/notice/release-notes asset
kinds, requires the one `RELEASE_NOTES.md` release-notes asset to agree
with the notes block, and requires the full asset set to equal the
expected archives plus approved notices plus release notes, preventing
crafted extra staging assets from reaching `gh release create`. The
release automation controls now cover all four regressions plus the
round-5 review edge cases (duplicate/unsafe staging ordering, literal
`--out` resolution without tilde expansion, fail-closed stale-removal
failure reporting, malformed-argv scanner boundaries, and exact
asset-kind/set checks, and release-manifest `checksums` block verification; 119 controls total, recorded in the then-updated log).

**Revision note (2026-12-27, shadow-review round 6 fixes):**
`release_promote.rb` and `release_publish.rb` now bind release-draft
`RELEASE_NOTES.md` to the approved repository notes at
`docs/release-notes/<tag>.md` (promotion refuses release-draft notes
differing from that source; publication verifies the manifest
`source_path`/digest/bytes and staged bytes against the checkout source).
Staging now includes the verified candidate/verification/aggregate/
native-report/readiness/inventory evidence bundle as unpublished
`evidence/` files; `release-manifest.json` records their hashes and
`SHA256SUMS` lists every published release asset plus
`release-manifest.json` (the cyclic `checksums` self-block was removed).
`release_publish.rb` revalidates candidate/verification/aggregate/native
evidence with the promotion validator, re-runs the M3 readiness join and
readiness-report binding against staged evidence and the clean checkout,
and rejects tampered/unlisted manifests, stale evidence hashes and
coordinated archive/package-manifest/manifest/checksums substitution
before any `gh` invocation; a further control mutates staged readiness or
aggregate evidence with matching manifest/SHA256SUMS metadata to prove
the M3 readiness join and readiness-report binding are exercised. The
release automation controls now cover these regressions (124 controls
total, recorded in the updated log).

**Revision note (2026-12-27, shadow-review round 7 fixes):**
Every active workflow job/leg now asserts its actual host architecture
with `uname -s`/`uname -m` against the expected system/machine: the
release.yml preflight, readiness, promote and publish-draft Linux x86-64
jobs and native.yml m3-readiness Linux x86-64 job gained the same
assertion step as the matrix legs, and release.yml verify was
standardized on the shared mismatch diagnostic. The workflow policy
control parses each workflow YAML job, validates matrix runner labels
against expected system/machine pairs, and requires uncommented per-job
shell lines for the uname assignments/assertions/diagnostics instead of
file-wide substring matching; each assertion step must be unconditional,
must not set `continue-on-error`, and its system/machine mismatch branch
must contain `exit 1`, with negative fixtures rejecting warning-only,
`continue-on-error: true` and `if: false` variants. `release_promote.run_cli` now also rescues
`ReleaseBuild::Error` and emits the formatted `release-promote: FAIL`
line with exit 1 (no unhandled backtrace), matching release_publish, with
a negative control asserting exit 1, formatted failure text and no
backtrace. The release automation controls then covered these regressions
(125 controls total, recorded in the updated log).

**Revision note (2026-12-27, shadow-review round 8 fixes):**
Staged evidence metadata is now host-path-free: `release_promote.rb`
normalizes each staged `verification-manifest.json`
`build_command` via `ReleaseBuild.portable_build_command`, requiring it
to match the normalized package/candidate build command (otherwise
fail-closed), and normalizes readiness report inventory/artifact display
paths to repo-relative or basename values before staging. The release
manifest records the staged normalized evidence digests, and the
regression control scans every staged `release-manifest.json`/`evidence/`
JSON file for host-absolute path patterns plus asserts staged verification
build commands equal the portable command, and a negative control rejects
both a promotion verification `build_command` normalizing to a different
compiler and a publish-stage verification manifest rewritten back to the
raw host command with matching manifest/SHA256SUMS metadata (126 controls
total, recorded in the updated log).

**Revision note (2026-12-27, shadow-review round 9 fixes):**
`release_build.rb` now treats the pre-marker compiler prefix as exactly one
compiler path: option-like, extra host-absolute or non-path continuation
tokens folded into a whitespace-containing host-absolute prefix (for
example `/Users/runner/bin/spinel -L/Users/runner/lib` or a
relative-prefix host-absolute argument) fail closed instead of silently
normalizing the entire prefix to a bogus basename, while the documented
whitespace-containing host-absolute compiler path remains accepted.
`release_promote.rb` promotion/publish evidence validation now binds each
verification manifest's own `source_git_commit` to the reviewed source
commit before archive extraction, matching the candidate manifest
binding and rejecting mismatched/missing or staged-drifted verification
commits (128 controls total, recorded in the updated log).

**Revision note (2026-12-27, shadow-review round 10 fixes):**
`release_build.rb` now enforces the canonical product archive contents
whitelist mirrored from `tools/inspect_package.sh` before extraction in
the shared `inspect_package_archive` gate used by candidate builds,
promotion and publication revalidation, rejecting unexpected extra
top-level/bin entries while preserving required approved-notice checks
(the fixture package now matches the canonical layout by staging
`README.dist.txt` only as `README.txt`). `portable_build_command` also
rejects single-token compiler prefixes that embed a second host-absolute
path (`=`, `:`, `@`) immediately followed by a path separator (except the
narrow `tools=/bin/<safe basename>` case), embedded drive/UNC/home-prefix
starts or dot/empty/separator-adjacent traversal segments (`:../`, `=./`,
`@../`, `:/home`) instead of
deriving a bogus basename, while delimiter-named legitimate paths
(@scope/bin/spinel, tools=/bin/spinel and similar directory names) remain
accepted. `release_publish.rb` validates staged
release-manifest asset entries as Hash objects with non-empty string
names before verification, and `ReleasePromote.verify_staged_staging`
independently guards asset entry shape so malformed assets fail closed
with `release-publish: FAIL` rather than an unhandled NoMethodError;
negative controls cover extra top-level/bin archive entries, malformed
staged manifest asset entries, and embedded/delimiter-traversal prefix
cases, plus positive delimiter-named host paths including @scope/ and
tools=/bin/spinel (131 controls total,
recorded in the updated log).

## Compatibility and maintenance cost

- Active workflows remain one CRuby scaffold workflow, one pinned-Spelin
  native workflow and one dispatch-only release workflow. Every action
  is pinned by full commit SHA; a future action update requires a
  reviewed pin change (the workflow test fails on tag/branch refs).
  Runner labels are paired with explicit expected architectures and
  `uname` assertions, so a label/architecture drift fails the leg rather
  than mislabeling a result.
- Three release tools add explicit candidate-manifest, promotion and
  publish gates without new runtime dependencies (Ruby standard library
  only) and without product source changes. The promotion/publish
  rehearsal runs from fabricated two-target fixtures in `make check`;
  no toolchain or network is needed for the negative controls.
- `tools/notice_inventory.rb` now guards its CLI entry point with
  `if __FILE__ == $PROGRAM_NAME` so release tools can share the checker
  without side effects; direct CLI behavior and self-test output are
  unchanged. `tools/m3_readiness_gate.rb` guards its `ROOT` constant to
  avoid duplicate-constant warnings when shared.
- Before public release #73 must still: configure required reviewers on
  the `release` environment (and no unprotected write job), dispatch the
  real native/release workflow on the frozen candidate commit after
  visibility, re-run the negative controls/dry-run on the candidate and
  record maintainer approval. No registry publication path exists.

## Bounded conclusion

Proven: active GitHub Actions workflows use standard GitHub-hosted
runners for the actual required architectures, preserve the CRuby
matrix/pins/native tests/artifact verification/#21 dedup policy, enforce
least-privilege permissions, pinned reviewed actions, bounded timeouts,
no public-gate secrets and untrusted-PR isolation; the dispatch-only
release pipeline separates read-only candidate build/verification/
promotion from a gated draft-publish job, fails closed on every required
negative control (wrong/missing platform, mismatched tag/commit,
manifest/hash substitution, absent/timeout/failed evidence, notice drift),
and promotes exact verified bytes with approved notices/checksums/manifest
without rebuilding. Not proven/authorized here: actual standard
GitHub-hosted runner execution of the updated workflows (NOT RUN in this
issue), protected-environment configuration, final candidate
rebuild/reverification, any tag/GitHub release/asset upload, package
registry publication or repository visibility change — those remain #73
maintainer approval gates.
