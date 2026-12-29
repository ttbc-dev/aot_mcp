# Result: M4-G v0.1.0 release preparation and preflight status (#73)

Status: **BLOCKED** for Release Candidate freeze, final candidate
verification and publication pending final candidate verification and the
applicable maintainer gates; safe reversible release-preparation changes,
the corrected two-gate contract/checklist amendment and local preparation
checks are **PASS**. The infrastructure handoff recorded in #73 reports
Track A webhook authorization improvements **PASS** and Track B protected
`release` environment **Decision Complete / Deferred Until Public
Visibility**. The maintainer approved the two-gate amendment direction on
2026-12-29 with two corrections applied here: GitHub private vulnerability
reporting enablement/verification is a post-public-visibility setting (not
a Gate 1 precondition; the `SECURITY.md` fallback reporting route remains
documented), and §6/old single-approval wording is reconciled with the
two-gate model so Gate 2 or post-visibility-only settings never block
Gate 1. The repository remains **PRIVATE**; no tag, release,
`release-draft` execution, visibility change, history rewrite, package
publication or Actions deletion was performed.

Issue: #73 — reconcile M4-A through M4-F and M3 carried conditions, align
the v0.1.0 release inputs, resolve the release-environment/visibility and
private-vulnerability-reporting dependency handoffs, and record an honest
GO/BLOCKED preflight recommendation.

## Reproduction

- Date: 2026-12-29; host: macOS arm64 (local CRuby/native preparation
  checks) plus read-only GitHub API checks for repository/infrastructure
  state and the maintainer handoff recorded in issue #73 (comment
  8170207902) plus maintainer approval/correction comment.
- Toolchain pins are unchanged from
  [docs/pins/toolchain.json](../pins/toolchain.json): Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`), CRuby
  4.0.10 development pin and 3.4.13 compatibility series, separate 4.0.10
  `--enable-frozen-string-literal` semantic oracle, protocol `2025-11-25`,
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` and MCP
  Inspector `2.13.0` (harness-only).
- Release-preparation commands:

```sh
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.0.10 -- ruby tools/product_test.rb
ruby test/smoke_test.rb
ruby tools/notice_inventory.rb
ruby tools/notice_inventory.rb --self-test
./tools/dist_name.sh
ruby examples/stdio_server.rb < examples/stdio_server/session.jsonl
make native-smoke
ruby tools/native_quickstart_check.rb --require \
  --spinel "$(./tools/spinel_pin.sh --bin)"
ruby tools/public_surface_audit.rb --root .
```

- Read-only pre-visibility checks:

```sh
gh api repos/ttbc-dev/ruby-mcp --jq '{private,visibility}'
gh api repos/ttbc-dev/ruby-mcp/environments
gh api repos/ttbc-dev/ruby-mcp/hooks
gh api repos/ttbc-dev/ruby-mcp/private-vulnerability-reporting
gh api repos/ttbc-dev/ruby-mcp/tags
gh api repos/ttbc-dev/ruby-mcp/releases
```

## Release-gate amendment (maintainer-approved direction, corrections applied)

The maintainer handoff resolved the earlier webhook/release-environment
conditions as follows:

- **Track A — webhook receiver authorization improvements: PASS.** The
  webhook remains active with a configured secret during the private
  period; no endpoint, secret or settings change was recorded here.
- **Track B — protected `release` environment: Decision Complete /
  Deferred Until Public Visibility.** The repository is private on GitHub
  Free, where environment protections are unavailable. Private-period
  `release-draft` execution is prohibited. Immediately after the approved
  public visibility change, create/configure the protected `release`
  environment (`shimpeiws` required reviewer, `prevent_self_review: false`
  for the sole maintainer, `can_admins_bypass: false`, deployment branch
  policy `main` only, wait timer `0`, no environment secrets) and verify
  protection via read-only API/UI before any `release-draft` run. The
  release workflow `release-draft` preflight enforces this fail-closed
  via `tools/release_environment_gate.rb` (public repository required,
  required reviewer, no admin bypass, wait-timer 0 protection rule,
  custom branch policy `main` only) before build/promote/publish-draft
  authority runs, and `publish-draft` re-verifies the same gate before
  `release_publish.rb` creates the draft.
- **GitHub private vulnerability reporting: post-public-visibility setting.**
  GitHub exposes this feature after the repository is public; the
  private-period API 404 is not a Gate 1 precondition. Immediately after
  approved public visibility, enable/verify it and record the result. If
  GitHub reports it unavailable, record that read-only disposition and
  retain the documented `SECURITY.md` fallback reporting route. Publication
  requires this verification/record; Gate 1 does not.

