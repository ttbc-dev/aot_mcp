# ADR 0011 — JSON Schema subset expansion feasibility and bounded design

Status: **proposed decision/design record**, recorded 2027-01-01 for
issue #113 (`v0.2.0-I`); maintainer v0.2.0 disposition approved
2027-01-02: deferral beyond v0.2.0 to v0.3.0 or later, with the bounded
non-regexp expansion not implemented in v0.2.0 and `pattern`/
`patternProperties` NO-GO maintained (see the maintainer decision record
below). The investigation recommends **GO for a bounded,
non-regexp subset expansion** and **NO-GO for `pattern` /
`patternProperties` (ECMA-262 regexp assertions) and `format` assertion
semantics** under the pinned Spinel runtime. This ADR changes no product
source, compiler pin, release artifact or frozen public API; creating
implementation issues is gated on maintainer acceptance of this record
and the triggers under "Maintainer Decision triggers".

Evidence: [result doc](../results/2027-01-01-schema-subset-expansion-feasibility.md)
and tracked inputs/logs under
`docs/results/2027-01-01-schema-subset-expansion-feasibility/inputs/`
and `.../logs/` (each cited probe input/log resolves from the result doc).
Existing contract: [protocol-core.md](../protocol-core.md) §8,
[api-reference.md](../api-reference.md) "Schema representation and
bounds", [ADR 0004](0004-runtime-compatibility-and-oracles.md).

## Context and evidence

M1-E/M1-F implemented a deliberately bounded JSON Schema 2020-12 subset
with zero runtime dependencies. The 2025-11-25 and 2026-07-28 MCP
specifications require 2020-12 handling, explicit rejection of
unsupported dialects/keywords, bounded handling of composition keywords
and no network `$ref` resolution. The official Ruby SDK depends on
`json_schemer` + `regexp_parser`, which the pinned Spinel AOT compiler
cannot compile; aot_mcp keeps the no-interpreter, zero-gem posture.

Isolated probes (original plain-Ruby inputs, no product code) were run
on the supported CRuby series and their 4.1.0 frozen-string-literal
oracle, and compiled/run with pinned Spinel on the local macOS arm64
host (macOS 26.7.1, Darwin 25.6.0):

| Probe area | CRuby 3.4.13 / 4.0.10 / 4.1.0 / oracle | Pinned Spinel local macOS arm64 | Required native targets |
| --- | --- | --- | --- |
| Local `$ref` / `$defs` JSON Pointer traversal, escapes, external/file/relative rejection, recursive cycle depth guard | PASS | PASS | macOS 15 arm64 NOT RUN; Ubuntu 24.04 x86-64 NOT RUN |
| `allOf` / `anyOf` / `oneOf` / `not` bounded recursion, work/depth exhaustion, deterministic codes | PASS | PASS | macOS 15 arm64 NOT RUN; Ubuntu 24.04 x86-64 NOT RUN |
| Deterministic error order independent of insertion order, deterministic paths, sanitized failures | PASS | PASS | macOS 15 arm64 NOT RUN; Ubuntu 24.04 x86-64 NOT RUN |
| Negative controls: depth/count/pattern-length rejection before regexp work, external ref rejection | PASS | PASS | macOS 15 arm64 NOT RUN; Ubuntu 24.04 x86-64 NOT RUN |
| `Regexp` anchors, character classes, Unicode `\p{L}`, lookahead/lookbehind, named group, flags, invalid-pattern rejection | PASS | PASS (shape probe only; not ECMA-262 conformance) | macOS 15 arm64 NOT RUN; Ubuntu 24.04 x86-64 NOT RUN |
| `Regexp.timeout` API/accessor and enforcement on a long match with a 1 µs timeout | PASS (getter numeric; timeout raised) | **FAIL** (getter `nil`; no timeout raised on a 200k-character match) | macOS 15 arm64 NOT RUN; Ubuntu 24.04 x86-64 NOT RUN |
| Complete `make check` on each CRuby series and the 4.1.0 frozen oracle | PASS (check logs tracked) | n/a | Native product tests NOT RUN (docs-only change; competing heavy local Spinel compile) |

These are local feasibility observations, not a product compatibility
claim. The required macOS 15 arm64 and Ubuntu 24.04 x86-64 native
probe legs were **NOT RUN**; simple Ruby `Regexp` success is **not**
presented as ECMA-262 support. Specifically, Ruby's engine accepts
Ruby-only syntax (`\A`/`\z`, inline comments, named groups, etc.), matches
`$` before a trailing newline in the probe shape, and implements character
semantics differently from ECMA-262; a pattern accepted by Ruby cannot
automatically be advertised as valid JSON Schema `pattern`.

