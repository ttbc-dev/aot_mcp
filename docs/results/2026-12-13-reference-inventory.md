# Experiment result: M0-A reference implementation inventory and reuse audit

Status: PASS (CRuby 3.3.6 — inventory complete at pinned revisions) /
NOT RUN (native on the pinned candidate `355f03cb` — the toolchain
build is [issue #2](https://github.com/ttbc-dev/ruby-mcp/issues/2)
scope). Ambient-`b3719ce6` probe results below are informational only —
every "likely-fixed"/"partially-fixed" cell is a build-verification
hand-off, not a claim.

Issue: #1 — M0-A reference implementation inventory and reuse audit.

## Reproduction

- Date, host: 2026-12-13, macOS arm64 (Darwin 25.6.0).
- Inspected revisions (all cited here and in
  [pins/toolchain.json](../pins/toolchain.json)):
  - `modelcontextprotocol/ruby-sdk` @ `87cb94cc67996bfe15186984e58a128848b20f11`
    (main HEAD observed 2026-12-13; `MCP::VERSION = "1.13.1"`), compared
    against `8659de746f3961348baf15a98ddad7ed6274ec30` (2026-11-30).
  - `matz/spinel` @ `355f03cb3c2b2fa2ce345dce8986419a0e8b815d` (tag
    2026.11.29 — the pinned candidate; source inspection only, not built).
  - Ambient compiler: `spinel unreleased (b3719ce6)` — 231 commits ahead
    of the candidate tag. Probe results on it are informational.
  - `shimpeiws/spike-spinel-devflow` @ `0b14801fc33f953a1f5064186b4bf8d5e94d7939`
    (private), plus its worktree at `a4cb4c3937748c098428b1302f2ba1cb4774226a`
    carrying the SDK-compile evidence branch.
  - `shimpeiws/spike-eval-free-mcp` @ `6a16695cece77018dc8924715b7917c278a87f90`
    (private).
- Exact commands (SDK side, scratch clone outside the repo — nothing
  vendored):

```sh
git clone https://github.com/modelcontextprotocol/ruby-sdk /tmp/ruby-sdk-inventory
git -C /tmp/ruby-sdk-inventory checkout 87cb94cc67996bfe15186984e58a128848b20f11
git -C /tmp/ruby-sdk-inventory worktree add /tmp/ruby-sdk-old 8659de74
cd /tmp/ruby-sdk-inventory
find lib -name '*.rb' | wc -l; find lib -name '*.rb' -exec cat {} + | wc -l
find test -name '*.rb' | wc -l; find test -name '*.rb' -exec cat {} + | wc -l
git diff --name-status 8659de74 87cb94cc -- lib test
git merge-base --is-ancestor <fix-commit> 355f03cb   # per commit below
```

- Load-closure trace (pinned CRuby 3.3.6, json_schemer 2.5.0 +
  hana 1.3.7 + regexp_parser 2.13.4 + simpleidn 0.3.0 installed for the
  trace — matching the spike's lock in
  `spike-spinel-devflow/docs/pins/ruby-sdk.lock.json`): a Ruby script
  snapshotted `$LOADED_FEATURES` after `require "mcp"`, after touching
  `MCP::Server` / `MCP::Server::Transports::StdioTransport` / `MCP::Tool`,
  and after `MCP::Server.new(...)` + `StdioTransport.new(server)` with
  one statically declared `Tool` subclass.
- Spinel probes: the tracked compat battery under
  [experiments/spinel-compat/](../../experiments/spinel-compat/) — 31 self-contained `compat_*.rb` programs
  with CRuby-3.3.6-authored `.out` goldens (see `experiments/spinel-compat/README.md`) —
  run on the ambient binary via
  `make spinel-compat SPINEL=$HOME/.local/bin/spinel`. Working run logs
  land in `.tmp/spinel-compat/*.log` (untracked); per-probe results are
  recorded in §3/§6. Same construction style as the spike's `repros/`
  corpus.
- Fix-commit ancestry, run against the pinned spinel clone with
  `git -C /tmp/spinel-src merge-base --is-ancestor <commit> 355f03cb`
  (exit 0 = ancestor). Recorded output:

```text
6c0e288f64 cbade1867a edc8e5f824 b94a57f648 352f67d554 f5410937ad
d1eaa81e99 6028046d7d 04424e4629 a4ecc3b6 3f4f7b09 76689968
d7f09be9ff — all exit 0 (ancestors of 355f03cb)
```

## Observations

### 1. SDK size and structural diff, 8659de74 → 87cb94cc

| Measure | 8659de74 (recorded) | 87cb94cc (re-counted) | Delta |
| --- | --- | --- | --- |
| lib `.rb` files | 87 | 100 | +13 |
| lib lines | 20,321 | 22,549 | +2,228 |
| test `.rb` files | 98 | 107 | +9 |
| test lines | 55,318 | 59,761 | +4,443 |

Re-count confirms the recorded figures at `8659de74` exactly, so the
inventory method (recursive file count + `wc -l` sum) is consistent.

Structural delta (`git diff --name-status 8659de74 87cb94cc -- lib`):

- **Added, all extension-surface**: `client_capabilities.rb`,
  `duration.rb`, `subscriptions.rb`, `tasks.rb`, `server/task.rb`,
  `server/task_manager.rb`, `server/task_record.rb`,
  `server/task_registry{,/in_memory}.rb`,
  `server/task_executor{,/synchronous,/thread}.rb`,
  `server/subscription_bus.rb` — the SEP-2663 tasks extension and
  SEP-2577 subscriptions machinery, plus dual-era plumbing.
- **Modified**: `server.rb` (2,696 lines now), `server_session.rb`,
  `server_context.rb`, `json_rpc_handler.rb`, `methods.rb`,
  `stdio_transport.rb`, `streamable_http_transport.rb` (3,678),
  `client{,/http,/stdio}.rb`, `tool/response.rb`, OAuth verifiers.
- No files removed.

Growth is concentrated in surface ruby-mcp does not implement
(tasks/subscriptions/skills/HTTP/client). The server-stdio core grew
moderately (dual-era `dispatch_with_era`, request-envelope lifting).

### 2. Server-stdio dependency closure (traced, not estimated)

`$LOADED_FEATURES` deltas under CRuby 3.3.6:

| Phase | SDK files | External files |
| --- | --- | --- |
| `require "mcp"` | 7 (`mcp.rb`, `json_rpc_handler`, `configuration`, `protocol_deprecations`, `string_utils`, `transport`, `version`) | json, securerandom |
| Touch `MCP::Server` + `StdioTransport` + `MCP::Tool` | +36 (server tree incl. `server/oauth`, `request_state_security`, `task_manager` chain, `transports`; tool tree incl. `tool/schema`) | json_schemer chain: hana, regexp_parser (~90 files), simpleidn, bigdecimal(ext), net/http, socket, uri, resolv, zlib, ipaddr, openssl(+ssl), set, pathname, forwardable, timeout, monitor, time, date, stringio |
| `MCP::Server.new` + `StdioTransport.new` | +5 (`icon`, `skill`, `skill/{frontmatter,directory,resource_entry}`) | psych (+stringio) |

Meaning: **48 of 100 lib files** are in the mandatory load graph of a
stdio tool server; a further ~195 stdlib/gem files ride along. Two
recorded nuances corrected/deepened:

- `psych` is not merely "reachable through unused json_schemer
  vocabularies" — `Server#initialize` unconditionally calls
  `Skill.file_map`/`Skill.file_roots`, which autoloads `skill/` →
  `frontmatter` → `psych`. True at both SHAs; the recorded inventory
  understated this edge. Correction folded into
  [reference-implementation.md](../reference-implementation.md).
- `openssl` is eager via `server/request_state_security.rb` (required
  by `server.rb`), not optional.
- `monitor` and `time` enter via `server/task*.rb` (new tasks machinery,
  eager-required by `server.rb` at this SHA).

Out of the closure: `client.rb`, `client/http.rb`, `client/oauth/*`,
`client/stdio.rb`, `streamable_http_transport.rb`, `apps.rb`,
`elicitation*`, `mcp_param_headers.rb`, `resource{,_template}.rb` —
until server features touch them. `require "rack"`, `"faraday"`,
`"jwt"`, `"event_stream_parser"` are lazy/optional.

### 3. Spinel blocker inventory — status against candidate 355f03cb

Statuses: **fixed-in-candidate** = fix/support commit is an ancestor of
`355f03cb` AND a same-shape probe PASSes on ambient `b3719ce6`;
**likely-fixed** = probe PASSes on ambient but the precise enabling
commit was not isolated; **partially-fixed** = at least one construct in
the recorded cluster PASSes on ambient and at least one remains
unsupported or failing; **still-present** = fails on ambient;
**unverified** = cannot be decided without a candidate build (hand-off
to #2). All ambient results are informational — the binary is not the
pin. Every "probe" citation is a tracked file under
`experiments/spinel-compat/`; "ancestor" claims refer to the recorded
merge-base run in Reproduction.

| # | Blocker (recorded on `112bae85`) | SDK still uses it @87cb94cc? | Candidate status | Evidence |
| --- | --- | --- | --- | --- |
| 1 | `autoload` unresolved at runtime | Yes — 38 sites, `module MCP; autoload` shape | **likely-fixed** — top-level (`experiments/spinel-compat/compat_autoload.rb`) and namespaced (`experiments/spinel-compat/compat_autoload_namespaced.rb`, the SDK's `module MCP; autoload` shape) probes PASS on ambient; autoload-runtime commit `6c0e288f64` ∈ candidate | ambient probes; git ancestry |
| 2 | `extend self` + external `Mod.method` calls | Yes — 8 sites incl. eager `json_rpc_handler`, `string_utils`, `protocol_deprecations` | **likely-fixed** — `experiments/spinel-compat/compat_extend_self.rb` PASSes on ambient; `cbade1867a` ∈ candidate | ambient probe; git ancestry |
| 3 | `IO#set_encoding` on stdio | Yes — `stdio_transport.rb:31-32` | **likely-fixed** — `experiments/spinel-compat/compat_set_encoding.rb` PASSes on ambient | ambient probe |
| 4 | `&block` captured by nested proc | Yes — `Tool#define` family | **likely-fixed** — `experiments/spinel-compat/compat_block_capture.rb` PASSes on ambient | ambient probe |
| 5 | `Proc#/Method#parameters` reflection | Yes — `server.rb:2477,2577`, `server_session.rb:460`, `client.rb:949` | **likely-fixed** — `experiments/spinel-compat/compat_proc_parameters.rb` (proc + method both correct) and `compat_proc_arity.rb` (regression sentinel) PASS on ambient; `edc8e5f824`, `b94a57f648` ∈ candidate | ambient probe; git ancestry |
| 6 | Absent packages `bigdecimal`/`psych`/`ipaddr` | All three still loaded (see §2) | **partially-fixed** — all three exist as packages added in range (`352f67d554`, `f5410937ad`, `d1eaa81e99` ∈ candidate); `experiments/spinel-compat/compat_requires.rb` FAILs on ambient at two recorded divergences — `Psych.respond_to?(:parse)` → false and `Monitor.new.class` → `Thread::Mutex` (see negatives below) — while the rest matches CRuby; `skill/frontmatter.rb` (`BoundedTreeBuilder < Psych::TreeBuilder`) still won't run on the reduced psych | packages/ source; ambient probe |
| 7 | `.new` on control-flow receiver (`case…end.new`) | In `regexp_parser` (`validation_error.rb`), not SDK lib | **likely-fixed** — `experiments/spinel-compat/compat_case_end_new.rb` PASSes on ambient | ambient probe |
| 8 | regexp_parser reflection bootstrap | Unchanged in regexp_parser 2.13.4 | **partially-fixed** — `experiments/spinel-compat/compat_dir_glob.rb`, `compat_const_get.rb`, `compat_dynamic_require.rb`, `compat_gem_version.rb` all PASS on ambient; `compat_const_missing.rb` FAILs (hook undispatched, `NameError`); `compat_ractor_noenc.rb` FAILs (`defined?(Ractor)` → nil, `Regexp::NOENCODING` → 32). End-to-end compile unverified | ambient probes |
| 9 | `String#unicode_normalize` (simpleidn) | Unchanged in simpleidn 0.3.0 | **fixed-in-candidate** — `unicode_normalize` package `04424e4629` ∈ candidate; `experiments/spinel-compat/compat_unicode_normalize.rb` PASSes on ambient | packages/ source; ambient probe |
| 10 | `Class.new(parent){}` + `define_singleton_method` | Yes — `Tool/Prompt/Resource/ResourceTemplate#define` | **likely-fixed** — `experiments/spinel-compat/compat_class_new.rb` and `compat_define_singleton.rb` PASS on ambient; `6028046d7d` ∈ candidate; note `d7f09be9ff` ∈ candidate still *refuses* a runtime `Class.new` whose superclass `inherited` reflects on it — the SDK's `define` shape not fully characterized | ambient probes; git ancestry |
| 11 | `Ractor`/`Regexp::NOENCODING` refs (gem code) | In regexp_parser | **partially-fixed** — `experiments/spinel-compat/compat_ractor_noenc.rb` FAILs on ambient as recorded: `Regexp::NOENCODING` resolves (32) but `defined?(Ractor)` → nil; all gem refs are `defined?`-guarded → load-safe | ambient probe; gem source |
| 12 | `analyze_program` non-termination on full SDK graph | n/a (compiler bound) | **unverified** — requires the real ~48-file graph on a built candidate; bounded re-attempt is #2's call, not this issue | — |

Related non-SDK findings from the same inventory, re-checked on ambient:

| ID | Recorded finding | Candidate status |
| --- | --- | --- |
| S01 | nil-receiver `gsub` swallowed | **fixed-in-candidate** — fix `a4ecc3b6` (upstream #4493) ∈ candidate; `experiments/spinel-compat/compat_nil_receiver_gsub.rb` PASSes on ambient |
| S02 | boxed-int `<<` stringified | **fixed-in-candidate** — `3f4f7b09`/`76689968` (PR #9533) ∈ candidate; `experiments/spinel-compat/compat_append_integer.rb` PASSes on ambient |
| S03 | frozen-literal dispatch lost | **likely-fixed** — `experiments/spinel-compat/compat_frozen_dispatch.rb` PASSes on ambient |
| S04 | Struct `members` field misresolved | **likely-fixed** — `experiments/spinel-compat/compat_struct_members.rb` PASSes on ambient |
| S05 | `new(**h.transform_keys(&:to_sym))` codegen | **likely-fixed** — `experiments/spinel-compat/compat_kwargs_transform.rb` PASSes on ambient |
| S06 | `when *splat` untyped fast-path | **likely-fixed** — `experiments/spinel-compat/compat_when_splat.rb` PASSes on ambient |
| S07 | multi-class `rescue` union dispatch | **likely-fixed** — `experiments/spinel-compat/compat_rescue_union.rb` PASSes on ambient |
| S08 | `unicode_normalize` unavailable | **fixed-in-candidate** — see blocker 9 |
| S09 | `each_codepoint`, `Integer#chr`, `pack("U*")`, `each_line` gaps | **unverified** — not re-probed; #2 or M0-B probes |
| S10 | `String#split` Regexp arg | **unverified** — not re-probed |
| S11 | 5.98 MB C unit / clang -O2 >15 min | **unverified** — needs real build |
| I01 | masgn over `Process.waitpid2(pid, WNOHANG)` | **likely-fixed** — `experiments/spinel-compat/compat_masgn_waitpid.rb` (spawn + `waitpid2` masgn) PASSes on ambient |
| I02 | stored block + begin/ensure cleanup | **likely-fixed** — `experiments/spinel-compat/compat_stored_block_ensure.rb` PASSes on ambient |
| — | `rescue <variable>` class-match | **likely-fixed** — `experiments/spinel-compat/compat_rescue_var.rb` (`rescue k => e`) PASSes on ambient |
| — | `method_missing`/`respond_to_missing?` never dispatched | **likely-fixed** — `experiments/spinel-compat/compat_method_missing.rb` PASSes on ambient (SDK `server_context.rb` relies on it) |
| — | yielded-block + `ensure` unwinding misdelivery | **likely-fixed** — `experiments/spinel-compat/compat_yield_ensure.rb` (simple yield + `ensure`) delivers correctly on ambient; the recorded finding was a narrower unwinding shape — keep the conservative rule until #2 re-probes |

Explicit negatives recorded, not smoothed:

- `const_missing` hooks remain undispatched on ambient:
  `experiments/spinel-compat/compat_const_missing.rb` exits 1 with
  `uninitialized constant CompatM2::Nope (NameError)` — the hook is never
  called (`.tmp/spinel-compat/compat_const_missing.run.log`). regexp_parser's
  bootstrap uses `const_missing` only as a *definition* fallback, so
  this may not gate the SDK compile — unverified.
- `require "monitor"` resolves on ambient but `Monitor.new.class`
  reports `Thread::Mutex`, not `Monitor`
  (`experiments/spinel-compat/compat_requires.rb` native run log): the package aliases
  Monitor to the mutex class — `synchronize` works but the wider Monitor
  API surface (condition variables etc.) is unverified. Only the
  out-of-scope `server/task*.rb` chain needs it.
- `psych` under ambient exposes `safe_load`/`load`/`unsafe_load` but
  `respond_to?(:parse)` is false — the reduced-API note in blocker 6 is
  confirmed by the `compat_requires` native run log.
- The recorded `Set#select` NoMethodError packaged-smoke regression
  under ambient `b3719ce6` did **not** reproduce:
  `experiments/spinel-compat/compat_set_select.rb` returns `[2, 3]`, matching its CRuby
  golden. The recorded failure was in a packaged-smoke context; the
  simple shape is not a contradiction nor a clearance — flagged for #2.
- `analyze_program` termination (blocker 12) cannot be decided here.

### 4. SDK test suite classification (107 files / 59,761 lines)

Test infra: minitest + mocha + activesupport + sorbet-runtime +
webmock/faraday/jwt/rack-puma (Gemfile). Repo rules forbid a framework
dependency, so "port" below means **re-derive the encoded wire-contract
cases as plain-Ruby probes/tests**, per-file license check first —
never wholesale file copying.

All counts exact (file list + `wc -l` under `test/` at `87cb94cc`);
totals: **107 files / 59,761 lines** — matches §1.

| Group | Files / lines | Wire-contract value | Classification |
| --- | --- | --- | --- |
| `json_rpc_handler_test.rb` | 1 / 1,202 | High — JSON-RPC framing, id rules, batch, error shapes | reusable-after-audit (behavior), MIT/Apache per-file check |
| Server core: `server_test`, `server_{cancellation,context,elicitation,input_required_legacy_shim,notification,progress,resource_registration,roots,sampling}_test`, `server_session_*_test` (3), `server/{capabilities,input_required_result,pagination,request_state_security}_test` | 17 / 11,043 | High — initialize negotiate, tools/list/call, error codes, notification silence, `server_context` opt-in semantics | reusable-after-audit (behavior); largest single source of portable contract cases |
| `server/transports/stdio_{transport,notification_integration}_test` | 2 / 1,439 | High — frame bound, partial line, EOF, clean stdout, flush | reusable-after-audit (behavior) |
| Component units: `tool{,/annotations,/input_schema,/output_schema,/response,/schema}_test` (6), `prompt{,/result}_test`, `resource{,_template,/contents,/embedded}_test` (4), `content`, `annotations`, `icon`, `methods`, `error_codes`, `request_envelope`, `string_utils`, `trace_context`, `transport`, `configuration`, `instrumentation`, `progress`, `logging_message_notification`, `protocol_deprecations`, `cancellation`, `mcp_param_headers` | 28 / 5,056 | Medium — component contracts; some encode modern-era envelope rules | reusable-after-audit subset |
| SEP-2663/2577 extensions: `server_task_store`, `server_tasks_extension`, `server/task_{executor/thread,manager,registry/in_memory}_test`, `server/subscription_bus_test`, `subscriptions_test`, `client_tasks_test` | 9 / 2,717 | None for M0 scope (tasks/subscriptions out of scope) | not-needed |
| Skills/apps extensions: `skill{,/directory,/frontmatter,/resource_entry}_test` (4), `server_skills`, `client_skills`, `apps`, `elicitation/enum_schema` | 8 / 2,862 | None for M0 scope (skills/apps out of scope) | not-needed |
| Client core: `client_test`, `client/{elicitation,http,stdio,stdio_environment,tool}_test` | 6 / 8,899 | Client-side; useful only as interop-client behavior reference | not-needed (SDK-as-gem covers interop) |
| `client/oauth/*` | 12 / 10,219 | OAuth — out of scope per AGENTS.md | not-needed |
| `server/oauth/*` | 11 / 2,494 | OAuth — out of scope per AGENTS.md | not-needed |
| `server/transports/streamable_http_*` | 7 / 13,422 | HTTP transport — out of scope per AGENTS.md | not-needed |
| Harness: `test_helper`, `initialize_params_test_helper`, `instrumentation_test_helper`, `conformance/{client_runner,server_runner}_test`, `examples/in_memory_event_store_test` | 6 / 408 | Harness glue | not-needed |

### 5. Spike-asset reuse audit (private TTBC assets)

License status column: all spike assets are private TTBC-internal work
with **no license file** — internal reuse is permitted; every item must
be sanitized of private references before this repo goes public
(per [licensing.md](../licensing.md)). "Sanitization" names what must be
stripped or re-derived.

| Asset (repo @ SHA; path) | Size | Reuse value for ruby-mcp | Sanitization required |
| --- | --- | --- | --- |
| devflow-spike `probes/sdk/client_transcript.rb` | 1,221 lines | **High** — the 32-case wire battery (version negotiation map, capabilities, tools/list/call arg surface, -32700/-32601/-32602/-32603, notification silence, id echo, flush/pipelined, partial-line deadline/EOF, >4 MiB bound, terminate-after-reap, clean-stdout, sdk-client interop). Framework-free; drives any `--server-launcher` | Strip devflow-domain cases (`select_ready_issues`, snapshot/policy/milestone args, CLI-parity cases) → keep protocol-only cases; point `SERVER` at a ruby-mcp binary |
| devflow-spike `test/probes/harness.rb` + `test/support/redactor.rb` | 79 + 39 | **High** — dependency-free probe runner already shaped for Spinel (`spin test` compatible) | None — verified by reading `test/support/redactor.rb` at `0b14801f`: it scrubs only caller-supplied secret values, no baked-in private strings |
| devflow-spike transcripts `docs/results/2026-11-2{5,8}-mcp-stdio/*.jsonl` + `probe-run.log` | 15+16 files | **High** — recorded expected wire behavior incl. negotiation map and error-code shapes | Transcript bodies carry devflow tool names/payloads; re-derive against ruby-mcp's own server rather than copying |
| devflow-spike `tools/install_pinned_gems.rb` + `docs/pins/ruby-sdk.lock.json` | 49 + lock | **High** — reproducible pinned-SDK install for interop client testing | None; pins already public SHAs/versions |
| devflow-spike `tools/clean_runtime_smoke.sh` | 72 | **High** — `env -i` clean-runtime smoke pattern for M3/M6 distribution claims | None; generic |
| devflow-spike `tools/package.sh`, `dist_name.sh`, `inspect_package.sh`, `tools/measure.py` | 56+13+46+226 | **Medium** — native packaging/measurement machinery for the single-binary route | Strip devflow naming/paths |
| devflow-spike `tools/parity_harness.py` | 118 | **Medium** — CRuby/native oracle pattern this repo's probes already adopt | None; generic |
| devflow-spike `probes/spinel_semantics/` + `triage/` repro corpus | ~14 files | **Medium** — minimized repros for the S/I findings; starting point for #2's re-verification battery | None; synthetic |
| devflow-spike `probes/sdk/apply_spinel_sdk_adaptations.rb`, `minimal_sdk_server.rb`, `spinel_stubs/` (evidence branch @a4cb4c39) | 172+74+4 stubs | **Low-medium** — SDK-patching machinery if the SDK-compile route is retried; much may be moot given upstream fixes | Internal only; contains `spinel:` marker scheme, fine to reference |
| devflow-spike `tools/package_mcp_runtime.sh`, `mcp_runtime_smoke.sh`, `dist_mcp_name.sh` (evidence branch) | 182+180+~13 | **Low** — CRuby-bundle packaging; ruby-mcp's thesis is the opposite (native binary) | n/a unless a CRuby-bundle fallback is ever wanted |
| devflow-spike `spike_devflow/` + `bin/*` + `tests/fixtures/` | large | **None** — devflow domain logic and tracker fixtures | Do not copy; private references |
| devflow-spike `tools/gen_unicode_tables.py` + `spike_devflow/unicode*.rb` | 141+~700 | **Likely obsolete** — workaround for S08; the candidate now ships `packages/unicode_normalize` | n/a |
| spike-eval-free-mcp `docs/research.md`, `architecture.md`, `validation-plan.md`, `issues.md`, `pins.json` | ~180 | **Reference** — prior SDK inventory + protocol-revision decision; content already absorbed into this repo's docs | Private repo paths in prose |
| spike-eval-free-mcp `docs/private/` | 2 files | **None** — private-reference quarantine area by design | Never copy |

### 6. Cross-checks

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Re-count at `8659de74` | 87/20,321 + 98/55,318 | exact match | PASS | §1 table; commands above |
| Re-count at `87cb94cc` | recorded | 100/22,549 + 107/59,761 | PASS | §1 table |
| stdio closure trace | recorded edge set | 48 SDK files incl. psych-via-Skill and openssl-via-request_state_security | PASS | §2 trace |
| Compat battery on CRuby 3.3.6 (`make spinel-compat-cruby`) | goldens match | all 31 `compat_*` probes PASS | PASS | `experiments/spinel-compat/compat_*.out` |
| Compat battery on ambient `b3719ce6` (`make spinel-compat`) | goldens match | 28 PASS / 3 FAIL — `compat_const_missing` (undispatched hook), `compat_ractor_noenc` (`Ractor` absent), `compat_requires` (psych/`Monitor` divergences); all three are the recorded divergences themselves | FAIL (ambient, informational) | `experiments/spinel-compat/`, `.tmp/spinel-compat/*.run.log` |
| Namespaced-autoload characterization | matches SDK shape | `module Holder; autoload :FooA` + file defining `Holder::FooA` → runs; mismatched namespace → `NameError` (correct semantics) | PASS (ambient) | `experiments/spinel-compat/compat_autoload_namespaced.rb`, `experiments/spinel-compat/fixtures/` |
| `Set#select` recorded ambient regression | NoMethodError in packaged smoke | packaged-smoke context not exercised here; the simple shape `experiments/spinel-compat/compat_set_select.rb` returns `[2, 3]` — golden-identical — and the regression is flagged for #2 | NOT RUN | `experiments/spinel-compat/compat_set_select.rb` |

## Compatibility and maintenance cost

- The candidate `355f03cb` sits ~2 months of upstream work past the
  spike's `112bae85` baseline; autoload, `extend self`, `set_encoding`,
  `Proc#/Method#parameters`, block capture, `case…end.new`,
  `Class.new`/`define_singleton_method`, `method_missing`, masgn,
  variable rescue, and the previously-missing packages
  (bigdecimal/psych/ipaddr/unicode_normalize/net/openssl/monitor
  surface) all show fix commits in range + working ambient probes. The
  SDK-compile picture is materially better than the recorded inventory
  — but **unverified end-to-end**: blocker 12 (analysis non-termination)
  and the `Set#select` packaged-smoke regression belong to the
  toolchain build (#2). All constructs above are pinned as tracked
  `experiments/spinel-compat/compat_*.rb` files, so the candidate re-run is the same
  battery, not a re-authoring.
- `psych` under Spinel is a reduced API (`safe_load`/`load`, no
  `Psych.parse`/`TreeBuilder`) — the SDK's skill frontmatter needs the
  missing parts; irrelevant to a server-stdio library that does not
  serve skills.
- Repo design rules (no `method_missing` dispatch, no reflection-driven
  handler lookup, static registration) keep `server.rb`/
  `server_context.rb`/`tool.rb define` in needs-rewrite territory
  regardless of compiler support.
- Ported SDK test *cases* carry MIT/Apache per-file provenance duties
  ([licensing.md](../licensing.md)); the spike assets carry
  private-reference sanitization duties.

## Bounded conclusion

- SDK component classification at `87cb94cc` (100 lib files):
  **reusable-after-audit** ≈ protocol core + stdio transport + tool
  metadata (~15 files, small); **needs-rewrite** = server/session/
  context, `Tool#define` family, `tool/schema`+json_schemer chain,
  skill frontmatter (~20 files); **unverified/out-of-scope for
  server-stdio** = client, OAuth, HTTP transport, tasks/skills/apps
  extensions (~65 files). The lib classification is group-level only —
  no per-file table is recorded; per-file structure lives in §1's
  structural delta and §2's closure set.
- Every recorded Spinel blocker now carries a defined status. Blocker
  table (12 rows): 1 fixed-in-candidate, 7 likely-fixed,
  3 partially-fixed (rows 6, 8, 11), 1 unverified (`analyze_program`
  → #2). Related findings table (16 rows): 3 fixed-in-candidate
  (S01, S02, S08), 10 likely-fixed, 3 unverified (S09–S11). The
  `Set#select` packaged-smoke regression stays open on ambient.
- Hand-off to #2 (toolchain): build `355f03cb`; re-run this probe set
  on the built binary; bounded SDK-graph compile attempt to decide
  blocker 12; evaluate the `Set#select` packaged-smoke regression's
  presence/absence on the candidate.
- Open questions: whether `Monitor`'s Spinel surface suffices for
  `server/task*.rb` (moot if tasks stay out of scope); whether
  `Regexp::Scanner`'s const_missing fallback path is ever hit inside the
  loaded graph; psych API gap if a skills extension is ever in scope.
