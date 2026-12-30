# Contributing to ruby-mcp

Thanks for helping improve ruby-mcp. The project is an independent MCP
2025-11-25 stdio tools server library for Ruby, with one source running
on CRuby and compiling with the pinned Spinel toolchain. Please keep
changes focused, explicit and testable, and respect the scope in
[docs/product-direction.md](docs/product-direction.md).

## Inbound license

Contributions to ruby-mcp are accepted under the same dual license as the
project, **MIT OR Apache-2.0** (either license at the user's option;
Copyright (c) 2026 TTBC — see [LICENSE-MIT](LICENSE-MIT),
[LICENSE-APACHE](LICENSE-APACHE) and [NOTICE](NOTICE)). By contributing,
you agree that your contribution may be distributed under those terms.
Third-party material keeps its own license and notice and requires a
per-file provenance entry in [THIRD_PARTY.md](THIRD_PARTY.md) and
[docs/provenance-audit.md](docs/provenance-audit.md). Do not copy
third-party code, tests or fixtures without that record and an explicit
licensing check.

## Development setup

- **Ruby:** CRuby **3.4.x, 4.0.x or 4.1.x** is supported; the pinned
  development runtime is **4.1.0** (`.ruby-version`,
  `docs/pins/toolchain.json`). Install it via
  `mise install ruby@4.1.0` or any equivalent. The Gemfile is
  intentionally empty and the library has zero runtime dependencies
  (only the Ruby standard library `json`).
- **Spinel (optional for CRuby work):** native compilation uses the exact
  pinned compiler recorded in [docs/pins/toolchain.json](docs/pins/toolchain.json)
  (`tools/spinel_pin.sh` resolves its expected path). Native targets
  report `NOT RUN` when the pinned toolchain is absent; `REQUIRE=1`
  makes absence fail closed. Building the pinned compiler requires its
  recorded CRuby 4.0.10 build host (kept separate from the 4.1.0 product
  development runtime) and a C compiler; follow the commands in
  [README.md](README.md#native-compilation-with-the-pinned-spinel-toolchain).
- **No network or paid services** are needed for CRuby checks. Do not
  commit credentials, private paths, internal URLs or local scratch
  files.

## Tests and checks

Run the full CRuby check before opening a pull request:

```sh
make check                     # = ruby tools/check.rb
ruby tools/product_test.rb     # CRuby product tests on their own
```

Supported series checks and the separate Spinel language oracle:

```sh
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make check
mise exec ruby@4.1.0 -- make check
# or without mise: RUBY=/path/to/ruby make check

RUBYOPT=--enable-frozen-string-literal \
  mise exec ruby@4.1.0 -- ruby tools/product_test.rb
```

The frozen-string-literal run is a separate semantic oracle (ADR 0004),
not a replacement for normal CRuby compatibility checks.

Native and distribution checks (pinned Spinel; `NOT RUN` if absent):

```sh
make native-smoke
make native-probes
make native-test REQUIRE=1
make server-test
make sdk-smoke                 # requires a pinned ruby-sdk checkout (MCP_SDK_LIB)
make dist                      # clean git tree required
make dist-inspect
make dist-verify
make dist-clean-runtime REQUIRE=1
```

Product tests are standalone plain-Ruby entry points under `test/` (not
`test/cruby_only/`); each prints `"<name>: PASS"` and exits 0. Tests that
need CRuby-only facilities live in `test/cruby_only/` and are run by
their self-test/check entries. No test framework is a product dependency.
Golden files are authored expectations and must never be regenerated
from current output. New behavior needs tests; a CRuby pass does not
imply a native pass — report each runtime/platform separately, including
honest `NOT RUN` results.

## Bug reports and feature requests

Use the repository's GitHub Issues with the provided templates. A useful
bug report includes:

- ruby-mcp version/commit, Ruby version, OS/architecture and whether you
  used CRuby or a pinned Spinel native binary;
- the exact command/configuration and a minimal LF-delimited JSON-RPC
  session (redact secrets and personal data);
- expected behavior and observed output/exit status;
- relevant stderr/log lines (never paste credentials or private paths).

For a suspected security vulnerability, do **not** open a public issue;
follow [SECURITY.md](SECURITY.md).

## Pull request guidelines

- One coherent change per pull request, sized so a reviewer can hold it;
  reference the issue it implements and explain verification results.
- Keep the protocol core, lifecycle, transport, tool registry, schema
  validation and consumer/domain logic in their documented modules. A new
  consumer tool must not require edits to protocol or transport internals.
- Preserve the static-structure constraints: no `eval`,
  `method_missing`-based dispatch, runtime code generation, dynamic
  requires, `autoload` or reflection-driven handler lookup in `lib/`;
  no engine-specific fork or scope expansion (no HTTP/OAuth/client/
  resources/prompts/sampling/tasks/new protocol generations).
- New dependencies require prior approval through an issue, a licensing
  check ([docs/licensing.md](docs/licensing.md), [THIRD_PARTY.md](THIRD_PARTY.md))
  and a native-compilation review.
- Update public documentation, `CHANGELOG.md` / release notes and the
  API reference when behavior or public surface changes. Breaking changes
  during 0.x must be documented with migration notes.
- Design-changing decisions get an ADR under `docs/decisions/`; result
  records follow [docs/results/TEMPLATE.md](docs/results/TEMPLATE.md) and
  preserve honest statuses (`PASS` / `FAIL` / `COMPILE-FAIL` / `TIMEOUT`
  / `NOT RUN`).

## CI and runner policy

GitHub Actions runs on standard GitHub-hosted runners for the actual
required target architectures: `ubuntu-24.04` (Linux x86-64) and
`macos-15` (macOS 15 arm64). Every leg asserts `uname -s`/`uname -m`
against its expected architecture instead of assuming a label. The
CRuby 3.4.13, 4.0.10 and 4.1.0 scaffold checks (`ruby tools/check.rb`)
run as a parallel Linux matrix and one consolidated macOS arm64 job that
verifies each exact version sequentially with isolated per-version
state, per-version logs/results and fail-closed aggregation
(`scaffold-required`). The pinned-Spinel native and package verification
legs run on both native targets in the native workflow on main merges
and manual dispatch (issue #21 dedup and heavy-leg spend policy
preserved). The Spinel build steps retain the recorded CRuby 4.0.10
build host while verification/wire parity covers 3.4.13, 4.0.10 and
4.1.0. See [docs/ci-runner-policy.md](docs/ci-runner-policy.md) for the
workflow inventory, required contexts, schedule coordination and manual
retry/classification guidance (queued/cancelled/not-run is
infrastructure/unverified, never a compatibility PASS; the upstream
Spinel probe is advisory, not a substitute for mandatory gates).

Workflow security policy:

- least-privilege top-level and job permissions (`contents: read` for
  test/build gates); untrusted pull requests get no write token and no
  persisted checkout credentials;
- all actions are pinned to reviewed full commit SHAs, with bounded
  job timeouts and no dependency caches (no cache identity can drift
  across PRs);
- public test gates require no repository secrets; do not add secrets
  to public test jobs;
- release preparation is dispatch-only and separated from publication
  authority: `preflight`, `build`, `verify`, `readiness` and `promote`
  receive read-only tokens and promote exact verified archive bytes to
  release staging (`SHA256SUMS`, release manifest, approved notices and
  release notes). The separate `publish-draft` job is the only job with
  `contents: write`, requires the protected `release` environment plus
  explicit authorization text for the exact tag/commit, and only creates
  a draft release from those staged bytes. Default dispatch mode is
  `dry-run`; no tag, release, package-registry publication or visibility
  change happens without the maintainer approval required by #73.
