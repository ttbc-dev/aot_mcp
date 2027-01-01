# Experiment result: JSON Schema subset expansion feasibility (v0.2.0-I)

Status: **PASS on CRuby 3.4.13 / 4.0.10 / 4.1.0 and the 4.1.0
frozen-string-literal oracle**; **PASS on local pinned Spinel macOS arm64
(macOS 26.7.1, Darwin 25.6.0)** for ref/composition/determinism/negative
bound probes and regexp feature shapes, **FAIL on that platform for
`Regexp.timeout` enforcement**; required native targets **macOS 15 arm64:
NOT RUN**, **Ubuntu 24.04 x86-64: NOT RUN**; native product tests
**NOT RUN** (docs-only change, competing heavy local Spinel compile).
Feasibility recommendation: **GO for bounded non-regexp expansion;
NO-GO for `pattern`/`patternProperties` and `format` assertion semantics
under the pinned Spinel runtime** — details and the keyword matrix are
in [ADR 0011](../decisions/0011-schema-subset-expansion-feasibility.md).

Issue: #113 — `v0.2.0-I`: JSON Schema subset expansion feasibility
investigation. This result records whether a useful expansion of the
bounded JSON Schema 2020-12 subset can be implemented without external
gems and without breaking pinned Spinel native support, and records the
bounded design recommendation. No product source, pin, release or frozen
API was changed.

## Reproduction

- Date and host: 2027-01-01, local host macOS 26.7.1 (Build 25G241),
  Darwin 25.6.0 arm64 (`sw_vers` / `uname -srm` in
  [logs/runtime-versions.log](2027-01-01-schema-subset-expansion-feasibility/logs/runtime-versions.log)).
  This local host is **not** the required macOS 15 arm64 runner; no
  Linux x86-64 runner was used for these issue probe inputs.
- Source: `origin/main` / base commit
  `ca4cf723f3c4d08cb47ffd2c454d4e10ba4b3ce4`; the docs/probe source
  tree at `45aeeaa69ed016db2735a3d8daddb7843aee17ef` (the review-fix
  commit, with logs committed separately as evidence) was clean apart
  from generated evidence logs as recorded in
  [logs/runtime-versions.log](2027-01-01-schema-subset-expansion-feasibility/logs/runtime-versions.log).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  Spinel `master-22e95820` /
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`spinel --version` printed
  `spinel unreleased (22e95820) [apple clang 21.0.0 (cc)]`); CRuby
  support series exactly `3.4.13`, `4.0.10`, `4.1.0` with the separate
  `4.1.0` `--enable-frozen-string-literal` oracle. Exact interpreter
  paths and version output are in
  [logs/runtime-versions.log](2027-01-01-schema-subset-expansion-feasibility/logs/runtime-versions.log).
- Input provenance: six original authored plain-Ruby probe inputs under
  `docs/results/2027-01-01-schema-subset-expansion-feasibility/inputs/`
  (each input is linked in the Observations table).
  No third-party code, tests or fixtures were copied; no product source,
  pins, product tests or goldens were modified. The probe inputs are
  standalone feasibility code, not product tests.
- Exact probe commands (CRuby series and oracle, one combined log per
  runtime under `docs/results/2027-01-01-schema-subset-expansion-feasibility/logs/`;
  each probe was also bounded by `perl alarm 30`):

```sh
INPUTS=docs/results/2027-01-01-schema-subset-expansion-feasibility/inputs
LOGS=docs/results/2027-01-01-schema-subset-expansion-feasibility/logs
run_cruby() {
  version="$1"; label="$2"; shift 2
  ruby_bin=$(mise where ruby@$version)/bin/ruby
  {
    echo "\$ $ruby_bin -v"
    "$ruby_bin" -v
    echo "\$ marker: $@ $ruby_bin -e 'print \"frozen_literal=\"; p \"x\".frozen?'"
    perl -e 'alarm 30; exec @ARGV' -- "$@" "$ruby_bin" -e 'print "frozen_literal="; p "x".frozen?'
    for f in "$INPUTS"/*.rb; do
      name=$(basename "$f")
      echo "=== input=$name"
      perl -e 'alarm 30; exec @ARGV' -- "$@" "$ruby_bin" "$f"
      echo "exit_status=$?"
    done
  } > "$LOGS/$label.log" 2>&1
}
run_cruby 3.4.13 cruby-3.4.13
run_cruby 4.0.10 cruby-4.0.10
run_cruby 4.1.0 cruby-4.1.0
run_cruby 4.1.0 cruby-4.1.0-frozen-string-literal env RUBYOPT=--enable-frozen-string-literal
```