The maintainer approved the two-gate amendment direction on 2026-12-29
subject to two corrections now applied in the contract/checklist:

1. **Gate 1 — repository public visibility approval** names the exact
   frozen candidate source commit/tree/version/tag and authorizes only
   the visibility change plus immediately following post-visibility
   configuration/verification (protected `release` environment and GitHub
   private vulnerability reporting, with `SECURITY.md` fallback retained
   if unavailable). It does not authorize tag creation, `release-draft`
   before environment verification, or publication, and it is not
   preconditioned on Gate 2 or on features available only after public
   visibility.
2. **Gate 2 — publication approval for the actual staged artifact** is
   recorded after the `release-draft` workflow's read-only
   build/verify/promote jobs finish staging and before protected
   environment approval. It names that exact workflow run, staged release
   manifest/SHA256SUMS and asset digests, tag target commit and
   publication channels. Approval of a dry-run or earlier-build artifact
   is never reused for a later build/staging result.
3. **Tag timing confirmation:** the current workflow permits creating the
   tag after staging completes and before environment approval. Preflight
   (`release_build.rb --validate-only`) and promotion
   (`release_promote.rb`) accept an absent tag and reject an existing tag
   that points at a different commit; `release_publish.rb` requires the
   existing matching tag only when `publish-draft` executes after
   environment approval. The workflow itself does not create tags.
4. **Execution order after approvals:** Gate 1 -> visibility change ->
   configure/verify protected `release` environment and enable/verify
   GitHub private vulnerability reporting (or record unavailable
   disposition retaining the `SECURITY.md` fallback) -> dispatch
   `release-draft` for the exact frozen candidate -> staging completes ->
   Gate 2 approval -> create/push tag at exact frozen commit -> approve
   protected `release` environment -> `publish-draft` revalidates
   authorization/tag/staging and creates a draft release from exactly the
   staged bytes -> publish that approved draft without rebuild,
   substitution or retagging.

The contract §6 hard blockers retain fail-closed conditions for actual
secrets/confidential exposure, licensing/rights, verification gaps and
artifact mismatch. Missing/settings-unavailable post-visibility controls
block only the associated post-visibility/publication operations, never
Gate 1; absent Gate 2 blocks tag creation/publication only.

## Release input reconciliation

- `lib/ruby_mcp/version.rb` now sets `RubyMCP::VERSION = "0.1.0"`; the
  example servers report `serverInfo.version = "0.1.0"` through that
  constant, and `tools/dist_name.sh` resolves
  `build/dist/mcp-example-server-0.1.0-<os>-<arch>.tar.gz`.
- `test/smoke_test.rb`, CRuby server driver, packaging/dist-verification
  fixtures and the clean-runtime real-client harness were aligned to the
  authoritative version source; clean-runtime client expectations now
  receive the candidate version explicitly instead of a hardcoded
  placeholder.
- README, CHANGELOG, v0.1.0 release notes, API reference, release
  checklist, release contract and roadmap now consistently describe
  `0.1.0`, the v0.1.0 support scope, the two-gate publication flow and the
  still-unpublished/BLOCKED release status. `tools/notice_inventory.rb`
  pinned digests were updated for the reconciled living docs.
- No Spinel pin change, protocol coverage expansion, RubyGems publication,
  product feature or API surface change was made.

## Carried preconditions and owner status

| Condition | Observed state (2026-12-29) | Owner | Status |
| --- | --- | --- | --- |
| Repository remains private | Repository `private: true`, `visibility: private`; no tags or releases exist | Maintainer | PASS (as required during preparation) |
| Webhook receiver authorization (Track A) | Maintainer handoff records Track A **PASS**; active `pull_request` webhook with configured secret remains enabled | Maintainer / infrastructure session | PASS (handoff) |
| Protected `release` environment (Track B) | Environments count is 0 while private on GitHub Free; **Decision Complete / Deferred Until Public Visibility**; private-period `release-draft` prohibited | Maintainer | DEFERRED (post-visibility; does not block Gate 1) |
| GitHub private vulnerability reporting | Private-period API returns 404 because the repository is private; moved to post-public-visibility enablement/verification with `SECURITY.md` fallback route retained | Maintainer | DEFERRED (post-visibility; does not block Gate 1) |
| Maintainer approval of release-gate amendment | Design direction **APPROVED** with two corrections; corrections applied in PR #102; PR convergence/merge pending | Maintainer | PASS (design) / PR convergence pending |
| Exact candidate freeze and final verification | No candidate frozen; product source/doc changes invalidated earlier candidate hashes | Maintainer / agent | NOT RUN |
| Gate 1 repository public visibility approval | No exact frozen candidate/visibility approval recorded | Maintainer | NOT RUN |
| Gate 2 publication approval | No actual release-draft staged artifact exists yet | Maintainer | NOT RUN |

