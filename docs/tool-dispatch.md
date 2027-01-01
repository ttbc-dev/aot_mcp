# Registry-backed tool dispatch (M2-E)

Status: implementation notes for
[issue #44](https://github.com/ttbc-dev/aot_mcp/issues/44), 2026-12-21.
This document describes `AotMCP::ToolDispatch`
(`lib/aot_mcp/tool_dispatch.rb`) — the transport- and
lifecycle-independent M2 dispatch layer connecting the sealed product
[`ToolRegistry`](../lib/aot_mcp/tool_registry.rb) to M1-H
[`Protocol::Boundary`](protocol-boundary.md) mapping and validation.
The normative contract remains [protocol-core.md](protocol-core.md)
(§§6–7, §9 D-7/D-8/D-11), [protocol-payloads.md](protocol-payloads.md),
[protocol-boundary.md](protocol-boundary.md) and
[server-contract.md](server-contract.md) "Static registry and consumer
boundary". The v0.x public API is frozen in
[api-reference.md](api-reference.md) and
[ADR 0006](decisions/0006-v0x-public-consumer-api-freeze.md): for
`ToolDispatch`, only `.new` and `#handle_classified` are public contract;
`#registry`, `#surface`, `#handler_adapter` and the `HandlerAdapter`
class are internal implementation seams.

## Interface

| Item | Contract |
| --- | --- |
| `ToolDispatch.new(registry:, server_info:, instructions: nil, page_size: 256, logging: false)` | Requires a real `AotMCP::ToolRegistry` that is already sealed; unsealed or non-registry objects raise `ArgumentError` before any frame is handled. `logging` must be a boolean and `page_size` must be an exact Integer in `1..256` (invalid values raise `ArgumentError` eagerly) and both are propagated to the M1 `Boundary::Surface` (logging capability advertisement; pagination page size). Builds that surface from `server_info`/`instructions` and the registry's canonical metadata declarations (`ToolMetadata#to_h`, revalidated and isolated by `Surface`), with the registry-backed adapter as its `Handler`. |
| `ToolDispatch#handler_adapter` | Frozen `ToolDispatch::HandlerAdapter < Protocol::Boundary::Handler`. `#invoke(name, arguments)` looks up the exact registered handler through `ToolRegistry#handler_for` and calls its fixed interface once: legacy `call(arguments)` or additive context-aware `call(arguments, context)` (issue #117). The transient per-call context slot used for context-aware handlers is internal, mutex-coordinated and reset after each invocation; a missing handler fails closed as `Boundary::HandlerContractError` (a `StandardError` mapped in-band by M1-H, never a second dispatch path). |
| `ToolDispatch#handle_classified(classified)` | Passes one classified `Envelope` outcome to M1-H's public `Boundary.handle_classified(classified, surface)` seam and returns `Boundary::Reply` or `Boundary::Silence`. Direct use outside `Server#serve_stdio` supplies an inert detached `HandlerContext` reflecting the supplied request ID/token where available: valid progress/log calls return `false` and emit nothing, while invalid log arguments still validate/raise. No decoding, classification, schema evaluation, error mapping or sanitization is re-implemented here. |
| `ToolDispatch#registry`, `#surface` | Read-only references to the sealed registry and the constructed M1 surface. Dispatch retains no per-call context: the same dispatch serves successive calls, including after failures; server composition uses the internal context plumbing (`#handle_classified_with_context`) for active requests. |

No transport, byte framing, lifecycle state, request tracking or server
loop lives in this module (#45/#46/#41/#42 own those).

## `tools/list` bounded cursor pagination (v0.2.0, issue #115)

`tools/list` is served through the sealed registry-backed surface and
M1-H using the v0.2.0 contract in
[ADR 0012](decisions/0012-v020-public-api-protocol-contract.md) and
[api-reference.md](api-reference.md). Tools are sliced from the sealed
list (including `[]` for an empty registry) in stable insertion order,
at most `page_size` per page, where `page_size` is an exact Integer
`1..256` and defaults to `256` (`ToolRegistry::MAX_TOOLS`). The default
keeps every legal registry on one full page without `nextCursor`,
preserving v0.1.x single-page output; a smaller page size emits
`nextCursor` only when at least one later tool exists, and the final
page omits it. Following issued cursors from the first to final page
enumerates every tool exactly once without gaps or duplicates while the
sealed registry/configuration is unchanged.

Cursors are opaque, deterministic, stateless non-empty
US-ASCII/UTF-8 strings (no LF/whitespace, at most 256 bytes) carrying
the page offset, page size, registry fingerprint and integrity check;
there is no per-connection/server history, token ledger or stored
pagination state. Repeated use of a valid cursor is idempotent and
returns the same page. A cursor for a different registry metadata
fingerprint, a different page size, a malformed/tampered/truncated
value, an empty string, a misaligned offset or an out-of-range offset
is invalid and maps to `-32602` with the exact request ID, no `data`
and zero handler invocations; `null` and non-string cursors are
rejected `-32602` by M1 payload validation first. Direct
`ToolRegistry#list_result(cursor:, page_size:)` raises
`ToolRegistry::InvalidCursorError` before page selection and
`ArgumentError` for an invalid `page_size`, leaving registry state
unchanged.

The registry's seal-time 256-tool and 1 MiB compact `tools/list`
preflight bounds remain in force; each returned validated page result
must also fit 1 MiB and is never silently truncated or partially
emitted. A cursor never mutates the registry, injects tools or
reorders output, and `tools/list` never invokes handlers. The wire
reply stays the validated M1 `ListToolsResult` with only Tool metadata
members (handlers and internal fields never serialized).

**Migration from v0.1.x:** v0.1.x ignored any string cursor and returned
the full list without `nextCursor`. v0.2.0 rejects unissued/empty/forged
cursors with `-32602` even at the default page size. Clients must omit
`cursor` on the first page and replay only server-issued cursors. No
resources/prompts pagination, client page-iteration loop, caching hints
or `list_changed` notification is part of this issue.

## `tools/call` channels (preserved from M1-H)

| Condition | Result / error | Handler calls |
| --- | --- | --- |
| Malformed params, explicit `null`/non-object `arguments`, task-augmented call (`params.task`), unknown or empty tool name | `-32602` with exact ID | 0 |
| Omitted `arguments` | Normalized to a fresh deeply frozen `{}` at invocation; valid call proceeds | 1 |
| Valid params, input schema mismatch | In-band `isError: true` + pinned sanitized text; handler never invoked | 0 |
| Input validation budget/definition failure | Sanitized `-32603` (`Internal error`), no handler invocation | 0 |
| Valid call and result, including explicitly returned tool error | Validated `CallToolResult`; explicit `isError` result exempt from `outputSchema` | 1 |
| Handler raises `StandardError` | In-band `isError: true` + `Tool execution failed`; no exception text/class on the wire | 1 |
| Invalid/unknown/unsupported/over-bound/non-serializable handler result, missing/nonconforming `structuredContent` with declared `outputSchema`, or output-schema mismatch | Sanitized `-32603`; the invalid value is never serialized | 1 |

Every reply carries `jsonrpc: "2.0"`, the exact request ID and exactly
one of `result`/`error`; M1-H P-1–P-9 (no `data`, no raw exception text,
no tasks) remain in force. v0.2.0 (#116/ADR 0012) accepts the five
2025-11-25 content block types with strict shape/bounds validation;
in-bound text-only results remain byte-identical, while results over
1 MiB/block or 4 MiB/content now fail closed `-32603` under the new
content bounds. `resource_link`/embedded `resource` results do not
advertise a `resources` capability or expose resource endpoints. Arguments arrive at the
handler as the deeply frozen M1-H-owned copy; mutating them raises
`FrozenError` and cannot reach the caller's frame. Context-aware
handlers receive the request-scoped `AotMCP::HandlerContext` (active
writer context under `Server`, inert detached context for direct
dispatch); invalid `context.progress` arguments raise `ArgumentError`
before any write and an uncaught one follows the ordinary D-7 sanitized
in-band tool-error mapping.

## Tests and evidence

Authored product tests live in
[test/dispatch/tool_dispatch_test.rb](../test/dispatch/tool_dispatch_test.rb)
and the logging/detached-context seam is covered additionally in
[test/server/logging_test.rb](../test/server/logging_test.rb);
they exercise the real sealed `ToolRegistry` through production
`ToolDispatch` on CRuby and pinned Spinel: construction/sealing gates,
adapter subclass/direct-miss fail-closed, empty and multiple-tool
`tools/list`, v0.2.0 invalid-cursor policy, consumer handlers from
[test/support/consumer_tools/](../test/support/consumer_tools/), omitted
vs explicit-null arguments, malformed params, task-augmented calls,
unknown/empty names, schema-invalid arguments, budget exhaustion,
structured success, explicit tool error, output-schema mismatch/missing
structured content, malformed/non-JSON result, handler raise
sanitization, invocation counters and recovery after every failure
class. Pagination page boundaries, cursor round-trip/tamper/forgery/
foreign/wrong-type/empty cases, deterministic order, bounds and server
wire envelopes are covered in
[test/pagination/list_pagination_test.rb](../test/pagination/list_pagination_test.rb).
Evidence for the v0.2.0 pagination implementation is recorded in
[results/2027-01-01-v020-d-tools-list-pagination.md](results/2027-01-01-v020-d-tools-list-pagination.md)
and the M2-E base contract in
[results/2026-12-21-m2-e-dispatch.md](results/2026-12-21-m2-e-dispatch.md).
