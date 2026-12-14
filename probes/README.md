# Probes

Seed-level behavior probes shared by the CRuby and Spinel verification
paths — **product verification**: they pin the primitive behaviors
ruby-mcp itself relies on. Each `*.rb` is a self-contained program with
deterministic output; optional `*.in` provides stdin and `*.out` is the
expected stdout. Files under `support/` are consumer-side fixtures
loaded by probes via `require_relative` — not probes themselves: they
sit below the `probes/*.rb` glob, carry no `.out`, and are only
syntax-checked by `tools/check.rb` (never run against a golden).

| Probe | Pins |
| --- | --- |
| `json.rb` | parse/generate, nested values, string vs integer ids, null vs absent, UTF-8, malformed-input error class |
| `json_parity_probe.rb` | full JSON matrix (M0-B): nesting/depth limits, unicode + surrogate pairs, escapes, integer/float range & precision, duplicate keys, malformed-input error classes |
| `messages_probe.rb` | explicit protocol message structures, request/response id shapes per MCP 2025-11-25, null-vs-absent params, error objects, message classification |
| `registration.rb` | static handler registration (name + description + inputSchema + instance), duplicate-name rejection, seal-then-immutable registry (stored metadata detached via deep copy), dispatch to `call(arguments)` with object arguments per MCP 2025-11-25 plus non-object dispatch-strength error cases, handler-raise → isError result, unknown tool → -32602 protocol error, consumer tool added via `support/shout_tool.rb` (class only) |
| `exceptions.rb` | literal-class rescue, custom error classes, ensure ordering |
| `streams.rb` | newline framing, blank/malformed lines, flush, clean EOF exit |

Rules:

- No metaprogramming: these programs must stay compilable under
  whole-program analysis (`make native-probes`).
- Golden files are authored expectations, never regenerated from current
  output.
- Never emit `Hash#inspect` where byte-identical output is required
  (divergence D01); serialize through `JSON.generate`.
- Exception output prints rescued exception class names — the parity
  signal — and never runtime-chosen message text, which legitimately
  differs between runtimes. `exceptions.rb` prints `e.message` only
  because the probe itself raises errors with literal messages: the
  message content there is program-supplied, not runtime-chosen.
- These are primitive probes, not MCP acceptance tests — MCP behavior is
  verified by the M0 issues and lives under `test/`.

The Spinel/CRuby compatibility experiments (`compat_*.rb`) are a
different responsibility — processor-level investigation, not product
behavior — and live under
[../experiments/spinel-compat/](../experiments/spinel-compat/). They run
via `make spinel-compat` / `make spinel-compat-cruby`, never via
`make check` or `make native-probes`.