No infrastructure implementation was modified from this release
preparation task.

## Observations (preparation checks)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| CRuby 4.0.10 scaffold check | all green | `check: all green` | PASS | this record |
| CRuby 3.4.13 scaffold check | all green | `check: all green` | PASS | this record |
| 4.0.10 frozen-string-literal semantic oracle | 21 product tests pass | 21 PASS / 0 FAIL | PASS | this record |
| Smoke test and version constant | `RubyMCP::VERSION == "0.1.0"` | `smoke: PASS` | PASS | [test/smoke_test.rb](../../test/smoke_test.rb) |
| Example server `serverInfo.version` | `0.1.0` | `{"name":"ruby-mcp-example","version":"0.1.0"}` | PASS | README quickstart command |
| Distribution name resolver | `mcp-example-server-0.1.0-<os>-<arch>.tar.gz` | `mcp-example-server-0.1.0-darwin-arm64.tar.gz` | PASS | [tools/dist_name.sh](../../tools/dist_name.sh) |
| Notice inventory / license guidance | source PASS, self-test 40/0 | `notice-inventory: PASS (source)`, `40 ok / 0 bad` | PASS | [tools/notice_inventory.rb](../../tools/notice_inventory.rb) |
| Packaging/Dist verification negative controls (local) | packed/unpacked controls pass | `dist_packaging: PASS`, `dist_verify: PASS` | PASS | local preparation run |
| Tag timing release automation control | absent-tag preflight/staging passes; missing-tag publish fails; tag created after staging validates | control added and PASS | PASS | [test/cruby_only/release_automation_test.rb](../../test/cruby_only/release_automation_test.rb) |
| Release environment fail-closed gate controls | public+protected passes; private/unprotected/wrong-reviewer/wrong-branch/API-failure rejected | positive and negative controls PASS | PASS | [tools/release_environment_gate.rb](../../tools/release_environment_gate.rb), [test/cruby_only/release_automation_test.rb](../../test/cruby_only/release_automation_test.rb) |
| Live private-repository gate probe (read-only) | fail closed while private | rejected: repository is private | PASS (expected rejection) | `ruby tools/release_environment_gate.rb --repository ttbc-dev/ruby-mcp` |
| Pinned-Spinel smoke (local macOS arm64) | compile/run smoke passes | `native smoke: PASS` | PASS (preparation local) | local preparation run |
| Fresh-checkout native quickstart (local macOS arm64) | both documented native examples compile/run | `native-quickstart: PASS` | PASS (preparation local) | local preparation run |
| Current preparation-tree public-surface audit | security findings none, unresolved 0 | `security_findings: NONE`, `unresolved=0` | PASS (preparation tree only) | this record |
| Final frozen-candidate public-surface re-audit | no unresolved findings on frozen candidate | No candidate frozen | NOT RUN | blocked on amendment merge/freeze |
| Final candidate CRuby/native/package/client/clean-runtime/measurement/notice matrix | all required gates PASS on frozen candidate | No candidate frozen; earlier M3/M4 candidate hashes invalidated by changes | NOT RUN | blocked on amendment merge/freeze |
| Final release workflow build/verify/promote/publication rehearsal | exact 0.1.0 candidate staged via actual workflow | Dry-run rehearsal only at earlier 0.0.0 correction commit; no 0.1.0 release-draft run | NOT RUN | blocked on candidate freeze/Gate 1/environment |
| Publication authorization | Gate 1 visibility approval and Gate 2 actual-staged-artifact approval | Absent | BLOCKED | issue #73 |

## Release inputs proposed for the frozen candidate

These values are prepared but **not frozen**:

- Version: `0.1.0`; proposed tag: `v0.1.0`.
- License: MIT OR Apache-2.0 (Copyright (c) 2026 TTBC) with separated
  third-party/embedded notices.
