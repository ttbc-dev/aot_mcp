# Result: M4-G v0.1.0 Gate 2 publication and post-release verification (#73)

Status: **PASS — ruby-mcp `v0.1.0` published on GitHub; all post-release
verification checks PASS; issue #73 completion criteria satisfied.**
Repository is public; tag `v0.1.0` points to the approved frozen source
commit; the GitHub release has the approved 14 assets with matching
sizes/SHA256. No rebuild, substitution, retag or external package
registry publication was performed.

Issue: #73 — reconcile M4-A through M4-F and M3 carried conditions,
complete Gate 1/Gate 2 execution, publish the first approved OSS release
and verify the published artifacts.

## Reproduction and approval trail

- Date: 2026-12-29 (UTC).
- Approved frozen candidate: version `0.1.0`, tag `v0.1.0`, source
  commit `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`, Git tree
  `f627738d29428907427f6072b87bd4fe05adf5c8`, packaged source closure
  `2c9c5d45bc55ed277b0807ca4f521a5d88c4a147855bfa9506647c50ae500f58`,
  license MIT OR Apache-2.0.
- Gate 1 approval record:
  https://github.com/ttbc-dev/ruby-mcp/issues/73#issuecomment-8182967722
- Gate 1 execution / post-visibility verification record:
  https://github.com/ttbc-dev/ruby-mcp/issues/73#issuecomment-8183020541
- Gate 2 approval record:
  https://github.com/ttbc-dev/ruby-mcp/issues/73#issuecomment-8185243542
- Release workflow run: `52510912383` (attempt 1, `release-draft`), URL
  https://github.com/ttbc-dev/ruby-mcp/actions/runs/52510912383
- Staging artifact: `release-staging`, artifact ID `18143735773`,
  artifact ZIP SHA256
  `120f4f47b40dd4be3fb5cd67626f9af70168b179805dcb0787125ed09de64ef4`
- Staged `release-manifest.json` SHA256:
  `27e8ce4ff9a289ccf71795014fc8817d48d17d54fda42c9949fde1aa34ca955d`;
  staged `SHA256SUMS` SHA256:
  `8abeb1e63032fd56539fa9d1353db2196043c20112e87a560f02a4f56e225519`.

Infrastructure note: the first dispatch run `52504797665` (attempts 1
and 2) had `build (darwin-arm64, macos-15)` cancelled without running
after a 15-minute queue because the GitHub-hosted macOS arm64 runner
could not be acquired under capacity constraints; its Linux build
succeeded but verify/readiness/promote/publish-draft were skipped and no
staging artifact was produced. It was not a candidate or workflow-check
failure; the approved staging run `52510912383` is the only Gate 2
staging artifact.

## Gate 1 and Gate 2 execution

| Step | Result | Evidence |
| --- | --- | --- |
| Gate 1 approval recorded before visibility change | **PASS** | Issue comment `8182967722` |
| Pre-visibility delta check (main/refs/GitHub surfaces/CI inventory) | **PASS** | Issue comment `8183020541` |
| Repository visibility change `private` → `public` | **PASS** | Unauthenticated API `private:false`, `visibility:public` |
| Protected `release` environment created/verified (`shimpeiws`, `prevent_self_review:false`, `can_admins_bypass:false`, `main` branch policy only, wait timer 0, secrets 0) | **PASS** | `release_environment_gate.rb` PASS; issue comment `8183020541` |
| GitHub private vulnerability reporting enabled/verified | **PASS** | API `{"enabled":true}`; `SECURITY.md` fallback retained |
| Post-visibility anonymous access, Actions settings, webhook policy maintained | **PASS** | Issue comment `8183020541` |
| Gate 2 approval recorded | **PASS** | Issue comment `8185243542` |
| Approved staging identity re-verified before tag/environment action (14/14 assets, ZIP, manifest, SHA256SUMS, source commit/tree/closure, version/tag/mode) | **PASS** | gate verification against staging artifact `18143735773` |
| Tag `v0.1.0` created and pushed at exact frozen commit | **PASS** | [tag ref JSON](2026-12-29-m4-g-release-publication/tag-ref-v0.1.0.json) — `refs/tags/v0.1.0` object `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0` (`commit`) |
| Protected `release` environment approved only for this run's `publish-draft` job | **PASS** | `publish-draft` job ran 2026-12-29T12:19:58Z..12:20:16Z |
| `publish-draft` completed and created Draft Release from exact staged bytes | **PASS** | [release run JSON](2026-12-29-m4-g-release-publication/release-draft-run-52510912383.json) — overall run success |
| Draft Release pre-publish verification (14/14 assets sizes/SHA256, tag `v0.1.0`, draft=`true`, release notes body byte-identical to staged `RELEASE_NOTES.md`) | **PASS** | Draft release id `502346831` |
| GitHub Release `v0.1.0` published (draft=`false`) | **PASS** | Published 2026-12-29T12:21:16Z; https://github.com/ttbc-dev/ruby-mcp/releases/tag/v0.1.0 |

