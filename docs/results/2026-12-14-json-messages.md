# Experiment result: M0-B — JSON and message representation parity

Status: **PASS** on CRuby 3.3.6 (all 134 matrix cells, `make check`);
**PASS** on the pinned Spinel `355f03cb` (tag 2026.11.29) — all 134
matrix cells byte-identical; divergence D01 (`Hash#inspect` rocket
spacing) is in `experiments/spinel-compat/`, not in the parity cells
(see Divergences).

Issue: #3 — M0-B: JSON and message representation parity. Hypothesis
H2: the JSON semantics an MCP message layer depends on behave
identically on CRuby and the pinned Spinel candidate.

## Reproduction

- Date, host: 2026-12-14, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby 3.3.6 (`mise`), Spinel `355f03cb` at
  `~/.local/spinel-2026.11.29/bin/spinel` (installed by issue #2; the
  ambient `~/.local/bin/spinel` remains `b3719ce6`, so `SPINEL=` is
  always passed explicitly).
- Protocol rules: MCP spec 2025-11-25 at pin `f440e1ea` — request id
  MUST be a non-null string or integer; notifications MUST NOT carry an
  id; responses echo the request's string|integer id; error objects
  carry integer `code`, `message`, optional `data`; an error response
  to an unparseable request MAY use a null id.
- json library context (background evidence, not a scored gate row):
  CRuby `JSON::VERSION` = 2.7.2; the pinned Spinel's `json` package
  does not define `JSON::VERSION` (compile warns, `NameError` if
  reached) — per-runtime transcript:
  [json-version.txt](2026-12-14-json-messages/json-version.txt).
- Probe sources: [probes/json_parity_probe.rb](../../probes/json_parity_probe.rb)
  (75 cells), [probes/messages_probe.rb](../../probes/messages_probe.rb)
  (59 cells). Both match the `probes/*_probe.rb` glob, so
  `make native-probes` picks them up with no Makefile change;
  `tools/check.rb` covers every `probes/*.rb`.
- Golden files authored from spec expectations and the CRuby 3.3.6
  oracle, never regenerated from output; one authoring correction
  (subnormal `5.0e-324` inspect form) was made before first commit.
- Exact commands:

```sh
export PATH="$HOME/.local/share/mise/installs/ruby/3.3.6/bin:$PATH"
ruby tools/check.rb                                   # CRuby gate
make native-probes SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
make native-smoke  SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
make spinel-compat SPINEL=$HOME/.local/spinel-2026.11.29/bin/spinel
make spinel-compat-cruby
```

## Observations

Gate-level:

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `ruby tools/check.rb` (CRuby 3.3.6) | all green | all green incl. both new probes + goldens | PASS | `check` output; golden files |
| `make native-probes` (Spinel `355f03cb`) | all probes byte-match goldens | `json_parity_probe`, `messages_probe`, `json`, `registration`, `exceptions`, `streams`: all PASS | PASS | [native-probes.txt](2026-12-14-json-messages/native-probes.txt), [compile/run logs](2026-12-14-json-messages/) |
| `make native-smoke` | `smoke: PASS` | `smoke: PASS` | PASS | [native-probes.txt](2026-12-14-json-messages/native-probes.txt) run context |
| `make spinel-compat-cruby` | 32/32 goldens reproduced | 32 PASS / 0 FAIL | PASS | [spinel-compat-cruby.txt](2026-12-14-json-messages/spinel-compat-cruby.txt) |
| `make spinel-compat` (Spinel `355f03cb`) | recorded divergences reproduce | 28 PASS / 4 FAIL — `const_missing`, `ractor_noenc`, `requires` (all recorded on `b3719ce6`) plus new `hash_inspect` (D01); target exits 0 — FAIL rows are experiment output, infra faults exit nonzero | PASS | [spinel-compat.txt](2026-12-14-json-messages/spinel-compat.txt), [compat_hash_inspect logs](2026-12-14-json-messages/compat_hash_inspect.run.log) |
| Linux x86-64 | out of scope | — | NOT RUN | M0-F owns the second platform |

### Matrix cells — `json_parity_probe` (parse/generate, unicode, numbers, malformed)

Every cell is one labeled line of deterministic output; both runtimes
must match the authored golden byte-for-byte. All 75 cells: PASS on
CRuby 3.3.6, PASS on Spinel `355f03cb`.