The decisive native observation is that the pinned Spinel accepts
`Regexp.timeout = ...` without raising, but `Regexp.timeout` reads back
`nil` and no timeout is enforced on the probe's long match. Relying on
`Regexp.timeout` for bounded pattern evaluation would therefore be a
silent CRuby-only guarantee. The negative-control probe also shows that
bounded declaration gates can reject over-length and non-subset pattern
shapes without invoking the regexp engine.

## Current subset baseline (inventory)

As of source base `ca4cf723f3c4d08cb47ffd2c454d4e10ba4b3ce4`:

- `AotMCP::Schema::Definition` (`lib/aot_mcp/schema/definition.rb`):
  - Assertions (`ASSERTION_KEYWORDS`, lines 85–88): `type` (including
    union arrays), `properties`, `required`, `additionalProperties`
    (boolean or subschema), `items` (single schema only),
    `enum`, `const`, `minimum`/`maximum`, `minLength`/`maxLength`,
    `minItems`/`maxItems`.
  - Tolerated annotations (`ANNOTATION_KEYWORDS`, line 89):
    `title`, `description`, `default`, root `$schema` (canonical 2020-12
    URI with or without `#`).
  - `walk_schema` / `check_assertion` / `check_type` / `check_annotation`
    (lines 187–343): every member key outside the two sets is
    `Unsupported` (valid-but-unsupported), bad keyword shapes are
    `Invalid`, and `$schema` shape is checked before position. Boolean
    schemas are accepted in subschema positions; boolean roots are
    `Unsupported`; `declare_tool_root` additionally requires root
    `type: "object"`. `required: []`, `enum: []` and `items` array form
    are explicitly `Unsupported`.
  - Declaration bounds (lines 68–71, 386, 452–453): `MAX_DEPTH = 64`
    subschema levels, `MAX_SUBSCHEMAS = 10_000`, `MAX_JSON_DEPTH = 256`
    containers, `MAX_JSON_VALUES = 100_000`; JSON-domain exact-class
    admission and a deep-frozen owned copy; no network/file resolution,
    no regexp translation, no eval, no external gems.
- `AotMCP::Schema::Validator` (`lib/aot_mcp/schema/validator.rb`):
  - Fixed evaluation order (`KEYWORD_ORDER`, lines 97–100): `type`,
    `enum`, `const`, `minimum`, `maximum`, `minLength`, `maxLength`,
    `minItems`, `maxItems`, `required`, `properties`,
    `additionalProperties`, `items`; dispatch in `check_keyword`
    (lines 410–442) and per-keyword checks (lines 444–680).
  - Outcomes (`Valid`, `Invalid#errors`, `InvalidDefinition#kind`,
    `BudgetExceeded#unit`), precedence (declaration gate → instance
    admission → evaluation), purity/no mutation/no coercion/no defaults,
    and bounds: `MAX_EVALUATION_DEPTH = 64`, `MAX_INSTANCE_DEPTH = 100`,
    `MAX_WORK = 5_000`, `MAX_ERRORS = 100`.

Any expansion must preserve these M1-E/M1-F outcomes for existing
declarations and instances. The proposed fixed keyword order therefore
appends new keywords after the existing prefix rather than reordering
it.

## Decision

### Recommendation

1. **GO — bounded non-regexp expansion.** Local `$ref`/`$defs`,
   composition (`allOf`/`anyOf`/`oneOf`/`not`), extra object/array/
   conditional/numeric keywords, and annotation-only `format` are
   implementable in plain Ruby with no external gems and with unchanged
   work/error/depth fail-closed bounds. The probe evidence is consistent
   across the supported CRuby series/oracle and pinned Spinel local
   macOS arm64; implementation issues must still pass both required
   native targets before release.
2. **NO-GO — `pattern` and `patternProperties` (ECMA-262 regexp
   assertions) in the v0.2.0 scope.** Keep both explicitly `Unsupported`.
   Ruby `Regexp` is not an ECMA-262 implementation, and pinned Spinel
   does not enforce `Regexp.timeout`. A full ECMA-262 bounded engine or
   a restricted pure-Ruby matcher is a separate, larger decision; it
   must not be slipped in as a routine keyword addition or made
   CRuby-only. `patternProperties` follows the same decision because it
   uses the same regexp assertion semantics.
