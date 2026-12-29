# Changelog

All notable changes to ruby-mcp are documented here. The project follows
semantic versioning for the 0.x line: breaking changes are permitted
during 0.x and are recorded with migration notes; patch releases preserve
documented behavior. The initial public release `v0.1.0` was published
on 2026-12-29.

## Unreleased (targeted for v0.1.1)

### Added

- CRuby **4.1.x** support (tested patch 4.1.0), verified by the complete
  CRuby check suite, native product tests and wire parity against the
  unchanged pinned Spinel compiler on macOS arm64 and Linux x86-64
  ([docs/results/2026-12-30-ruby-41-support.md](docs/results/2026-12-30-ruby-41-support.md)).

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

### Breaking changes and migration

- None. Existing v0.1.0 protocol, API and distribution behavior is
  preserved; v0.1.0 published artifacts are unchanged.

## v0.1.0 — published 2026-12-29

Release notes: [docs/release-notes/v0.1.0.md](docs/release-notes/v0.1.0.md).
Published on GitHub at tag `v0.1.0` (source commit
`1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`, tree
`f627738d29428907427f6072b87bd4fe05adf5c8`) from the verified
`release-draft` staging artifact without rebuild or asset substitution:
https://github.com/ttbc-dev/ruby-mcp/releases/tag/v0.1.0. The repository
version constant `RubyMCP::VERSION` is `0.1.0`, and asset names and
`serverInfo.version` follow it. Final published asset sizes/SHA256
identities and post-release verification evidence are recorded in
[docs/results/2026-12-29-m4-g-release-publication.md](docs/results/2026-12-29-m4-g-release-publication.md).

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
  [docs/api-reference.md](docs/api-reference.md).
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
  notices; see [NOTICE](NOTICE) and [THIRD_PARTY.md](THIRD_PARTY.md).
  The project is not affiliated with or endorsed by the MCP project,
  Spinel, mruby or ruby/json.
