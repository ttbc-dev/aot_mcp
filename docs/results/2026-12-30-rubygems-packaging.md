# Experiment result: RubyGem packaging and v0.1.1 RubyGems release preparation (#104)

Status: **PASS for packaging/build/install/wire verification and
fail-closed staging controls; publication is BLOCKED (not performed)**
pending explicit maintainer approval, the common candidate with issue
#103, and final exact-artifact staging. No RubyGems name claim,
publication, tag, GitHub release, ownership/account change or credential
change was performed. The frozen v0.1.0 release and assets are unchanged.

Issue: #104 — package `ruby-mcp` as a pure-Ruby RubyGem and prepare the
v0.1.1 approval package without publishing.

## Reproduction

- Date: 2026-12-30 (local); RubyGems.org identity check recorded
  2026-12-29T20:09:38Z.
- Host: macOS arm64 (Darwin 25.x), CRuby 3.4.13 / 4.0.10 / 4.1.0 via
  mise (`RUBYOPT`/`RUBYLIB` cleared for isolated installs).
- Toolchain pins: [docs/pins/toolchain.json](../../docs/pins/toolchain.json)
  (protocol 2025-11-25, CRuby development 4.1.0, supported series
  3.4/4.0/4.1 with tested patches 3.4.13/4.0.10/4.1.0, semantic oracle
  4.1.0 with `--enable-frozen-string-literal`; Spinel compiler build host
  remains 4.0.10 and the Spinel pin is unchanged and not required for the
  pure-Ruby gem). Issue #103 Ruby 4.1 support is merged on main and all three
  supported series are exercised.
- Version source: `lib/ruby_mcp/version.rb` `RubyMCP::VERSION = "0.1.1"`
  (v0.1.0 tag/assets untouched).