## Published release identity

- Release id: `502346831`; tag: `v0.1.0`; name: `ruby-mcp v0.1.0`;
  draft `false`; prerelease `false`; published_at
  `2026-12-29T12:21:16Z`; URL
  https://github.com/ttbc-dev/ruby-mcp/releases/tag/v0.1.0
- Source commit/tree: `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0` /
  `f627738d29428907427f6072b87bd4fe05adf5c8`
- Release notes body SHA256:
  `6efd38bfd4fe425d4df527c9e672a6425a1b9c99d5d3ab704c4a197d41dde5bd`
  (byte-identical to the staged `RELEASE_NOTES.md` and the tracked
  `docs/release-notes/v0.1.0.md`)
- Published metadata: [published-release.json](2026-12-29-m4-g-release-publication/published-release.json)
  and [published-assets.txt](2026-12-29-m4-g-release-publication/published-assets.txt)

### Published assets (14/14, anonymous re-download verified)

| Asset | Bytes | SHA256 |
| --- | ---: | --- |
| `mcp-example-server-0.1.0-darwin-arm64.tar.gz` | 1,131,506 | `6e6499f7caf01a0f9816942205ee6f66244201e952791a518268da13a0ec7938` |
| `mcp-example-server-0.1.0-linux-x86_64.tar.gz` | 1,548,746 | `1ec3a46c098e47509a546d3c2265d3232c5aa6c523b7dc776f1dde305081de74` |
| `RELEASE_NOTES.md` | 8,462 | `6efd38bfd4fe425d4df527c9e672a6425a1b9c99d5d3ab704c4a197d41dde5bd` |
| `LICENSE-MIT` | 1,061 | `dca28a81932125e1cba031e716e84385aa4b8184cb25b646140432def392f8df` |
| `LICENSE-APACHE` | 11,358 | `cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30` |
| `NOTICE` | 4,390 | `886274febc96ff218025dfdd3167d9d4b40275f9884a7c2443d9a162bec3138e` |
| `THIRD_PARTY.md` | 11,281 | `d056a37d39de85be83693a1ddeb9fb9ec0bf1e94eee9367da89de6e4ca6b59b1` |
| `spinel-MIT.txt` | 1,081 | `a5584a3689ec35004d1f33c8bc13d0495c36541bb42acae922532c3841b59f86` |
| `mruby-MIT.txt` | 1,061 | `07dc3c033f3f0ee600f76ac52211a04cbb67e722f8da44767687e86151586170` |
| `ruby-json-COPYING.txt` | 2,502 | `f5eb1b2956d5f7a67b2e5722a3749bc2fe86f9c580f2e3f5a08519cf073b5864` |
| `ruby-json-BSDL.txt` | 1,291 | `36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0` |
| `ruby-json-LEGAL.txt` | 707 | `e888ee7fedf28a18fa722ab3fb698c4fe722b92fcbfe3d21fb338446c8edfcc7` |
| `release-manifest.json` | 5,908 | `27e8ce4ff9a289ccf71795014fc8817d48d17d54fda42c9949fde1aa34ca955d` |
| `SHA256SUMS` | 1,126 | `8abeb1e63032fd56539fa9d1353db2196043c20112e87a560f02a4f56e225519` |

