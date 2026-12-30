# Result: rename ruby-mcp to aot_mcp before the first RubyGems release

Status: **PASS** on CRuby 3.4.13 / 4.0.10 / 4.1.0 and local macOS arm64
native checks; **NOT RUN** locally for Linux x86-64 native (no Linux host
in this environment; CI native workflow is the required Linux leg and is
recorded below/after PR push).

Issue: #124 — comprehensively rename the project, RubyGem/gemspec,
require/entry point, namespace/version and tooling from
`ruby-mcp`/`ruby_mcp`/`RubyMCP` to `aot_mcp`/`AotMCP` before the first
RubyGems release, verify availability/migration/coexistence and record
sanitized evidence while preserving v0.1.0 history and all release gates.

## Reproduction

- Date: 2026-12-30 (UTC). Host: macOS `Darwin 25.6.0 arm64` (macOS 26
  local host observation; published release artifacts are not claimed
  from this local archive).
- Base: `origin/main` `2622180` (merged #104/PR #107); implementation
  commits `f3c278d`, `7f59ff9`, `55a60f7`, `789e1eb`, `48b2253`, `dd3daf5`,
  `d7a9fb5`; final gem evidence source commit
  `d7a9fb5d23f263d05051aae074c6318636274626`.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby 3.4.13/4.0.10/4.1.0 supported (4.1.0 development pin + separate
  frozen-string-literal oracle), pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`; CRuby
  4.0.10 build host unchanged), protocol revision `2025-11-25`, pinned
  ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1),
  MCP Inspector 2.13.0 (harness-only).
- Read-only availability evidence:
  [availability.txt](2026-12-30-aot-mcp-rename/availability.txt)
  (RubyGems API/search and GitHub API/repo-list responses recorded
  2026-12-30; no placeholder claim/credential/publication created).
- Additional evidence files are under
  [`2026-12-30-aot-mcp-rename/`](2026-12-30-aot-mcp-rename/): availability,
  check logs, frozen oracle, native/dist logs, gem build/manifest/install
  reports/staging/refusal log, public-surface audit summary.

### Exact commands (representative)

```sh
# Availability (read-only; output in availability.txt)
curl -sS -o /dev/null -w '%{http_code}' https://rubygems.org/api/v1/gems/aot_mcp.json
curl -sS 'https://rubygems.org/api/v1/search.json?query=aot_mcp'
gh api repos/ttbc-dev/aot_mcp

# CRuby checks (each supported series)
mise exec ruby@3.4.13 -- ruby tools/check.rb
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@4.1.0  -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.1.0 -- ruby tools/product_test.rb

# Native (pinned Spinel, macOS arm64 local)
mise exec ruby@4.1.0 -- make native-smoke native-probes native-test REQUIRE=1
mise exec ruby@4.1.0 -- make server-test wire-test sdk-smoke
mise exec ruby@4.1.0 -- make dist dist-inspect dist-verify
mise exec ruby@4.1.0 -- make dist-clean-runtime REQUIRE=1
DIST_WIRE_RUBIES="3.4.13=...;4.0.10=...;4.1.0=..." MCP_SDK_LIB=~/.local/src/ruby-sdk/lib \
  mise exec ruby@4.1.0 -- make dist-wire-parity REQUIRE=1

# Gem build/verify/install/stage (clean checkout; no tag/release/publication)
make gem
make gem-verify
for v in 3.4.13 4.0.10 4.1.0; do
  ruby tools/gem_install_test.rb --gem build/gems/aot_mcp-0.1.1.gem --repo . \
    --version 0.1.1 --ruby <ruby> --sdk-lib ~/.local/src/ruby-sdk/lib \
    --out install-report-cruby-$v.json
done
ruby tools/gem_release.rb stage --repo . --gem build/gems/aot_mcp-0.1.1.gem \
  --manifest build/gems/aot_mcp-0.1.1.manifest.json --version 0.1.1 \
  --tag v0.1.1 --source-commit <d7a9fb5> \
  --install-report install-report-cruby-3.4.13.json \
  --install-report install-report-cruby-4.0.10.json \
  --install-report install-report-cruby-4.1.0.json --out .tmp/aot-gem-staging
ruby tools/gem_release.rb publish --staging .tmp/aot-gem-staging --repo . \
  --version 0.1.1 --tag v0.1.1 --source-commit <d7a9fb5> \
  --authorization "authorize-rubygems v0.1.1 <d7a9fb5>"   # dry-run; refuses absent tag
```

## Availability and collision evidence

- RubyGems API `GET /api/v1/gems/{aot_mcp,aot-mcp,aotmcp,AotMCP}.json`
  returned HTTP 404 for all four exact/confusing-variant names; search
  API queries `aot_mcp`, `aot mcp` and `aotmcp` returned `[]`.
- GitHub `ttbc-dev/aot_mcp` returned HTTP 404 and is absent from the
  `ttbc-dev` repository list. The intended destination is available.
- Existing unrelated `ruby_mcp` gem is HTTP 200 (version 0.1.0, author
  Niklas Häusele); its `lib/ruby_mcp.rb` defines `module RubyMCP`. This
  confirms the load-path/namespace collision the rename avoids and why
  no `RubyMCP` alias/`ruby_mcp` shim is shipped.
- Fail-closed rule recorded in [ADR 0008](../decisions/0008-rename-to-aot-mcp.md):
  no placeholder gem/name claim, credential, replacement repository or
  publication was created; any future unavailability/conflict blocks the
  rename/release rather than being silently worked around.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Availability checks (read-only) | `aot_mcp` and confusing variants absent on RubyGems; `ttbc-dev/aot_mcp` unoccupied; unrelated `ruby_mcp` collision confirmed | API/search 404/`[]` for aot variants; GitHub 404/not listed; unrelated `ruby_mcp` 200 + `module RubyMCP` | PASS | [availability.txt](2026-12-30-aot-mcp-rename/availability.txt) |
| Source identity/isolation and coexistence test | `lib/aot_mcp.rb`, `aot_mcp.gemspec`, `AotMCP::VERSION`, no `RubyMCP`/`ruby_mcp` shim/files; coexists with unrelated `ruby_mcp` load path | `test/cruby_only/aot_mcp_isolation_test.rb` PASS in every check | PASS | [check-cruby-4.1.0.txt](2026-12-30-aot-mcp-rename/check-cruby-4.1.0.txt) |
| CRuby 3.4.13 / 4.0.10 / 4.1.0 `tools/check.rb` | All green (syntax, product tests, probes, pins, gemspec, package/release/license/public-surface/docs controls) | `check: all green` on all 3 series | PASS | [3.4.13](2026-12-30-aot-mcp-rename/check-cruby-3.4.13.txt), [4.0.10](2026-12-30-aot-mcp-rename/check-cruby-4.0.10.txt), [4.1.0](2026-12-30-aot-mcp-rename/check-cruby-4.1.0.txt) |
| Frozen-string-literal oracle (CRuby 4.1.0) | 21 product tests PASS | 21 PASS / 0 FAIL | PASS | [frozen-oracle-4.1.0.log](2026-12-30-aot-mcp-rename/frozen-oracle-4.1.0.log) |
| Native macOS arm64 build + product/wire parity (pinned Spinel) | probes/smoke/native tests/server/wire/dists/sdk PASS; clean-runtime and wire parity required gates PASS | native smoke PASS, probes 6/6 PASS, native product tests 21/21 PASS, server driver 9/9 PASS, wire driver 13/13 PASS, SDK client CRuby+native PASS; `dist`, `dist-inspect`, `dist-verify`, `dist-clean-runtime REQUIRE=1`, `dist-wire-parity REQUIRE=1` PASS | PASS | [native logs](2026-12-30-aot-mcp-rename/native-test-darwin-arm64.log), [wire](2026-12-30-aot-mcp-rename/wire-test-darwin-arm64.log), [sdk](2026-12-30-aot-mcp-rename/sdk-smoke-darwin-arm64.log), [dist-verify](2026-12-30-aot-mcp-rename/dist-verify-darwin-arm64.log), [wire-parity](2026-12-30-aot-mcp-rename/dist-wire-parity-darwin-arm64.log) |
| Native Linux x86-64 build/product/wire parity | Required CI target | No Linux host in this environment; **NOT RUN locally** (not claimed PASS; CI `native.yml` Linux leg remains required) | NOT RUN | — (CI run pending/recorded below) |
| Gem build/verify exact identity | `aot_mcp-0.1.1.gem`, exact allowlist 32 files, metadata/notice/public-surface valid; no old files | Final verified/staged candidate `aot_mcp-0.1.1.gem`, 96,256 bytes, sha256 `39d5d620e79bcf4d595848e8fdc29395b1018eb9dbfec31bb5e0c27716db7ee6`, 32 files; manifest schema `aot_mcp-gem-manifest/1`; source commit `d7a9fb5…`; tree sha `46d1534f…`; allowlist sha `09836537…` (final verified/staged stable artifact; `gem-verify.log` and `gem-build.log` record the same final build+verify invocation, `gem-stage.log` binds it) | PASS | [manifest](2026-12-30-aot-mcp-rename/gem-manifest.json), [final build+verify](2026-12-30-aot-mcp-rename/gem-verify.log), [stage](2026-12-30-aot-mcp-rename/gem-stage.log) |
| Isolated gem install / wire / real client / Bundler / coexistence (3.4.13, 4.0.10, 4.1.0) | All 15 checks PASS per series, including no old namespace/require/files and unrelated `ruby_mcp` coexistence | 15/15 PASS on each series (isolated install, require/namespace, no `RubyMCP`, old `require "ruby_mcp"` LoadError, no old package files, installed metadata, coexistence check, minimal stdio server, wire oracle, pinned real SDK client, uninstall/require-fail/reinstall, offline Bundler index/install/require) | PASS | [3.4.13](2026-12-30-aot-mcp-rename/install-cruby-3.4.13.log), [4.0.10](2026-12-30-aot-mcp-rename/install-cruby-4.0.10.log), [4.1.0](2026-12-30-aot-mcp-rename/install-cruby-4.1.0.log), [reports](2026-12-30-aot-mcp-rename/install-report-cruby-4.1.0.json) |
| RubyGems release staging + publication gate | Exact staged gem/reports/checksums bound to source commit; no upload; absent tag refuses publication | `gem-stage: PASS` with exact sha above and 3 install reports; dry-run correctly fails closed `tag v0.1.1 is absent` and performs no upload | PASS (staging), expected refusal | [stage](2026-12-30-aot-mcp-rename/gem-stage.log), [release manifest](2026-12-30-aot-mcp-rename/gem-release-manifest.json), [refusal](2026-12-30-aot-mcp-rename/gem-publish-refusal-no-tag.log) |
| Packaging/release negative controls, license/notice and public-surface audits | All check self-tests PASS; no relaxed gates; public-surface audit security findings NONE | PASS in `tools/check.rb` (gem packaging/release/release automation negative controls, notice inventory, public-surface audit, docs commands, scaffold matrix, spinel compat); public-surface audit run recorded | PASS | [check logs](2026-12-30-aot-mcp-rename/check-cruby-4.1.0.txt), [public audit](2026-12-30-aot-mcp-rename/public-surface-audit.txt) |
| Historical v0.1.0/evidence preservation | v0.1.0 release notes + publication record unchanged; old pre-rename evidence/ADR identifiers retained; no history rewrite | `gem_packaging_test` frozen-hash check PASS; historical #104 evidence files verified against pinned SHA256 immutability constants; old docs/results untouched; new schemas/new evidence separate | PASS | [check log](2026-12-30-aot-mcp-rename/check-cruby-4.1.0.txt) |

## Rename and migration summary

- New identity: repository destination `ttbc-dev/aot_mcp`; RubyGem and
  gemspec `aot_mcp` / `aot_mcp.gemspec`; entry point `lib/aot_mcp.rb`
  with `require "aot_mcp"`; namespace `AotMCP`, version `AotMCP::VERSION`
  (`0.1.1`); positioning "An AOT-first MCP library for Ruby".
- Updated: source layout/module/constants/requires, gemspec metadata and
  URIs, test fixtures/examples, package allowlist, Makefile/CLI/build
  tooling, generated manifest/schema identifiers (`aot_mcp-*`), release/
  packaging workflows (`aot_mcp-<version>.gem`, canonical metadata,
  Trusted Publisher repo-identity fail-closed check), SHA256SUMS/install
  reports, README/API reference/installation/CHANGELOG/v0.1.1 notes/
  roadmap/security/support links/licensing/provenance/notices.
- No `RubyMCP` alias or `ruby_mcp` require shim; unrelated `ruby_mcp`
  gem is not imported/bundled and is not a runtime dependency.
- MCP wire behavior preserved: protocol `2025-11-25`, JSON-RPC methods,
  error codes, schema validation/bounds and tool behavior unchanged;
  example server identity strings changed to `aot_mcp-example` /
  `aot_mcp-quickstart`. Generic native artifact names
  (`mcp-example-server-*`, `bin/mcp-example-server`) stay unchanged.
- v0.1.0 source/API migration documented in
  [docs/installation.md](../installation.md#migration-from-the-v010-source-api),
  [docs/api-reference.md](../api-reference.md#migration-from-v010-names)
  and [docs/release-notes/v0.1.1.md](../release-notes/v0.1.1.md#breaking-changes-and-migration).
- Historical v0.1.0 edition/evidence keeps original `ruby-mcp`/`RubyMCP`
  identifiers and immutable release/tag/commit references; prior
  `docs/results/**` and old ADRs are not rewritten.

### Exact artifact identity (local candidate verification; not publication)

- Gem: `aot_mcp-0.1.1.gem`, 96,256 bytes, SHA256
  `39d5d620e79bcf4d595848e8fdc29395b1018eb9dbfec31bb5e0c27716db7ee6`
  (final verified/staged build from clean source commit `d7a9fb5`;
  each `gem build` creates a new timestamped archive, so this exact
  digest is the built/staged artifact, not a claim of reproducible-build
  byte identity). `gem-build.log` and `gem-verify.log` record this same
  final build/verify invocation; `gem-manifest.json`,
  `gem-release-manifest.json` and `gem-stage.log` bind it; no artifact
  was published or replaced.
- Gem manifest schema `aot_mcp-gem-manifest/1`; source commit
  `d7a9fb5d23f263d05051aae074c6318636274626`; source tree SHA256
  `46d1534f4dd7be37d1f978b1fd6ee4bdc064e9d2576794aa1bf2bc8e983638da`;
  allowlist SHA256 `09836537641a734b0abf4c01dc20db4aec386b565e25597487f978eee8752a26`.
- Local candidate staging manifest schema
  `aot_mcp-gem-release-manifest/1`, required Ruby patches
  3.4.13/4.0.10/4.1.0, required checks 15 (includes
  `unrelated_ruby_mcp_coexistence`); no tag/release/upload created.

## Operator-owned repository rename and infrastructure inventory

The developer-agent PR does not mutate live GitHub/RubyGems settings.
The exact execution plan and operator-owned change list are recorded in
[ADR 0008](../decisions/0008-rename-to-aot-mcp.md). Sanitized read-only
inventory (2026-12-30; no internal endpoint or credential reproduced):

| Surface | Current observed state | Operator-owned action / verification |
| --- | --- | --- |
| Live repository name | `ttbc-dev/ruby-mcp`, public, default `main`, Issues enabled, Discussions/wiki disabled, no fork/archive | Maintainer authorization, then in-place rename to `ttbc-dev/aot_mcp`; preserve id/issues/PRs/milestones/tags; no replacement repo or history rewrite |
| Protected `release` environment | Exists; required_reviewers + deployment branch policy (`custom_branch_policies=true`, `main` only); no environment secrets | Re-verify with `tools/release_environment_gate.rb --repository ttbc-dev/aot_mcp --environment release --branch main --reviewer shimpeiws` after rename |
| Branch protection/rulesets | Rulesets `[]`; `main` branch protection API returns 404 (not protected) | Preserve or record explicit maintainer decision; verify post-rename status; no silent change in this PR |
| Actions permissions | Actions enabled, `allowed_actions: all`, `sha_pinning_required: false` | Verify unchanged after rename; workflow pins/least privilege stay in code review |
| Repository webhook | One active hook, `pull_request` event, receiver config includes URL/secret (withheld from public evidence) | Operator owns receiver update/verification: new repo path recognized, same-repo fail-closed/shadow-review allowlist policy verified; do not expose endpoint/secret |
| Hermes/coding-worker shadow-review automation | No `ruby-mcp`/`ruby_mcp` references found in inspected local config/worktree directories (`~/.config/coding-worker`, `~/.config/workloop-cli`, checked worktrees) | External/operator-owned configs must be re-inventoried/verified by operator; same-repo policy allowlist must include `ttbc-dev/aot_mcp` or explicitly fail closed before publication |
| Org profile README | `ttbc-dev/.github` `profile/README.md` links/labels `ruby-mcp` (`ttbc-dev/ruby-mcp`) | Owner-approved follow-up edit to `aot_mcp` title/links; not changed from this repo (no broad cross-repo change) |
| RubyGems Trusted Publisher / OIDC | Not configured/claimed here; no credentials inspected/created | Bind canonical owner `ttbc-dev`, repo `aot_mcp`, workflow `.github/workflows/rubygems.yml`, environment `release` (pending publisher for first upload with account ID as needed) before first publish; MFA/ownership still maintainer approval gated |
| Workflow inputs/URLs/automation | Code PR updates workflow inputs/filenames/identities and `spinel-compatibility.yml` source URL to `github.repository`; `rubygems.yml publish-gem` now fails closed unless `GITHUB_REPOSITORY == ttbc-dev/aot_mcp` | Operator verifies dispatch/inputs, branch policies, schedules/caches and automation after live rename; old run URLs remain historical |
| Canonical/old URLs, clone/fetch, issues/PRs, v0.1.0 assets | Current canonical URL is `ttbc-dev/ruby-mcp`; v0.1.0 tag/assets remain immutable | After rename verify `ttbc-dev/aot_mcp` URLs, GitHub-available old URL redirects, clone/fetch, Issues/PRs/milestones, v0.1.0 tag/release/assets digests; do not assume redirects for OIDC/webhooks/external consumers |

## Downstream consumers

- **`ttbc-dev/dan`**: audited read-only (references in optional MCP
  adapter/tests, `docs/pins/ruby-mcp.json`, `docs/pins/ruby-4.1-verification.json`,
  upstream-compat lane, THIRD_PARTY/NOTICE/docs and fixtures). Under the
  issue #124 downstream-consumer coordination instruction (which
  explicitly permits creating/linking a Dan migration issue), a migration
  issue [ttbc-dev/dan#98](https://github.com/ttbc-dev/dan/issues/98) was
  created after checking existing issues (only closed #22 overlapped)
  covering require/namespace, pinned source dependency
  (`RUBY_MCP_LIB`/pin file), canonical URL, optional MCP stdio
  re-verification on supported CRuby series, clean
  missing-optional-dependency behavior and no implicit unrelated
  `ruby_mcp` import. This is an issue-only coordination exception; Dan
  source, pins, branches, releases and previously released assets were
  not modified, and Dan native MCP support is not claimed. All other
  reference repositories remain read-only under `AGENTS.md`.
- **`ttbc-dev/.github`**: profile README references `ruby-mcp` (3 lines
  around the project entry); owner-approved link/text update recorded
  above.
- **Other external references**: repository Issues/PRs, external
  consumers, caches/artifacts and automation configs are not all
  exhaustively controllable from this checkout; unresolved external
  references remain operator/downstream-owned and must be audited before
  rename/publication. No other TTBC repository content was modified (only
  the explicitly requested downstream Dan migration issue was created).

## Bounded conclusion and residual limitations

Proven on this host: the renamed source/gem/namespace is exact and free
of old package files/namespace/shim; an unrelated `ruby_mcp` load path
coexists safely; all CRuby 3.4.13/4.0.10/4.1.0 checks and the
frozen-string-literal oracle pass; local macOS arm64 pinned-Spinel
native build/tests/server/wire/SDK/dist/clean-runtime/wire-parity pass;
gem packaging/install/real-client/Bundler/staging and negative controls
pass; license/notice and public-surface controls pass; historical v0.1.0
records and old evidence are unchanged.

Remaining limitations/blockers (not claimed PASS):

- **Linux x86-64 native** build/product/wire parity is **NOT RUN
  locally** (no Linux host); CI `native.yml` must run on
  `ubuntu-24.04` and be recorded before v0.1.1 Candidate Freeze.
- **CI run URLs**: PR CI run IDs/URLs are recorded after PR push; see
  the final PR/comment update and section below.
- **Live GitHub rename, webhook/Hermes/coding-worker same-repo policy,
  branch/ruleset/environment verification, org profile edit and
  RubyGems Trusted Publisher configuration** are operator/maintainer
  owned and not executed here; absent verified rename/settings => remain
  BLOCKED for v0.1.1 publication.
- No RubyGems name claim/credential/publication, tag creation, GitHub
  Release or external announcement occurred; final v0.1.1 candidate
  artifact generation and publication approval remain under #104.

## Review convergence

- v0.1.1 rename policy exception: CHANGELOG, docs/api-reference.md,
  docs/m4-release-contract.md and v0.1.1 release notes now explicitly
  record the issue #124 maintainer-approved exception for the v0.1.1
  patch-release breaking name/require/namespace change while preserving
  all other behavior.
- Rename evidence snapshot binding: `gem_packaging_test.rb` verifies
  `gem-manifest.json`/`gem-release-manifest.json` against their pinned
  SHA256 digests and internal identity bindings (fail closed even if the
  recorded commit object is absent in a shallow/tarball checkout), and
  when the recorded commit snapshot is available also validates its
  allowlist/file hashes, source-tree digest and pins — not live checkout
  files, so future valid edits or version/pin bumps cannot break it;
  release manifest, install reports, staging checksums and check logs are
  cross-validated to the same recorded identity (check logs are pinned by
  SHA256 as immutable committed local macOS arm64 snapshot bytes — not a
  claim of cross-platform byte identity — and checked for exact CRuby
  version, isolation/packaging/release self-tests, doc links and green
  status).
- Active evidence-case inventory: the current-schema copy
  [evidence-inventory.json](2026-12-30-aot-mcp-rename/evidence-inventory.json)
  (`aot_mcp-evidence-inventory/1`, same 74 required cases) is used by
  `native.yml`, `release.yml`, `tools/release_promote.rb` default and
  `make m3-readiness`; the historical
  `docs/results/2026-12-30-ruby-41-support/evidence-inventory.json`
  (`ruby-mcp-evidence-inventory/1`) remains untouched and is no longer
  passed to current-schema tools. The rename evidence test verifies the
  recorded snapshot hashes/allowlist/tree/pins of `gem-manifest.json` and
  `gem-release-manifest.json` (with pinned manifest digests fail-closed
  when git history is shallow) rather than live checkout files. Later
  documentation/review commits update active-doc links and checks without
  replacing the recorded snapshot artifact; the final v0.1.1 candidate is
  rebuilt/re-frozen under #104.

- Later PR review fixes: active user-facing doc links use the currently
  live repository URL while canonical post-rename destinations remain
  `aot_mcp`; rename evidence check logs are pinned by SHA256 plus exact
  CRuby version/self-test/doc/green markers (immutable committed snapshot
  bytes, not cross-platform byte reproducibility); Bundler
  source-checkout guard rejects repo root/lib (including symlink
  realpath) while allowing vendored/temp paths; historical #104
  packaging evidence pins every file in its directory; `make
  m3-readiness` requires an explicit current-schema `M3_READINESS_DIR`
  instead of mixing historical pre-rename evidence with the new
  inventory; the Dan migration issue is documented as the explicit
  issue-only coordination exception under #124.
- External manifest cross-check review (pi packet-only reviewer, 2026-12-30):
  no findings.
- PR shadow review findings on `7f59ff9` (4 open) were addressed in
  `55a60f7` and the refreshed evidence/check commit:
  1. v0.1.1 notes/README now mark the pre-rename #104 approval package
     draft/evidence as historical/superseded and require re-binding under
     #104 for `aot_mcp`.
  2. README/installation distinguish the pending operator-owned live
     GitHub rename from the renamed source tree/canonical destination and
     use the current live clone URL until it executes.
  3. Final gem build evidence now consistently records the final
     verified/staged artifact (`39d5d620e79bcf4d595848e8fdc29395b1018eb9dbfec31bb5e0c27716db7ee6`,
     96,256 bytes) in build, verify, manifest, staging and install
     reports.
  4. Historical #104 evidence is checked against pinned SHA256
     immutability constants, and the rename evidence manifest/release
     manifest are validated against their pinned digests and recorded
     source commit snapshot (allowlist/file hashes, source-tree digest
     and pins; fail-closed even when git history is shallow), not live
     checkout files.
- The initial PR macOS CI failure was a false positive in the new
  installed-gem checks when `TMPDIR` lived under the PR workspace path
  containing `ruby-mcp`; checks now compare repository-relative/
  repository-`lib` prefixes instead of raw path substrings, and each
  series passes.

## CI and follow-up references

- PR/branch: `issue-124-agent` (PR #125); implementation commits
  `f3c278d`, `7f59ff9`, `55a60f7`, `789e1eb`, `48b2253`, `dd3daf5`,
  `d7a9fb5`, `d05d2a2`, `43c8bdd`.
- PR Scaffold CI run
  [52789557145](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52789557145)
  at `43c8bdd` **PASS**: Linux CRuby 3.4.13 / 4.0.10 / 4.1.0, macOS
  consolidated matrix (3.4.13 / 4.0.10 / 4.1.0), and `scaffold-required`
  all PASS. Earlier PR Scaffold run
  [52772320698](https://github.com/ttbc-dev/ruby-mcp/actions/runs/52772320698)
  at `789e1eb` was also PASS. PR-triggered CI is the CRuby Scaffold
  matrix; the pinned-Spinel `native.yml` workflow is
  main-push/workflow_dispatch-only and is not triggered by this PR, so
  **Linux x86-64 native remains NOT RUN for this PR/workspace** and must
  be executed/recorded under the required post-merge/freeze gate. Local
  macOS arm64 native evidence is recorded above.
- Downstream migration issue: https://github.com/ttbc-dev/dan/issues/98
- Rename decision/execution plan: [ADR 0008](../decisions/0008-rename-to-aot-mcp.md)
