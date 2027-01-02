# Result: aot_mcp v0.2.0 dual-channel publication and post-release verification

Status: **PASS** — `aot_mcp` v0.2.0 published on GitHub Release and
RubyGems.org from the approved exact staged artifacts, with post-release
verification complete. The frozen candidate at source
`dd3385a210e1434593a5e881c3ccf735d3667f18` was not modified, rebuilt,
substituted or retagged; `v0.1.0` and `v0.1.1` tags/releases/assets remain
unchanged.

Issue: #154 — v0.2.0 release preparation and release tracking; Gate 1
approval comment `8307091035`, Gate 2 approval comment `8307167417`,
RubyGems publication authorization comment `8307212585`.

## Reproduction

- Date: 2027-01-02 (UTC). Host: macOS arm64 (local post-release anonymous
  fetch/install/Bundler/native-archive checks); required target verification
  came from standard GitHub-hosted `ubuntu-24.04` x86-64 and `macos-15` arm64
  runners in main CI and release-candidate workflows.
- Release identity: version `0.2.0`, tag `v0.2.0`, source commit
  `dd3385a210e1434593a5e881c3ccf735d3667f18` (PR #156 release prep + PR #160
  staging-check fix + PR #161 annotated-tag payload fix), source tree
  `d54a485c92c4abeb957f79aa50af5b6b7755b6593b03b92021c47998f894b8d6`.
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  CRuby development/primary/oracle `4.1.0` (`--enable-frozen-string-literal`),
  required CRuby `3.4.13` / `4.0.10` / `4.1.0`; pinned Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (CRuby `4.0.10` build host);
  protocol `2025-11-25`; harness-only ruby-sdk
  `87cb94cc67996bfe15186984e58a128848b20f11` (v1.13.1); MCP Inspector `2.13.0`.
- Candidate run: `release-candidate.yml` run `53294363481` attempt 1, artifact
  `release-candidate-53294363481-1` ID `18465547803`, approval digest
  `214ccdd419d5a194afe7894f5998471fdf974e036d233dd72b270191b0cea9bb`
  (publication eligible true; recorded `2027-01-02T12:38:14Z`; expires
  `2027-01-09T12:38:14Z`).
- Gate 1 draft promotion: `release.yml` run `53299055194` attempt 1
  (preflight `165060509746`, staging-check `165060578920`, publish-draft
  `165060643173`) — success; annotated tag object
  `18498a547a4d3dc171a67a359ce85991326d4e16` (unsigned) targets commit
  `dd3385a210e1434593a5e881c3ccf735d3667f18`; Draft Release `507606118`.
- Draft verification: `tools/release_candidate.rb verify-release --expect
  draft --download-dir /tmp/aot-v020-draft-assets` PASS (14/14 assets).
- Gate 2 GitHub publication: `gh release edit v0.2.0 --draft=false --latest`;
  Release `507606118` published `2027-01-02T12:47:56Z`.
- RubyGems publication: `rubygems.yml` run `53299766876` attempt 1
  (preflight `165062754623`, staging-check `165062842698`, publish-gem
  `165062912265`) — success; record artifact
  `rubygems-publish-record-53299766876-1` ID `18465229602`; action `pushed`,
  `github_release_verified_published: true`, `overwrite_attempted: false`.
  Exact gem: `aot_mcp-0.2.0.gem`, 139,264 B, SHA256
  `aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`.

Representative post-publication commands:

```sh
# GitHub published release verification
gh release download v0.2.0 --repo ttbc-dev/aot_mcp --dir /tmp/aot-v020-published-assets
ruby tools/release_candidate.rb verify-release \
  --staging /tmp/aot-v020-candidate-3 --repo . \
  --repository ttbc-dev/aot_mcp --version 0.2.0 --tag v0.2.0 \
  --source-commit dd3385a210e1434593a5e881c3ccf735d3667f18 \
  --candidate-run-id 53294363481 \
  --candidate-artifact-name release-candidate-53294363481-1 \
  --approval-digest 214ccdd419d5a194afe7894f5998471fdf974e036d233dd72b270191b0cea9bb \
  --expect published --download-dir /tmp/aot-v020-published-assets

# Anonymous GitHub release asset API/latest checks (no Authorization header)
curl -sS -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/ttbc-dev/aot_mcp/releases/tags/v0.2.0
curl -sS -H "Accept: application/vnd.github+json" \
  https://api.github.com/repos/ttbc-dev/aot_mcp/releases/latest

# Anonymous RubyGems fetch / metadata / owners
gem fetch aot_mcp -v 0.2.0 --clear-sources --source https://rubygems.org
curl -sS https://rubygems.org/api/v1/versions/aot_mcp.json
curl -sS https://rubygems.org/api/v2/rubygems/aot_mcp/versions/0.2.0.json
curl -sS https://rubygems.org/api/v1/gems/aot_mcp/owners.json
```

Isolated install/minimal stdio smoke repeated anonymously on CRuby
`3.4.13`, `4.0.10` and `4.1.0` with isolated `GEM_HOME`/`GEM_PATH`, plus
offline/local Bundler install on CRuby `4.1.0`; macOS published archive
extracted and its native binary run with the authored example session.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Gate 1 annotated tag and Draft Release | Tag `v0.2.0` points to exact source; Draft created from approved staging | Run `53299055194` success; tag object `18498a547a4d3dc171a67a359ce85991326d4e16` (`type: tag`, unsigned) targets `dd3385a`; Draft `507606118` `aot_mcp v0.2.0`, 14 assets | PASS | GitHub Actions run `53299055194` / #154 comment `8307139794` |
| Draft asset verification | Downloaded Draft assets match approval package digest/bytes | `verify-release --expect draft` PASS, 14/14 assets; SHA256SUMS digest `eef7cce2…86cd` | PASS | [docs/release-candidate.md](../release-candidate.md), #154 |
| Gate 2 GitHub final publication | Public GitHub Release `v0.2.0`, latest, draft=false, immutable approved assets | Release ID `507606118`, `draft: false`, `prerelease: false`, published `2027-01-02T12:47:56Z`, 14 assets; URL https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.2.0 | PASS | GitHub release API, #154 comment `8307182495` |
| Published release verification | `verify-release --expect published` and anonymous 14/14 asset digest match | PASS (`verified published release v0.2.0 14 assets`); anonymous 14/14 size/SHA256 matched API digests and approved candidate | PASS | GitHub release assets API + anonymous curl download |
| `/releases/latest` | Points to `v0.2.0` | Anonymous API: tag `v0.2.0`, `aot_mcp v0.2.0`, `draft: false`, `published_at: 2027-01-02T12:47:56Z` | PASS | GitHub releases/latest API |
| RubyGems publication | Exact staged gem pushed via OIDC Trusted Publishing; no overwrite/yank | Run `53299766876` success, action `pushed`, gem sha `aa50cf5b…1a97`, `github_release_verified_published: true`, `overwrite_attempted: false` | PASS | `rubygems-publish-record-53299766876-1` / GitHub Actions run `53299766876` |
| RubyGems public version metadata | Version `0.2.0` visible, sha match, not yanked, canonical metadata, zero deps, owners include 260603 | API versions/v2: `0.2.0` sha `aa50cf5b…1a97`, `yanked: false`, created `2027-01-02T12:51:23.730Z`, ruby `>= 3.4`, `MIT`/`Apache-2.0`, authors `TTBC`, zero runtime/development deps, canonical metadata; owners `shimpeiws` id `260603`; gem/version pages HTTP 200 | PASS | RubyGems API responses (recorded in #154) |
| Anonymous `gem fetch` | Fetch exact approved gem bytes | `aot_mcp-0.2.0.gem` 139,264 B SHA256 `aa50cf5b…1a97` matches approved candidate | PASS | Local anonymous fetch in `/tmp/aot-postrel/fetch` |
| Isolated gem install, require, minimal stdio server smoke | Install + require 0.2.0 + serve 3-reply session on all supported CRuby patches | CRuby 3.4.13 / 4.0.10 / 4.1.0: `Successfully installed aot_mcp-0.2.0`; require version `0.2.0`; minimal echo server exit 0, 3 replies, zero stderr, serverInfo.version `0.2.0`, `echo:ok` | PASS | Local post-release verification in `/tmp/aot-postrel/r-<version>` |
| Bundler compatibility | `gem "aot_mcp", "0.2.0"` resolves/installs/loads | CRuby 4.1.0 `bundle install` + `bundle exec ruby -e 'require "aot_mcp"'` → `0.2.0` | PASS | `/tmp/aot-postrel/bundler` |
| Public macOS arm64 native archive | Extract, verify binary SHA256 against manifest, run authored session | Binary SHA256 `06f87695…5aed` matches manifest; `./bin/mcp-example-server < examples/session.jsonl` exit 0, 5 JSON replies, zero stderr, serverInfo.version `0.2.0`, `echo:clean-smoke` | PASS | Downloaded `mcp-example-server-0.2.0-darwin-arm64.tar.gz` (1,427,935 B, `482918ac…39dc`) |
| Public Linux x86-64 native archive | Download, extract, verify ELF identity and manifest binary SHA256 | ELF 64-bit x86-64 dynamically linked stripped binary; binary SHA256 `5c3b3547…6ef7` matches manifest; manifest source commit `dd3385a` and version `0.2.0`; local execution **NOT RUN** (no Linux host); required `ubuntu-24.04` target CI evidence PASS | PASS (identity); NOT RUN (local execution) | Downloaded `mcp-example-server-0.2.0-linux-x86_64.tar.gz` (1,841,200 B, `01e3bc52…b8db`) |
| Public docs/license links | Public tag/release/docs/license/RubyGems URLs accessible | 12 public URLs checked anonymously: all HTTP 200 (release tag, README, CHANGELOG, release notes, API reference, installation, LICENSE-MIT/APACHE, NOTICE, THIRD_PARTY, RubyGems gem/version pages) | PASS | Anonymous curl HTTP status checks |
| Frozen historical releases | `v0.1.0` and `v0.1.1` tags/releases/assets unchanged | `v0.1.0` release `502346831`, `v0.1.1` release `504682122` unchanged; `v0.1.1` gem remains `b6c23331…937d`; RubyGems versions show `0.2.0` and `0.1.1` only | PASS | GitHub release API + RubyGems versions API |
| Main CI at release source | Required CI green at exact source `dd3385a` | Scaffold run `53290351410` PASS; Native run `53290351408` PASS (linux/darwin/m3-readiness) | PASS | GitHub Actions runs `53290351410` / `53290351408` |

Approved artifact digests (published bytes, verified unchanged after
publication):

- GitHub Release `v0.2.0` (Release ID `507606118`, 14 assets):
  - `mcp-example-server-0.2.0-darwin-arm64.tar.gz` — 1,427,935 B
    `482918ac5f22e687cf0803a67f14493602f4886e82f752cbd4df704527b139dc`
  - `mcp-example-server-0.2.0-linux-x86_64.tar.gz` — 1,841,200 B
    `01e3bc526c3ae4a843ba2f249cd4213d864c09ba222bd46eb8d6f3e8d00fb8db`
  - `RELEASE_NOTES.md` — 16,973 B
    `b850fa2be3317bf67cce833e7a51225f4471e2a5b34d1e31ff310c114860f591`
  - `release-manifest.json` — 5,908 B
    `d5593cb2a7275a15898f01c0172d96e2218aa512aaa946509964955bc1342f29`
  - `SHA256SUMS` — 1,126 B
    `eef7cce27c013ad47f65c69c0751f9e9b29854af1d080c5e6e30e0e37e2e86cd`
  - 9 license/notice assets match approved candidate digests (see release
    notes / approval package).
- RubyGems:
  - `aot_mcp-0.2.0.gem` — 139,264 B
    `aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`
  - staged manifests/SHA256SUMS/install reports remain in candidate staging
    artifact `release-candidate-53294363481-1` (candidate verifier evidence).

## Compatibility and maintenance cost

- Publication used the mandatory #126 byte-bound flow end to end: candidate
  staging/digest verification → Gate 1 approval → annotated tag + Draft
  Release (`release.yml`) → independent Draft verification → Gate 2 approval
  → GitHub final publication → separate explicit RubyGems authorization →
  `rubygems.yml` OIDC Trusted Publishing. No publication-mode rebuild,
  substitution, retag, overwrite or yank occurred.
- Publication was executed after two minimal release-control fixes (PR #160
  staging-check invocation, PR #161 git/tags payload), each with main CI and
  a regenerated candidate; prior candidate approvals were never reused.
- The published `RELEASE_NOTES.md` asset is the immutable snapshot from
  source `dd3385a` and contains the release-preparation status wording; the
  living repository release notes are updated after publication as with
  `v0.1.0`/`v0.1.1`. Public asset bytes are unchanged.
- `v0.1.0`/`v0.1.1` historical records/assets remain immutable; `v0.2.0`
  release is now the latest public GitHub release and current RubyGems
  version.

## Bounded conclusion

`aot_mcp` v0.2.0 is published on GitHub Release (tag `v0.2.0`, commit
`dd3385a210e1434593a5e881c3ccf735d3667f18`, 14 verified assets, `/releases/latest`
= `v0.2.0`) and RubyGems.org (`aot_mcp` 0.2.0, SHA256
`aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`, owner
`260603`). Anonymous fetch/install, Bundler, minimal stdio server smoke on
CRuby 3.4.13/4.0.10/4.1.0, public macOS archive native smoke, Linux archive
identity, public docs/license links, and historical release immutability are
PASS. Local Linux archive execution is NOT RUN (no Linux host; required
`ubuntu-24.04` CI evidence PASS). Release tracking issue #154 carries the
full Gate 1/Gate 2/publication approval and verification trail.
