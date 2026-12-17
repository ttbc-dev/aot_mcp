# Contributing

## Development setup

- Ruby: the exact CRuby pin in `.ruby-version` (install via
  `mise install` or any equivalent). The M1 development runtime
  migrates to CRuby 4.0.10 under the shared TTBC runtime policy
  ([docs/product-direction.md](docs/product-direction.md#runtime-compatibility));
  issue #24 owns the `.ruby-version`/`toolchain.json`/CI migration —
  until it lands, the pin still reads 3.3.6. `tools/check.rb` needs
  Ruby >= 3.0.
- No gems are required. `Gemfile` is intentionally empty; the library
  has zero runtime dependencies.
- Spinel: not required for CRuby development. The pinned candidate and
  build recipe are recorded in
  [docs/pins/toolchain.json](docs/pins/toolchain.json); the M0 toolchain
  issue owns reproducing it.

## Test execution

```sh
make check           # = ruby tools/check.rb — syntax, smoke, probes, pins, links
make native-probes   # compile+run probes under Spinel (NOT RUN if absent)
make native-smoke    # compile+run the smoke test under Spinel (NOT RUN if absent)
```

Distribution checks (M0-F; report NOT RUN when the pinned Spinel is
absent — the install resolved by `tools/spinel_pin.sh` from
docs/pins/toolchain.json, or a `$SPINEL` override):

```sh
make dist            # compile the slice + build/dist/mcp-slice-server-<ver>-<os>-<arch>.tar.gz
make dist-inspect    # contents whitelist, sizes, otool -L / ldd shared libs
make dist-smoke      # env -i clean-runtime MCP session against the packaged binary
make dist-measure    # size/startup/RSS observations -> .tmp/measure/measure-*.json
make dist-verify     # all of the above + battery + SDK client against ONE tarball (what CI runs)
make toolchain-repros # per-platform divergence repros (R01, yield-ensure, I02)
```

CRuby compatibility targets for M1 are the 3.4.x and 4.0.x series
(targets, not guarantees — a series is claimed only after its checks
pass). Differential checks of Spinel language behavior use the
separately recorded semantic oracle: CRuby 4.0.10 with
`--enable-frozen-string-literal`. Record exact versions and report
each runtime independently; differing `inspect` formats across Ruby
versions are not automatically compiler defects. This policy does not
claim a completed CI matrix or a finalized minimum supported version.
See [ADR 0004](docs/decisions/0004-runtime-compatibility-and-oracles.md)
and
[docs/product-direction.md](docs/product-direction.md#runtime-compatibility).

Run `make check` before opening a pull request. A CRuby pass is not a
native pass; report native results under their own status.

## CI runner policy (TTBC)

- **Private repository (now):** prefer [Blacksmith](https://blacksmith.sh)
  runners — e.g. `blacksmith-2vcpu-ubuntu-2404`,
  `blacksmith-6vcpu-macos-15`.
- **OS/architectures Blacksmith does not serve:** use standard
  GitHub-hosted runners (e.g. `ubuntu-24.04`, `macos-15`).
- **After the repository goes public (M4):** switch all jobs to standard
  GitHub-hosted runners — this switch is an M4 completion condition.
- **Spend discipline (issue #21):** workflows deduplicate the
  `push`/`pull_request` run pair via a head-SHA `concurrency` group, and
  heavyweight legs may be gated to `main` merges plus manual dispatch —
  see each workflow's header comment.

## Contribution and review guidelines

- One coherent change per PR, sized so a reviewer can hold it. Reference
  the issue it implements.
- Tests accompany behavior changes; golden files are authored, never
  regenerated.
- New dependencies need prior approval through an issue: they must pass
  the licensing check ([docs/licensing.md](docs/licensing.md) +
  [THIRD_PARTY.md](THIRD_PARTY.md)) and a native-compilation review —
  every gem added is analysis surface for Spinel.
- Result documents follow [docs/results/TEMPLATE.md](docs/results/TEMPLATE.md)
  and preserve honest statuses, including FAIL and NOT RUN.
- Design-changing decisions get an ADR under `docs/decisions/`.
