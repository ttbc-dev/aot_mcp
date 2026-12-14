# Experiment result: M0-D — static tool registration and dispatch

Status: **PASS** on CRuby 3.3.6 (all 24 probe cells byte-identical to
the authored golden via `tools/check.rb`); **PASS** on the pinned Spinel
`355f03cb` (tag 2026.11.29) — same source compiles natively and output
is byte-identical. No divergences observed.

Issue: #5 — M0-D: Static tool registration and dispatch. Hypothesis H4:
tool registration, metadata (name/description/inputSchema as explicit
data), dispatch, argument passing, and error propagation work under
Spinel without eval, `method_missing`, dynamic class generation, or
reflection — and a consumer can add a tool by writing only a new Ruby
class.

## Reproduction

- Date, host: 2026-12-14, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby 3.3.6 (`mise`), Spinel `355f03cb` at
  `~/.local/spinel-2026.11.29/bin/spinel` (installed by issue #2; the
  ambient `~/.local/bin/spinel` remains `b3719ce6`, so `SPINEL=` is
  always passed explicitly).
- Protocol rules: MCP spec 2025-11-25 at pin `f440e1ea` — an unknown
  `tools/call` name is a protocol-level error (`Invalid params`,
  -32602, matching the official SDKs' mapping); a tool execution
  failure is reported in-band as a result object with `isError: true`
  and text content — never a protocol error.
- Probe sources: [probes/registration.rb](../../probes/registration.rb)
  (24 cells) plus the consumer-extension fixture
  [probes/support/shout_tool.rb](../../probes/support/shout_tool.rb),
  loaded by literal `require_relative`. `probes/registration.rb` is
  already in the `make native-probes` list; the support file sits under
  `probes/` but below the `probes/*.rb` glob, so `tools/check.rb`
  syntax-checks it without running it as a probe.
- Golden file [probes/registration.out](../../probes/registration.out)
  authored from the cell expectations and checked against the CRuby
  3.3.6 oracle; never regenerated from current output.
- Exact commands:

```sh
export PATH="$HOME/.local/share/mise/installs/ruby/3.3.6/bin:$PATH"
ruby tools/check.rb                                   # CRuby gate
make native-probes SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
make native-smoke  SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
```

## Observations

Gate-level:

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `ruby tools/check.rb` (CRuby 3.3.6) | all green | all green incl. `probe registration` and `syntax probes/support/shout_tool.rb` | PASS | [check.txt](2026-12-14-static-dispatch/check.txt) |
| `make native-probes` (Spinel `355f03cb`) | all probes byte-match goldens | `json_parity_probe`, `messages_probe`, `json`, `registration`, `exceptions`, `streams`: all PASS | PASS | [native-probes.txt](2026-12-14-static-dispatch/native-probes.txt), [registration.compile.log](2026-12-14-static-dispatch/registration.compile.log), [registration.run.log](2026-12-14-static-dispatch/registration.run.log) |
| `make native-smoke` | `smoke: PASS` | `smoke: PASS` | PASS | [native-smoke.txt](2026-12-14-static-dispatch/native-smoke.txt) |
| Linux x86-64 | out of scope | — | NOT RUN | M0-F owns the second platform |

### Matrix cells — `registration` (24 cells)

Every cell is one labeled line of deterministic output; both runtimes
match the authored golden byte-for-byte.

| Cell | What it pins | CRuby 3.3.6 | Spinel 355f03cb |
| --- | --- | --- | --- |
| `sealed_initial` | registry starts unsealed | PASS | PASS |
| `names_after_two` | register stores two handlers' metadata | PASS | PASS |
| `sealed_after` | `seal!` flips the registry immutable | PASS | PASS |
| `names_final` | third (consumer) tool registered pre-seal | PASS | PASS |
| `lookup_hit` / `lookup_miss` | name lookup found/miss | PASS | PASS |
| `list_wire` | name + description + inputSchema serialize as plain data (tools/list shape) | PASS | PASS |
| `register_after_seal` | post-seal `register` raises `RegistrySealedError` (literal-class rescue) | PASS | PASS |
| `names_unchanged` | rejected post-seal register leaves the tool set unchanged | PASS | PASS |
| `call_echo` | object arguments `{text}` dispatched to handler | PASS | PASS |
| `call_echo_extra` | extra object keys tolerated (no schema validation at dispatch — M1 scope) | PASS | PASS |
| `call_sum` | top-level array arguments dispatched | PASS | PASS |
| `call_sum_empty` | empty array arguments | PASS | PASS |
| `call_sum_float` | float array arguments; `4.0` string form identical | PASS | PASS |
| `call_shout` | scalar string arguments dispatched to the consumer tool | PASS | PASS |
| `err_echo_scalar` | integer argument → handler `ArgumentError` → `isError` result | PASS | PASS |
| `err_echo_null` | null argument → `isError` result | PASS | PASS |
| `err_echo_int_text` | wrong field type → `isError` result | PASS | PASS |
| `err_sum_object` | object passed to an array-expecting handler → `isError` | PASS | PASS |
| `err_sum_mixed` | non-number element → `isError` | PASS | PASS |
| `err_shout_null` | null passed to string-expecting consumer handler → `isError` | PASS | PASS |
| `err_shout_long` | `RangeError` through the same `rescue StandardError` → `isError` | PASS | PASS |
| `err_unknown` | unregistered name → `{"error":{"code":-32602}}` protocol error | PASS | PASS |
| `err_unknown_empty` | empty-string name → `{"error":{"code":-32602}}` | PASS | PASS |

### Consumer extension demonstration

"Adding a third consumer-defined tool requires only a new class" is
demonstrated, not asserted: `probes/support/shout_tool.rb` contains
exactly one `class ShoutTool` with the fixed `call(arguments)`
signature — no registration, dispatch, or schema code. The consumer
side in `probes/registration.rb` adds one `require_relative` and one
`registry.register("shout", …, ShoutTool.new)` call; `call_shout` and
`err_shout_*` cells then exercise it through the same dispatch path as
the built-in tools.

### Source adaptations required

None. The natural shape — a `Hash` per entry inside an `Array`, a
polymorphic `tool["handler"].call(arguments)` site, `require_relative`
for the consumer file — compiled and ran correctly under the pinned
Spinel with zero workarounds. The only discipline carried over is the
already-recorded output rules: `JSON.generate` for wire bytes (D01),
literal-class `rescue` operands, program-supplied literal exception
messages in deterministic output.

## Divergences

None observed. In particular:

- The heterogeneous handler array (`Array` of `Hash`es holding
  `EchoTool`/`SumTool`/`ShoutTool` instances behind one polymorphic
  `call` site) dispatched correctly on the pin. Class-polymorphism
  caveat recorded: this shape is still a known Spinel sharp edge —
  whole-program specialization over an open set of handler classes is
  not proven by three classes, and the R01-style mis-dispatch window
  (implicit-caller methods defined after class-body `Struct.new`)
  remains a constraint on *where* dispatch methods may live. If a
  future registry keeps its dispatch in an implicit-caller path or
  interleaves `Struct.new`, re-verify against
  `experiments/toolchain/set_select_*.rb`-style repros before trusting
  it. Under the explicit, lexically-ordered shape probed here, no
  workaround was needed.
- `e.message` stays program-supplied only because every raise in the
  probe uses a literal message; runtime-chosen messages (e.g.
  `NoMethodError` text from a handler that lacks `call`) are not
  covered and may differ between runtimes — a registry that wants
  byte-deterministic error text must keep raising literal messages.

## Compatibility and maintenance cost

- No new source constraints beyond the recorded D01 / literal-rescue /
  no-metaprogramming rules already in `AGENTS.md`.
- `probes/support/` is a new convention: files below `probes/*.rb` that
  are compiled into probes via `require_relative` but never run as
  probes themselves (syntax-checked by `tools/check.rb`, ignored by
  `check_probes` and the `native-probes` loop).
- Open polymorphism risk is bounded: dispatch specialisation covers the
  classes present at compile time — since Spinel is whole-program, a
  consumer's tool classes are all visible at compile time, so closed-
  world dispatch over `call` is the expected model.

## Bounded conclusion

- **Verdict: static dispatch proven** — no workaround required on the
  pinned toolchain.
- Proven on both runtimes: explicit registration of name + description
  + JSON Schema object + handler instance; seal-then-immutable
  registration phase with late-registration rejection; dispatch to
  `call(arguments)` over object/array/scalar/null parsed-JSON
  arguments; handler raise → in-band `isError: true` result across two
  exception classes; unknown name → `-32602` protocol-level error;
  consumer tool addition via one new class file with zero library
  edits; metadata serialization as plain data.
- Not verified here: wire serving (M0-E), schema-validation semantics
  (M1), dispatch over handler sets not visible at compile time,
  handler-side state or concurrency, Linux x86-64 (M0-F), runtime-
  chosen exception message parity.
- Next: M0-E (issue #6) can compose this registry shape with the M0-C
  stdio framing for the vertical slice.
