# Method payload and result contracts (M1-G)

Status: M1 implementation notes for
[issue #29](https://github.com/ttbc-dev/aot_mcp/issues/29), 2026-12-21.
This document describes `AotMCP::Protocol::Payload`
(`lib/aot_mcp/protocol/payload.rb`) — the transport-independent
validators and builders for the MCP 2025-11-25 server method payload
surface. The normative contract remains
[protocol-core.md](protocol-core.md) §§6–7; the authority pins are in
[pins/toolchain.json](pins/toolchain.json) (spec/schema `f440e1ea`, Ruby
SDK reference `87cb94cc`).

## Shape validation vs instance validation

Two different questions are answered by different M1 modules and must
not be conflated:

| Question | Owner | Example |
| --- | --- | --- |
| Is this decoded JSON a valid payload/result **shape** for the method? | `Protocol::Payload` (M1-G; v0.2.0 content blocks #116) | `tools/call` `params.name` is a string; `arguments` is an object; `CallToolResult.content` is an array of supported 2025-11-25 content blocks |
| Do the argument **values** conform to the tool's `inputSchema`, and does `structuredContent` conform to the tool's `outputSchema`? | `Schema::Validator` (M1-F, #28) | `{"limit": 0}` violates `minimum: 1`; `structuredContent` misses a required output property |
| Is this envelope a valid JSON-RPC message, and which error reply code applies? | `Protocol::Envelope` (M1-D) + M1-H composition | malformed frame → `-32600`; unknown method → `-32601`; payload shape failure → `-32602`; invalid handler output → `-32603` |

`Payload` never evaluates a schema instance, never invokes a handler,
never holds session/cursor state, and never serves a method. A
well-formed `tools/call` with schema-invalid argument *values* is a
successful `CallToolParams` from this module — M1-H evaluates it with
M1-F and maps an instance failure to the in-band `isError` result
(D-7/D-11). `Payload` only delegates `inputSchema`/`outputSchema`
**declarations** to M1-E `Schema::Definition.declare_tool_root`.

## Outcome model

Every validator/builder returns either a typed, frozen payload object or
one tagged failure class. Failures carry a deterministic dotted `path`
(from `$`, array elements as `[i]`) and a `reason`; paths are
diagnostics, not equality keys across schemas (member names containing
`.` are joined verbatim, same convention as M1-E).

| Outcome | Meaning | M1-H / M2 mapping |
| --- | --- | --- |
| typed payload object | valid shape (`InitializeParams`, `InitializeResult`, `InitializedParams`, `CancelledParams`, `SetLevelParams`, `LoggingMessageParams`, `ProgressParams`, `PingParams`, `EmptyResult`, `ListToolsParams`, `ListToolsResult`, `CallToolParams`, `CallToolResult`, `ToolMetadata`) | serialize via `to_h` + `Envelope.result_envelope` where applicable |
| `InvalidParams` | malformed inbound wire payload | `-32602` invalid params (with the request id) |
| `UnsupportedMethod` | valid envelope whose method has no M1 payload contract | `-32601` method not found |
| `InvalidResult` | malformed outbound server/handler output (initialize result, tools/list result, Tool metadata, CallToolResult) | `-32603`; never serialize the invalid value (D-8) |
| `Unsupported` | valid JSON outside the supported subset (unsupported server capability, unsupported member of a known content block, tool feature advertisement, schema declaration) | explicit rejection — never silently accepted or dropped; M1-H chooses the channel (e.g. `-32603` for an unsupported handler result, `-32602` for a request payload) |
| `MethodContract` | supported method name + `:request`/`:notification` kind (lookup only, no dispatch) | M1-H routes requests/notifications; D-4 (`notification method carrying an id → -32601`) uses the kind |
| schema-invalid arguments | **not** produced here — `CallToolParams` carries the arguments object | M1-H runs M1-F, maps failure to in-band `isError` (D-7/D-11) |

`Payload.contract_for(method_name)` returns a `MethodContract` or an
`UnsupportedMethod` for the M1 surface:

| Method | Kind | Params shape | Result shape |
| --- | --- | --- | --- |
| `initialize` | request | required object: string `protocolVersion`, object `capabilities`, `clientInfo` Implementation; optional `_meta` | `protocolVersion` always `"2025-11-25"`, `capabilities` exactly `{"tools":{}}` or (opt-in logging) `{"tools":{},"logging":{}}`, `serverInfo` Implementation, optional string `instructions`, optional `_meta` |
| `notifications/initialized` | notification | optional object; optional `_meta` | silence (M2 consumes) |
| `ping` | request | optional object; optional `_meta` | `{}` (EmptyResult), optional `_meta` |
| `tools/list` | request | optional object; optional string `cursor`, optional `_meta` | `tools` array required (validated Tool metadata), optional string `nextCursor`, optional `_meta` |
| `tools/call` | request | required object: string `name`, optional object `arguments`, optional `_meta`, optional object `task` | CallToolResult (below) |
| `logging/setLevel` | request | required closed object: exact String `level` in `Payload::LOGGING_LEVELS`, optional object `_meta`, no other members | `{}` (`EmptyResult`) when logging is enabled; disabled M2 server answers `-32601` without payload validation |
| `notifications/cancelled` | notification | required object: optional `requestId` (string or integer), optional string `reason`, optional `_meta` | silence (cancel semantics are M2) |

Everything outside this table is `UnsupportedMethod` (`-32601` on a
request, silence on a notification). `logging/setLevel` is a known
request contract; server/lifecycle configuration decides enablement
(disabled answers `-32601`). Inbound `notifications/message` and
`notifications/progress` are not added as request methods (notification
silence; id-bearing `-32601` per M1). Required protocol method handling
— including serving `ping` with `{}` — is M2's; this module only pins
the payload shapes (D-9).

## Supported Tool metadata subset

`validate_tool(value)` / `build_tool(...)` validate Tool metadata
(`ToolMetadata`); `to_h` emits wire-ready string keys and omits absent
optionals.

| Member | Rule |
| --- | --- |
| `name` | required string, 1–128 characters, only `[A-Za-z0-9_.-]` (the spec SHOULD rules enforced as a pinned POLICY, like the M1-A contract). Uniqueness within a server is registry state (M2). |
| `title`, `description` | optional strings |
| `inputSchema` | required; validated through M1-E `Schema::Definition.declare_tool_root` — an object-root JSON Schema declaration in the bounded 2020-12 subset; never `null` |
| `outputSchema` | optional; validated the same way when present; `null` is invalid |
| `annotations` | optional object with `title` string and boolean `readOnlyHint`/`destructiveHint`/`idempotentHint`/`openWorldHint` (false preserved, absent omitted) |
| `icons` | optional array of `Icon` (`src` required string; optional `mimeType` string, `sizes` string array, `theme` `"light"`/`"dark"`). URI format/scheme is not validated (annotation, no URI parsing/network). |
| `execution` | optional object; only `taskSupport: "forbidden"` (or absent/`{}`) is accepted. `"optional"`/`"required"` advertise task-augmented execution, which is outside the M1/M2 surface → `Unsupported` at `$.execution.taskSupport`. |
| `_meta` | optional object; String keys, values passed through uninterpreted |

Schema declaration failures keep their M1-E class: malformed schema →
`InvalidResult` with the prefixed nested path (`$.inputSchema.required`);
valid-but-unsupported keyword/dialect → `Unsupported`
(`$.inputSchema.pattern`, `$.inputSchema.$schema`). Unknown Tool,
ToolAnnotations, or ToolExecution members are rejected explicitly as
`Unsupported` — a future feature must not be silently ignored.

## Supported CallToolResult subset

`validate_call_tool_result(value)` / `build_call_tool_result(...)`:

| Member | Rule |
| --- | --- |
| `content` | required array of 0..`MAX_CONTENT_BLOCKS` (256) blocks (empty allowed). Every block is an exact-class object with string `type`; each block and the complete content array must fit `MAX_CONTENT_BLOCK_BYTES` (1,048,576) and `MAX_CONTENT_TOTAL_BYTES` (4,194,304) compact serialized UTF-8 JSON bytes; over-bound content is `InvalidResult` (`-32603`). All blocks allow optional typed `annotations` (`audience` array of `"user"`/`"assistant"`, `priority` finite number 0..1, `lastModified` string) and optional `_meta` object (String keys; JSON values). |
| `text` block | `{"type":"text","text":String}`; exact member set `type,text,annotations,_meta`; empty text allowed (existing v0.1 wire shape unchanged). The v0.2.0 per-block 1 MiB and content-total 4 MiB bounds apply to text blocks/content arrays too, so a v0.1 large text result beyond those limits now fails closed `-32603`. |
| `image`/`audio` blocks | `type` `"image"`/`"audio"`, required `data` String valid standard RFC 4648 base64 (alphabet/padding/no whitespace/newlines, canonical zero pad bits, empty string valid), required non-empty `mimeType` String; no decoding, dimension/size sniffing or content-type verification. |
| `resource_link` block | required non-empty `name`/`uri` Strings (opaque reference; no URI parsing/resolution/fetch), optional `title`/`description` Strings, `icons` existing `Icon` array shape, non-empty `mimeType` String, non-negative Integer `size`; exact member set. |
| `resource` block | required `resource` object containing non-empty `uri`, optional non-empty `mimeType`, optional `_meta`, and **exactly one** of `text` String (empty allowed) or `blob` standard base64 String (empty allowed); both/neither is `InvalidResult`; no resource read/fetch or base64 decode. |
| `content` malformed/unsupported | missing/non-string `type`, unknown type string, missing/wrong-type fields, invalid base64, both/neither embedded text/blob, non-object block, non-string keys or over-bound content/size → `InvalidResult`; unknown members in a known block/resource/annotations → `Unsupported`. Both map to sanitized `-32603` at the boundary; never partially serialized. |
| `structuredContent` | optional JSON object (String keys; values passed through). Explicit `null` or non-object → `InvalidResult`. Conformance to a tool's `outputSchema` is M1-F's instance check, composed by M1-H; `isError: true` remains exempt. |
| `isError` | optional boolean; explicit `false` is preserved in `to_h`; `null` or non-boolean → `InvalidResult` |
| `_meta` | optional object; String keys, values passed through |

Typed content value classes: `TextContent`, `ImageContent` (`data`, `mime_type`, `annotations`, `meta`, `to_h`), `AudioContent` (same), `ResourceLink` (`name`, `title`, `description`, `uri`, `icons`, `mime_type`, `size`, `annotations`, `meta`, `to_h`), `TextResourceContents`/`BlobResourceContents` (`uri`, `mime_type`, `text`/`blob`, `meta`, `to_h`) and `EmbeddedResource` (`resource`, `annotations`, `meta`, `to_h`), all frozen module-owned copies. `build_call_tool_result` accepts validated block value classes as content entries. v0.2.0 accepts `resource_link`/embedded `resource` without advertising a `resources` capability or adding resources endpoints (recorded SHOULD deviation in ADR 0012); malformed/other capabilities remain unchanged.

## Request payload details

- **initialize** (`validate_initialize_params`): required object params;
  required string `protocolVersion` (any string is accepted here —
  negotiation is M2; the result builder always answers `"2025-11-25"`,
  D-12); required object `capabilities`; required `clientInfo` with
  string `name` and `version` (optional `title`/`description`/
  `websiteUrl`/`icons`). Known client capability subfields are
  type-checked (`experimental` values objects, `roots.listChanged`
  boolean, `sampling.context`/`tools` objects, `elicitation.form`/`url`
  objects, `tasks.list`/`cancel`/`requests` shapes). Unknown client
  capabilities and unknown members are tolerated — the spec says client
  capabilities are not a closed set — and unknown capability keys are
  preserved on the validated payload for M2.
- **tools/call** (`validate_call_tool_params`): required object params
  and string `name` (empty string is well-formed params; an unregistered
  or empty name is an M1-H lookup error → `-32602`, pc-call-unknown).
  `arguments` is optional; when present it must be a JSON object.
  Explicit `null` is `InvalidParams` at `$.arguments`, never treated as
  absent. Absence is preserved (`arguments_present?` false) and
  normalized to `{}` only at the invocation boundary through
  `invocation_arguments` (which returns a fresh `{}` each call when
  absent). `task` is shape-validated (object, optional finite-number
  `ttl`) but task negotiation/execution is M2.
- **tools/list** (`validate_list_tools_params` /
  `validate_list_tools_result` / `build_list_tools_result`): optional
  params object with optional string `cursor` (`null` or non-string →
  `InvalidParams`) and `_meta`. The result validator accepts the
  schema's optional string `nextCursor`; `build_list_tools_result(tools:,
  next_cursor: nil, meta:)` emits it only when supplied. This module is
  shape-only (and `page_size` is a server configuration option, not a wire
  params member); v0.2.0 (#115) bounded cursor/page-size validation and
  page slicing live in `Protocol::ListPagination`, whose default page size
  256 returns one full page without `nextCursor`.
- **ping / notifications** (`validate_ping_params`,
  `validate_empty_result`, `build_empty_result`,
  `validate_initialized_params`, `validate_cancelled_params`): params
  are optional for `ping` and `notifications/initialized` (absent or
  `null` params are equivalent per pc-params-object); cancelled params
  are required by the schema and `requestId` follows the M1 RequestId
  rule (string or integer, never float/null). `_meta` is an object when
  present; request `_meta.progressToken` must be a string or integer
  (D-14: strings including empty and integers including zero, negative
  and large values are accepted; fractional/floating-point numbers,
  `null`, booleans, arrays and objects are `InvalidParams` → `-32602`).
  All of these are shape-only — no cursor, cancellation, or lifecycle
  state lives here.

## Logging payload details (v0.2.0-H, issue #119)

- **Constants:** `Payload::LOGGING_LEVELS = %w[debug info notice warning
  error critical alert emergency]` (frozen, RFC 5424 severity order) and
  `Payload::DEFAULT_LOGGING_LEVEL = "info"` (frozen).
- **`validate_set_level_params(value)`:** params must be a closed object
  with required exact String `level` in `LOGGING_LEVELS` and optional
  object `_meta`; missing/non-object params, missing/wrong-type/unknown
  level or any extra member → `InvalidParams` with deterministic path
  (`$.level`, `$._meta`, or `$.<member>`). Valid input → frozen
  `SetLevelParams` (`level`, `meta`, `to_h` canonical order `level`,
  `_meta`) with an owned frozen level String.
- **`validate_logging_message_params(value)` /
  `build_logging_message_params(level:, data:, logger: nil, meta: nil)`:** 
  object with required level in `LOGGING_LEVELS`, optional String
  `logger`, required `data` exact-class JSON value and optional object `_meta`
  within the shared codec depth/value budget reserving the notification
  envelope (at most 98 nested containers each and 999,994 combined
  `data`+`_meta` values so the complete `notifications/message` envelope
  fits the codec's 100-container/1,000,000-value limits), and no other
  members. `data` and `_meta` are copied into deeply frozen module-owned
  trees (caller mutation cannot change the value); non-JSON domain values
  (subclasses, symbols, non-finite numbers, cycles, over-depth/over-count)
  → `InvalidParams`. The validator returns frozen
  `LoggingMessageParams` (`level`, `logger`, `data`, `meta`, `to_h`
  canonical order `level`, `logger`, `data`, `_meta`) or `InvalidParams`;
  the builder returns `LoggingMessageParams` or `InvalidResult` (never
  serializes invalid data). `logger: ""` and `data: nil` (JSON null) are
  valid; `logger: nil` omits the member and `data` is always emitted.
- **`build_initialize_result(..., logging: false)` /
  `validate_initialize_result`:** `logging` must be exact `true`/`false`
  (builder otherwise `InvalidResult` at `$.capabilities.logging`);
  enabled results emit capabilities exactly `{"tools"=>{},
  "logging"=>{}}`. Validator accepts optional empty `logging` object and
  rejects any logging sub-member or other capability as `Unsupported`
  (`$.capabilities.logging.<member>` / `$.capabilities.<name>`);
  non-object `logging` is `InvalidResult`, missing `tools` is
  `InvalidResult`.

## Extension policy

| Object kind | Unknown members |
| --- | --- |
| Request params (all methods except closed logging params), result objects (`InitializeResult`, `ListToolsResult`, `EmptyResult`, `CallToolResult`) | tolerated — the pinned `Request`/`Result` schemas are open (pc-cls-extension) |
| `logging/setLevel` and `notifications/message` params | closed object: unknown member → `InvalidParams` (`-32602` for setLevel; silent invalid notification); ADR 0012 pins no extra setLevel members |
| Client capabilities and known capability sub-objects | tolerated — "not a closed set" |
| Implementation, Icon | tolerated (typed known fields still checked) |
| `_meta` | the permitted extension point: String keys, values passed through uninterpreted (pc-params-meta); only the declared `progressToken` is typed in request params (string or integer, D-14) |
| Tool, ToolAnnotations, content Annotations, ToolExecution | unknown members rejected explicitly as `Unsupported` — unsupported feature advertisement/unknown member must fail loudly |
| Supported content blocks (`text`, `image`, `audio`, `resource_link`, embedded `resource` and resource contents) | known members validated/accepted per the content-block contract; unknown members rejected explicitly as `Unsupported`; no image/audio decoding, MIME sniffing or URI validation/fetching |

## Domain admission

Like M1-E, validators admit only exact-class JSON values
(`Hash`/`Array`/`String`/`Integer`/`Float`/`true`/`false`/`nil`) and
probe raw input through bound base-class methods, so a subclass or a
spoofed `==`/`is_a?`/`instance_of?`/`equal?` cannot fabricate
acceptance. Object keys must be valid-encoding Strings. Arbitrary
JSON-valued members (`arguments`, `structuredContent`, `_meta` values)
are shallow-copied at the top level (frozen, String keys) and their
nested values are passed through read-only; the M1-C codec owns the
wire JSON domain/bounds and M1-F owns argument instance checks.
Validators never mutate caller input; validated payload objects, their
typed strings, and their arrays/hashes are frozen.

## Example fixtures

Authored examples (never generated from implementation output); the
same shapes are exercised as executable assertions in
[test/protocol/payload_test.rb](../test/protocol/payload_test.rb) and
[test/protocol/tool_metadata_test.rb](../test/protocol/tool_metadata_test.rb).

Valid `initialize` request params:

```json
{
  "protocolVersion": "2025-11-25",
  "capabilities": {
    "roots": { "listChanged": true },
    "sampling": {},
    "x-org/custom": { "enabled": true }
  },
  "clientInfo": { "name": "ExampleClient", "version": "1.0.0" }
}
```

Valid `initialize` result (`build_initialize_result` output):

```json
{
  "protocolVersion": "2025-11-25",
  "capabilities": { "tools": {} },
  "serverInfo": { "name": "ExampleServer", "version": "1.0.0" },
  "instructions": "Call tools carefully"
}
```

Valid `tools/list` result (`build_list_tools_result` output; no
`nextCursor` in M1):

```json
{
  "tools": [
    {
      "name": "echo",
      "description": "Echoes text",
      "inputSchema": {
        "type": "object",
        "properties": { "text": { "type": "string" } },
        "required": ["text"],
        "additionalProperties": false
      },
      "outputSchema": {
        "type": "object",
        "properties": { "text": { "type": "string" } },
        "required": ["text"]
      },
      "annotations": { "readOnlyHint": true }
    }
  ]
}
```

Valid `tools/call` params (arguments present) and result:

```json
{ "name": "echo", "arguments": { "text": "hello" } }
```

```json
{
  "content": [
    { "type": "text", "text": "hello" },
    { "type": "text", "text": "second block" }
  ],
  "structuredContent": { "text": "hello" },
  "isError": false
}
```

Rejected shapes (outcome → path):

| Input | Outcome | Path |
| --- | --- | --- |
| `tools/call` with `"arguments": null` | `InvalidParams` | `$.arguments` |
| `initialize` result with `"capabilities": {"tools": {}, "logging": {"listChanged": true}}` | `Unsupported` | `$.capabilities.logging.listChanged` |
| Tool with `"execution": {"taskSupport": "required"}` | `Unsupported` | `$.execution.taskSupport` |
| Tool with `inputSchema: {"type": "object", "pattern": "^a$"}` | `Unsupported` | `$.inputSchema.pattern` |
| `CallToolResult` image block with invalid base64 or empty `mimeType` | `InvalidResult` | `$.content[0].data` / `$.content[0].mimeType` |
| `CallToolResult` content block `{"type": "text", "text": "x", "future": 1}` | `Unsupported` | `$.content[0].future` |
| `CallToolResult` content block `{"type": "video"}` | `InvalidResult` | `$.content[0].type` |
| `CallToolResult` embedded resource with both `text` and `blob` | `InvalidResult` | `$.content[0].resource` |
| `CallToolResult` with `"structuredContent": null` | `InvalidResult` | `$.structuredContent` |

## Out of scope (hand-off)

Lifecycle state and version negotiation, `ping` serving, registry and
dispatch, in-band `isError` mapping, `tools/list` pagination state,
schema instance evaluation (M1-F), stdio/HTTP transports, OAuth,
server-initiated requests, modern discovery, image/audio decoding,
MIME sniffing, URI resolution or resource endpoints, and task execution
are outside this module — see [protocol-core.md](protocol-core.md) §10
for the M2 hand-off. The v0.2.0 content block contract is recorded in
[ADR 0012](decisions/0012-v020-public-api-protocol-contract.md) and
exercised by [test/protocol/content_blocks_test.rb](../test/protocol/content_blocks_test.rb);
opt-in logging payload validation/builders are exercised by
[test/protocol/logging_payload_test.rb](../test/protocol/logging_payload_test.rb).
