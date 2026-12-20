# Experiment result: M1-F — bounded JSON Schema instance validation

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, and pinned Spinel
`22e95820` (`master-22e95820`) — macOS arm64 locally, plus Linux
x86-64 and darwin-arm64 via manual dispatch (`workflow_dispatch` run
[50674664070](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50674664070)
on branch `issue-28-agent` at head `c4da7a2`; 7/7 PASS on both native
legs, 1 CRuby-only entry excluded). External `json_schemer` oracle
**NOT RUN** — the gem is not installed in the pinned runtimes; it is
not a product dependency and no authored expectation was derived from
it.

Issue: #28 — M1-F: Implement bounded JSON Schema instance validation
for tool arguments and outputs. Delivers
`lib/ruby_mcp/schema/validator.rb` (`RubyMCP::Schema::Validator`) atop
the M1-E declaration boundary (`Definition.declare` /
`Definition.declare_tool_root`).

## Reproduction

- Date, host: 2026-12-20, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Source: branch `issue-28-agent` (base `origin/main` `974692df`; head
  SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-20-m1-f-schema-instance/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-20-m1-f-schema-instance/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-20-m1-f-schema-instance/spinel-version.txt).
- Contract surface (docs/protocol-core.md §8 pc-inst-*):
  `Validator.validate(declaration, instance)` and
  `Validator.validate_tool(declaration, instance)` return `Valid`,
  `Invalid#errors`, `InvalidDefinition{path,reason,kind}`, or
  `BudgetExceeded{unit,limit,path,reason}`. Limits: `MAX_WORK` 5,000
  work units, `MAX_ERRORS` 100 (exactly 100 errors is `Invalid`,
  attempting 101 is `BudgetExceeded`), `MAX_INSTANCE_DEPTH` 100
  containers, `MAX_EVALUATION_DEPTH` 64 schema levels.
- Test provenance:
  [test/schema/validator_test.rb](../../test/schema/validator_test.rb)
  and
  [test/schema/validator_spoof_test.rb](../../test/schema/validator_spoof_test.rb)
  are new product-contract entries with independently authored literal
  expectations from JSON Schema 2020-12 (no third-party fixtures/code
  copied). The class-object spoof regression lives in its own entry
  because the pinned Spinel compiler's whole-program inference loses
  `Class#==` for the outcome classes when a singleton `==` override
  shares a large test file. No external oracle substitute was used.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
