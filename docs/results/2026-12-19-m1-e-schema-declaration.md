# Experiment result: M1-E — JSON Schema declaration subset validation

Status: **PASS** on CRuby 4.0.10, CRuby 3.4.13, and pinned Spinel
`22e95820` (`master-22e95820`) — macOS arm64 locally; Linux x86-64
**NOT RUN** locally, **PASS via manual dispatch**: `workflow_dispatch`
run
[50528781798](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50528781798)
on branch `issue-27-agent` at head `e7d38ad` passed the required
product-test step on both native legs (4/4 PASS each).

Issue: #27 — M1-E: Define and validate the supported JSON Schema
declaration subset. Delivers `lib/ruby_mcp/schema/definition.rb`
(`RubyMCP::Schema::Definition`) — the fail-closed declaration boundary
that validates a JSON Schema declaration against the bounded 2020-12
subset in docs/protocol-core.md §8 before registration or
advertisement.

## Reproduction

- Date, host: 2026-12-19, macOS arm64 (Darwin 25.6.0), 8 GB RAM.
- Source: branch `issue-27-agent` (base `origin/main` `5fd4150`; head
  SHA recorded in the PR).
- Toolchain pins: [docs/pins/toolchain.json](../pins/toolchain.json) —
  CRuby development pin 4.0.10, supported series 3.4.x/4.0.x, Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` at
  `~/.local/spinel-master-22e95820/bin/spinel`.
- Runtimes: [cruby-4.0.10-version.txt](2026-12-19-m1-e-schema-declaration/cruby-4.0.10-version.txt),
  [cruby-3.4.13-version.txt](2026-12-19-m1-e-schema-declaration/cruby-3.4.13-version.txt),
  [spinel-version.txt](2026-12-19-m1-e-schema-declaration/spinel-version.txt).
- Contract surface (authored before implementation, per
  docs/protocol-core.md §8 pc-sch-*): `Definition.declare(value)` and
  `Definition.declare_tool_root(value)` return
  `Accepted` / `Invalid` / `Unsupported` — accepted carries a
  deep-frozen, module-owned copy; failures carry a deterministic
  dotted path and a reason. Bounds: `MAX_DEPTH` 64 subschema levels,
  `MAX_SUBSCHEMAS` 10,000 schema nodes, `MAX_JSON_DEPTH` 256 /
  `MAX_JSON_VALUES` 100,000 on the JSON-domain copy pass.
- Test provenance:
  [test/schema/definition_test.rb](../../test/schema/definition_test.rb)
  is a new product-contract entry re-deriving the authored
  `docs/protocol-core/cases.jsonl` pc-sch-* cases as executable
  assertions with literal expectations.
- Exact commands:

```sh
mise exec ruby@4.0.10 -- make check
mise exec ruby@3.4.13 -- make check
mise exec ruby@4.0.10 -- make native-test REQUIRE=1
mise exec ruby@4.0.10 -- make native-smoke
mise exec ruby@4.0.10 -- make native-probes
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` @ CRuby 4.0.10 | all legs green | all green incl. 4 product entries, exit 0 | PASS | [cruby-4.0.10-check.log](2026-12-19-m1-e-schema-declaration/cruby-4.0.10-check.log) |
| `make check` @ CRuby 3.4.13 | all legs green | all green, exit 0 | PASS | [cruby-3.4.13-check.log](2026-12-19-m1-e-schema-declaration/cruby-3.4.13-check.log) |
| `make native-test REQUIRE=1` (pinned Spinel) | every entry compiled+ran | 4/4 PASS — `definition_test.rb` compiled and ran natively | PASS | [native-test-darwin-arm64.log](2026-12-19-m1-e-schema-declaration/native-test-darwin-arm64.log), [definition compile](2026-12-19-m1-e-schema-declaration/definition_test.compile.log)/[run](2026-12-19-m1-e-schema-declaration/definition_test.run.log) logs |
| `make native-smoke` | `smoke: PASS` | PASS | PASS | [native-smoke-darwin-arm64.log](2026-12-19-m1-e-schema-declaration/native-smoke-darwin-arm64.log) |
| `make native-probes` | 6 M0 probes match goldens | 6 PASS | PASS | [native-probes-darwin-arm64.log](2026-12-19-m1-e-schema-declaration/native-probes-darwin-arm64.log) |
| `make native-test` @ Linux x86-64 (dispatched run) | required product-test step at the dispatched head `e7d38ad` | `workflow_dispatch` run [50528781798](https://github.com/ttbc-dev/ruby-mcp/actions/runs/50528781798) at head `e7d38ad` — 4/4 PASS | PASS @ `e7d38ad` | [native-test.log](2026-12-19-m1-e-schema-declaration/linux-x86_64-ci/native-test.log), [definition compile](2026-12-19-m1-e-schema-declaration/linux-x86_64-ci/native-test/schema/definition_test.compile.log)/[run](2026-12-19-m1-e-schema-declaration/linux-x86_64-ci/native-test/schema/definition_test.run.log) logs, [provenance](2026-12-19-m1-e-schema-declaration/linux-x86_64-ci/README.md) |
| `make native-test` @ darwin-arm64 (dispatched run) | required product-test step at the dispatched head `e7d38ad` | same run `50528781798`, `blacksmith-6vcpu-macos-15` leg — 4/4 PASS | PASS @ `e7d38ad` | [native-test.log](2026-12-19-m1-e-schema-declaration/darwin-arm64-ci/native-test.log), [definition compile](2026-12-19-m1-e-schema-declaration/darwin-arm64-ci/native-test/schema/definition_test.compile.log)/[run](2026-12-19-m1-e-schema-declaration/darwin-arm64-ci/native-test/schema/definition_test.run.log) logs, [provenance](2026-12-19-m1-e-schema-declaration/darwin-arm64-ci/README.md) |

Declaration case coverage (all inside `definition_test.rb`, executed
on all three runtimes):

| Case group | Covered | Result |
| --- | --- | --- |
| Acceptance | `{}`, `{"type":"object"}`, union types, items, required, nested properties, enum/const, minimum/maximum (int + float), min/maxLength, min/maxItems, additionalProperties true/false/subschema, boolean subschemas in properties/items, tolerated annotations title/description/default, realistic multi-field tool schema through both `declare` and `declare_tool_root` | PASS |
| Dialect | `pc-sch-default` (absent → 2020-12), `pc-sch-canonical` (canonical URI ± `#`), `pc-sch-other-dialect` (draft-07 → `Unsupported` at `$.$schema`), nested `$schema` → `Unsupported`, non-string `$schema` → `Invalid` | PASS |
| Root rules | `pc-sch-root` — `declare_tool_root` rejects `type:"array"`, union type, absent type; scalar/null/array roots → `Invalid`; boolean root → `Unsupported` (valid-but-outside-subset, `pc-sch-boolean`) | PASS |
| Malformed (pc-sch-malformed) | bad-shape cases covering every supported keyword in a bad shape with deterministic `$.member` paths (type names/unions — incl. the empty `type` union, which the meta-schema's `minItems:1` makes malformed rather than vacuous —, properties, required, additionalProperties, items, enum, minimum/maximum, min*/max* counts — incl. negative and non-integral values —, title/description), deep malformed-subschema path, cyclic input, Symbol keys, non-JSON members (incl. subclass instances and `is_a?`-spoofing objects — domain admission is exact-class/identity only), non-finite numbers | PASS |
| Integer semantics | count keywords accept integral JSON numbers — `minLength: 1.0` (decoded as Float) accepted per JSON Schema integer semantics, alongside Ruby `Integer` | PASS |
| Unsupported (pc-sch-unsupported) | all 33 listed keywords (`$ref`/`$dynamicRef`, `pattern`, `format`, `allOf`/`oneOf`/`anyOf`/`not`, `dependentRequired`, `patternProperties`, `prefixItems`, `contains`, `propertyNames`, `minProperties`/`maxProperties`, `multipleOf`, `uniqueItems`, `if`/`then`/`else`, `$id`/`$anchor`/`$dynamicAnchor`/`$defs`/`$vocabulary`, `$comment`, `readOnly`/`writeOnly`, `examples`, `deprecated`, `content*`) at root and nested; `items` tuple form; spec-valid vacuous values `required:[]`/`enum:[]` (2020-12 permits both — no `minItems` in `stringArray`/`enum`; the subset declines them) | PASS |
| Bounds (pc-sch-bounds) | depth 64 accepted / 65 rejected; subschema count at bound accepted / over bound rejected | PASS |
| Ownership | accepted schema is deep-frozen module-owned copy; caller input unfrozen and unmutated; post-hoc caller mutation cannot reach the copy; `FrozenError` on copy mutation | PASS |

## Compatibility and maintenance cost

- No new runtime dependencies; the JSON-domain copy pass mirrors the
  codec's domain rules locally (schema bounds differ from the codec's
  wire bounds — a documented decision, see the implementation comment).
