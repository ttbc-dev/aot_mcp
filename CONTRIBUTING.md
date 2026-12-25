# Contributing

## Development setup

- Ruby: the pinned CRuby **4.0.10** (see `.ruby-version`; install via
  `mise install ruby@4.0.10` or any equivalent). The supported series
  for compatibility checks are **3.4.x and 4.0.x** (M1 runtime policy,
  issues #23/#31 — see
  [docs/product-direction.md](docs/product-direction.md#runtime-compatibility));
  the floor is `ruby ">= 3.4"` in the Gemfile, and `tools/check.rb`
  fails outside the supported series.
- No gems are required. `Gemfile` is intentionally empty; the library
  has zero runtime dependencies.
- Spinel: not required for CRuby development. The pinned candidate and
  build recipe are recorded in
  [docs/pins/toolchain.json](docs/pins/toolchain.json); the M0 toolchain
  issue owns reproducing it.

## Test execution

```sh
make check           # = ruby tools/check.rb — syntax, smoke, probes, product tests, pins, links
ruby tools/product_test.rb   # CRuby product-test runner on its own
make native-probes   # compile+run probes under Spinel (NOT RUN if absent)
make native-smoke    # compile+run the smoke test under Spinel (NOT RUN if absent)
make native-test     # compile+run every test/**/*_test.rb under Spinel (NOT RUN if absent)
make native-test REQUIRE=1   # required mode: absent toolchain exits nonzero (CI/manual)
make server-test     # example stdio server over real pipes (CRuby + pinned Spinel; NOT RUN if absent)
make transport-test  # M2-F transport pipe driver (CRuby + pinned Spinel; NOT RUN if absent)
make wire-test      # M2-H authored wire matrix + verifier self-test (CRuby + pinned Spinel; NOT RUN if absent)
make sdk-smoke      # M2-H real pinned ruby-sdk client smoke (MCP_SDK_LIB or recorded checkout; NOT RUN if absent)
```

Product tests live in `test/` as standalone `*_test.rb` entry points —
see [test/protocol/README.md](test/protocol/README.md) for the contract.
Both runners share one discovery rule, bound compile/run waits, and
require each entry's `"<name>: PASS"` sentinel **and** a zero exit
status; `--self-test` on each runner exercises its own failure modes.

Distribution checks (M3-B product artifact, issue #61; report NOT RUN
when the pinned Spinel is absent — the install resolved by
`tools/spinel_pin.sh` from docs/pins/toolchain.json, or a `$SPINEL`
override). `package.sh` requires a clean git tree: the build manifest
inside the package must name the commit the source was built from.
The artifact is `build/dist/mcp-example-server-<RubyMCP::VERSION>-<os>-<arch>.tar.gz`:

```sh
make dist            # compile examples/stdio_server.rb + the product tarball (lib/** + binary + session + manifest)
make dist-inspect    # contents whitelist, sizes, otool -L / ldd shared libs
make dist-smoke      # env -i clean-runtime MCP session against the packaged binary
make dist-verify     # inspect + clean smoke + build-manifest binding + CRuby source-layout run, ONE tarball (what CI runs)
make toolchain-repros # per-platform divergence repros (R01, yield-ensure, I02)
```

The historical M0-F slice machinery is preserved separately for
experiment reproducibility (issue #61): `make slice-dist`,
`slice-dist-inspect`, `slice-dist-smoke`, `slice-dist-measure`,
`slice-dist-verify` — same targets and artifact
(`mcp-slice-server-<ver>-<os>-<arch>.tar.gz`) as before, untouched.

CRuby compatibility checks run on **both** supported series (exact
patches recorded in [docs/pins/toolchain.json](docs/pins/toolchain.json)):

```sh
mise exec ruby@3.4.13 -- make check   # 3.4.x series
mise exec ruby@4.0.10 -- make check   # 4.0.x series, primary development pin
# or, without mise: RUBY=/path/to/ruby make check
```

Semantic comparisons of Spinel language behavior use a **separately
recorded oracle**: CRuby 4.0.10 *invoked with* `--enable-frozen-string-literal`
(ADR 0004 — a runtime feature flag on the standard runtime, matching
the upstream Spinel contribution contract; no separate build is needed):

```sh
RUBY="$(mise exec ruby@4.0.10 -- which ruby)" \
  RUBYOPT="--enable-frozen-string-literal" \
  make spinel-compat-cruby
```

`RUBYOPT` reaches every spawned probe; passing the flag inside `RUBY`
(i.e. `RUBY="ruby --enable-frozen-string-literal"`) also works for the
Makefile targets but is not accepted by tools that exec `RUBY` as a
single path (e.g. `tools/check.rb`).

Record exact versions and report each runtime independently; differing
`inspect` formats across Ruby versions are not automatically compiler
defects. The flagged oracle never replaces the unflagged series checks,
and a latest-stable bump does not implicitly change it. This policy
does not claim a completed CI matrix or a finalized minimum supported
version. See
[ADR 0004](docs/decisions/0004-runtime-compatibility-and-oracles.md)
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

- **Inbound license**: contributions to ruby-mcp are accepted under the
  same dual license as the project, **MIT OR Apache-2.0** (either
  license at the user's option; copyright holder TTBC — see
  [LICENSE-MIT](LICENSE-MIT), [LICENSE-APACHE](LICENSE-APACHE) and
  [NOTICE](NOTICE)). By contributing you agree your contribution may be
  distributed under those terms. Third-party material keeps its own
  license/notice and requires a per-file provenance entry in
  [THIRD_PARTY.md](THIRD_PARTY.md) / [docs/provenance-audit.md](docs/provenance-audit.md).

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
