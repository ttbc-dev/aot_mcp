# Result: v0.2.0 release preparation, preflight and maintainer decision record

Status: **PASS** for release preparation and local verification; the strict
read-only release candidate (`release-candidate.yml` `mode=dry-run`) and
Gate 1 approval package verification are **NOT RUN** in this record — they
are executed after the release preparation PR merges on trusted `main` and
recorded in release tracking issue #154.

Issue: #154 (v0.2.0 release preparation and Gate 1 verification); maintainer
decision record in issue #120 (2027-01-02 comment) and tracking issue #154.

## Reproduction

- Date/time: 2027-01-02 (UTC). Local host: macOS arm64 (Darwin 25.6.0,
  non-target development host); required target verification comes from
  standard GitHub-hosted `ubuntu-24.04` x86-64 and `macos-15` arm64
  runners in the release-candidate workflow (recorded in #154).
- Preflight base: `origin/main` at
  `2699dc99693d56fa6d9cafce2d7611a04b99dc5a` (merge of benchmark PR #140
  after #120 integration merge `aeb2380aa61a7971b34565bb53bff6c80249c371`).
  The independent v0.1.1 benchmark investigation (#139/#140) is excluded
  from the v0.2.0 release conditions; no old run is used as evidence for
  the release source commit.
- Toolchain pins (unchanged, [docs/pins/toolchain.json](../pins/toolchain.json)):
  CRuby development/primary `4.1.0`; required compatibility series
  `3.4.13` / `4.0.10` / `4.1.0`; frozen-string-literal semantic oracle
  `4.1.0` with retained `4.0.10` comparison; pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`, CRuby
  `4.0.10` build host); protocol `2025-11-25`; harness-only ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` and MCP Inspector `2.13.0`.
- Release preparation inputs: [CHANGELOG.md](../../CHANGELOG.md),
  [README.md](../../README.md),
  [docs/release-notes/v0.2.0.md](../release-notes/v0.2.0.md),
  [docs/installation.md](../installation.md),
  [docs/api-reference.md](../api-reference.md),
  ADR 0006/0009/0010/0011/0012, [docs/roadmap.md](../roadmap.md),
  [docs/m4-release-contract.md](../m4-release-contract.md),
  [docs/m4-release-checklist.md](../m4-release-checklist.md),
  `lib/aot_mcp/version.rb` (`0.2.0`), `test/smoke_test.rb` and the
  notice digest pins in [tools/notice_inventory.rb](../../tools/notice_inventory.rb).
- Input/fixture provenance: all changes are repository-authored
  documentation/metadata/hash-pin updates and the single version constant;
  no third-party code/fixtures were added and no golden file was
  regenerated. Historical v0.1.0/v0.1.1 release notes, tags, evidence and
  artifacts are unchanged.

Representative local commands:

```sh
R34=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby
R40=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
R41=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby

RUBY="$R34" "$R34" tools/check.rb
RUBY="$R40" "$R40" tools/check.rb
RUBY="$R41" "$R41" tools/check.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$R41" "$R41" tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal RUBY="$R40" "$R40" tools/product_test.rb

"$R41" tools/notice_inventory.rb
"$R41" test/cruby_only/docs_commands_test.rb
"$R41" test/cruby_only/gem_packaging_test.rb

SPINEL="$HOME/.local/spinel-master-22e95820/bin/spinel"
make native-smoke RUBY="$R41" SPINEL="$SPINEL"
make native-probes RUBY="$R41" SPINEL="$SPINEL"

ruby tools/release_environment_gate.rb --repository ttbc-dev/aot_mcp \
  --environment release --branch main --reviewer shimpeiws
```

Read-only GitHub preflight checks:

```sh
git fetch origin --prune && git rev-parse origin/main
gh issue list --repo ttbc-dev/aot_mcp --milestone 7 --state all --limit 100 \
  --json number,title,state,closedAt
gh api repos/ttbc-dev/aot_mcp/tags
gh release list --repo ttbc-dev/aot_mcp
curl -sS https://rubygems.org/api/v1/versions/aot_mcp.json
gh api repos/ttbc-dev/aot_mcp/environments/release/deployment-branch-policies
gh api repos/ttbc-dev/aot_mcp/private-vulnerability-reporting
```

## Maintainer decisions record (2027-01-02; product-spec approval only)

The maintainer decisions were recorded as a **new approval record** without
rewriting prior verification results:

- [Issue #120 comment](https://github.com/ttbc-dev/aot_mcp/issues/120#issuecomment-8294683889)
  (new approval record) and release tracking issue #154.
- Related ADR approval-status records updated in this release preparation
  PR: ADR 0006, ADR 0009, ADR 0010, ADR 0011 and ADR 0012; release notes,
  CHANGELOG, README, installation/support notes and roadmap carry matching
  records.

Approved product-specification decisions:

1. Public API: v0.2.0 implemented and verified Public API, compatibility
   policy and migration notes (#114–#120 + related ADR contracts).
2. JSON Schema expansion: #113 / ADR 0011 bounded non-regexp expansion is
   not part of v0.2.0 and is deferred beyond v0.2.0 to v0.3.0 or later;
   bounded M1/v0.1 subset unchanged; `pattern`/`patternProperties` NO-GO
   maintained.
3. Remaining limitations: default synchronous execution, opt-in bounded
   execution, cooperative cancellation and deadline semantics, no forced
   handler interruption, explicit protocol and content bounds,
   Resources/Prompts/Completion not implemented, and MCP 2025-11-25 stdio
   tools server scope.

This is not pre-approval of a release candidate, tag, GitHub Release,
RubyGems publication or any Gate 1/Gate 2 action.

## Observations

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN.

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Preflight: Milestone #7 required issues | All v0.2.0 issues closed | 11/11 closed (#111–#120, #126); no open blocking issue | PASS | GitHub Milestone #7 API / #154 |
| Preflight: tag/release/RubyGems conflicts | No `v0.2.0` tag, release or gem version | Tags `v0.1.0`, `v0.1.1` only; releases `v0.1.0`, `v0.1.1` only; RubyGems versions only `0.1.1` | PASS | GitHub tags/releases API; RubyGems versions API |
| Preflight: protected release environment | Public repo; required reviewer `shimpeiws`; no admin bypass; branch policy `main` only; wait timer 0 | `release-environment-gate: PASS (repository public, environment release protected, branch policy main)` | PASS | [tools/release_environment_gate.rb](../../tools/release_environment_gate.rb), [docs/release-candidate.md](../release-candidate.md) |
| Preflight: vulnerability reporting | Enabled | `{"enabled":true}` | PASS | GitHub private-vulnerability-reporting API |
| Preflight: Trusted Publisher identity | Canonical `ttbc-dev/aot_mcp` / `rubygems.yml` / `release`, no migration needed | Canonical identity retained in workflow; v0.1.1 OIDC publication already succeeded with owner account `260603`; authenticated RubyGems UI re-read not performed | PASS (workflow/publication evidence); UI re-read NOT RUN | [rubygems.yml](../../.github/workflows/rubygems.yml), [results/2026-12-31-v0.1.1-publication.md](2026-12-31-v0.1.1-publication.md) |
| Version constant and smoke expectation | `AotMCP::VERSION` = `0.2.0`; smoke expects `0.2.0` | Updated; `gem-verify`/gemspec consistency checks pass | PASS | [lib/aot_mcp/version.rb](../../lib/aot_mcp/version.rb), [test/smoke_test.rb](../../test/smoke_test.rb), [aot_mcp.gemspec](../../aot_mcp.gemspec) |
| CRuby 3.4.13 full check | syntax, smoke, probes, 29 product tests, pins, gemspec, tool self-tests, public API consumption, doc links all green | `check: all green`, exit 0 | PASS | [tools/check.rb](../../tools/check.rb) |
| CRuby 4.0.10 full check | same full check | `check: all green`, exit 0 | PASS | [tools/check.rb](../../tools/check.rb) |
| CRuby 4.1.0 full check (primary runtime) | same full check | `check: all green`, exit 0 | PASS | [tools/check.rb](../../tools/check.rb) |
| CRuby 4.1.0 frozen-string-literal product oracle | separate language oracle product tests pass | 29 PASS / 0 FAIL, exit 0 | PASS | [tools/product_test.rb](../../tools/product_test.rb) |
| CRuby 4.0.10 frozen-string-literal comparison oracle | retained comparison product tests pass | 29 PASS / 0 FAIL, exit 0 | PASS | [tools/product_test.rb](../../tools/product_test.rb) |
| Notice/license/provenance inventory and pinned digest refresh | Source inventory PASS including self-tests and refreshed living-doc digests | `notice-inventory: PASS (source)`; self-tests PASS in each `check.rb` run | PASS | [tools/notice_inventory.rb](../../tools/notice_inventory.rb) |
| Public docs/command controls | README/archive/examples commands, support/limits/history markers and doc hygiene pass | `docs_commands: PASS` | PASS | [test/cruby_only/docs_commands_test.rb](../../test/cruby_only/docs_commands_test.rb) |
| Packaging/public-surface controls and historical immutability | Gem allowlist/metadata/metadata version derivation, packaged link/notice checks, v0.1.0/v0.1.1 history unchanged | `gem_packaging_test: PASS` (includes frozen v0.1.0 SHA checks, public v0.1.1 published-status checks and historical #104 evidence digests) | PASS | [test/cruby_only/gem_packaging_test.rb](../../test/cruby_only/gem_packaging_test.rb) |
| Supplemental local pinned-Spinel smoke/probes (non-target macOS 26 arm64) | smoke and 6 golden probes pass with pinned Spinel | `native smoke: PASS`; 6/6 probes PASS | PASS (supplemental non-target; not a required target claim) | [Makefile](../../Makefile), [probes/](../../probes) |
| PR/main CI and exact-source required verification | Required CI green on merged release source; candidate workflow PASS/PASS status matrix | NOT RUN in this local record; tracked in #154 with exact run IDs (no claim from stale runs) | NOT RUN | Issue #154 |
| Strict release-candidate dry-run, approval package and `verify-staging` | Publication-eligible candidate verifies on GitHub Release and RubyGems channels | NOT RUN in this local record; executed from trusted `main` after merge and recorded in #154 | NOT RUN | [docs/release-candidate.md](../release-candidate.md), #154 |

## Compatibility and maintenance cost

- Scope is release preparation only: `AotMCP::VERSION` `0.2.0`, release
  notes/README/installation/support/compatibility records, ADR approval
  status records, roadmap/release-tracking docs, the smoke-test version
  expectation and refreshed pinned notice digests for changed living docs.
  No product behavior change, gem dependency change, gemspec metadata
  regression, toolchain pin change, v0.3.0+ feature or v0.1.x historical
  record change is included.
- The gem allowlist and gemspec remain unchanged and derive `0.2.0` from
  `lib/aot_mcp/version.rb`; packaging metadata remains valid with zero
  runtime/development gem dependencies, MIT/Apache-2.0, MFA-required and
  `https://rubygems.org` push host.
- `v0.1.1` remains the latest published release; `v0.2.0` publication is
  separately gated after the verified candidate and explicit approvals.
- `docs/pins/toolchain.json` is unchanged; the pinned Spinel toolchain and
  CRuby build-host separation remain untouched.

## Bounded conclusion

Release preparation and local verification are PASS on CRuby 3.4.13 /
4.0.10 / 4.1.0, both frozen-string-literal product oracles, notice/license
inventory, public docs/command controls and packaging/public-surface
controls, with supplemental pinned-Spinel smoke/probes PASS on the local
non-target host. The exact release source commit, PR/main CI runs, strict
`release-candidate.yml` run, canonical approval package digest and
`verify-staging` results for both channels are recorded in release tracking
issue #154; no required native target or release-candidate verification is
claimed from this local record, and no tag, Draft Release, GitHub Release,
RubyGems publication or Gate 1 approval is performed.
