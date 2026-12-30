# Spinel upstream compatibility lane

Status: advisory compatibility verification lane (issue #105). The exact
committed Spinel pin in [pins/toolchain.json](pins/toolchain.json) and the
mandatory pinned native/release gates remain authoritative and unchanged.
This lane only detects upstream movement early and gathers evidence for a
reviewed compiler-pin update. It never promotes upstream source or build
outputs, never creates tags or releases, never uploads packages and never
posts to upstream repositories.

## Supported tracks and policy

| Track | ruby-mcp source | Spinel compiler | Cadence / role |
| --- | --- | --- | --- |
| Pinned (existing, mandatory) | main / frozen candidate as applicable | exact committed pin in [pins/toolchain.json](pins/toolchain.json) | existing mandatory CI and release gates, unchanged |
| Upstream master (advisory) | main | `matz/spinel` master HEAD resolved once to a full commit SHA per run | daily scheduled discovery/verification plus manual dispatch |
| Upstream stable release (advisory) | main | latest non-draft/non-prerelease `matz/spinel` release tag resolved once to its exact commit SHA | weekly scheduled discovery plus manual dispatch; current exact-tuple evidence can skip repeated builds |
| Published-tag probe (manual, advisory) | latest published `vX.Y.Z` ruby-mcp tag | chosen master/stable upstream resolution or explicit full SHA | manual `workflow_dispatch` only |

The workflow is
[.github/workflows/spinel-compatibility.yml](../.github/workflows/spinel-compatibility.yml).
It runs on:

- daily staggered schedule `17 4 * * *` (upstream master);
- weekly Monday schedule `43 6 * * 1` (upstream stable release);
- `workflow_dispatch` with inputs `track`, `source_mode`
  (`main`/`published-tag`/`explicit`), `source_ref`, `upstream_sha`
  (optional full 40-hex manual selection) and `force_verify`.

There are no `push`, `pull_request` or `pull_request_target` triggers.
A single concurrency group serializes runs with `cancel-in-progress: false`
so a second dispatch queues instead of overlapping or cancelling evidence
mid-run. Jobs have bounded timeouts (`discover` 10 min, `probe` 60 min,
`summary` 10 min), use only standard GitHub-hosted `ubuntu-24.04`
(Linux x86-64) and `macos-15` (macOS 15 arm64) runners, and assert
`uname -s`/`uname -m` against the expected architecture on every job.

### Upstream resolution and no fallback

`tools/spinel_compat.rb discover` resolves ruby-mcp source and the
upstream Spinel target exactly once in the discovery job:

- master: `git ls-remote` resolves `refs/heads/master` to one full commit
  SHA;
- stable: the latest non-draft/non-prerelease GitHub release is resolved
  by tag to one full commit SHA (annotated tags are peeled to the commit);
- manual `upstream_sha`: accepted only as a full 40-hex commit;
- ruby-mcp `main`, latest published `vX.Y.Z` tag or a validated explicit
  ref is resolved to an exact source commit and tree before the platform
  jobs start.

The discovery job writes one immutable metadata document and shares the
resolved `source_sha` and `upstream_sha` with both platform jobs. Platform
jobs check out the resolved ruby-mcp source commit, fetch only the exact
resolved upstream commit (`git fetch --depth 1 origin <sha>`), verify the
real `HEAD` equals that SHA and never check out a floating branch/tag after
resolution. Discovery never falls back to the committed pin: if release
lookup, `git ls-remote` or ref resolution fails, the discovery job fails
with a distinct `infrastructure_setup` classification and no platform
verification runs.

Recorded metadata includes the track, upstream repository/tag (when
applicable)/ref/commit and resolution timestamp, ruby-mcp source
mode/ref/commit/tree, runner label and actual `uname` architecture,
supported CRuby versions with resolved paths/version output, Spinel build
host version and oracle invocation, compiler dependency versions
(`PRISM_VERSION`/`RBS_VERSION` from the selected upstream `Makefile`),
compiler `--version` output, start/finish timestamps and the committed
pin for comparison only.

## Toolchain reuse and experimental compiler override

The probe reuses existing verification tooling and shared product tests:

- `tools/native_test.rb --require` compiles and runs every
  `test/**/*_test.rb` product test under the selected upstream Spinel;
- `tools/native_quickstart_check.rb --require` compiles and runs both the
  reference example (`examples/stdio_server.rb`) and the independent
  quickstart example (`examples/quickstart_server.rb`) from a fresh
  `git archive` checkout;
- `make native-smoke` compiles and runs `test/smoke_test.rb`;
- `make wire-test` runs the authored CRuby/native wire matrix and verifier
  negative controls for each pinned supported CRuby;
- `tools/product_test.rb` runs the shared product contract tests on every
  pinned supported CRuby plus the frozen-string-literal semantic oracle;
- `tools/spinel_compat.rb standalone` compiles the reference example and
  executes it with `env -i`, an empty `PATH`, a throwaway `HOME`, outside
  the checkout and verifies the MCP replies semantically with
  `tools/verify_session.rb --profile product`, confirming standalone
  execution without an installed CRuby.

The experimental compiler override is explicitly scoped to the probe: the
upstream Spinel compiler is built in `$RUNNER_TEMP/spinel-compat/src`,
installed under `$RUNNER_TEMP/spinel-compat/prefix`, and passed explicitly
as `SPINEL=<path>` or `--spinel <path>` to the existing tools. Nothing in
this lane edits `docs/pins/toolchain.json`, changes the mandatory
`native.yml`/`release.yml` gates, or treats the upstream compiler as a
trusted pin. The committed pin is recorded in observations for comparison
only.

### CRuby matrix and distinct Spinel build host

The supported product CRuby matrix is read from
[pins/toolchain.json](pins/toolchain.json) (`cruby.supported_series` plus
the development pin; currently 3.4.13, 4.0.10 and 4.1.0). The workflow
provisions the exact pinned patches and fails closed if the pinned matrix
and probed patch paths do not match. The separate frozen-string-literal
oracle is `4.1.0 --enable-frozen-string-literal`. The Spinel build host
stays CRuby 4.0.10.

Building upstream Spinel has a distinct host requirement: the Spinel
`Makefile` performs Ruby shell-outs, so the build host must provide the
recorded CRuby Spinel build host (currently 4.0.10; kept separate from
the 4.1.0 product development pin and recorded as
`cruby.build_host_version`). Each Spinel build step verifies the resolved
`ruby` is that executable, prepends `dirname "$RUBY_40"` to PATH, clears
`GEM_HOME`/`GEM_PATH`, and asserts `RUBY_VERSION == "4.0.10"` before
running `make`. The build host must also provide a C compiler, `make`,
`curl` and `tar`. That build-host requirement is not the product support
matrix and is recorded separately in every observation.

**Matrix maintenance (#103/#109):** the lane provisions the current
pinned `3.4.13`/`4.0.10`/`4.1.0` matrix, matching the #103 support policy
and the #109 consolidated scaffold coverage. When the pins matrix changes,
update the workflow's Ruby provisioning steps, the `decide`
`--cruby-supported` value/list and the fake-Ruby fixtures alongside it;
the record step fails closed with `cruby_matrix` failure rather than
claiming a PASS for a missing series.

Full packaging, distribution and release validation remains required for
pin promotion and any publication; this lane is lighter than `make dist` /
release candidate verification and never substitutes for it.

## Stable/master skip, manual force re-verification and ledger

The advisory lane records the last successful observation/verification in
[docs/compatibility/last-known-verified.json](compatibility/last-known-verified.json).
The ledger is maintainer-updated through a reviewed pull request after
reviewing evidence from both required native targets; the scheduled
workflow has read-only permissions and never writes the repository.

The exact verification tuple is:

- ruby-mcp source commit/tree;
- upstream Spinel repository/SHA/tag/ref;
- target platform (`linux-x86_64` or `darwin-arm64`);
- pinned supported CRuby versions, Spinel build-host version and oracle;
- upstream compiler dependency versions (`prism`, `rbs`);
- tooling digest over the harness, Makefile and pins file.

Before building, each platform job calls `tools/spinel_compat.rb decide`.
It skips the expensive build/verification steps only when the ledger has a
`PASS` entry for the exact current tuple whose `verified_at` is within the
track policy age (`master_max_age_days: 2`, `stable_max_age_days: 30`).
A skipped check is recorded as `SKIPPED` and is never presented as a new
`PASS`. `force_verify=true` bypasses the skip and re-runs full
verification. Missing or stale exact-tuple evidence runs verification and
reports the staleness; a malformed ledger fails closed.

Every run reports the last known verified revision for the track, its age,
whether it is stale, and whether the current upstream revision differs
from it. Click **Spinel upstream compatibility (advisory)** in GitHub
Actions, read the `spinel-compat-summary` artifact / job summary, or run
the status command locally. A skipped or stale result, or a gap where
upstream moved without a recorded verification, is never a claim of
continuous successful compatibility. Until a verification is recorded,
the ledger explicitly reports no known verified master/stable revision.

## Evidence retention, sanitization and failure classification

Each target uploads `spinel-compat-evidence-<target>` (14-day retention)
with `observation.json` and sanitized bounded logs; the summary job uploads
`spinel-compat-summary` (14-day retention); discovery uploads
`spinel-compat-discovery`. Raw logs stay in the ephemeral runner workspace.
Uploaded logs are path/token-sanitized, truncated to at most 16 KiB per
file and 512 KiB total, with original/kept byte counts and truncation
flags recorded. No repository/environment secrets are used.

Every non-PASS observation records a classification:

- `upstream_compiler_runtime_dependency` — upstream compiler build/
  dependency/compile/runtime regression, or a native-only failure while
  the same source passes all CRuby legs;
- `ruby_mcp_or_tooling` — CRuby product/oracle/wire-harness failure,
  ledger/matrix/tooling mismatch, or a tooling defect;
- `runner_network_capacity_timeout` — runner architecture mismatch,
  network/DNS/registry transient, capacity cancellation or timeout;
- `infrastructure_setup` — upstream/release/source discovery or fetch
  setup failure and missing-evidence/unknown setup outcomes (the distinct
  discovery/setup failure required by the lane).

An observed failure is never conflated with queued/skipped/cancelled/
unknown states: `PASS`, `FAIL`, `TIMEOUT`, `SKIPPED`, `CANCELLED`,
`PARTIAL` (some targets skipped and others verified, not a full PASS) and
`UNKNOWN` (missing observations/no verdict) are distinct statuses in the
summary artifact. A cancelled macOS job is reported as `CANCELLED` rather
than a test failure. GitHub-hosted macOS arm64 acquisition can still delay
or cancel a scheduled run; timeouts are bounded, upstream network lookup
retries are bounded (three attempts), and a manual dispatch can be retried
after a capacity cancellation. A queued/cancelled/not-run scheduled run
is infrastructure/unverified and never a compatibility PASS. No unbounded
retry or automatic upstream issue posting exists. See
[ci-runner-policy.md](ci-runner-policy.md) for the shared workflow
inventory, stagger/retry guidance and the mandatory-vs-advisory split
(scaffold/native/release gates remain mandatory; this probe stays
advisory and is not a required status check).

Failure behavior: a discovery failure fails the discovery job with
`infrastructure_setup`; a real target failure fails the probe job after
writing/uploading the sanitized observation; the summary job runs with
`if: always()`, reports target statuses/last-known-verified/gap, and fails
for `FAIL`/`TIMEOUT`/`UNKNOWN` so a run cannot look green with missing
evidence. Notifications use GitHub Actions run/job status and the summary
artifact; no external notification, auto-merge, tag, upload or publish
step exists.

## Triage procedure

1. Confirm the failure against the known-good committed pin: run the same
   checks with `SPINEL=$(./tools/spinel_pin.sh --bin)` and the pinned
   workflow/equivalent commands. This lane never relaxes or silences a
   failing test.
2. Read the summary artifact and sanitized observation logs. Record the
   exact upstream SHA/tag, ruby-mcp source commit/tree, runner/OS/arch,
   CRuby versions, compiler deps and expected vs actual output.
3. Identify the first failing upstream revision when practical: bisect
   between the known-good pin/previous verified revision and the failing
   upstream commit using the same build/probe commands with explicit full
   SHAs; absence of bisect evidence is recorded honestly.
4. Build a minimal reproducer (smallest Ruby program or product test plus
   exact commands and versions) and classify it as upstream compiler/
   runtime/dependency regression, ruby-mcp/tooling issue, or runner/
   network/capacity/timeout. Do not edit tests to hide a divergence.
5. For an upstream defect, search existing `matz/spinel` issues and link
   or propose a new upstream issue with exact versions, expected/actual
   output and the minimal reproducer. Do not post automatically; the
   maintainer submits upstream reports. For a ruby-mcp/tooling issue open
   a project issue with the sanitized evidence.
6. Re-run with `workflow_dispatch` and `force_verify=true` after a fix or
   for manual confirmation; review and update the ledger only from PASS
   evidence for both targets.

## Manual pin promotion path

Latest master and the latest stable release are candidates, not
automatically trusted pins.

1. Review PASS observations and the summary for both `linux-x86_64` and
   `darwin-arm64` on one exact source tree/compiler tuple; resolve any
   triage findings.
2. Update the ledger through a reviewed pull request using only PASS
   evidence from both required targets:
   ```sh
   ruby tools/spinel_compat.rb update-ledger \
     --ledger docs/compatibility/last-known-verified.json \
     --track stable \
     --run-url "<actions run url>" \
     --evidence-artifact "spinel-compat-evidence-<run id>" \
     --observation "linux-x86_64=<downloaded observation.json>" \
     --observation "darwin-arm64=<downloaded observation.json>" \
     --require-targets linux-x86_64,darwin-arm64
   ```
   `update-ledger` refuses non-PASS/SKIPPED/missing-target evidence and
   never edits `docs/pins/toolchain.json`.
3. Separately prepare a pin-promotion pull request changing
   `docs/pins/toolchain.json` (exact full commit/tag/version/build notes;
   record an ADR deviation if upstream is untagged) and run the complete
   mandatory verification: `make check` on all supported CRuby versions,
   the mandatory pinned `native.yml` legs, full native distribution/
   packaging verification (`make dist`, `make dist-verify`,
   `tools/dist_verify.sh --require`, native product tests, wire parity,
   clean-runtime) and, if releasing, the full release candidate/release
   contract validation.
4. Maintainer review and approval are required. There is no auto-merge,
   tag creation, GitHub release, RubyGems upload or publication in this
   lane. Never promote upstream-generated binary artifacts directly into a
   release; releases must be rebuilt and verified from the exact reviewed
   commit through the project's release gates.

## Manual reproduction commands

Resolve and inspect upstream/source once:

```sh
ruby tools/spinel_compat.rb discover \
  --repo . \
  --event-name workflow_dispatch --dispatch-track stable \
  --source-mode main \
  --out .tmp/compat-discovery.json
```

Run a manual dispatch (master or stable; optional published-tag source and
full-SHA upstream selection; force rebuild):

```sh
gh workflow run spinel-compatibility.yml \
  -f track=stable -f source_mode=main
gh workflow run spinel-compatibility.yml \
  -f track=master -f source_mode=published-tag -f force_verify=true
gh workflow run spinel-compatibility.yml \
  -f track=master -f source_mode=explicit -f source_ref=<safe-ref-or-40hex> \
  -f upstream_sha=<full-40hex-sha>
```

Local decision/status/standalone checks (no network for decision):

```sh
ruby tools/spinel_compat.rb status \
  --ledger docs/compatibility/last-known-verified.json
ruby tools/spinel_compat.rb decide \
  --repo . --ledger docs/compatibility/last-known-verified.json \
  --track stable --target linux-x86_64 \
  --upstream-sha <full-40hex-sha> --upstream-ref master \
  --source-ref main --source-sha <full-40hex-sha> \
  --source-tree <git-tree-sha> --upstream-src /path/to/spinel-src \
  --cruby-supported 3.4.13,4.0.10,4.1.0 --cruby-build-host 4.0.10 \
  --cruby-oracle "4.1.0 --enable-frozen-string-literal" \
  --out .tmp/decision.json
ruby tools/spinel_compat.rb standalone \
  --root . --spinel /path/to/experimental/spinel
```

Local reproduction of the full probe follows the same build/tool commands
used by the workflow:

```sh
set -eu
SRC=$HOME/.local/src/spinel-upstream
PREFIX=$HOME/.local/spinel-upstream
RUBY_40=${RUBY_40-$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby}
git init "$SRC"
git -C "$SRC" remote add origin https://github.com/matz/spinel.git
git -C "$SRC" fetch --depth 1 origin <resolved-40hex-sha>
git -C "$SRC" checkout FETCH_HEAD
# Mirror the workflow build steps: isolate the recorded CRuby 4.0.10
# build host (unset GEM env, prepend its bin to PATH, fail closed).
[ -n "$RUBY_40" ] || { echo "CRuby 4.0.10 build-host path is empty" >&2; exit 1; }
(
  set -eu
  unset GEM_HOME GEM_PATH
  export PATH="$(dirname "$RUBY_40"):$PATH"
  ruby -e 'abort "Spinel build host is #{RUBY_VERSION}, expected 4.0.10" unless RUBY_VERSION == "4.0.10"'
  cd "$SRC"
  make deps
  make -j1
  make install PREFIX="$PREFIX"
) || exit 1
SPINEL="$PREFIX/bin/spinel"
ruby tools/product_test.rb
RUBYOPT=--enable-frozen-string-literal ruby tools/product_test.rb
ruby tools/native_test.rb --require --spinel "$SPINEL"
make native-smoke SPINEL="$SPINEL"
ruby tools/native_quickstart_check.rb --require --spinel "$SPINEL" --ref HEAD
make wire-test SPINEL="$SPINEL"
ruby tools/spinel_compat.rb standalone --root . --spinel "$SPINEL"
```

## Security controls for moving upstream source

- Trigger surface is limited to staggered schedule and validated manual
  dispatch; untrusted pull requests or pushes cannot run the lane.
- Jobs run only on ephemeral standard GitHub-hosted runners with
  top-level and per-job `contents: read` permissions; no repository or
  environment secrets, no protected release environment, no release/
  deploy credentials and no write tokens are configured.
- Actions are pinned to full reviewed commit SHAs; no dependency cache
  action/cache configuration is used, so untrusted upstream bytes cannot
  contaminate a shared trusted release cache.
- Manual inputs are validated (track enum, safe ref pattern, full 40-hex
  SHA), and upstream tags/JSON responses are validated before use.
- Upstream source, logs and generated artifacts are untrusted evidence;
  they are never promoted directly to a release, never uploaded as
  release assets and never merged/auto-published.
