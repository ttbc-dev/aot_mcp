# Post-v0.1.0 development roadmap

Status: planning record, 2026-12-30. Based on
[post-v010-feature-gap-analysis.md](post-v010-feature-gap-analysis.md),
[post-v010-spinel-feasibility.md](post-v010-spinel-feasibility.md) and
[post-v010-architecture-impact.md](post-v010-architecture-impact.md).
It does not authorize a release, tag, publication, support-matrix
change or API freeze beyond the existing reviewed contracts. The
existing milestone history is in [roadmap.md](roadmap.md).

## Current position

- `v0.1.0` is published (2026-12-29) at tag `v0.1.0` / source commit
  `1c701a8`: independent MCP 2025-11-25 stdio tools server, zero runtime
  dependencies, CRuby 3.4.x/4.0.x (v0.1.0 artifacts), pinned Spinel
  native example archives for macOS 15 arm64 and Ubuntu 24.04 x86-64.
- Current main includes Ruby 4.1.0 support (#103, merged), the
  advisory Spinel upstream compatibility lane (#105, merged), the #103
  post-merge docs fix (PR #110, merged), the v0.1.1 publication/rename
  work and the v0.2.0 decision/contract records #111/#112/#113/#114
  (merged). The v0.2.0 server-core implementation issues #115
  (pagination), #116 (content types/bounds), #117 (progress/context),
  #118 (cooperative cancellation/deadline and opt-in bounded execution)
  and #119 (opt-in logging) are merged to main. #113's bounded
  non-regexp schema expansion is **not implemented in v0.2.0** and is
  explicitly deferred for maintainer acceptance; `pattern`/
  `patternProperties` remain NO-GO/Unsupported. Issue #120 is the
  integration/API freeze review, docs reconciliation and verification
  gate; maintainer disposition/sign-off and any tag/release are separate
  and not yet authorized.
- Latest published MCP protocol revision is **2026-07-28**; aot_mcp
  currently targets **2025-11-25** only.
- The official Ruby SDK v1.15.0 is a behavior/interop reference, not a
  dependency or porting target (ADR 0001).

## Proposed milestone sequence

| Milestone | Focus | GitHub milestone | Issue state |
| --- | --- | --- | --- |
| v0.1.1 — Ecosystem Readiness | Finish existing release/channel readiness work; no new feature surface | [#6](https://github.com/ttbc-dev/aot_mcp/milestone/6) | Existing issues #104/#109 plus #124 comprehensive `aot_mcp` rename (#103/#105 completed, PR #110 merged); no new feature issues created here |
| v0.2.0 — Server Core Expansion | Complete 2025-11-25 tools-server core and settle execution/transport/client boundaries | [#7](https://github.com/ttbc-dev/aot_mcp/milestone/7) | Issues #111–#119 implemented/merged; #120 integration/API-freeze/verification gate active; #113 expansion explicitly deferred (not implemented in v0.2.0) |
| v0.3.0 — Server Capability Expansion | Resources, Prompts, subscriptions/list changes, completion, capability advertisement | [#8](https://github.com/ttbc-dev/aot_mcp/milestone/8) | Issue graph created: decisions #142–#145, implementation/foundation #146–#152, integration gate #153; execution not started |
| v0.4.0 — MCP Client Foundation | Shared protocol core + independent stdio MCP Client | [#9](https://github.com/ttbc-dev/aot_mcp/milestone/9) | Milestone-level plan only |
| v0.5.0 — Modern Protocol 2026-07-28 | Dual-era/latest stable revision: per-request metadata, discover, resultType, MRTR, caching, subscriptions/listen | [#10](https://github.com/ttbc-dev/aot_mcp/milestone/10) | Milestone-level plan only |
| v0.6.0 — Remote MCP | Streamable HTTP transport, sessions/stateless behavior, OAuth 2.1, remote security | [#11](https://github.com/ttbc-dev/aot_mcp/milestone/11) | Milestone-level plan only; starts with a feasibility investigation |

Existing M0–M4 milestones (#1–#5) remain open and unchanged. The new
v0.1.1 milestone description lists the existing release issues without
reassigning them (existing issues are not edited by this roadmap work).

### Why this sequence

1. **Release readiness before feature expansion.** v0.1.1 has open
   delivery/channel work (#104, #109) that must not be mixed with
   protocol changes; it also gives users a RubyGems install path before
   larger feature work.
2. **Settle architecture and Spinel feasibility before adding state.**
   Progress, cancellation, deadlines and concurrent requests are
   different in kind; #111/#112/#114 record decisions and Spinel evidence
   before implementation. Pagination/content types are independent and
   can proceed once the v0.2 contract is fixed.
3. **Add server capabilities on a stable core.** Resources, Prompts,
   subscriptions, list changes and completion fit on the v0.2 output,
   content, pagination and capability model, and avoid touching the
   protocol loop twice.
4. **Client after shared boundary.** Client is the largest TTBC-value
   gap; it reuses the pure protocol core and is best implemented after
   the shared/server boundary and server notification/primitive work.
5. **Modern revision before remote transport.** 2026-07-28 changes the
   lifecycle and adds MRTR/subscriptions/caching; settling it on stdio
   first reduces transport-dependent complexity, then Streamable HTTP +
   OAuth build on the dual-era model.
6. **Remote last, gated by real Spinel HTTP/TLS evidence.** The current
   probe only covers basic primitives on macOS arm64; a full HTTP/TLS
   feasibility investigation and maintainer decision precede any
   implementation issue.

## v0.1.1 — Ecosystem Readiness

- **Purpose:** Deliver the first post-v0.1.0 patch release with the
  Ruby 4.1 support already merged, the first RubyGems distribution, and
  sustainable CI/upstream-compatibility operations.
- **Scope:** #103 Ruby 4.1.x support (merged), #104 RubyGem packaging +
  dual-channel release contract/approval (PR #107 open), #105 advisory
  Spinel upstream compatibility lane (merged), #109 macOS hosted-runner
  consolidation, PR #110 #103 post-merge docs (merged); release
  notes/CHANGELOG and support matrix for v0.1.1.
- **Non-goals:** No new MCP protocol features, no v0.2 API changes, no
  Spinel pin update, no changes to immutable v0.1.0 assets, no HTTP/
  OAuth/client/resources/prompts/tasks.
- **Dependencies:** Existing issues #103/#105 done; #104/#109 open;
  PR #110 merged; explicit maintainer approval for RubyGems name/namespace and
  dual-channel publication. Coordinates with v0.2 planning but does not
  block design decisions #111/#112/#113 from starting.
- **Deliverables:** Verified v0.1.1 `.gem` and GitHub release assets,
  release notes/CHANGELOG, updated README/support matrix, recorded
  Ruby 4.1 + RubyGems verification evidence, dual-channel approval
  record.
- **Exit criteria:** Gem built/installed/verified on CRuby
  3.4.13/4.0.10/4.1.0 in clean isolated environments and pinned Spinel
  native macOS 15 arm64 + Ubuntu 24.04 x86-64 checks pass; publication
  explicitly approved and anonymously verified; v0.1.0 artifacts
  unchanged; CI runner/coverage requirements satisfied.
- **Verification:** `make check` on all three CRuby series; CRuby 4.1.0
  frozen-string-literal oracle; native tests/wire parity/clean-runtime/
  measurement; gem build/install/Bundler/real-client checks; docs links.

## v0.2.0 — Server Core Expansion

- **Purpose:** Complete the remaining 2025-11-25 stdio tools-server core
  and decide the execution, transport and client/server boundaries so
  later milestones do not bake in a synchronous-only or server-only
  architecture.
- **Scope:** #111 execution model + Spinel concurrency/IO feasibility
  decision; #112 transport abstraction + client/server boundary
  decision; #113 JSON Schema subset expansion feasibility; #114 public
  API/protocol/compatibility contract revision; #115 `tools/list`
  pagination; #116 tool result content types + bounds; #117 outbound
  progress notifications + handler notification context; #118 cooperative
  cancellation/deadline/interleaved input; #119 2025-11-25 logging
  utility; #120 integration/API freeze review/docs/verification gate.
- **Non-goals:** Resources/Prompts/Completion (v0.3.0); MCP Client
  implementation (v0.4.0); 2026-07-28 modern lifecycle, MRTR,
  subscriptions/listen, caching (v0.5.0); Streamable HTTP/OAuth/TLS
  (v0.6.0); tasks; dynamic code loading/reflection; changing v0.1.x
  artifacts or the Spinel pin.
- **Dependencies:** Decision gates #111/#112 must be recorded before
  #114; #114 blocks #115–#119. #113 can run in parallel and gates any
  schema-expansion implementation. #117 gates #118/#119. #120 depends on
  all implementation issues and the #113 decision. Design work can start
  before v0.1.1 publication; v0.2.0 release/publication is later.
  #111 is recorded in [ADR 0009](decisions/0009-execution-model-and-concurrency.md)
  and [results/2027-01-01-v020-a-execution-model-probe.md](results/2027-01-01-v020-a-execution-model-probe.md):
  Option 2 is the target model with synchronous v0.x default preserved;
  the probe battery passed on the non-target local macOS 26 arm64 host,
  while required-target execution (macOS 15 arm64 and Linux x86-64) is
  NOT RUN and is a required gate for #118 before concurrent product code
  ships. #112 is recorded in [ADR 0010](decisions/0010-transport-and-client-server-boundary.md)
  and [results/2027-01-01-v020-b-transport-boundary.md](results/2027-01-01-v020-b-transport-boundary.md);
  #113 is recorded in [ADR 0011](decisions/0011-schema-subset-expansion-feasibility.md)
  and [results/2027-01-01-schema-subset-expansion-feasibility.md](results/2027-01-01-schema-subset-expansion-feasibility.md)
  (GO bounded non-regexp expansion as a separately gated follow-up;
  `pattern`/`patternProperties` NO-GO; format annotation-only).
  #114 is recorded in [ADR 0012](decisions/0012-v020-public-api-protocol-contract.md)
  and [results/2027-01-01-v020-c-public-api-contract.md](results/2027-01-01-v020-c-public-api-contract.md):
  additive v0.2.0 public contract with sync default, opt-in bounded
  execution/logging/pagination, handler context, five content types,
  progress, cooperative cancellation/deadline and logging; no product
  code and no breaking v0.x entry removal.
  Implementation evidence is recorded in
  [results/2027-01-01-v020-d-tools-list-pagination.md](results/2027-01-01-v020-d-tools-list-pagination.md),
  [results/2027-01-01-v020-e-content-blocks.md](results/2027-01-01-v020-e-content-blocks.md),
  [results/2027-01-01-v020-f-progress-context.md](results/2027-01-01-v020-f-progress-context.md),
  [results/2027-01-01-v020-g-cancellation-deadlines.md](results/2027-01-01-v020-g-cancellation-deadlines.md)
  and [results/2027-01-01-v020-h-logging.md](results/2027-01-01-v020-h-logging.md);
  #118 satisfied the required-target #111 probe gate on macOS 15 arm64
  and Ubuntu 24.04 x86-64, and #120 reconciles the final API/docs and
  full verification matrix in
  [results/2027-01-01-v020-j-integration.md](results/2027-01-01-v020-j-integration.md).
  #113 remains an explicit v0.2.0 deferral: no schema keyword expansion
  is implemented, `pattern`/`patternProperties` remain NO-GO, and
  ADR 0011 acceptance/follow-up issues require a separate maintainer
  decision.
- **Deliverables:** Accepted ADRs for execution model, transport/client
  boundary and v0.2 API contract; updated public API reference with
  migration notes; implemented pagination, content types, progress,
  cancellation/deadline and logging; schema feasibility decision and
  bounded follow-up scope; integration evidence package.
- **Exit criteria:** Decision records accepted; all dependency issues
  implemented or explicitly dispositioned; happy/error/boundary tests
  pass on CRuby 3.4.13/4.0.10/4.1.0 + 4.1.0 frozen oracle and pinned
  Spinel native macOS arm64 + Linux x86-64; wire parity, real-client
  interop, clean-runtime/distribution/measurement pass from one exact
  source revision; docs/limits updated; no silent CRuby-only feature and
  no v0.1.x regression.
- **Verification:** `make check` on all CRuby series; 4.1.0 oracle;
  `make native-test REQUIRE=1`, `native-smoke`; `server-test`,
  `wire-test`, `sdk-smoke`; Inspector gate; fresh `make dist`/
  `dist-verify`/`dist-clean-runtime`/`dist-measure` on both targets; authored
  race/boundary tests for progress/cancellation.

### v0.2.0 issue graph

```
#111 v0.2.0-A (execution model + Spinel feasibility) ─┐
#112 v0.2.0-B (transport + client/server boundary) ───┴─> #114 v0.2.0-C (API/contract)
                                                               │
                                                               ├─> #115 v0.2.0-D pagination
                                                               ├─> #116 v0.2.0-E content types
                                                               └─> #117 v0.2.0-F progress/context
                                                                        ├─> #118 v0.2.0-G cancellation/deadline
                                                                        └─> #119 v0.2.0-H logging
#113 v0.2.0-I (schema expansion feasibility decision) ──────────────────┐
#115, #116, #117, #118, #119 ──────────────────────────────────────────┴─> #120 v0.2.0-J integration gate
```

Parallelizable at start: #111, #112, #113. After #114: #115, #116,
#117 (parallel). After #117: #118 and #119 (parallel). #120 last.

Recommended start order:

1. Start #111, #112 and #113 in parallel (design/feasibility; no
   product source changes).
2. Record/accepted decisions (#111/#112/#113 recorded), then complete
   #114 (API/contract) per [ADR 0012](decisions/0012-v020-public-api-protocol-contract.md).
3. Implement #115, #116 and #117 in parallel on the approved contract.
4. Implement #118 and #119 after #117, with #111's execution-model
   outcome ([ADR 0009](decisions/0009-execution-model-and-concurrency.md))
   and macOS 15 arm64 + Linux x86-64 execution of its tracked probe
   battery as the gate for #118.
5. Complete #120 of the integration gate; request maintainer disposition.
   Any release/tag/publication is separate and requires fresh approval.

## v0.3.0 — Server Capability Expansion

- **Purpose:** Add the remaining 2025-11-25 server primitives and
  notification capabilities on top of the v0.2.0 core.
- **Scope:** Resources (`resources/list`, `resources/read`,
  `resources/templates/list`, text/blob contents, annotations, error
  `-32002`); resource subscriptions (`resources/subscribe`/
  `unsubscribe`, `notifications/resources/updated`) and list-change
  notifications for tools/prompts/resources; dynamic registration/list
  change policy if approved; Prompts (`prompts/list`, `prompts/get`,
  argument validation, prompt content types); Completion
  (`completion/complete` for prompts/resource templates); capability
  negotiation advertisement; integration of approved schema expansion
  and shared content models; content/pagination/caching-policy notes as
  applicable to 2025-11-25.
- **Non-goals:** MCP Client, 2026-07-28 subscription/listen and modern
  lifecycle, Streamable HTTP/OAuth, tasks, sampling/roots/elicitation
  unless a separate decision adds them; no legacy server-to-client
  requests in this milestone.
- **Dependencies:** v0.2.0 decisions/implementation (notification path,
  pagination, content blocks, API contract, capability model, Spinel
  schema feasibility); capability negotiation update; a new API
  contract decision for the new server surfaces; spec pin remains
  2025-11-25.
- **Deliverables:** Resource and prompt registries/handlers, subscription
  state and notification delivery, completion handlers, list_changed
  notifications, capability advertisement (only implemented features),
  API reference/contracts/examples, tests and native evidence.
- **Exit criteria:** Authored resource/prompt/completion/subscription
  wire tests pass on all supported CRuby series and pinned Spinel
  native targets; real-client interop with pinned ruby-sdk/Inspector
  recorded; list change notifications match the 2025-11-25 specification
  and bounds; docs and limits updated; no regression in tools/pagination/
  progress/cancellation/logging.
- **Verification:** Same full CRuby/native/oracle/wire/client evidence
  package; distribution/clean-runtime/measurement from one exact source
  revision before release readiness; explicit unsupported/limits.

### v0.3.0 issue graph

Created 2027-01-02 against Milestone #8; no implementation has started.
The decomposition preserves the v0.2.0 baseline and adds one shared
payload/pagination foundation issue (#146) so feature issues do not
conflict over the same protocol files.

```
#142 A (architecture + Spinel feasibility) ─┐
#143 B (subscription/list-change policy) ───┼─> #145 D (API/contract) ─> #146 L (shared foundation)
#144 C (schema expansion disposition) ──────┘                                     │
                                                                                   ├─> #147 E (resources) ─> #148 F (templates) ─┐
                                                                                   │        └──────────────> #151 I (subscriptions) ─┤
                                                                                   └─> #149 G (prompts) ────────────────────────────┼─> #150 H (completion)
                                                                                                                                  │
#143 policy + #145–#151 implemented features ─────────────────────────────────────────────────────────────────────────────────────┴─> #152 J (capabilities/list changes)
#142–#152 decisions + implementation ────────────────────────────────────────────────────────────────────────────────────────────────────> #153 K (integration gate)
```

Exact dependency edges:

- `#142`, `#143`, `#144` have no hard dependency and start in
  parallel (decision/feasibility work, no product source changes).
- `#145` depends on `#142`, `#143`, `#144`; it gates `#146` and
  `#147`–`#152`.
- `#146` depends on `#145` and gates `#147`–`#152` where shared
  payload/pagination/capability shapes are consumed.
- `#147` depends on `#145`, `#146`; `#149` depends on `#145`, `#146`
  (parallel with `#147`).
- `#148` depends on `#145`, `#146`, `#147`.
- `#151` depends on `#143`, `#145`, `#146`, `#147` (parallel with
  `#148`).
- `#150` depends on `#145`, `#146`, `#148`, `#149`.
- `#152` depends on `#143`, `#145`, `#146`, `#147`, `#148`, `#149`,
  `#150`, `#151` (only implemented/enabled capabilities may be
  advertised).
- `#153` depends on `#142`–`#152`; if `#144` approves schema expansion,
  only maintainer-authorized follow-up issues explicitly added to the
  milestone join the required list. Conditional follow-up scopes are
  not automatic blockers.

Parallel groups and recommended start order:

1. Start `#142`, `#143`, `#144` in parallel. Record the architecture,
   subscription/list-change policy and schema disposition. `#144` is a
   maintainer-disposition gate: if no explicit disposition is recorded,
   it remains open (approval-wait) and blocks `#145`/`#153`; ADR 0011's
   bounded non-regexp expansion is not treated as approved and
   `pattern`/`patternProperties` remain NO-GO/Unsupported.
2. Complete `#145` (v0.3.0 public API/protocol/compatibility contract)
   only after those records exist.
3. Implement `#146` (shared resource/prompt/completion payload models and
   bounded list pagination) on the approved contract.
4. Implement `#147` (resources/list/read) and `#149` (prompt
   list/get) in parallel; then `#148` (resource templates) and `#151`
   (resource subscriptions, also consuming `#143` policy) in parallel;
   then `#150` (completion) after `#148` and `#149`.
5. Implement `#152` (capability advertisement and approved list-change
   notifications) after all feature issues and `#143` policy, so no
   unimplemented capability is advertised.
6. Complete `#153` integration gate: reconcile contracts/API/docs,
   full CRuby/oracle/native/wire/client/distribution matrix from one
   exact source revision, and request maintainer disposition/sign-off.
   A tag, release or publication is separate and requires fresh
   explicit authorization.

Critical path: `#142`/`#143`/`#144` → `#145` → `#146` → `#147` →
`#148` → `#150` → `#152` → `#153` (eight dependency stages; `#149`
is parallel with `#147`, `#151` is parallel with `#148`). `#144` is
maintainer-gated, so an unresolved schema disposition blocks the chain
at `#145`; `#153` also remains open if a required Maintainer Decision
or sign-off is unrecorded.

Carried v0.2.0/v0.1.x conditions: additive/opt-in defaults with `:sync`
preserved; the documented synchronous ping/cancellation/EOF limits are
not silently upgraded; completed-ID reuse remains a sender obligation
with no lifetime detection/replay protection (#79); consumer security
responsibilities remain consumer-owned; v0.2.0 additive surface and
#120 sign-off request are consumed as baseline without reopening
v0.2.0 design; required CRuby 3.4.13/4.0.10/4.1.0 checks, 4.1.0
frozen-string-literal oracle (plus 4.0.10 comparison) and pinned Spinel
macOS 15 arm64 + Ubuntu 24.04 x86-64 evidence remain mandatory.

## v0.4.0 — MCP Client Foundation

- **Purpose:** Enable TTBC products (coding-worker, coding agents and
  other Ruby consumers) to act as MCP clients over stdio while sharing
  the pure protocol core with the server, without duplicating
  JSON/schema/error logic.
- **Scope:** Separate `AotMCP::Client` namespace and state machine;
  stdio client transport with subprocess/EOF/stderr handling; legacy
  2025-11-25 lifecycle initiation and capability negotiation; request
  IDs/non-reuse/pending map; timeouts/cancellation; `tools/list`/
  `tools/call`; resources/prompts reads once server parity exists;
  client-side handling of server-originated notifications and (if
  approved) roots/sampling/elicitation requests; shared boundary decision
  from #112 implemented without breaking server API; era negotiation
  foundation prepared for v0.5.0.
- **Non-goals:** Streamable HTTP/OAuth client (v0.6.0); modern
  2026-07-28 client/MRTR (v0.5.0); server code changes beyond pure
  shared pieces; tasks; dynamic loading/reflection; new server
  capabilities.
- **Dependencies:** v0.2.0 #112/#114 boundary/API decisions and #111
  execution model; v0.3.0 server primitives for parity fixtures; a
  reviewed client public API contract (frozen v0.x additions).
  Legacy server-originated requests depend on an explicit maintainer
  decision given 2026-07-28 deprecation.
- **Deliverables:** Independent client implementation, transport
  contract, shared core usage, client API docs/reference, examples,
  interop matrix against pinned ruby-sdk server and aot_mcp server.
- **Exit criteria:** Client completes initialize/tools/resources/prompts
  flows against pinned ruby-sdk server and aot_mcp server over real
  stdio pipes; timeout/cancellation/server-request/MRTR-related tests
  (as scoped) pass; zero runtime dependencies preserved; CRuby 3 series +
  4.1.0 oracle and pinned Spinel native macOS/Linux tests pass; wire
  parity/evidence recorded; docs/limits updated.
- **Verification:** Authored protocol/error/timeout/cancellation tests;
  real raw-pipe and subprocess tests; pinned SDK client/server
  interoperability; native build/tests on both targets; distribution/
  measurement checks if client ships in artifacts.

## v0.5.0 — Modern Protocol 2026-07-28

- **Purpose:** Support the latest published stable MCP revision
  `2026-07-28` alongside the existing 2025-11-25 server (dual-era), so
  current clients and TTBC products can use the stateless modern
  lifecycle without abandoning legacy clients.
- **Scope:** Reviewed spec-pin update (new spec repo commit/tag in
  `docs/pins/toolchain.json` and ADR deciding dual-era vs modern-only
  scope); per-request `_meta` protocol version/client capabilities/
  clientInfo/serverInfo; `server/discover`; `resultType`;
  MRTR `InputRequiredResult`/`inputRequests`/`inputResponses`/
  `requestState` with integrity/principal/replay rules; modern error
  code allocation `-32020..-32022`; caching hints `ttlMs`/`cacheScope`;
  `subscriptions/listen` acknowledgement/correlation/cancellation design;
  deprecation treatment for roots/sampling/logging; optional extensions
  map awareness; client era negotiation (foundation from v0.4.0).
- **Non-goals:** Streamable HTTP/OAuth implementation (v0.6.0);
  deprecated 2024-11-05 HTTP+SSE; tasks extension, skills/apps/server
  cards; removing legacy 2025-11-25 support; HTTP-only `x-mcp-header`
  implementation before transport exists (design note only).
- **Dependencies:** v0.2.0 execution/transport boundaries; v0.3.0 server
  primitives; v0.4.0 client; reviewed spec-pin/ADR decision; Spinel
  streaming/concurrency feasibility where required. This milestone
  changes the pinned protocol revision only after a separate reviewed
  decision.
- **Deliverables:** Dual-era server/client support, spec pin/ADR update,
  message/metadata/MRTR/resultType/caching/subscriptions implementation,
  compatibility matrix and deprecation migration notes, native evidence.
- **Exit criteria:** Both eras are exercised by authored wire tests and
  real clients; legacy 2025-11-25 behavior unchanged for legacy
  handshakes; modern requests validated per-request; unsupported
  capabilities/methods fail with pinned errors; CRuby/native matrices
  and clean-runtime evidence pass; docs/limits updated; no silent
  removal of legacy support.
- **Verification:** Dual-era wire/normal/error/boundary tests per spec
  requirement set; real-client interop (pinned ruby-sdk supports both
  eras; Inspector where applicable); CRuby 3 series + 4.1.0 oracle;
  pinned Spinel native both targets; distribution/measurement from one
  exact source revision.

## v0.6.0 — Remote MCP

- **Purpose:** Enable remote MCP deployments with Streamable HTTP and
  OAuth 2.1 resource-server/client authorization, while preserving the
  stdio-first native product and explicit Spinel support boundaries.
- **Precondition:** Dedicated Spinel HTTP/TLS/socket feasibility
  investigation must PASS on both required native targets, or a
  Maintainer Decision must explicitly define a separate approved
  artifact/support matrix. A CRuby-only remote adapter must never be
  introduced silently.
- **Scope:** Streamable HTTP server and/or client transport (single
  endpoint, POST JSON/SSE response, GET/DELETE rules as applicable),
  2025-11-25 session management and 2026-07-28 stateless per-request
  behavior, Origin/Host/DNS-rebinding protections, request size/header
  validation, `Mcp-Method`/`Mcp-Name`/custom headers as applicable,
  OAuth 2.1 Protected Resource Metadata/AS discovery/PKCE/resource
  indicators/token audience binding/CIMD/DCR deprecation policy, TLS
  and certificate handling, security best practices and token-passthrough
  prohibitions, tests/negative controls, distribution/measurement
  updates.
- **Non-goals:** Deprecated 2024-11-05 HTTP+SSE transport; external
  identity providers or authorization-server implementation; task
  extension; non-MCP network features; weakening stdio security/limits.
- **Dependencies:** v0.5.0 dual-era/modern lifecycle; v0.4.0 client;
  v0.2.0-B transport boundary and execution model; Spinel HTTP/TLS
  feasibility PASS/maintainer decision; transport/security contract
  decision; spec pin update already done in v0.5.0.
- **Deliverables:** Transport abstraction implementation, HTTP adapter
  (mountable server and/or client), OAuth 2.1 support, security
  contract/tests, updated distribution/support matrix, native or
  approved-artifact evidence.
- **Exit criteria:** Transport/authorization contract documented;
  authored happy/error/security/negative-control tests (origin, DNS
  rebinding, token audience/token passthrough, size limits, session
  isolation, cancellation/stream handling) pass on all supported CRuby
  series and, if native is claimed, pinned Spinel macOS arm64 + Linux
  x86-64; real-client interop (pinned ruby-sdk/Inspector HTTP modes if
  available) recorded; clean-runtime/distribution/measurement evidence;
  docs/limits updated.
- **Verification:** Full CRuby/native matrix, real HTTP loopback and TLS
  tests on both required targets (or approved scope), negative security
  controls, wire parity/interop, clean-runtime/measurement evidence.

## Deferred / backlog (not committed)

- Tasks extension (`io.modelcontextprotocol/tasks` beta / 2025-11-25
  experimental tasks): requires durable async execution, storage,
  polling/streaming and authorization-context binding; needs its own
  decision.
- MCP Apps/Skills/Server Cards and other ecosystem extensions: not
  required for TTBC product scope; implement only with an explicit
  extension decision.
- Full official conformance suite adaptation for stdio: verification
  improvement, not a product feature; track separately.
- Additional OS/architecture/ABI/Ruby-series support: only after
  explicit validation and update of the support matrix.

## Maintainer decisions required before/within the roadmap

See [post-v010-architecture-impact.md](post-v010-architecture-impact.md)
"Decisions that require maintainer disposition": execution-model upgrade
and default concurrency, handler context API, cancellation/deadline
semantics, legacy S2C features vs deprecation, transport seam scope,
shared core vs refactor, spec pin/modern revision scope, Spinel fallback
policy (no silent CRuby-only), remote support matrix, external
dependencies. In addition, publication/tagging/release approval for each
milestone remains separate and explicit; this roadmap does not authorize
v0.2.0+ implementation or release beyond the created v0.2.0 and v0.3.0
issues.

## Links to created milestones and issues

- Milestones: [v0.1.1 #6](https://github.com/ttbc-dev/aot_mcp/milestone/6),
  [v0.2.0 #7](https://github.com/ttbc-dev/aot_mcp/milestone/7),
  [v0.3.0 #8](https://github.com/ttbc-dev/aot_mcp/milestone/8),
  [v0.4.0 #9](https://github.com/ttbc-dev/aot_mcp/milestone/9),
  [v0.5.0 #10](https://github.com/ttbc-dev/aot_mcp/milestone/10),
  [v0.6.0 #11](https://github.com/ttbc-dev/aot_mcp/milestone/11).
- v0.2.0 issues: [#111 A](https://github.com/ttbc-dev/aot_mcp/issues/111),
  [#112 B](https://github.com/ttbc-dev/aot_mcp/issues/112),
  [#113 I](https://github.com/ttbc-dev/aot_mcp/issues/113),
  [#114 C](https://github.com/ttbc-dev/aot_mcp/issues/114),
  [#115 D](https://github.com/ttbc-dev/aot_mcp/issues/115),
  [#116 E](https://github.com/ttbc-dev/aot_mcp/issues/116),
  [#117 F](https://github.com/ttbc-dev/aot_mcp/issues/117),
  [#118 G](https://github.com/ttbc-dev/aot_mcp/issues/118),
  [#119 H](https://github.com/ttbc-dev/aot_mcp/issues/119),
  [#120 J](https://github.com/ttbc-dev/aot_mcp/issues/120).
- v0.3.0 issues: [#142 A](https://github.com/ttbc-dev/aot_mcp/issues/142),
  [#143 B](https://github.com/ttbc-dev/aot_mcp/issues/143),
  [#144 C](https://github.com/ttbc-dev/aot_mcp/issues/144),
  [#145 D](https://github.com/ttbc-dev/aot_mcp/issues/145),
  [#146 L](https://github.com/ttbc-dev/aot_mcp/issues/146),
  [#147 E](https://github.com/ttbc-dev/aot_mcp/issues/147),
  [#148 F](https://github.com/ttbc-dev/aot_mcp/issues/148),
  [#149 G](https://github.com/ttbc-dev/aot_mcp/issues/149),
  [#150 H](https://github.com/ttbc-dev/aot_mcp/issues/150),
  [#151 I](https://github.com/ttbc-dev/aot_mcp/issues/151),
  [#152 J](https://github.com/ttbc-dev/aot_mcp/issues/152),
  [#153 K](https://github.com/ttbc-dev/aot_mcp/issues/153).
- Existing release-readiness issues: [#104](https://github.com/ttbc-dev/aot_mcp/issues/104)
  (RubyGems/v0.1.1, PR #107), [#109](https://github.com/ttbc-dev/aot_mcp/issues/109)
  (macOS CI consolidation), [#110](https://github.com/ttbc-dev/aot_mcp/pull/110)
  (#103 post-merge docs PR), plus merged #103 and #105.
- Supporting records: [post-v010-feature-gap-analysis.md](post-v010-feature-gap-analysis.md),
  [post-v010-spinel-feasibility.md](post-v010-spinel-feasibility.md),
  [post-v010-architecture-impact.md](post-v010-architecture-impact.md),
  [results/2026-12-30-post-v010-spinel-feasibility-probe.md](results/2026-12-30-post-v010-spinel-feasibility-probe.md).