3. **GO — `format` as an annotation only.** Under the 2020-12 default
   format-annotation vocabulary, accept a string `format` member and do
   not reject instances on it; unknown format names are accepted as
   annotations. `format` **assertion** semantics and `$vocabulary` remain
   explicitly unsupported. No bounded format-validation claim is made.
4. **NO-GO — remote/URI/file `$ref`, `$id`/`$anchor`/dynamic references
   and network schema resolution.** Only same-declaration JSON Pointer
   fragments are supported; all other reference forms are explicitly
   rejected. No network or file access is ever performed.
5. **NO-GO / deferred — `unevaluatedProperties`,
   `unevaluatedItems`, `contentSchema`, other dialects and remaining
   meta/identifier keywords.** Keep them explicit `Unsupported` in this
   expansion; revisit only with a separate decision.

### Proposed supported/unsupported keyword matrix

All new keywords are appended to the existing M1-E/M1-F contract. The
existing M1 keyword behavior, outcomes, wire mapping and error format
stay unchanged for the M1 subset.

| Keyword / behavior | Proposed classification | Bounded rule / work units | Notes |
| --- | --- | --- | --- |
| `type`, `properties`, `required`, `additionalProperties`, `items` (single schema), `enum`, `const`, `minimum`, `maximum`, `minLength`, `maxLength`, `minItems`, `maxItems` | Supported (unchanged) | Existing M1-E/M1-F bounds unchanged | Relative order prefix preserved; `items` array form stays `Unsupported` (draft-07 tuple; 2020-12 uses `prefixItems`) |
| `title`, `description`, `default`, root `$schema` | Supported annotations (unchanged) | Existing JSON-domain/declaration bounds | Canonical 2020-12 only |
| `$defs` | Supported (new) | Each `$defs` value is a schema node counted by `MAX_DEPTH` / `MAX_SUBSCHEMAS`; no extra resolution I/O | Container for local references; still no file/network lookup |
| `$ref` (local `#` / `#/<JSON Pointer>` only) | Supported (new) | Each reference follow and each JSON Pointer token step consumes 1 work unit; each follow increments evaluation depth; cycles fail at `MAX_EVALUATION_DEPTH` / `MAX_WORK`; `~1`/`~0` unescaped deterministically | Sibling keywords are evaluated in fixed order; no `$id`, `$anchor`, `$dynamicRef`, `$vocabulary`; external/file/relative refs are `Unsupported`; malformed pointer/missing local target is `Invalid` |
| `allOf` | Supported (new) | Each branch schema evaluation consumes normal schema-node/work units; errors collected up to `MAX_ERRORS` | All branches evaluated in declaration order |
| `anyOf` | Supported (new) | Each branch evaluation consumes work; stop on first match or evaluate all for deterministic no-match error; single bounded `anyOf` error on no match | Deterministic fixed error text/path; no branch error amplification beyond bound |
| `oneOf` | Supported (new) | All branches evaluated to count matches; work bounded; single bounded `oneOf` error for zero/multiple matches | Matched count not echoed from instance values |
| `not` | Supported (new) | One subschema evaluation consumes work/depth; subschema errors are not emitted; valid subschema emits one `not` error | Budget errors propagate fail-closed |
| `minProperties`, `maxProperties` | Supported (new) | Non-negative integer shapes (integral Float accepted like existing counts); one check consumes 1 work unit | Non-object instances ignored |
| `uniqueItems` | Supported (new) | Pairwise JSON-semantic equality; each pair comparison consumes 1 work unit plus nested equality steps; O(n²) capped by `MAX_WORK` → `BudgetExceeded(unit: "work")` | Fail closed on exhaustion; deterministic error at `uniqueItems` path |
| `multipleOf` | Supported (new) | Positive finite number shape; one check consumes 1 work unit; integer path exact, finite-float policy pinned with tests in the implementation issue (no hidden tolerance) | Reject non-positive/non-finite declaration values; non-number instances ignored |
| `contains`, `minContains`, `maxContains` | Supported (new) | Each array item evaluation consumes work; match count bounded by item loop; `minContains` default 1; shapes non-negative integer; `minContains`/`maxContains` without `contains` validated as shapes and assertion-ignored | Work/depth exhausted → `BudgetExceeded`; fixed sanitized error text |
| `prefixItems` | Supported (new) | Per-index subschema evaluation consumes work/depth; each prefix schema counts toward declaration bounds; `items` applies only after prefix | `items` single-schema semantics preserved; `items` array form still `Unsupported` |
| `dependentRequired` | Supported (new) | Map of string → unique string array; each required-name check consumes 1 work unit | Invalid shapes rejected at declaration; non-object ignored |
| `dependentSchemas` | Supported (new) | Map of string → schema; only present keys evaluate their subschema; each consumes work/depth | Bounded by declaration/subschema bounds |
| `propertyNames` | Supported (new) | Each object key evaluated as a string instance against the subschema; each key consumes work | Deterministic order; no instance-value leak |
| `if`, `then`, `else` | Supported (new) | `if` evaluates one subschema (its errors are discarded); `then`/`else` evaluated by branch when present; all consume work/depth | `then`/`else` without `if` validate shape and have no assertion effect |
| `format` | Supported as annotation only (new; policy above) | String shape; no assertion check; no work per instance beyond declaration shape | Format-assertion vocabulary is `Unsupported`; no format-regexp work |
| `$comment`, `examples`, `deprecated`, `readOnly`, `writeOnly`, `contentEncoding`, `contentMediaType` | Supported annotations (optional low-risk tolerance in the same declaration issue) | Shape validated (`string`, array of JSON values, `boolean`, `string`); values counted by existing `MAX_JSON_VALUES`; no instance assertion | `contentSchema` remains `Unsupported`; unknown keywords rejected |
| `pattern`, `patternProperties` | **Unsupported (NO-GO current scope)** | Declaration-time explicit `Unsupported`; no regexp compile/evaluation; pattern length/shape negative controls bounded | Reconsider only under Maintainer Decision trigger 1 |
| `$id`, `$anchor`, `$dynamicAnchor`, `$dynamicRef`, `$vocabulary` | Unsupported | Explicit rejection at declaration time; never resolve identifiers or fetch | Preserves no-network/no-dynamic-resolution rule |
| `items` array form, `unevaluatedProperties`, `unevaluatedItems`, `contentSchema`, other dialects and unknown keywords | Unsupported | Explicit deterministic `Unsupported` at declaration time | No silent ignore |

