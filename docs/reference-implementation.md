# Reference implementation investigation

Recorded 2026-12-13. Exact inspected revisions are pinned in
[pins/toolchain.json](pins/toolchain.json). This document summarizes
what exists; it does not authorize copying — see
[licensing.md](licensing.md) and [../THIRD_PARTY.md](../THIRD_PARTY.md).

## Official Ruby MCP SDK (`modelcontextprotocol/ruby-sdk`)

**2026-12-25 re-verification note (after Fluxpinel merged into Spinel on
2026-12-07, matz/spinel `553ca94e`):** the official `mcp` gem 1.10.0 and
1.13.1 run under the Fluxpinel interpreter with a single application-side
`Psych::TreeBuilder` stub class (SDK unmodified) — stdio `initialize`,
`tools/list` and `tools/call` verified on both 1.10.0 and 1.13.1, with
`define_tool` echo and `server/discover` verified on 1.13.1;
skills (SEP-2640) remain unusable on the reduced `psych`, which lacks
`Psych.parse`, `TreeBuilder` and `Nodes` (source inspection; the skills
runtime path was not exercised). Spinel AOT still cannot compile
it: rejected at `regexp_parser` 2.13.4
`expression/methods/construct.rb:23`, and `xpin compile`'s fallback
interpreter-embedded binary fails at runtime with `NameError:
uninitialized constant MCP::ResultType` (re-verification build spinel
`bfdaf3511f`, macOS arm64; the pinned toolchain remains
`master-22e95820`; evidence in
[results/2026-12-25-fluxpinel-reverification.md](results/2026-12-25-fluxpinel-reverification.md);
the 12-item inventory below was recorded at Spinel `112bae85` and is not
re-enumerated under the re-verification build). This changes why
ruby-mcp exists — no-interpreter AOT, zero runtime dependencies, small
single binary, static auditability — not the decision to maintain it.

Inspected at `87cb94cc` (main HEAD, 2026-12-12); latest release
v1.13.1 (2026-12-08). A prior measurement at `8659de74` (2026-11-30)
counted **87 lib files / 20,321 lines** and **98 test files / 55,318
lines**; re-measurement at `87cb94cc` gives **100 lib files / 22,549
lines** and **107 test files / 59,761 lines**. The +13 lib files are
all extension surface (SEP-2663 tasks, SEP-2577 subscriptions,
`client_capabilities`, `duration`); the server-stdio core grew
moderately via dual-era dispatch. Full structural diff and component
classification:
[results/2026-12-13-reference-inventory.md](results/2026-12-13-reference-inventory.md).

- Entry point `lib/mcp.rb` uses `autoload`. `MCP::Server` handles
  protocol requests; `MCP::Server::Transports::StdioTransport` does
  bounded UTF-8 stdio I/O; `MCP::Tool` carries name/description/
  input-output schema metadata plus call/response APIs, set up via
  inherited hooks and instance-variable metadata.
- Runtime dependencies: `json_schemer >= 2.4` only, which transitively
  pulls `hana`, `regexp_parser`, `simpleidn`, `bigdecimal` (a native
  extension), `net/http`, `uri`, `ipaddr`, `openssl`, `set`, `pathname`,
  `forwardable`, and `timeout`. Gemspec requires Ruby >= 2.7.
- Measured load closure (CRuby 3.3.6 trace at `87cb94cc`): a stdio
  tool server touches **48 of 100 lib files** plus ~195 stdlib/gem
  files. Notable eager edges: `openssl` via
  `server/request_state_security.rb`, `monitor`/`time` via the new
  `server/task*` machinery, and — correcting an earlier note that put
  `psych` behind unused json_schemer vocabularies — `psych` loads at
  `Server.new` because `Server#initialize` unconditionally calls
  `Skill.file_map`/`file_roots` → `skill/frontmatter` → `psych` (true
  at both SHAs).
- Supported protocol surface at pin time: legacy `initialize` handshake
  negotiating 2024-11-05 … 2025-11-25, plus the modern `server/discover`
  handshake negotiating 2026-07-28 (evidence: devflow-spike wire
  transcripts; see below).
- Tests cover JSON-RPC, tools, schema, transports, stdio client,
  lifecycle, conformance runners, plus a large OAuth/HTTP/client surface
  a server-only library does not need.

### Structures that are problematic under Spinel

From the devflow spike's nine compile iterations against the SDK
(documented blocker inventory, all at the previous Spinel pin
`112bae85`):

1. `autoload` never resolves at runtime (`require "mcp"` compiles;
   `MCP::Server` raises `uninitialized constant`).
2. `extend self` + external `Mod.method` calls unsupported
   (`module_function`/`def self.` are fine).
3. `IO#set_encoding` on stdio unsupported.
4. `&block` captured by a nested proc unsupported.
5. `Proc#/Method#parameters` reflection unsupported (kwargs-filtering
   dispatch sites).
6. Native/absent packages: `bigdecimal` (C ext), `psych`, `ipaddr` —
   reachable only through unused json_schemer vocabularies.
7. `.new` on a control-flow-expression receiver (`case…end.new`).
8. regexp_parser's version bootstrap is structurally reflection-driven
   (`Dir[]` + dynamic `require_relative`, `const_get`/`const_set`/
   `const_missing`/`Gem::Version`).
9. `simpleidn` needs `unicode_normalize` (IDNA vocab).
10. `Tool#define` uses `Class.new` + `define_singleton_method`.
11. Various `Ractor`/`Regexp::NOENCODING` references.
12. After all constructs were rewritten, `analyze_program` did not
    terminate (`specialize_inherited_cls_new` → `cmethod_reaches_override`
    recursion; 78 CPU-min, killed). A compiler bound, not an adaptation.

