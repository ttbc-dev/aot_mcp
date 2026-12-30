# Changelog

All notable changes to ruby-mcp are documented here. The project follows
semantic versioning for the 0.x line: breaking changes are permitted
during 0.x and are recorded with migration notes; patch releases preserve
documented behavior. The initial public release `v0.1.0` was published
on 2026-12-29.

## v0.1.1 — draft, not published (pending maintainer approval)

Status: preparation for the next release. **`v0.1.1` is not published,
the RubyGem `ruby-mcp` is not available on RubyGems.org, and no GitHub
release has been created.** Publication requires the explicit v0.1.1
approval package and a final common-candidate rebuild/re-verification.
The frozen `v0.1.0` release is unchanged. Draft notes:
[docs/release-notes/v0.1.1.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/release-notes/v0.1.1.md).

### Added

- CRuby **4.1.x** support (tested patch 4.1.0), verified by the complete
  CRuby check suite, native product tests and wire parity against the
  unchanged pinned Spinel compiler on macOS arm64 and Linux x86-64
  ([docs/results/2026-12-30-ruby-41-support.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/results/2026-12-30-ruby-41-support.md)).
- Pure-Ruby RubyGem `ruby-mcp` (`require "ruby_mcp"`) with an explicit,
  deterministic allowlist (`packaging/gem_files.txt`), single-source
  version derivation from `RubyMCP::VERSION`, `required_ruby_version >=
  3.4`, MIT OR Apache-2.0 (TTBC) metadata, repository/docs/changelog/
  issues/security metadata, MFA-required marker and zero gem runtime
  dependencies (Ruby stdlib `json` default gem only).
- Fail-closed gem packaging verification
  (`tools/gem_package.rb`: metadata, dependency, content/digest,
  allowlist/public-surface, packaged-link, private-reference and
  license/notice checks) and isolated
  install/wire/uninstall/reinstall/Bundler verification
  (`tools/gem_install_test.rb`, including the pinned real ruby-sdk client).
- RubyGems staging and publication gate (`tools/gem_release.rb`) with
  exact artifact binding, SHA256SUMS, explicit `authorize-rubygems`
  authorization, protected `release` environment, OIDC Trusted
  Publishing support and token redaction; dispatch-only `rubygems.yml`
  workflow. Existing native archive/source workflow remains independent
  of RubyGems.
- Packaging negative controls (unexpected/forbidden/private-ref files,
  version mismatch, dependency metadata mismatch, digest/content/notice/
  manifest/link tamper, stale-output cleanup, missing/failed install
  reports, staging symlink rejection).
- Installation documentation and v0.1.1 release-notes draft; RubyGems
  name/namespace investigation (read-only) and approval package draft.

### Changed

- Primary development pin (`.ruby-version`, `docs/pins/toolchain.json`)
  and the frozen-string-literal semantic oracle migrated to CRuby 4.1.0;
  CRuby 3.4.13 and 4.0.10 remain required compatibility series and CI
  matrix legs. The Spinel compiler build host stays CRuby 4.0.10 and the
  Spinel pin (`22e9582018369e9156ac36a2ccf599dede7916c3`) is unchanged.
- `RubyMCP::Protocol::JSONCodec` explicitly requests the documented
  duplicate-key last-wins parser behavior so CRuby 4.1's bundled `json`
  3.x stricter default does not change protocol behavior across CRuby
  3.4/4.0/4.1 or pinned Spinel.
- Required distribution-evidence inventory extended to the 3-series
  (3.4.13/4.0.10/4.1.0) wire and real-client legs (74 cases).
- Version constant `RubyMCP::VERSION` is `0.1.1` for the v0.1.1
  preparation (v0.1.0 tag/assets remain immutable); test fixtures that
  assert the runtime version follow it.
- Documented the distinction between gem package name `ruby-mcp` and
  require name `ruby_mcp`; retained source checkout and pinned-Spinel
  native example archive workflows unchanged.

### Breaking changes and migration

- None planned for the documented v0.x public consumer API; gem usage is
  an additional optional distribution path. RubyGems publication is
  pending maintainer approval and is not available until announced after
  public verification.

### Known limitations

- Synchronous execution, completed-ID sender obligation, MCP 2025-11-25
  stdio tools subset, fixed example-server scope, and platform/ABI limits
  remain as documented for v0.1.0.
- CRuby 4.1.x is verified by issue #103; the final combined v0.1.1
  candidate must still be rebuilt and re-verified before approval.
