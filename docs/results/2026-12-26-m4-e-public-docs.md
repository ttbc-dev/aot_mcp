# Experiment result: M4-E public documentation, examples and contributor onboarding

Status: **PASS** on macOS arm64 local (CRuby 4.0.10, CRuby 3.4.13,
CRuby 4.0.10 `--enable-frozen-string-literal`, pinned Spinel
`22e95820` native smoke/probes/product tests, fresh-checkout and
extracted-package commands, reference example server/client setup and
candidate archive verification) and native product/package/client flows
on the pinned-Spinel native workflow run
[51889053760](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51889053760)
at source `3879dbb` for both macOS 15 arm64 and Ubuntu 24.04 x86-64
(21/21 product tests including quickstart_example_test, package
inspect/dist-verify/clean-runtime, wire parity, pinned real clients and
M3 readiness PASS); local Linux x86-64 execution **NOT RUN** (macOS-only
host), and that Linux workflow does not run the CRuby-only
`docs_commands_test` controls or fresh-checkout native quickstart
command flows (recorded open in the checklist).

Issue: #71 — M4-E: Complete public documentation, examples and
contributor onboarding. Dependencies #68 (API freeze) and #69
(license/notice implementation) are closed with evidence; #70 public
visibility audit is recorded with remediation blockers that remain
separate maintainer-approved work (no private references are added by
this issue's public docs). Tested implementation revision:
`7491382b977c31721f77c8e30799cfbf99920bc7` on `issue-71-agent` based on
`origin/main` `a8d82b4` (with both manifest review rounds applied).
Evidence commit follows this tested revision (docs/results evidence
only; no product source `lib/**` change). The Linux native workflow run
recorded below ran at source
`3879dbb869a45ebff7246eb1fd839e0f2809e228` (docs-only evidence
normalization over the tested revision; same `lib/**`/`examples/**`
product source).

## Reproduction

- Date: 2026-12-26; host: macOS arm64 (`arm64-darwin25`).
- Pins ([docs/pins/toolchain.json](../pins/toolchain.json)): protocol
  `2025-11-25` @ `f440e1ea`, CRuby development pin 4.0.10 / supported
  compatibility series 3.4.13, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`),
  pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1,
  harness-only).
- Public deliverables verified:
  - [README.md](../../README.md) — supported feature matrix, fresh
    checkout quickstart, independent multi-tool example, static
    registration/result/error model, stdio client setup, pinned Spinel
    native compilation, release archive/checksum verification, build/test
    commands, execution/resource/security bounds, unsupported features,
    troubleshooting, license/attribution links;
  - [examples/quickstart_server.rb](../../examples/quickstart_server.rb)
    plus [examples/quickstart/tools/add_tool.rb](../../examples/quickstart/tools/add_tool.rb)
    and [repeat_tool.rb](../../examples/quickstart/tools/repeat_tool.rb)
    — independent two-tool example with authored session
    [examples/quickstart/session.jsonl](../../examples/quickstart/session.jsonl);
  - [examples/stdio_server.rb](../../examples/stdio_server.rb) reference
    three-tool example (unchanged) and
    [examples/README.md](../../examples/README.md);
  - [CONTRIBUTING.md](../../CONTRIBUTING.md), [SECURITY.md](../../SECURITY.md),
    `.github/ISSUE_TEMPLATE/{bug_report,feature_request}.md`;
  - [CHANGELOG.md](../../CHANGELOG.md) and
    [docs/release-notes/v0.1.0.md](../release-notes/v0.1.0.md);
  - [README.dist.txt](../../README.dist.txt) staged as the archive
    `README.txt` with self-contained quickstart/checksum/limits/notices.
- New tests/checks:
  - [test/api/quickstart_example_test.rb](../../test/api/quickstart_example_test.rb)
    — product test (CRuby + pinned Spinel) exercising the quickstart tool
    classes through the documented public API only;
  - [test/cruby_only/docs_commands_test.rb](../../test/cruby_only/docs_commands_test.rb)
    — fresh-copy reference/quickstart/archive-source command runs and
    public-doc content/hygiene checks, wired into `tools/check.rb`;
  - living-doc notice pins updated in `tools/notice_inventory.rb` /
    `tools/embedded_inventory.rb`, and M4-C candidate notice evidence
    refreshed for the updated `README.dist.txt` digest (no other M4-C
    claim changed).
- Exact commands (local paths normalized to `<repo>`, `<tmp>`, `<HOME>` in tracked evidence):

```sh
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@3.4.13 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.0.10 -- ruby tools/product_test.rb
ruby test/cruby_only/docs_commands_test.rb
make native-smoke
make native-probes
mise exec ruby@4.0.10 -- ruby tools/native_test.rb --require \
  --out .tmp/m4e-native-test
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make server-test
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make sdk-smoke
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make dist
bash tools/inspect_package.sh "$(./tools/dist_name.sh)"
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" \
  bash tools/dist_verify.sh "$(./tools/dist_name.sh)" --out .tmp/m4e-dist-verify
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" \
  make dist-clean-runtime REQUIRE=1
# Fresh clone at 7491382: reference + quickstart under CRuby,
# README printf session, and pinned Spinel compile/run of both examples.
# Extracted archive: checksum vs manifest, native binary session and
# CRuby source session from the extracted package layout.
```

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Public README/support matrix/quickstart/limits/security/troubleshooting | Actual frozen v0.x API, MCP 2025-11-25 stdio subset, CRuby 3.4.x/4.0.x + pinned Spinel macOS/Linux targets, bounds/limits, unsupported features, license/attribution, no M0-only/private claims | all sections/markers/links present; docs_commands_test passes; no private references or M0-only commands in new public docs | PASS | [README.md](../../README.md), [docs-commands-test.log](2026-12-26-m4-e-public-docs/docs-commands-test.log) |
| Independent multi-tool example | Static registration, schema validation, structured output, in-band argument error; same source on CRuby + pinned Spinel | `examples/quickstart_server.rb` (`add`, `repeat`) passes quickstart_example_test on CRuby and native product tests; fresh-copy and native runs return expected 5 replies including `sum:5`, `repeat:ababab`, `Invalid arguments for tool add: $.a (type)` | PASS | [quickstart_example_test.rb](../../test/api/quickstart_example_test.rb), [fresh-checkout-commands.log](2026-12-26-m4-e-public-docs/fresh-checkout-commands.log), [native-test.log](2026-12-26-m4-e-public-docs/native-test.log) |
| Fresh checkout commands (CRuby + pinned Spinel) | README commands run from `git archive` checkout without private access or gems | reference server (5 replies), quickstart server (5 replies), README printf session (3 replies), pinned Spinel compile/run of both examples all PASS (exit 0, no stderr); fresh clone was from the local repository at the tested commit (public GitHub clone path cannot be exercised while private; carried to #73 post-release verification) | PASS | [fresh-checkout-commands.log](2026-12-26-m4-e-public-docs/fresh-checkout-commands.log) |
| Extracted package commands and checksum verification | Archive README commands work; archive/binary SHA256 match manifest; mandatory notices present | archive sha256 `dd2b47a4eaa22212aa916363d0514f4945496777e5a4b3b9b549183f600a42c5` (1,168,139 B); binary sha256 `e7f2a9228c80d2d729f49d251fc717b8c5fddfdd7174d9d71af334062db602a9`; manifest binary/source-tree/commit verified; native binary and CRuby source sessions 5 replies each; layout/notices present | PASS | [extracted-package-commands.log](2026-12-26-m4-e-public-docs/extracted-package-commands.log), [package-manifest.json](2026-12-26-m4-e-public-docs/package-manifest.json) |
| Archive inspect + candidate-bound verification + clean-runtime gate | whitelist/notice/ABI/dependency gates, inspect/clean-smoke/cruby-source and `make dist-clean-runtime REQUIRE=1` clean-runtime/embedded-inventory gates PASS on one candidate | all PASS; candidate tarball/binary/source-tree binding verified | PASS | [inspect.log](2026-12-26-m4-e-public-docs/inspect.log), [dist-verify.log](2026-12-26-m4-e-public-docs/dist-verify.log), [dist-clean-runtime.log](2026-12-26-m4-e-public-docs/dist-clean-runtime.log), [verification-manifest.json](2026-12-26-m4-e-public-docs/verification-manifest.json) |
| Reference example server/client setup | `make server-test` CRuby + native 9 cases each; pinned ruby-sdk client smoke CRuby + native all checks true | server-test 9/9 + 9/9 PASS; sdk-smoke both PASS (pinned SDK v1.13.1 legacy 2025-11-25, 12/12 checks each) | PASS | [server-test.log](2026-12-26-m4-e-public-docs/server-test.log), [sdk-smoke.log](2026-12-26-m4-e-public-docs/sdk-smoke.log) |
| `ruby tools/check.rb` @ CRuby 4.0.10 | all legs green including docs_commands_test, notice inventory, 21 product tests and doc links | all green | PASS | [check-cruby-4.0.10.txt](2026-12-26-m4-e-public-docs/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` @ CRuby 3.4.13 | all legs green | all green | PASS | [check-cruby-3.4.13.txt](2026-12-26-m4-e-public-docs/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 21/21 product entries PASS | 21/21 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-26-m4-e-public-docs/check-cruby-4.0.10-frozen-string-literal.txt) |
| Pinned Spinel native smoke/probes/product tests | smoke PASS, 6 probes PASS, 21/21 product entries PASS | all PASS | PASS | [native-smoke.log](2026-12-26-m4-e-public-docs/native-smoke.log), [native-probes.log](2026-12-26-m4-e-public-docs/native-probes.log), [native-test.log](2026-12-26-m4-e-public-docs/native-test.log) |
| Source/package notice inventory and living-doc pins | source/package PASS with refreshed README/README.dist/CONTRIBUTING/roadmap/AGENTS digests and M4-C candidate notice evidence | source PASS; M4-C license_notice_test PASS; package inspect notice gate PASS | PASS | [notice-inventory-source.txt](2026-12-26-m4-e-public-docs/notice-inventory-source.txt), [inspect.log](2026-12-26-m4-e-public-docs/inspect.log) |
| Contributor onboarding/security/changelog/release notes | inbound dual license, bug/security route, issue templates, CHANGELOG + v0.1.0 release notes with breaking-change/limitations/disclosure sections and attribution links | docs_commands_test and doc-link checks PASS; security route documents GitHub private vulnerability reporting (maintainer confirmation/enabling is a release check); release notes prepared for v0.1.0 pending #73 | PASS | [CONTRIBUTING.md](../../CONTRIBUTING.md), [SECURITY.md](../../SECURITY.md), [CHANGELOG.md](../../CHANGELOG.md), [docs/release-notes/v0.1.0.md](../release-notes/v0.1.0.md) |
| Linux x86-64 native verification | same source commands/package/client flows on Linux target | local Linux run NOT RUN (macOS-only host); pinned-Spinel native workflow run 51889053760 at source 3879dbb (docs-only evidence normalization over tested revision 7491382; same product source) PASS on both native targets (macOS 15 arm64 and Ubuntu 24.04 x86-64) including 21/21 product tests (including quickstart_example_test), package inspect/dist-verify/clean-runtime, wire parity, pinned real clients and M3 readiness; that workflow does not run CRuby-only docs_commands_test or fresh-checkout native quickstart command flows, so those remain unverified on Linux | PASS (CI native product/package/client flows) / local NOT RUN | [native-workflow.json](2026-12-26-m4-e-public-docs/native-workflow.json), https://github.com/ttbc-dev/ruby-mcp/actions/runs/51889053760 |
| Spinel README build recipe consistency | README clone/fetch/checkout path, `make deps`, `make -j1`, `make install PREFIX=...` match pinned source/pin helpers | pinned source `Makefile` has `deps` and `install` targets; `tools/spinel_pin.sh --src/--prefix` paths match README recipe and pinned commit `22e95820…` | PASS | [spinel-recipe-check.log](2026-12-26-m4-e-public-docs/spinel-recipe-check.log) |

Statuses: PASS / FAIL / COMPILE-FAIL / TIMEOUT / NOT RUN. No Linux
native result is claimed from local macOS execution.

## Independent review

Two external manifest review rounds (pi) were run; all findings are
fixed with regression checks and recorded in this section:

Round 1:

- **FIND-001 (medium, docs/ABI floor mismatch):** public docs stated the
  macOS 15 / minos 15.0 target and `README.dist.txt` implied the ABI floor
  was recorded in `manifest.json`, while the locally built macOS 26
  candidate has `minos 26.0` and `manifest.json` records target
  OS/architecture/file type rather than deployment floor. Fix: README,
  archive README and v0.1.0 release notes now distinguish published
  release archives built/verified on the matching target runners
  (macOS 15 arm64 / Ubuntu 24.04 x86-64) from local builds on newer hosts
  (e.g. macOS `minos 26.0`), and point deployment/loader facts to the
  release manifest/evidence; `docs_commands_test.rb` asserts the wording.
  Release artifacts remain built on the target runners by #72/#73.
- **FIND-002 (low, status record inconsistency):** roadmap said only
  `#72–#73` stay open while #70 remediation is still open/FAIL. Fix:
  roadmap now says `#70 remediation and #72–#73 stay open` and
  `docs_commands_test.rb` checks roadmap/AGENTS consistency.

Round 2:

- **FIND-001 (medium, manifest evidence attribution):** fresh-clone
  evidence commit in the manifest/logs was inconsistent after the review
  fixes. Fix: fresh-checkout evidence was regenerated at the tested
  revision `7491382…`, the result doc records that revision, and
  `docs_commands_test.rb` asserts the log header matches the result doc.
- **FIND-002 (medium, new evidence local-path metadata):** new evidence
  logs contained checkout/temp/toolchain path metadata. Fix: all tracked
  M4-E evidence logs/JSON are normalized to `<repo>`, `<tmp>`, `<HOME>`;
  `docs_commands_test.rb` scans the evidence directory and rejects local
  path patterns; the manifest security/unknowns note that residual
  historical `docs/results` paths remain in #70's remediation scope.
- **FIND-003 (low, checklist overclaim):** checklist `[x]` claimed both
  native targets while Linux x86-64 was `NOT RUN`. Fix: #71 checklist
  item was reverted to `[ ]`; after attaching the pinned-Spinel native
  workflow run 51889053760 PASS (both targets) it is marked `[x]` with
  the maintainer confirmation/enabling of GitHub private vulnerability
  reporting recorded as a #73 visibility check.

Context items also addressed: M4-C result doc records its refreshed
embedded-inventory notice evidence; README static-registration snippet
notes `ruby -I lib`/`require_relative`; `make dist-clean-runtime
REQUIRE=1` is executed and recorded; README Spinel build recipe targets
and pin paths are checked; local paths in evidence are normalized (no
mixed `$HOME`/`~/`/temp paths).
## Compatibility and maintenance cost

- Adds public docs/examples/onboarding files, one product test for the
  quickstart tool classes, one CRuby-only docs/command test, issue
  templates, and refreshes living-doc notice pins/evidence for the
  updated README/README.dist/CONTRIBUTING/roadmap/AGENTS files.
- Product library behavior (`lib/**`) and version constant are unchanged;
  the packaged source-tree digest remains `021212ef…`.
- Future public-doc edits must refresh the pinned notice digests in
  `tools/notice_inventory.rb` / `tools/embedded_inventory.rb` and rerun
  `docs_commands_test` + `make check`.

## Bounded conclusion

Proven on macOS arm64 local: the public README, quickstart and
independent multi-tool example, stdio client setup, native compilation,
archive/checksum instructions, support matrix/limits/security/
troubleshooting, contributor/security/bug routes, CHANGELOG and v0.1.0
release notes are complete and tested from fresh-checkout and extracted
package layouts on CRuby 4.0.10/3.4.13 and pinned Spinel; both CRuby
checks, the frozen-string-literal oracle, native product tests (21/21),
reference server/client flows, candidate archive inspect/dist-verify/
clean-runtime gates pass. Not proven locally: Linux x86-64 execution;
the native workflow covers native product/package/client flows on that
target, while Linux CRuby-only docs-command controls and fresh-checkout
native quickstart command flows remain unverified there (carried to #73
preflight; checklist #71 remains open), enabling GitHub private
vulnerability reporting, and #70/#73 remediation/publication approvals.
