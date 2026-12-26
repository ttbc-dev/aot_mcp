# Security policy

ruby-mcp is an independent MCP 2025-11-25 stdio tools server library for
Ruby (CRuby and pinned Spinel native builds). This policy applies to the
library, transport/protocol boundary, schema validation, the bundled
example server and the packaged native example archives.

## Reporting a vulnerability

Please report suspected security vulnerabilities **privately** — do not
open a public GitHub issue, discussion or pull request containing
vulnerability details, credentials, private paths or exploit data.

Use GitHub's private vulnerability reporting for this repository
(**Security → Report a vulnerability** / GitHub Security Advisories).
Include:

- affected version/commit, runtime (CRuby version or native archive
  target), OS/architecture and configuration;
- a minimal reproduction (redacted LF-delimited JSON-RPC session or
  code path);
- impact, observed behavior and any suggested mitigation.

If private vulnerability reporting is not enabled for the repository,
open a minimal public issue asking the maintainer to establish a private
channel **without disclosing vulnerability details**, and wait for the
maintainer's response. Maintainer coordination and disclosure timing
will be handled through the private advisory channel.

## Scope and consumer responsibilities

In scope: protocol/JSON-RPC handling, session lifecycle and request
accounting, stdio framing and bounds, schema validation, error
sanitization (no exception details on the wire), argument/result
ownership and the packaged example server/archive contents.

Out of scope: vulnerabilities in consumer-authored tool code, consumer
access control/rate limiting/result sizing, third-party MCP clients or
harnesses, and upstream Spinel/mruby/ruby/json defects (report those to
their respective upstream projects). JSON Schema validation is not a
sandbox; consumers own handler resource limits and any filesystem/network
access performed by tools.

Do not include credentials, production data or personal information in
reports; redact logs and session transcripts.