- Exact pinned Spinel commands (each compile bounded by `perl alarm 300`,
  each run bounded by `perl alarm 15`; compile logs, run logs and the
  [summary.log](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/summary.log)
  with elapsed times are under `logs/spinel-macos-arm64/`. The summary
  records the exact absolute tool path and per-input elapsed seconds
  (compiles 0.40–0.78 s, runs 0.35–0.66 s, no timeout).

```sh
INPUTS=docs/results/2027-01-01-schema-subset-expansion-feasibility/inputs
LOGS=docs/results/2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64
SPINEL=/Users/shin/.local/spinel-master-22e95820/bin/spinel
for f in "$INPUTS"/*.rb; do
  name=$(basename "$f" .rb)
  perl -e 'alarm 300; exec @ARGV' -- "$SPINEL" "$f" \
    -o "/tmp/schema113-probe/$name.bin" > "$LOGS/$name.compile.log" 2>&1
  perl -e 'alarm 15; exec @ARGV' -- "/tmp/schema113-probe/$name.bin" \
    > "$LOGS/$name.run.log" 2>&1
done
```

- Complete CRuby checks (each log begins with the recorded invocation,
  `ruby -v`, and a `frozen_literal` marker — `false` for plain runs,
  `true` for the oracle — followed by the exact `make check` output and
  exit status; all 243 checks passed / 0 failed / `check: all green`,
  each bounded by `perl alarm 900`; exact runtime versions are also in
  [logs/runtime-versions.log](2027-01-01-schema-subset-expansion-feasibility/logs/runtime-versions.log)):

```sh
RUBY_3413=/Users/shin/.local/share/mise/installs/ruby/3.4.13/bin/ruby
RUBY_4010=/Users/shin/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY_410=/Users/shin/.local/share/mise/installs/ruby/4.1.0/bin/ruby
make check RUBY="$RUBY_3413"
make check RUBY="$RUBY_4010"
make check RUBY="$RUBY_410"
env RUBYOPT=--enable-frozen-string-literal make check RUBY="$RUBY_410"
```

## Observations

Per-probe/per-platform statuses (PASS / FAIL / COMPILE-FAIL / TIMEOUT /
NOT RUN):

| Probe / check | Expected | CRuby 3.4.13 / 4.0.10 / 4.1.0 / 4.1.0 frozen oracle | Local pinned Spinel macOS arm64 (macOS 26.7.1) | macOS 15 arm64 (required target) | Ubuntu 24.04 x86-64 (required target) | Evidence path |
| --- | --- | --- | --- | --- | --- | --- |
| `bounds_negative.rb` — deep/wide/pattern-length/non-ECMA/external-ref negative controls rejected before expensive work | fixed `error:*` codes, no hang | PASS (identical outputs, exit 0) | PASS (compile 0.775 s, run 0.521 s, identical outputs) | NOT RUN | NOT RUN | [input](2027-01-01-schema-subset-expansion-feasibility/inputs/bounds_negative.rb), [Spinel summary](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/summary.log), [CRuby 4.1.0 log](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0.log) |
| `ref_defs_local.rb` — local `$ref`/`$defs` JSON Pointer, `~0`/`~1`, missing target, external/file/relative rejection, cycle depth | local resolve ok; escaped tokens ok; external/file/relative rejected; cycle depth bounded | PASS (identical outputs, exit 0) | PASS (compile 0.566 s, run 0.349 s, identical outputs) | NOT RUN | NOT RUN | [input](2027-01-01-schema-subset-expansion-feasibility/inputs/ref_defs_local.rb), [Spinel summary](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/summary.log), [CRuby 4.1.0 log](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0.log) |
| `composition_recursion.rb` — `allOf`/`anyOf`/`oneOf`/`not`, nested composition, work/depth guards, false schema | `nested=ok`, deterministic error codes, `work_bound=error:work`, `depth_bound=error:depth` | PASS (identical outputs, exit 0) | PASS (compile 0.633 s, run 0.661 s, identical outputs) | NOT RUN | NOT RUN | [input](2027-01-01-schema-subset-expansion-feasibility/inputs/composition_recursion.rb), [Spinel summary](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/summary.log), [CRuby 4.1.0 log](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0.log) |
| `error_determinism.rb` — insertion-order independent error order, deterministic paths, sanitized text | order stable; nested paths deterministic; secret value not echoed | PASS (identical outputs, exit 0) | PASS (compile 0.714 s, run 0.357 s, identical outputs) | NOT RUN | NOT RUN | [input](2027-01-01-schema-subset-expansion-feasibility/inputs/error_determinism.rb), [Spinel summary](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/summary.log), [CRuby 4.1.0 log](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0.log) |
| `regexp_features.rb` — anchors, classes, flags, lookahead/lookbehind, `\p{L}`, named group, invalid pattern | Ruby regexp feature shapes match/reject; invalid pattern raises | PASS (identical outputs, exit 0) | PASS (compile 0.402 s, run 0.350 s, identical outputs; **shape probe only, not ECMA-262 conformance**) | NOT RUN | NOT RUN | [input](2027-01-01-schema-subset-expansion-feasibility/inputs/regexp_features.rb), [Spinel summary](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/summary.log), [CRuby 4.1.0 log](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0.log) |
| `regexp_timeout.rb` — `Regexp.timeout` setter/getter and timeout on long match | setter accepted; getter `numeric`; timeout raises (`timeout_enforced=true`) | PASS (getter `numeric`, enforced `true`, exit 0) | **FAIL** (compiled/ran exit 0 but getter `nil`, `timeout_enforced=false`; no timeout on 200k-char match; `pathological_bounded=skipped` because timeout was not verified enforced) | NOT RUN | NOT RUN | [input](2027-01-01-schema-subset-expansion-feasibility/inputs/regexp_timeout.rb), [Spinel run log](2027-01-01-schema-subset-expansion-feasibility/logs/spinel-macos-arm64/regexp_timeout.run.log), [CRuby 4.1.0 log](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0.log) |
| Complete `make check` | all legs green | PASS 243/243, exit 0 on all three series and frozen oracle | n/a | n/a | n/a | [3.4.13](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-3.4.13-check.log), [4.0.10](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.0.10-check.log), [4.1.0](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0-check.log), [oracle](2027-01-01-schema-subset-expansion-feasibility/logs/cruby-4.1.0-frozen-string-literal-check.log) |
| Pinned Spinel native product tests on required targets | per-entry PASS or honest NOT RUN | n/a | docs-only change; local full native product suite not run under competing heavy compile | NOT RUN | NOT RUN | (no artifact; recorded here) |

Key observations:

- All five non-timeout probes produced **byte-identical stdout and exit
  status 0** on all four CRuby profiles and the local pinned Spinel
  binary. The Spinel compile/run times were small (≤0.8 s compile,
  ≤0.7 s run), with bounded `alarm` limits and no TIMEOUT.
- `regexp_timeout.rb` is the explicit failed native check: the pinned
  Spinel accepted the setter call, but `Regexp.timeout` read back `nil`
  and a 200,000-character match with a requested 1 µs timeout completed
  without raising; the pathological match block was skipped (not run
  unbounded) because the timeout was not verified enforced. CRuby
  3.4.13/4.0.10/4.1.0 and the frozen oracle all returned `numeric` and
  raised the timeout error on the same probe.
- `regexp_features.rb` confirms only that the pinned Spinel compiles and
  runs common Ruby `Regexp` shapes. It does **not** establish ECMA-262
  semantics: Ruby accepts Ruby-only constructs (for example `\A`/`\z`
  and `(?#...)`), `$` behavior differs around trailing newlines, and
  Unicode/UTF-16/codepoint behavior is not ECMA-262 equivalence. The
  negative-control probe tests declaration-time rejection of non-subset
  pattern shapes without invoking the regexp engine.
- `ref_defs_local.rb`, `composition_recursion.rb` and
  `error_determinism.rb` show that local JSON Pointer traversal, bounded
  composition recursion, work/depth fail-closed guards and deterministic
  sanitized errors are ordinary pure-Ruby behavior that compiles and
  runs identically on pinned Spinel (local macOS arm64) and all required
  CRuby series.
- No network, file schema resolution, external gem, eval or product
  source change was exercised. No golden file was regenerated.

Not proven / remaining evidence gaps (must not be reported as PASS):

- Probe execution on the required **macOS 15 arm64** and **Ubuntu 24.04
  x86-64** targets, and pinned Spinel native product tests on those
  targets, are **NOT RUN** in this issue. The existing native workflow
  does not invoke these issue-specific inputs, and the local host is
  macOS 26.7.1 arm64 with a competing heavy Spinel compile; running an
  unbounded or additional heavy local compile was avoided by resource
  hygiene. A CRuby pass never implies a native pass.
- Full ECMA-262 regexp conformance, regexp backtracking bounds on
  arbitrary patterns, and format-assertion validation were not proven.
  The local `Regexp.timeout` FAIL is a negative result for relying on
  Ruby timeout on pinned Spinel.
- Memory/binary-size deltas for the proposed expansion are estimates;
  no product implementation or measurement was built. The follow-up
  implementation evidence must measure both required targets.
- Real-client/wire parity was not run because this issue changes no
  product source or wire contract.

## Compatibility and maintenance cost

- **CRuby side:** all supported series (3.4.13/4.0.10/4.1.0) and the
  4.1.0 frozen-string-literal oracle pass `make check` and all six probe
  inputs with identical probe output. `tools/check.rb` passed 243
  checks with 0 failures on each.
- **Pinned Spinel side:** local macOS arm64 evidence shows pure-Ruby
  traversal/composition/negative-bound probes compile and run
  identically; simple Ruby regexp shapes compile and run; but
  `Regexp.timeout` is not enforced and no bounded-regexp guarantee can
  be claimed natively. No new gem, parser dependency, interpreter or
  native library is needed for the recommended non-regexp expansion.
- **Maintenance cost of the recommendation:** adding bounded local
  `$ref`/`$defs`, composition and object/array/conditional keywords
  extends the existing declaration/evaluator modules without new public
  dependencies; it requires contract/doc updates (`protocol-core.md` §8,
  `api-reference.md` schema bounds), plain-Ruby authored tests and
  both-target native verification. `pattern`/`patternProperties` and
  format assertion remain explicit unsupported decisions, avoiding a
  silent CRuby-only regexp/timeout dependency.
- Full design, supported/unsupported keyword matrix with work bounds,
  proposed implementation issue list and Maintainer Decision triggers
  are recorded in [ADR 0011](../decisions/0011-schema-subset-expansion-feasibility.md).

## Bounded conclusion

On CRuby 3.4.13/4.0.10/4.1.0 and the 4.1.0 frozen-string-literal oracle,
all six isolated probe inputs pass and the complete check suite is
green. On local pinned Spinel macOS arm64, local `$ref`/`$defs`
traversal, bounded composition recursion, deterministic sanitized
errors and declaration-time negative controls compile/run with outputs
identical to CRuby; simple Ruby regexp shapes compile/run but
`Regexp.timeout` is absent/non-enforcing (FAIL). Required macOS 15 arm64
and Ubuntu 24.04 x86-64 probe runs and native product tests remain
**NOT RUN**.

Recommendation: **GO for a bounded non-regexp JSON Schema subset
expansion** (local `$ref`/`$defs`, `allOf`/`anyOf`/`oneOf`/`not`,
object/array/conditional/numeric keyword additions, annotation-only
`format`) and **NO-GO for `pattern`/`patternProperties` and format
assertion** under the current pinned Spinel scope; the exact matrix,
bounds, follow-up issue list and Maintainer Decision triggers are in
[ADR 0011](../decisions/0011-schema-subset-expansion-feasibility.md).
Next action: maintainer disposition of ADR 0011 and its triggers before
creating expansion implementation issues; do not implement product
behavior from this investigation issue.
