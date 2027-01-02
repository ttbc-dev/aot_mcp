# Installation and quickstart

This document covers the three supported distribution paths for
`aot_mcp`. They share the same library source and version constant
(`AotMCP::VERSION` in `lib/aot_mcp/version.rb`; the historical `v0.1.0`
release used `RubyMCP::VERSION` = `0.1.0` before the issue #124 rename):

1. pure-Ruby RubyGem for stock CRuby (`v0.1.1` published on
   RubyGems.org, 2026-12-31 UTC; `v0.2.0` release preparation sets the
   version to `0.2.0` with publication separately gated);
2. GitHub native example archives for the pinned Spinel targets
   (`v0.1.1` published, with `v0.1.0` assets retained unchanged;
   `v0.2.0` release preparation binds `0.2.0` candidate archives);
3. public source checkout (works for both CRuby and pinned-Spinel
   compilation; always available).

## RubyGem (v0.1.1 — published)

Package name: **`aot_mcp`**. Require name: **`aot_mcp`
(`require "aot_mcp"`)**. The gem is a pure-Ruby library with
`require_paths = ["lib"]`, `required_ruby_version >= 3.4`, no runtime or
development gem dependencies, and the third-party license/notice texts
for the project and native components. It is not the official Model
Context Protocol Ruby SDK and is not a native gem or Spinel installer.
No `ruby_mcp` require shim, `RubyMCP` alias or old package file is
shipped; the unrelated `ruby_mcp` gem keeps its own identity.

**Availability:** `aot_mcp` `0.1.1` is published on RubyGems.org
(https://rubygems.org/gems/aot_mcp, version created
`2026-12-31T00:02:48.268Z`; `aot_mcp-0.1.1.gem` 95,744 B SHA256
`b6c23331d36cba97ad6a5a611a9dde2c622aa6ce902f1860b79b53b66ed0937d`).
The GitHub destination `ttbc-dev/aot_mcp` is the renamed repository
(in-place from `ttbc-dev/ruby-mcp` on 2026-12-30). Publication used the
protected `release` environment and short-lived OIDC Trusted Publishing
(owner account `260603`); post-release verification is recorded in
[results/2026-12-31-v0.1.1-publication.md](results/2026-12-31-v0.1.1-publication.md).

Release preparation sets `AotMCP::VERSION` to `0.2.0`; the `v0.2.0` gem
candidate is verified under the mandatory byte-bound #126 flow, and
`gem install aot_mcp --version 0.2.0` applies only after v0.2.0
publication is separately authorized and executed from the approved
candidate. Until then the published `v0.1.1` gem commands below remain
current.

Install the published `v0.1.1` gem:

```sh
gem install aot_mcp --version 0.1.1
ruby -e 'require "aot_mcp"; puts AotMCP::VERSION'
```

Bundler:

```ruby
# Gemfile
gem "aot_mcp", "~> 0.1"
```

```sh
bundle install
bundle exec ruby -e 'require "aot_mcp"; puts AotMCP::VERSION'
```

Minimal stdio server using only the documented public API:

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

To reproduce the exact release bytes from a clean checkout and verify
the packaging/install path:

```sh
make gem                  # clean-tree build -> build/gems/aot_mcp-<version>.gem + manifest
make gem-verify           # metadata, allowlist, content, digest and notice checks
make gem-install-test     # isolated install, real stdio wire check, uninstall/reinstall, Bundler
```

The package file set is the explicit allowlist in
[packaging/gem_files.txt](../packaging/gem_files.txt): public `lib/**`
source, README/CHANGELOG/SECURITY, API/licensing docs and the
project/third-party license and notice files (repository-only audit notes
are excluded). Tests, probes,
experiments, internal tooling, audit material, generated binaries,
caches and credentials are excluded by a fail-closed public-surface
check.

The gem uses only the Ruby standard library `json` default gem. CRuby
3.4.x, 4.0.x and 4.1.x (tested patches 3.4.13, 4.0.10 and 4.1.0) are the
verified supported series; isolated gem install/wire checks pass on all
three. Ruby 4.1 changes noted in upstream release notes (for example
`prism`, `tsort` and `win32-registry` moving to bundled gems, and
`net-ftp`/`net-pop` no longer bundled) do not affect this library's
`require "json"` dependency. The combined v0.1.1 release was rebuilt,
verified on all three series and published from the exact approved
staged artifacts; post-release anonymous install/wire checks passed on
all three series.

## Migration from the v0.1.0 source API

The rename is a deliberate breaking 0.x API/name change:

- source: `require_relative "../lib/ruby_mcp"` / `require "ruby_mcp"` ->
  `require_relative "../lib/aot_mcp"` / `require "aot_mcp"`;
- namespace: `RubyMCP::...` (including `RubyMCP::VERSION`) ->
  `AotMCP::...` (including `AotMCP::VERSION`);
- gem dependency: the old `ruby-mcp` gem was never published; use
  `gem "aot_mcp"` (published as v0.1.1);
- pinned source dependencies and example servers must update the require
  path, namespace and `aot_mcp-example` / `aot_mcp-quickstart` example
  server names; MCP wire identifiers, `protocolVersion` `2025-11-25`,
  tool schemas/JSON Schema behavior and JSON-RPC error codes are
  unchanged.

No `RubyMCP` alias or `ruby_mcp` shim is provided. The unrelated published
`ruby_mcp` gem (different author) remains a separate package; `aot_mcp`
imports no runtime gem dependency and coexists with its load path.

## Source checkout

```sh
# Canonical repository after the in-place rename (old URLs redirect)
git clone https://github.com/ttbc-dev/aot_mcp.git aot_mcp
cd aot_mcp
ruby examples/stdio_server.rb < examples/stdio_server/session.jsonl
ruby examples/quickstart_server.rb < examples/quickstart/session.jsonl
```

No gems, service accounts or private access are needed. Run `make check`
on CRuby 3.4.13, 4.0.10 and 4.1.0.

## Native example archives (GitHub release)

The published `v0.1.1` GitHub release
(https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.1) provides:

- `mcp-example-server-0.1.1-darwin-arm64.tar.gz`
- `mcp-example-server-0.1.1-linux-x86_64.tar.gz`
- `SHA256SUMS`, release manifest, release notes, LICENSE/NOTICE/
  THIRD_PARTY/license texts.

Release preparation for `v0.2.0` binds the candidate archives
`mcp-example-server-0.2.0-darwin-arm64.tar.gz` and
`mcp-example-server-0.2.0-linux-x86_64.tar.gz` and the release notes from
the exact release source commit; publication remains separately gated by
Gate 1 and Gate 2 approvals. The `v0.1.0` GitHub release
(https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.0) assets are
immutable and unchanged by the `v0.1.1` release.
Each archive contains the fixed three-tool `mcp-example-server` binary,
product library source, reference consumer source/session, `README.txt`,
`manifest.json` and the license/notice files. Native archives and the
pinned-Spinel source workflow do not require a RubyGem installation or
RubyGems access. Verify the archive checksum and `manifest.json`
`binary_sha256` before use as described in
[README.md](../README.md#release-archive-and-example-binary-usage).

## Shared source/version identity

The gem manifest (`aot_mcp-gem-manifest/1`) and native archive manifests
record the same `source_git_commit`, `version` (`AotMCP::VERSION`) and
`source_tree_sha256` (the `lib/**` plus packaged-examples mapping) for one
approved source commit. `v0.1.1` publication binds the exact gem bytes,
native archive bytes and release notes from that common candidate
(`3298425be4127a0bd43b8f968291064de041306c`). `v0.2.0` release
preparation sets `AotMCP::VERSION` to `0.2.0`; its candidate gem bytes,
native archive bytes and release notes are bound to one exact release
source commit under the same flow, with publication separately gated.
