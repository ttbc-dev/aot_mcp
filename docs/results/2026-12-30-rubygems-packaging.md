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
  (protocol 2025-11-25, CRuby development 4.0.10, supported series
  3.4/4.0 in this parallel branch; Spinel pin unchanged and not required
  for the pure-Ruby gem). Ruby 4.1.0 was available in the shared mise
  installation and was exercised as an additional packaging-only
  observation; the full Ruby 4.1 product support claim remains owned by
  #103 and the final common candidate.
- Version source: `lib/ruby_mcp/version.rb` `RubyMCP::VERSION = "0.1.1"`
  (v0.1.0 tag/assets untouched).
- Tested packaging source commit:
  `a93f6ea59e61bf4da52dd8f0b4a82c62317ed504` (clean checkout). Evidence docs/results and non-allowlist tooling/test/workflow
  updates after the tested packaging commit are outside the package
  allowlist; `candidate-source-binding.txt` records that all 32
  allowlisted package files match the candidate manifest digests and is
  the binding check for the evidence commit difference.
- Exact tested gem: `ruby-mcp-0.1.1.gem`, 92,672 bytes, SHA256
  `6e50c390a69565c64da98f148eb3faf8d7311c76c754a84d1cc789c45a49e3de`,
  32 allowed files, source-tree SHA256
  `212b5d82e948bac040ebe5817fd7e40d24b22e1288c0d2ac270fc74e06aad49a`.
- Reproduction commands (from a clean checkout of the tested commit):