- Distribution: public GitHub source plus verified native example-server
  archives `mcp-example-server-0.1.0-darwin-arm64.tar.gz` and
  `mcp-example-server-0.1.0-linux-x86_64.tar.gz`, release manifest,
  SHA256SUMS, required license/notice files and release notes.
- Supported runtimes/targets: CRuby 3.4.x/4.0.x (tested 3.4.13/4.0.10)
  and pinned Spinel macOS 15 arm64 / Ubuntu 24.04 x86-64; single Ruby
  source, zero runtime dependencies, MCP 2025-11-25 stdio tools subset.
- Toolchain pins: as recorded in `docs/pins/toolchain.json`; unchanged.
- Known accepted limitations: synchronous single-reader/single-writer
  execution (delayed ping/cancellation/EOF during handler work, no
  library-enforced handler deadline), completed-ID sender non-reuse rule
  without lifetime detection/replay protection, MCP 2025-11-25 stdio
  tools-only subset/text content/single-page tools list, fixed three-tool
  example server, no support claim outside listed OS/ABI/Ruby series, no
  RubyGems publication, and harness-only client/tooling separation.

The exact candidate source commit/tree and final publication asset
sizes/SHA256 digests cannot be recorded until the amendment lands, the
candidate is rebuilt/verified and frozen, and the actual `release-draft`
workflow stages the publication bytes. No earlier candidate hash or
dry-run artifact is reused as evidence for v0.1.0.

## Post-release verification plan (after explicit approvals only)

1. Record Gate 1 approval naming the exact frozen candidate
   source/tag/version/tree; change repository visibility to public.
2. Immediately create/configure the protected `release` environment with
   the approved settings and verify protection via read-only API/UI; also
   enable/verify GitHub private vulnerability reporting (or record the
   read-only unavailable disposition while retaining the `SECURITY.md`
   fallback reporting route). No `release-draft` run occurs before
   environment verification.
3. Dispatch `release-draft` for the exact frozen candidate; wait for its
   read-only build/verify/promote jobs to stage the exact publication
   bytes. Do not reuse a dry-run or earlier-build artifact approval.
4. After staging completes and before environment approval, record Gate 2
   approval naming the actual workflow run, staged release
   manifest/SHA256SUMS and asset digests, tag target commit and channels;
   create and push `v0.1.0` at the exact frozen source commit (after
   staging, before environment approval); then approve the protected
   `release` environment. `publish-draft` revalidates authorization, tag
   and staging and creates a draft release from exactly the staged bytes;
   publish that approved draft release without rebuild/substitution/
   retagging and without any external package registry.
5. Verify anonymous access to repository source, tag, release assets,
   README quickstart, docs, license/NOTICE/attribution and release notes,
   and verify GitHub private vulnerability reporting is active or the
   recorded fallback `SECURITY.md` route is accessible.
6. Clone from a fresh public environment and run the documented CRuby
   quickstart and source consumption commands on supported CRuby 3.4.13
   and 4.0.10 without private credentials.
7. Download the published macOS arm64 and Linux x86-64 archives, verify
   them and the included binary against the approved SHA256 manifest/
   SHA256SUMS, extract and run the documented executable session on the
   matching supported platforms, and verify the archive source layout.
8. Verify public GitHub-hosted CI runs on the released source/tag remain
   active and green (Scaffold matrix and Native target legs), with no
   self-hosted/Blacksmith runner dependency or repository secrets in
   public test gates.
9. Record the publication result, exact commit/tag, asset SHA256s, run
   URLs, exercised commands and any failure under `docs/results/`, then
   update roadmap/README with honest support claims.
10. Close #73 only after post-release verification completes; any failed
    post-release check is recorded BLOCKED/FAIL and remediated through a
    new approved release rather than mutating published immutable assets.

## Bounded conclusion

Verdict for #73: **BLOCKED** for Release Candidate freeze, final
candidate verification, repository visibility change and publication. The
version/document release inputs are prepared and locally checked, and the
preparation tree's public-surface audit is clean under the #98
accepted-metadata policy. Track A is PASS; Track B and GitHub private
vulnerability reporting are post-public-visibility settings (with
`SECURITY.md` fallback retained for the latter) that do not block Gate 1.
Mandatory remaining gates: the corrected amendment landing in `main`,
final candidate rebuild/verification with fresh evidence, Gate 1
visibility approval, technical release-environment gate verification plus
post-visibility protected `release` environment and
vulnerability-reporting verification/record, and Gate 2 publication
approval against the actual `release-draft` staged artifact. No
publication, tag, visibility change or `release-draft` execution was
performed.
