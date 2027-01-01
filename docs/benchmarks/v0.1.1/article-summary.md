# Article-facing summary — aot_mcp v0.1.1 benchmark

Prepared for updating the performance comparison figures/text in the Zenn
article PR (the article itself was not edited). Official report:
[report.md](report.md) (after merge:
https://github.com/ttbc-dev/aot_mcp/blob/main/docs/benchmarks/v0.1.1/report.md).

## Versions and environments

- **aot_mcp**: v0.1.1, tag `v0.1.1`, source commit
  `3298425be4127a0bd43b8f968291064de041306c`, packaged source closure
  `46d1534f4dd7be37d1f978b1fd6ee4bdc064e9d2576794aa1bf2bc8e983638da`,
  protocol `2025-11-25`.
- **CRuby**: 4.1.0 (`ruby 4.1.0 (2026-12-25 revision 149c31e378) +PRISM`).
- **Spinel**: pinned commit `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`master-22e95820`). Published v0.1.1 native release binaries were measured
  as shipped (not locally recompiled).
- **macOS arm64**: Mac17,5 / Apple A18 Pro / 6 logical CPUs / 8 GiB memory /
  macOS 26.7.1 (Darwin 25.6.0).
- **Linux x86_64**: Ubuntu 24.04.5 LTS VPS / AMD EPYC (4 assigned vCPUs) /
  8 GiB memory / Linux 6.8.0. Isolated benchmark directory; 0.0% CPU steal;
  hostnames/IPs/SSH details intentionally omitted from public data.
- Method: 1,260 trials per platform (6 workloads × 2 runtimes × 5 warmup + 100
  valid measured samples), alternating CRuby/Spinel order, fresh process per
  sample, monotonic clock, semantic MCP response validation, all raw data saved,
  no outliers removed, 0 failed trials.

## Key numbers to update the article comparison figure (medians, n = 100)

### Startup through a valid MCP `initialize` response

| Platform | CRuby 4.1.0 | Spinel AOT v0.1.1 | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| macOS arm64 | 42.706 ms | 5.934 ms | 7.20× | 86.10% |
| Linux x86_64 | 108.624 ms | 8.316 ms | 13.06× | 92.34% |

For reference, the earlier informal local figures were 75.2 ms CRuby / 9.5 ms
Spinel AOT (not a target; official release-bound values above supersede them in
the official report).

### Peak RSS for the same `startup-initialize` workload

| Platform | CRuby 4.1.0 | Spinel AOT v0.1.1 | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| macOS arm64 | 20,336 KiB | 4,176 KiB | 4.87× | 79.46% |
| Linux x86_64 | 16,216 KiB | 7,360 KiB | 2.20× | 54.61% |

(Earlier informal reference: 20,368 KiB / 4,288 KiB on macOS.)

### Post-initialize request latency (process startup excluded)

| Platform / workload | CRuby 4.1.0 | Spinel AOT v0.1.1 | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| macOS `ping` | 0.124 ms | 0.070 ms | 1.77× | 43.55% |
| macOS `echo` `tools/call` | 0.288 ms | 0.138 ms | 2.09× | 52.08% |
| Linux `ping` | 0.514 ms | 0.347 ms | 1.48× | 32.49% |
| Linux `echo` `tools/call` | 1.223 ms | 0.553 ms | 2.21× | 54.78% |

### 200 consecutive `echo` tool calls (distinct timings)

| Platform / metric | CRuby 4.1.0 | Spinel AOT v0.1.1 | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| macOS post-initialize 200 calls | 40.888 ms | 13.918 ms | 2.94× | 65.96% |
| macOS per-call | 0.204 ms | 0.070 ms | 2.91× | 65.69% |
| macOS full process wall (includes startup/shutdown) | 85.909 ms | 20.321 ms | 4.23× | 76.35% |
| Linux post-initialize 200 calls | 238.007 ms | 131.632 ms | 1.81× | 44.69% |
| Linux per-call | 1.190 ms | 0.658 ms | 1.81× | 44.71% |
| Linux full process wall (includes startup/shutdown) | 351.873 ms | 145.331 ms | 2.42× | 58.70% |

### Representative session (initialize → initialized → tools/list → echo → word_count → status)

| Platform | CRuby 4.1.0 | Spinel AOT v0.1.1 | Ratio | Reduction |
| --- | --- | --- | --- | --- |
| macOS arm64 | 44.311 ms | 6.236 ms | 7.11× | 85.93% |
| Linux x86_64 | 113.152 ms | 11.322 ms | 9.99× | 89.99% |

### Distribution sizes

| Artefact | Size | Notes |
| --- | --- | --- |
| `aot_mcp-0.1.1.gem` | 95,744 B | RubyGems pure-Ruby package; requires CRuby ≥ 3.4 |
| macOS native binary | 2,708,160 B | Mach-O arm64; links only `/usr/lib/libSystem.B.dylib` |
| Linux native binary | 3,815,336 B | ELF x86-64 PIE stripped; links `libm`/`libc`/loader only, no Ruby runtime |
| macOS compressed release archive | 1,133,847 B | `.tar.gz` with binary + bundled source/examples/notices |
| Linux compressed release archive | 1,555,800 B | `.tar.gz` same layout |

The gem and the native archive serve different distribution models; do not
present their file sizes as a direct format comparison.

## Points to carry into the article

- Functional parity was verified first: 10/10 authored wire-matrix cases PASS on
  both CRuby and the native binary with identical normalized JSON responses;
  the packaged representative session also matched exactly on both platforms.
- For short-lived stdio MCP servers / per-client spawned processes, the
  startup-time and memory reductions are the headline (macOS initialize
  5.9 ms / 4.2 MiB vs 42.7 ms / 20.3 MiB; Linux 8.3 ms / 7.4 MiB vs 108.6 ms /
  16.2 MiB).
- After initialization, AOT is still faster but by smaller factors
  (roughly 1.5×–2.2× single-request medians and 1.8×–2.9× on 200-sequential-call
  time); sub-millisecond timings are noise-sensitive and both runtimes pay
  protocol/JSON/tool work.
- macOS and Linux absolute values are not comparable across OSes; compare
  within each platform. Host load and virtualization noise are recorded in the
  official methodology/report; no performance guarantee or release gate is
  implied.

## Links

- Official report: [report.md](report.md) —
  https://github.com/ttbc-dev/aot_mcp/blob/main/docs/benchmarks/v0.1.1/report.md
- Methodology: [../methodology.md](../methodology.md)
- Raw data and summaries:
  [macos-arm64/](macos-arm64/), [linux-x86_64/](linux-x86_64/)
