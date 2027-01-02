# Benchmarks

Official performance baselines for published `aot_mcp` releases.

The benchmark compares the same released example server (`examples/stdio_server.rb`
and its packaged `lib/` source) on two runtimes:

- **CRuby 4.1.0** running the Ruby source;
- **Spinel AOT** native binary compiled from the same source with the pinned
  Spinel compiler at release time (no embedded Ruby interpreter).

Results are performance observations for a fixed source/toolchain/platform, not
performance guarantees, budgets, or release gates. No CI failure threshold is
defined from these numbers.

## Published baselines

| Release | Report | Platforms | Data |
| --- | --- | --- | --- |
| v0.1.1 | [report.md](v0.1.1/report.md) | macOS arm64, Linux x86_64 | [macOS](v0.1.1/macos-arm64/), [Linux](v0.1.1/linux-x86_64/) |

## Method and tooling

- [methodology.md](methodology.md) records the comparison contract, workloads,
  sampling protocol, metric definitions, environment metadata, and limits.
- `tools/benchmark.py` (in the repository) orchestrates the official run on top
  of the existing `tools/measure.py` harness. It adds parity preconditions,
  interleaved CRuby/Spinel order, raw trial JSONL, and raw-regenerable summaries.
- Each platform directory contains:
  - `raw-results.jsonl` — every warmup and measured attempt plus a metadata
    record (no outliers are removed; failures are retained);
  - `summary.json` — regenerated from `raw-results.jsonl` alone;
  - `environment.json` — host, toolchain, source/artifact, dynamic-link,
    measurement-harness, and system-load metadata (no hostnames, IP addresses,
    or SSH details);
  - `parity.json` — functional wire-parity evidence bound to the same artifact
    hashes, produced before performance measurement.

Regenerate a summary from raw data:

```sh
python3 tools/benchmark.py summarize \
  --raw docs/benchmarks/v0.1.1/macos-arm64/raw-results.jsonl \
  --out /tmp/macos-summary.json
```

## Adding a future release baseline

1. Bind the new release tag, release manifest, tarballs, gem, and pinned
   toolchain as described in [methodology.md](methodology.md).
2. Run functional parity on each target platform before any performance run.
3. Run the same workloads/protocol with the same harness; record new
   `docs/benchmarks/<version>/<platform>/` files and a report comparing against
   prior baselines only within the same platform and workload definitions.
4. Keep the previous release directories immutable.

Performance gates, release-blocking thresholds, and cross-platform absolute
comparisons are intentionally not part of this process.
