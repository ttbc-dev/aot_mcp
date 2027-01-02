# AotMCP v0.x public API reference

Status: **frozen for the v0.x line**, 2026-12-24
([issue #68](https://github.com/ttbc-dev/aot_mcp/issues/68)).
Reference revision: `v0.1` (first authored version; applies to the
published `v0.1.0` release and subsequent 0.x releases unless a later
release-note migration entry says otherwise). The name/module rename in
`v0.1.1` (`RubyMCP` -> `AotMCP`, `ruby_mcp` -> `aot_mcp`) is an explicit
breaking change recorded in [ADR 0008](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0008-rename-to-aot-mcp.md)
and the [v0.1.1 migration notes](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.1.1.md#breaking-changes-and-migration);
the reviewed API freeze decision is
[ADR 0006](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0006-v0x-public-consumer-api-freeze.md). The
normative wire/protocol behavior remains
[protocol-core.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/protocol-core.md); the server behavior contract is
[server-contract.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/server-contract.md).

This file is the **authoritative list of supported public surface**.
Every constant, class, module, method, outcome or attribute that is not
explicitly listed under "Supported public surface" below is **internal**
and has no stability guarantee — even when Ruby leaves it visible or
callable. Internal methods may be removed or changed without a release
note entry.

**v0.2.0 additive surface (integrated 2027-01-01, issue #120):** the
reviewed additive v0.2.0 additions from ADR 0012 — bounded `tools/list`
pagination (#115), five result content block types and bounds (#116),
context-aware handlers/`HandlerContext` progress (#117), cooperative
cancellation/deadline and opt-in bounded execution (#118), and opt-in
2025-11-25 logging (#119) — are documented below and in the "v0.2.0
public surface addition" section. They are additive/opt-in and preserve
the frozen v0.x entries; the v0.2.0 API freeze review and maintainer
approval (2027-01-02 new approval record in issue #120 and tracking
issue #154) are recorded in
[ADR 0006](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0006-v0x-public-consumer-api-freeze.md),
[ADR 0012](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0012-v020-public-api-protocol-contract.md)
and [results/2027-01-01-v020-j-integration.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-j-integration.md).
That approval covers the public API/compatibility contract and
remaining limitations as a product-specification decision; the v0.2.0
tag, GitHub Release and RubyGems publication were subsequently approved
and executed on 2027-01-02, with evidence in
[results/2027-01-02-v020-publication.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-02-v020-publication.md).

`AotMCP::VERSION` is `0.2.0` for the published v0.2.0 release. The
value is not a stability guarantee of this reference; the reference
revision (`v0.1`) is. `v0.1.0` remains the published GitHub-only release
(it used the historical `RubyMCP::VERSION` constant and source layout);
the pure-Ruby RubyGem (`aot_mcp`, require `"aot_mcp"`) v0.2.0 is
published on RubyGems.org since 2027-01-02 (UTC), with v0.1.1 retained
as the previous published release since 2026-12-31. No `RubyMCP` alias
or `ruby_mcp` require shim is shipped; the unrelated published
`ruby_mcp` gem is a separate package.

## Compatibility policy

- **v0.x stability**: breaking changes are permitted during 0.x but must
  be documented in the release notes/CHANGELOG with migration notes.
  Patch releases preserve the documented behavior of the same 0.x line;
  minor releases may contain breaking changes. **Explicit exception:**
  the maintainer decision in issue #124 explicitly approves the
  comprehensive `ruby-mcp`/`ruby_mcp`/`RubyMCP` -> `aot_mcp`/`AotMCP`
  name/require/namespace rename in the v0.1.1 patch release as a
  documented breaking 0.x change with migration notes; all other
  documented behavior is preserved and patch stability applies otherwise.
  This follows
  [m4-release-contract.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/m4-release-contract.md) §4.
- **Runtime/platform support**: CRuby 3.4.x, 4.0.x and 4.1.x (tested
  patches in
  [pins/toolchain.json](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/pins/toolchain.json);
  separate CRuby 4.1.0 `--enable-frozen-string-literal` language oracle
  per
  [ADR 0004](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0004-runtime-compatibility-and-oracles.md),
  with the previous 4.0.10 oracle comparison recorded in the
  [Ruby 4.1 support result](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-30-ruby-41-support.md))
  and
  the pinned Spinel native targets (macOS 15 arm64 and Ubuntu 24.04
  x86-64). No support claim is made outside those; passing on one oracle
  never implies another.
- **Independent implementation**: no compatibility with the official
  MCP Ruby SDK, any other MCP SDK, or an unverified Ruby runtime is
  claimed. The pinned Ruby SDK and MCP Inspector are harness-only real
  clients.
- **Protocol subset**: MCP 2025-11-25 stdio tools server only.
  `initialize`, `notifications/initialized`, `ping`, `tools/list`
  (bounded cursor pagination, issue #115), `tools/call` (five 2025-11-25
  result content block types with explicit shape validation and bounds,
  issue #116, without adding a `resources` capability or endpoints),
  `notifications/cancelled` (stale/observation-only in default `:sync`;
  cooperative cancellation suppression and deadline in opt-in
  `:bounded`, issue #118), outbound `notifications/progress` for active
  request tokens (issue #117; additive context-aware handler API), and
  opt-in 2025-11-25 logging (`logging` capability, `logging/setLevel`,
  filtered outbound `notifications/message` via `Server.new(logging:
  true)` and `HandlerContext#log`, issue #119; default disabled). No
  tasks. No modern 2026-07-28 per-request logLevel, HTTP/SSE, OAuth,
  client features, resources/prompts/sampling, or newer protocol
  generation.
- **Same source, static structure**: one Ruby source runs on CRuby and
  compiles with the pinned Spinel. `lib/` contains no `eval`,
  `method_missing` dispatch, runtime code generation, dynamic require,
  `autoload`, reflection-driven handler lookup or engine-specific fork.
  Runtime dependencies: zero (only Ruby stdlib `json`).
- **Execution model and limits**: default `execution: :sync` preserves
  the v0.1.x synchronous single-reader/single-writer stdio loop: `ping`
  during long/blocked handler work, client cancellation during work and
  EOF observation while a handler runs are not prompt/concurrent, and
  cancellation is stale after the reply (documented observation limit);
  cooperative `handler_deadline` queries and terminal deadline
  enforcement are additive inline in this mode. Opt-in `execution:
  :bounded` (ADR 0009/0012, issue #118) adds one reader, one handler
  worker slot, one single writer over a bounded 64-entry outbound queue
  and at most two active requests (one handler plus one control),
  answering `ping`/control while work runs and observing cancellation,
  deadline, EOF and fatal I/O cooperatively. No hard handler preemption
  or kill is claimed: a blocked handler that ignores `context.cancelled?`
  delays close/cleanup. Progress and opt-in logging notifications from
  context-aware handlers are emitted through the single writer before
  the request's terminal reply/error/deadline outcome; no notification
  is emitted without an active token/enabled active logging or after
  terminal commit/close. Logging is per-connection only, starts at
  `info`, resets on close/new connection, performs no automatic secret
  redaction or persistence, and has no structured backend/OTel
  dependency; consumers must not put secrets in log `data`/`logger` and
  should use stderr for non-MCP diagnostics. Completed request-ID reuse
  is not detected (a client MUST NOT reuse an ID in a session; the server
  offers no lifetime replay protection). Consumers own access control,
  rate limits and result sizing. These are disclosed support limits,
  not features to upgrade silently.

## Consumer entry point and representations

### Loading

```ruby
# From the installed RubyGem (v0.2.0 published on RubyGems.org):
require "aot_mcp"

# With lib/ on the load path (source checkout):
require "aot_mcp"

# Or, in-tree/relative consumer:
require_relative "lib/aot_mcp"
```

The gem package name is `aot_mcp`; the require name is `aot_mcp`.
`lib/aot_mcp.rb` is the only supported top-level entry file. Loads are
static `require_relative` declarations plus the stdlib `json` require.
The gem exposes only the documented public API and the public docs/legal
files listed in `packaging/gem_files.txt`.

### Migration from v0.1.0 names

Replace `require "ruby_mcp"` / `require_relative "lib/ruby_mcp"` with
`require "aot_mcp"` / `require_relative "lib/aot_mcp"`, and replace
`RubyMCP::` with `AotMCP::` throughout consumer code (including
`RubyMCP::VERSION` -> `AotMCP::VERSION`). MCP wire identifiers, protocol
version `2025-11-25`, schema keywords/bounds and JSON-RPC error codes are
unchanged. The old gem name was never published to RubyGems; no alias or
shim is provided to avoid colliding with the unrelated `ruby_mcp` gem.

### `AotMCP::VERSION`

A `String` in `x.y.z` form. Used by the example server as
`serverInfo.version` and by packaging as the authoritative version
source (`lib/aot_mcp/version.rb`).

### `AotMCP::Server`

| Method | Contract |
| --- | --- |
| `Server.new(server_info:, instructions: nil, page_size: 256, logging: false, execution: :sync, handler_deadline: nil)` | Validates `server_info` (or a `Payload::Implementation`), optional `instructions`, `page_size` (exact Integer `1..256`, default `256` single-page), boolean `logging` option (default `false`), `execution` (exactly `:sync` or `:bounded`, default `:sync`) and `handler_deadline` (`nil` or positive finite Integer/Float seconds, default `nil`) eagerly through M1 `InitializeResult` construction and the 1 MiB initialize-result bound. Invalid metadata/options raise `ArgumentError` before any MCP message is read or written. `logging: false` advertises exactly `{"tools"=>{}}`; `logging: true` adds `logging` capability and enables `logging/setLevel`/`HandlerContext#log`. Creates an empty registry. |
| `#register(declaration, handler)` | Atomically validates the Tool declaration and handler contract before changing state. Returns `nil` on success; raises the documented `ToolRegistry::*Error` subclasses on rejection with state unchanged. |
| `#seal` | Seals the registry against registration; repeated calls are harmless and return `nil`. Rechecks the complete `tools/list` preflight. |
| `#sealed?` | Returns `true` after seal, `false` before. |
| `#serve_stdio(input: $stdin, output: $stdout)` | Serves exactly one connection until EOF or a fatal I/O failure. Requires a sealed registry (`ArgumentError` otherwise, before reading input). Uses a fresh `Session::Lifecycle` and `Session::RequestTracker` per call. Returns `0` on clean EOF and `1` on unrecoverable read failure, write/flush failure, short write or broken pipe. Writes only complete JSON-RPC envelopes followed by one LF; writes nothing for notifications, inbound responses, or an unterminated EOF tail; never writes diagnostics to stdout. |

`#registry` and all private methods are internal. `Server::MAX_HANDLER_SLOTS = 1`,
`Server::MAX_ACTIVE_REQUESTS = 2` and `Server::MAX_OUTBOUND_QUEUE = 64` are
the bounded execution limits (internal constants; not consumer tuning
options in v0.2.0).

The injectable `input` stream must implement
`readpartial(max_bytes)` (raise `EOFError` at end of input); `output`
must implement `write(String)` returning the number of bytes written
and `flush`. The defaults are `$stdin`/`$stdout`. Streams are consumer-
supplied plumbing, not a wire protocol extension.

### Handler contract

A handler is any statically instantiated object with one public
`call` method in one of two accepted shapes (v0.2.0 additive, issue
#117 / ADR 0012):

- **Legacy `call(arguments)`**: one positional argument slot
  (`arity == 1`, or optional/variadic with at most one required
  positional parameter) and no required keyword parameter. Invoked with
  one argument; legacy behavior is unchanged.
- **Context-aware `call(arguments, context)`**: exact two required
  positional parameters (`arity == 2`) and no required keyword
  parameter. Invoked with the frozen arguments and a per-request
  `AotMCP::HandlerContext`. Optional/variadic signatures (including
  `def call(arguments, context = nil)`) remain legacy and are invoked
  with one argument; private `call`, zero/three-required-positional
  signatures, and required-keyword signatures are rejected with
  `ToolRegistry::InvalidHandlerError`.
- `arguments` is the M1-validated, deeply frozen module-owned copy of
  the admitted argument tree. Missing `arguments` is normalized to a
  fresh frozen `{}` per invocation. Mutating it anywhere raises
  `FrozenError` and never reaches the caller's frame.
- Return either a `CallToolResult`-shaped `Hash` or a
  `AotMCP::Protocol::Payload::CallToolResult` value.
- Raise `StandardError` to report a tool-execution failure. The server
  maps it to the in-band `isError: true` result with the fixed text
  `Tool execution failed`; exception class/message/backtrace never
  reach the wire. An unrescued `ArgumentError` from invalid
  `context.progress` or `context.log` arguments follows the same D-7
  mapping; the invalid emission writes nothing before raising.
- Consumer classes are plain objects (they do not need to subclass a
  library class). Handlers are held by reference; the consumer owns
  their state. At most one handler runs at a time in both `:sync` and
  `:bounded` modes (the bounded handler slot is not a worker pool).
  Handlers must not write to stdout; use stderr for diagnostics.
- Rejecting an invalid handler or declaration is atomic: neither the
  registry index nor the insertion-ordered metadata changes.

### `AotMCP::HandlerContext` (v0.2.0-F/#117, #118, #119)

Per-request server-owned object passed as the second handler argument.
Direct construction is internal/unsupported. Public methods implemented
by issues #117, #118 and #119:

| Method | Contract |
| --- | --- |
| `#request_id` | Frozen owned copy of the exact request ID (String or Integer, preserving wire type/value), or `nil` for a detached direct-dispatch context with no readable request ID. Retained after close. |
| `#progress_token` | Frozen owned copy of the exact validated `_meta.progressToken` String or Integer, or `nil` when the request supplied no token. Retained after close; no coercion. |
| `#cancelled?` | Boolean, monotonic for this context. `true` once the server marked this active request for cooperative cancellation: a valid exact matching `notifications/cancelled` for the active non-initialize request observed in `:bounded` mode, or connection closing/fatal state (clean EOF, fatal read/write failure, or fatal context-emission write failure) while this request was active. In `:sync` mode a client cancellation cannot be read while the handler runs so it stays `false` during the call (documented observation limit); a fatal context-emission failure during the call still sets it `true` for cooperative cleanup. Normal terminal completion never flips `false` to `true`; retained final value is preserved after close. Detached context is `false`. |
| `#deadline_at` | Immutable `Float` monotonic deadline (`Process::CLOCK_MONOTONIC + handler_deadline`) fixed when an active `tools/call` request starts, or `nil` when `handler_deadline` is unconfigured (and for non-handler/detached contexts). Retained after close. |
| `#deadline_exceeded?` | Boolean; `false` when `deadline_at` is `nil`, otherwise `true` iff `Process::CLOCK_MONOTONIC` is at/after the retained deadline. Cooperative query only; no timer or preemption; computes against the retained deadline after close. |
| `#progress(value, total: nil, message: nil)` | Validates first: `value` finite JSON number, optional `total` finite JSON number >= value, optional `message` String, then serializes the canonical notification envelope and enforces the `8,388,608`-byte output bound. Without a token, on an inactive/closed/detached context, or for valid arguments after terminal commit it returns `false` and writes nothing; shape and over-bound validation still run before that short-circuit, so invalid/non-finite/over-bound arguments raise `ArgumentError` even on no-token, closed or detached contexts without any write or state change. With an active token, accepted values must strictly exceed the last accepted value for that request (first finite value unconstrained); accepted emission writes one complete `notifications/progress` envelope (no `id`, canonical member order, exact token echo) plus LF through the single writer and returns `true`; non-increasing values raise `ArgumentError` before any write without advancing state. A writer/flush failure is fatal to the connection (status `1`, no retry, no terminal reply even if rescued) and leaves the context cancelled/inert. |
| `#log(level, data, logger: nil)` | Validates first: `level` exact String in `Payload::LOGGING_LEVELS`; `logger` `nil` or String; `data` an exact-class JSON value within the notification codec depth/value bounds (at most 98 nested containers and 999,994 combined data/meta values reserving the notification envelope) and the notification output bound. When logging is disabled, the context is inactive/closed/detached, or `severity(level)` is below the connection's current log level, valid arguments return `false` and write nothing. Otherwise emits one complete `notifications/message` envelope (no `id`, canonical `level`/`logger`/`data` member order, no added `_meta`) through the single writer and returns `true`. Invalid/unencodable/over-bound (`> 8,388,608` bytes) arguments raise `ArgumentError` before any write and never serialize partial data. A writer/flush failure is fatal to the connection (status `1`, no retry, no terminal reply even if rescued) and leaves the context inert. |

Progress and log notifications are request-scoped and ordered before
that request's terminal reply/error/deadline outcome; notifications are
silent and produce no reply or handler re-entry. The handler emission
scope closes when the handler `call` returns or raises (a handler-created
thread racing that boundary either wins before it, emitting before the
reply, or observes `false` and writes nothing afterwards); active/token
state is released on reply, handler raise, invalid result, cancellation
suppression or close, and a retained context stays inert. Inbound
`notifications/progress` remains silent; an id-bearing
`notifications/progress` is `-32601`; inbound `notifications/message`
remains silent as an unknown notification and an id-bearing
`notifications/message` is `-32601`. In `:bounded` mode, cancellation
observed before terminal writer commit suppresses the request's terminal
reply (progress/log already committed stand); deadline expiry observed
before commit replaces a handler-stage result/error with the fixed
in-band deadline outcome (`Protocol::Boundary::DEADLINE_ERROR_TEXT`,
exact ID, no `structuredContent`/`_meta`); cancellation takes precedence
over deadline. Pre-handler params/tool-lookup/schema-validation error
channels are never replaced by the deadline outcome.

Detached contexts used by direct `ToolDispatch#handle_classified` (and
direct dispatch calls outside `Server#serve_stdio`) reflect the
supplied request ID/token where available, have no writer/logging state,
`cancelled? == false`, `deadline_at == nil`, `deadline_exceeded? ==
false`, and valid `progress`/`log` calls return `false` without emitting.

### 2025-11-25 logging utility (v0.2.0-H, issue #119)

Opt-in MCP 2025-11-25 logging per ADR 0012. `Server.new(logging: true)`
advertises exactly `{"tools"=>{},"logging"=>{}}` and serves
`logging/setLevel`; default `logging: false` keeps exactly
`{"tools"=>{}}` and answers `logging/setLevel` as `-32601`. No logging
sub-capability members or other capabilities are advertised.

- **`logging/setLevel` request:** params must be a closed object with
  required exact String `level` in `Payload::LOGGING_LEVELS`
  (`debug`, `info`, `notice`, `warning`, `error`, `critical`, `alert`,
  `emergency`) and optional `_meta` object; missing/wrong-type/unknown
  level or any extra member returns `-32602` with the exact ID and no
  `data` without changing state. Valid params return `{}` (`EmptyResult`)
  with the exact ID and update only that connection's log level; served
  in fresh, initialize_accepted and ready states when logging is enabled
  (closed returns no reply). It is idempotent.
- **Per-connection level and filtering:** each connection's level starts
  at `Payload::DEFAULT_LOGGING_LEVEL = "info"` and resets on close/new
  connection; it never crosses connections. Severity order is RFC 5424:
  debug(0) < info(1) < notice(2) < warning(3) < error(4) < critical(5) <
  alert(6) < emergency(7). `context.log` emits only when logging is
  enabled, the context/connection is active, and `severity(level) >=
  severity(current_level)`; equal emits and below threshold returns
  `false` with no write.
- **Payload classes/builders:** `Payload::SetLevelParams` (`level`,
  `meta`, `to_h`), `Payload::LoggingMessageParams` (`level`, `logger`,
  `data`, `meta`, `to_h` with deeply frozen owned data),
  `validate_set_level_params(value)`, `validate_logging_message_params(value)`
  and `build_logging_message_params(level:, data:, logger: nil, meta: nil)`
  (returns validated `LoggingMessageParams` or `InvalidResult`);
  constants `LOGGING_LEVELS` and `DEFAULT_LOGGING_LEVEL`.
  `Payload.contract_for("logging/setLevel")` returns a request
  `MethodContract`; `notifications/message` and `notifications/progress`
  are not added as server request methods.
- **Limits and responsibilities:** legacy 2025-11-25 utility only (no
  2026-07-28 per-request `_meta` logLevel mapping, no structured backend/
  OTel dependency, no rate-limiting framework beyond bounds, no log
  persistence/history across connections, no automatic secret redaction
  of consumer-supplied `data`/`logger`); logging writes no diagnostics to
  stdout. Consumers must keep secrets out of `data`/`logger` and use
  stderr for non-MCP diagnostics.

### Tool declaration / metadata representation

`register` takes a Tool declaration `Hash` with String keys. Supported
members:

| Member | Rule |
| --- | --- |
| `name` | Required String, 1–128 characters, only `[A-Za-z0-9_.-]`; unique within one registry. |
| `title`, `description` | Optional Strings. |
| `inputSchema` | Required object-root JSON Schema declaration in the bounded 2020-12 subset. |
| `outputSchema` | Optional object-root declaration in the same subset. |
| `annotations` | Optional object: `title` String; booleans `readOnlyHint`, `destructiveHint`, `idempotentHint`, `openWorldHint` (explicit `false` preserved). |
| `icons` | Optional array of `{ "src" => String, "mimeType"?, "sizes"?, "theme"? }` (`theme` `"light"`/`"dark"`). |
| `execution` | Optional; only `taskSupport: "forbidden"` (or absent/`{}`) is accepted. Task-augmented execution is outside the subset and fails explicitly. |
| `_meta` | Optional object with String keys; values passed through uninterpreted. |

Unknown Tool/annotation/execution members and unsupported schema
keywords/dialects fail explicitly (`UnsupportedDeclarationError`), never
silently ignored. Malformed shapes fail with `InvalidDeclarationError`.
The registry owns a deep canonical, deeply frozen copy of the accepted
metadata (`Payload::ToolMetadata`) — later caller mutation of the
declaration cannot change `tools/list` or lookup results.

`Payload::ToolMetadata` exposes the frozen canonical view:
`name`, `title`, `description`, `input_schema`, `output_schema`,
`annotations`, `icons`, `execution`, `meta` and `to_h` (wire-ready
String keys, absent optionals omitted).

### Schema representation and bounds

`inputSchema` and `outputSchema` use the library's bounded JSON Schema
2020-12 subset ([protocol-core.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/protocol-core.md) §8):

- Accepted assertion keywords: `type` (including union arrays),
  `properties`, `required`, `additionalProperties` (boolean or
  subschema), `items` (single subschema), `enum`, `const`, `minimum`,
  `maximum`, `minLength`, `maxLength`, `minItems`, `maxItems`.
- Tolerated annotations: `title`, `description`, `default`, and root
  `$schema` (the canonical 2020-12 URI). Any other keyword or dialect is
  rejected explicitly.
- Declaration bounds: maximum depth 64, 10,000 subschemas, JSON
  container depth 256, 100,000 JSON values. Tool schema roots must be
  objects declaring `type: "object"`.
- Instance validation bounds: 5,000 work units, at most 100 errors,
  instance depth 100, evaluation depth 64. Over-bound evaluation fails
  closed (`BudgetExceeded` / sanitized `-32603`), never truncates
  silently.
- **v0.2.0 schema subset status (issue #120, maintainer decision
  2027-01-02):** no keyword expansion is implemented in v0.2.0.
  [ADR 0011](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0011-schema-subset-expansion-feasibility.md)
  recommends a bounded non-regexp expansion only as a separately gated
  follow-up and marks `pattern`/`patternProperties` NO-GO; the maintainer
  approved deferring that expansion beyond v0.2.0 to v0.3.0 or later.
  Existing unsupported keywords/dialects remain explicit rejections.

### `CallToolResult` representation and errors

A handler returns either a Hash with these String keys or the
equivalent frozen `Payload::CallToolResult` object:

| Member | Rule |
| --- | --- |
| `content` | Required array of 0..`MAX_CONTENT_BLOCKS` (256) 2025-11-25 content blocks. Supported types: `text` (`type`, `text` String); `image`/`audio` (`type`, `data` standard RFC 4648 base64 String, non-empty `mimeType` String); `resource_link` (`type`, non-empty `name`/`uri`, optional `title`/`description`/`icons`/`mimeType`/`size`); embedded `resource` (`type`, `resource` object with non-empty `uri`, optional `mimeType`/`_meta`, and exactly one `text` String or `blob` base64 String). Every block allows optional typed `annotations` (`audience` array of `"user"`/`"assistant"`, `priority` finite number 0..1, `lastModified` String) and optional `_meta` object (String keys; unknown annotation/block member `Unsupported`; unknown block type/malformed shape `InvalidResult`). Per block compact UTF-8 JSON ≤ `MAX_CONTENT_BLOCK_BYTES` (1,048,576) bytes; complete content array ≤ `MAX_CONTENT_TOTAL_BYTES` (4,194,304) bytes; over-bound fails closed (the limits apply to text blocks/text-only content too, so a v0.1 result over 1 MiB/block or 4 MiB/content now maps to `-32603`). No base64 decoding, MIME sniffing or URI validation/fetching is performed. |
| `structuredContent` | Optional JSON object. Required and must conform to `outputSchema` on a non-error result when the tool declares `outputSchema`. Explicit `isError: true` results are exempt. |
| `isError` | Optional boolean; explicit `false` preserved. |
| `_meta` | Optional object with String keys. |

Wire channel mapping (fixed by the protocol boundary):

| Condition | Reply |
| --- | --- |
| Schema-invalid arguments | Result `isError: true` + text `Invalid arguments for tool <name>: <instance_path> (<keyword>)`; handler not invoked. |
| Handler raises `StandardError` | Result `isError: true` + text `Tool execution failed`; no exception detail on the wire. |
| Malformed/unknown/over-bound content, unsupported member, missing/nonconforming `structuredContent` with `outputSchema`, or unencodable/over-bound result | Sanitized `-32603` (`Internal error`, original ID preserved); invalid value never partially serialized. |
| Unknown tool name, malformed `tools/call` params, task-augmented call, invalid `tools/list` cursor, unknown method | `-32602` / `-32601` protocol error with exact ID, no `data`; handler not invoked. |
| Notification (any method/payload) or inbound response-shaped frame | Silence (zero bytes). |

## Supported public surface

### Primary consumer surface

| Symbol | Supported entry points |
| --- | --- |
| `AotMCP::VERSION` | constant (String `x.y.z`). |
| `AotMCP::Server` | `.new(server_info:, instructions: nil, page_size: 256, logging: false, execution: :sync, handler_deadline: nil)`, `#register(declaration, handler)`, `#seal`, `#sealed?`, `#serve_stdio(input: $stdin, output: $stdout)`; handler contract and metadata/result representations above. |
| `AotMCP::HandlerContext` | Per-request context implementing `#request_id`, `#progress_token`, `#cancelled?`, `#deadline_at`, `#deadline_exceeded?`, `#progress(value, total: nil, message: nil)`, and `#log(level, data, logger: nil)` (issues #117/#118/#119); direct construction internal. |
| `AotMCP::ToolRegistry` | `.new`, `#register`, `#seal`, `#sealed?`, `#list`, `#lookup`, `#names`, `#size`, `#list_result(cursor: nil, page_size: MAX_TOOLS)`; constants `MAX_TOOLS = 256`, `MAX_LIST_BYTES = 1_048_576`; error classes `Error`, `SealedError`, `DuplicateNameError`, `InvalidDeclarationError`, `UnsupportedDeclarationError`, `InvalidHandlerError`, `LimitExceededError`, `InvalidCursorError` (`SealedError` etc. are `Error` subclasses). |
| Example consumer pattern | [examples/stdio_server.rb](https://github.com/ttbc-dev/aot_mcp/blob/main/examples/stdio_server.rb) plus [examples/stdio_server/tools/](https://github.com/ttbc-dev/aot_mcp/tree/main/examples/stdio_server/tools) (`echo`, `status`, `word_count`). Adding a tool requires a new class with `call(arguments)` and one `register` line in the consumer entry point; no protocol/transport/registry edits. |

`ToolRegistry` behavior: insertion order is stable; `#list` is a frozen
Array of canonical frozen `Payload::ToolMetadata`; `#lookup` returns
the canonical metadata on exact-name hit or `nil`; `#names` is a frozen
Array of names in insertion order; `#size` is the tool count;
`#list_result` returns the validated single-page
`Payload::ListToolsResult` without `nextCursor` by default; with a
smaller `page_size` or server-issued `cursor` it returns the validated
page with `next_cursor` only when later tools exist, raises
`InvalidCursorError` for invalid/empty/forged/foreign cursors before page
selection and `ArgumentError` for invalid `page_size` without changing
state. Registration rejects duplicate names, invalid/unsupported
declarations, invalid handlers, over-256 tools and a `tools/list` result
over 1 MiB atomically.
`#handler_for` is an internal dispatch seam and is not part of this
contract.

### Supported library building blocks (advanced)

The following modules are supported for advanced in-process integration
and are frozen under the same v0.x policy at the method/constant level
listed here. In each module only the listed entry points, documented
outcome/value readers and listed constants are supported; all other
helpers are internal.

| Module | Supported entry points / constants / outcomes |
| --- | --- |
| `AotMCP::ToolDispatch` | `.new(registry:, server_info:, instructions: nil, page_size: 256, logging: false)`, `#handle_classified(classified)` (returns `Protocol::Boundary::Reply` or `Silence`). Requires a real sealed `ToolRegistry` and valid server metadata, boolean logging option and `page_size` `1..256`; raises `ArgumentError` otherwise. `#registry`, `#surface`, `#handler_adapter`, `#handle_classified_with_context`, `#handle_control_classified` and `ToolDispatch::HandlerAdapter` are internal implementation seams. |
| `AotMCP::Transport::Stdio` | `.new(input:, output:)`, `#read_outcome` (returns `Frame` with `#text`, `OversizeFrame`, `InvalidEncoding` with `#reason`, `EndOfInput`, or `ReadFailure`), `#write_message(message)` (returns `nil`; raises `InvalidOutput` before writing for an invalid message and `WriteFailure` on short write/write/flush failure; never retries after a possibly partial write); constants `MAX_FRAME_BYTES = 1_048_576`, `READ_CHUNK_BYTES = 4_096`, `MAX_OUTPUT_BYTES = 8_388_608`; error classes `Error`, `InvalidOutput < Error`, `WriteFailure < Error`. `#pending_bytesize` is an internal diagnostic. |
| `AotMCP::Session::Lifecycle` | `.new(server_info:, instructions: nil, logging: false)`, `#admit_request(request)`, `#commit_initialize(pending)`, `#route_notification(notification)`, `#route_response(response)`, `#set_log_level(level)`, `#close`; queries `#state`, `#fresh?`, `#initialize_accepted?`, `#ready?`, `#closed?`, `#negotiated_version`, `#client_info`, `#client_capabilities`, `#log_level`; constants `FRESH`, `INITIALIZE_ACCEPTED`, `READY`, `CLOSED`, `MAX_INITIALIZE_RESULT_BYTES = 1_048_576`, `DUPLICATE_INITIALIZE_MESSAGE = "Server already initialized"`; outcome classes `Admitted`, `InitializePending`, `Result`, `Error`, `Silent`, `Closed` with their documented readers/predicates (`method_name`, `result`, `code`, `id`, `message`, `reason`, `accepted?`, `pending?`, `silent?`, `negotiated_version`, `offered_version`, `client_info`, `client_capabilities`). Transitions accept only their classified `Envelope` outcome and raise `ArgumentError` otherwise. `log_level` is a frozen String default `"info"`; `set_log_level` accepts one of `Payload::LOGGING_LEVELS`, raises `ArgumentError` without changing state on invalid input and returns the frozen assigned level; `close` resets it to `"info"`. When `logging: false`, `logging/setLevel` admission returns `-32601`; when `logging: true`, it is admitted in fresh/initialize_accepted/ready. |
| `AotMCP::Session::RequestTracker` | `.new`, `#record(request)`, `#start(request, progress_token: nil)`, `#discard(request)`, `#finish(id)`, `#route_notification(notification)`, `#route_response(response)`, `#close`; queries `#active`, `#active?`, `#pending?`, `#pending_id`, `#closed?`; constants `MAX_ID_BYTES = 1_048_576`, `NON_CANCELLABLE = "non-cancellable"`; outcome classes `ActiveRequest`, `Recorded`, `Started`, `Rejected`, `Released`, `NotActive`, `Ignored`, `CancellationObserved`, `Closed` with documented readers/predicates (`id`, `active`, `code`, `reason`, `method_name`, `progress_token`, `cancellation_requested?`, `execution_policy`, `accepted?`, `silent?`). `ActiveRequest#with_cancellation_requested` and direct construction of outcome classes are internal. |
| `AotMCP::Protocol::JSONCodec` / `AotMCP::Protocol::CodecError` | `JSONCodec.decode(input)`, `JSONCodec.encode(value)`, constants `MAX_DEPTH = 100`, `MAX_VALUE_COUNT = 1_000_000`; malformed/unencodable input raises `AotMCP::Protocol::CodecError` (not a `JSON::*` class). |
| `AotMCP::Protocol::Envelope` | Constants `PARSE_ERROR`, `INVALID_REQUEST`, `METHOD_NOT_FOUND`, `INVALID_PARAMS`, `INTERNAL_ERROR`, `MESSAGES`, `RPC_PREFIX`, `JSONRPC_VERSION`; `classify(value)`, `process(text)`, `result_envelope(id, result)`, `error_envelope(code, message = nil, id: nil, data: nil)`, `parse_error`, `invalid_request(id: nil)`, `method_not_found(id)`, `invalid_params(id, data: nil)`, `internal_error(id, data: nil)`, `reply_json(envelope)`; outcome classes `Request` (`id`, `method_name`, `params`), `Notification` (`method_name`, `params`), `InboundResponse` (`well_formed?`, `id`, `result`, `error`), `Invalid` (`code`, `reason`, `id`, `reply`). |
| `AotMCP::Protocol::Payload` | Constants `PROTOCOL_VERSION = "2025-11-25"`, `MAX_TOOL_NAME_LENGTH = 128`, `MAX_CONTENT_BLOCKS = 256`, `MAX_CONTENT_BLOCK_BYTES = 1_048_576`, `MAX_CONTENT_TOTAL_BYTES = 4_194_304`, `LOGGING_LEVELS`, `DEFAULT_LOGGING_LEVEL`; `contract_for(method_name)`; validators/builders `validate_initialize_params`, `build_initialize_result`, `validate_initialize_result`, `validate_initialized_params`, `validate_cancelled_params`, `validate_set_level_params`, `validate_logging_message_params`, `build_logging_message_params`, `validate_progress_params`, `build_progress_params`, `validate_ping_params`, `build_empty_result`, `validate_empty_result`, `validate_list_tools_params`, `build_list_tools_result`, `validate_list_tools_result`, `validate_tool`, `build_tool`, `validate_call_tool_params`, `build_call_tool_result`, `validate_call_tool_result`; outcome classes `MethodContract` (`method_name`, `kind`, `request?`, `notification?`), `UnsupportedMethod` (`method_name`), `InvalidParams` (`path`, `reason`), `InvalidResult` (`path`, `reason`), `Unsupported` (`path`, `reason`); typed payload value classes `Icon`, `Implementation`, `Annotations`, `ToolAnnotations`, `TextContent`, `ImageContent`, `AudioContent`, `ResourceLink`, `TextResourceContents`, `BlobResourceContents`, `EmbeddedResource`, `InitializeParams`, `InitializeResult` (`capabilities` exactly tools or tools+logging), `InitializedParams`, `CancelledParams`, `SetLevelParams` (`level`, `meta`, `to_h`), `LoggingMessageParams` (`level`, `logger`, `data`, `meta`, `to_h`), `ProgressParams` (`progress_token`, `progress`, `total`, `message`, `meta`, `to_h`), `PingParams`, `EmptyResult`, `ListToolsParams`, `ListToolsResult`, `ToolMetadata`, `CallToolParams`, `CallToolResult` with documented readers and `to_h`. Additive builder keywords: `build_list_tools_result(tools: nil, next_cursor: nil, meta: nil)` and `build_initialize_result(server_info: nil, instructions: nil, meta: nil, logging: false)`. Direct construction of these value/outcome classes is internal unless documented as a builder input; use validators/builders. |
| `AotMCP::Protocol::Boundary` | Constants `ARGUMENT_ERROR_PREFIX`, `HANDLER_ERROR_TEXT`, `DEADLINE_ERROR_TEXT = "Tool execution deadline exceeded"`, `SILENCE_NOTIFICATION`, `SILENCE_INBOUND_RESPONSE`; `handle_text(text, surface)`, `handle_value(value, surface)`, `handle_classified(classified, surface)`; outcome classes `Reply` (`envelope`, `json`, `error?`) and `Silence` (`reason`); `Handler` (subclass and implement `invoke(name, arguments)`; default raises `HandlerContractError`); `HandlerContractError < StandardError`; `Surface.new(server_info:, tools:, handler:, instructions: nil, logging: false, page_size: 256)` with readers `server_info`, `instructions`, `tools`, `handler` (eagerly validates tool declarations, unique names, metadata, handler class, boolean logging option and `page_size` `1..256`; opt-in logging advertises/logs capability and validates direct `logging/setLevel` statelessly while per-connection level state stays in `Session::Lifecycle`; page_size drives bounded `tools/list` pagination). |
| `AotMCP::Schema::Definition` | Constant `DIALECT = "https://json-schema.org/draft/2020-12/schema"`, bounds `MAX_DEPTH = 64`, `MAX_SUBSCHEMAS = 10_000`, `MAX_JSON_DEPTH = 256`, `MAX_JSON_VALUES = 100_000`; `declare(value)`, `declare_tool_root(value)`; outcomes `Accepted` (`schema`), `Invalid` (`path`, `reason`), `Unsupported` (`path`, `reason`). |
| `AotMCP::Schema::Validator` | Constants `MAX_EVALUATION_DEPTH = 64`, `MAX_INSTANCE_DEPTH = 100`, `MAX_WORK = 5_000`, `MAX_ERRORS = 100`; `validate(declaration, instance)`, `validate_tool(declaration, instance)`; outcomes `Valid`, `Invalid` (`errors`), `Error` (`instance_path`, `schema_path`, `keyword`, `reason`), `InvalidDefinition` (`path`, `reason`, `kind`), `BudgetExceeded` (`unit`, `limit`, `path`, `reason`). |

## Public errors

Expected protocol failures are **returned as typed outcomes or wire
replies**, not raised as exceptions. Exceptions are reserved for
programmer/configuration errors, local I/O failures at the transport
boundary, and explicit registry rejection:

| Exception class | Raised by | Meaning |
| --- | --- | --- |
| `ArgumentError` | `Server.new` (invalid metadata/options: `page_size`, `logging`, `execution`, `handler_deadline`) / `#serve_stdio`; `ToolDispatch.new`; `Lifecycle` transitions with a non-`Envelope` outcome or invalid `set_log_level` level; `RequestTracker` transitions with the wrong outcome class or a non-String/Integer progress token; `Boundary::Surface.new`; `Envelope`/`JSONCodec` builders given invalid arguments; `HandlerContext#progress` invalid/non-finite/non-increasing arguments or an over-bound notification; `HandlerContext#log` invalid level/logger/data or an over-bound notification. | Misconfiguration or programmer error, not a wire condition. Invalid options fail eagerly before any input is read; invalid progress/log arguments are raised before any write; if uncaught in a handler the ordinary D-7 sanitized in-band tool error mapping applies. |
| `AotMCP::ToolRegistry::SealedError` | `register` after `seal` | Registry is sealed. |
| `AotMCP::ToolRegistry::DuplicateNameError` | `register` with an existing name | Tool names are unique per registry. |
| `AotMCP::ToolRegistry::InvalidDeclarationError` | `register` with malformed metadata/schema | Declaration failed M1 validation; state unchanged. |
| `AotMCP::ToolRegistry::UnsupportedDeclarationError` | `register` with valid but unsupported metadata/schema feature | Explicit subset rejection; state unchanged. |
| `AotMCP::ToolRegistry::InvalidHandlerError` | `register` with an object lacking the public `call(arguments)` or exact context-aware `call(arguments, context)` contract | Handler contract rejected; state unchanged. |
| `AotMCP::ToolRegistry::LimitExceededError` | `register`/`seal` exceeding 256 tools or 1 MiB `tools/list` | Bounded registry/list limit; state unchanged. |
| `AotMCP::ToolRegistry::InvalidCursorError` | `#list_result` with an invalid/empty/forged/foreign/wrong-page-size `cursor` | Cursor rejected before page selection; state unchanged; server/dispatch maps to `-32602`. |
| `AotMCP::Protocol::CodecError` | `Protocol::JSONCodec.decode` / `encode` and builders that eagerly encode | Malformed/unencodable JSON value; diagnostic message is not wire text. |
| `AotMCP::Protocol::Boundary::HandlerContractError` | default `Boundary::Handler#invoke`; internal adapter miss | Unimplemented/missing boundary handler; mapped in-band by the boundary when invoked through a reply path. |
| `AotMCP::Transport::Stdio::InvalidOutput` / `WriteFailure` | direct `Transport::Stdio#write_message` | Invalid/oversized/unencodable outgoing message or I/O failure. `Server#serve_stdio` catches these and returns `1`. |

All `ToolRegistry::*Error` classes above are subclasses of
`AotMCP::ToolRegistry::Error`; rescue `Error` to handle any registry
rejection. `Transport::Stdio::InvalidOutput` and `WriteFailure` are
subclasses of `Transport::Stdio::Error`. `Boundary::NonJsonValue` is
internal.

## Ownership and mutation guarantees

| Value | Ownership / mutation behavior |
| --- | --- |
| Registered tool metadata | Registry stores a deep canonical frozen `Payload::ToolMetadata` isolated from the caller's Hash at every depth (`inputSchema`, `outputSchema`, annotations, icons, `_meta`). Mutating the original Hash after `register` changes nothing; mutating the returned object raises `FrozenError`. |
| `ToolRegistry#list` / `#names` | Frozen Arrays; elements are canonical frozen metadata/name Strings. |
| Handler arguments | Deeply frozen module-owned copy per invocation; absent arguments become a fresh frozen `{}`. A handler cannot mutate the caller's frame or a previous call's arguments. |
| Handler context | Server-owned per request; `request_id`/`progress_token` are frozen owned copies retained after close; `#progress` and `#log` validate and emit without retaining caller data (log `data` is deeply copied/frozen) and are serialized with handler-scope closure and terminal commit per request. Handlers must treat it as read-only and must not retain it for use after `call` returns (the handler emission scope closes at `call` return/raise, so a retained context returns `false`/writes nothing). |
| Handler result | Validated and copied into a frozen reply/result boundary before serialization; retaining and mutating a returned Hash after `call` cannot change a built reply. Invalid results are never serialized. |
| `Server` configuration | `server_info`/`instructions` are validated eagerly and used to build the initialize result; invalid metadata fails at construction. Treat configuration as immutable after construction. |
| Session/request state | `Lifecycle` and `RequestTracker` own frozen copies of client info/capabilities, IDs, method names and progress tokens; caller mutation of request params/IDs cannot change tracked state. `close` clears per-connection state and is terminal for that instance; a new `serve_stdio` call builds fresh state. |
| Schema declarations / instances | `Definition::Accepted#schema` is a deep-frozen owned copy; `Validator` never mutates the declaration or instance and evaluates a module-owned canonical copy. |
| Boundary `Reply` / `Silence` / payload outcomes | Frozen objects; a `Reply` envelope is a deep-frozen copy that always re-serializes through `#json`. |
| Streams | Consumer-supplied `input`/`output` remain consumer-owned; the transport copies/bounds outgoing messages and never retains unbounded input. |

## Internal surface (not supported)

Everything not listed under "Supported public surface" is internal,
including but not limited to:

- `AotMCP::Server#registry` and all private methods of every class;
- `AotMCP::ToolRegistry#handler_for`, `#context_aware_handler?` and
  private helpers;
- `AotMCP::HandlerContext` construction/internal coordination methods;
- `AotMCP::Server::MAX_HANDLER_SLOTS`, `Server::MAX_ACTIVE_REQUESTS`,
  `Server::MAX_OUTBOUND_QUEUE` and bounded-loop internals;
- `AotMCP::ToolDispatch#registry`, `#surface`, `#handler_adapter`,
  `#handle_classified_with_context`, `#handle_control_classified`,
  and `ToolDispatch::HandlerAdapter` / context plumbing;
- `AotMCP::Protocol::ListPagination` (internal pagination codec/page
  selection/fingerprint helpers; `ToolRegistry#list_result`/options and
  `InvalidCursorError` are the documented surface);
- `AotMCP::Transport::Stdio#pending_bytesize` and private framing
  helpers;
- `AotMCP::Session::RequestTracker::ActiveRequest#with_cancellation_requested`,
  bounded internal request tracking/accounting helpers
  (`Session::BoundedRequestTracker`, internal server/bounded modules)
  and direct construction of outcome classes;
- `AotMCP::Protocol::Boundary.isolate_json`,
  `Boundary::NonJsonValue`, `Boundary::Surface#tool_named`,
  `Boundary::Surface#tool_names`, `Boundary::Surface#logging`,
  `Boundary.handle_classified_with_execution`, and private boundary
  helpers;
- `AotMCP::Protocol::Payload`/`Schema::Definition`/`Schema::Validator`
  private helpers and unlisted constants (keyword/member lists, `TYPES`,
  `Run`, `KEYWORD_ORDER`, logging data depth/value internals, etc.);
- `experiments/**` (including the historical M0 slice), `probes/**`,
  `test/**`, `tools/**` verification harness, historical
  `docs/results/**`, compiler workarounds and harness-only dependencies
  (Ruby SDK, MCP Inspector, `json_schemer`, Spinel toolchain/libprism/
  RBS). They are evidence/tooling, not product API.

## v0.2.0 public surface addition (reviewed #114; implemented #115–#119; reconciled #120)

The v0.x public surface above remains frozen and valid. The reviewed
v0.2.0 public API, protocol and compatibility contract is
[ADR 0012](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0012-v020-public-api-protocol-contract.md)
(issue #114). All v0.2.0 implementation issues — #115 (bounded
`tools/list` pagination), #116 (five content block types and bounds),
#117 (additive context-aware handler signature, `AotMCP::HandlerContext`
`request_id`/`progress_token`/`progress` foundation, progress payload
validator/builder and outbound `notifications/progress`), #118
(cooperative cancellation, handler deadline and opt-in bounded
execution) and #119 (opt-in 2025-11-25 logging) — are implemented and
reconciled into this reference by issue #120. The additive, opt-in
contract scope is:

- optional `AotMCP::HandlerContext` as the second argument of an
  exact-arity context-aware `call(arguments, context)` handler (legacy
  `call(arguments)` handlers keep working unchanged);
- optional `Server.new` keywords `page_size: 256`, `logging: false`,
  `execution: :sync` and `handler_deadline: nil` (defaults preserve the
  v0.1.x synchronous, tools-only, single-page, no-deadline behavior);
  `execution: :bounded` is opt-in per ADR 0009;
- bounded `tools/list` pagination (opaque stateless cursor; invalid
  cursor `-32602`; default page size 256 stays single-page for every
  legal registry; implemented in #115, exact additive surface below);
- five result content block types (`text`, `image`, `audio`,
  `resource_link`, embedded `resource` text/blob) with explicit shape
  validation and bounds (invalid/unknown/unsupported/over-bound ->
  sanitized `-32603`), without adding a `resources` capability in
  v0.2.0 (implemented by issue #116; `MAX_CONTENT_BLOCKS = 256`,
  `MAX_CONTENT_BLOCK_BYTES = 1_048_576`, `MAX_CONTENT_TOTAL_BYTES =
  4_194_304`; text blocks/content are bounded too, tightening v0.1
  oversized text results to `-32603`);
- outbound `notifications/progress` for active request tokens with
  strictly increasing values before the terminal reply;
- cooperative cancellation/deadline context semantics (no preemptive
  killing; deadline terminal outcome fixed; cancellation suppression
  only in opt-in bounded mode) and prompt ping/control interleaving in
  opt-in bounded mode;
- opt-in 2025-11-25 logging (`logging: true` adds the `logging`
  capability to initialize results, serves `logging/setLevel` with a
  per-connection level defaulting to `"info"`, and emits filtered
  `notifications/message` via `HandlerContext#log`; disabled default
  keeps initialize capabilities exactly `{"tools":{}}` and
  `logging/setLevel` as `-32601`).

Exact signatures, error mappings, bounds, unsupported/limits, spec
references, required tests/evidence and release-note migration notes are
in ADR 0012 and the
[v0.2.0 release notes](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/release-notes/v0.2.0.md)
(notably invalid-cursor rejection, content-bound tightening for
oversized text, opt-in logging capability, opt-in deadline and opt-in
bounded execution behavior). The schema keyword subset stays the
v0.1/M1 subset in v0.2.0: ADR 0011's bounded non-regexp expansion is
**not implemented** and is maintainer-deferred beyond v0.2.0 to v0.3.0
or later (including `pattern`/`patternProperties` NO-GO/Unsupported;
`format` assertion semantics unsupported). Issue #120 reconciled this
reference, README/limits, CHANGELOG/release-note draft, ADR
0006/0011/0012 review records and the verification evidence package; the
2027-01-02 maintainer decision approves the product specification and
remaining limitations (not a release candidate, tag or publication).
This section changes no frozen v0.x entry beyond the reviewed additive/
opt-in/migration-noted behavior.

### Implemented additive surface: `tools/list` pagination (issue #115)

The following additions from ADR 0012 are implemented and documented
here as the v0.2.0 pagination surface; all frozen v0.x entries above
remain valid:

- `Server.new(server_info:, instructions: nil, page_size: 256, logging: false, execution: :sync, handler_deadline: nil)`:
  `page_size` optional keyword must be an exact Integer in `1..256`;
  invalid values raise `ArgumentError` eagerly before serving. Default
  `256` preserves the single-page v0.1.x output (logging/deadline/
  bounded options are documented above and below).
- `ToolRegistry#list_result(cursor: nil, page_size: MAX_TOOLS)`: no-arg
  calls still return the validated single-page `Payload::ListToolsResult`
  without `nextCursor`. With a smaller page size or server-issued cursor
  it returns the validated page with `next_cursor` only when later tools
  exist. Invalid cursor raises `ToolRegistry::InvalidCursorError
  < ToolRegistry::Error` before page selection; invalid `page_size`
  raises `ArgumentError`; registry state is unchanged.
- `ToolDispatch.new(registry:, server_info:, instructions: nil, page_size: 256, logging: false)`
  and `Boundary::Surface.new(server_info:, tools:, handler:, instructions: nil, logging: false, page_size: 256)`:
  optional `page_size`/`logging` keywords with the same
  validation/meaning. `Boundary.handle_*`/`ToolDispatch#handle_classified`
  map invalid cursors to JSON-RPC `-32602` with the exact ID, no `data`
  and no handler invocation; `null`/non-string cursors remain M1 `-32602`
  params errors.
- `Protocol::Payload.build_list_tools_result(tools: nil, next_cursor: nil, meta: nil)`:
  additive `next_cursor` keyword; default `nil` preserves the existing
  keyword calls and result shape.

Page selection uses stable insertion order and at most `page_size`
tools per page; cursors are opaque deterministic non-empty
US-ASCII/UTF-8 strings (no LF/whitespace, <=256 bytes) carrying offset,
page size, registry fingerprint and integrity check, with no server/
connection-side history, ledger or stored pagination state. Repeated
use is idempotent; cursors from another registry/page size, malformed/
tampered/truncated/empty/forged values and misaligned/out-of-range
offsets are rejected. `MAX_TOOLS = 256` and `MAX_LIST_BYTES = 1_048_576`
remain enforced for the validated result and each page result without
truncation or partial emission; a cursor never mutates/injects/reorders
tools or invokes handlers.

**Migration:** v0.1.x ignored arbitrary string cursors; v0.2.0 rejects
invalid/empty/forged cursors with `-32602` even at the default page
size. Clients must omit `cursor` for the first page and replay only
server-issued cursors; default `page_size: 256` keeps every legal
registry single-page without `nextCursor`. Pagination for
resources/prompts, client iteration loops, caching hints and
`list_changed` remain out of scope. Tests and evidence:
[test/pagination/list_pagination_test.rb](https://github.com/ttbc-dev/aot_mcp/blob/main/test/pagination/list_pagination_test.rb)
and
[results/2027-01-01-v020-d-tools-list-pagination.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-d-tools-list-pagination.md).

### Implemented additive surface: content block types and bounds (issue #116)

`CallToolResult.content` accepts 0..`MAX_CONTENT_BLOCKS` (256) blocks of
the five 2025-11-25 types (`text`, `image`, `audio`, `resource_link`,
embedded `resource` text/blob) with explicit exact-member/base64/
annotations/`_meta` validation and per-block/array bounds (1 MiB per
block, 4 MiB content array; whole reply 8 MiB). New public value classes
are `Payload::{ImageContent, AudioContent, ResourceLink,
TextResourceContents, BlobResourceContents, EmbeddedResource}`; new
constants are `Payload::{MAX_CONTENT_BLOCKS, MAX_CONTENT_BLOCK_BYTES,
MAX_CONTENT_TOTAL_BYTES}`. Invalid/unknown/unsupported/over-bound results
map to sanitized `-32603` and are never partially serialized; no
resources capability/endpoints, image/audio decoding, MIME sniffing,
URI validation/fetching or `structuredContent` widening are added.
**Migration:** the bounds also apply to text content, so v0.1 oversized
text results over 1 MiB/block or 4 MiB/content now fail closed `-32603`.
Evidence:
[results/2027-01-01-v020-e-content-blocks.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-e-content-blocks.md).

### Implemented additive surface: logging utility (issue #119)

The opt-in logging surface is documented in "2025-11-25 logging utility"
above: `Server.new(logging: false|true)`,
`ToolDispatch.new(logging:)`, `Boundary::Surface.new(logging:)`,
`Session::Lifecycle.new(logging:)`, `#log_level`, `#set_log_level`,
`HandlerContext#log`, `Payload::SetLevelParams`,
`Payload::LoggingMessageParams`, `validate_set_level_params`,
`validate_logging_message_params`,
`build_logging_message_params(level:, data:, logger: nil, meta: nil)`,
`Payload::LOGGING_LEVELS`, `Payload::DEFAULT_LOGGING_LEVEL`, and
`Payload.build_initialize_result(logging:)`. **Migration:** default
`logging: false` keeps capabilities exactly `{"tools"=>{}}` and
`logging/setLevel` `-32601`; enabling logging changes capabilities to
`{"tools"=>{},"logging"=>{}}` and per-connection level defaults to
`"info"` reset on close/new connection. No automatic secret redaction,
persistence, structured backend/OTel dependency or 2026-07-28
per-request logLevel mapping is added.
Evidence:
[results/2027-01-01-v020-h-logging.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-h-logging.md).

### Implemented additive surface: cancellation, deadline and bounded execution (issue #118)

- `Server.new(..., execution: :sync | :bounded, handler_deadline:
  nil | positive_finite_seconds)`: `execution: :sync` is the default and
  preserves v0.1.x timing/limits; `:bounded` is explicit opt-in.
  `handler_deadline` is `nil` or a positive finite Integer/Float number
  of seconds; invalid option values raise `ArgumentError` eagerly.
- `AotMCP::HandlerContext#cancelled?`, `#deadline_at`,
  `#deadline_exceeded?`: cooperative monotonic cancellation/deadline
  context per ADR 0012. `deadline_at` is fixed as `Float` when an active
  `tools/call` request starts (`nil` when unconfigured/non-tools-call/
  detached); the handler polls `deadline_exceeded?`; no timer/thread
  injection or preemption exists. `cancelled?` becomes `true` on a
  matching active non-initialize cancellation observed in `:bounded` mode
  or on connection closing/fatal I/O while the request is active, is
  monotonic and retained; `:sync` cannot read client cancellation during
  work.
- `Protocol::Boundary::DEADLINE_ERROR_TEXT = "Tool execution deadline
  exceeded"`: fixed sanitized in-band deadline result (`result`,
  `isError: true`, content `[{"type":"text","text":"Tool execution
  deadline exceeded"}]`, exact request ID, no `structuredContent`,
  `_meta` or `data`). The deadline gate applies only after params
  validation, tool lookup and schema validation succeed and at terminal
  writer commit; cancellation observed before commit suppresses the reply
  (cancellation precedence); pre-handler protocol/validation error
  channels and handler results committed before expiry are never
  replaced. A blocked handler is never force-killed.
- `:bounded` execution (opt-in): one reader, one single writer over a
  bounded 64-entry outbound queue, one handler worker slot, at most two
  active requests (one handler plus one control; prompt `ping`/
  `tools/list`/`initialize`/`logging/setLevel` control while work runs),
  no pending handler queue/per-request threads. A second concurrent
  `tools/call` is rejected `-32600` with exact ID without altering active
  work; duplicate pending/active IDs remain `-32600`; progress-token
  collision among active requests rejects `-32602` without replacing the
  existing token; no lifetime completed-ID history is retained. Exact
  type-sensitive `notifications/cancelled` validation/matching is
  unchanged. Cancellation observed before terminal writer commit
  suppresses that request's reply (zero bytes, progress/log already
  committed stand); after commit the reply stands. EOF/fatal read/write
  failure during work marks the active context cancelled/inert, suppresses
  its terminal reply, joins the cooperative handler and writer threads,
  clears session state and returns `0` (clean EOF) or `1` (fatal I/O/write
  failure; no retry after failed/partial write). Write failures wake
  blocked emitters. No `Timeout`/`Thread#raise`/`Thread#kill` product
  preemption is used. `initialize` still commits only after its reply is
  written+flushed.
- **Migration:** default `:sync` is unchanged (no migration required).
  Only opting into `execution: :bounded` changes observable timing:
  prompt control/ping while work runs, cancellation observation and
  reply suppression, EOF-during-work cooperative cancellation, and
  second concurrent `tools/call` rejected `-32600`. A blocked handler
  that ignores `cancelled?` can delay `serve_stdio` return. Deadline
  expiry is opt-in via non-nil `handler_deadline`. Required native target
  #111 probe evidence, #118 checks/tests and bounded-resource
  measurements are recorded in
  [results/2027-01-01-v020-g-cancellation-deadlines.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-g-cancellation-deadlines.md).
  Integration evidence is in
  [results/2027-01-01-v020-j-integration.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2027-01-01-v020-j-integration.md).

## Verification and references

- Authored public API contract test (product test set; compiled and run
  natively by the pinned Spinel gate):
  [test/api/public_api_test.rb](https://github.com/ttbc-dev/aot_mcp/blob/main/test/api/public_api_test.rb).
- CRuby ordinary-consumption check (`--disable-gems`, external process,
  static loading policy):
  [test/cruby_only/public_api_consumption_test.rb](https://github.com/ttbc-dev/aot_mcp/blob/main/test/cruby_only/public_api_consumption_test.rb).
- Release/evidence context and the reviewed freeze decision:
  [ADR 0006](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0006-v0x-public-consumer-api-freeze.md),
  [ADR 0012](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/decisions/0012-v020-public-api-protocol-contract.md) (v0.2.0 reviewed additive contract),
  [m4-release-contract.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/m4-release-contract.md),
  [results/2026-12-24-m4-b-api-freeze.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/results/2026-12-24-m4-b-api-freeze.md).
- Behavior notes for each module remain in
  [protocol-core.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/protocol-core.md),
  [protocol-boundary.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/protocol-boundary.md),
  [protocol-payloads.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/protocol-payloads.md),
  [server-contract.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/server-contract.md),
  [server-composition.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/server-composition.md),
  [session-lifecycle.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/session-lifecycle.md),
  [session-request-accounting.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/session-request-accounting.md) and
  [tool-dispatch.md](https://github.com/ttbc-dev/aot_mcp/blob/main/docs/tool-dispatch.md). Where an older implementation
  note describes a helper now classified internal, this reference and
  ADR 0006 govern the public contract.