## Post-release verification

| Check | Expected | Observed | Result |
| --- | --- | --- | --- |
| Anonymous repository access | public repo accessible without credentials | API `private:false, visibility:public`; HTML 200; anonymous clone at `v0.1.0` succeeded at `1c701a8` | **PASS** |
| Anonymous tag target | `v0.1.0` resolves to approved source commit | anonymous `git ls-remote` and API: `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0` (`commit`); tree `f627738d…` | **PASS** |
| Anonymous release access | published release visible without credentials | API `draft:false, prerelease:false`, 14 assets, published_at `2026-12-29T12:21:16Z`; release HTML 200 | **PASS** |
| Published assets re-download | all 14 published assets match approved sizes/SHA256 | Anonymous download of all 14 assets from `browser_download_url`; 14/14 sizes and SHA256 match | **PASS** |
| macOS arm64 native archive | extract and run published archive on macOS arm64 | Binary SHA256 `3b10235c…` matches manifest; session produced 5 expected MCP responses (`serverInfo.version` `0.1.0`); packaged Ruby example ran under CRuby 4.0.10 | **PASS** |
| Linux x86-64 native archive | extract and run published archive on Linux x86-64 / glibc ≥ 2.38 | Binary SHA256 `6b5b660e…` matches manifest; ELF x86-64; ran in `ubuntu:24.04` x86_64 container (glibc 2.39) with 5 expected MCP responses | **PASS** |
| Fresh public source checkout quickstart | README commands work from anonymous clone of tag `v0.1.0` on both supported CRuby series | CRuby 3.4.13 and 4.0.10 examples produced expected authored replies (`serverInfo.version` `0.1.0`); pinned-Spinel fresh-checkout quickstart both examples PASS | **PASS** |
| Public source check / docs links | CRuby check and Markdown links pass on fresh public tag checkout | CRuby 4.0.10 `ruby tools/check.rb`: `check: all green` (includes doc links); README/LICENSE/NOTICE/release-notes raw URLs HTTP 200 | **PASS** |
| Published documentation / license links | README, release notes, license, NOTICE links resolve publicly | raw `README.md`, `LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE`, `docs/release-notes/v0.1.0.md` at `v0.1.0` HTTP 200; check.rb doc links PASS | **PASS** |
| Post-release CI | GitHub-hosted CI active/green on released source and release workflow | Scaffold `52479077421` and Native `52479077376` at `1c701a8` success; release workflow `52510912383` success; workflows active | **PASS** |
| Known limitations / disclosures | README and release notes disclose support limits and consumer responsibilities | unchanged released docs disclose synchronous execution, completed-ID sender obligation, protocol subset, platform/ABI and harness-only limits | **PASS** |

## Compatibility and maintenance cost

- `v0.1.0` is the first supported OSS release; immutable tag/assets are
  published at the frozen source commit. Any follow-up fix requires a
  new release with fresh evidence; published tag/assets must not be
  mutated.
- Accepted support limits and disclosures remain as recorded in the
  release notes/README (CRuby 3.4.x/4.0.x, pinned Spinel macOS 15 arm64
  and Ubuntu 24.04 x86-64; MCP 2025-11-25 stdio tools subset; synchronous
  execution; no RubyGems publication).
- Post-release maintenance evidence for this change set: candidate checks,
  Gate 1/Gate 2 execution, publication and post-release downloads all
  passed; no unknown license or public-surface blocker remains.

## Bounded conclusion

`ruby-mcp` `v0.1.0` is publicly released at tag `v0.1.0` →
`1c701a81bbf7562d5c2d7a12ce4dab8df81179b0` with the approved 14
published assets matching the staged manifest/SHA256SUMS digests.
Post-release anonymous access, asset re-verification, macOS arm64 and
Linux x86-64 native archive execution, CRuby 3.4.13/4.0.10 public
quickstarts, documentation/license links and GitHub-hosted CI checks all
PASS. Issue #73 completion criteria are satisfied.
