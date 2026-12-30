# Installation and quickstart

This document covers the three supported distribution paths for
`aot_mcp`. They share the same library source and version constant
(`AotMCP::VERSION` in `lib/aot_mcp/version.rb`; the historical `v0.1.0`
release used `RubyMCP::VERSION` = `0.1.0` before the issue #124 rename):

1. pure-Ruby RubyGem for stock CRuby (`v0.1.1` candidate; **not yet
   published** — see the approval status below);
2. GitHub native example archives for the pinned Spinel targets
   (`v0.1.0` published, retained for `v0.1.1`);
3. public source checkout (works for both CRuby and pinned-Spinel
   compilation; always available).

## RubyGem (v0.1.1 candidate — pending maintainer approval)

Package name: **`aot_mcp`**. Require name: **`aot_mcp`
(`require "aot_mcp"`)**. The gem is a pure-Ruby library with
`require_paths = ["lib"]`, `required_ruby_version >= 3.4`, no runtime or
development gem dependencies, and the third-party license/notice texts
for the project and native components. It is not the official Model
Context Protocol Ruby SDK and is not a native gem or Spinel installer.
No `ruby_mcp` require shim, `RubyMCP` alias or old package file is
shipped; the unrelated `ruby_mcp` gem keeps its own identity.

**Availability:** `aot_mcp` has not been published to RubyGems.org. A
direct read-only RubyGems.org API/search check on 2026-12-30 found no
`aot_mcp` (or confusing `aot-mcp`/`aotmcp`/`AotMCP`) package and the
GitHub destination `ttbc-dev/aot_mcp` was unoccupied; first publication
and ownership claim still require explicit maintainer approval, a public
package-owner configuration (MFA and Trusted Publishing/pending trusted
publisher bound to the new canonical owner/repository/workflow/environment)
and post-publication verification. Do not announce or rely on `gem
install aot_mcp` until that gate completes.

Once an authorized `v0.1.1` publication is verified:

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

Before publication, verify the exact candidate from a clean checkout:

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
`require "json"` dependency. The final combined v0.1.1 candidate still
requires rebuild/re-verification and explicit approval before
publication.

## Migration from the v0.1.0 source API

The rename is a deliberate breaking 0.x API/name change:

- source: `require_relative "../lib/ruby_mcp"` / `require "ruby_mcp"` ->
  `require_relative "../lib/aot_mcp"` / `require "aot_mcp"`;
- namespace: `RubyMCP::...` (including `RubyMCP::VERSION`) ->
  `AotMCP::...` (including `AotMCP::VERSION`);
- gem dependency: the old `ruby-mcp` gem was never published; use
  `gem "aot_mcp"` after the approved first RubyGems release;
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
# Live repository until the operator-coordinated rename executes; after the
# rename the old URL redirects and canonical is https://github.com/ttbc-dev/aot_mcp.git
git clone https://github.com/ttbc-dev/ruby-mcp.git aot_mcp
cd aot_mcp
ruby examples/stdio_server.rb < examples/stdio_server/session.jsonl
ruby examples/quickstart_server.rb < examples/quickstart/session.jsonl
```

No gems, service accounts or private access are needed. Run `make check`
on CRuby 3.4.13, 4.0.10 and 4.1.0.

## Native example archives (GitHub release)

The published `v0.1.0` GitHub release (currently live at
https://github.com/ttbc-dev/ruby-mcp/releases/tag/v0.1.0; canonical
destination after the operator-coordinated rename is
https://github.com/ttbc-dev/aot_mcp/releases/tag/v0.1.0; the tag, assets
and archives are unchanged) provides:

- `mcp-example-server-0.1.0-darwin-arm64.tar.gz`
- `mcp-example-server-0.1.0-linux-x86_64.tar.gz`
- `SHA256SUMS`, release manifest, release notes, LICENSE/NOTICE/
  THIRD_PARTY/license texts.

The `v0.1.0` assets are immutable and unchanged by `v0.1.1` packaging.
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
approved source commit. `v0.1.1` approval binds the exact gem bytes,
native archive bytes and release notes from that common candidate.
