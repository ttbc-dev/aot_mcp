mcp-example-server — aot_mcp reference stdio example server

This archive contains the aot_mcp product library source, a fixed
three-tool MCP 2025-11-25 reference example server (echo, status,
word_count), the compiled native example binary for this archive's target
OS/architecture, and the authored sample session. The example server is
a consumer example, NOT a generic server: it serves exactly the three
registered tools and does not discover arbitrary tools at runtime.

Archive layout
--------------
  bin/mcp-example-server          native server binary (no Ruby runtime needed)
  lib/aot_mcp/                   product library source (one Ruby codebase)
  examples/stdio_server.rb        reference consumer entry point (same source as CRuby)
  examples/stdio_server/tools/    the three example consumer tools
  examples/session.jsonl          authored sample MCP session
  manifest.json                   build identity (source, toolchain, SHAs)
  LICENSE-MIT, LICENSE-APACHE     project dual-license texts (MIT OR Apache-2.0; either license at the user's option; Copyright (c) 2026 TTBC)
  NOTICE                          project and third-party attribution
  THIRD_PARTY.md                  per-file provenance and modifications
  licenses/                       exact upstream third-party license texts

Quickstart: native binary (no Ruby runtime installation)
--------------------------------------------------------
  ./bin/mcp-example-server < examples/session.jsonl

The command reads LF-delimited JSON-RPC from stdin, writes only MCP
messages to stdout (one complete JSON envelope per line), and exits 0 on
clean EOF or 1 on fatal I/O/write failure. It speaks MCP 2025-11-25 over
stdio only: no network, no credentials, no files touched by the example
server, and no diagnostics on stdout. Run it from any working directory.
The binary links only system libraries (native compilation is NOT static
linking). Published release archives are built and verified on the
matching target runner (macOS 15 arm64 or Ubuntu 24.04 x86-64);
per-archive deployment/loader facts and checksums are recorded in the
release manifest/evidence, while manifest.json records the artifact,
source, toolchain and target identity. A locally built archive on a newer
host may have a higher deployment floor and is not the published release
artifact.

Quickstart: run from source under CRuby 3.4.x / 4.0.x / 4.1.x
-------------------------------------------------------------
The archive carries the same documented Ruby consumer source used in
the repository. From the extracted archive directory:

  ruby examples/stdio_server.rb < examples/session.jsonl

CRuby 3.4.13, 4.0.10 and 4.1.0 are the tested patches (supported series
3.4.x, 4.0.x and 4.1.x); no gems or RubyGems publication are involved.
examples/stdio_server.rb resolves the bundled library through
require_relative (lib/aot_mcp), so no gem install is needed.
AotMCP::VERSION (lib/aot_mcp/version.rb) is the single authoritative
version: the archive name and the serverInfo.version reported by the
server derive from it.

Verify the artifact identity
----------------------------
Compare the downloaded archive SHA256 with the release checksum/manifest
material supplied with the release (macOS: shasum -a 256 <archive>;
Linux: sha256sum <archive>), then extract and verify the binary against
the manifest inside this archive:

  shasum -a 256 bin/mcp-example-server
  # compare with manifest.json "binary_sha256"

manifest.json records the artifact name/version, source git commit,
packaged source-tree SHA256, toolchain pin and compiler identity, target
OS/architecture/file type, and the binary SHA256. A mismatched digest or
identity means the archive is not the verified artifact.

Example consumer and client setup
---------------------------------
The server is a standard stdio MCP child process. Configure an MCP client
that accepts command/args with this archive's binary, for example:

  {
    "mcpServers": {
      "aot_mcp-native": {
        "command": "/path/to/bin/mcp-example-server",
        "args": []
      }
    }
  }

Clients must complete initialize -> notifications/initialized before
relying on session state. The server serves tools/list and tools/call in
pre-ready states too, per the pinned MCP 2025-11-25 compatibility policy.
Tool results support the five 2025-11-25 content block types (text,
image, audio, resource_link and embedded resource text/blob) with strict
shape validation and content bounds; resource_link/embedded resource
do not advertise a resources capability and no resources endpoints
exist. tools/list supports bounded cursor pagination (`page_size` 1..256,
default 256 single page; invalid cursors return -32602); opt-in
2025-11-25 logging (`logging: true`) advertises the logging capability,
serves logging/setLevel and emits filtered notifications/message; default
logging is disabled and capabilities stay exactly {"tools":{}}. Context-
aware handlers may emit progress notifications for active tokens and
cooperatively observe cancellation/deadline in the opt-in bounded
execution mode; the default execution mode remains synchronous. No
HTTP/SSE, OAuth, client features, resources capability/endpoints,
prompts, sampling, tasks or other protocol generations are implemented.

Support limits and security responsibilities
--------------------------------------------
- Default execution is a synchronous single-reader/single-writer loop:
  one handler runs at a time; ping during long/blocked handler work,
  client cancellation during work, and EOF observation while a handler
  runs are not prompt or concurrent; cancellation is stale after the
  reply and no library-enforced handler deadline exists in this default
  mode. Opt-in `execution: :bounded` adds one reader and one writer plus
  one handler slot and bounded 64-entry output queue for prompt
  control/ping, cooperative cancellation (reply suppression when observed
  before terminal commit), cooperative handler deadline
  (`handler_deadline:`) and EOF/fatal-I/O cleanup during work; no
  preemption or force-kill is used, a blocked handler that ignores
  `cancelled?` can delay cooperative close, and a second concurrent
  tools/call is rejected -32600.
- Request IDs: a client MUST NOT reuse an ID in a session. The server
  accounts only for outstanding pending/active requests and offers no
  lifetime duplicate detection, history cap or replay protection; reuse
  is a sender violation, not compliant behavior or idempotence.
- Wire bounds: LF-delimited input frames up to 1 MiB; serialized replies
  up to 8 MiB (oversized replies are replaced with sanitized -32603
  carrying the original ID); tools/list is capped at 256 tools / 1 MiB;
  progress/log notifications share the 8 MiB envelope bound and reject
  invalid/over-bound emissions with ArgumentError before write.
- Content bounds: CallToolResult.content accepts 0-256 blocks (text
  blocks included); each block is capped at 1 MiB compact serialized
  UTF-8 JSON and the content array at 4 MiB. Malformed/unknown/unsupported/over-bound content fails
  closed as sanitized -32603; no image/audio decoding, MIME sniffing,
  URI validation or resource fetching is performed.
- Schema validation uses a bounded JSON Schema 2020-12 subset; invalid
  arguments return an in-band isError result without invoking the
  handler. Handler StandardError maps to the fixed text
  "Tool execution failed" with no exception detail on the wire.
- Consumers own tool authorization/access control, rate limits, result
  sizing, handler resource limits, secrets and any filesystem/network
  access performed by tool code. JSON Schema validation is not a sandbox.
  Logging data/logger are consumer-supplied JSON and are not redacted by
  the library; do not include secrets. Handlers must not write to stdout;
  use stderr for diagnostics.

Troubleshooting
---------------
- "isError: true" for a tool call: check the returned schema path/keyword
  (invalid arguments) or your handler's stderr (handler raised). The
  example tools only accept their declared string/number/integer inputs.
- Corrupted MCP stream: a handler or wrapper is writing diagnostics to
  stdout. Keep stdout for MCP messages only and log to stderr.
- Binary will not start: use the archive built for your OS/architecture
  (macOS 15 arm64 or Ubuntu 24.04 x86-64); no cross-platform or older-ABI
  claim is made. No Ruby runtime is required for bin/mcp-example-server.
- Source run fails: use CRuby 3.4.x, 4.0.x or 4.1.x and run from the extracted
  archive directory so require_relative resolves lib/aot_mcp.

Project license and notices
---------------------------
Original aot_mcp code in this archive is licensed under MIT OR Apache-2.0
(dual licensing; either license at the user's option), Copyright (c) 2026
TTBC. See LICENSE-MIT, LICENSE-APACHE, and NOTICE. Third-party and
embedded components are NOT dual-licensed under the project license and
keep their own copyright, license texts and notices; see NOTICE,
THIRD_PARTY.md, and licenses/. The project is not affiliated with or
endorsed by the upstream projects (Spinel, mruby, ruby/json) or the MCP
project. This archive is an example distribution; it is not the official
MCP Ruby SDK.