- Tested packaging source commit:
  `7dd88bd1122ecf35d05c3f8c40df2ec144e6c8e5` (clean checkout of the
  remediation commit; #103 Ruby 4.1 support, #105 advisory Spinel lane
  and #109 consolidated macOS scaffold runner integrations are merged).
  Evidence docs/results and non-allowlist tooling/test fixes after the
  tested packaging commit are outside the package allowlist;
  `candidate-source-binding.txt` records that all 32 allowlisted package
  files match the candidate manifest digests and is the binding check for
  the evidence commit difference.
- Exact tested gem: `ruby-mcp-0.1.1.gem`, 93,696 bytes, SHA256
  `96f28d89db6d0af09f2d9032f9ead3f58222e01e53cd919425d73997372b5032`,
  32 allowed files, source-tree SHA256
  `6e634d05486e1f43c0a88c2934a747c375f94d29869b9778772bdd95a4bfa4ee`.
- Reproduction commands (from a clean checkout of the tested commit):

```sh
ruby tools/gem_package.rb build --repo . --out build/gems \
  --version 0.1.1 --tag v0.1.1 \
  --source-commit 7dd88bd1122ecf35d05c3f8c40df2ec144e6c8e5
ruby tools/gem_package.rb verify build/gems/ruby-mcp-0.1.1.gem --repo . \
  --version 0.1.1 --source-commit 7dd88bd1122ecf35d05c3f8c40df2ec144e6c8e5 \
  --manifest build/gems/ruby-mcp-0.1.1.manifest.json \
  --sha256 96f28d89db6d0af09f2d9032f9ead3f58222e01e53cd919425d73997372b5032
ruby tools/gem_install_test.rb --gem build/gems/ruby-mcp-0.1.1.gem \
  --repo . --version 0.1.1 --ruby <cruby-bin> \
  --sdk-lib <pinned-ruby-sdk-checkout>/lib \
  --sha256 96f28d89db6d0af09f2d9032f9ead3f58222e01e53cd919425d73997372b5032 \
  --out build/gems/install-report-<version>.json
ruby test/cruby_only/gem_packaging_test.rb
ruby test/cruby_only/gem_release_test.rb
ruby tools/gem_release.rb stage --repo . \
  --gem build/gems/ruby-mcp-0.1.1.gem \
  --manifest build/gems/ruby-mcp-0.1.1.manifest.json \
  --version 0.1.1 --tag v0.1.1 \
  --source-commit 7dd88bd1122ecf35d05c3f8c40df2ec144e6c8e5 \
  --install-report build/gems/install-report-3.4.13.json \
  --install-report build/gems/install-report-4.0.10.json \
  --install-report build/gems/install-report-4.1.0.json \
  --out .tmp/rubygems-staging
```

### Package identity investigation (read-only)

- RubyGems.org direct API `GET /api/v1/gems/ruby-mcp.json` returned
  **HTTP 404** ("This rubygem could not be found") on 2026-12-29; the
  intended hyphenated name `ruby-mcp` is currently unclaimed.
- Collision/confusion candidates recorded read-only:
  - `mcp` 1.15.0 — official Model Context Protocol Ruby SDK (16.3M
    downloads); our gemspec/README/release notes state this project is
    independent and not the official SDK.
  - `ruby_mcp` 0.1.0 — different author/package ("Low-level MCP protocol
    sdk for Ruby", underscore name, 618 downloads); close spelling
    collision. Gem names `ruby-mcp` and `ruby_mcp` are distinct, but the
    maintainer must approve the namespace and first-publish plan.
  - `ruby-mcp-client` 3.0.0 (474k downloads), `mcp-rb` 0.3.3,
    `fast-mcp` 1.6.0, `ruby_llm-mcp` 1.0.1, `mcp_on_ruby` 2.0.2,
    `mcp-ruby` 0.1.0.pre.
- Alternative names checked: `ruby-mcp-server`, `ruby-mcp-stdio` and
  `ttbc-ruby-mcp` also returned HTTP 404; alternatives remain available
  if the maintainer rejects `ruby-mcp` because of the `ruby_mcp`
  spelling collision.
- Read-only evidence: [rubygems-identity.txt](2026-12-30-rubygems-packaging/rubygems-identity.txt).
  No name claim, owner addition, MFA/account change or publish occurred.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Identity availability/collisions (read-only) | record direct status and collisions | `ruby-mcp` 404; `ruby_mcp`/official `mcp`/clients recorded | PASS | [rubygems-identity.txt](2026-12-30-rubygems-packaging/rubygems-identity.txt) |
| Clean-checkout gem build from allowlist | `.gem` + bound manifest | `ruby-mcp-0.1.1.gem`, 93,696 B, `96f28d89…`, 32 files | PASS | [gem-build.log](2026-12-30-rubygems-packaging/gem-build.log), [gem-manifest.json](2026-12-30-rubygems-packaging/gem-manifest.json), [candidate-source-binding.txt](2026-12-30-rubygems-packaging/candidate-source-binding.txt) |
| Gem metadata/dependency/content/notice/public-surface verify | exact allowlist, zero deps, notices, expected digest | verified against repo/commit/manifest | PASS | [gem-verify.log](2026-12-30-rubygems-packaging/gem-verify.log) |
| Isolated CRuby 3.4.13 install + wire/uninstall/reinstall/Bundler | documented require + MCP cert + package lifecycle + real SDK client | 14/14 checks PASS incl authored wire oracle under target Ruby 3.4.13, pinned ruby-sdk client, uninstall/reinstall and Bundler | PASS | [install-cruby-3.4.13.log](2026-12-30-rubygems-packaging/install-cruby-3.4.13.log), [report](2026-12-30-rubygems-packaging/install-report-cruby-3.4.13.json) |
| Isolated CRuby 4.0.10 install + wire/uninstall/reinstall/Bundler | same | 14/14 checks PASS incl target-Ruby wire oracle, pinned ruby-sdk client, uninstall/reinstall and Bundler | PASS | [install-cruby-4.0.10.log](2026-12-30-rubygems-packaging/install-cruby-4.0.10.log), [report](2026-12-30-rubygems-packaging/install-report-cruby-4.0.10.json) |
| Isolated CRuby 4.1.0 install + wire/uninstall/reinstall/Bundler | same (supported series after #103 integration) | 14/14 checks PASS incl target-Ruby wire oracle, pinned ruby-sdk client | PASS | [install-cruby-4.1.0.log](2026-12-30-rubygems-packaging/install-cruby-4.1.0.log), [report](2026-12-30-rubygems-packaging/install-report-cruby-4.1.0.json) |
| Packaging positive/negative controls | reject unexpected/forbidden/credential allowlist entries (.git/.gem/.netrc/.env.*), private refs, version/dependency/digest/content/notice/manifest/link mismatch (title/angle/reference), manifest/gem path collision, substituted metadata/description/extra metadata/unrecorded gemspec fields, missing/null/mismatched source commit, dirty verify checkout, stale cleanup, stale/recomputed source-tree freshness, NOT RUN SDK misreport/target-ruby wire oracle, missing SDK harness dependency, missing/directory `--gem` clean FAIL report, supplied missing/non-directory `--sdk-lib` fail-closed, unsafe version rejected before any output cleanup, mixed-case forbidden allowlist entries (.GIT/.GEM/.NETRC/.ENV) rejected in both gem_package and gemspec, post-release same-version build tag mismatch default rejection + explicit non-release option; positive user-installed SDK harness discovery under host HOME with isolated gem install | 49/49 controls PASS (15 positive/consistency + 34 fail-closed negative; positive controls not counted as negative) | PASS | [gem-packaging-negative-controls.log](2026-12-30-rubygems-packaging/gem-packaging-negative-controls.log) |
| RubyGems staging/publish positive/negative controls | positive exact staging/dry-run/push; reject wrong auth, missing credentials, failed install report, unpinned same-series patch versions (3.4.1/4.0.11/4.1.99), missing/duplicate/extra reports, digest/filename/bytes mismatch, traversal version, missing real-SDK PASS, tampered/extra/symlink staging, tampered candidate manifest metadata; redact token | 21/21 controls PASS (3 positive + 18 fail-closed negative/failure controls; fake gem; no network) | PASS | [gem-release-negative-controls.log](2026-12-30-rubygems-packaging/gem-release-negative-controls.log) |
| Scaffold/Makefile non-release gem build tag handling | post-release commits with same version are built with explicit `--allow-existing-tag-mismatch`; release staging/publish still requires exact tag at source commit | static workflow/Makefile and packaging control PASS | PASS | `.github/workflows/scaffold.yml`, `Makefile`, [gem-packaging-negative-controls.log](2026-12-30-rubygems-packaging/gem-packaging-negative-controls.log) |
| Exact candidate staging with exact pinned 3.4.13/4.0.10/4.1.0 reports | flat staging + SHA256SUMS + bound manifest from `docs/pins/toolchain.json` | staged gem `96f28d89…`; `required_ruby_versions=3.4.13,4.0.10,4.1.0`, `verified_ruby_versions=3.4.13,4.0.10,4.1.0` | PASS | [stage.log](2026-12-30-rubygems-packaging/stage.log), [gem-release-manifest.json](2026-12-30-rubygems-packaging/gem-release-manifest.json), [gem-staging-SHA256SUMS.txt](2026-12-30-rubygems-packaging/gem-staging-SHA256SUMS.txt) |
| Publish dry-run without operator tag | fail closed until approved tag exists | rejected `tag v0.1.1 is absent`; no upload | PASS (fail-closed) | [publish-dry-run-no-tag.log](2026-12-30-rubygems-packaging/publish-dry-run-no-tag.log) |
| Full CRuby checks (3.4.13 / 4.0.10 / 4.1.0) | `tools/check.rb` all green | all green on all three supported series (including packaging negative controls, Spinel compatibility self-tests, docs links, public-surface audit) | PASS | [check-cruby-3.4.13.txt](2026-12-30-rubygems-packaging/check-cruby-3.4.13.txt), [check-cruby-4.0.10.txt](2026-12-30-rubygems-packaging/check-cruby-4.0.10.txt), [check-cruby-4.1.0.txt](2026-12-30-rubygems-packaging/check-cruby-4.1.0.txt) |
| Frozen-string-literal semantic oracle (CRuby 4.1.0) | `RUBYOPT=--enable-frozen-string-literal ruby tools/product_test.rb` | `product tests: 21 PASS / 0 FAIL` | PASS | [frozen-oracle-4.1.0.log](2026-12-30-rubygems-packaging/frozen-oracle-4.1.0.log) |
| RubyGems workflow SDK harness dependency and host gem discovery | pinned ruby-sdk + pinned `json_schemer` 2.5.0 installed for each target Ruby; `gem_install_test` resolves target Ruby host Gem.path with the host HOME only for the real-SDK smoke so `--user-install` harness gems are found while isolated install/require/Bundler keep `GEM_PATH` limited to the isolated GEM_HOME | workflow step added; SDK user-install/other-home isolation regression and missing-dependency fail-closed control PASS; install test exits non-zero for INCOMPLETE unless `--allow-incomplete` (scaffold only) | PASS | `.github/workflows/rubygems.yml`, [gem-packaging-negative-controls.log](2026-12-30-rubygems-packaging/gem-packaging-negative-controls.log) |
| v0.1.1 native archive build/verification | same common source/version on both required targets | not rebuilt in this packaging candidate; v0.1.0 assets untouched; #103 Ruby 4.1 support is complete/merged; final v0.1.1 candidate staging/freeze required | NOT RUN | — |
| RubyGems.org publication / name claim / ownership | only after explicit maintainer approval | not performed | NOT RUN | — |

## Compatibility and maintenance cost

- Runtime dependencies: none added. The library uses the Ruby standard
  library `json` default gem (observed `json` 2.9.1 default gem on CRuby
  3.4.13, 2.18.3 on 4.0.10, and the CRuby 4.1 packaging install test
  passed without adding a gem dependency). Ruby 4.1 upstream notes list
  `prism`, `tsort` and `win32-registry` moving to bundled gems and
  `net-ftp`/`net-pop` leaving the bundled set; none is imported by
  `lib/**` (only `require "json"`), and the final common candidate
  rechecks the full Ruby 4.1 matrix.
- The gem allowlist must be updated explicitly when a public library file
  is added; `ruby-mcp.gemspec`, `tools/gem_package.rb` and the tests fail
  closed if `lib/**/*.rb` and the allowlist diverge or a forbidden
  path/suffix is listed.
- Gem version, native asset names and `serverInfo.version` all derive from
  `lib/ruby_mcp/version.rb`; gem and native manifests share the same
  `source_tree_sha256` mapping (lib + packaged examples) for a common
  source commit.
- The pure-Ruby gem does not embed Spinel/mruby/ruby/json binaries; the
  license/notice files are nevertheless packaged for complete project and
  third-party attribution. Native archives remain built and verified
  independently of RubyGems installation. The advisory Spinel
  compatibility lane's pinned CRuby matrix also follows the 3.4/4.0/4.1
  pins (Spinel build host remains 4.0.10).

## Bounded conclusion

The pure-Ruby `ruby-mcp` v0.1.1 gem candidate builds deterministically
from the explicit allowlist, exposes only the documented public library
and selected public docs/legal files, installs in isolated clean
environments on all supported CRuby series (3.4.13, 4.0.10 and 4.1.0),
serves the reference MCP stdio contract from the installed gem,
survives uninstall/reinstall and works offline through Bundler. Negative
controls reject unexpected files, forbidden allowlist entries, version/
dependency/digest/content/notice/manifest mismatches, tampering,
substitution, missing series evidence and missing authorization. The
RubyGems staging/publication gate binds exact staged bytes and exact pinned Ruby
patch reports from docs/pins/toolchain.json, and requires a protected
environment, OIDC Trusted Publishing credentials, an existing matching
tag and explicit authorization.

Not yet proven / blocked: final v0.1.1 candidate freeze/staging (fresh
native archive evidence on macOS arm64 + Linux x86-64; #103 Ruby 4.1
support, #105 advisory lane and #109 macOS scaffold runner consolidation
are merged), final exact
v0.1.1 GitHub asset digests, maintainer approval of the `ruby-mcp` name/
namespace and ownership claim, RubyGems account MFA/Trusted Publishing/
protected environment configuration, and explicit publication
authorization. See the
[v0.1.1 approval package draft](2026-12-30-v0.1.1-rubygems-approval-package.md).