- Plain frozen outcome classes; no metaprogramming, no eval, no
  regex translation, no external resolution.
- Distinct `Invalid` vs `Unsupported` failure classes are a load-bearing
  contract (`pc-sch-malformed` vs `pc-sch-unsupported`) — spec-valid
  values the subset declines (e.g. `required:[]`, `enum:[]`) land as
  `Unsupported`, never `Invalid`; malformed keyword shapes stay
  `Invalid` (`type:[]` violates the meta-schema's `minItems:1` on the
  array form — it is not vacuous like `required:[]`/`enum:[]`);
  keyword shape is checked
  before position (a non-string `$schema` is `Invalid` even nested).
- The canonical copy admits exact-class JSON values only, and every
  probe on raw input goes through bound base-class implementations
  (`Kernel#class`, `Object#equal?`, `Hash#each`, `Array#each`,
  `String#encoding`/`valid_encoding?`) — no user-overridable method
  runs on an unverified value, so subclass instances, `is_a?`/
  `instance_of?`/`equal?`-spoofing objects, and `BasicObject`
  descendants are all `Invalid`. A singleton override on a plain
  Hash/Array/String instance is instead inert — the bound
  implementations read the object's real contents, so an overridden
  `each` can neither hide members nor fabricate the copy and the
  instance is processed by its real class (a singleton-hidden `$ref`
  still reports `Unsupported` at `$.` + its key, an overridden
  `encoding` cannot forge a rejection — CRuby-only behavior, since
  Spinel rejects per-object method tables at compile time; covered by
  `test/cruby_only/declaration_domain_spoofing_test.rb`); a
  `compare_by_identity` hash whose string-equal-but-distinct keys would
  collapse in the copy is rejected the same way (unrunnable under
  Spinel — such a hash cannot be passed as a value there — but the
  check is live under CRuby, covered by the same
  `test/cruby_only/declaration_domain_spoofing_test.rb`). The non-JSON
  refusal never interpolates the rejected value's class, so a class
  with a raising `to_s` still surfaces as `Invalid`. The accepted copy
  can only carry plain
  `String`/`Hash`/`Array`/`Integer`/`Float`/`true`/`false`/`nil`.
  The member-copy hash is built with `Hash.new` because under Spinel a
  literal-`{}` hash narrows to String-keyed and rejects Hash/Array
  member values at runtime (semantically identical — nil default).
  Future keyword support must land as
  implemented+verified evaluation in M1-F before a keyword may move
  from Unsupported to accepted.
- A schema at the declaration bound (64 subschema levels ≈ 129 JSON
  containers) can exceed the codec's wire bound (`MAX_DEPTH` 100) —
  declaration acceptance does not imply wire-encodability; encoding
  for advertisement fails explicitly at the M1-C boundary, never
  silently. This is a documented interaction, not a defect: the bounds
  are pinned by different contracts (`pc-sch-bounds` vs `pc-json-depth`).

## Bounded conclusion

M1-E's declaration boundary is proven at the pinned toolchains: the
full supported/unsupported keyword matrix, dialect gating, root rules,
bounds, ownership, and deterministic path+reason failures.

Not proven here: instance evaluation (M1-F, #28), Tool metadata
payload wiring (M1-G, #29), registration/advertisement (M2). Linux
x86-64 and darwin-arm64 native legs run via the dispatched native
workflow (run `50528781798` at head `e7d38ad` — the last commit
touching product code or tests; the trailing evidence commit only
adds these logs), evidence under
[linux-x86_64-ci](2026-12-19-m1-e-schema-declaration/linux-x86_64-ci/)
and
[darwin-arm64-ci](2026-12-19-m1-e-schema-declaration/darwin-arm64-ci/).
