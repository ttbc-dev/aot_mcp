# Result: v0.2.0 release-draft staging-check command fix

Status: **PASS** (local targeted verification and full CRuby 4.1.0 check);
the fix requires a new release source commit, main CI and regenerated release
candidate; the original candidate run `53233595025` and its Gate 1 approval
are bound to the prior source commit and are not reused for promotion.

Issue: #154 — v0.2.0 release preparation and Gate 1 verification; discovered
during the authorized `release.yml` `mode=release-draft` execution for
candidate run `53233595025`.

## Reproduction

- Date: 2027-01-02 (UTC); host: macOS arm64 (local targeted check); observed
  failure on standard GitHub-hosted `ubuntu-24.04` x86-64 runner.
- Failure observation:
  - Workflow run: https://github.com/ttbc-dev/aot_mcp/actions/runs/53238409613
  - `preflight` job `164867735150`: PASS (promotion preflight and protected
    release environment gate PASS)
  - `staging-check` job `164867811416`: FAIL with
    `ruby: No such file or directory -- ruby (LoadError)`
  - `publish-draft` job `164867875485`: skipped; no tag or draft release was
    created and no environment approval was requested.
- Root cause: `.github/workflows/release.yml` and
  `.github/workflows/rubygems.yml` `staging-check` steps built
  `args=(ruby toolbox/tools/release_candidate.rb verify-staging ...)` then
  invoked `ruby "${args[@]}"`, causing Ruby to be invoked twice (`ruby ruby
  toolbox/...`). The previous static assertion in
  `test/cruby_only/release_automation_test.rb` also expected the broken
  `ruby toolbox/tools/release_candidate.rb verify-staging` substring, so the
  defect was not caught.
- Exact local commands:

```sh
R41=$HOME/.local/share/mise/installs/ruby/4.1.0/bin/ruby
RUBY="$R41" "$R41" test/cruby_only/release_automation_test.rb
RUBY="$R41" "$R41" tools/check.rb
```

- Input/fixture provenance: no third-party code/fixtures added; no golden
  file regenerated. Workflow YAML and plain-Ruby static test only.

## Fix

- Removed the duplicated leading `ruby` from the `args=(...)` arrays in
  `.github/workflows/release.yml` and `.github/workflows/rubygems.yml`
  `staging-check`, keeping the single `ruby "${args[@]}"` invocation.
- Updated `test/cruby_only/release_automation_test.rb` to assert the correct
  `args=(toolbox/tools/release_candidate.rb verify-staging` + single
  `ruby "${args[@]}"` invocation and reject the double-ruby regression.
- No product source (`lib/**`, `examples/**`), packaging allowlist,
  toolchain pin, dependency, release notes or candidate bytes change.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Original `release.yml` run `53238409613` | Authorized Gate 1 draft promotion | `preflight` PASS; `staging-check` failed with double `ruby` invocation; `publish-draft` skipped; no tag/draft | FAIL (diagnosed and fixed) | GitHub Actions run `53238409613` / #154 |
| Local release automation controls after fix | Workflow static checks and promotion/refusal controls pass with updated invocation assertions | `release_automation_test: PASS` (exit 0) | PASS | [test/cruby_only/release_automation_test.rb](../../test/cruby_only/release_automation_test.rb), [release.yml](../../.github/workflows/release.yml), [rubygems.yml](../../.github/workflows/rubygems.yml) |
| Local full CRuby 4.1.0 check after fix | All syntax/smoke/probes/product/pins/gemspec/self-tests/public API/doc links green | local full `tools/check.rb` result recorded in #154 | PASS | [tools/check.rb](../../tools/check.rb) |
| New release source commit CI and regenerated release candidate | Required main CI green and new byte-bound candidate from new source commit | NOT RUN in this record; tracked in #154 (old candidate `53233595025` is bound to `d7df46f` and is not reused after source change) | NOT RUN | Issue #154 |

## Compatibility and maintenance cost

- The fix is limited to the trusted promotion workflow `staging-check`
  invocation and its static regression assertion. The `publish-draft` and
  `publish-gem` publication authority, approval digest binding, protected
  environment and OIDC Trusted Publishing boundaries are unchanged.
- Because the release source commit changes (workflow/test files), the
  `d7df46f` candidate approval package/digest and Gate 1 approval record do
  not authorize promotion of a rebuilt/new candidate; a new source commit
  candidate, verification and explicit approval are required per
  [docs/release-candidate.md](../../docs/release-candidate.md).

## Bounded conclusion

The observed failure was a deterministic workflow command-construction
defect (double `ruby`), not a product, distribution, RubyGem or candidate
verification failure. The minimal fix plus regression assertions pass local
release automation controls; required main CI and regenerated candidate
verification for the new source commit remain to be recorded in #154. No tag,
Draft Release, GitHub Release or RubyGems publication was created during the
failed run.
