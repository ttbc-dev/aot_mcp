# vertical-slice (M0-E, issue #6)

The smallest real MCP server over stdio, composing the verified M0-B
(message shapes), M0-C (bounded LF framing), and M0-D (static
registration/dispatch) results. Explicitly **not** the public API — a
validation artifact under `experiments/`.

Layout:

- `mcp_slice_server.rb` — the program under test. One source, two
  runtimes: interpreted by CRuby and compiled by the pinned Spinel build
  (`docs/pins/toolchain.json`). Constrained Ruby only (see AGENTS.md).
- `slice_driver.rb` — the protocol battery. CRuby-only harness (`Open3` +
  `IO.select`); spawns one fresh server per case and deadline-asserts
  every expectation.
- `sdk_client_smoke.rb` — the real-client smoke. Drives the server with
  the official ruby-sdk client (`MCP::Client` over `MCP::Client::Stdio`)
  in legacy 2025-11-25 mode; `connect` + `tools` + `call_tool`.
- `run.sh` — compiles the server natively, runs the battery on both
  runtimes, then the SDK smoke when `MCP_SDK_LIB` is set.

## Protocol surface (MCP 2025-11-25 only)

| Message | Behavior |
| --- | --- |
| `initialize` | `{protocolVersion:"2025-11-25", capabilities:{tools:{}}, serverInfo}`; params must be an object with a string `protocolVersion` else `-32602`; a second `initialize` → `-32600` |
| `notifications/initialized` | silence (notification) |
| `tools/list` | `{tools:[echo]}` — one tool, no pagination, params ignored |
| `tools/call` | object params + string `name` else `-32602`; unknown name → `-32602`; absent `arguments` → `{}`; handler raise → in-band `isError:true` result |
| other request method | `-32601` (incl. `notifications/*` sent with an id) |
| any notification | silence, always |
| client-sent response | logged to stderr, silent |
| unparseable frame | `-32700`, id `null` |
| invalid request shape | `-32600`, id echoed when a valid string\|integer id was readable, else `null` |

Frame bounds reuse the M0-C policy: LF-only terminator (a trailing CR is
payload → parse error), `MAX_FRAME_BYTES = 1 MiB` enforced while
accumulating (one `-32600` reply then discard-until-LF/EOF resync),
`READ_CHUNK = 4,096`, blank lines ignored, invalid UTF-8 → parse error,
unterminated tail discarded at EOF. Unlike the M0-C probe, EOF emits no
summary frame — stdout carries only valid MCP messages.

Documented decisions (spec leaves open — carried into the results doc):

- No pre-initialize request gating (client-side SHOULD NOT; no defined
  error; ruby-sdk server serves regardless).
- Batch: a JSON array frame is `-32600` — 2025-11-25 stdio carries
  individual messages only.
- `initialize` validates `params` object + string `protocolVersion`;
  `capabilities`/`clientInfo` contents are tolerated.
- Version negotiation: only `2025-11-25` is supported, so it is always
  the answer.

## Case matrix

`handshake`, `initialize_bad_params`, `initialize_twice`, `tools_list`,
`tools_call` (incl. UTF-8), `tools_call_handler_error`, `unknown_method`,
`unknown_tool`, `invalid_params`, `malformed_json` (non-JSON, truncated,
invalid UTF-8, CRLF), `invalid_request` (scalar, array, bad/absent
jsonrpc, float/null id, no method), `notification_silence`,
`pre_init_serving` (documents the no-gating decision),
`client_response_ignored`, `id_echo` (string, 2^53+1, 0, negative, empty
string), `pipelined`, `oversize_frame` (complete + unterminated),
`partial_no_reply`, `unterminated_tail`, `eof_shutdown`, `clean_stdout`.

## Running

```sh
# pinned CRuby 3.3.6 on PATH (or RUBY=/path/to/ruby)
PATH="$HOME/.local/share/mise/installs/ruby/3.3.6/bin:$PATH" \
  MCP_SDK_LIB=/path/to/modelcontextprotocol/ruby-sdk/lib \
  experiments/vertical-slice/run.sh <outdir>

# non-default Spinel:
experiments/vertical-slice/run.sh <outdir> /path/to/spinel

# scratch re-run into .tmp/slice-probes/ (same run.sh):
make slice-probes
```

Outputs per runtime: `transcript-<runtime>-<case>.jsonl`,
`summary-<runtime>.json`, `native.compile.log`, plus
`sdk-smoke-<runtime>.json` when `MCP_SDK_LIB` is set. A case FAIL is a
recorded divergence, not a harness failure — the driver exits 2 only when
it cannot evaluate (missing binary, spawn failure); a FAIL smoke exit 1
is also a recorded divergence.
