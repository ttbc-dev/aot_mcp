# Changelog

All notable changes to aot_mcp are documented here. The project follows
semantic versioning for the 0.x line: breaking changes are permitted
during 0.x and are recorded with migration notes; patch releases preserve
documented behavior, except an explicitly maintainer-approved and
migration-documented breaking change (the v0.1.1 issue #124 rename). The
initial public release `v0.1.0` was published
on 2026-12-29 under the pre-rename `ruby-mcp` project name; its historical
record below is retained unchanged.

## v0.2.0 — published 2027-01-02

Status: **published on 2027-01-02 (UTC) on GitHub Release and
RubyGems.org** from the approved exact staged artifacts at tag `v0.2.0`
(source commit `dd3385a210e1434593a5e881c3ccf735d3667f18`, tree
`d54a485c92c4abeb957f79aa50af5b6b7755b6593b03b92021c47998f894b8d6`):
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.2.0 and
https://rubygems.org/gems/aot_mcp. The RubyGem is `aot_mcp` `0.2.0`
(139,264 B, SHA256
`aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`);
the GitHub release has 14 verified assets. This section records the
integrated v0.2.0 source surface from issues #115–#119, the
reconciliation gate #120 and the v0.2.0 release preparation tracked in
issue #154. Maintainer decisions (2027-01-02, new approval record in
issue #120 and tracking issue #154) approve the implemented/verified
Public API, compatibility policy and migration notes (#114–#120 and
related ADRs), defer the #113 / ADR 0011 bounded non-regexp JSON Schema
expansion beyond v0.2.0 to v0.3.0 or later, and approve the documented
remaining limitations. Publication ran under the protected `release`
environment with short-lived OIDC Trusted Publishing and the separate
Gate 1/Gate 2 and RubyGems channel approvals recorded in issue #154;
no artifact was rebuilt, substituted or retagged after approval. Release
notes and publication evidence:
[docs/release-notes/v0.2.0.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.2.0.md),
[docs/results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md)
and
[docs/results/2027-01-01-v020-j-integration.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-j-integration.md).
The published v0.1.0 and v0.1.1 entries below remain unchanged.

### Added

- Bounded `tools/list` pagination (issue #115): optional
  `Server.new(page_size: 1..256)` defaulting to `256` (single page for
  every legal registry), `ToolRegistry#list_result(cursor:, page_size:)`,
  `ToolRegistry::InvalidCursorError`, and opaque deterministic stateless
  server-issued `nextCursor` values (offset/page-size/fingerprint/
  integrity check, no server history). Default output shape is
  preserved; invalid/empty/forged/foreign/wrong-type/wrong-page-size
  cursors return `-32602` with exact ID and no handler invocation.
- Five 2025-11-25 result content block types and bounds (issue #116):
  `Payload` value classes `ImageContent`, `AudioContent`,
  `ResourceLink`, `TextResourceContents`, `BlobResourceContents`,
  `EmbeddedResource`; constants `MAX_CONTENT_BLOCKS = 256`,
  `MAX_CONTENT_BLOCK_BYTES = 1_048_576`,
  `MAX_CONTENT_TOTAL_BYTES = 4_194_304`; strict exact-member/base64/
  annotation/`_meta` validation; `resource_link` and embedded
  `resource` accepted without a `resources` capability or endpoints.
- Additive context-aware handler and progress (issue #117): exact
  two-required-positional `call(arguments, context)` receives
  `AotMCP::HandlerContext` with `#request_id`, `#progress_token` and
  `#progress(value, total: nil, message: nil)`; outbound
  `notifications/progress` for active validated tokens with strictly
  increasing values, canonical no-id envelope through the single writer
  before terminal reply, bounds and cleanup; legacy `call(arguments)`
  and optional/variadic signatures remain legacy. Adds progress payload
  validator/builder and `ProgressParams`.
- Cooperative cancellation, deadline and opt-in bounded execution (issue
  #118): `Server.new(execution: :sync | :bounded, handler_deadline: nil |
  positive_finite_seconds)`, `HandlerContext#cancelled?`, `#deadline_at`,
  `#deadline_exceeded?`, `Boundary::DEADLINE_ERROR_TEXT`
  (`"Tool execution deadline exceeded"`) and opt-in `:bounded`
  reader/one-handler-slot/single-writer/64-entry-queue execution with
  prompt control/ping, cancellation observation/suppression, fixed
  in-band deadline outcome, EOF/fatal-I/O cooperative cleanup and second
  concurrent `tools/call` rejection `-32600`. Default `:sync` preserves
  v0.1.x timing.
- Opt-in 2025-11-25 logging utility (issue #119):
  `Server.new(logging: false | true)`; when enabled initialize
  capabilities are `{"tools":{},"logging":{}}`, `logging/setLevel`
  serves the eight RFC 5424 levels with a per-connection level default
  `"info"` reset on close/new connection, and `HandlerContext#log(level,
  data, logger: nil)` emits filtered `notifications/message`. Adds
  `Payload::SetLevelParams`, `LoggingMessageParams`,
  `LOGGING_LEVELS`, `DEFAULT_LOGGING_LEVEL`, validators/builders and
  `Lifecycle#log_level`/`#set_log_level`; default `logging: false` keeps
  capabilities exactly `{"tools":{}}` and `logging/setLevel` `-32601`.
- Additive public options on `ToolDispatch.new`/`Boundary::Surface.new`
  (`page_size`, `logging`), `Lifecycle.new(logging:)` and additive
  payload builder keywords (`build_list_tools_result(next_cursor:)`,
  `build_initialize_result(logging:)`).

### Changed

- `docs/api-reference.md` reconciled by issue #120 to the exact final
  v0.1.x + v0.2.0 public surface with migration notes; ADR 0006/0009/
  0011/0012 approval records updated with the 2027-01-02 maintainer
  decisions (product-specification approval recorded in issue #120 and
  #154).
- Embedded component inventory/notice records the accepted pinned Spinel
  MT runtime/JSON variant selected automatically for thread/Mutex use
  (`libspinel_rt_mt.a` + `sp_json_mt.o`, same pinned source and license/
  notice obligations); `tools/notice_inventory.rb` hashes updated for
  changed notice-scanned documents.
- README/support matrix/limits/unsupported/example docs reconciled,
  including explicit reference to the `resource_link`/embedded
  `resource` no-`resources`-capability policy and consumer logging
  secret responsibilities. Examples usage is unchanged (legacy
  `call(arguments)` handlers remain supported).
- Handler validation avoids `Method#parameters` via finite bounded
  `Method#inspect` signature parsing with the same accepted legacy/
  context-aware contract (internal implementation detail; public
  signatures unchanged).
- CRuby matrix evidence extended to complete checks on 3.4.13/4.0.10/
  4.1.0 plus separate 4.1.0 frozen-string-literal oracle and retained
  4.0.10 comparison; both required pinned-Spinel native targets pass
  fresh distribution/clean-runtime/wire-parity/measurement/real-client/
  native-product verification from the final source revision.
- Release preparation (issue #154) sets `AotMCP::VERSION` = `0.2.0`,
  updates the release notes/README/installation/support and compatibility
  records and refreshes the pinned notice digests for the changed living
  documentation; no product behavior change, dependency update, toolchain
  pin update or v0.3.0+ implementation is included.
- Publication (2027-01-02, issue #154): the exact staged gem and native
  archives were published to RubyGems.org and GitHub Release via the
  mandatory #126 byte-bound candidate/promotion flow after explicit Gate 1,
  Gate 2 and RubyGems channel approvals; post-release anonymous fetch,
  isolated install/minimal stdio smoke on CRuby 3.4.13/4.0.10/4.1.0,
  Bundler and native archive checks are recorded in
  [docs/results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md).

### Breaking changes and migration

- **Content block bounds (behavior change):** the five content types
  are a compatible extension, but the 1 MiB/block and 4 MiB/content
  bounds also apply to text blocks/content arrays; oversized v0.1-style
  text results now fail closed `-32603`. Clients must accept/validate
  all five content types; text-only in-bound wire output is unchanged.
- **`tools/list` cursor policy (behavior change):** invalid/empty/
  unissued/forged/foreign cursors now return `-32602` instead of being
  ignored. Omit `cursor` for the first page and replay only
  server-issued cursors; default `page_size: 256` remains single-page.
- **Opt-in logging capability:** enabling `logging: true` changes
  initialize capabilities to include `logging: {}` and enables
  `logging/setLevel`/`notifications/message`; default behavior is
  unchanged. Per-connection level resets on close; no automatic secret
  redaction.
- **Opt-in deadline/bounded execution:** non-nil `handler_deadline:`, or
  `execution: :bounded`, changes only opted-in behavior: fixed sanitized
  in-band deadline error text; prompt control/ping; cancellation
  suppression before terminal commit; second concurrent `tools/call`
  `-32600`; blocked handler can delay cooperative close. Default `:sync`
  and `handler_deadline: nil` preserve v0.1.x behavior.
- **Schema subset deferral:** no schema keyword expansion is implemented
  in v0.2.0. The maintainer-approved disposition defers the #113 / ADR 0011
  bounded non-regexp expansion beyond v0.2.0 to v0.3.0 or later; any
  follow-up implementation still requires its own reviewed design and
  required-target native evidence. `pattern`/`patternProperties` remain
  NO-GO/Unsupported.
- **Release/identity scope:** v0.2.0 uses the version constant `0.2.0`
  with the same `aot_mcp`/`AotMCP` identity and MCP `2025-11-25` wire
  identifiers; it is published from approved exact staged bytes. There
  is no visibility change, runtime dependency, support-matrix removal,
  toolchain pin change or v0.1.x artifact change.

### Known limitations

- Default `:sync` retains delayed ping/cancellation/EOF during blocked
  handler work; no preemption; completed request-ID reuse remains a
  sender obligation with no server lifetime detection/history.
- Opt-in `:bounded` is cooperative and bounded: one handler slot, at most
  two active requests, 64-envelope outbound queue, no handler queue; a
  blocked handler that ignores `cancelled?` delays close; second
  concurrent `tools/call` rejected `-32600`; no preemption/kill.
- Protocol remains 2025-11-25 stdio tools server only: no resources
  capability/endpoints, prompts, sampling, roots, elicitation,
  completion, tasks, client, modern 2026-07-28 lifecycle/MRTR/
  subscriptions/caching/logLevel, HTTP/SSE or OAuth.
- Content requires the five types with bounds 256 blocks / 1 MiB block /
  4 MiB content / 8 MiB reply; no decoding, MIME sniffing, URI
  validation/fetch or arbitrary-JSON `structuredContent` widening.
- Logging is legacy/opt-in/per-connection only with no redaction,
  persistence, structured backend/OTel or modern per-request logLevel.
- Schema remains the bounded M1 2020-12 subset; the maintainer-approved
  deferral places ADR 0011 expansion beyond v0.2.0 (v0.3.0 or later), and
  it is not implemented in v0.2.0.
- Maintainer decisions (2027-01-02) approve the Public API, the #113
  deferral and the remaining limitations as product-specification
  decisions. v0.2.0 is published on GitHub Release and RubyGems.org
  (2027-01-02), with post-release verification recorded in
  [docs/results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md);
  `v0.1.1` remains available as the previous published release.

## v0.1.1 — published 2026-12-31

Status: **published on 2026-12-31 (UTC) on GitHub Release and
RubyGems.org** from the approved exact staged artifacts at tag `v0.1.1`
(source commit `3298425be4127a0bd43b8f968291064de041306c`, tree
`a3157ea26b92652c51e336d3391ac8720bc45b65`):
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.1 and
https://rubygems.org/gems/aot_mcp. The RubyGem is `aot_mcp` `0.1.1`
(95,744 B, SHA256
`b6c23331d36cba97ad6a5a611a9dde2c622aa6ce902f1860b79b53b66ed0937d`);
the GitHub release has 14 verified assets. Publication ran under the
protected `release` environment with short-lived OIDC Trusted
Publishing; no artifact was rebuilt, substituted or retagged after
approval. The frozen `v0.1.0` release is unchanged. Release notes and
publication/post-release evidence:
[docs/release-notes/v0.1.1.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.1.md),
[docs/results/2026-12-31-v0.1.1-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-31-v0.1.1-publication.md).

### Added

- Comprehensive rename from `ruby-mcp` / `ruby_mcp` / `RubyMCP` to
  `aot_mcp` / `aot_mcp` / `AotMCP` (issue #124): repository destination
  `ttbc-dev/aot_mcp`, gemspec `aot_mcp.gemspec`, `lib/aot_mcp.rb`,
  `require "aot_mcp"`, `AotMCP::VERSION`, package name `aot_mcp`, and
  AOT-first project positioning. Direct RubyGems.org and GitHub
  availability checks were recorded; no placeholder claim, credential or
  publication was created.
- Rename migration documentation: documented v0.1.0 source API ->
  `aot_mcp` migration, no `RubyMCP` alias or `ruby_mcp` require shim, and
  explicit separation of project/gem/namespace identity from unchanged
  MCP wire identifiers, schema behavior and protocol version.
- Isolation/coexistence verification: the new installed gem has the
  exact expected name/require/namespace and no old package files, loads
  independently of the unrelated `ruby_mcp` gem, defines no `RubyMCP`
  namespace, and coexists with an unrelated `ruby_mcp` load path without
  importing it as a production dependency.
- CRuby **4.1.x** support (tested patch 4.1.0), verified by the complete
  CRuby check suite, native product tests and wire parity against the
  unchanged pinned Spinel compiler on macOS arm64 and Linux x86-64
  ([docs/results/2026-12-30-ruby-41-support.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-30-ruby-41-support.md)).
- Pure-Ruby RubyGem `aot_mcp` (`require "aot_mcp"`) with an explicit,
  deterministic allowlist (`packaging/gem_files.txt`), single-source
  version derivation from `AotMCP::VERSION`, `required_ruby_version >=
  3.4`, MIT OR Apache-2.0 (TTBC) metadata, repository/docs/changelog/
  issues/security metadata pointing to `ttbc-dev/aot_mcp`, MFA-required
  marker, `allowed_push_host` `https://rubygems.org` and zero gem runtime
  dependencies (Ruby stdlib `json` default gem only).
- Fail-closed gem packaging verification
  (`tools/gem_package.rb`: metadata, dependency, content/digest,
  allowlist/public-surface, packaged-link, private-reference and
  license/notice checks) and isolated
  install/wire/uninstall/reinstall/Bundler verification
  (`tools/gem_install_test.rb`, including the pinned real ruby-sdk client
  and unrelated-`ruby_mcp` coexistence controls).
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
- Installation documentation and v0.1.1 release notes; the pre-rename
  RubyGems name/namespace investigation and approval package draft are
  retained as historical evidence, with the renamed availability,
  migration, Gate 2 approval and publication/post-release evidence
  recorded separately.

### Changed

- Primary development pin (`.ruby-version`, `docs/pins/toolchain.json`)
  and the frozen-string-literal semantic oracle migrated to CRuby 4.1.0;
  CRuby 3.4.13 and 4.0.10 remain required compatibility series and CI
  matrix legs. The Spinel compiler build host stays CRuby 4.0.10 and the
  Spinel pin (`22e9582018369e9156ac36a2ccf599dede7916c3`) is unchanged.
- `AotMCP::Protocol::JSONCodec` explicitly requests the documented
  duplicate-key last-wins parser behavior so CRuby 4.1's bundled `json`
  3.x stricter default does not change protocol behavior across CRuby
  3.4/4.0/4.1 or pinned Spinel.
- Required distribution-evidence inventory extended to the 3-series
  (3.4.13/4.0.10/4.1.0) wire and real-client legs (74 cases).
- Version constant `AotMCP::VERSION` is `0.1.1` for the v0.1.1
  preparation (v0.1.0 tag/assets remain immutable); test fixtures that
  assert the runtime version follow it.
- Internal generated-artifact schema identifiers carrying the old project
  brand were renamed to `aot_mcp-*` deliberately; historical evidence
  files under `docs/results/` retain their original recorded schemas and
  identifiers unchanged. Generic native artifact names
  (`mcp-example-server`, `mcp-slice-server`) remain unchanged.
- Release/packaging tooling and workflows use `aot_mcp`, its gem filename
  `aot_mcp-<version>.gem`, canonical metadata URIs under
  `ttbc-dev/aot_mcp`, and Trusted Publishing expectations bound to the
  new canonical owner/repository/workflow/`release` environment; no
  existing gate or negative control was relaxed.
- Notice/license inventory inputs and pinned hashes were refreshed for
  changed active documentation and notices; third-party license texts
  remain byte-identical.

### Breaking changes and migration

- **Deliberate breaking 0.x API/name change (issue #124, explicit
  maintainer-approved exception for this patch release):** although
  v0.1.1 is a patch release, issue #124 explicitly approves this one-time
  comprehensive rename as a documented breaking change with migration
  notes; all other documented API behavior is preserved. Update
  `require "ruby_mcp"` / `require_relative "lib/ruby_mcp"` to
  `require "aot_mcp"` / `require_relative "lib/aot_mcp"`, replace
  `RubyMCP::` with `AotMCP::` (including `VERSION`), update pinned source
  dependencies and use `gem "aot_mcp"` after the approved RubyGems
  publication. No compatibility alias or old require shim is shipped.
- MCP wire behavior is preserved: protocol version `2025-11-25`,
  JSON-RPC method names/error codes, tool schema semantics and bounded
  dispatch behavior are unchanged. The historical v0.1.0 release notes
  and publication evidence keep their original identifiers and remain
  byte-identical.
- See [docs/release-notes/v0.1.1.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.1.md#breaking-changes-and-migration)
  and [docs/decisions/0008-rename-to-aot-mcp.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0008-rename-to-aot-mcp.md).

### Known limitations

- Synchronous execution, completed-ID sender obligation, MCP 2025-11-25
  stdio tools subset, fixed example-server scope, and platform/ABI limits
  remain as documented for v0.1.0.
- CRuby 4.1.x is verified by issue #103 and included in the published
  v0.1.1 release.
- RubyGems versions are non-overwritable; yank/retag/republish is not a
  workaround. Publication/ownership/name claim changes require explicit
  maintainer authorization; post-publication fixes use a new release.
- GitHub repository rename/infrastructure changes require operator
  execution/verification (old URLs redirects are not assumed for OIDC
  Trusted Publisher, webhooks or external consumers); see the rename
  plan and #124 results.

## v0.1.0 — published 2026-12-29

Release notes: [docs/release-notes/v0.1.0.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.0.md).
Published on GitHub at tag `v0.1.0` (source commit
`1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`, tree
`f627738d29428907427f6072b87bd4fe05adf5c8`) from the verified
`release-draft` staging artifact without rebuild or asset substitution:
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.0. The repository
version constant `RubyMCP::VERSION` is `0.1.0`, and asset names and
`serverInfo.version` follow it. Final published asset sizes/SHA256
identities and post-release verification evidence are recorded in
[docs/results/2026-12-29-m4-g-release-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-29-m4-g-release-publication.md).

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
  [docs/api-reference.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/api-reference.md).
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
  notices; see [NOTICE](https://github.com/ttbc-dev/aot_mcp/blob/main/NOTICE) and [THIRD_PARTY.md](https://github.com/ttbc-dev/aot_mcp/blob/main/THIRD_PARTY.md).
  The project is not affiliated with or endorsed by the MCP project,
  Spinel, mruby or ruby/json.
