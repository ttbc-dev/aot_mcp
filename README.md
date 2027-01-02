# aot_mcp

An independent, AOT-first MCP library for Ruby, designed with simplicity,
explicit behavior, and native compilation compatibility in mind. One Ruby
source runs on stock CRuby and compiles to a standalone native binary with
the pinned [Spinel](https://github.com/matz/spinel) toolchain — zero runtime
dependencies, a small single binary, and a statically auditable design.

**Release status:** `v0.2.0` is published (2027-01-02 UTC) on GitHub
Release at tag `v0.2.0` (source commit
`dd3385a210e1434593a5e881c3ccf735d3667f18`, annotated tag object
`18498a547a4d3dc171a67a359ce85991326d4e16`) and on RubyGems.org as
`aot_mcp` `0.2.0` (`gem install aot_mcp --version 0.2.0`):
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.2.0 and
https://rubygems.org/gems/aot_mcp. The GitHub release carries verified
native macOS arm64 and Linux x86-64 `mcp-example-server-0.2.0` archives
plus release manifest, `SHA256SUMS`, license/NOTICE texts and release
notes; the RubyGem (`aot_mcp-0.2.0.gem`, 139,264 B, SHA256
`aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`) was
built from the exact same frozen source commit. Both channels were
published from the approved exact staged bytes without rebuilding or
asset substitution; post-release verification is recorded in
[docs/results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md).

Previous releases: `v0.1.1` remains published (2026-12-31 UTC) on GitHub
Release at tag `v0.1.1` (source commit
`3298425be4127a0bd43b8f968291064de041306c`) and on RubyGems.org as
`aot_mcp` `0.1.1` (`gem install aot_mcp --version 0.1.1`):
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.1 and
https://rubygems.org/gems/aot_mcp. The GitHub release carries verified
native macOS arm64 and Linux x86-64 `mcp-example-server-0.1.1` archives
plus release manifest, `SHA256SUMS`, license/NOTICE texts and release
notes; the RubyGem was built from the exact same frozen source commit.
Both channels were published from the approved exact staged bytes
without rebuilding or asset substitution; post-release verification is
recorded in
[docs/results/2026-12-31-v0.1.1-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-31-v0.1.1-publication.md).

`v0.1.0` remains published (2026-12-29) on GitHub at tag `v0.1.0`
(source commit `1c701a81bbf7562d5c2d7a12ce4dab8df81179b0`) with its
original 14 immutable assets (the repository was renamed in place from
`ttbc-dev/ruby-mcp` on 2026-12-30; old URLs redirect). The v0.1.0 source
used the pre-rename constant `RubyMCP::VERSION` = `0.1.0`; its historical
release notes remain unchanged. Each release's example archive names and
`serverInfo.version` follow the single `AotMCP::VERSION` constant.
Security reports use GitHub private vulnerability reporting (enabled)
with the documented [`SECURITY.md`](https://github.com/ttbc-dev/aot_mcp/blob/main/SECURITY.md) fallback route. See
[CHANGELOG.md](https://github.com/ttbc-dev/aot_mcp/blob/main/CHANGELOG.md),
[docs/release-notes/v0.1.1.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.1.md),
[docs/release-notes/v0.1.0.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.0.md),
[docs/release-notes/v0.2.0.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.2.0.md) and
[docs/results/2026-12-29-m4-g-release-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-29-m4-g-release-publication.md).

**v0.2.0 published release (2027-01-02):** `AotMCP::VERSION` = `0.2.0`
adds the integrated server-core additions from issues #115–#119
(pagination, five content block types/bounds, progress/context,
cooperative cancellation/deadline and opt-in bounded execution, opt-in
logging). It was generated and verified from the exact release source
commit under the mandatory #126 byte-bound flow (candidate run
`53294363481` attempt 1, artifact `release-candidate-53294363481-1`,
approval digest
`214ccdd419d5a194afe7894f5998471fdf974e036d233dd72b270191b0cea9bb`),
approved through Gate 1/Gate 2 and separately authorized for RubyGems
publication. Maintainer decisions (2027-01-02, issue #120 and tracking
issue #154) approve the v0.2.0 Public API/compatibility policy/migration
notes, defer the #113/ADR 0011 bounded non-regexp JSON Schema expansion
beyond v0.2.0 to v0.3.0 or later, and approve the documented remaining
limitations. Release notes and migration notes are in
[docs/release-notes/v0.2.0.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.2.0.md);
integration evidence is in
[docs/results/2027-01-01-v020-j-integration.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-j-integration.md)
and publication/post-release verification in
[docs/results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md).
The published v0.1.0 and v0.1.1 notes/assets remain unchanged.

**Current published release (v0.2.0, dual-channel):** the pure-Ruby RubyGem
`aot_mcp` 0.2.0 (loaded with `require "aot_mcp"`) is published for stock
CRuby alongside the retained source-checkout and pinned-Spinel native
example archive paths. RubyGems publication used short-lived OIDC
Trusted Publishing under the protected `release` environment and the
`aot_mcp` name/ownership is held by TTBC account `260603`. See
[docs/installation.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/installation.md),
[docs/release-notes/v0.2.0.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.2.0.md) and the
[publication evidence](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md); the
previous `v0.1.1` release notes and
[publication evidence](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-31-v0.1.1-publication.md)
remain as historical records, and the
[historical pre-rename v0.1.1 approval package draft](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-30-v0.1.1-rubygems-approval-package.md) is retained as audit history.

**Project rename (issue #124):** this source tree and the canonical
identity were renamed from `ruby-mcp` / `ruby_mcp` / `RubyMCP` to
`aot_mcp` / `aot_mcp` / `AotMCP` before the first RubyGems release. The
GitHub repository was renamed in place from `ttbc-dev/ruby-mcp` to
`ttbc-dev/aot_mcp` on 2026-12-30 (same repository ID/history; old URLs
redirect). The canonical clone URL is
`https://github.com/ttbc-dev/aot_mcp.git`; OIDC/webhooks/external
consumers should use the canonical URL rather than relying on redirects. The
unrelated published `ruby_mcp` gem already owns `require "ruby_mcp"` and
the `RubyMCP` constant, so no compatibility alias, old require shim or
old package files are shipped. The `v0.1.0` release predates the rename
and was source/native-only (never published to RubyGems); update
consumers to `require "aot_mcp"`, `AotMCP::...` and `gem "aot_mcp"`.
MCP wire identifiers, protocol version `2025-11-25`, schema validation
behavior and error codes are unchanged; see
[docs/release-notes/v0.1.1.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.1.md#breaking-changes-and-migration)
and [docs/decisions/0008-rename-to-aot-mcp.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0008-rename-to-aot-mcp.md).

This is an independent implementation. It is not the official MCP Ruby
SDK, not a fork of it, and not affiliated with or endorsed by the MCP
project.

## Supported feature matrix

| Area | Supported by current source (v0.2.0 published release; v0.1.1/v0.1.0 historical scope recorded in their release notes) |
| --- | --- |
| Protocol | MCP **2025-11-25** over stdio only: `initialize`, `notifications/initialized`, `ping`, `tools/list` (bounded cursor pagination, issue #115), `tools/call` (five content block types and bounds, issue #116), `notifications/cancelled` (stale/observation-only in default `:sync`; cooperative cancellation suppression and deadline in opt-in `:bounded`, issue #118), outbound `notifications/progress` for active request tokens (context-aware handler API, issue #117), and opt-in 2025-11-25 logging (`logging` capability, `logging/setLevel`, filtered outbound `notifications/message` via `Server.new(logging: true)` and `HandlerContext#log`, issue #119; default disabled). JSON-RPC 2.0 over LF-delimited messages. No HTTP/SSE, OAuth, client features, resources capability/endpoints, prompts, sampling, tasks or newer protocol generations (including 2026-07-28 per-request metadata/logLevel). |
| Tool model | Static registration at startup; bounded JSON Schema 2020-12 subset for `inputSchema` / `outputSchema` (ADR 0011 bounded non-regexp expansion maintainer-deferred beyond v0.2.0 to v0.3.0 or later and not implemented in v0.2.0; `pattern`/`patternProperties` NO-GO/Unsupported); legacy `call(arguments)` and additive context-aware `call(arguments, context)` handlers with `HandlerContext` progress/log/cancellation/deadline methods; five 2025-11-25 result content block types (`text`, `image`, `audio`, `resource_link`, embedded `resource` text/blob) with strict shape validation and content bounds; bounded cursor pagination for `tools/list` (`page_size` 1..256, default 256 single page, opaque stateless cursors); structured content and `isError` result channels. Tool result content validation follows [ADR 0012](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0012-v020-public-api-protocol-contract.md); `resource_link`/embedded `resource` are accepted without a `resources` capability or endpoints. |
| Execution model | Default `:sync` preserves the v0.1.x Synchronous single-reader/single-writer loop (cooperative deadline/cancellation context only). Opt-in `execution: :bounded` adds one reader, one single writer, one handler slot, a bounded 64-entry outbound queue, prompt control/ping, cooperative cancellation and cooperative `handler_deadline` (no preemption; opt-in logging via `logging: true`). |
| Ruby runtime | CRuby **3.4.x**, **4.0.x** and **4.1.x** (tested patches: 3.4.13, 4.0.10 and 4.1.0). Zero runtime dependencies beyond the Ruby standard library `json`. |
| Native runtime | Pinned Spinel commit `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`): macOS 15 arm64 (`minos 15.0`) and Ubuntu 24.04 x86-64 (`glibc 2.38`, system-library allowlist only). v0.2.0 thread/Mutex use automatically selects the pinned Spinel MT runtime/JSON variant (`libspinel_rt_mt.a` + `packages/json/sp_json_mt.o`, same source and license/notice obligations; see [docs/embedded-component-inventory.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/embedded-component-inventory.md)). Published release archives are built and verified on the matching target runners; a local build on a newer host inherits that host SDK's higher deployment floor (for example `minos 26.0` on macOS 26) and is not the published release artifact. No other OS, ABI, architecture or Ruby series is claimed. |
| Public API | `AotMCP::Server` and the documented building blocks in [docs/api-reference.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/api-reference.md), including the reconciled v0.2.0 additive surface. Everything outside that reference is internal and may change without notice. |
| Example consumer | `examples/stdio_server.rb` — a fixed three-tool example (`echo`, `status`, `word_count`), not a generic or dynamically discovering server. `examples/quickstart_server.rb` is an independent two-tool example. |
| Distribution | `v0.1.0`: source checkout and GitHub release native example archives `mcp-example-server-<version>-<os>-<arch>.tar.gz` (no gem published for `v0.1.0`). `v0.1.1` (published 2026-12-31): adds the pure-Ruby RubyGem `aot_mcp` on RubyGems.org (CRuby, `require "aot_mcp"`, no runtime gem dependencies) and publishes the native example archives `mcp-example-server-0.1.1-<os>-<arch>.tar.gz` alongside the source layout. `v0.2.0` (published 2027-01-02 on GitHub Release and RubyGems.org from source commit `dd3385a210e1434593a5e881c3ccf735d3667f18`): publishes the pure-Ruby RubyGem `aot_mcp` `0.2.0` (`aot_mcp-0.2.0.gem`, 139,264 B, SHA256 `aa50cf5b9f8da66dfb8a462d4abe88764dff87deed549732e29eac7be54e1a97`) and the native archives `mcp-example-server-0.2.0-darwin-arm64.tar.gz` (1,427,935 B, SHA256 `482918ac5f22e687cf0803a67f14493602f4886e82f752cbd4df704527b139dc`) and `mcp-example-server-0.2.0-linux-x86_64.tar.gz` (1,841,200 B, SHA256 `01e3bc526c3ae4a843ba2f249cd4213d864c09ba222bd46eb8d6f3e8d00fb8db`) from the approved exact staged bytes. Previous `v0.1.1`/`v0.1.0` releases remain unchanged. Integration evidence: [docs/results/2027-01-01-v020-j-integration.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-j-integration.md); publication evidence: [docs/results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md). |
| License | Original aot_mcp code: **MIT OR Apache-2.0** (dual; either license at the user's option), Copyright (c) 2026 TTBC. Third-party/embedded components keep their own terms and notices; see [NOTICE](https://github.com/ttbc-dev/aot_mcp/blob/main/NOTICE), [THIRD_PARTY.md](https://github.com/ttbc-dev/aot_mcp/blob/main/THIRD_PARTY.md), [docs/licensing.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/licensing.md) and [docs/provenance-audit.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/provenance-audit.md). |

The immutable `v0.1.0` release notes record that published release's
support scope (CRuby 3.4.x/4.0.x). CRuby 4.1.x is verified and shipped in
the published `v0.1.1` release ([Ruby 4.1 support result](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-30-ruby-41-support.md));
it is not retroactively claimed for the frozen v0.1.0 artifacts.

## Quickstart from a fresh checkout

Requirements: CRuby 3.4.13, 4.0.10 or 4.1.0 (or a compatible 3.4.x/4.0.x/4.1.x patch).
No gems, service accounts or private access are needed.

```sh
# Canonical repository after the in-place rename (old URLs redirect)
git clone https://github.com/ttbc-dev/aot_mcp.git aot_mcp
cd aot_mcp
ruby examples/stdio_server.rb < examples/stdio_server/session.jsonl
```

The command reads LF-delimited JSON-RPC from stdin, writes only MCP
messages to stdout (one complete JSON envelope per line) and exits `0` on
clean EOF or `1` on a fatal I/O failure. The authored session file covers
`initialize`, `tools/list` and calls to `echo`, `word_count` and
`status`; see [examples/stdio_server/session.jsonl](https://github.com/ttbc-dev/aot_mcp/blob/main/examples/stdio_server/session.jsonl).

### Install from the RubyGem (v0.2.0 — published)

The published `v0.2.0` release packages the library as a pure-Ruby gem for
stock CRuby with zero runtime gem dependencies (Ruby standard library
`json` only). The RubyGems package name is **`aot_mcp`** and the top-level
require name is **`aot_mcp`** (`require "aot_mcp"` from
`lib/aot_mcp.rb`). The gem is not the official Model Context Protocol Ruby
SDK, and it does not provide the unrelated `ruby_mcp` require path or
`RubyMCP` namespace.

Install and use the published `v0.2.0` gem as:

```sh
gem install aot_mcp --version 0.2.0
ruby -e 'require "aot_mcp"; puts AotMCP::VERSION'
```

The previous `v0.1.1` gem remains available as `gem install aot_mcp
--version 0.1.1`.

A minimal stdio server consumer uses the documented public API with the
installed gem (no source-tree load path):

```ruby
require "aot_mcp"

class EchoTool
  METADATA = {
    "name" => "echo",
    "description" => "Echo text back",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    { "content" => [{ "type" => "text", "text" => "echo:#{arguments['text']}" }] }
  end
end

server = AotMCP::Server.new(
  server_info: { "name" => "my-server", "version" => AotMCP::VERSION }
)
server.register(EchoTool::METADATA, EchoTool.new)
server.seal
exit(server.serve_stdio)
```

To reproduce the exact release bytes from a clean checkout and run the
isolated install/wire checks:

```sh
make gem                  # builds build/gems/aot_mcp-<version>.gem + manifest from a clean tree
make gem-verify           # verifies metadata, allowlist, content and notices
make gem-install-test     # isolated GEM_HOME install, wire contract, uninstall/reinstall, Bundler
```

The gem packages only the public `lib/**` library source, `README.md`,
`CHANGELOG.md`, `SECURITY.md`, `docs/api-reference.md`,
`docs/licensing.md`, `LICENSE-MIT`,
`LICENSE-APACHE`, `NOTICE`, `THIRD_PARTY.md` and the third-party license
texts under `licenses/`, using the explicit allowlist in
[packaging/gem_files.txt](https://github.com/ttbc-dev/aot_mcp/blob/main/packaging/gem_files.txt). Tests, probes,
experiments, tooling, internal audit material, generated binaries, build
caches and credentials are excluded. Native example archives and the
pinned-Spinel source workflow remain independent of gem installation.
See [docs/installation.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/installation.md) for all installation
paths, source/native equivalence and verification commands.

### Independently authored multi-tool example

[examples/quickstart_server.rb](https://github.com/ttbc-dev/aot_mcp/blob/main/examples/quickstart_server.rb) registers
two plain Ruby consumer classes using only the documented public API:

```ruby
require_relative "../lib/aot_mcp"
require_relative "quickstart/tools/add_tool"
require_relative "quickstart/tools/repeat_tool"

server = AotMCP::Server.new(
  server_info: { "name" => "aot_mcp-quickstart", "version" => AotMCP::VERSION },
  instructions: "Independent multi-tool quickstart example"
)
server.register(AddTool::METADATA, AddTool.new)
server.register(RepeatTool::METADATA, RepeatTool.new)
server.seal
exit(server.serve_stdio)
```

Each tool is an ordinary class with one public `call(arguments)` method
and a declaration Hash (`inputSchema`, optional `outputSchema`, and
optional annotations). `AddTool` returns structured content validated
against its `outputSchema`; `RepeatTool` demonstrates bounded string
input. Adding a tool requires a new class and one `register` line — no
edits to protocol, transport, registry or dispatch internals.

Run it on CRuby:

```sh
ruby examples/quickstart_server.rb < examples/quickstart/session.jsonl
```

### Static registration and result/error model

With `lib/` on the load path (for example `ruby -I lib my_server.rb`, or
use `require_relative` as in the examples above):

```ruby
require "aot_mcp"

class EchoTool
  METADATA = {
    "name" => "echo",
    "description" => "Echo text back",
    "inputSchema" => {
      "type" => "object",
      "properties" => { "text" => { "type" => "string" } },
      "required" => ["text"],
      "additionalProperties" => false
    }
  }.freeze

  def call(arguments)
    { "content" => [{ "type" => "text", "text" => "echo:#{arguments["text"]}" }] }
  end
end

server = AotMCP::Server.new(
  server_info: { "name" => "my-server", "version" => AotMCP::VERSION }
)
server.register(EchoTool::METADATA, EchoTool.new)
server.seal
exit(server.serve_stdio)
```

- Declaration/registration errors raise typed `AotMCP::ToolRegistry::*Error`
  exceptions before state changes. Context-aware handlers may use the
  exact additive `call(arguments, context)` signature for progress,
  opt-in logging and cooperative cancellation/deadline; existing
  `call(arguments)` handlers remain supported unchanged.
- Schema-invalid call arguments return an in-band `isError: true` result
  and never invoke the handler.
- A handler raising `StandardError` returns the fixed in-band text
  `Tool execution failed`; exception details never reach the wire.
- A handler returns either a `CallToolResult`-shaped Hash or a
  `AotMCP::Protocol::Payload::CallToolResult`; malformed results are
  rejected with sanitized `-32603`, never serialized.
- Handler arguments are a deeply frozen module-owned copy. Handlers must
  not write to stdout; use stderr for diagnostics.

The full contract (methods, schemas, errors, ownership and advanced
building blocks) is [docs/api-reference.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/api-reference.md).

## stdio client setup

aot_mcp speaks MCP 2025-11-25 over a child process's stdin/stdout.
Configure any MCP client that accepts a `command`/`args` stdio server
entry with the source checkout or the extracted native example binary:

```json
{
  "mcpServers": {
    "aot_mcp-source": {
      "command": "ruby",
      "args": ["/path/to/aot_mcp/examples/stdio_server.rb"]
    },
    "aot_mcp-native": {
      "command": "/path/to/mcp-example-server",
      "args": []
    }
  }
}
```

The server writes no diagnostics to stdout and opens no network
connection or credential store. Clients must complete the MCP lifecycle
(`initialize` → `notifications/initialized`) before relying on server
state; the server serves `tools/list` and `tools/call` in pre-ready states
too, per the pinned specification compatibility policy. The example
binary is a fixed three-tool consumer example, not a generic server.

A raw stdio session can be exercised without a client framework:

```sh
printf '%s\n' \
  '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-11-25","capabilities":{},"clientInfo":{"name":"demo","version":"1"}}}' \
  '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  '{"jsonrpc":"2.0","id":2,"method":"tools/list"}' \
  '{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"echo","arguments":{"text":"hi"}}}' \
  | ruby examples/stdio_server.rb
```

## Native compilation with the pinned Spinel toolchain

The same source compiles with the exact Spinel pin recorded in
[docs/pins/toolchain.json](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/pins/toolchain.json) (commit
`22e9582018369e9156ac36a2ccf599dede7916c3`). `tools/spinel_pin.sh`
resolves the pinned compiler path; if it is not installed, build it from
public upstream:

```sh
# Build the pinned Spinel compiler once (requires its CRuby 4.0.10 build host and a C compiler).
git clone https://github.com/matz/spinel.git "$HOME/.local/src/spinel-master-22e95820"
git -C "$HOME/.local/src/spinel-master-22e95820" \
  fetch --depth 1 origin 22e9582018369e9156ac36a2ccf599dede7916c3
git -C "$HOME/.local/src/spinel-master-22e95820" checkout FETCH_HEAD
(cd "$HOME/.local/src/spinel-master-22e95820" \
  && make deps && make -j1 \
  && make install PREFIX="$HOME/.local/spinel-master-22e95820")

SPINEL=$(./tools/spinel_pin.sh --bin)
mkdir -p .tmp/native

# Reference example server (same source as CRuby).
"$SPINEL" examples/stdio_server.rb -I lib -o .tmp/native/stdio_server
.tmp/native/stdio_server < examples/stdio_server/session.jsonl

# Independent multi-tool quickstart example (same source as CRuby).
"$SPINEL" examples/quickstart_server.rb -I lib -o .tmp/native/quickstart_server
.tmp/native/quickstart_server < examples/quickstart/session.jsonl
```

The pinned compiler reports `spinel unreleased (22e95820) [...]`; a
different compiler identity is refused by the packaging gates. Its
build-host Ruby remains CRuby 4.0.10 (a separately recorded role in
[ADR 0004](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0004-runtime-compatibility-and-oracles.md));
the primary product development/check runtime is CRuby 4.1.0 and the
pinned compiler is not rebuilt or upgraded as part of a Ruby runtime
migration. Native compilation is not static linking: the packaged binary
links only system libraries, and the supported ABI floor is the
per-archive evidence recorded in release notes.

## Release archive and example binary usage

The published `v0.2.0` GitHub release includes the two required native
example archives and release checksum/manifest material (on the
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.2.0 release page):

- `mcp-example-server-0.2.0-darwin-arm64.tar.gz`
- `mcp-example-server-0.2.0-linux-x86_64.tar.gz`
- release checksums (`SHA256SUMS` / release manifest) and release notes

The previous `v0.1.1` GitHub release
(https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.1) remains published
with its two native example archives and release material; the v0.1.0
release assets remain unchanged. No RubyGems package was published for
v0.1.0; the published `v0.1.1` and `v0.2.0` gems `aot_mcp` are separate
distribution versions. Each archive contains the
fixed three-tool example server binary, the product library source, the
reference consumer source and authored session, `README.txt`,
`manifest.json`, `LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE`,
`THIRD_PARTY.md` and the exact third-party license texts under
`licenses/`.

Verify the download before use (compare the printed digest with the
release manifest / `SHA256SUMS`):

```sh
# macOS: shasum -a 256 <archive>; Linux: sha256sum <archive>
shasum -a 256 mcp-example-server-<version>-<os>-<arch>.tar.gz
tar -xzf mcp-example-server-<version>-<os>-<arch>.tar.gz
cd mcp-example-server-<version>-<os>-<arch>
shasum -a 256 bin/mcp-example-server
# compare with manifest.json "binary_sha256"

./bin/mcp-example-server < examples/session.jsonl
ruby examples/stdio_server.rb < examples/session.jsonl
```

`manifest.json` binds the artifact name/version, source git commit,
packaged source-tree SHA256, toolchain pin/compiler identity, target
OS/architecture/file type and binary SHA256. Per-archive deployment/loader
facts (macOS `minos`/SDK, Linux glibc floor) and release digests are
recorded in the release manifest/evidence; a locally built archive on a
newer host is not the published release artifact. The archive's
`README.txt` repeats the self-contained binary/source usage, support
limits and license/notice pointers.

## Build and test commands

Run the full CRuby check on every supported series:

```sh
make check                    # primary development pin: CRuby 4.1.0
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make check
mise exec ruby@4.1.0 -- make check
# or without mise: RUBY=/path/to/ruby make check
```

`make check` runs syntax checks, smoke/probe/product tests, pins
structure, tooling self-tests, public API consumption and documentation
link checks. The separate semantic oracle for Spinel language comparisons
is CRuby 4.1.0 with `--enable-frozen-string-literal` (ADR 0004; the
previous 4.0.10 oracle comparison remains recorded in the
[Ruby 4.1 support result](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-30-ruby-41-support.md)):

```sh
RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.1.0 -- ruby tools/product_test.rb
```

Native targets report `NOT RUN` when the pinned Spinel toolchain is
absent; required mode (`REQUIRE=1`) fails closed instead:

```sh
make native-smoke                 # compile/run smoke under pinned Spinel
make native-probes                # M0 language probes (evidence only)
make native-test REQUIRE=1        # every product test compiled/run natively
make server-test                  # example server over pipes (CRuby + native)
make sdk-smoke                    # pinned ruby-sdk interop client (if present)
make sdk-cancel-smoke             # pinned ruby-sdk cancellation smoke (if present)
make dist                         # build the example archive (clean tree required)
make dist-inspect                 # archive whitelist/ABI/dependency/notice gates
make dist-verify                  # inspect + clean smoke + binding + CRuby source
make dist-clean-runtime REQUIRE=1 # isolated runtime/embedded provenance gate
make gem                          # build/verify the pure-Ruby gem candidate (clean tree required)
make gem-verify                   # verify gem metadata, allowlist, content and notices
make gem-install-test             # isolated gem install/wire/uninstall/Bundler checks
```

CI runs the CRuby scaffold matrix on 3.4.13, 4.0.10 and 4.1.0. The pinned-Spinel
native and package verification legs run on the two supported native
targets in the native workflow. All workflows use standard GitHub-hosted
runners for the actual target architectures (`ubuntu-24.04` x86-64 and
`macos-15` arm64), least-privilege read tokens, pinned actions and no
repository secrets for test gates; the dispatch-only release workflow
stages exact verified bytes and requires explicit maintainer
authorization before any draft release. See
[CONTRIBUTING.md](https://github.com/ttbc-dev/aot_mcp/blob/main/CONTRIBUTING.md) for the contributor workflow.

## Execution, resource bounds and security responsibilities

- **Synchronous execution (default `:sync`) and opt-in `:bounded` mode.**
  Default `Server.new(execution: :sync)` is the v0.1.x synchronous
  single-reader/single-writer loop: one handler runs at a time; `ping`
  during long/blocked handler work, client cancellation during work and
  EOF observation while a handler runs are not prompt/concurrent;
  cancellation is stale after the reply; no library-enforced deadline
  exists unless opted in. Opt-in `Server.new(execution: :bounded)` (#118,
  ADR 0009/0012) adds one reader, one single writer over a bounded
  64-envelope outbound queue, one handler worker slot, and at most two
  active requests (one handler plus one control). It answers
  `ping`/control requests while work runs, observes cooperative
  cancellation (`notifications/cancelled` matching an active
  non-initialize request), `handler_deadline`, EOF/fatal I/O during
  work, and rejects a second concurrent `tools/call` `-32600` with exact
  ID and no handler queue/backlog. Cooperative only: no preemption,
  timer/thread injection or force-kill is used; a blocked handler that
  ignores `context.cancelled?` delays cooperative close. `initialize`
  still commits only after its reply is written and flushed.
- **Cooperative deadline.** `Server.new(handler_deadline: positive
  finite seconds)` exposes an immutable monotonic `context.deadline_at`/
  `context.deadline_exceeded?`. Pre-handler params/tool-lookup/schema
  error channels are never replaced. If no cancellation suppressed the
  reply and the deadline expired before terminal commit, the server
  returns the fixed sanitized in-band `isError: true` text
  `Tool execution deadline exceeded` (`Protocol::Boundary::DEADLINE_ERROR_TEXT`)
  with the exact ID and no `structuredContent`/`_meta`/`data`. Default
  `handler_deadline: nil` preserves no-deadline behavior.
- **Request IDs.** A client MUST NOT reuse a request ID in a session. The
  server accounts only for outstanding pending/active requests (one
  pending slot and one active request in `:sync`; bounded one handler +
  one control in `:bounded`) and offers no lifetime duplicate detection,
  history cap or replay protection; reuse is a sender violation, not
  compliant behavior or idempotence.
- **Handler context, progress and opt-in logging.** A context-aware
  `call(arguments, context)` handler receives a per-request
  `AotMCP::HandlerContext` (`request_id`, `progress_token`,
  `cancelled?`, `deadline_at`, `deadline_exceeded?`,
  `progress(value, total: nil, message: nil)`, `log(level, data,
  logger: nil)`). Progress emits strictly increasing, single complete
  `notifications/progress` envelopes (no `id`, exact validated
  String/Integer token echo, optional `total`/`message`) through the
  single writer before the terminal reply; requests without a token emit
  nothing. `Server.new(logging: false)` is the default and keeps
  initialize capabilities exactly `{"tools":{}}` and `logging/setLevel`
  as `-32601`. `Server.new(logging: true)` (#119) advertises exactly
  `{"tools":{},"logging":{}}`, serves `logging/setLevel` for the eight
  RFC 5424 levels with a per-connection level starting at `"info"` and
  reset on close/new connection, and emits filtered
  `notifications/message` (no `id`, canonical `level`/`logger`/`data`)
  through the single writer before the terminal reply. Invalid params
  return `-32602` with exact ID; invalid/non-finite/non-increasing
  progress or invalid/non-JSON/over-bound log arguments raise
  `ArgumentError` before write; writer/flush failure closes with status
  `1`, no retry and no terminal reply. Retained/closed contexts are
  inert. Logging performs no automatic secret redaction or persistence
  and has no structured backend/OTel dependency; modern 2026-07-28
  per-request `logLevel` is not implemented.
- **Wire bounds.** Input frames are LF-delimited and capped at 1 MiB;
  serialized replies are capped at 8 MiB (oversized replies are replaced
  with sanitized `-32603` carrying the original ID); each outbound
  progress or logging notification is capped at the same 8 MiB envelope
  bound and over-bound/invalid emissions raise `ArgumentError` before
  write; malformed/oversized input receives the fixed JSON-RPC error and
  the connection can recover. `tools/list` is capped at 256 tools and
  1 MiB per result; `Server.new(page_size: 1..256)` defaults to `256`,
  which returns the full list in one page without `nextCursor` for every
  legal registry. Smaller page sizes slice the sealed list in insertion
  order with an opaque stateless cursor; `nextCursor` appears only when
  later tools exist, and invalid/empty/forged/wrong-registry or
  wrong-page-size cursors return `-32602` with the exact ID and no
  handler invocation (`ToolRegistry#list_result` raises
  `InvalidCursorError`). Clients must omit `cursor` on the first page and
  replay only server-issued cursors; the v0.1.x
  ignored-arbitrary-string-cursor behavior is a documented migration
  change.
- **Content block bounds.** `CallToolResult.content` accepts 0–256
  blocks of the five MCP content types (text blocks included); each
  block is capped at 1 MiB compact serialized UTF-8 JSON and the content
  array at 4 MiB. Larger v0.1-style text blocks/content arrays now fail
  closed as `-32603` instead of reaching the 8 MiB reply replacement.
  Malformed/unknown/unsupported/over-bound results fail closed as
  sanitized `-32603`; no base64 decoding, MIME sniffing, URI validation
  or resource fetching is performed, and the tools-only capability map
  does not advertise `resources` or expose resources endpoints.
- **Schema bounds and v0.2.0 deferral.** Declarations use a bounded JSON
  Schema 2020-12 subset: depth 64, 10,000 subschemas, JSON container
  depth 256, 100,000 JSON values; instance validation uses 5,000 work
  units, at most 100 errors, instance depth 100 and evaluation depth 64.
  Unsupported keywords/dialects are rejected explicitly, never silently
  ignored. No schema keyword expansion is implemented in v0.2.0; the
  maintainer-approved disposition defers
  [ADR 0011](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0011-schema-subset-expansion-feasibility.md)
  bounded non-regexp expansion beyond v0.2.0 to v0.3.0 or later as a
  separately gated follow-up, and `pattern`/`patternProperties` remain
  NO-GO/Unsupported.
- **Consumer responsibilities.** You own tool authorization/access
  control, rate limits, result sizing, handler resource limits, secrets
  and any filesystem/network access performed by your tool code. The
  library and example server validate protocol shape and schema only —
  JSON Schema validation is not a sandbox. Logging `data`/`logger` are
  consumer-supplied JSON and are not redacted; do not put secrets in
  them, and use stderr for non-MCP diagnostics. Do not write diagnostics
  to stdout from handlers; stdout is reserved for MCP messages.
- **Example server scope.** `examples/stdio_server.rb` and the packaged
  `bin/mcp-example-server` expose exactly `echo`, `status` and
  `word_count`; they do not discover arbitrary tools at runtime and are
  not generic server infrastructure.

## Unsupported features

Not implemented: HTTP/SSE transports, OAuth or authorization flows, MCP
client features, Resources capability/endpoints/registries or Prompts,
sampling, roots, elicitation, completion, tasks, image/audio decoding or
MIME sniffing, URI validation/fetching, resources/prompts pagination,
client-side page-iteration loops, pagination caching hints,
runtime/dynamic tool discovery, list-change notifications,
server-initiated requests, newer protocol generations (including
2026-07-28 `server/discover`, MRTR, subscriptions/listen, caching or
per-request `_meta` metadata/logLevel), structured logging backends/OTel
or automatic log secret-redaction/persistence, and other
OS/architecture/ABI/Ruby-series combinations than the matrix above.
Schema keyword expansion (ADR 0011 bounded non-regexp expansion) is
maintainer-deferred beyond v0.2.0 to v0.3.0 or later and is not
implemented in v0.2.0; `pattern`/
`patternProperties`, `format` assertion semantics, remote/file `$ref`,
`$id`/anchors/dynamic refs, `$vocabulary`, `unevaluated*`,
`contentSchema` and other dialects remain unsupported. Execution
preemption/kill, prompt ping/cancellation/EOF during work in default
`:sync`, handler queues/concurrent tool execution in `:bounded`, and
lifetime completed-ID detection/replay protection are not implemented.
`resource_link` and embedded `resource` result content blocks are
accepted as opaque/self-contained content without advertising or
implementing the MCP `resources` capability (recorded ADR 0012 SHOULD
deviation).
`v0.1.0` did not publish a RubyGem; `v0.1.1` and `v0.2.0` `aot_mcp` are
published on RubyGems.org (current `0.2.0`). Compatibility with the
official MCP Ruby SDK or other MCP SDKs is not claimed.

## Troubleshooting

- **`make native-*` reports `NOT RUN`:** the pinned Spinel compiler is
  not installed. Build the pinned compiler as shown above, set
  `SPINEL=/path/to/spinel`, or use `REQUIRE=1` to make absence fail.
- **`compiler identity does not match pin`:** a different Spinel
  checkout/binary was selected. Use the exact pin in
  [docs/pins/toolchain.json](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/pins/toolchain.json).
- **`runtime is a supported CRuby series` failure:** run with CRuby
  3.4.13/4.0.10/4.1.0 (or a supported 3.4.x/4.0.x/4.1.x patch);
  `tools/check.rb` fails loudly outside the supported series.
- **A tool call returns `isError: true`:** invalid arguments return the
  schema path/keyword in the error text without invoking the handler;
  handler `StandardError` returns the fixed text `Tool execution failed`;
  an opted-in deadline expiry returns the fixed text
  `Tool execution deadline exceeded`. Check stderr/logs for your
  handler's diagnostic output and cooperative `deadline_exceeded?`.
- **`logging/setLevel` returns `-32601`:** logging is disabled by
  default; construct `AotMCP::Server.new(logging: true, ...)` to enable
  the capability/`logging/setLevel`/`notifications/message`.
- **Malformed/oversized input or output errors:** keep each JSON frame
  under 1 MiB, ensure handlers return documented validated content
  blocks (per-block ≤1 MiB, content ≤4 MiB, total reply ≤8 MiB), and
  keep replies under 8 MiB. A handler writing to stdout corrupts the
  MCP stream.
- **Native binary will not run on another machine:** use an archive built
  for that target OS/architecture (macOS 15 arm64 minos 15.0; Ubuntu
  24.04 x86-64 glibc 2.38); no cross-platform or older-ABI claim is made.
- **Archive/documentation mismatch:** verify the tarball and binary
  SHA256 against the release manifest, and read the archive's own
  `README.txt` and `NOTICE`/`licenses/` files.

## Development and contributing

See [CONTRIBUTING.md](https://github.com/ttbc-dev/aot_mcp/blob/main/CONTRIBUTING.md) for setup, test commands, PR
guidelines, bug reporting and the inbound dual-license terms, and
[SECURITY.md](https://github.com/ttbc-dev/aot_mcp/blob/main/SECURITY.md) for private vulnerability reporting. Design
and behavior references: [docs/api-reference.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/api-reference.md),
[docs/product-direction.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/product-direction.md),
[docs/protocol-core.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/protocol-core.md),
[docs/server-contract.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/server-contract.md),
[docs/reference-implementation.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/reference-implementation.md) and
[docs/pins/toolchain.json](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/pins/toolchain.json).

## License and attribution

Original aot_mcp code is licensed under **MIT OR Apache-2.0** (dual
licensing; either license at the user's option), copyright holder
**TTBC**. See [LICENSE-MIT](https://github.com/ttbc-dev/aot_mcp/blob/main/LICENSE-MIT), [LICENSE-APACHE](https://github.com/ttbc-dev/aot_mcp/blob/main/LICENSE-APACHE)
and [NOTICE](https://github.com/ttbc-dev/aot_mcp/blob/main/NOTICE). Third-party and embedded components (Spinel,
mruby-derived runtime portions, bundled `json` from ruby/json) keep their
own copyright, license texts and notices under [`licenses/`](https://github.com/ttbc-dev/aot_mcp/tree/main/licenses)
and are not dual-licensed under the project license. Contributions are
inbound under the same dual license. See
[docs/licensing.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/licensing.md),
[THIRD_PARTY.md](https://github.com/ttbc-dev/aot_mcp/blob/main/THIRD_PARTY.md) and
[docs/provenance-audit.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/provenance-audit.md).