### Evaluation bounds, precedence and errors

- **Bounds:** Keep `MAX_DEPTH = 64`, `MAX_SUBSCHEMAS = 10_000`,
  `MAX_JSON_DEPTH = 256`, `MAX_JSON_VALUES = 100_000` for declarations
  and `MAX_EVALUATION_DEPTH = 64`, `MAX_INSTANCE_DEPTH = 100`,
  `MAX_WORK = 5_000`, `MAX_ERRORS = 100` for evaluation. Every new loop,
  branch, item step, pair comparison, reference follow and pointer token
  consumes at least one work unit; `json_equal?` nested steps keep their
  existing accounting. Worst-case evaluation time is therefore bounded
  by `MAX_WORK` primitive units plus bounded fixed-cost checks; no
  unbounded recursion, accumulation or regexp/format work exists.
- **Precedence:** Keep M1-F precedence exactly: (1) declaration gate
  first (including new keyword shapes, local ref target validation and
  declaration bounds) → `InvalidDefinition`; (2) instance JSON-domain
  admission pre-order → `Invalid`/`BudgetExceeded`; (3) schema
  evaluation in the fixed keyword order. Append new keywords after the
  existing M1 prefix in a pinned order, e.g. `... items, multipleOf,
  minProperties, maxProperties, uniqueItems, contains, prefixItems,
  dependentRequired, propertyNames, dependentSchemas, allOf, anyOf,
  oneOf, not, if, $ref`; member insertion order applies only within a
  keyword. Composition/ref budget errors always propagate fail-closed.
- **Paths and sanitized errors:** Keep deterministic dotted paths and
  frozen `Error{instance_path, schema_path, keyword, reason}` /
  `InvalidDefinition` / `BudgetExceeded` outcomes. `$ref` evaluation
  reports the resolved target schema path; cycles/depth fail with
  `BudgetExceeded(unit: "evaluation-depth")` at the active instance
  path. Error reasons are fixed text — never instance values, `inspect`
  output, regexp source text or exception messages; wire mapping keeps
  the existing sanitized `-32603` / in-band text policy.
