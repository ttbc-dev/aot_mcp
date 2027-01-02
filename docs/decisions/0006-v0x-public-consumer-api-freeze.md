# ADR 0006 — Freeze the v0.x public Ruby consumer API

Status: **accepted**, 2026-12-24; v0.2.0 additive-surface approval
recorded 2027-01-02 (see the v0.2.0 maintainer approval record below)
([issue #68](https://github.com/ttbc-dev/ruby-mcp/issues/68), M4-B).
Reviewed API freeze for the v0.x line; the authoritative reference is
[api-reference.md](../api-reference.md) (reference revision `v0.1`).
This decision does not change the wire contract, protocol subset,
runtime/platform support claims, license status or release approval
gates; those remain [protocol-core.md](../protocol-core.md),
[server-contract.md](../server-contract.md),
[m4-release-contract.md](../m4-release-contract.md) and issue #69/#73.

## Context

M1–M3 delivered the protocol core, stdio server composition, example
consumer and candidate distribution behind a **provisional** public
surface. [m4-release-contract.md](../m4-release-contract.md) §4 carried
this candidate surface into #68 for a reviewed freeze/name decision:

- `RubyMCP::Server` (constructor, `register`, `seal`, `sealed?`,
  `serve_stdio`);
- `RubyMCP::ToolRegistry`, `RubyMCP::ToolDispatch`,
  `RubyMCP::Transport::Stdio`, `RubyMCP::Session::Lifecycle`,
  `RubyMCP::Session::RequestTracker`;
- `RubyMCP::Protocol::{JSONCodec, Envelope, Payload, Boundary}` and
  `RubyMCP::Schema::{Definition, Validator}`;
- `RubyMCP::VERSION` and the documented example consumer pattern
  (`examples/stdio_server.rb` + `examples/stdio_server/tools/*`).

Consumer usage reviewed against the product direction
([product-direction.md](../product-direction.md)) and M3 distribution
contract ([m3-distribution-contract.md](../m3-distribution-contract.md)):
the reference consumer uses only `RubyMCP::Server`,
`RubyMCP::VERSION`, plain consumer classes with `call(arguments)` and
Hash metadata/results loaded by static `require_relative`; the
protocol/session/transport modules are used by the server composition
and tests as library building blocks. No consumer needs reflection,
dynamic loading, library edits per tool, or an official SDK.

## Decision

1. **Supported consumer surface is frozen in two tiers** as recorded in
   [api-reference.md](../api-reference.md):
   - **Primary consumer API**: `RubyMCP::VERSION`, `RubyMCP::Server`,
     the fixed `call(arguments)` handler contract, Tool declaration /
     schema / `CallToolResult` / wire-error representations,
     `RubyMCP::ToolRegistry` registration/seal/read views and explicit
     error classes, and the documented static example pattern.
   - **Supported library building blocks (advanced)**: `ToolDispatch`,
     `Transport::Stdio`, `Session::Lifecycle`, `Session::RequestTracker`,
     `Protocol::{JSONCodec, Envelope, Payload, Boundary}`,
     `Schema::{Definition, Validator}`, frozen at the listed
     methods/constants/outcome readers only.
2. **Everything else is internal**, including Ruby-visible helper
   methods/classes/constants not listed in the reference. The reviewed
   dispositions mark accidental/implementation surface as internal
   without removing it or changing behavior/wire output:
   - `Server#registry` — internal accessor;
   - `ToolRegistry#handler_for` — internal dispatch seam;
   - `ToolDispatch#registry`, `#surface`, `#handler_adapter` and
     `ToolDispatch::HandlerAdapter` — internal adapter/implementation
     seam;
   - `Transport::Stdio#pending_bytesize` — internal diagnostic;
   - `RequestTracker::ActiveRequest#with_cancellation_requested` and
     direct construction of outcome classes — internal;
   - `Boundary.isolate_json`, `Boundary::NonJsonValue`,
     `Boundary::Surface#tool_named`/`#tool_names` — internal helpers;
   - unlisted `Payload`/`Schema` keyword/member constants and helper
     methods — internal.
   `experiments/**`, `probes/**`, `test/**`, `tools/**`, historical
   `docs/results/**`, compiler workarounds and harness-only dependencies
   are explicitly outside the product API.
3. **Names and signatures** stay as implemented in M2/M3:
   - `Server.new(server_info:, instructions: nil)`,
     `#register(declaration, handler)`, `#seal`, `#sealed?`,
     `#serve_stdio(input: $stdin, output: $stdout)` returning `0`/`1`;
   - handler `call(arguments)` with one positional argument and no
     required keyword; arguments are a deeply frozen module-owned copy
     (`{}` when absent); return CallToolResult-shaped Hash or
     `Payload::CallToolResult`; raise `StandardError` for tool execution
     failures;
   - static registration only: a new consumer tool is a new class plus
     one `register` call in the consumer entry point; no library edit,
     eval, dynamic loading or reflection-driven lookup.
4. **Public errors** are frozen as listed in
   [api-reference.md](../api-reference.md): `ToolRegistry::Error`
   subclasses for registry rejection (all-or-nothing, state unchanged),
   `ArgumentError` for misconfiguration/programmer misuse,
   `Protocol::CodecError` for codec failure,
   `Boundary::HandlerContractError` for unimplemented/missing boundary
   handlers, and `Transport::Stdio::{Error, InvalidOutput, WriteFailure}`
   for direct transport use. Expected protocol failures remain typed
   outcomes or JSON-RPC replies, never exceptions; `Server#serve_stdio`
   converts fatal I/O into return status `1`.
5. **Ownership/mutation behavior** is frozen as in
   [api-reference.md](../api-reference.md): deep canonical frozen
   registry metadata and list/name views; deep-frozen handler arguments;
   validated/copied results before serialization; owned frozen session
   IDs/tokens/client state; deep-frozen schema accepted copies; frozen
   boundary replies; no caller mutation leaks into later replies. Public
   configuration is treat-as-immutable after construction.
6. **Compatibility policy**: 0.x breaking changes are permitted but must
   be documented in release notes/CHANGELOG with migration notes; patch
   releases preserve documented behavior, minor releases may break.
   The wire contract (MCP 2025-11-25 stdio tools subset) and runtime
   support matrix (CRuby 3.4.x/4.0.x, extended to 4.1.x by issue #103;
   pinned Spinel macOS 15 arm64 + Ubuntu 24.04 x86-64; separate 4.1.0
   frozen-string-literal oracle after #103) remain governed by their
   existing contracts. No compatibility with
   the official Ruby SDK or any unverified runtime is claimed. The
   accepted M3 limits (synchronous execution/ping/cancellation/EOF,
   completed-ID sender obligation, consumer security/sizing
   responsibilities) stay disclosed limits, never upgraded.
7. **Source-compatibility scope of this freeze**: no `lib/**` or
   `examples/**` runtime/behavior change is made in #68; product source
   and the packaged source-tree closure remain identical to M3-G
   `fba0d61` (source-tree SHA256
   `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2`).
   Inline M2 implementation comments are historical notes; this ADR and
   the API reference are authoritative. Any future change to the frozen
   surface requires an API review/ADR update, release-notes migration
   entry where breaking, and the contract's fresh evidence rules (a
   changed product source requires a rebuilt/reverified candidate under
   #73; #67's notice-text packaging change already requires #73 to
   rebuild).

## Consequences

- `docs/api-reference.md` is the single authoritative public surface
  list for #71 public documentation, #72 CI/release automation and #73
  candidate/preflight reconciliation; older implementation notes remain
  useful behavior notes but defer to it on public-vs-internal status.
- Standalone API/compatibility coverage is added in
  `test/api/public_api_test.rb` (product test set; CRuby and pinned
  Spinel native compile/run) and
  `test/cruby_only/public_api_consumption_test.rb` (ordinary CRuby
  `--disable-gems` external consumption plus static
  require/metaprogramming policy scan), wired into `tools/check.rb`.
- No runtime dependency, dynamic require, reflection dispatch or
  engine-specific branch is added; the package shape and example
  consumer pattern remain one Ruby source with static dispatch.
- Any proposed rename, removal or semantic change to a listed public
  entry point requires a reviewed decision and release-note migration
  entry; it must not be slipped in as an internal cleanup. Historical
  M0–M3 evidence remains unchanged.

## Evidence

[results/2026-12-24-m4-b-api-freeze.md](../results/2026-12-24-m4-b-api-freeze.md)
records the exact revision, toolchain pins, commands, per-oracle
PASS/FAIL/NOT RUN observations, API test results on CRuby 3.4.13/4.0.10
and pinned Spinel, and the unchanged source-tree/product-source check.

## v0.2.0 additive surface review record (issue #120)

The frozen v0.x surface above remains valid. Issue #114 reviewed the
additive v0.2.0 contract in
[ADR 0012](0012-v020-public-api-protocol-contract.md); issues #115–#119
implemented bounded `tools/list` pagination, five result content block
types and bounds, the additive context-aware handler/`HandlerContext`
progress surface, cooperative cancellation/deadline and opt-in bounded
execution, and opt-in 2025-11-25 logging. Issue #120 reconciles
[api-reference.md](../api-reference.md) with that implemented public
surface and records the review in
[results/2027-01-01-v020-j-integration.md](../results/2027-01-01-v020-j-integration.md)
and [release-notes/v0.2.0.md](../release-notes/v0.2.0.md).

No frozen v0.x entry is removed or renamed. The reviewed observable
changes carry migration notes: invalid/empty/forged `tools/list` cursors
are rejected `-32602` (v0.1.x ignored arbitrary string cursors); the
new per-block 1 MiB / content-array 4 MiB bounds also fail over-bound
text results closed as `-32603`; and logging capability/cancellation
suppression/deadline outcomes arise only when the corresponding opt-in
options are enabled. All other documented behavior is preserved.

This change review is recorded by the #120 integration gate; maintainer
approval/sign-off of the v0.2.0 additive surface, the explicit #113
schema-expansion deferral and the remaining limits was requested via the
#120 PR and was not self-claimed at that gate. No tag, release,
publication, toolchain pin change or v0.1.x artifact change was
authorized there.

## v0.2.0 maintainer approval record (2027-01-02)

A new maintainer approval record (issue #120 2027-01-02 comment; release
tracking issue #154) approves, as product-specification decisions:

1. the v0.2.0 implemented and verified Public API, compatibility policy
   and migration notes documented in [api-reference.md](../api-reference.md)
   and the related ADR 0006/0009/0010/0011/0012 contracts (#114–#120);
2. deferral of the #113 / ADR 0011 bounded non-regexp JSON Schema
   expansion beyond v0.2.0 to v0.3.0 or later, with the bounded M1/v0.1
   schema subset unchanged and `pattern`/`patternProperties` NO-GO
   maintained;
3. the documented remaining limitations (default synchronous execution,
   opt-in bounded execution, cooperative cancellation/deadline semantics,
   no forced handler interruption, explicit protocol/content bounds,
   Resources/Prompts/Completion not implemented, and MCP 2025-11-25
   stdio tools server scope).

This approval is of the product specification only. It is not approval
of a release candidate, tag, GitHub Release, RubyGems publication or any
Gate 1/Gate 2 action, and it does not rewrite any historical verification
result. The published v0.1.0/v0.1.1 records and artifacts remain
immutable.