- RubyGems versions are non-overwritable; yank/retag/republish is not a
  workaround. Publication/ownership/name claim changes require explicit
  maintainer authorization.

## v0.1.0 — published 2026-12-29

Release notes: [docs/release-notes/v0.1.0.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/release-notes/v0.1.0.md).
Published on GitHub at tag `v0.1.0` (source commit
`1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`, tree
`f627738d29428907427f6072b87bd4fe05adf5c8`) from the verified
`release-draft` staging artifact without rebuild or asset substitution:
https://github.com/ttbc-dev/ruby-mcp/releases/tag/v0.1.0. The repository
version constant `RubyMCP::VERSION` is `0.1.0`, and asset names and
`serverInfo.version` follow it. Final published asset sizes/SHA256
identities and post-release verification evidence are recorded in
[docs/results/2026-12-29-m4-g-release-publication.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/results/2026-12-29-m4-g-release-publication.md).

### Added

- Independent MCP **2025-11-25** stdio tools server library for Ruby with
  zero runtime dependencies (Ruby standard library `json` only).
- Public `RubyMCP::Server` consumer API: eager server metadata
  validation, static tool registration/sealing, bounded schema-validated
  dispatch and one-connection stdio serving; documented advanced building
  blocks (`ToolRegistry`, `ToolDispatch`, `Transport::Stdio`,
  `Session::Lifecycle`, `Session::RequestTracker`,
  `Protocol::{JSONCodec, Envelope, Payload, Boundary}`,
  `Schema::{Definition, Validator}`) frozen for v0.x in
  [docs/api-reference.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/api-reference.md).
- Bounded JSON Schema 2020-12 subset for tool input/output declarations
  and instance validation, with explicit rejection of unsupported
  keywords/dialects and bounded evaluation.
- Bounded LF-delimited stdio transport (1 MiB input frame, 8 MiB output
  reply bound, sanitized error channels) and synchronous session
  lifecycle/outstanding-request accounting (no lifetime completed-ID
  history).
- Reference three-tool consumer example (`examples/stdio_server.rb`:
  `echo`, `status`, `word_count`) and an independently authored two-tool
  quickstart example (`examples/quickstart_server.rb`: `add`, `repeat`).
- Native compilation with the pinned Spinel toolchain
  (`22e9582018369e9156ac36a2ccf599dede7916c3`) for macOS 15 arm64 and
  Ubuntu 24.04 x86-64, plus deterministic native example archives with
  build identity manifest, license/notice/provenance files and checksum
  verification instructions.
- Public documentation and contributor onboarding: README quickstart and
  support matrix, stdio client setup, build/test commands, limits,
  unsupported features, troubleshooting, contribution guide, bug/security
  reporting routes, API reference, attribution and release notes.

### Changed

- Adopted project license: **MIT OR Apache-2.0** (either license at the
  user's option), Copyright (c) 2026 TTBC, with third-party/embedded
  component notices separated under `NOTICE`, `THIRD_PARTY.md`,
  `licenses/` and `docs/provenance-audit.md`.
- Product distribution archives now stage reviewed license, notice and
  provenance files and run source/archive notice inventory checks.

### Breaking changes and migration

- Initial release: none. Future 0.x breaking changes will be listed here
  with migration notes.

### Known limitations

- Synchronous single-reader/single-writer execution: one handler at a
  time; `ping` during long/blocked work, cancellation during work and EOF
  observation while a handler runs are not prompt/concurrent; no
  library-enforced handler deadline.
- Completed request-ID reuse is not detected: a client MUST NOT reuse an
  ID in a session; the server offers no lifetime detection or replay
  protection.
- Protocol subset: MCP 2025-11-25 stdio tools server only; text content
  only; single-page `tools/list`; no HTTP/SSE, OAuth, client features,
  resources, prompts, sampling, tasks or newer protocol generations.
- Supported platforms/runtimes: CRuby 3.4.x and 4.0.x (tested 3.4.13/4.0.10)
  and pinned Spinel macOS 15 arm64 / Ubuntu 24.04 x86-64 only; no
  RubyGems publication for v0.1.0.
- Consumers own tool authorization/access control, rate limits, result
  sizing, handler resource limits and any filesystem/network access.
- Embedded Spinel/mruby/ruby/json components keep their own licenses and
  notices; see [NOTICE](https://github.com/ttbc-dev/ruby-mcp/blob/main/NOTICE) and [THIRD_PARTY.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/THIRD_PARTY.md).
  The project is not affiliated with or endorsed by the MCP project,
  Spinel, mruby or ruby/json.
