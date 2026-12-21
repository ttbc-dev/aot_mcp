# Result: M2-F bounded LF stdio transport and wire isolation

Status: **PASS** on macOS arm64 for CRuby 3.4.13, CRuby 4.0.10, the
CRuby 4.0.10 frozen-string-literal language oracle, and the pinned
Spinel `22e95820`; Linux x86-64 **NOT RUN** locally.

Issue: #45 — M2-F: Implement bounded LF stdio transport and wire
isolation. Verified source revision:
`58bc68ada08c716f9ab89d7faa0d9eddc8b348f6` — the shadow-verdict
convergence commit that adds trailing stdout assertions to the
remaining driver cases (`partial_silence`, `crlf_recovery`,
`invalid_utf8_recovery`, `invalid_json_recovery`, `envelope_error_id`,
`silent_notification_and_response`, `exact_limit_frame`,
`oversize_with_lf_recovery`), computes the unit mid-UTF-8 split offset
from the actual byte position so it lands inside the multibyte bytes,
and drives the over-limit-with-LF unit case through the complete-line
oversize branch deterministically. Its ancestors are `098a9ce`
(evidence-provenance correction), `a718783` (bounded-chunked-write
observer, `.tmp/transport/` stale-artifact removal) and `534f2ea`
(merged `origin/main` at `d57affb`, including #51/#42/#43/#41/#44,
with the M2-F library, fixture, observer and tests after closing the
manifest-review and shadow-review findings); `lib/` is unchanged
after `534f2ea`. The exact commands below were run from the worktree
at `58bc68ada08c716f9ab89d7faa0d9eddc8b348f6`; the committed evidence
is what those commands produce at that revision. This results-document
update is documentation-only after
`58bc68ada08c716f9ab89d7faa0d9eddc8b348f6` — no `lib/`, `test/` or
Makefile changes follow it.

## Reproduction

- Date, host: 2026-12-21, macOS arm64 (Darwin arm64).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby 4.0.10 (development/check pin), CRuby 3.4.13 (minimum supported
  series), Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`~/.local/spinel-master-22e95820/bin/spinel`). No pin change.
