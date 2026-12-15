# stdio-transport probes (M0-C, issue #4)

Process-driven probes for hypothesis H3: bounded UTF-8 newline framing
with interactive flush, partial/malformed input handling, clean EOF, and
uncontaminated stdout — achievable on pinned Spinel using the same Ruby
source as CRuby.

Layout:

- `stdio_probe_server.rb` — the program under test. One source, two
  runtimes: interpreted by CRuby and compiled by the pinned Spinel build
  (`docs/pins/toolchain.json`). Constrained Ruby only (see AGENTS.md).
- `stdio_driver.rb` — the observer. CRuby-only harness (`Open3` +
  `IO.select`); spawns one fresh server per case and deadline-asserts
  every expectation.
- `run.sh` — compiles the server natively and runs the full matrix on
  both runtimes, writing transcripts and summaries to an output dir.

## Bounds policy (chosen before implementation)

| Bound | Value | Enforcement |
| --- | --- | --- |
| Frame terminator | LF (`0x0A`) only | a trailing CR is frame payload — any frame ending in CR is `malformed` (CRLF input), checked before UTF-8 validation |
| `MAX_FRAME_BYTES` | 1,048,576 (1 MiB) | enforced while accumulating — an over-limit frame is rejected the moment the limit is crossed, newline or not; one `frame_too_large` reply, then input discarded until the frame's LF or EOF (resync). The limit check precedes content rules: an over-limit line is `frame_too_large` even when it also ends in CR or is otherwise malformed |
| `READ_CHUNK` | 4,096 | readpartial granularity; write boundaries never matter |
| Discard buffer | unbounded count, bounded memory | buffer cleared per chunk while discarding, so an unterminated oversize stream cannot grow memory |
| Blank line | zero bytes | ignored silently — a CR-only line (e.g. an empty CRLF line `\r\n`) is a 1-byte frame ending in CR, so it is `malformed`, not blank |
| Invalid UTF-8 | per complete frame | `invalid_utf8` reply |
| Non-JSON content | per complete frame | `malformed` reply |
| EOF | stdin close | unterminated tail discarded (never delivered as a frame); `eof` summary frame — `discarded_frames` counts every frame dropped by resync, including a discard cut short by EOF; exit 0 |
| Diagnostics | stderr only | stdout carries only JSON frames |

Driver deadlines (harness assertions, not product guarantees): reply ≤ 10 s,
silence window 1 s, exit ≤ 10 s.

## Case matrix

`single_frame_flush`, `pipelined_flush`, `batch_write`, `split_frame`
(mid-UTF-8 split), `partial_no_reply`, `oversize_with_newline`,
`oversize_no_newline`, `oversize_then_eof` (resync ended by EOF),
`limit_boundary` (exact-limit accept +
size-over-content precedence), `malformed_line`, `crlf_terminator`,
`invalid_utf8`, `blank_lines` (incl. a bare `\r\n` → `malformed`),
`unterminated_tail`, `eof_shutdown`, `clean_stdout`.

## Running

```sh
# pinned CRuby 3.3.6 on PATH (or RUBY=/path/to/ruby)
PATH="$HOME/.local/share/mise/installs/ruby/3.3.6/bin:$PATH" \
  experiments/stdio-transport/run.sh <outdir>

# non-default Spinel:
experiments/stdio-transport/run.sh <outdir> /path/to/spinel

# scratch re-run into .tmp/stdio-probes/ (same run.sh):
make stdio-probes
```

Outputs per runtime: `transcript-<runtime>-<case>.jsonl`,
`summary-<runtime>.json`, `native.compile.log`. A case FAIL is a recorded
divergence, not a harness failure — the driver exits 2 only when it cannot
evaluate (missing binary, spawn failure).