| Cell | CRuby 3.3.6 | Spinel 355f03cb |
| --- | --- | --- |
| `parse_nested` | PASS | PASS |
| `parse_top_int` | PASS | PASS |
| `parse_top_str` | PASS | PASS |
| `parse_top_bool` | PASS | PASS |
| `parse_top_null` | PASS | PASS |
| `parse_top_arr` | PASS | PASS |
| `parse_escape_seq` | PASS | PASS |
| `parse_unicode_escape` | PASS | PASS |
| `parse_surrogate_pair` | PASS | PASS |
| `parse_control_escapes` | PASS | PASS |
| `parse_slash` | PASS | PASS |
| `parse_int_class` | PASS | PASS |
| `parse_float_class` | PASS | PASS |
| `parse_exp_class` | PASS | PASS |
| `parse_i64_max` | PASS | PASS |
| `parse_i64_max_p1` | PASS | PASS |
| `parse_i64_min` | PASS | PASS |
| `parse_i64_min_m1` | PASS | PASS |
| `parse_2pow64` | PASS | PASS |
| `parse_2pow53_p1` | PASS | PASS |
| `parse_bignum` | PASS | PASS |
| `parse_float` | PASS | PASS |
| `parse_float_prec` | PASS | PASS |
| `parse_neg_zero` | PASS | PASS |
| `parse_float_exp` | PASS | PASS |
| `parse_float_max` | PASS | PASS |
| `parse_subnormal` | PASS | PASS |
| `parse_underflow` | PASS | PASS |
| `parse_overflow` | PASS | PASS |
| `parse_neg_overflow` | PASS | PASS |
| `parse_dup_keys` | PASS | PASS |
| `parse_null_present` | PASS | PASS |
| `parse_null_value` | PASS | PASS |
| `parse_absent` | PASS | PASS |
| `malformed_unclosed_obj` | PASS | PASS |
| `malformed_bad_token` | PASS | PASS |
| `malformed_trailing_comma_obj` | PASS | PASS |
| `malformed_trailing_comma_arr` | PASS | PASS |
| `malformed_leading_zero` | PASS | PASS |
| `malformed_plus` | PASS | PASS |
| `malformed_dot` | PASS | PASS |
| `malformed_missing_colon` | PASS | PASS |
| `malformed_unterminated_str` | PASS | PASS |
| `malformed_trailing_garbage` | PASS | PASS |
| `malformed_bare_nan` | PASS | PASS |
| `malformed_bare_inf` | PASS | PASS |
| `malformed_empty` | PASS | PASS |
| `malformed_ws_only` | PASS | PASS |
| `parse_nesting_99` | PASS | PASS |
| `parse_nesting_100` | PASS | PASS |
| `parse_nesting_101` | PASS | PASS |
| `parse_nesting_120` | PASS | PASS |
| `rescue_parsererror_nesting` | PASS | PASS |
| `gen_nested` | PASS | PASS |
| `gen_key_order` | PASS | PASS |
| `gen_escapes` | PASS | PASS |
| `gen_control` | PASS | PASS |
| `gen_del` | PASS | PASS |
| `gen_utf8` | PASS | PASS |
| `gen_int` | PASS | PASS |
| `gen_2pow64` | PASS | PASS |
| `gen_bignum` | PASS | PASS |
| `gen_float` | PASS | PASS |
| `gen_float_int` | PASS | PASS |
| `gen_neg_zero` | PASS | PASS |
| `gen_frac` | PASS | PASS |
| `gen_top_array` | PASS | PASS |
| `gen_top_string` | PASS | PASS |
| `gen_top_null` | PASS | PASS |
| `gen_top_true` | PASS | PASS |
| `gen_sym_keys` | PASS | PASS |
| `gen_infinity` | PASS | PASS |
| `gen_nan` | PASS | PASS |
| `roundtrip_equal` | PASS | PASS |
| `roundtrip_wire` | PASS | PASS |

### Matrix cells — `messages_probe` (message structures, id shapes, null-vs-absent, error objects)

All 59 cells: PASS on CRuby 3.3.6, PASS on Spinel `355f03cb`.
Classification semantics pinned per MCP 2025-11-25: non-null
string/integer id + `method` => `request`; absent id + `method` =>
`notification`; any other request id shape => `invalid:bad-id`;
`result`/`error` + string/integer id => `response`; `error` + null id
=> `response` for an unparseable request; absent or malformed response
id => `invalid:bad-id`; otherwise `invalid:*`.

