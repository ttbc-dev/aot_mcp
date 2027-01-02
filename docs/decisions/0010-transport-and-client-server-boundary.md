# ADR 0010 — Transport abstraction and client/server boundary for v0.2.0

Status: **accepted decision record**, 2027-01-01; included in the
2027-01-02 v0.2.0 maintainer approval record below
([issue #112](https://github.com/ttbc-dev/aot_mcp/issues/112), v0.2.0-B).
This ADR records the architecture decision only: no transport or client
implementation, no new public classes/methods, no frozen-public-API
change, no protocol-pin update and no release/publication change is
authorized here. Implementation gates remain [post-v010-roadmap.md](../post-v010-roadmap.md)
(v0.2.0-C and later) and the existing release rules.

Related records:

- [ADR 0001](../decisions/0001-independent-implementation.md) (independent
  implementation, zero runtime dependencies, Spinel AOT posture)
- [ADR 0002](../decisions/0002-protocol-revision-2025-11-25.md) (target
  protocol revision `2025-11-25`)
- [ADR 0006](../decisions/0006-v0x-public-consumer-api-freeze.md) and
  [api-reference.md](../api-reference.md) (frozen v0.x public surface)
- [post-v010-architecture-impact.md](../post-v010-architecture-impact.md)
  sections B and C (decision input)
- [protocol-core.md](../protocol-core.md),
  [protocol-boundary.md](../protocol-boundary.md),
  [server-composition.md](../server-composition.md),
  [post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md),
  [product-direction.md](../product-direction.md)
- Evidence: [results/2027-01-01-v020-b-transport-boundary.md](../results/2027-01-01-v020-b-transport-boundary.md)

## Context

The current library is a single 2025-11-25 stdio tools server with a
transport-independent protocol core:

- `AotMCP::Server` owns one synchronous single-reader/single-writer loop
  and calls the concrete `Transport::Stdio` directly
  (`lib/aot_mcp/server.rb:11,73-89,96-123`);
- `Transport::Stdio` combines LF framing/bounds/UTF-8 validation with
  connection read/write/flush I/O (`lib/aot_mcp/transport/stdio.rb:11-20,68-130,140-204`);
- `Protocol::{JSONCodec, Envelope, Payload, Boundary}` and
  `Schema::{Definition, Validator}` are already pure,
  transport-independent modules;
- the v0.x consumer surface is frozen by ADR 0006, including
  `AotMCP::Server` and `AotMCP::Transport::Stdio`
  ([api-reference.md](../api-reference.md)).

Future milestones need three distinct things without introducing a
plugin framework or a generic async stack:

1. v0.2.0 server-core work (progress/log notifications, cancellation,
   deadlines, pagination/content types, and the execution-model decision
   owned by issue #111) needs a bounded outbound notification path that
   shares the single writer/ordering contract with replies;
2. v0.4.0 needs an independent stdio MCP client that shares only the
   pure protocol core and schema modules, with its own outbound request
   IDs, pending-request map, lifecycle initiation and era negotiation;
3. v0.5.0 (protocol `2026-07-28`) and v0.6.0 (Streamable HTTP/OAuth)
   need stateless per-request metadata, MRTR, `subscriptions/listen`
   streams and per-request HTTP response streams, behind separate
   spec-pin and Spinel HTTP/TLS feasibility gates.

The two protocol revisions are not interchangeable and must not be
mixed in shared contracts or server state
([post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md)
"Revision boundary summary"; [ADR 0002](../decisions/0002-protocol-revision-2025-11-25.md)):

| Revision | Transport/session model | Lifecycle and server-to-client behavior |
| --- | --- | --- |
| `2025-11-25` (current target) | stdio LF framing; Streamable HTTP with protocol sessions, POST JSON/SSE response, GET/DELETE semantics | `initialize`/`notifications/initialized` handshake per connection; capability negotiation; optional server-initiated requests (roots/sampling/elicitation); `ping`; cancellation notification |
| `2026-07-28` (future v0.5.0) | stdio and Streamable HTTP; stateless per-request `_meta` (`protocolVersion`, client capabilities/info); no protocol sessions; `subscriptions/listen` long-lived request streams | `server/discover`, per-request metadata, `resultType`, MRTR (`InputRequiredResult`, `inputRequests`/`inputResponses`/`requestState`) replacing server-initiated requests; `ping` removed; roots/sampling/logging deprecated; caching hints |

This ADR uses the revision summary recorded in
[post-v010-feature-gap-analysis.md](../post-v010-feature-gap-analysis.md)
(the source/spec references listed in issue #112) and does not claim
any `2026-07-28` implementation.

## Decision

1. **Adopt a minimal three-part internal transport boundary — framing,
   connection/channel, and session/request context — behind the existing
   frozen public classes.** No public transport interface, registry,
   discovery mechanism or HTTP adapter is added now.
2. **Keep the ownership split below.** Pure protocol/schema modules are
   shared; server lifecycle, request accounting, registry, dispatch,
   composition and the concrete stdio class remain server-owned; a
   future `AotMCP::Client` namespace is client-only and never reuses
   server admission or request-tracker state.
3. **Keep one writer per output stream and bounded units/queues.** A
   future request-scoped response stream is part of the transport
   contract but is implemented only where an approved later milestone
   needs it.
4. **Use static `require_relative` only.** No plugin registry, runtime
   discovery, `const_get`, `autoload`, dynamic require, generic
   async/middleware loop, Rack dependency, or protocol-revision mixing.
5. **Defer implementation.** v0.2.0 implements only the internal seam
   needed by approved v0.2.0 features (notification/writer ordering);
   client and modern-protocol/HTTP work stay with their gated
   milestones below.

## Module ownership matrix

Status verified against the current tree on 2027-01-01. Line numbers
are current-tree references; any later refactor must update this table
in the same reviewed change.

| Module / file | Current reference | Classification | Ownership rule |
| --- | --- | --- | --- |
| Top-level entry / version | `lib/aot_mcp.rb:3-11`; `lib/aot_mcp/version.rb:4` | Shared entry | Static `require_relative` graph only; `AotMCP::VERSION` is shared identity; no dynamic loading |
| `AotMCP::Protocol::JSONCodec` / `CodecError` | `lib/aot_mcp/protocol/json_codec.rb:18,77-79,81,103` | Shared pure | Transport-independent JSON value domain, decode/encode, depth/value bounds; no I/O or session state |
| `AotMCP::Protocol::Envelope` | `lib/aot_mcp/protocol/envelope.rb:40,41-58,66-138,141,175,198,219,270` | Shared pure | Message classification, envelopes, error builders, id echo and silence rules; no session state |
| `AotMCP::Protocol::Payload` | `lib/aot_mcp/protocol/payload.rb:72-74,550,582,616,639,869,993,1066` | Shared pure | Wire payload/result types, validators and builders; client-side result/notification validation may be added later only as pure helpers |
| `AotMCP::Protocol::Boundary` (`Reply`, `Silence`, `Handler`, `Surface`) | `lib/aot_mcp/protocol/boundary.rb:62,77,101,128,145,265,271,285,310,332,372,398,410` | Shared protocol composition; server-only adapter | `handle_text`/`handle_value`/`handle_classified` and reply/silence mapping are pure single-message composition; `Surface`, `Handler#invoke` and server method dispatch are server-facing and must not become client state or generic cross-side dispatch |
| `AotMCP::Schema::Definition` | `lib/aot_mcp/schema/definition.rb:66,67-71,130,170` | Shared pure | Bounded 2020-12 declaration; no I/O or registry state |
| `AotMCP::Schema::Validator` | `lib/aot_mcp/schema/validator.rb:89,90-93,171,177` | Shared pure | Bounded instance evaluation; shared by server argument validation and future client result validation |
| `AotMCP::Session::Lifecycle` | `lib/aot_mcp/session/lifecycle.rb:21,22-28,137,188,220,243,273,286` | Server-only | Per-connection server admission/era state and capability capture; never reused as client initiation/negotiation |
| `AotMCP::Session::RequestTracker` | `lib/aot_mcp/session/request_tracker.rb:52,57-58,236,294,373,390,409,429,440` | Server-only | Tracks inbound pending/active request IDs only (bounded, no lifetime completed-ID history); never reused as client outbound pending map |
| `AotMCP::ToolRegistry` | `lib/aot_mcp/tool_registry.rb:30-32,53,83,98,104,113,137` | Server-only | Startup tool metadata/handler registry, seal and list view; a client has server-advertised metadata only |
| `AotMCP::ToolDispatch` / `HandlerAdapter` | `lib/aot_mcp/tool_dispatch.rb:16,21,58,89` | Server-only | Registry-backed server dispatch seam; client dispatch is a separate future concern |
| `AotMCP::Server` | `lib/aot_mcp/server.rb:36,73,96,126,176,230,254,327,333` | Server-only | Server composition, outcome ordering, write/transition commit and cleanup; directly requires/instantiates `Transport::Stdio` (`server.rb:11,87`); no client branching or dynamic transport loading |
| `AotMCP::Transport::Stdio` | `lib/aot_mcp/transport.rb:8`; `lib/aot_mcp/transport/stdio.rb:10-20,25-66,68,79,115,182` | Transport layer (server-facing public class; framing eligible for internal shared extraction) | Owns LF framing/bounds and connection read/write/flush today; frozen public methods/constants remain unchanged; future clients use a separate client adapter or an internal pure framing helper after API review, never client state inside `Server` |
| Future `AotMCP::Client` namespace (not present in this tree) | Issue #112 and [post-v010-architecture-impact.md](../post-v010-architecture-impact.md) section C | Client-only (v0.4.0) | Own state machine, outbound ID allocation/non-reuse, pending response map, capability/era negotiation, client notification/request handling and stdio subprocess adapter; must not require or branch on server lifecycle/registry/dispatch state |

A future shared addition belongs in `Protocol`/`Schema` only when both
sides need it and it stays pure (no transport, registry, lifecycle or
I/O state). Server modules never branch on a "client mode" flag, and
client code is not loaded dynamically from the server path.

## Minimal transport contract

### Responsibilities

| Part | Owns | Does not own |
| --- | --- | --- |
| Framing | Bytes ↔ one complete JSON-RPC text message: delimiter, accumulation/input bound, UTF-8/trailing-CR validation, oversize handling, outbound message validation/copy and delimiter append | JSON decoding, message classification, payload/schema validation, session/lifecycle state, handler dispatch |
| Connection / channel | Typed inbound read outcome, outbound single-unit write through one writer, close/EOF/failure, and whether the transport can carry concurrent request-scoped streams | Protocol lifecycle, request-ID accounting, tool registry, notification policy |
| Session / request context | Server connection lifecycle (`Session::Lifecycle`), inbound request accounting (`Session::RequestTracker`), active-request notification ordering, and later per-request response-sink association | Byte framing, JSON codec, envelope/payload contracts |

`Server` currently owns loop ordering and transport error-to-wire mapping
(`lib/aot_mcp/server.rb:96-123,327-358`). That ordering remains server
composition, not transport internals; the transport contract only fixes
the units and outcomes the composition consumes.

### Contract

| Item | Contract | Current stdio realization | Future Streamable HTTP mapping (design only, not implemented) |
| --- | --- | --- | --- |
| Inbound unit | One complete wire JSON-RPC message text, UTF-8, destination-decoded only by `Protocol::Envelope`/`JSONCodec`; never a decoded Hash or batch | `Transport::Stdio#read_outcome` returns `Frame#text` or typed failure (`stdio.rb:25-66,79-108`); strict LF, 1 MiB frame bound, 4096-byte read chunks, trailing-CR/invalid-UTF-8 rejection, oversize frame discarded through next LF/EOF without accumulation (`stdio.rb:12-13,79-108,140-180`) | One POST body JSON-RPC message (2025-11-25 and 2026-07-28); revision-specific metadata is validated by the appropriate era path, not by framing; `2026-07-28` `subscriptions/listen` is a request-scoped stream, not a new frame delimiter |
| Outbound unit | One complete serialized JSON-RPC envelope text, validated/copied before write; transport adds its delimiter; one atomic write through the single writer; no diagnostics to protocol output | `write_message` validates exact String/non-empty/UTF-8/no raw LF/≤8,388,608 bytes, copies, appends one LF, writes and flushes, rejects short write and never retries after possible partial write (`stdio.rb:14,115-130,182-204`); `Server#bounded_reply_json` replaces over-bound replies before write (`server.rb:327-358`) | POST response body JSON or SSE event for the request's sink; notifications/replies use that stream's single writer; HTTP status/headers and OAuth/security stay in the HTTP adapter (v0.6.0), never in the protocol core |
| Stream/session scope | Session state is explicit per transport-era; a connection is not automatically a modern protocol session | One connection per `serve_stdio` call with fresh `Lifecycle`/`RequestTracker` (`server.rb:73-89`); state never crosses calls | `2025-11-25`: HTTP adapter may own session-scoped state (`Mcp-Session-Id`, GET/DELETE lifecycle) with exactly the same server admission rules; `2026-07-28`: stateless per-request metadata, no protocol session, adapter owns HTTP lifecycle; the two era contracts are separate and never share state casually |
| Ordering | Per output stream total order for stdio; request-scoped notifications precede that request's terminal reply; no notification after completion; envelopes never interleave or split; concurrent streams allowed only when declared by the transport | Single synchronous loop reads one frame, handles it completely, writes/flushes one reply, then reads next (`server.rb:96-123,327-331`); no background writer | Per-request/response-stream order; independent POST streams may be concurrent only under a declared bounded concurrency policy; a shared connection writer (if any) still serializes whole envelopes; no generic async loop required by this contract |
| Backpressure / bounds | Bounded inbound frame, bounded outbound message, bounded outstanding requests/queues; no unbounded queue/timer/thread-per-request accumulation; input backpressure remains consumer/IO-owned | 1 MiB input frame (`stdio.rb:12`), 8 MiB output (`stdio.rb:14`), one pending and one active server request (`request_tracker.rb:24-42,236-402`); pipe backpressure applies to pipelined input | Adapter/config declares bounded request/stream sizes and concurrency; per-request sink has a terminal response and bounded notification handling; exceeding bounds fails closed/sanitized, never silently truncates |
| Error / close outcomes | Typed local outcomes distinguish framing error, clean close/EOF, I/O failure and write failure; framing errors map to pinned wire errors where a reply exists; fatal I/O closes with failure and no retry; local client I/O errors are not wire replies | `Frame` → classify; `OversizeFrame` → `-32600` with no id; `InvalidEncoding(reason)` → `-32700` with no id; `EndOfInput` → close/status 0; `ReadFailure`/unexpected → close/status 1; `InvalidOutput` before write or `WriteFailure` → close/status 1, no second reply (`server.rb:96-123`; `stdio.rb:18-20,25-66`) | Adapter maps HTTP status/stream closure/abort and malformed transport input to the same typed/local outcomes; protocol-level errors stay envelope replies built by the era-appropriate core; no exception text or diagnostics on the wire |
| Per-request response stream | A future transport may associate one inbound request unit with an optional bounded response sink; notifications for that request and its single terminal reply go only to that sink, in ordering/bounds above; stdio may use the shared connection sink | Today one connection output (`Transport::Stdio` output stream) is the implicit sink; notifications are not emitted yet; `Server` writes replies through the transport (`server.rb:327-331`) | POST response JSON or SSE stream, or a `2026-07-28` `subscriptions/listen` stream, maps to a per-request sink; acknowledgement/correlation/cancellation metadata stays era-specific; the seam is internal and is implemented only when approved (v0.6.0 or modern stream work) |

### Error mapping summary

| Outcome | Wire/behavior | Owner |
| --- | --- | --- |
| Oversize inbound frame | `-32600` with no `id`, service continues | `Transport::Stdio` outcome → `Server` write (`server.rb:103-104`) |
| Trailing CR / invalid UTF-8 frame | `-32700` with no `id`, service continues | `Transport::Stdio` outcome → `Server` write (`server.rb:105-106`) |
| Clean EOF | Close session, return `0`; unterminated tail dropped | Transport outcome + composition (`server.rb:107-109`) |
| Read I/O failure / unexpected transport outcome | Close session, return `1`, no reply | Composition (`server.rb:110-115`) |
| Outbound invalid/oversized message before write | No write; direct `Transport::Stdio` raises `InvalidOutput`; server returns `1` | Transport contract (`stdio.rb:182-204`; `server.rb:120-122`) |
| Short write / write/flush failure | No retry after possible partial write; server returns `1` | Transport contract (`stdio.rb:115-130`; `server.rb:117-119`) |
| JSON parse error / envelope error | `-32700` / `-32600` as already pinned by M1 | `Protocol::JSONCodec` / `Envelope` (`json_codec.rb:18,81`; `envelope.rb:141,175,219,248`) |
| Future HTTP/stream transport failure | Typed local failure/closure for that sink/connection; no fabricated wire success; era-appropriate protocol error only through core builders | Future HTTP adapter + shared core (v0.6.0) |

## Client/server boundary

### Shared, server-only, client-only

- **Shared pure:** `Protocol::JSONCodec`, `Protocol::Envelope`,
  `Protocol::Payload`, `Schema::Definition`, `Schema::Validator`, and
  the pure single-message composition seam of `Protocol::Boundary`
  (`Reply`/`Silence` mapping). These stay free of transport, registry,
  lifecycle and mutable cross-connection state.
- **Server-only:** `Session::Lifecycle`, `Session::RequestTracker`,
  `ToolRegistry`, `ToolDispatch`, `Boundary::Surface`/`Handler` adapter,
  `Server`, and the concrete `Transport::Stdio` class as currently
  exposed. Their state machines and bounds are not reused by clients.
- **Client-only (future v0.4.0):** a separate `AotMCP::Client` namespace
  with its own state machine, outbound request accounting, pending
  response map, capability/era negotiation, client notification/request
  handling and stdio subprocess adapter. No server module changes to
  "support client mode"; no server-only state is moved into shared code.

### Request IDs and pending-request ownership

| Side | Ownership | Rules |
| --- | --- | --- |
| Server | `Session::RequestTracker` (`request_tracker.rb:52-58,236-402`) | Tracks inbound requests only: at most one pending ID and one active request record; exact type-sensitive String/Integer comparison; owned immutable copies; duplicate pending/active or unreadable/over-bound ID rejected `-32600`; no lifetime history of completed IDs and no replay detection (sender obligation, issue #79); close clears state |
| Client (future) | Client namespace state machine (not present) | Sender allocates outbound IDs and MUST NOT reuse an ID in a session (legacy) while its request is pending/used; owns a bounded pending-response map keyed by exact type-sensitive ID, matching responses to caller requests, plus timeout/cancellation outcomes; never reuses server admission semantics or server tracker class |

Both sides preserve exact string/integer ID echo, never coerce types,
treat equivalent decoded strings as the same ID while preserving the
original wire value, and keep per-ID/outstanding state bounded. A
response-shaped frame from the client side is consumed only by the
owner that has an outstanding outbound request; a server with no
outbound requests keeps it silent (`envelope.rb` D-2;
`lifecycle.rb:273-284`; `request_tracker.rb:429-435`).

### Capability negotiation and lifecycle values

- Shared wire value types are `Payload::InitializeParams` /
  `InitializeResult` (validators/builders at `payload.rb:582,616,639`)
  and the protocol version constant (`payload.rb:73`, `"2025-11-25"`).
- The server owns admission: `Session::Lifecycle` starts `fresh`,
  accepts one valid `initialize`, commits only after the reply is
  written/flushed, stores client info/capabilities and negotiated
  version, and advertises only implemented-server capabilities
  (`lifecycle.rb:21-28,137,188,220,243`; current contract `{"tools":{}}`
  in [protocol-core.md](../protocol-core.md) §6). Server `ping` and
  pre-ready serving policy remain server admission rules.
- The future client owns initiation: sending `initialize`, validating
  the result/capabilities/instructions, deciding whether the negotiated
  version is usable, and never using an undeclared capability. It stores
  the server's advertised metadata but does not instantiate server
  registries or lifecycle state.
- `2026-07-28` negotiation (per-request `_meta` metadata,
  `server/discover`, `supportedVersions`, `-32022`) belongs to the
  v0.5.0 spec-pin/dual-era decision; it is not added to the legacy
  `initialize` path or shared value types in v0.2.0.

### Legacy server-to-client requests vs modern MRTR

| Path | Current/future contract | Required seam | Scope |
| --- | --- | --- | --- |
| `2025-11-25` server-initiated requests (roots/sampling/elicitation) | Server currently sends no requests; inbound responses are silent and uncorrelated (`server.rb:162-171`; `envelope.rb` D-2); if ever approved, server needs outbound-request pending state, reader demultiplexing while a handler waits, timeout/cancellation and response correlation | Future server request-pending map + reader route; never a shared client request tracker or a server branch on client flags | v0.2.0: none; v0.4.0/v0.5.0 only after explicit maintainer decision (legacy features deprecated in `2026-07-28`) |
| `2026-07-28` MRTR (`InputRequiredResult`, `inputRequests`/`inputResponses`/`requestState`) | Server does not send server-initiated requests; server returns an input-required result and the client retries with a new request ID; result/requestState integrity, principal and replay/TTL rules apply | Future shared payload/result extension and era-aware boundary result handling; client retry/state handling in client namespace | v0.5.0 only, after spec-pin/dual-era decision; not in v0.2.0 and not mixed with legacy S2C |

### Static require layout

The current entry statically requires all server/shared modules with
`require_relative` (`lib/aot_mcp.rb:3-11`), and `Server` statically
requires `transport/stdio` and instantiates it concretely
(`server.rb:11,87`). `lib/` contains no `eval`, `method_missing`
dispatch, runtime code generation, dynamic require, `autoload`,
`const_get`-driven loading or engine fork ([api-reference.md](../api-reference.md)
"Same source, static structure"; [product-direction.md](../product-direction.md)).

Future client files are added under the existing `lib/aot_mcp/`
subtree with explicit static `require_relative` edges behind an
approved client entry/API decision. A server-only consumer must not
pull in a client HTTP stack (and no HTTP stack exists in v0.2.0);
a client entry must not require `Server`, `ToolRegistry`,
`ToolDispatch`, `Session::Lifecycle`, `Session::RequestTracker` or the
concrete `Transport::Stdio` class unless an explicit reviewed decision
says so. Any new external dependency remains out of scope until its
license/native review; stdlib `json` is the only current runtime
dependency.

## Additive internal refactorings and milestone follow-ups

| Milestone | Needed work | Explicitly deferred |
| --- | --- | --- |
| v0.2.0 (C/F/G/H follow-ups; #111 outcome and #114 contract govern implementation) | Internal framing-vs-channel split behind the frozen `Transport::Stdio` surface; a single bounded outbound writer/sink abstraction shared by replies and progress/log notifications so ordering, output-bound replacement and no-post-completion rules have one owner; keep the synchronous loop unless #111 decides otherwise; no public API change here | Handler/context public API, timeout semantics, pagination/content types, logging capability values and any new public entry point are decided in `v0.2.0-C`/feature issues |
| v0.4.0 (MCP Client Foundation) | Future `AotMCP::Client` namespace, client state machine, outbound ID/pending map, client stdio adapter (subprocess/EOF/stderr), client-side result/notification validation and era-negotiation foundation; extract pure shared helpers only when the concrete client needs them | Server refactoring for hypothetical reuse; legacy S2C requests without maintainer decision; HTTP client |
| v0.5.0 (Modern Protocol `2026-07-28`) | Reviewed spec-pin/dual-era decision; per-request metadata, `server/discover`, `resultType`, `InputRequiredResult`/MRTR, `subscriptions/listen` acknowledgement/correlation/cancellation, caching hints, new error codes; client retry/era handling | Mixing modern features into the `2025-11-25` paths; HTTP transport implementation |
| v0.6.0 (Remote MCP) | After Spinel HTTP/TLS feasibility PASS or approved separate support decision: Streamable HTTP adapter, per-request response streams, legacy session vs modern stateless HTTP adapter semantics, OAuth 2.1/security/Origin/Host rules | HTTP in v0.2.0; unbounded streams/queues; OAuth logic in shared protocol core; deprecated 2024-11-05 HTTP+SSE |

Internal refactorings in v0.2.0 must preserve every frozen public method,
constant and error class in [api-reference.md](../api-reference.md).
Any public addition (for example a handler execution context or client
API) is a proposal for the reviewed `v0.2.0-C` or v0.4.0 API contract,
not implemented by this ADR.

## Non-goals and rejected alternatives

### Non-goals

- No transport plugin registry, runtime transport discovery,
  `const_get`/reflection loading, dynamic `require` or `autoload`.
- No generic async event loop, worker pool, Fiber scheduler, middleware
  pipeline or Rack compatibility layer in the stdio core.
- No HTTP/SSE server or client implementation in v0.2.0; no OAuth.
- No public API break or new public class/method in this issue; the
  frozen v0.x surface stays as documented in ADR 0006.
- No MCP client implementation, no legacy server-initiated requests in
  v0.2.0, no `2026-07-28` lifecycle/MRTR/subscriptions implementation.
- No moving server lifecycle/admission into shared code for imaginary
  reuse; no mixing `2025-11-25` and `2026-07-28` semantics.
- No new runtime dependency and no toolchain pin or release change.

### Rejected alternatives

| Alternative | Why rejected |
| --- | --- |
| Keep concrete `Transport::Stdio` as the only transport and duplicate LF framing/bounds in future adapters | Duplicates wire framing, UTF-8/bounds and error behavior across transports; the minimal framing/channel split is sufficient and preserves one behavior owner |
| Define a full public abstract `Transport` interface with registration/discovery | Over-abstraction without a v0.2.0 need; conflicts with static structure, Spinel whole-program analysis and the frozen public surface; `Transport::Stdio` stays unchanged behind an internal seam |
| Generic async event loop / Fiber scheduler / middleware pipeline / Rack adapter | Execution model is owned by #111; unnecessary for stdio tools, Spinel scheduling/streaming risk, adds scheduler/backpressure complexity and conflicts with the minimal-dependency, explicit design |
| Share `Session::Lifecycle` and `Session::RequestTracker` with the client | Server inbound admission/id accounting and client outbound initiation/pending-response state are different state machines and error semantics; sharing would leak server policy into clients |
| Implement Streamable HTTP or `2026-07-28` stateless/MRTR/`subscriptions/listen` now | Requires separate v0.6.0 HTTP/TLS feasibility and v0.5.0 spec-pin/dual-era decisions; adding modern behavior to `2025-11-25` mixes revisions and overclaims unsupported protocol scope |
| Make the server branch on a client flag or dynamically load client code | Violates static dispatch/no-reflection posture and couples server binary/source closure to client concerns; a separate client namespace keeps both independently testable |

## Invariants for future implementation

- Every outbound message is one complete M1-serialized envelope written
  through the single owner for its output stream; no interleaving,
  splitting or post-partial-write retry; request-scoped notifications
  precede that request's terminal reply and stop after completion; the
  8 MiB output bound and sanitized replacement apply to every outbound
  envelope, not only current replies.
- Transport framing owns bytes/delimiter/bounds; JSON decoding,
  classification, payload/schema validation and session admission occur
  exactly once per message in their existing owners.
- Framing/read/write failures map to the pinned local/wire outcomes;
  fatal I/O closes with failure status; no diagnostics or exception
  text reach stdout or wire errors.
- Server and future client request state stay separate and bounded;
  IDs are type-sensitive exact values, no lifetime completed-ID history
  or unbounded pending/queue/stream state is introduced.
- All loading is static `require_relative`; no public surface change
  without an API decision/migration note; legacy and modern protocol
  revisions never mix in one path.

## Consequences

- `v0.2.0-C` (#114) must confirm any shared/API additions needed for
  progress/cancellation/notification work against this boundary; #117,
  #118 and #119 can build on the single-writer/outbound contract without
  changing the public `Transport::Stdio` surface.
- v0.4.0 client work starts with an additive client namespace and own
  state machine; shared pure protocol pieces are reused, server state
  machines are not.
- v0.5.0 and v0.6.0 have explicit revision/spec-pin and Spinel
  HTTP/TLS feasibility gates; this ADR does not authorize either.
- No product source, example, test, pin, release or frozen API file is
  changed by this decision; verification evidence is recorded in
  [results/2027-01-01-v020-b-transport-boundary.md](../results/2027-01-01-v020-b-transport-boundary.md).

## v0.2.0 maintainer approval record (2027-01-02)

The maintainer decision recorded in issue #120 (2027-01-02 comment) and
release tracking issue #154 approves the v0.2.0 implemented and verified
Public API/compatibility contract (#114–#120 and related ADRs, including
this accepted transport/client boundary decision). This is a product-
specification decision only; it does not approve a release candidate,
tag, release, publication or any change to this accepted boundary.