```sh
ruby tools/gem_package.rb build --repo . --out build/gems \
  --version 0.1.1 --tag v0.1.1 \
  --source-commit a93f6ea59e61bf4da52dd8f0b4a82c62317ed504
ruby tools/gem_package.rb verify build/gems/ruby-mcp-0.1.1.gem --repo . \
  --version 0.1.1 --source-commit a93f6ea59e61bf4da52dd8f0b4a82c62317ed504 \
  --manifest build/gems/ruby-mcp-0.1.1.manifest.json \
  --sha256 6e50c390a69565c64da98f148eb3faf8d7311c76c754a84d1cc789c45a49e3de
ruby tools/gem_install_test.rb --gem build/gems/ruby-mcp-0.1.1.gem \
  --repo . --version 0.1.1 --ruby <cruby-bin> \
  --sha256 6e50c390a69565c64da98f148eb3faf8d7311c76c754a84d1cc789c45a49e3de \
  --out build/gems/install-report-<version>.json
ruby test/cruby_only/gem_packaging_test.rb
ruby test/cruby_only/gem_release_test.rb
ruby tools/gem_release.rb stage --repo . \
  --gem build/gems/ruby-mcp-0.1.1.gem \
  --manifest build/gems/ruby-mcp-0.1.1.manifest.json \
  --version 0.1.1 --tag v0.1.1 \
  --source-commit a93f6ea59e61bf4da52dd8f0b4a82c62317ed504 \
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
| Clean-checkout gem build from allowlist | `.gem` + bound manifest | `ruby-mcp-0.1.1.gem`, 92,672 B, `6e50c390…`, 32 files | PASS | [gem-build.log](2026-12-30-rubygems-packaging/gem-build.log), [gem-manifest.json](2026-12-30-rubygems-packaging/gem-manifest.json), [candidate-source-binding.txt](2026-12-30-rubygems-packaging/candidate-source-binding.txt) |
| Gem metadata/dependency/content/notice/public-surface verify | exact allowlist, zero deps, notices, expected digest | verified against repo/commit/manifest | PASS | [gem-verify.log](2026-12-30-rubygems-packaging/gem-verify.log) |
| Isolated CRuby 3.4.13 install + wire/uninstall/reinstall/Bundler | documented require + MCP cert + package lifecycle + real SDK client | 14/14 checks PASS incl authored wire oracle, pinned ruby-sdk client, uninstall/reinstall and Bundler | PASS | [install-cruby-3.4.13.log](2026-12-30-rubygems-packaging/install-cruby-3.4.13.log), [report](2026-12-30-rubygems-packaging/install-report-cruby-3.4.13.json) |
| Isolated CRuby 4.0.10 install + wire/uninstall/reinstall/Bundler | same | 14/14 checks PASS incl pinned ruby-sdk client, uninstall/reinstall and Bundler | PASS | [install-cruby-4.0.10.log](2026-12-30-rubygems-packaging/install-cruby-4.0.10.log), [report](2026-12-30-rubygems-packaging/install-report-cruby-4.0.10.json) |
| Isolated CRuby 4.1.0 packaging-only install/wire check | same (additional observation; full #103 suite separate) | 14/14 checks PASS incl pinned ruby-sdk client | PASS | [install-cruby-4.1.0.log](2026-12-30-rubygems-packaging/install-cruby-4.1.0.log), [report](2026-12-30-rubygems-packaging/install-report-cruby-4.1.0.json) |
| Packaging negative controls | reject unexpected/forbidden files, private refs, version/dependency/digest/content/notice/manifest/link mismatch, stale cleanup, dirty tree | 26/26 controls PASS | PASS | [gem-packaging-negative-controls.log](2026-12-30-rubygems-packaging/gem-packaging-negative-controls.log) |
| RubyGems staging/publish negative controls | reject wrong auth, missing credentials, failed install report, wrong series/digest, missing real-SDK PASS, tampered/extra/symlink staging; redact token | 15/15 controls PASS (fake gem; no network) | PASS | [gem-release-negative-controls.log](2026-12-30-rubygems-packaging/gem-release-negative-controls.log) |
| Exact candidate staging with 3.4/4.0/4.1 reports | flat staging + SHA256SUMS + bound manifest | staged gem `6e50c390…`; `required_ruby_series=3.4,4.0`, `verified_ruby_series=3.4,4.0,4.1` | PASS | [stage.log](2026-12-30-rubygems-packaging/stage.log), [gem-release-manifest.json](2026-12-30-rubygems-packaging/gem-release-manifest.json), [gem-staging-SHA256SUMS.txt](2026-12-30-rubygems-packaging/gem-staging-SHA256SUMS.txt) |
| Publish dry-run without operator tag | fail closed until approved tag exists | rejected `tag v0.1.1 is absent`; no upload | PASS (fail-closed) | [publish-dry-run-no-tag.log](2026-12-30-rubygems-packaging/publish-dry-run-no-tag.log) |
| Full CRuby checks (3.4.13 / 4.0.10) | `tools/check.rb` all green | all green on both series (including packaging negative controls, docs links, public-surface audit) | PASS | [check-cruby-3.4.13.txt](2026-12-30-rubygems-packaging/check-cruby-3.4.13.txt), [check-cruby-4.0.10.txt](2026-12-30-rubygems-packaging/check-cruby-4.0.10.txt) |
| v0.1.1 native archive build/verification | same common source/version on both required targets | not rebuilt in this packaging-only branch; v0.1.0 assets untouched; owned by common candidate with #103 | NOT RUN | — |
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
  independently of RubyGems installation.

## Bounded conclusion

The pure-Ruby `ruby-mcp` v0.1.1 gem candidate builds deterministically
from the explicit allowlist, exposes only the documented public library
and selected public docs/legal files, installs in isolated clean
environments on CRuby 3.4.13, 4.0.10 and (packaging-only observation)
4.1.0, serves the reference MCP stdio contract from the installed gem,
survives uninstall/reinstall and works offline through Bundler. Negative
controls reject unexpected files, forbidden allowlist entries, version/
dependency/digest/content/notice/manifest mismatches, tampering,
substitution, missing series evidence and missing authorization. The
RubyGems staging/publication gate binds exact staged bytes and requires a
protected environment, OIDC Trusted Publishing credentials, an existing
matching tag and explicit authorization.

Not yet proven / blocked: final common-candidate integration with #103
(full Ruby 4.1 product verification, pins/CI matrix update and fresh
native archive evidence on macOS arm64 + Linux x86-64), final exact
v0.1.1 GitHub asset digests, maintainer approval of the `ruby-mcp` name/
namespace and ownership claim, RubyGems account MFA/Trusted Publishing/
protected environment configuration, and explicit publication
authorization. See the
[v0.1.1 approval package draft](2026-12-30-v0.1.1-rubygems-approval-package.md).