- **Purity and ownership:** No mutation, no coercion, no default
  application, no handler/registry/network/file access; declarations
  remain deep-frozen owned copies and instances remain canonical
  module-owned copies. `Definition::Accepted` and raw declarations still
  pass the same declaration gate before evaluation.

### Memory and binary-size impact

No runtime gem, external table, interpreter or native library is added.
The ref/definition index is bounded by the accepted declaration
(`MAX_SUBSCHEMAS` / `MAX_JSON_VALUES`), evaluation state stays the
existing per-call `Run` with bounded error list (≤100), and recursion is
bounded to 64 levels. The additional pure-Ruby code is expected to add a
small compiled-binary delta (no new linked libraries); this is an
estimate, not a measurement. The implementation evidence must record
M3-F binary size and peak RSS deltas on both required native targets
against the current 2,707,824-byte macOS arm64 and 3,729,320-byte Linux
x86-64 reference binaries.

## Proposed follow-up implementation issues

These are proposed scopes only; none is created or authorized by this
issue. All require maintainer acceptance of this recommendation and
coordination with `#114` / `#120`.

1. **Schema declaration expansion (M1-E successor).** Update
   `AotMCP::Schema::Definition` and `docs/protocol-core.md` §8 for the
   supported matrix above: new keyword shape validation, `$defs` walking,
   local `$ref` pointer validation/`~0`/`~1` handling, annotation set,
   annotation-only `format`, unchanged declaration bounds and
   exact-class ownership. Add plain-Ruby declaration positive/negative/
   boundary tests including external/relative/missing refs, cycle
   declaration bounds, malformed shapes, pattern/format policy.
2. **Bounded evaluator expansion (M1-F successor).** Implement the new
   keyword evaluation, fixed keyword order extension, work/depth/error
   accounting, deterministic composition/`$ref`/conditional error
   rules, sanitized errors and purity/no-mutation tests. Add
   happy/error/boundary/negative tests for every new keyword, local
   recursive `$ref` depth/work exhaustion, `uniqueItems` work bound,
   `contains` counts, `multipleOf` numeric cases, and deterministic
   ordering independent of schema member insertion order.
3. **Contract, public docs and API review update.** Update
   `docs/protocol-core.md` §8 (`pc-sch-*` / `pc-inst-*`), the schema
   bounds/supported keyword section of `docs/api-reference.md` (including
   ADR 0006 review/migration note if any public constant/surface is
   added), README/support-limits and compatibility notes; keep
   `pattern`/`patternProperties`, format-assertion, `$vocabulary`,
   remote refs and deferred keywords explicitly documented as
   unsupported.
4. **Verification and measurement gate for the expansion.** Run complete
   `make check` on CRuby 3.4.13/4.0.10/4.1.0 and the 4.1.0
   frozen-string-literal oracle; pinned Spinel native tests on both
   required targets (macOS 15 arm64 and Ubuntu 24.04 x86-64); wire
   parity/real-client checks for any changed client-observable schema
   acceptance/error output; negative-control timeouts bounded; M3-F
   binary/RSS measurement deltas; docs link check. A CRuby pass never
   implies a native pass.
5. **Separate deferred decision issue (only if requested by
   maintainers):** bounded ECMA-262 `pattern`/`patternProperties` engine
   feasibility (explicit grammar subset, linear-time/work-bound matcher,
   Unicode/UTF-16 conformance limits, both native targets) or approved
   optional component contract; plus future `format` assertion and
   `unevaluated*` policy. No product work starts from this ADR.

## Maintainer Decision triggers

Stop and raise a Maintainer Decision (do not implement around it) if any
of the following is required:

1. **`pattern` / `patternProperties` or `format` assertion in v0.2.0**
   or full ECMA-262 regexp semantics. Options: (A) keep explicit
   `Unsupported` / defer (recommended); (B) authorize a separate
   pure-Ruby bounded ECMA-subset engine investigation with explicit
   accepted/rejected pattern grammar and linear-time work bounds (never
   claiming full ECMA conformance); or (C) explicitly approve a
   separated optional component/support matrix using CRuby `Regexp` +
   timeout (explicitly not the default pinned-Spinel product; violates
   the no-silent-CRuby-only rule unless separately approved).
2. **Required native target evidence before accepting the ADR.** Local
   probe evidence is macOS 26.7.1 arm64; required macOS 15 arm64 and
   Ubuntu 24.04 x86-64 probe runs are currently **NOT RUN**. Maintainer
   may accept the local feasibility evidence as conditional GO or require
   a CI workflow/target rerun of the tracked probe inputs (and the
   native product-test gate) before creating implementation issues.
