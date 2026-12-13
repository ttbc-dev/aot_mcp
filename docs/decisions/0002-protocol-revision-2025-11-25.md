# ADR 0002 — Target protocol revision 2025-11-25 first

Status: accepted (bootstrap). Revisit when a consumer needs the modern
generation or when interop proves unsound.

## Context

The current MCP revision is 2026-07-28, which replaces the connection
initialize handshake with per-request metadata and `server/discover`.
The earlier 2025-11-25 revision keeps the classic lifecycle:
`initialize` → `notifications/initialized` → requests.

## Decision

Implement and validate **2025-11-25** first:

- The official Ruby SDK client can explicitly force legacy mode
  (`protocol_version: "2025-11-25", mode: :legacy`), so a maintained
  real client can exercise the whole slice.
- The official conformance repo carries a `requirements/2025-11-25.yaml`
  requirement set.
- The lifecycle surface is smaller and fully specified — better for a
  first correctness target.
- Prior spike evidence (version-negotiation transcripts) is all on this
  generation.

## Consequences

- Modern-only clients are unsupported until a later milestone.
- The negotiation surface and capability document are defined by the
  2025-11-25 schema; advertise only implemented capabilities.
- Multi-revision support is a future decision, not an initial
  requirement.