Status against candidate `355f03cb` (2026-12-13, per
[results/2026-12-13-reference-inventory.md](results/2026-12-13-reference-inventory.md)):
the constructs behind items 1–11 all have in-range upstream fix commits
and/or passing ambient-`b3719ce6` probes — `autoload` (incl. the SDK's
namespaced shape), `extend self`, `IO#set_encoding`, nested-`&block`
capture, `Proc#/Method#parameters`, `case…end.new`, `Class.new` +
`define_singleton_method`, `method_missing`, `Dir[]`/`const_get`/
interpolated `require_relative`/`Gem::Version`, and `unicode_normalize`
— while `bigdecimal`, `psych` (reduced API), `ipaddr`, `net/http`,
`openssl`, and `monitor` now exist as packages. `const_missing` stays
undispatched, `Ractor` stays absent (gem refs are `defined?`-guarded),
and item 12 (`analyze_program` non-termination) is undecidable without
a candidate build — handed to the toolchain issue. Ambient probes are
informational; native claims wait for the pinned build.

Conclusion drawn there and adopted here: **an independent, statically
written implementation is the route under test** — the SDK remains the
behavior reference and the interop client, not a compile target. M0-A
re-verifies this inventory on the new Spinel candidate.

## MCP Inspector (`modelcontextprotocol/inspector`) — harness-only client

Pinned as npm `@modelcontextprotocol/inspector` **2.13.0** in
[pins/toolchain.json](pins/toolchain.json) (`research.mcp_inspector`,
including npm registry integrity and shasum). M3-D (issue #63) exercises
it as independent real MCP client #2 in CLI stdio legacy-compatible mode
(`--cli --format json --quiet`) against the packaged product binary and
the extracted CRuby source entry point. The npm install lives under
`.tmp/inspector-2.13.0` and is harness-only: it is never a runtime or
product dependency, and web UI/TUI/modern protocol era/HTTP-SSE-OAuth
modes stay outside the supported server target (explicit findings, not
PASS). License status observed in the installed package LICENSE matches
the ruby-sdk MIT→Apache-2.0 transition; no Inspector code or fixtures are
copied into this repository.

## MCP specification and schema

`modelcontextprotocol/modelcontextprotocol` at `f440e1ea` (2026-12-10).

- Current protocol revision is **2026-07-28**, whose model uses
  per-request metadata and `server/discover` instead of the legacy
  initialize handshake; it is not interchangeable with 2025-11-25.
- Versioned contracts for **2025-11-25** (lifecycle, transports,
  server/tools, schema) remain published — chosen as the first target;
  rationale in [decisions/0002](decisions/0002-protocol-revision-2025-11-25.md).
- The selected revision uses JSON Schema 2020-12 as its default dialect
  for tool `inputSchema`.

## Official conformance suite

`modelcontextprotocol/conformance` at `96a6f947` (2026-11-10), package
`0.2.0-alpha.12`. Contains a `requirements/2025-11-25.yaml` requirement
set (a later reconstruction, not a suite frozen on release day). Its
server CLI is HTTP-only at this pin — a stdio server needs a transparent
adapter or case-level reuse; applicability is M0-F scope. Conformance
is evidence, not a certification claim.

## Prior TTBC spike evidence (read-only references)

`shimpeiws/spike-spinel-devflow` (private) — a Ruby+Spinel feasibility
program whose MCP findings apply directly:

- **Protocol surface over real stdio**: full wire-transcript battery
  against the pinned SDK (mcp 1.10.0): version negotiation map,
  capabilities, tools/list/call, JSON-RPC error codes (-32700/-32601/
  -32602/-32603), notification silence, id echo, flush, EOF,
  >4 MiB frame bound, clean-stdout invariant, sdk-client interop.
- **Official-SDK-under-Spinel**: the 12-item blocker inventory above.
- **cMCP + FFI route**: vendored cMCP `4e32a11e` + a C bridge compiled
  into a Spinel binary — 35/35 wire-battery PASS, packaged, clean-runtime
  verified on **macOS arm64 and Linux x86-64**, exercised by MCP
  Inspector, Claude Code, and pi. Demonstrates feasibility of a native
  MCP server; costs a second (C) protocol implementation and FFI
  boundary discipline — this project exists to get the same outcome in
  Ruby.
- **Native I/O slice**: subprocess/pipe/deadline patterns compile and
  pass natively after bounded adaptations; recorded divergences include
  yielded-block + `ensure` misdelivery, `rescue <variable>` not
  class-matching, `Process.spawn` env/splat limitations, opaque
  `Process::Status`, splat non-expansion.
- **Distribution**: 1.3–2 MiB native binaries linking only system
  libraries, `env -i` clean-runtime smokes, measurements on both
  platforms. Reusable machinery: packaging scripts, transcript battery,
  wire-test corpus — pending a license/reuse audit (M0-A).

`shimpeiws/spike-eval-free-mcp` (private) — a prior bootstrap of this
same project concept. Its research (SDK inventory, protocol revision
decision), architecture sketch, validation plan, and issue decomposition
informed this repository's docs; it executed no MCP experiments. Its
pending work is superseded by this repository under ttbc-dev.

`ttbc-dev/dan` (private) — a work-selection engine; a prospective future
consumer of ruby-mcp, not a design driver.

## Reuse vs. independent implementation

Two distinct activities, kept separate:

- **Independent implementation** (default): all library code in `lib/`
  is original, written against the spec. The SDK's *behavior* is
  referenced through its published spec compliance and wire transcripts.
- **Reuse/port** (exception): individual tests, fixtures, or small
  utilities may be ported only after the per-file license check in
  [licensing.md](licensing.md) is recorded — the SDK is in a mixed
  MIT/Apache-2.0 transition, so file-level provenance is mandatory.