| Cell | CRuby 3.3.6 | Spinel 355f03cb |
| --- | --- | --- |
| `wire_request_int` | PASS | PASS |
| `wire_request_str` | PASS | PASS |
| `wire_request_2pow53_p1_id` | PASS | PASS |
| `wire_notification` | PASS | PASS |
| `wire_result` | PASS | PASS |
| `wire_result_null` | PASS | PASS |
| `wire_error` | PASS | PASS |
| `wire_error_data` | PASS | PASS |
| `wire_error_null_id` | PASS | PASS |
| `id_int` | PASS | PASS |
| `id_str` | PASS | PASS |
| `id_2pow53_p1` | PASS | PASS |
| `id_null` | PASS | PASS |
| `id_absent` | PASS | PASS |
| `id_float` | PASS | PASS |
| `id_bool` | PASS | PASS |
| `id_arr` | PASS | PASS |
| `id_obj` | PASS | PASS |
| `id_zero` | PASS | PASS |
| `id_neg` | PASS | PASS |
| `id_empty_str` | PASS | PASS |
| `cls_request_int` | PASS | PASS |
| `cls_request_str` | PASS | PASS |
| `cls_request_bigint` | PASS | PASS |
| `cls_id_null` | PASS | PASS |
| `cls_id_float` | PASS | PASS |
| `cls_id_bool` | PASS | PASS |
| `cls_id_arr` | PASS | PASS |
| `cls_id_obj` | PASS | PASS |
| `cls_notification` | PASS | PASS |
| `cls_response_result` | PASS | PASS |
| `cls_response_null_result` | PASS | PASS |
| `cls_response_error` | PASS | PASS |
| `cls_response_str_id` | PASS | PASS |
| `cls_result_absent_id` | PASS | PASS |
| `cls_result_null_id` | PASS | PASS |
| `cls_result_float_id` | PASS | PASS |
| `cls_result_bool_id` | PASS | PASS |
| `cls_result_arr_id` | PASS | PASS |
| `cls_result_obj_id` | PASS | PASS |
| `cls_error_null_id` | PASS | PASS |
| `cls_error_absent_id` | PASS | PASS |
| `cls_error_float_id` | PASS | PASS |
| `cls_no_jsonrpc` | PASS | PASS |
| `cls_wrong_jsonrpc` | PASS | PASS |
| `cls_bare` | PASS | PASS |
| `cls_non_object` | PASS | PASS |
| `params_absent_present` | PASS | PASS |
| `params_null_present` | PASS | PASS |
| `params_null_value` | PASS | PASS |
| `params_empty_value` | PASS | PASS |
| `params_arr_class` | PASS | PASS |
| `err_code_class` | PASS | PASS |
| `err_data_value` | PASS | PASS |
| `err_data_wire` | PASS | PASS |
| `rt_request_wire` | PASS | PASS |
| `rt_request_class` | PASS | PASS |
| `rt_request_rebuilt` | PASS | PASS |
| `rt_response_wire` | PASS | PASS |

## Divergences

**D01 — `Hash#inspect` hash-rocket spacing.** Spinel `355f03cb`
renders `{"k" => 1}` and `{"outer" => {"inner" => 2}}`; CRuby 3.3.6
renders `{"k"=>1}` / `{"outer"=>{"inner"=>2}}` for the same hashes.
Isolated while authoring the M0-B parity probes; the minimal repro is
`compat_hash_inspect.rb`.

- Minimal repro:
  [experiments/spinel-compat/compat_hash_inspect.rb](../../experiments/spinel-compat/compat_hash_inspect.rb)
  (CRuby oracle output:
  [compat_hash_inspect.out](../../experiments/spinel-compat/compat_hash_inspect.out);
  Spinel output:
  [compat_hash_inspect.run.log](2026-12-14-json-messages/compat_hash_inspect.run.log)).
- Classification: **workaroundable-in-source.** Display-layer only —
  `JSON.generate` wire output of nested hashes is byte-identical on
  both runtimes. Constraint recorded in `AGENTS.md`: never emit
  `Hash#inspect` where byte-identical output is required; serialize
  through `JSON.generate`. Upstream tracking:
  [issue #15](https://github.com/ttbc-dev/ruby-mcp/issues/15)
  (`compiler` label); not a blocker for the message layer.

No other divergence observed: all 134 cells byte-identical.

## Compatibility and maintenance cost

- One new source constraint (added to `AGENTS.md` Spinel constraints):
  `Hash#inspect` spacing differs — keep display formatting out of
  parity-critical paths; wire serialization must go through
  `JSON.generate`.
- New compat probe `compat_hash_inspect` FAILs on the pin by design
  (a FAIL there records the divergence — it is experiment output, not a
  product gate).
- `json` package on the pin fully covers the probed surface: bignum
  parse/generate to 2^100, IEEE-754 float formatting incl. subnormals
  and overflow to `Infinity`, `JSON::ParserError`/`NestingError`/
  `GeneratorError` class set, default `max_nesting` = 100 (boundary
  pinned by `parse_nesting_100`/`parse_nesting_101`), unicode
  escapes + surrogate pairs.

## Bounded conclusion

- **Verdict: JSON/message-layer parity is proven-with-workarounds.**
  Workaround list: (1) D01 — never emit `Hash#inspect` where
  byte-identical output is required; use `JSON.generate`.
- Proven: every matrix cell — parse/generate of nested structures,
  unicode and escaping, integer range/precision through bignum, float
  edge cases (-0.0, subnormal, overflow), request/response id shapes
  per 2025-11-25 (string, integer, 2^53+1, true bignum, null, absent,
  float, boolean, array, object, zero, negative, empty string),
  null-vs-absent params, error-object fields, explicit static message
  structures, malformed JSON rescue classes — behaves identically on
  both runtimes.
- Not verified here: transport framing (M0-C), schema validation (M1),
  Linux x86-64 (M0-F), performance, independent second-host/native CI
  re-verification of the Spinel run logs.
