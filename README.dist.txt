mcp-example-server — ruby-mcp reference stdio server (candidate distribution artifact)

A fixed three-tool MCP 2025-11-25 server (echo, status, word_count)
composed on the ruby-mcp product library and compiled from
examples/stdio_server.rb with the pinned Spinel toolchain. This is a
candidate distribution artifact: not a release, not a gem, and NOT a
generic server — it serves exactly the three registered tools; it does
not discover arbitrary tools at runtime.

Layout
------
  bin/mcp-example-server          native server binary (no Ruby runtime needed)
  lib/ruby_mcp/                   product library source (one Ruby codebase)
  examples/stdio_server.rb        reference consumer entry point (same source as CRuby)
  examples/stdio_server/tools/    the three example consumer tools
  examples/session.jsonl          authored sample MCP session
  manifest.json                   build identity (source, toolchain, SHAs)
  LICENSE-MIT, LICENSE-APACHE     project dual-license texts (MIT OR Apache-2.0; either license at the user's option; Copyright (c) 2026 TTBC)
  NOTICE                          project and third-party attribution
  THIRD_PARTY.md                  per-file provenance and modifications
  licenses/                       exact upstream third-party license texts

Native binary (no runtime installation)
---------------------------------------
  ./bin/mcp-example-server < examples/session.jsonl
  # -> initialize result, tools/list [echo status word_count], tool results

The binary speaks MCP 2025-11-25 over stdin/stdout only: no network, no
credentials, no files touched, stdout carries only MCP messages. Run it
from any working directory. System libraries only (per-platform
dependency inspection is recorded in release evidence — native
compilation is NOT static linking).

Run from source under CRuby 3.4.x / 4.0.x
-----------------------------------------
The archive carries the same documented Ruby consumer source used in
the repository. From this directory:

  ruby examples/stdio_server.rb < examples/session.jsonl

examples/stdio_server.rb resolves the bundled library through
require_relative (lib/ruby_mcp), so no gem install and no RubyGems
publication is involved. RubyMCP::VERSION (lib/ruby_mcp/version.rb) is
the single authoritative version — the tarball name and the
serverInfo.version the server reports are derived from it.

Project license and notices
---------------------------
Original ruby-mcp code in this archive is licensed under MIT OR Apache-2.0
(either license at the user's option), Copyright (c) 2026 TTBC. See
LICENSE-MIT, LICENSE-APACHE, and NOTICE. Third-party and embedded components
are not dual-licensed; their notices and provenance are in NOTICE,
THIRD_PARTY.md, and licenses/.

Support boundary
----------------
Synchronous single-reader/single-writer stdio server only. Request IDs
are accounted only while pending or active: a client MUST NOT reuse an
ID in a session, and the server promises no lifetime duplicate detection
or replay protection (reuse is a sender violation, not compliant
behavior and not idempotent). No HTTP, OAuth, client features,
Resources/Prompts/sampling/tasks, and no other protocol generation. Tool
access control, rate limits and result sizing are consumer
responsibilities.