3. **Scope beyond the matrix:** remote/file/URI `$ref`, `$id`/anchors/
   dynamic references, `$vocabulary` / other dialects, `unevaluated*`,
   `contentSchema` or an expanded annotation policy. These are outside
   this recommendation and need an explicit decision; network/file
   resolution remains prohibited by the M1 contract.
4. **Strict decimal `multipleOf` conformance** beyond the documented
   bounded integer/finite-float rule, or a different `multipleOf`
   acceptance policy, if required by a consumer contract.
5. **ADR acceptance / issue creation:** acceptance of this proposed
   recommendation and authorization to create the follow-up
   implementation issues (including whether #120 sequences the expansion
   before or after other v0.2.0 features).

## v0.2.0 integration disposition (issue #120)

Issue #120 records the explicit v0.2.0 outcome for this proposed
feasibility record: **no maintainer acceptance of ADR 0011 has been
recorded, and the bounded non-regexp expansion is NOT implemented in
v0.2.0.** The product remains on the frozen M1/v0.1 keyword subset and
bounds documented in [protocol-core.md](../protocol-core.md) §8 and
[api-reference.md](../api-reference.md); no schema keyword expansion is
silently included in #115–#119 or #120. `pattern` and
`patternProperties` remain explicit `Unsupported` NO-GO under this
record, and `format` assertion semantics, remote/file `$ref`, `$id`/
anchors/dynamic refs, `$vocabulary`, `unevaluated*`, `contentSchema`
and other dialects remain explicitly unsupported.

This is a maintainer deferral request, not a claim that expansion was
approved or rejected: accepting ADR 0011 and creating the proposed
follow-up implementation issues (bounded local `$ref`/`$defs`,
composition, extra object/array/conditional/numeric keywords,
annotation-only `format`), with fresh authored tests and both required
native target evidence, remains a separate maintainer decision. The
required macOS 15 arm64 and Ubuntu 24.04 x86-64 probe legs recorded
above are still NOT RUN for this feasibility record and cannot be
inferred from CRuby or the local non-target host. The v0.2.0 deferral
and requested disposition are recorded in the
[v0.2.0 integration result](../results/2027-01-01-v020-j-integration.md).

## Consequences

- Until maintainers accept this record and implementation issues land,
  the product behavior of `lib/` and the frozen/public contract is
  unchanged: unsupported keywords remain explicitly rejected, and no
  network/format/regexp behavior is added.
- If accepted, the bounded expansion stays pure Ruby with unchanged
  fail-closed bounds and no new dependencies; implementation must verify
  both native targets, not infer native support from CRuby.
- `pattern`/`patternProperties` remain explicit `Unsupported`; the
  bounded regexp question stays open only through a separate decision,
  not a silent feature gap.

## v0.2.0 maintainer decision record (2027-01-02)

A new maintainer approval record (issue #120 2027-01-02 comment; release
tracking issue #154) approves the v0.2.0 disposition for this ADR:

- The #113 / ADR 0011 bounded non-regexp JSON Schema expansion is **not
  implemented in v0.2.0** and is approved for deferral beyond v0.2.0 to
  **v0.3.0 or later**. No implementation is authorized by this v0.2.0
  approval; any future implementation still requires its own reviewed
  follow-up design/issues, authored tests and both required pinned-
  Spinel native target evidence.
- The bounded M1/v0.1 JSON Schema 2020-12 subset and bounds remain
  unchanged for v0.2.0.
- The `pattern` / `patternProperties` NO-GO disposition is maintained
  (pinned Spinel does not enforce `Regexp.timeout`; Ruby `Regexp` is not
  ECMA-262), and `format` assertion semantics, remote/file `$ref`, `$id`/
  anchors/dynamic refs, `$vocabulary`, `unevaluated*`, `contentSchema`
  and other dialects remain explicitly unsupported.
- The historical #120 integration disposition text above remains as
  recorded (at that gate no acceptance had been recorded); this section
  is the new approval record and does not rewrite historical evidence.
  The required macOS 15 arm64 and Ubuntu 24.04 x86-64 probe legs recorded
  above remain **NOT RUN** for this feasibility record and are not
  retroactively claimed as PASS by this decision.

This is a product-specification deferral decision only; it does not
approve a release candidate, tag, GitHub Release, RubyGems publication or
any Gate 1/Gate 2 action.
