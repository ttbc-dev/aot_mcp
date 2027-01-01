# Session lifecycle and method admission (M2-B)

Status: implementation notes for
[issue #41](https://github.com/ttbc-dev/aot_mcp/issues/41), 2026-12-21.
This document describes `AotMCP::Session::Lifecycle`
(`lib/aot_mcp/session/lifecycle.rb`) — the transport- and
registry-independent M2 session lifecycle implementing
[server-contract.md](server-contract.md) "Lifecycle and method
admission". The normative contract remains
[protocol-core.md](protocol-core.md) (§10) and
[server-contract.md](server-contract.md).

The lifecycle owns one connection's state (`fresh` ->
`initialize_accepted` -> `ready` -> `closed`), the negotiated version,
owned client info/capabilities, the initialize result and the opt-in
logging enablement/per-connection log level. It owns no transport,
registry, request tracking, handler dispatch or I/O.

## Transitions

| Method | Behavior |
| --- | --- |
| `Lifecycle.new(server_info:, instructions: nil, logging: false)` | Validates `server_info`/`instructions` and the boolean `logging` option eagerly through M1 `Payload.build_initialize_result` (logging true adds exactly `"logging" => {}` to capabilities), encodes the compact serialized initialize result through `JSONCodec`, and rejects invalid metadata/option or a result over 1 MiB with `ArgumentError` before serving. State starts `fresh`; `log_level` starts as frozen `"info"`. |
| `admit_request(request)` | One classified `Envelope::Request` in. Returns `Admitted(method_name:)` for `tools/list`/`tools/call` in every open state (`pc-req-preinit`), `InitializePending` for a valid `initialize` in `fresh`, `Result(result:)` for a valid `ping` (`Payload::EmptyResult`) and for a valid `logging/setLevel` when `logging: true` (`Payload::EmptyResult`; updates only this connection's log level), `Error(code:, id:, message:)` for duplicate initialize (`-32600`, message `Server already initialized`), invalid params (`-32602`; including invalid `logging/setLevel` when enabled with no level change), unknown request / notification-only method with ID / `logging/setLevel` when `logging: false` (`-32601`), or `Closed` in the terminal state. The lifecycle never invokes handlers or validates tool payloads. |
| `commit_initialize(pending)` | Called by the serving loop only after the initialize reply was successfully written and flushed. Accepts only the exact pending outcome created by this lifecycle while `fresh`; captures negotiated version (`2025-11-25`), owned client info and owned client capabilities, clears the pending record and enters `initialize_accepted`. The offered version is diagnostic data on `InitializePending#offered_version` only and is not retained on the lifecycle. Returns `true`/`false`; repeated or stale commits are no-ops. A write failure calls `close` instead and never enters `initialize_accepted`. The serving loop serializes one frame at a time (`admit_request` -> write/flush -> `commit_initialize`/`close`), so only one pending initialize exists per connection. |
| `route_notification(notification)` | One classified `Envelope::Notification` in. Silent in open states (`Silent(reason:)`); returns `Closed` in the terminal state. A valid `notifications/initialized` moves `initialize_accepted` -> `ready`; premature (`fresh`), duplicate (`ready`) and invalid payloads (validated with M1 `Payload.validate_initialized_params`) change no state; every other notification (including `notifications/cancelled`, `notifications/progress`, `notifications/message`, unknown methods and id-less request methods) is ignored here. Fail-closed: no notification can reply or escape as an exception. |
| `route_response(response)` | Consumes an inbound response-shaped frame (`Envelope::InboundResponse`, well-formed or malformed) silently with no state change in open states (`Silent(reason:)`); returns `Closed` in the terminal state. M2 sends no server-initiated requests. |
| `close` | Terminal connection end (EOF, fatal I/O or write failure): clears per-connection/client-derived state to `closed` (negotiated version, client info/capabilities, pending initialize) and resets `log_level` to `"info"`; immutable server metadata (`server_info`/`instructions`) and logging enablement are configuration, not connection state. Idempotent; cannot reopen. A new connection uses a new `Lifecycle`; instances share no state. |
| `set_log_level(level)` / `log_level` | `log_level` is a frozen String defaulting to `"info"`. `set_log_level` accepts one of `Payload::LOGGING_LEVELS`, returns the frozen assigned level and raises `ArgumentError` without changing state for any other value (including subclasses). Emitted filtering uses RFC 5424 severity order; `close` resets to `"info"`. |

Queries: `state`, `fresh?`, `initialize_accepted?`, `ready?`, `closed?`,
`negotiated_version`, `client_info`, `client_capabilities`,
`log_level`.

Transitions accept only their classified `Envelope` outcome class
(`Request` for `admit_request`, `Notification` for
`route_notification`, `InboundResponse` for `route_response`); any other
object raises `ArgumentError` as a programmer error in every state,
including closed. Envelope-invalid frames are handled by the serving
loop before the lifecycle.

## Method admission table

| Input, after envelope and identity checks | Fresh | Initialize accepted | Ready | Closed |
| --- | --- | --- | --- | --- |
| Valid `initialize` request | `InitializePending`; commit after flush -> accepted | `Error -32600` `Server already initialized`, unchanged | `Error -32600` `Server already initialized`, unchanged | `Closed` |
| Invalid initialize payload | `Error -32602`, unchanged | `Error -32600` duplicate, unchanged | `Error -32600` duplicate, unchanged | `Closed` |
| Valid `notifications/initialized` | Silent, unchanged | Silent, -> ready | Silent, unchanged | `Closed` |
| Invalid initialized payload | Silent, unchanged | Silent, unchanged | Silent, unchanged | `Closed` |
| Valid `ping` | `Result {}`, unchanged | `Result {}`, unchanged | `Result {}`, unchanged | `Closed` |
| Valid `tools/list` / `tools/call` | `Admitted`, unchanged | `Admitted`, unchanged | `Admitted`, unchanged | `Closed` |
| Valid `logging/setLevel` when `logging: true` | `Result {}`, level updated, unchanged | `Result {}`, level updated, unchanged | `Result {}`, level updated, unchanged | `Closed` |
| `logging/setLevel` when `logging: false` (any params) | `Error -32601`, exact ID | `Error -32601` | `Error -32601` | `Closed` |
| Invalid `logging/setLevel` params when `logging: true` | `Error -32602`, level unchanged | `Error -32602`, level unchanged | `Error -32602`, level unchanged | `Closed` |
| Unknown request / notification-only method with ID | `Error -32601`, exact ID | `Error -32601` | `Error -32601` | `Closed` |
| Other notifications / response-shaped frames | Silent, unchanged | Silent, unchanged | Silent, unchanged | `Closed` |

Duplicate initialize takes precedence over payload validation in
accepted/ready: even an invalid initialize payload returns `-32600`
`Server already initialized` with the exact ID and never replaces the
captured client info/capabilities. Every lifecycle `Error` carries the
owned exact request ID (or `nil` when unreadable, D-1); the serving loop
builds the wire envelope with M1 `Envelope.error_envelope(code,
message, id: id)`. Defensive `-32603` outcomes guard against unexpected
failure while revalidating/copying M1 output (`Boundary.isolate_json` or
`build_empty_result` failure); they are unreachable for M1-validated
inputs and covered by code review rather than a fixture (same
convention as M1-H P-6).

## Version negotiation and owned state

Version negotiation always answers `"2025-11-25"` for any valid offered
version string, including unsupported versions (D-12); the result
advertises exactly `{"tools" => {}}` by default or exactly
`{"tools" => {}, "logging" => {}}` when `logging: true`, plus
`serverInfo`/optional `instructions` from the lifecycle's validated
configuration. The
`InitializePending` exposes the offered version for diagnostics but the
result never echoes it. Validated client info and capabilities are deep
copied with `Boundary.isolate_json` into frozen tracker-owned data, so
caller mutation of nested request params after admission cannot change
the pending outcome or captured session state. Unknown client
capabilities are preserved as owned data and never infer feature
support; only the opt-in empty `logging` capability may accompany
`tools`, with no logging sub-members, list-change, resources, prompts,
task or additional capability advertised.

## Tests and evidence

Authored product tests live in
[test/session/lifecycle_test.rb](../test/session/lifecycle_test.rb) and
exercise the actual library module: eager construction/size bound,
fresh/accepted/ready/closed transition table, valid and malformed
initialize, unsupported offered version, duplicate initialize precedence
and message, premature/duplicate/malformed initialized notifications,
ping and pre-init tools admission, opt-in logging capability and
`logging/setLevel` admission/validation in fresh/initialize_accepted/
ready/closed states, per-connection log level default/reset/isolation,
unknown/notification-only requests, silent notifications and
response-shaped frames, write-failure close, owned frozen client state,
closed-state rejection and two-session isolation. Evidence is recorded in
[results/2026-12-21-m2-b-lifecycle.md](results/2026-12-21-m2-b-lifecycle.md).
