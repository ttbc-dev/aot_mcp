# Protocol boundary and M2 hand-off (M1-H)

Status: M1 implementation notes for
[issue #30](https://github.com/ttbc-dev/aot_mcp/issues/30), 2026-12-21.
This document describes `AotMCP::Protocol::Boundary`
(`lib/aot_mcp/protocol/boundary.rb`) — the transport-independent
composition of the M1 protocol core — pins the channel choices the
frozen contract left open, and records the hand-off to M2. The
normative contract remains
[protocol-core.md](protocol-core.md); the authority pins are in
[pins/toolchain.json](pins/toolchain.json) (spec/schema `f440e1ea`,
Ruby SDK reference `87cb94cc`).

M1-H delivered an in-memory, single-frame library boundary; at that
2026-12-21 baseline it was not a runnable MCP server (no transport,
lifecycle state, registry or public server API yet — those were M2
work). This document keeps the M1-H contract and hand-off notes;
M2 subsequently added the server/stdio/registry/lifecycle/client
harnesses, and v0.2.0 adds bounded `tools/list` pagination (#115,
`Protocol::ListPagination`/`Surface`/`ToolDispatch`/`Server`), five
content block types (#116), context-aware handler progress (#117),
cooperative cancellation/deadline and opt-in bounded execution (#118),
and opt-in 2025-11-25 logging (#119) on the same boundary seam.

## Entry point

| Item | Contract |
| --- | --- |
| `Boundary.handle_text(text, surface)` | One wire text frame in: `JSONCodec` decode + `Envelope.process` classification + boundary handling. Unparseable text (bad JSON, invalid UTF-8, non-String) is `-32700` with no `id` member. |
| `Boundary.handle_value(value, surface)` | Same pipeline for an already-decoded JSON value (`Envelope.classify`). Non-object values are `-32600`. |
| `Boundary.handle_classified(classified, surface)` | Public classified-frame seam ([#51](https://github.com/ttbc-dev/aot_mcp/issues/51)): one `Envelope` outcome in (`Envelope.process` / `Envelope.classify` result — `Invalid`, `InboundResponse`, `Notification` or `Request`) and the same boundary outcome out, without re-running decoding or classification. M2 session routing uses it to route `Invalid` / `InboundResponse` / `Notification` itself before handing `Request` to this one call. A value that is not an `Envelope` outcome fails closed as sanitized `-32603` with no `id` member. |
| `Boundary::Reply` | `#envelope` (deeply frozen module-owned JSON object), `#json` (the only sanctioned serialization path, `Envelope.reply_json`), `#error?`. Every reply carries `jsonrpc: "2.0"`, the request `id` echoed byte-exact (a module-owned plain String copy for String ids, or the Integer; the member absent — never `null` — when the id was unreadable/invalid or not encodable as wire JSON, e.g. an ASCII-8BIT String passed through `handle_value` or an `Envelope.classify`-produced Request handed to `handle_classified`), and exactly one of `result`/`error`. |
| `Boundary::Silence` | `#reason` (local diagnostic string, not wire output: `"notification"` or `"inbound-response"`). Nothing is written for this frame. |
| `Boundary::Surface` | Frozen, pre-validated server view: `server_info` (Implementation), optional `instructions`, `tools` (frozen Array of validated `Payload::ToolMetadata` — `#name`/`#input_schema`/`#meta` accessors, not the declaration Hashes the constructor accepts), `handler` (a `Boundary::Handler`). |
| `Boundary::Handler` | Subclass and implement `#invoke(name, arguments)`: return a `CallToolResult`-shaped Hash or a `Payload::CallToolResult`; raise `StandardError` to signal a tool execution failure (mapped in-band, D-7). The default `#invoke` raises `Boundary::HandlerContractError` (a `StandardError`), so an unimplemented handler maps in-band instead of escaping as an uncaught `NotImplementedError` (`ScriptError`). `arguments` is a deeply frozen module-owned copy of the admitted argument tree (`{}` when absent): in-place mutation at any depth raises `FrozenError` and never touches the caller's frame. |

The boundary is **stateless across frames**: the same frame and
`Surface` always produce an equal outcome regardless of earlier frames,
and no dispatch exists beyond the pinned M1 method surface. Lifecycle
state, an in-flight id registry, cancellation routing, progress-token
correlation, stdio framing and the public server API remain M2/server-owned
(protocol-core.md §10). Pagination was listed as M2 work in the M1-H
hand-off; v0.2.0 (#115) implements stateless bounded `tools/list`
cursor/page-size slicing through `Protocol::ListPagination`,
`Boundary::Surface`, `ToolDispatch` and `Server` on this same boundary
seam, so it is no longer pending M2 work.

## Composition map

| Concern | Owner (M1 module) | Boundary uses it for |
| --- | --- | --- |
| Wire value domain, JSON decode/encode, depth/value bounds | `Protocol::JSONCodec` (M1-C) | `handle_text` decode; every `Reply` serialization |
| Message classification, envelope validation, error builders, id echo rules | `Protocol::Envelope` (M1-D) | frame class; `-32700/-32600/-32602/-32601/-32603` envelopes |
| Method contract lookup, payload shapes, payload builders, tool metadata | `Protocol::Payload` (M1-G) | `contract_for`, params validators, result builders/validators |
| Schema declaration subset, tool root gate | `Schema::Definition` (M1-E) | through `Payload.validate_tool` at `Surface` construction and `tools/list` |
| Instance evaluation, bounds | `Schema::Validator` (M1-F) | `validate_tool(inputSchema, arguments)` and `validate_tool(outputSchema, structuredContent)` |
| Composition, channel mapping, sanitization | `Protocol::Boundary` (M1-H) | this module |

The boundary never re-implements a shape, a schema check or an error
builder: every payload shape is the M1-G validator's, every schema
decision the M1-E/M1-F outcome's, every envelope the M1-D builder's.

## Wire mapping

| Frame / failure | Outcome | Wire |
| --- | --- | --- |
| unparseable text | `Reply` | `-32700`, no `id` member (D-1) |
| invalid envelope (`pc-cls-*`, `pc-err-invalid`, `pc-sil-notify-invalid`) | `Reply` | the envelope layer's reply (`-32600`, or `-32602` for request `params` non-object), `id` echoed iff readable+valid |
| well-formed notification (known or unknown method, valid or invalid payload) | `Silence` | none — a notification is never answered (`pc-sil-notify`); a notification naming a request method is not dispatched (D-3) |
| inbound response-shaped frame (well-formed or malformed) | `Silence` | none (D-2) |
| request for an unknown method, or a notification-only method carrying an `id` | `Reply` | `-32601`, `id` echoed (D-4) |
| request payload shape failure (`InvalidParams`, `Unsupported` from a params validator) | `Reply` | `-32602`, `id` echoed |
| `initialize` valid params | `Reply` | result: `protocolVersion` always `"2025-11-25"` (D-12), `capabilities` exactly `{"tools":{}}` or `{"tools":{},"logging":{}}` when the `Surface` opts into logging, `serverInfo`/`instructions` from the `Surface` |
| `ping` | `Reply` | result `{}` (EmptyResult, D-9) |
| `tools/list` | `Reply` | result: validated `ListToolsResult` page per v0.2.0 #115 (`page_size` default 256 full single page without `nextCursor`; smaller page size/valid cursor may emit opaque stateless `nextCursor`; invalid cursor `-32602` exact ID, no handler) |
| request whose `id` cannot be a wire JSON string (non-UTF-8/US-ASCII or invalid encoding; reachable through `handle_value` or an `Envelope.classify`-produced Request handed to `handle_classified`) | `Reply` | `-32600` with the `id` member absent (D-1); never raises while building the reply |
| `tools/call` valid params, unregistered or empty `name` | `Reply` | `-32602` (`pc-call-unknown`) — distinct from argument validation and handler execution |
| `logging/setLevel` when the `Surface` opts into logging | `Reply` | valid closed params → `{}` exact ID; malformed/missing/unknown/extra params → `-32602` exact ID, no `data`; the pure boundary holds no per-connection level state |
| `logging/setLevel` when the `Surface` does not opt into logging | `Reply` | `-32601` exact ID (known contract method disabled) |
| `tools/call` carrying `params.task` (task-augmented execution) | `Reply` | `-32602` explicit rejection (P-9); handler never invoked |
| `tools/call` arguments failing `inputSchema` | `Reply` | result: `isError: true` + text block; handler never invoked (`pc-call-schema-invalid`, D-11) |
| `tools/call` handler raises `StandardError` | `Reply` | result: `isError: true` + fixed text; exception text never on the wire (`pc-call-handler-error`, D-7) |
| `tools/call` handler result invalid, unsupported, or violating `outputSchema` | `Reply` | `-32603`, sanitized; the invalid value is never serialized (`pc-call-bad-result`, D-8) |
| argument evaluation bound (`BudgetExceeded`) or `InvalidDefinition` | `Reply` | `-32603`, sanitized; handler never invoked (P-2) |
| unexpected internal failure while handling a request | `Reply` | `-32603`, sanitized, `id` echoed (`pc-err-internal`); service continues on the next frame |

## Error policy (pinned in M1-H)

The frozen contract leaves a few channels open. M1-H pins them here
with rationale. Every choice that is reachable through the M1 modules
has an authored fixture case in
[test/protocol/boundary_test.rb](../test/protocol/boundary_test.rb);
P-6 is a fail-loud guard that no current params validator can trigger
(its branch is covered by code review, not by a fixture).

| ID | Decision | Rationale |
| --- | --- | --- |
| P-1 | A notification whose payload fails shape validation is dropped silently; the notification validation path is fail-closed (`rescue StandardError` → `Silence`), so no exception can turn a notification into a reply or escape to the transport. | A notification has no reply channel (`pc-sil-notify`); answering it would violate the spec's "receiver MUST NOT send a response". Envelope-level failures on id-less frames still answer `-32600` because they were never well-formed notifications (`pc-sil-notify-invalid`). |
| P-2 | `BudgetExceeded` or `InvalidDefinition` during argument evaluation → `-32603` sanitized; the handler is never invoked. | The tool's schema was validated at `Surface` construction, so a definition failure is an internal invariant break; an over-bound argument tree is a resource limit, not a params shape (which would be `-32602`) nor a tool-origin error (which would be in-band). Fail closed with the sanitized internal channel. |
| P-3 | An `Unsupported` handler result (e.g. an unknown member of a supported content block) → `-32603` sanitized. | Valid JSON outside the supported subset returned by the server itself is a handler-result contract failure (D-8): never serialized, never silently downgraded. v0.2.0 (#116/ADR 0012) accepts the five content block types; malformed/unknown/over-bound content is `InvalidResult` and unknown members are `Unsupported`, both mapping to the same sanitized channel. |
| P-4 | When a tool declares `outputSchema`, a non-error result MUST carry `structuredContent` conforming to it; an `isError: true` result is exempt. | Spec tools "Output Schema": "Servers **MUST** provide structured results that conform to this schema". An error result carries no structured payload; requiring one would break the in-band error channel (D-7). |
| P-5 | Fixed wire texts: argument validation is `Invalid arguments for tool <name>: <instance_path> (<keyword>)`; handler failure is `Tool execution failed`. | Deterministic, program-supplied diagnostics derived only from M1-F's contract fields (`instance_path`, `keyword`) or a constant — no exception message, class name, or backtrace (CWE-209). |
| P-6 | `Unsupported` from a request-params validator maps to `-32602`. | Matches the M1-G outcome table ("`-32602` for a request payload"); currently no params validator returns `Unsupported`, so the branch is a fail-loud guard. |
| P-7 | Error replies carry no `data` member. | Internal diagnostics (`path`, `reason`, exception text) stay in-process; the wire gets the pinned message only (CWE-209). |
| P-8 | A result that cannot be encoded (over the codec's depth/value bounds) → `-32603` sanitized. The guard is `result_reply`, which rescues `Envelope.result_envelope`'s eager encodability check; the validated result tree is then admitted to the exact-class JSON domain (`Boundary.isolate_json` — nested Hash/Array/String subclasses, non-finite numbers, non-encodable strings, object keys that collapse to fewer distinct strings in a plain Hash (`compare_by_identity` inputs, same admission rule as M1-E's `copy_json_value`), cycles (detected with bound `Object#equal?`, not the candidate's override) and nesting deeper than 256 are rejected as invalid handler results → `-32603`, never an unbounded recursion) and `Reply#initialize` takes a deep-frozen module-owned copy of the envelope, so a built `Reply` always serializes (`Reply#json` re-encodes that immutable copy) and a handler retaining its result Hash cannot change a reply afterwards. | D-8: an unencodable result is never serialized, partially or otherwise; the outcome-frozen invariant holds even against a handler that keeps a reference to its returned Hash. |
| P-9 | A `tools/call` request carrying `params.task` is rejected explicitly with `-32602` (the handler is never invoked); `execution.taskSupport` other than `forbidden` is rejected at `Surface` construction. `task: null` is a params shape failure in M1-G (`-32602`), never treated as absent, so it cannot slip past P-9 into a normal call. | Task-augmented execution is outside the M1/M2 surface. The frozen contract requires a SUBSET boundary to fail explicitly, never silently accept or drop — running a task-augmented call as an ordinary call would silently drop the task request. `-32602` is the M1-H params-channel choice for an unsupported request payload (same as P-6). |

Sanitization boundary: the only strings that can reach a wire reply are
pinned messages from `Envelope::MESSAGES`, validated payload fields, and
P-5 texts. P-5's `<instance_path>` and `<keyword>` are M1-F contract
fields derived from the client's own request (e.g. `$.extra`, `false`),
never internal state or diagnostics; exception text never reaches the
wire.

## Surface contract

`Surface.new(server_info:, tools:, handler:, instructions: nil, logging:
false, page_size: 256)` fails loudly with `ArgumentError` (a
misconfigured surface never starts serving) when:

- `handler` is not a `Boundary::Handler` (checked without dispatching on
  the candidate or its class: bound `Kernel#is_a?` against the literal
  `Handler` class, so an object overriding `is_a?`/`kind_of?`/`class`,
  or a class overriding `ancestors`/`==`, cannot pass the gate, and a
  duck-typed object with `#invoke` is still rejected);
- `logging` is not exact `true`/`false`, or `page_size` is not an exact
  Integer in `1..256` (both fail eagerly before serving);
- `server_info`/`instructions` do not form a valid `InitializeResult`
  (through `Payload.build_initialize_result`; a malformed
  `Implementation` object whose `to_h` raises is also reported as
  `ArgumentError`, never a raw `NoMethodError`);
- `tools` is not an Array, or any element fails `Payload.validate_tool`
  — including malformed schema, valid-but-unsupported schema keywords
  or dialect, a non-`object` schema root, a missing `inputSchema`, and
  an unsupported `execution.taskSupport` advertisement. The elements
  are read through bound `Array#each` into a module-owned list first,
  so singleton `length`/`[]`/`each` overrides on the caller's Array can
  neither hide nor substitute what gets validated. Each validated tool
  is stored as a deep-frozen module-owned copy
  (`Payload.validate_tool(Boundary.isolate_json(outcome.to_h))`), so
  caller mutation of a nested `_meta`/`inputSchema` after construction
  cannot change later `tools/list` replies, and a cyclic or over-deep
  declaration `_meta` is rejected with `ArgumentError`;
- two tools share a name (uniqueness inside a server is registry state
  in M2; the surface enforces it locally so a page can never advertise
  duplicates).

Tool lookup is a linear name scan over the frozen list (`#tool_named`).
A production registry with indexing and registration lifecycle is M2's;
`Surface` is the seam M2 feeds from its registry.

## Divergences and oracle classification

| Kind | Item | M1-H position |
| --- | --- | --- |
| Spec vs pinned SDK | D-7: handler raise is in-band `isError` (spec) vs SDK `-32603` "Internal error calling tool" | Follows the spec and the frozen contract; SDK disagreement recorded (protocol-core.md §9), not adopted. Boundary test asserts the in-band channel and sanitized text. |
| Spec vs pinned SDK | D-8: invalid handler result is `-32603` always (aot_mcp) vs SDK pass-through by default | Follows the contract; stricter by design. Boundary test asserts `-32603` and that no invalid result is serialized. |
| Spec vs pinned SDK | D-10: JSON-RPC batching rejected `-32600` (MCP stdio) vs SDK batch handling | Envelope layer (M1-D); boundary test asserts the array frame is `-32600` with no id. |
| Spec vs pinned SDK | D-1: error reply id absent (never `null`) | Envelope layer; boundary test asserts the member is absent. |
| Language oracle | CRuby 4.0.10 with `--enable-frozen-string-literal` (ADR 0004) vs CRuby 3.4.13 / 4.0.10 vs pinned Spinel `22e95820` | For the M1-H source revision the same `boundary_test.rb` source passed on all four runs (macOS arm64 locally; Linux x86-64 via the dispatched `native.yml` run recorded in the [M1-H results](results/2026-12-21-m1-h-integration.md)); no divergence observed, nothing normalized or skipped. The #51 seam additions are verified on CRuby 3.4.13 / 4.0.10, the 4.0.10 frozen-string-literal oracle and pinned Spinel macOS arm64; Linux x86-64 native is NOT RUN for the #51 source (see [#51 results](results/2026-12-21-m1-classified-seam.md)). |
| External oracle | `json_schemer` gem | NOT RUN — not installed in the pinned runtimes and not a product dependency; expectations are authored from the pinned contract, not derived from the gem. |
| Logging protocol additions (#119) | `Surface` logging option, logging InitializeResult capabilities, stateless direct `logging/setLevel` validation and detached `context.log` false/validation behavior are covered by [test/protocol/logging_payload_test.rb](../test/protocol/logging_payload_test.rb) and end-to-end by [test/server/logging_test.rb](../test/server/logging_test.rb). |

## Supported subset and limits (what M2 inherits)

- **Methods**: `initialize`, `notifications/initialized`, `ping`,
  `tools/list`, `tools/call`, `notifications/cancelled` (protocol-core.md
  §6), plus stateless `logging/setLevel` validation when the `Surface`
  opts into logging (default disabled answers `-32601`). Per-connection
  log level state and handler `context.log` emission belong to
  `Session::Lifecycle`/`HandlerContext`/`Server` (issue #119).
  Everything else is `-32601` on a request, silence on a notification.
- **Content blocks**: the five MCP 2025-11-25 types are validated per
  ADR 0012/#116: `text`, `image`, `audio`, `resource_link`, and embedded
  `resource` (`text` or `blob`, exactly one). Unknown type/malformed/
  over-bound content is `InvalidResult`, unknown member of a known
  block is `Unsupported`, both map to sanitized `-32603` (never
  serialized partially). Bounds: `MAX_CONTENT_BLOCKS = 256`,
  `MAX_CONTENT_BLOCK_BYTES = 1_048_576` compact UTF-8 JSON per block,
  `MAX_CONTENT_TOTAL_BYTES = 4_194_304` for the content array; complete
  reply remains bounded by the 8 MiB wire output replacement rule.
  No base64/image/audio decoding, MIME sniffing, URI validation/fetch,
  resources capability or resources endpoints are added.
  In-bound text-only v0.1 results retain identical wire output; results
  over 1 MiB/block or 4 MiB/content now fail closed `-32603` under the
  v0.2.0 content bounds.
- **Schema**: the bounded JSON Schema 2020-12 subset of protocol-core.md
  §8 (M1-E declaration + M1-F instance evaluation), root `type:
  "object"` for tool schemas.
- **Bounds**: codec depth 100 / 1,000,000 values; schema depth 64 /
  10,000 subschemas; instance depth 100 / 5,000 work units / 100
  errors. Over-bound outcomes fail closed (`-32603` sanitized or an
  explicit `InvalidDefinition`/`BudgetExceeded`).
- **Bounded pagination (v0.2.0 #115)**: `tools/list` defaults to
  `page_size: 256`, which returns the full sealed list in one page without
  `nextCursor` for every legal registry; smaller page sizes slice in
  stable insertion order with opaque stateless cursors and emit
  `nextCursor` only when later tools exist. Invalid/empty/forged/foreign/
  wrong-page-size cursors return `-32602` with exact ID and zero handler
  invocation; no server-side cursor history or pagination state lives
  here. The v0.1.x ignored-arbitrary-string-cursor behavior is the
  documented migration change in ADR 0012 and `docs/api-reference.md`;
  per-page result remains bounded by 1 MiB.
- **No session state**: `initialize` answers identically every time; a
  second `initialize`, duplicate pending/active ids, cancellation and
  progress correlation are M2 (protocol-core.md §10).

## Hand-off to M2

M2 implements the server by building on this seam — it does not
re-implement any M1 decision:

1. **Registry → `Surface`**: collect tool declarations at startup, let
   `Surface.new` validate them (fail loud), and rebuild the surface when
   registration changes.
2. **Handler**: implement `Boundary::Handler#invoke` per tool; return a
   `CallToolResult`-shaped Hash (or `Payload::CallToolResult`); raise
   for tool execution failures (mapped in-band per D-7).
3. **Transport + classification seam**: frame stdio per M0-C evidence
   (LF framing, bound, EOF). Classify each complete text frame once with
   `Envelope.process` (or `Envelope.classify` for already-decoded
   values), route `Invalid` / `InboundResponse` / `Notification` in the
   session layer per [server-contract.md](server-contract.md), and hand
   `Request` to `Boundary.handle_classified(request, surface)`. Write
   `Reply#json` plus newline when the outcome is a `Reply`, and write
   nothing for a `Silence`. `Boundary.handle_text` / `handle_value`
   remain one-call conveniences; a session must not re-run classification
   to reach the seam. stdout carries only MCP messages.
4. **Session state (M2-only, before/after the boundary)**: initialize-once
   (`pc-req-dup-init`), pending/active id uniqueness (`pc-id-uniqueness`),
   `notifications/cancelled` routing (the boundary validates its shape
   but holds no state), progress-token correlation, era/session
   bookkeeping.
5. **Pagination (v0.2.0 #115; supersedes the M1-H M2 note)**: stateless
   bounded `tools/list` cursor/page-size slicing is implemented in
   `Protocol::ListPagination` and wired through `Surface#page_size`,
   `ToolRegistry#list_result`, `ToolDispatch` and `Server.new(page_size:)`.
   Payload validators remain shape-only (`cursor` string / optional
   `nextCursor` string), and `build_list_tools_result(..., next_cursor:)`
   emits `nextCursor` only when supplied; default `page_size: 256` returns
   one full page without `nextCursor`. Invalid/empty/forged/foreign/
   wrong-page-size cursors return `-32602` with exact ID and zero handler
   invocation; no per-connection cursor history; each page stays within
   1 MiB. Resources/prompts pagination, client page-iteration loops,
   caching hints and `list_changed` remain out of scope.

What M2 must not re-implement: JSON domain admission and codec bounds,
envelope classification and id-echo rules, payload shape validation,
schema declaration/instance evaluation, error-code selection and
sanitization. Each has exactly one owner listed in the composition map.

Historical M1-H hand-off gaps (labelled historical; server, stdio
transport, registry and real-client harnesses were later delivered by
M2/M3, and v0.2.0 added #115 pagination and #116 content blocks):

- (historical M1-H) no runnable server, stdio transport, or real MCP
  client session yet (M2/M3);
- (historical M1-H) lifecycle/cancellation/progress behavior (M2; M2
  lifecycle/server delivered, progress/cancellation remain separate
  v0.2.0 issues);
- task-augmented execution (`execution.taskSupport` other than
  `forbidden` at the surface, `params.task` on a call) — rejected
  explicitly today (P-9 / `Unsupported`; M2+);
- resources capability, `resources/list`/`resources/read` or any
  resource read/fetch/URI-resolution behavior (v0.3.0; `resource_link`
  and embedded `resource` blocks are self-contained/opaque content per
  ADR 0012);
- image/audio decoding or MIME content-type verification (unsupported
types/malformed content fail closed `-32603`; no decoding is done);
- Linux x86-64 native product tests exist only as the manual
  `native.yml` dispatch artifact, not a local host run; the #51 seam
  additions are NOT RUN on Linux x86-64 (macOS arm64 native PASS only; see
  [#51 results](results/2026-12-21-m1-classified-seam.md));
- no external schema oracle cross-check (gem absent).

## Invariants pinned by M1-H

Recorded in the agent-side `invariants.json` for the change and
exercised by `test/protocol/boundary_test.rb`:

- a reply is produced only for envelope-invalid frames and handled
  requests; notifications and inbound responses are always silent;
- replies echo the id byte-exact or omit the member (never `null`),
  and never carry both `result` and `error`;
- `tools/call` keeps the channels (params shape, task-augmented
  request, unknown tool, argument values, handler execution) distinct,
  and no error path invokes the handler;
- argument values and declared `outputSchema` are enforced through
  M1-F against M1-E-accepted declarations; invalid schemas can never be
  served;
- handler exceptions and internal failures are sanitized (no exception
  text on the wire);
- invalid/unknown/unsupported/over-bound handler results (including
  over-bound content blocks/content arrays) are never serialized;
- the boundary is stateless across frames, never mutates caller input,
  and its outcomes are frozen: after M1-F admits the argument tree the
  handler receives a deeply frozen module-owned copy
  (`Boundary.isolate_json`), so in-place mutation at any depth (hash,
  nested array, string) raises `FrozenError` and leaves the caller's
  frame untouched; absent `arguments` normalize to a fresh frozen `{}`
  per call only at the invocation boundary; every `Reply` envelope is a
  deep-frozen copy, so a handler retaining and mutating its result Hash
  cannot change a built reply; an unencodable request `id` is treated as
  unreadable (`-32600` without an `id` member) instead of raising while
  the reply is built.
