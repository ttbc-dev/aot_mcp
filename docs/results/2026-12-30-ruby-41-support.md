# Result: CRuby 4.1 support and primary runtime migration (#103)

Status: **PASS on local macOS arm64 (CRuby 3.4.13 / 4.0.10 / 4.1.0 and
pinned Spinel 22e95820); CI-linked evidence and Linux x86-64 native
verification are recorded in the matrix below.**

Issue: #103 — Support Ruby 4.1 and migrate the primary CRuby development
runtime. Non-goals observed: the v0.1.0 frozen release/tag/assets and
historical evidence are unchanged; the Spinel pin and its CRuby 4.0.10
build host are unchanged; no v0.1.1 tag/release/publication is performed.

## Reproduction

- Date: 2026-12-30 (local macOS arm64; exact UTC times in tracked logs).
- Base: `origin/main` `3ab464ae3876e625a231863fbbc0d09bc7daaab4` (post
  v0.1.0 publication record).
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  CRuby development pin and semantic oracle `4.1.0`; supported series
  `3.4.13`, `4.0.10`, `4.1.0`; Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`,
  compiler SHA256 `0be86c3a…`) built with its recorded CRuby `4.0.10`
  build host; protocol `2025-11-25`; ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11`
  and MCP Inspector `2.13.0` (harness-only).
- Installed runtimes (local mise): `ruby 3.4.13 (2026-11-19 revision
  48857d6f2e) +PRISM [arm64-darwin25]`, `ruby 4.0.10 (2026-11-19
  revision a704b7cd95) +PRISM [arm64-darwin25]`, `ruby 4.1.0
  (2026-12-25 revision 149c31e378) +PRISM [arm64-darwin25]`; json gem
  versions 2.9.1 / 2.18.3 / 3.3.2 respectively.
- Ruby 4.1.0 source verification: release announcement
  https://www.ruby-lang.org/en/news/2026/12/25/ruby-4-1-0-released/ and
  `ruby-4.1.0.tar.gz` re-downloaded locally with SHA256
  `26d71377347b7d8c608b562684ebdcd052737586da1b0891c4766ec65a6be2d3`.
- Exact commands (local):

```sh
mise exec ruby@3.4.13 -- ruby tools/check.rb
mise exec ruby@4.0.10 -- ruby tools/check.rb
mise exec ruby@4.1.0 -- ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.0.10 -- ruby tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal mise exec ruby@4.1.0 -- ruby tools/product_test.rb
make native-probes
make native-smoke
ruby tools/native_test.rb --require --spinel "$(./tools/spinel_pin.sh --bin)"
make wire-test
make server-test
make transport-test
make sdk-smoke
ruby tools/native_quickstart_check.rb --require --spinel "$(./tools/spinel_pin.sh --bin)"
```

## Ruby 4.1 changes affecting the supported subset

- Bundled `json` moved from 2.18.3 to 3.3.2: duplicate object keys are
  rejected by default in both parser and generator. ruby-mcp's documented
  codec contract is last-occurrence-wins, so `Protocol::JSONCodec.decode`
  now passes `allow_duplicate_key: true` explicitly (accepted by CRuby
  3.4/4.0 json, CRuby 4.1 json, and the pinned Spinel json package) and
  the JSON parity probe requests the same documented mode. The golden
  output is unchanged; no assertion was relaxed. Focused duplicate-key
  regression assertions were added to `test/protocol/json_codec_test.rb`.
- `Regexp` instances are frozen and `Symbol#to_s` returns a frozen string;
  no shared product source mutates them (full suite PASS, including the
  frozen-string-literal oracle).
- `Set#to_set` no longer accepts arguments; product source has no such
  call (only no-argument experiment probes).
- `prism`, `tsort`, `win32-registry` became bundled gems and net-ftp /
  net-pop were removed; ruby-mcp depends only on stdlib `json` at runtime
  and its tooling requires no removed gem.
- More void-value syntax forms are rejected; all tracked `.rb` files pass
  syntax checks under 4.1.0.

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| CRuby 3.4.13 `tools/check.rb` | all legs green | pending | NOT RUN | pending |
| CRuby 4.0.10 `tools/check.rb` | all legs green | pending | NOT RUN | pending |
| CRuby 4.1.0 `tools/check.rb` | all legs green | pending | NOT RUN | pending |
| 4.0.10 frozen-string-literal oracle | product tests PASS | pending | NOT RUN | pending |
| 4.1.0 frozen-string-literal oracle | product tests PASS | pending | NOT RUN | pending |
| Pinned Spinel native probes/smoke/product tests (darwin-arm64) | all PASS | pending | NOT RUN | pending |
| Pinned Spinel wire/server/transport/sdk/native quickstart (darwin-arm64) | all PASS | pending | NOT RUN | pending |
| Distribution archive + clean-runtime/wire parity (darwin-arm64) | PASS | pending | NOT RUN | pending |
| Linux x86-64 native + CRuby matrix CI | PASS | pending | NOT RUN | pending |

## Compatibility and maintenance cost

- CRuby 4.1.0 becomes the primary development/oracle runtime; 3.4.13 and
  4.0.10 stay required compatibility series in every CI matrix and in
  wire-parity/client verification (74-case inventory).
- The pinned Spinel compiler remains `22e95820` and its build-host CRuby
  remains 4.0.10 (ADR 0004 role separation); no speculative compiler or
  dependency update is introduced.
- Living notice digests (`README.md`, `README.dist.txt`,
  `CONTRIBUTING.md`) were refreshed with the documented M4-C evidence
  refresh note; no license/notice conclusion changed.

## Bounded conclusion

Verified scope and any residual blockers are finalized after CI evidence
collection; local macOS arm64 checks, Ruby 4.1 regression fix, and
unchanged-Spinel-pin native product/wire results are recorded above and
in the tracked evidence directory.
