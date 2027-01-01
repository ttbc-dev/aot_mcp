# Protocol core contract (M1)

Status: frozen for M1, 2026-12-17 ([issue #23](https://github.com/ttbc-dev/ruby-mcp/issues/23)).
This document is the bounded contract the M1 protocol core implements
and M2 consumes. It resolves the policy questions the spec leaves open,
records where the M0 experimental slice differed, and records where the
pinned SDK disagrees — each with rationale and a fixture case.

## Authority

| Source | Revision | Role |
| --- | --- | --- |
| MCP specification + `schema/2025-11-25/schema.ts` | `modelcontextprotocol/modelcontextprotocol` @ `f440e1ea` ([pins/toolchain.json](pins/toolchain.json)) | **Normative authority.** `schema.ts` is the source of truth; `schema.json` is generated from it. Prose citations below are `docs/specification/2025-11-25/**` at the pin. |
| JSON-RPC 2.0 | <https://www.jsonrpc.org/specification> | Incorporated by the spec ("All messages MUST follow JSON-RPC 2.0") except where the MCP spec/schema narrows it — noted per rule. |
| Official Ruby SDK | `modelcontextprotocol/ruby-sdk` @ `87cb94cc` (v1.13.1, legacy mode) | **Secondary interop reference.** Verified behavior is cited per rule; disagreements are recorded in §9, never silently adopted. |
| M0 slice | `experiments/vertical-slice/` + [results/2026-12-15-vertical-slice.md](results/2026-12-15-vertical-slice.md) | Experiments evidence. Differences from this contract are recorded in §9 — they are decisions revisited against the pin, not automatic regressions. |

Requirement classes used in the tables:

- **NORMATIVE** — required by the pinned spec/schema (MUST/SHALL, or a
  required schema member).
- **SUBSET** — a deliberate implementation limit narrower than the spec
  allows. A SUBSET boundary must fail **explicitly** (documented error),
  never silently accept or silently drop.
- **POLICY** — the spec leaves it open; a choice pinned here with
  rationale and at least one fixture case.

Case IDs (`pc-*`) name authored contract cases tracked in
[protocol-core/cases.jsonl](protocol-core/cases.jsonl). Downstream
issues re-derive them as executable tests: #26 (M1-D) envelopes, #29
(M1-G) payloads, #27/#28 (M1-E/F) schema declaration and instance
validation, #30 (M1-H) integration.

## Scope boundary

M1 is transport- and state-independent: classification, validation, and
serialization of single messages plus schema declaration/instance
contracts — pure functions over parsed JSON values. M2 owns lifecycle
state (initialize-once, in-flight ids), registry/dispatch, stdio
framing, the server API, and real client sessions. Where a rule below
needs session state, the contract states the expected outcome and marks
the owner M2.

Out of scope for every milestone so far: MCP client, HTTP transports,
OAuth, resources/prompts/sampling/elicitation/tasks, the 2026-07-28
generation, batching.

## 1. Message classification and discriminants

A frame carries one JSON value. Only a JSON object can be a message;
classification is by member shape, evaluated in this order: response
members on a call-shaped frame invalidate it first (`pc-cls-both`),
and a frame carrying no `method` but `result` or `error` is
response-shaped **before** its validity is judged — response-shaped
frames are never answered, well-formed or malformed (§4, §9 D-2).

| Case | Rule | Class | Expected outcome | Reference |
| --- | --- | --- | --- | --- |
| `pc-cls-both` | a `method`-carrying frame that also carries `result` or `error` (either or both) → **invalid** | NORMATIVE | `-32600`, `id` echoed iff readable and valid (D-1); a no-`method` frame carrying them is a malformed response → silence (D-2) | `JSONRPCRequest` and `JSONRPCResponse` are disjoint — a call cannot carry response members |
| `pc-cls-request` | `jsonrpc:"2.0"` + string `method` + `id` of string/integer → **request** | NORMATIVE | classified request; dispatched by method | spec basic/index "Requests"; `JSONRPCRequest` |
| `pc-cls-notification` | `jsonrpc:"2.0"` + string `method` + **no** `id` member → **notification** | NORMATIVE | classified notification; never answered | spec "Notifications"; `JSONRPCNotification` |
| `pc-cls-response` | no `method`; `result` or `error` present → **response-shaped** | NORMATIVE | well-formed (exactly one of `result`/`error`; `id` of string/integer) → consumed by the session layer (M2); malformed response-shaped data → dropped; never itself answered | `JSONRPCResultResponse`/`JSONRPCErrorResponse`; §5 silence; §9 D-2 |
| `pc-cls-nonobject` | scalar or `null` frame → **invalid** | NORMATIVE | `-32600` | `JSONRPCMessage` is an object union |
| `pc-cls-array` | JSON array frame → **invalid**; no batching | SUBSET | `-32600`; the array is never entered | spec transports "individual JSON-RPC requests, notifications, or responses"; §9 SDK disagreement (SDK accepts batches) |
| `pc-cls-version` | `jsonrpc` missing or ≠ `"2.0"` on a non-response-shaped frame → **invalid** | NORMATIVE | `-32600`; response-shaped frames are never answered regardless (§1 order, D-2) | `JSONRPC_VERSION`; SDK parity |
| `pc-cls-method-type` | `method` present but not a string, or message has neither `method` nor `result`/`error` → **invalid** | NORMATIVE | `-32600` | `Request.method: string` |
| `pc-cls-rpc-prefix` | method beginning `rpc.` → **invalid** | NORMATIVE (JSON-RPC reserved prefix) | `-32600` | JSON-RPC 2.0 §4.1; SDK `valid_method_name?` parity |
| `pc-cls-id-float` | `id` of float/boolean/array/object → **invalid** | NORMATIVE | `-32600` | spec prose "Requests MUST include a string or integer ID" narrows `RequestId = string \| number` to integer; a float id fails validation and is never echoed |
| `pc-cls-id-null` | `id` member present with `null` + `method` → **invalid** | NORMATIVE | `-32600`; not run as a notification | spec prose "the ID MUST NOT be null"; SDK parity |
| `pc-cls-extension` | unknown members alongside a valid envelope → tolerated | POLICY | classified normally; unknown members ignored (not rejected, not interpreted) | JSON-RPC extensibility; SDK permissive parsing parity |

## 2. Request id rules

| Case | Rule | Class | Expected outcome | Reference |
| --- | --- | --- | --- | --- |
| `pc-id-echo` | every response echoes the request `id` verbatim — string, integer, `0`, negative, empty string, integers beyond 2^53 | NORMATIVE | byte-exact id in the reply | spec "MUST include the same ID"; M0-B `id_*`/`id_echo` cells |
| `pc-id-uniqueness` | sender MUST NOT reuse an id in-session; a duplicate **pending or active** id is rejected `-32600`; completed-ID reuse is a sender violation the server does not detect | POLICY (owner: M2) | duplicate pending/active id → `-32600`; bounded outstanding accounting only, no lifetime history or completed-ID rejection; M1 carries no session state | spec "MUST NOT have been previously used"; SDK `register_in_flight` parity; issue #79 maintainer direction (2026-12-23) |
| `pc-id-format` | no format restriction on string ids beyond being a JSON string | POLICY | any string id is valid and echoed (SDK passes `id_validation_pattern: nil`); invalid-UTF-8 inside an id is a parse-layer failure | SDK `valid_id?` with nil pattern |
| `pc-id-magnitude` | integer ids preserved exactly by the codec | NORMATIVE | integers within the codec's range echo exactly; the codec (M1-C) defines the integer bound and rejects non-integral numbers | M0-B `parse_i64*`/`bignum`/`wire_request_2pow53_p1` cells |

## 3. Requests: version and params shapes

| Case | Rule | Class | Expected outcome | Reference |
| --- | --- | --- | --- | --- |
| `pc-params-object` | `params`, when present, must be a JSON object | NORMATIVE | non-object `params` (array/scalar) → `-32602`; `params: null` treated as absent | `Request.params?: {[key:string]: any}`; SDK `validate_object_params!` parity (-32602) |
| `pc-params-meta` | `params._meta` is reserved; reserved key names MUST NOT be assumed | NORMATIVE | `_meta` tolerated and passed through uninterpreted; `progressToken` correlation is M2 | spec "General fields: _meta" |
| `pc-params-progress-token` | request `params._meta.progressToken`, when present, must be a string or integer | NORMATIVE (prose narrows schema) | string (including empty) or integer (including `0`, negative and large values) accepted and passed through uninterpreted; fractional/floating-point number, `null`, boolean, array or object → `-32602`, id echoed, before handler dispatch; applies to `initialize`, `ping`, `tools/list`, `tools/call` | spec progress utility prose (string or integer) narrows schema `ProgressToken = string \| number`; same split as `pc-cls-id-float`; §9 D-14 |
| `pc-req-known` | request for a method the server does not implement → `-32601` | NORMATIVE | `-32601`, id echoed | JSON-RPC; spec error example; SDK parity |
| `pc-req-ping` | `ping` → `result: {}` (EmptyResult); the receiver MUST respond promptly | NORMATIVE (payload M1-G, serving M2 — required in M2) | `{"jsonrpc":"2.0","id":<id>,"result":{}}` | spec ping "MUST respond promptly with an empty response"; §9 slice difference |
| `pc-req-preinit` | requests other than `ping` before `initialize`: client-side SHOULD NOT, no defined server error | POLICY | served without gating (stateless M1); M2 may revisit per-session policy | spec lifecycle "client SHOULD NOT send requests other than pings before initialize"; SDK + slice parity |
| `pc-req-dup-init` | second `initialize` on an initialized session → `-32600` | POLICY (owner: M2 session state) | `-32600` "Server already initialized" | SDK `init` parity; M0-E `initialize_twice` |

## 4. Responses

| Case | Rule | Class | Expected outcome | Reference |
| --- | --- | --- | --- | --- |
| `pc-rsp-shape` | outbound response is `JSONRPCResultResponse` (`result` object) or `JSONRPCErrorResponse` (`error` object) — never both, `id` always the request's | NORMATIVE | exactly one of `result`/`error`; `jsonrpc:"2.0"`; `id` = the request's string/integer id — required on `result` responses; on `error` responses absent iff no readable+valid id exists (D-1; schema `id?`), never `null` | `JSONRPCResultResponse`/`JSONRPCErrorResponse` |
| `pc-rsp-unreadable-id` | error response whose request id could not be read carries **no `id` member** — never `"id": null` | POLICY | `{jsonrpc, error}` with `id` absent | §9 decision D-1 |
| `pc-rsp-inbound` | inbound response-shaped frames are never answered (no reply loops), whether well-formed or malformed | POLICY | silence; malformed response-shaped data dropped the same way | §9 decision D-2 |

## 5. Errors and silence

Codes are the JSON-RPC set the schema names: `-32700` parse, `-32600`
invalid request, `-32601` method not found, `-32602` invalid params,
`-32603` internal. Error objects: integer `code`, string `message`
(concise, program-supplied — never raw exception text, CWE-209),
optional `data`.

| Case | Rule | Class | Expected outcome | Reference |
| --- | --- | --- | --- | --- |
| `pc-err-parse` | unparseable frame (bad JSON, invalid UTF-8) → `-32700` | NORMATIVE | `-32700`, no `id` member; service continues | JSON-RPC; M0-E `malformed_json` |
| `pc-err-invalid` | parseable but invalid message (§1/§2 rules) → `-32600` | NORMATIVE | `-32600`; id echoed iff readable and valid, absent otherwise | JSON-RPC; SDK `process_request` parity |
| `pc-err-method` | valid request, unimplemented method → `-32601` | NORMATIVE | `-32601`, id echoed | JSON-RPC |
| `pc-err-params` | valid request, method known, params shape invalid → `-32602` | NORMATIVE | `-32602`, id echoed | JSON-RPC; SDK parity |
| `pc-err-internal` | unexpected internal failure → `-32603`, sanitized message | NORMATIVE | `-32603`, id echoed; internals never reach the wire | JSON-RPC; SDK CWE-209 parity |
| `pc-sil-notify` | well-formed notification → **never** a response, whatever the method | NORMATIVE | silence; known notifications consumed, unknown ignored | spec "receiver MUST NOT send a response" |
| `pc-sil-notify-request-method` | notification-shaped (id-less) message naming a request method → silence, **not dispatched** | POLICY | no reply, no handler invocation | §9 decision D-3; SDK parity |
| `pc-sil-notify-invalid` | message carrying `method` + no `id` that fails envelope validation → `-32600` (it was never a well-formed notification) | NORMATIVE | `-32600`, no `id` member | §1 rules; SDK parity (emits id-less `-32600`) |
| `pc-sil-notify-method-with-id` | notification-only method carrying an `id` → framed as request → `-32601` | POLICY | `-32601`, id echoed | §9 decision D-4; SDK + M0-E parity |

## 6. Method and result payload subset (2025-11-25)

The M1 payload surface. Everything outside this table is an
unimplemented method (`-32601` on request, silence on notification) —
capabilities advertise only `tools`, so nothing else is expected.

| Method | Direction | Params/result contract | Class | Reference |
| --- | --- | --- | --- | --- |
| `initialize` | client→server | `params` object required; `protocolVersion` string, `capabilities` object, `clientInfo{name:string,version:string}` all required → else `-32602`. Unknown members/capabilities tolerated. Result: `protocolVersion` (always `"2025-11-25"` — the only supported revision; never echo an unsupported request), `capabilities` exactly `{"tools":{}}` for the contract surface, `serverInfo{name,version}`; `instructions` optional. | NORMATIVE params requiredness + SUBSET single-version + POLICY (see §9 D-6; stricter than the M0 slice, SDK-parity) | `InitializeRequestParams`/`InitializeResult`; spec lifecycle version negotiation |
| `notifications/initialized` | client→server | `params` optional; consumed silently; no state in M1 | NORMATIVE | `InitializedNotification` |
| `ping` | both | `params` optional; result `{}` | NORMATIVE (M2-required serve) | `PingRequest`, `EmptyResult`, spec ping |
| `tools/list` | client→server | `params` optional (`cursor` string tolerated, single full page returned in M1 — `nextCursor` omitted; pagination state was M2 in the frozen M1 baseline). v0.2.0 (#115, ADR 0012) implements bounded stateless cursor pagination (`Protocol::ListPagination`, `page_size` 1..256 default 256 single page, invalid cursor `-32602`; result optional `nextCursor`). Result: `tools: Tool[]`. | NORMATIVE + SUBSET no-pagination in M1 baseline; v0.2.0 #115 bounded pagination | `ListToolsRequest`/`ListToolsResult`; spec pagination |
| `tools/call` | client→server | `params` object required; `name` string required → else `-32602`. `arguments` optional object (absent → `{}` at the invocation boundary; non-object → `-32602`). Result: `CallToolResult` — `content` array required, `structuredContent` object optional (when the tool declares `outputSchema`, returned `structuredContent` MUST conform to it), `isError` boolean optional. | NORMATIVE | `CallToolRequestParams`/`CallToolResult`; spec tools "Output Schema" (server MUST); §7 boundary |
| `notifications/cancelled` | client→server | consumed silently (cancel semantics are M2); `requestId`/`reason` shapes per `CancelledNotificationParams` | NORMATIVE silence + SUBSET no cancellation machinery in M1 | `CancelledNotification` |
| `Tool` metadata | outbound | `name` (spec SHOULD: 1–128 chars, `[A-Za-z0-9_.-]`, case-sensitive, unique per server — enforced as validation rules as a pinned choice), optional `title`/`description`/`annotations`/`icons`/`_meta`/`execution`; `inputSchema` required, valid object-typed JSON Schema, **not null**; `outputSchema` optional — valid object-typed JSON Schema when present (§8) | NORMATIVE (member presence/schema types) + POLICY (enforcing SHOULD-level name rules) | `Tool`, `BaseMetadata`; spec tools "Tool Names", "inputSchema MUST be a valid JSON Schema object (not null)" |
| `CallToolResult.content` blocks | outbound | v0.2.0 (#116, ADR 0012): all five 2025-11-25 content types accepted with strict exact-member shape validation and bounds: `text`, `image`/`audio` (standard RFC 4648 base64 `data` + non-empty `mimeType`), `resource_link` (non-empty `name`/`uri`, optional title/description/icons/mimeType/size), embedded `resource` (exactly one `text`/`blob` with non-empty `uri`); optional typed `annotations`/`_meta`; unknown member `Unsupported`, unknown type/malformed/over-bound `InvalidResult` → sanitized `-32603`; `MAX_CONTENT_BLOCKS = 256`, `MAX_CONTENT_BLOCK_BYTES = 1_048_576`, `MAX_CONTENT_TOTAL_BYTES = 4_194_304`; no decoding/MIME sniffing/URI fetch/resources capability; the 1 MiB block / 4 MiB content bounds apply to text blocks/content arrays too, so v0.1 oversized text results now fail closed `-32603` (v0.1 frozen M1 baseline accepted text only) | NORMATIVE shapes/bounds + POLICY no resources capability (recorded SHOULD deviation) + SUBSET no decode/sniffing/URI resolution | `ContentBlock` union (`TextContent`, `ImageContent`, `AudioContent`, `ResourceLink`, `EmbeddedResource`, `TextResourceContents`, `BlobResourceContents`) |

### v0.2.0 implementation notes (issues #115/#116/#117/#118/#119)

The M1 contract above remains normative. The reviewed additive/opt-in
v0.2.0 contract in [ADR 0012](decisions/0012-v020-public-api-protocol-contract.md)
implements bounded `tools/list` pagination and invalid-cursor `-32602`
(#115), five result content block types and bounds (#116), context-aware
handler progress notifications (#117), cooperative cancellation/deadline
and opt-in bounded execution (#118), and opt-in 2025-11-25 logging
(#119). Default behavior, text wire output and the M1 schema keyword
subset/bounds are unchanged except the reviewed content-bound tightening
and invalid-cursor migration. ADR 0011 bounded non-regexp schema
expansion is not implemented in v0.2.0 and is explicitly deferred for
maintainer acceptance; `pattern`/`patternProperties` remain
NO-GO/Unsupported. Full reconciled surface and migration notes are in
[api-reference.md](api-reference.md) and
[release-notes/v0.2.0.md](release-notes/v0.2.0.md); integration evidence
is in [results/2027-01-01-v020-j-integration.md](results/2027-01-01-v020-j-integration.md).

## 7. The tools/call error boundary

The pinned spec splits errors in two channels (spec tools "Error
Handling" + `CallToolResult.isError`):

| Case | Input | Channel | Expected outcome |
| --- | --- | --- | --- |
| `pc-call-malformed` | `tools/call` failing `CallToolRequest` shape (params absent/non-object, `name` missing/non-string, `arguments` non-object) | protocol error | `-32602`, id echoed |
| `pc-call-unknown` | well-formed `tools/call`, unregistered or empty `name` | protocol error | `-32602` ("errors in finding the tool" per `isError` doc), id echoed |
| `pc-call-schema-invalid` | well-formed `tools/call`, known tool, `arguments` failing the tool's `inputSchema` (missing required, wrong type, extra-and-closed, range/length violation) | **in-band** | `result` with `isError: true` + text `content`; handler never invoked |
| `pc-call-handler-error` | tool execution failure (handler raise after validation) | in-band | `result` `isError: true` + sanitized text; never `-32603` for handler errors — §9 decision D-7 (SDK disagreement) |
| `pc-call-bad-result` | handler returns a value that is not a valid `CallToolResult` — malformed shape or `structuredContent` violating the tool's `outputSchema` | protocol error | `-32603`; never serialize an invalid result — §9 decision D-8 |

## 8. JSON Schema declaration subset and bounds

Default dialect **JSON Schema 2020-12**, zero external dependencies —
aot_mcp implements the bounded subset itself (M1-E declares, M1-F
evaluates; exact constants may be tightened there with evidence).

| Case | Rule | Class | Expected outcome | Reference |
| --- | --- | --- | --- | --- |
| `pc-sch-default` | no `$schema` member → 2020-12 | NORMATIVE | evaluated as 2020-12 | spec "JSON Schema Usage" |
| `pc-sch-canonical` | `$schema` naming the canonical 2020-12 URI → accepted | NORMATIVE | accepted | spec "implementations MUST support at least 2020-12" |
| `pc-sch-other-dialect` | any other `$schema` → rejected | SUBSET | explicit "unsupported dialect" failure at declaration time — never silently accepted | spec "MUST handle unsupported dialects gracefully" |
| `pc-sch-root` | tool `inputSchema`/`outputSchema` root must be a schema object with `type:"object"` | NORMATIVE | non-object/`type` mismatch → declaration rejected | `Tool.inputSchema`/`outputSchema` (`type:"object"` fixed at pin) |
| `pc-sch-keywords` | supported assertions: `type` (incl. union arrays), `properties`, `required`, `additionalProperties` (boolean or supported schema), `items` (single supported schema), `enum`, `const`, `minimum`/`maximum`, `minLength`/`maxLength`, `minItems`/`maxItems`; annotations `title`/`description`/`default`/`$schema` tolerated | SUBSET | listed keywords evaluated; every keyword's value shape validated | M1-E (#27) scope |
| `pc-sch-unsupported` | any other assertion keyword — `$ref`/`$dynamicRef`, `pattern`, `format` (assertion), `allOf`/`oneOf`/`anyOf`/`not`, `dependentRequired`, `patternProperties`, `items` array form, `prefixItems`, `contains`, `propertyNames`, `minProperties`/`maxProperties`, `multipleOf`, `uniqueItems`, conditional `if`/`then`/`else`, remote anchors — any identifier/meta keyword (`$id`, `$anchor`, `$dynamicAnchor`, `$defs`, `$vocabulary`), and any annotation keyword outside the tolerated set `title`/`description`/`default`/`$schema` (`$comment`, `readOnly`/`writeOnly`, `examples`, `deprecated`, `content*`) → **unsupported**, rejected explicitly | SUBSET | valid-but-unsupported → explicit rejection; never silently ignored | spec "unsupported assertion/dialect rejected explicitly rather than silently accepted" (issue); M1-E |
| `pc-sch-boolean` | boolean schemas | SUBSET | supported where a subschema position allows them (at minimum `additionalProperties: true`/`false`); documented | M1-E |
| `pc-sch-malformed` | malformed schema (bad keyword value shapes, non-JSON members, cyclic/non-JSON data) → invalid | NORMATIVE | deterministic path + reason; distinct from valid-but-unsupported | M1-E outcome: accepted/invalid/unsupported |
| `pc-sch-bounds` | bounded declaration: max nesting depth 64, max subschema count 10,000, no network/file resolution, no regex translation, no `eval`, no external gems | SUBSET | over-bound schema → explicit failure | SDK `MAX_SCHEMA_DEPTH`/`MAX_SUBSCHEMA_COUNT` (SEP-2106 bounds); M1-E |
| `pc-inst-types` | instance types follow JSON Schema semantics: `integer` = integral finite number (`1.0` counts), booleans not numeric, `null` distinct | NORMATIVE | evaluated per JSON Schema, not Ruby class identity | M1-F (#28) scope |
| `pc-inst-bounds` | bounded evaluation: recursion bounded by schema depth, deterministic first-error or bounded error list (≤100 entries), work bound — fail closed on exhaustion, input never mutated | SUBSET | over-budget → explicit bounded failure, never unbounded accumulation | M1-F |
| `pc-inst-values` | instances are supported JSON values only; string length counted in Unicode code points; `enum`/`const` compare by JSON-semantic equality | NORMATIVE | no coercion, no default application, no `inspect` | M1-F |
| `pc-json-depth` | JSON value nesting bound 100 (the M0-probed `JSON.parse` default boundary — generate-side nesting was not probed) | SUBSET | deeper input → codec failure | M0-B `parse_nesting_100/101`; M1-C (#25) |

### M1-F instance evaluation interface and bounds (implemented #28)

Implementation note pinned with evidence in
[results/2026-12-20-m1-f-schema-instance.md](results/2026-12-20-m1-f-schema-instance.md);
the rules above are unchanged.

| Item | Contract |
| --- | --- |
| Entries | `AotMCP::Schema::Validator.validate(declaration, instance)` for any M1-E declaration, and `validate_tool(declaration, instance)` which additionally gates through `Definition.declare_tool_root`. Raw declarations are validated through M1-E first; a `Definition::Accepted` contributes its schema to the same gate (revalidated), so no unchecked raw-schema or forged-`Accepted` evaluation path exists. |
| Outcomes | Plain frozen classes: `Valid`; `Invalid#errors` (frozen 1..100 list of `Error{instance_path, schema_path, keyword, reason}`); `InvalidDefinition{path, reason, kind}` with `kind` `"invalid"` vs `"unsupported"`; `BudgetExceeded{unit, limit, path, reason}`. |
| Limits / units | `MAX_WORK = 5,000`: one unit per admitted instance value, schema-node evaluation, required/property/items/additionalProperties loop step, and JSON-equality step. `MAX_ERRORS = 100`: exactly 100 errors is `Invalid`; attempting error 101 is `BudgetExceeded(unit: "errors")`. `MAX_INSTANCE_DEPTH = 100` nested instance containers. `MAX_EVALUATION_DEPTH = 64` schema recursion levels (matches M1-E `MAX_DEPTH`). |
| Precedence | (1) declaration gate — failures return `InvalidDefinition` before the instance is inspected; (2) instance JSON-domain admission pre-order — non-JSON/cyclic → `Invalid` with `keyword: nil`, depth/work exhaustion → `BudgetExceeded`; (3) schema evaluation in fixed keyword order `type`, `enum`, `const`, `minimum`, `maximum`, `minLength`, `maxLength`, `minItems`, `maxItems`, `required`, `properties`, `additionalProperties`, `items`, collecting every applicable keyword's error up to the bound. |
| Boolean subschemas | `true` accepts; `false` rejects with `keyword: "false"` at the subschema's schema path. |
| Purity | No mutation of instance or schema, no coercion, no default application, no external references/network/gems, no registry/handler invocation or RPC error mapping — M1-H composes the outcomes. Instance admission builds a module-owned canonical copy (plain Strings/Arrays/Hashes, `String.new` keys/values) before evaluation, so singleton overrides on caller containers/keys/values cannot spoof domain or object lookups. |

### M1-H boundary composition interface (implemented #30)

Implementation note pinned with evidence in
[results/2026-12-21-m1-h-integration.md](results/2026-12-21-m1-h-integration.md)
and [protocol-boundary.md](protocol-boundary.md); the rules above are
unchanged.

| Item | Contract |
| --- | --- |
| Entry points | `AotMCP::Protocol::Boundary.handle_text(text, surface)` (decode + classify + handle), `handle_value(value, surface)` (already-decoded JSON) and the public classified-frame seam `handle_classified(classified, surface)` ([#51](https://github.com/ttbc-dev/ruby-mcp/issues/51); one `Envelope` outcome in, same mapping out, no second decode/classify; non-`Envelope` input fails closed as sanitized `-32603` with no `id`). Outcomes are `Reply` (`#envelope` — deeply frozen module-owned copy, `#json`, `#error?`) or `Silence` (`#reason`). A request `id` that cannot be encoded as wire JSON (reachable through `handle_value`, or through an `Envelope.classify`-produced Request handed to `handle_classified`) is treated as unreadable: `-32600` without an `id` member. |
| Surface | `Boundary::Surface.new(server_info:, tools:, handler:, instructions: nil)` validates eagerly (`ArgumentError` on a non-`Handler` handler, invalid `server_info`/`instructions`, non-Array tools, any tool failing M1-G validation including unsupported/malformed schemas, duplicate tool names). Tool lookup is a linear name scan. |
| Handler | `Boundary::Handler#invoke(name, arguments)` returns a `CallToolResult`-shaped Hash or `Payload::CallToolResult`; raising `StandardError` is a tool execution failure mapped in-band (D-7). `arguments` is a deeply frozen module-owned copy of the M1-F-admitted argument tree (`{}` when absent), so in-place handler mutation cannot reach the caller's frame. The default `#invoke` raises `Boundary::HandlerContractError` (a `StandardError`) so an unimplemented handler maps in-band rather than escaping. |
| Channel mapping | §7 rows are implemented as written: `-32700/-32600` from the envelope layer, `-32601` for unknown or notification-only methods carrying an id (D-4), `-32602` for request params shape and unregistered/empty tool names (`pc-call-unknown`), in-band `isError` for schema-invalid arguments (handler never invoked) and handler raises, `-32603` sanitized for invalid/unsupported/non-conforming handler results (never serialized, D-8) and internal failures. |
| M1-H policy choices | P-1 notification payload failure → silence; P-2 argument `BudgetExceeded`/`InvalidDefinition` → `-32603`; P-3 unsupported handler result → `-32603`; P-4 declared `outputSchema` requires conforming `structuredContent` on non-error results (error results exempt); P-5 fixed sanitized wire texts; P-6 params `Unsupported` → `-32602`; P-7 no `data` member on error replies; P-8 unencodable result → `-32603`; P-9 task-augmented `tools/call` (`params.task`) → `-32602` explicit rejection. Rationale in [protocol-boundary.md](protocol-boundary.md). |
| Statelessness | No session state: the same frame and Surface always yield an equal outcome; lifecycle, in-flight ids, cancellation routing and progress correlation remain M2 (§10). |

## 9. Resolved policy decisions and recorded disagreements

Decisions the spec leaves open or where sources conflict — resolved
against the pinned spec first, pinned SDK second. Each is a POLICY row
above plus this narrative; fixtures in `protocol-core/cases.jsonl`.

- **D-1 — Unreadable request id → `id` member absent, never `null`.**
  JSON-RPC 2.0 puts `id: null` on an error whose request id could not be
  read; the pinned MCP schema types `JSONRPCErrorResponse.id` as
  optional `RequestId` (`string | number`) — `null` is **not
  schema-valid**, absent is. The pinned SDK omits the member for the
  same reason (its `error_response` cites the MCP schema and the HTTP
  transport's "error response that has no id"). **Contract:** omit `id`
  on `-32700`/`-32600` replies when no readable+valid id exists.
  *Slice difference:* M0 emitted `"id": null`. Fixtures:
  `pc-err-parse`, `pc-rsp-unreadable-id`.
- **D-2 — Inbound responses never answered.** Response-shaped frames
  (well-formed or malformed) produce no reply — JSON-RPC's
  response-to-a-response prohibition, kept loop-proof by never
  error-answering a response shape. Response shape is a
  member-presence judgment (no `method`; `result`/`error` present)
  made before validity, so a `result`+`error` frame without `method`
  is a malformed response and is dropped, not `-32600`-answered.
  Correlation to outbound server
  requests is M2 session machinery (aot_mcp's server sends no
  requests in M1–M2 scope). *Slice difference:* the M0 slice
  validated `jsonrpc` before the response-shape check, so a
  response-shaped frame with a missing/invalid `jsonrpc` drew
  `-32600` there; silence here covers every response-shaped
  frame, `jsonrpc` valid or not. Fixture:
  `pc-rsp-inbound`.
- **D-3 — Id-less message naming a request method → silence, no
  dispatch.** It is classified a notification; the reply channel the
  method needs does not exist, so the method is not executed (SDK
  behavior at the pin; the TypeScript/Python servers drop the same
  way). Fixtures: `pc-sil-notify-request-method`.
- **D-4 — Notification method carrying an id → `-32601`.** Framed as a
  request; notification methods have no request handler, so it is
  Method not found (SDK parity, M0-E `unknown_method`). Fixture:
  `pc-sil-notify-method-with-id`.
- **D-5 — Duplicate pending/active request id → `-32600` (M2;
  amended by #79).** The spec binds non-reuse to the sender and leaves
  receiver behavior open. aot_mcp rejects a repeated *pending or
  active* id `-32600` (a live id cannot route request-scoped traffic
  back unambiguously) but retains no session-lifetime history of
  completed IDs: completed-ID reuse is a sender violation and the
  server promises no lifetime detection or replay protection (issue #79
  maintainer direction, 2026-12-23). M1 keeps no session state, so M2
  owns the bounded outstanding-request accounting.
- **D-6 — Required `initialize` fields.** `params.protocolVersion`
  (string), `params.capabilities` (object), and
  `params.clientInfo.name`/`version` are required by
  `InitializeRequestParams`; violations → `-32602`. The pinned SDK
  validates exactly this set (`validate_initialize_params!`). *Slice
  difference:* M0 validated only `params`-object + string
  `protocolVersion`. Fixtures: `pc-init-*`.
- **D-7 — Schema-invalid `arguments` → in-band `isError: true`; handler
  raise → in-band `isError: true`.** Per spec "Tool Execution Errors"
  (input validation is a tool execution error; `isError` doc: "any
  errors that originate from the tool SHOULD be reported inside the
  result object"). The pinned SDK agrees on argument validation
  (`error_tool_response`) but **disagrees on unhandled handler
  exceptions**, wrapping them as `-32603` "Internal error calling
  tool". aot_mcp follows the spec's in-band channel for tool-origin
  errors (better model self-correction, and the M0-pinned contract),
  with sanitized message text. **Recorded SDK disagreement.**
  Fixtures: `pc-call-schema-invalid`, `pc-call-handler-error`.
- **D-8 — Invalid handler result → `-32603`, never serialized.**
  `result` must satisfy `CallToolResult` before it is written;
  `configuration.validate_tool_call_results` defaults off in the SDK
  (pass-through). aot_mcp validates at the protocol boundary always —
  an unencodable or malformed result becomes `-32603` with a sanitized
  message. **Recorded SDK disagreement** (stricter by design; spec
  requires `content` and `isError` shapes). Fixture: `pc-call-bad-result`.
- **D-9 — `ping` → `{}`, required in M2.** Spec: "the receiver MUST
  respond promptly with an empty response." Payload contract lands with
  M1-G; the serve requirement is M2's (session knows it is alive).
  *Slice difference:* M0 returned `-32601` for `ping`. Fixture:
  `pc-req-ping`.
- **D-10 — No JSON-RPC batching.** Spec stdio: "individual JSON-RPC
  requests, notifications, or responses" — a JSON array is not a valid
  message → `-32600`. **Recorded SDK disagreement:** the pinned SDK's
  `JsonRpcHandler.handle` processes array frames as batches (a
  JSON-RPC-generic mechanism); aot_mcp rejects them per the MCP stdio
  rule. Fixture: `pc-cls-array`.
- **D-11 — `-32602` vs in-band validation.** Boundary pinned in §7:
  request-shape failures (params/`name`/`arguments` types) are protocol
  errors `-32602`; schema-invalid argument *values* and tool-execution
  failures are in-band `isError`. Matches the pinned SDK's split
  (`-32602` for shape, `error_tool_response` for values). Fixture:
  `pc-call-*`.
- **D-12 — Single-version negotiation.** Only `2025-11-25` is
  supported, so `initialize` always answers `"2025-11-25"` (spec: the
  server responds with a version it supports; the client disconnects if
  it cannot use it). A request for a modern-generation version still
  gets `2025-11-25` — never an echo of the request. Same as M0 slice.
- **D-13 — Envelope-member checks the slice never ran → `-32600`.**
  The M0 slice dispatched every method-carrying frame straight to
  method lookup, so a call-shaped frame also carrying `result`/`error`,
  an `rpc.*` method name, or a non-string `method` all fell through to
  `-32601` Method not found. The contract classifies all three as
  invalid envelopes (`JSONRPCRequest`/`JSONRPCResponse` disjointness,
  the JSON-RPC reserved `rpc.` prefix, `method: string`) → `-32600`.
  *Slice difference.* Fixtures: `pc-cls-both`, `pc-cls-rpc-prefix`,
  `pc-cls-method-type`.
- **D-14 — Progress token is a string or integer.** The pinned progress
  utility prose restricts progress tokens to strings or integers,
  narrowing the schema's `ProgressToken = string | number` — the same
  prose-narrows-schema split as request IDs (`pc-cls-id-float`).
  `params._meta.progressToken`, when present in request params, must be
  an exact-class JSON string (including the empty string) or
  exact-class JSON integer (including `0`, negative integers and large
  integers within the codec range). Fractional or integral
  floating-point numbers, `null`, booleans, arrays and objects are
  invalid params: `-32602` with the id echoed on a request. Notifications
  carry no progress-token request contract and their payload failures
  remain silent (P-1). The rule applies consistently to `initialize`,
  `ping`, `tools/list` and `tools/call`; unknown `_meta` members remain
  uninterpreted (`pc-params-meta`), and token correlation is M2.
  Corrected from M1-G's initial finite-number acceptance (#49). Fixture:
  `pc-params-progress-token`.

## 10. Hand-off to M2

M1 delivers pure message/schema machinery plus the transport-independent
boundary that composes it (`AotMCP::Protocol::Boundary`,
[protocol-boundary.md](protocol-boundary.md)); the following are M2
responsibilities with the contract expectations already stated:

| Item | M2 expectation |
| --- | --- |
| Lifecycle state | `initialize` once per session (`-32600` on a second), era/session bookkeeping, `notifications/initialized` handling |
| Outstanding request accounting | exact pending/active id uniqueness (`-32600` on duplicate pending/active collision), no session-lifetime completed-ID history, `notifications/cancelled` routing, progress-token correlation |
| `ping` serving | answer `ping` with `{}` promptly — **required** |
| Registry/dispatch | tool registration at startup, `tools/list`/`tools/call` dispatch honoring §7's channels |
| stdio transport | LF framing, bound, EOF semantics per M0-C evidence; stdout carries only MCP messages |
| Server API | public surface for consumer tools — the M0 registry shape is evidence, not a frozen API |

## Fixture index

`docs/protocol-core/cases.jsonl` — one JSON object per line:
`{"case": <pc-id>, "in": <authored input frame or note>, "expect":
<classification or expected reply>, "note": <why>}`. Frames are
authored expectations (never generated from implementation output);
M1-D/G/H tests re-derive executable assertions from them.