- Contract: MCP 2025-11-25 at `f440e1ea`; M2-A
  [docs/server-contract.md](../server-contract.md) framing section
  (PR #50, base `0b20257`); M1 codec/envelope from merged PR #48; #49
  merged at `567dd05`; branch later merged `origin/main` at `d57affb`
  (bringing #51/#42/#43/#41/#44 tests to 16 product test entries).
- Fixtures: authored product test
  [test/transport/stdio_test.rb](../../test/transport/stdio_test.rb),
  standalone pipe fixture
  [test/transport/fixtures/stdio_fixture.rb](../../test/transport/fixtures/stdio_fixture.rb)
  (uses `RubyMCP::Transport::Stdio` and M1 `Envelope` only), and the
  CRuby-only deadline-asserted observer
  [test/cruby_only/stdio_transport_driver.rb](../../test/cruby_only/stdio_transport_driver.rb).
  No third-party code or fixtures reused; M0-C probe was evidence/case
  seed only and is not loaded by product code or tests.
- Exact commands (run from the worktree at the verified revision):

```sh
RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  ruby tools/check.rb
RUBY=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby \
  ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  $HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby tools/product_test.rb
ruby tools/native_test.rb
RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  make transport-test
$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby \
  test/cruby_only/stdio_transport_driver.rb --self-test
```

  The per-test log artifacts cited below are byproducts of these
  commands: `stdio_test.cruby.log` is the `.tmp/product-test/` log
  written by `tools/product_test.rb` (run directly and via
  `tools/check.rb`), and `stdio_test.run.log` /
  `stdio_test.compile.log` are the `.tmp/native-test/` artifacts of
  `tools/native_test.rb`.

- Bounds (fixed by M2-A contract and exercised by tests):
  `MAX_FRAME_BYTES = 1_048_576` (1 MiB, excluding LF),
  `READ_CHUNK_BYTES = 4_096`, `MAX_OUTPUT_BYTES = 8_388_608`
  (excluding the transport-appended LF). Driver deadlines: reply
  ≤ 10 s, silence window 1 s, exit ≤ 10 s.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `ruby tools/check.rb` (CRuby 4.0.10) | all green | all green; 16/16 product test entries PASS | PASS | [check-cruby-4.0.10.txt](2026-12-21-m2-f-stdio-transport/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` (CRuby 3.4.13) | all green | all green; 16/16 product test entries PASS | PASS | [check-cruby-3.4.13.txt](2026-12-21-m2-f-stdio-transport/check-cruby-3.4.13.txt) |
| Product tests, CRuby 4.0.10 frozen-string-literal oracle | 16/16 PASS | 16/16 PASS | PASS | [product-tests-cruby-4.0.10-frozen-oracle.txt](2026-12-21-m2-f-stdio-transport/product-tests-cruby-4.0.10-frozen-oracle.txt) |
| Native product tests, pinned Spinel `22e95820`, macOS arm64 | 16/16 PASS | 16/16 PASS | PASS | [native-product-tests-macos-arm64.txt](2026-12-21-m2-f-stdio-transport/native-product-tests-macos-arm64.txt) |
| Unit `stdio_test` (CRuby) | PASS | `stdio: PASS` | PASS | [stdio_test.cruby.log](2026-12-21-m2-f-stdio-transport/stdio_test.cruby.log) |
| Unit `stdio_test` (native) | PASS | `stdio: PASS` | PASS | [stdio_test.run.log](2026-12-21-m2-f-stdio-transport/stdio_test.run.log), [compile log](2026-12-21-m2-f-stdio-transport/stdio_test.compile.log) |
| External pipe driver, CRuby fixture | 19/19 PASS | 19 PASS / 0 FAIL | PASS | [transport-driver-macos-arm64.txt](2026-12-21-m2-f-stdio-transport/transport-driver-macos-arm64.txt), [summary](2026-12-21-m2-f-stdio-transport/summary-cruby.json), [transcript](2026-12-21-m2-f-stdio-transport/transcript-cruby.jsonl) |
| Driver self-test (non-reading child write deadline) | PASS | `driver self-test: PASS` | PASS | [driver-selftest.txt](2026-12-21-m2-f-stdio-transport/driver-selftest.txt) |
| External pipe driver, native fixture (`22e95820`) | 19/19 PASS | 19 PASS / 0 FAIL | PASS | [transport-driver-macos-arm64.txt](2026-12-21-m2-f-stdio-transport/transport-driver-macos-arm64.txt), [summary](2026-12-21-m2-f-stdio-transport/summary-native.json), [transcript](2026-12-21-m2-f-stdio-transport/transcript-native.jsonl), [compile log](2026-12-21-m2-f-stdio-transport/native.compile.log) |
| Linux x86-64 CRuby and native legs | PASS | not executed on this host | NOT RUN | — |

### External pipe driver matrix (19 cases × 2 runtimes)

Every case is a fresh process spawned by the CRuby-only observer over
real stdin/stdout pipes; every wait is deadline-bounded, and extra,
missing, partial or non-JSON stdout fails the case.

| Case | What it pins | CRuby | Spinel `22e95820` |
| --- | --- | --- | --- |
| `interactive_flush` | reply arrives while stdin stays open; no extra stdout | PASS | PASS |
| `pipelined_flush` | two frames in one write → two ordered replies | PASS | PASS |
| `split_utf8` | frame split inside a multibyte UTF-8 character reassembled | PASS | PASS |
| `partial_silence` | no reply before LF (1 s silence window), reply after LF | PASS | PASS |
| `blank_lines` | LF-only blank lines ignored; no output | PASS | PASS |
| `blank_only_eof` | blank-only input → no stdout, exit 0 | PASS | PASS |
| `crlf_recovery` | CRLF → `-32700` with omitted id, then valid frame served | PASS | PASS |
| `invalid_utf8_recovery` | invalid UTF-8 → `-32700` omitted id, then recovery | PASS | PASS |
| `invalid_json_recovery` | invalid JSON → `-32700` omitted id, then recovery | PASS | PASS |
| `envelope_error_id` | `-32600`/`-32602` echo readable valid id; invalid id omitted (never null) | PASS | PASS |
| `silent_notification_and_response` | notification and response-shaped frames silent; next frame served | PASS | PASS |
| `exact_limit_frame` | exactly 1 MiB frame admitted through codec/envelope | PASS | PASS |
| `oversize_with_lf_recovery` | >1 MiB line → one `-32600` omitted id, then recovery | PASS | PASS |
| `oversize_without_lf_recovery` | >1 MiB without LF → error before terminator; discard/resync; no duplicate | PASS | PASS |
| `long_discard_recovery` | 2 MiB discard without LF bounded, resync, no duplicate error | PASS | PASS |
| `unterminated_tail_eof` | unterminated tail dropped; no stdout; exit 0 | PASS | PASS |
| `eof_clean` | reply then clean EOF exit 0; no EOF summary/extra stdout | PASS | PASS |
| `broken_pipe` | closed stdout → failure status, no hang | PASS | PASS |
| driver `--self-test` | non-reading child makes deadline-bounded write return false within bound | PASS | n/a (observer self-test) |
| `clean_stdout_mixed` | mixed valid/invalid session: every stdout line is a JSON-RPC object, no extra lines, exit 0 | PASS | PASS |

### Unit coverage (`test/transport/stdio_test.rb`)

The product test entry covers strict LF framing (split/coalesced frames,
mid-UTF-8 splits, blank vs whitespace-only lines, CRLF/bare CR, invalid
UTF-8 with trailing-CR precedence, no JSON decoding in transport),
chunked reassembly, unterminated-tail EOF, exact 1 MiB acceptance,
over-limit with/without LF, size-over-content precedence, long discard
with observed pending-buffer bound, read failure, output validation
(non-string, empty, raw LF, invalid UTF-8, >8 MiB) and exact 8 MiB
acceptance, exact bytes + one LF + flush, short write, write failure and
flush failure without retry. It runs identically on CRuby and native.

## Compatibility and maintenance cost

- Transport uses only Spinel-compatible primitives verified by the
  native run (`readpartial`, `write`/`flush`, `force_encoding`,
  `valid_encoding?`, `bytesize`, `slice`, `index`, `end_with?`,
  literal-class `rescue`). One local adaptation: framing helpers operate
  directly on module-owned copied Strings rather than bound
  `String#index`, which failed under the pinned Spinel compiler in this
  class context; the output size check uses bound `String#bytesize`
  before copying so over-limit caller Strings are rejected without an
  oversized transport buffer. No public API impact.
- Output messages accept UTF-8 or US-ASCII tagged valid Strings, matching
  the M1 codec's wire-string domain; ASCII-8BIT strings whose bytes happen
  to be valid UTF-8 are rejected as invalid output rather than silently
  re-tagged. The fixture serializes through M1 `Envelope.reply_json`.
- `RubyMCP::Transport::Stdio` (`Stdio`) is provisional until M4. The
  standalone fixture maps typed outcomes through M1 `Envelope`; it is
  verification scaffolding, not a product server. M2-G (#46) owns the
  serving loop, output replacement for oversized replies, lifecycle,
  registry/dispatch composition and stdout isolation in product code.
- `make transport-test` is a separate target (not part of `make check`)
  because it spawns processes and compiles a native fixture; absent
  Spinel reports NOT RUN.

## Bounded conclusion

Proven on CRuby 3.4.13, CRuby 4.0.10, the CRuby 4.0.10
frozen-string-literal oracle, and pinned Spinel `22e95820` on macOS
arm64: strict LF/UTF-8 byte framing with 1 MiB accumulation limit and
bounded discard/resync, typed read/encoding/oversize/EOF outcomes,
bounded complete-message output with LF + flush and deterministic
write/flush/broken-pipe failures, clean stdout and M1 error precedence
in the standalone fixture. Not verified here: Linux x86-64 legs, the
product serving loop/composition (#46), and real MCP SDK client interop
(#47).
