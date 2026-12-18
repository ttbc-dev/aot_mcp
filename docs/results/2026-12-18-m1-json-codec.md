# Experiment result: M1-C — bounded JSON value codec in the library

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, and pinned Spinel
`355f03cb` (tag 2026.11.29) — macOS arm64 locally; Linux x86-64
**NOT RUN** locally, **PASS via manual dispatch**: `workflow_dispatch`
run
[50187288480](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50187288480)
on branch `issue-25-agent` at head `8ea1d36` passed the required
product-test step on both legs (`blacksmith-2vcpu-ubuntu-2404`,
`blacksmith-6vcpu-macos-15`).

Issue: #25 — M1-C: Implement bounded JSON value codec in the library.
Promotes the M0-B-verified JSON semantics
([2026-12-14-json-messages.md](2026-12-14-json-messages.md)) into an
I/O-independent product codec:
`lib/ruby_mcp/protocol/json_codec.rb` (`RubyMCP::Protocol::JSONCodec`).

## Reproduction

- Date, host: 2026-12-18, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Source: this PR's head `8ea1d36` on branch `issue-25-agent` (base
  `origin/main` `d5c58a0`).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `355f03cb3c2b2fa2ce345dce8986419a0e8b815d` at
  `~/.local/spinel-2026.11.29/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-18-m1-json-codec/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-18-m1-json-codec/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-18-m1-json-codec/spinel-version.txt).
- Codec contract (authored before implementation, per
  [docs/protocol-core.md](../protocol-core.md) `pc-json-depth` and the
  issue's acceptance criteria): `decode`/`encode` over one JSON value;
  String keys, null-vs-absent, full Integer range, finite Floats only;
  depth bound 100 (the M0-probed `JSON.parse` `max_nesting` boundary)
  plus a 1,000,000-value traversal bound; duplicate object keys are
  last-wins (stdlib behavior — no strict detection promised); every
  failure raises `RubyMCP::Protocol::CodecError`, a type no stdlib or
  runtime exception can stand in for, so codec failure stays distinct
  from M1-D's envelope rejection.
- Test provenance:
  [test/protocol/json_codec_test.rb](../../test/protocol/json_codec_test.rb)
  is a new product-contract entry re-deriving the M0-B regression cases
  against the product API — it does not re-run probe code. Assertions
  compare authored semantic expectations; exact bytes only where the
  contract requires them (key order, scalar generation).
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | all green incl. 3 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-18-m1-json-codec/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-18-m1-json-codec/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel) | every entry compiled+ran | 3/3 PASS — `test/protocol/json_codec_test.rb` exercised the codec natively | PASS | [native-test-darwin-arm64.log](2026-12-18-m1-json-codec/native-test-darwin-arm64.log), [json_codec compile](2026-12-18-m1-json-codec/json_codec_test.compile.log)/[run](2026-12-18-m1-json-codec/json_codec_test.run.log) logs |
| `make native-smoke` | `smoke: PASS` | PASS | PASS | [native-smoke-darwin-arm64.log](2026-12-18-m1-json-codec/native-smoke-darwin-arm64.log) |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS — M0-B probe goldens unchanged and still byte-identical | PASS | [native-probes-darwin-arm64.log](2026-12-18-m1-json-codec/native-probes-darwin-arm64.log) |
| `make native-test` @ Linux x86-64 (dispatched run) | required product-test step at this head | `workflow_dispatch` run [50187288480](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50187288480) at head `8ea1d36` — 3/3 PASS | PASS | [native-test.log](2026-12-18-m1-json-codec/linux-x86_64-ci/native-test.log), [json_codec compile](2026-12-18-m1-json-codec/linux-x86_64-ci/native-test/protocol/json_codec_test.compile.log)/[run](2026-12-18-m1-json-codec/linux-x86_64-ci/native-test/protocol/json_codec_test.run.log) logs, [provenance](2026-12-18-m1-json-codec/linux-x86_64-ci/README.md) |
| `make native-test` @ darwin-arm64 (dispatched run) | required product-test step at this head | same run `50187288480`, `blacksmith-6vcpu-macos-15` leg — 3/3 PASS | PASS | [native-test.log](2026-12-18-m1-json-codec/darwin-arm64-ci/native-test.log), [json_codec compile](2026-12-18-m1-json-codec/darwin-arm64-ci/native-test/protocol/json_codec_test.compile.log)/[run](2026-12-18-m1-json-codec/darwin-arm64-ci/native-test/protocol/json_codec_test.run.log) logs, [provenance](2026-12-18-m1-json-codec/darwin-arm64-ci/README.md) |
| Linux x86-64 native legs, local | — | no local Linux host on this machine | NOT RUN | — |

Codec case coverage (all inside `json_codec_test.rb`, executed on all
three runtimes by the gates above):

| Case group | Covered | Result |
| --- | --- | --- |
| Round-trip semantics | nested object/array, all scalar types, Unicode escapes + surrogate pair + control escapes, integer 2^53+1/2^64/30-digit bignum, float precision/subnormal/underflow, −0.0 sign, null-vs-absent, duplicate keys last-wins | PASS |
| Decode rejections → `CodecError` | malformed/truncated/trailing-garbage/trailing-comma/leading-zero/`+1`/`.5`/missing-colon/unterminated-string/bare `NaN`/`Infinity`/`-Infinity`/empty/whitespace/BOM input, invalid UTF-8 bytes (bare 0xFF, inside a JSON string, truncated multibyte), non-String input, depth 101/120, non-finite parsed values `1e309`/`-1e309`/`[1e999]`/`{"x":1e999}`, traversal bound (MAX_VALUE_COUNT+1 values) | PASS |
| Depth boundary | depth 99/100 decode, depth 100 encode accepted; 101 rejected both directions | PASS |
| Encode rejections → `CodecError` | Symbol/Integer/nil/Array keys, Symbol/Rational/Object values, NaN/±Infinity, binary-tagged and invalid-UTF-8 strings (values and keys), cyclic Array/Hash, depth 101, traversal bound (MAX_VALUE_COUNT+1 values) | PASS |
| Boundary hygiene | shared (non-cyclic) subtree encodes as repeated content; `JSON::ParserError` never leaks — wrapped as `CodecError` | PASS |

## Compatibility and maintenance cost

- No new dependencies: the codec wraps stdlib `json` with the
  M0-B-probed defaults (`max_nesting` 100, no `allow_nan`, no
  symbolization, no `create_additions`) and adds the two pieces the
  stdlib leaves open: post-parse non-finite rejection (`1e309` parses
  to `Infinity` — recorded by M0-B `parse_overflow`) and
  pre-generation domain validation (stdlib silently stringifies Symbol
  keys and arbitrary objects — recorded by M0-B `gen_sym_keys`).
- Spinel constraints honored in `lib/`: literal-class `rescue`
  operands (`JSON::NestingError`, `JSON::ParserError`,
  `JSON::GeneratorError`), no `autoload`/`method_missing`/dynamic
  requires, no variable-class `is_a?`/`===`, recursion bounded by the
  same 100-depth contract on both paths.
- Contract surface added: `RubyMCP::Protocol` namespace,
  `CodecError`, `JSONCodec.decode`/`encode`, `MAX_DEPTH`,
  `MAX_VALUE_COUNT` — public API still unfrozen until M4.

## Bounded conclusion

- Proven: `RubyMCP::Protocol::JSONCodec` decodes and encodes the JSON
  value domain with authored semantics, rejects every failure class
  with the stable `CodecError` type, enforces the 100-depth and
  1,000,000-value bounds in both directions, and the identical test
  source passes on CRuby 4.0.10, CRuby 3.4.13, and the pinned Spinel
  native compiler — on macOS arm64 locally, plus Linux x86-64 and
  darwin-arm64 via the dispatched native workflow (run `50187288480`
  at this head).
- Not verified here: frame-byte limits (M2), envelope classification
  (M1-D), performance tuning.