mise exec ruby@4.0.10 -- ruby -Ilib test/cruby_only/validator_identity_test.rb
mise exec ruby@3.4.13 -- ruby -Ilib test/cruby_only/validator_identity_test.rb
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | all green incl. 7 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-20-m1-f-schema-instance/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green incl. 7 product entries, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-20-m1-f-schema-instance/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel) | every entry compiled+ran | 7/7 PASS — `validator_test.rb` and `validator_spoof_test.rb` compiled and ran natively | PASS | [native-test-darwin-arm64.log](2026-12-20-m1-f-schema-instance/native-test-darwin-arm64.log), [validator compile](2026-12-20-m1-f-schema-instance/native-test/schema/validator_test.compile.log)/[run](2026-12-20-m1-f-schema-instance/native-test/schema/validator_test.run.log), [spoof compile](2026-12-20-m1-f-schema-instance/native-test/schema/validator_spoof_test.compile.log)/[run](2026-12-20-m1-f-schema-instance/native-test/schema/validator_spoof_test.run.log) logs |
| `make native-smoke` | `smoke: PASS` | PASS | PASS | [native-smoke-darwin-arm64.log](2026-12-20-m1-f-schema-instance/native-smoke-darwin-arm64.log) |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes-darwin-arm64.log](2026-12-20-m1-f-schema-instance/native-probes-darwin-arm64.log) |
| External `json_schemer` oracle | optional CRuby-only cross-check | gem absent in pinned 3.4.13/4.0.10; not a dependency; authored expectations used | NOT RUN | (no oracle artifact; recorded here) |
| CRuby-only identity-hash / crafted-key regression | identity-keyed Hash rejected (duplicate and unique keys); crafted String key with singleton hash/eql? overrides cannot skip property/required lookup | PASS on CRuby 4.0.10 and 3.4.13 (log records both exact commands and `ruby -v`; excluded from product/native gates because pinned Spinel refuses Hash#compare_by_identity and per-object method tables) | PASS | [cruby-only-validator-identity.log](2026-12-20-m1-f-schema-instance/cruby-only-validator-identity.log), [test/cruby_only/validator_identity_test.rb](../../test/cruby_only/validator_identity_test.rb) |
| `make native-test` @ Linux x86-64 (dispatched run) | every entry compiled+ran at the dispatched head `c4da7a2` | `workflow_dispatch` run [50674664070](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50674664070), `blacksmith-2vcpu-ubuntu-2404` leg — 7/7 PASS | PASS @ `c4da7a2` | [native-test.log](2026-12-20-m1-f-schema-instance/linux-x86_64-ci/native-test.log), [validator compile](2026-12-20-m1-f-schema-instance/linux-x86_64-ci/native-test/schema/validator_test.compile.log)/[run](2026-12-20-m1-f-schema-instance/linux-x86_64-ci/native-test/schema/validator_test.run.log), [spoof compile](2026-12-20-m1-f-schema-instance/linux-x86_64-ci/native-test/schema/validator_spoof_test.compile.log)/[run](2026-12-20-m1-f-schema-instance/linux-x86_64-ci/native-test/schema/validator_spoof_test.run.log) logs, [provenance](2026-12-20-m1-f-schema-instance/linux-x86_64-ci/README.md) |
| `make native-test` @ darwin-arm64 (dispatched run) | every entry compiled+ran at the dispatched head `c4da7a2` | same run `50674664070`, `blacksmith-6vcpu-macos-15` leg — 7/7 PASS | PASS @ `c4da7a2` | [native-test.log](2026-12-20-m1-f-schema-instance/darwin-arm64-ci/native-test.log), [validator compile](2026-12-20-m1-f-schema-instance/darwin-arm64-ci/native-test/schema/validator_test.compile.log)/[run](2026-12-20-m1-f-schema-instance/darwin-arm64-ci/native-test/schema/validator_test.run.log), [spoof compile](2026-12-20-m1-f-schema-instance/darwin-arm64-ci/native-test/schema/validator_spoof_test.compile.log)/[run](2026-12-20-m1-f-schema-instance/darwin-arm64-ci/native-test/schema/validator_spoof_test.run.log) logs, [provenance](2026-12-20-m1-f-schema-instance/darwin-arm64-ci/README.md) |

Case coverage (`validator_test.rb`, plus the separate `validator_spoof_test.rb`, executed on all three runtimes):

| Case group | Covered | Result |
| --- | --- | --- |
| Types (`pc-inst-types`) | object/array/string/integer/number/boolean/null, unions, `1.0` integral, fraction vs integer, bool not numeric, null distinct, no coercion | PASS |
| Objects | required absent vs present-null, nested missing/extra keys, `properties`, `additionalProperties` true/false/subschema, boolean subschemas, empty objects | PASS |
| Arrays / values (`pc-inst-values`) | mixed arrays, empty arrays, `items` true/false/schema, min/maxItems, enum/const JSON-semantic equality (nested objects/arrays, key-order-insensitive objects, ordered arrays, bool/number distinction, 1 vs 1.0), finite minimum/maximum, Unicode code-point min/maxLength incl. astral emoji and combining sequence, empty containers | PASS |
| Declaration gate | raw `$ref`/`pattern`/dialect/unknown keywords and malformed/cyclic declarations → `InvalidDefinition` with `kind` invalid/unsupported; `Accepted` path revalidated (incl. forged `Accepted` with unsupported/malformed content rejected); `validate_tool` root type `object` gate | PASS |
| Bounds / precedence (`pc-inst-bounds`) | work boundary 5,000 / one-over; errors 100 `Invalid` / 101 `BudgetExceeded(unit:"errors")`; instance depth 100 / 101; declaration depth 64 accepted / 65 rejected; declaration gate precedes instance admission; domain failure precedes constraint evaluation; deterministic paths/reasons | PASS |
| Instance domain | non-JSON objects, symbols, subclasses, `is_a?`/BasicObject spoofs, Symbol/non-UTF-8 keys, NaN/Infinity, invalid UTF-8 values/keys, cyclic object/array | PASS |
| Class-object spoof (`validator_spoof_test.rb`) | class with singleton `==`/`equal?` cannot impersonate `Definition::Accepted`; class-spoofed String subclass stays outside the JSON domain | PASS |
| Ownership | schema/instance unmutated, accepted schema deep-frozen (`FrozenError` on mutation), defaults not applied, frozen instance accepted, no coercion | PASS |
| Realistic synthetic fixture | domain-neutral tool input schema and structured output schema (declared via `declare_tool_root`): nested properties, filters, labels, enum/const, extra-key rejection, nested array item errors, optional output validation | PASS |

## Compatibility and maintenance cost

- Zero new runtime dependencies; no metaprogramming, eval, regex
  translation, external `$ref` resolution, or engine-specific forks.
- The validator shares the M1-E outcome style (`Valid` / `Invalid` /
  `InvalidDefinition` / `BudgetExceeded`) and evaluates the
  module-owned deep-frozen copy produced by M1-E. Raw declarations and
  the schema carried by a `Definition::Accepted` both pass the M1-E
  gate before evaluation; no unchecked raw-schema or forged-`Accepted`
  path exists.
- Instance admission reads raw values through exact-class checks and
  bound base-class methods (`Hash`/`Array`/`String`/`Kernel`), then
  builds a module-owned canonical copy (plain Strings/Arrays/Hashes,
  `String.new` keys/values) before evaluation — caller containers,
  keys, or values with singleton overrides can never reach evaluation
  or object lookups. Class-object comparisons use built-in class
  receivers (`String.equal?(klass)`, `Definition::Accepted.equal?(klass)`)
  so a class with singleton `==`/`equal?` cannot spoof even under
  Spinel's dynamic-bound-method behavior; `compare_by_identity` hashes
  are rejected as outside the regular JSON-object domain (covered by
  the CRuby-only regression test; the pinned Spinel cannot compile
  `Hash#compare_by_identity`).
- Error paths follow the M1-E dotted diagnostic convention
  (`$.a[0]`, `$.properties.a.type`); they are deterministic
  diagnostics, not a cross-schema equality key.
- Boolean `false` subschemas report `keyword: "false"` at their own
  schema path; instance-domain rejections report `keyword: nil` with
  `schema_path: "$"`.
- The compiled native test emits no Spinel warnings at `22e95820`.

## Bounded conclusion

M1-F's bounded instance evaluator is proven at the pinned toolchains:
the full M1-E accepted keyword subset evaluates with JSON Schema 2020-12
semantics (type/integer/bool distinctions, required absent vs null,
additionalProperties policy, nested arrays/objects, enum/const
JSON-equality, finite bounds, Unicode code-point lengths), invalid or
unsupported declarations never evaluate, explicit work/error/depth
bounds fail closed with authored boundary/one-over evidence, and no
registry/handler/RPC mapping lives in the validator.

Not proven here: M1-G payload/tool metadata contracts (#29), M1-H
integration gate across all M1 components (#30), registration/M2
lifecycle, and external oracle cross-check (gem not installed; not a
product dependency). No oracle disagreement exists to classify because
no oracle run was available.
