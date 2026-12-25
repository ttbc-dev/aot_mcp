# M3 compatibility and distribution verification contract

Status: **frozen for M3 implementation**, 2026-12-21 ([issue #60](https://github.com/ttbc-dev/ruby-mcp/issues/60)).
This contract translates the M2-H hand-off
([results/2026-12-21-m2-h-wire-gate.md](results/2026-12-21-m2-h-wire-gate.md))
into a verifiable distribution contract. It does not reopen the M2
protocol design and does not treat the M0 experiment as the product. API
freeze, license adoption and public release mechanics stay in M4.

## M2 hand-off reconciliation (source at main `5111df9`)

| Item | Actual state (verified evidence) |
| --- | --- |
| Library surface (provisional until M4) | `RubyMCP::Server` (`new(server_info:, instructions:)`, `register`, `seal`, `sealed?`, `serve_stdio(input:, output:)` returning `0`/`1`), `RubyMCP::ToolRegistry`, `RubyMCP::ToolDispatch`, `RubyMCP::Transport::Stdio`, `RubyMCP::Session::Lifecycle`, `RubyMCP::Session::RequestTracker`, `RubyMCP::Protocol::{JSONCodec,Envelope,Payload,Boundary}`, `RubyMCP::Schema::{Definition,Validator}`, `RubyMCP::VERSION = "0.0.0"` |
| Reference consumer | [examples/stdio_server.rb](../examples/stdio_server.rb) with three static tools (`echo`, `status` with outputSchema/structuredContent, `word_count`) under [examples/stdio_server/tools/](../examples/stdio_server/tools/) |
| Product tests | 18/18 PASS on CRuby 4.0.10, CRuby 3.4.13, the 4.0.10 frozen-string-literal oracle, and pinned Spinel `22e95820` native binaries (macOS arm64 local + CI, Linux x86-64 CI run `50802353876`) |
| Wire conformance | Authored 13-case wire matrix + 24 verifier negative controls PASS on CRuby and compiled native fixture on both platforms ([m2-h evidence](results/2026-12-21-m2-h-wire-gate.md)) |
| Real client | Pinned `ruby-sdk` `87cb94cc` (v1.13.1, legacy 2025-11-25 mode, `json_schemer` 2.5.0 harness-only) PASS on CRuby 3.4.13/4.0.10 and both native platforms; pin enforced by `sdk_checkout_is_pin` |
| Pins | [pins/toolchain.json](pins/toolchain.json): protocol `2025-11-25` @ `f440e1ea`, CRuby 4.0.10 / 3.4.13, Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`, ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11` |
| CI policy | #21 spend gate: heavy pinned-Spinel legs on main push / manual dispatch only (currently Blacksmith runners; the switch to standard GitHub-hosted runners is M4) |

### M2 conditions carried forward (classified, not silently upgraded)

| Condition | M2 evidence | M3 classification |
| --- | --- | --- |
| Synchronous ping limit | Idle ping 0–1 ms; ping during 1.5 s handler work answers at ~1.51 s after the tool reply ([m2-h measurements](results/2026-12-21-m2-h-wire-gate.md)) | **Support claim limit**: M3 claims a synchronous single-reader/single-writer stdio server; no prompt-ping-during-work or concurrent-cancellation claim. Maintainer acceptance of the M2-A gate remains required for M2 sign-off and is escalated in #66, not waived here. |
| Completed-ID reuse rejection and 4,096-ID / 4 MiB seen-history cap | Superseded by #79 (maintainer direction 2026-12-23): the lifetime cap and completed-ID rejection are removed before v0.1.0; bounded outstanding-request accounting only (one pending ID, one active record), duplicate pending/active IDs still `-32600` | **Resolved by #79 — release blocker cleared in the product**: #63/#66 must state in the support matrix that a client MUST NOT reuse an ID in a session and the server promises no lifetime detection or replay protection (reuse is a sender violation, not compliant, no idempotence). Candidate artifacts and #63/#64/#65 evidence must be regenerated after #79 lands. |
| Pinned tools security requirements | Wire outcomes are sanitized (P-1..P-9); consumers own access control, rate limits and result sizing | **Consumer responsibility**: artifacts ship the library and a fixed three-tool reference server; no arbitrary tool discovery. M3 security review (#64/#66) verifies sanitization and clean-runtime isolation only. |
| Protocol subset | MCP 2025-11-25 stdio server surface only; text content; single-page list; no HTTP/OAuth/client/resources/prompts/sampling/tasks/new generation | **Scope boundary**: no M3 support claim outside the subset; unsupported features stay named. |

## Target matrix and oracles

| Target | Role | Required? | Oracle / proof |
| --- | --- | --- | --- |
| CRuby 3.4.x (3.4.13) | compatibility series | Required | `ruby tools/check.rb` (product tests + pins + links) |
| CRuby 4.0.x (4.0.10) | development pin + compatibility series | Required | `ruby tools/check.rb` |
| CRuby 4.0.10 with `--enable-frozen-string-literal` | language-differential oracle (ADR 0004) | Required, separate status | `tools/product_test.rb` under the flag; never substitutes for a platform leg |
| Pinned Spinel `22e95820` native, macOS arm64 | distribution target | Required (executed binary, not only compiled) | `tools/native_test.rb`, `make wire-test`, packaged-binary verification |
| Pinned Spinel `22e95820` native, Linux x86-64 | distribution target | Required (executed binary; CI leg per #21) | same as macOS on the Linux runner |
| Pinned `ruby-sdk` `87cb94cc` (v1.13.1, legacy mode) | real client #1 (harness-only) | Required | initialize → initialized → list → call against packaged binary on both platforms and CRuby series; `sdk_checkout_is_pin` |
| MCP Inspector `2.13.0` CLI (stdio, legacy-compatible mode) | independent real client #2 | Required | `npx @modelcontextprotocol/inspector@2.13.0 --cli <binary> --method tools/list` (+ `tools/call`); record actual negotiated `protocolVersion` (must be `2025-11-25`) and npm integrity/sha; M0-F verified it on macOS only — Linux is required in M3 |

- **Minimum tested OS/ABI**: macOS 15 arm64 (Darwin 24/25, system
  libraries only) and Ubuntu 24.04 x86-64 (glibc). No claim for other OS
  versions, architectures, musl, or newer protocol generations.
- **Oracle rule**: the authored wire driver and product tests govern
  conformance; SDK/Inspector success is interop evidence only; the
  frozen-string-literal run is a language oracle only. Missing required
  legs are `NOT RUN` and block the gate; required mode fails, never
  silently skips.

## Distribution artifact shape and identity

- **Artifact**: a per-platform candidate distribution tarball containing
  (a) the product library consumer source (`lib/**`), (b) a runnable
  reference server binary built from the product library and
  [examples/stdio_server.rb](../examples/stdio_server.rb) — a fixed
  three-tool server (`echo`, `status`, `word_count`), **not** a generic
  executable that discovers arbitrary tools at runtime — and (c) an
  install/usage note plus the authored session sample.
- **Names**: `build/dist/mcp-example-server-<version>-<os>-<arch>.tar.gz`
  (deterministic single path from a resolver script; no glob/`head -1`
  artifact pick). `<version>` comes from one authoritative source
  (`RubyMCP::VERSION` in [lib/ruby_mcp/version.rb](../lib/ruby_mcp/version.rb),
  reported with the reference server's `serverInfo.version`); `<os>` and
  `<arch>` follow `uname -s`/`uname -m` lowercase.
- **Manifest**: every verification writes `manifest.json` bound to the
  candidate: tarball SHA256, binary SHA256, source git commit (clean
  tree required), Spinel/CRuby pins from `docs/pins/toolchain.json`,
  platform, build command, and client identities (SDK commit/version,
  Inspector version/integrity, negotiated protocol version).
- **Build-once-verify-many**: one tarball per platform is built once and
  every check (inspect, clean smoke, wire matrix, real clients,
  measurements) consumes that same SHA256-bound artifact. A mismatched
  artifact (stale, swapped, modified) must fail the gate; stale
  artifacts are deleted before a build and before verification.
- **Candidate vs release**: M3 produces candidate distribution artifacts
  only. No tag, GitHub release, package publication or repository
  visibility change happens in M3; M4 (#67–#73) owns those.
- **Future build-path note (2026-12-25, #89)**: Fluxpinel `xpin compile`
  was evaluated as a future distribution build path and is **not**
  adopted; the pinned `spinel -o` build remains the required path. See
  [2026-12-25 xpin compile evaluation](results/2026-12-25-xpin-compile-evaluation.md).

## Clean runtime, dependencies, licensing and measurements

- **Clean-runtime isolation**: run the packaged binary with `env -i`
  (no Ruby, Spinel or repo tooling on `PATH`), from a working directory
  outside the checkout, with a throwaway `HOME`, no network, and the
  authored session over stdin/stdout; stdout must carry only MCP
  messages and the process must exit cleanly. Any dependence on the
  build host environment fails the leg.
- **Shared-library dependency allowlist** (M0-F gate, unchanged):
  macOS arm64 `otool -L` allows only `/usr/lib/libSystem.B.dylib`; Linux
  x86-64 `ldd` allows only `{linux-vdso.so.1, libm.so.6, libc.so.6,
  ld-linux-x86-64.so.2}`. `not found`, uninspectable platforms or a new
  dependency are FAIL unless a reviewed policy change is recorded in a
  results doc. Native compilation is never equated with static linking.
- **Embed/license inventory**: record every embedded component (product
  `lib/**`, example consumer tools, Ruby stdlib JSON usage, Spinel
  runtime) and its provenance/notice status per
  [THIRD_PARTY.md](../THIRD_PARTY.md) and
  [licensing.md](licensing.md). License adoption is M4 (#69). **M4 policy
  update (2026-12-24, issues #67/#69):** the maintainer recorded MIT OR
  Apache-2.0 (TTBC) as the project license policy pending #69
  implementation; living docs and newly generated candidate
  NOTICE/inventory state the recorded policy with ALL RIGHTS RESERVED
  until #69 adds LICENSE/NOTICE files (see
  [m4-release-contract.md](m4-release-contract.md) §1). This M4 policy
  note supersedes the M3 contract's pre-decision notice wording for
  living docs and newly generated notices. Historical M3 candidate
  artifacts/evidence at their original revisions remain historical and
  are not rewritten. No third-party fixture without provenance.
- **Measurement workloads and units** (observations, not budgets unless
  the maintainer sets one in #65):
  1. artifact size: tarball bytes and binary bytes;
  2. cold-start latency: wall time from spawn to the first `initialize`
     reply, milliseconds, ≥30 samples (median/min/max);
  3. peak RSS after initialize + tools/list + one tools/call, KiB;
  4. idle ping latency: milliseconds, ≥30 samples;
  5. reference call latency (`echo`), milliseconds, ≥30 samples;
  recorded per platform with exact commands, sample counts and source
  and binary identity.

## Gate and negative-control matrix

| Gate / control | Requirement | Owner |
| --- | --- | --- |
| Contract freeze | This document committed after maintainer review; execution graph in roadmap/AGENTS | #60 (this) |
| Product artifact build | Deterministic name/version source, product-lib binary, manifest.json, atomic write, stale-artifact removal | #61 |
| Immutable artifact binding | Verification refuses any artifact whose SHA256 differs from manifest.json; negative controls: modified tarball, swapped binary, stale/missing artifact, toolchain-absent NOT RUN vs required-mode failure | #62 |
| Wire parity + real clients on packaged binary | Wire matrix + verifier negative controls and both real clients (SDK pin enforced, Inspector 2.13.0 negotiated `2025-11-25`) against the packaged binary on both platforms and both CRuby series; parity report | #63 |
| Clean runtime + dependency/provenance audit | `env -i` outside-checkout session, dependency allowlist gate, embed/license inventory, provenance check | #64 |
| Measurement | The five workloads above on both platforms, bound to one artifact | #65 |
| M3 readiness gate + M4 hand-off | All required legs PASS (or explicit maintainer acceptance of a named condition); support matrix, limitations and M4 hand-off committed; M2-A open conditions escalated with evidence | #66 |

**Execution graph** (mirrors the issue dependencies): `#60 → #61 → #62 →
{#63, #64, #65} → #66`. #63/#64/#65 all depend on #62 (the immutable
candidate artifact); #66 gates on all three. Issue #79 (remove the
lifetime request-ID history cap before v0.1.0, maintainer direction
2026-12-23) is a release-blocker correction that supersedes only the
provisional completed-ID/history policy from #40/#42: harness-only work
may proceed against the existing interfaces, but final #63/#64/#65
evidence must be generated from candidate artifacts rebuilt after #79
(under #62's immutable binding). No required gate is waived.

## Negative controls required in M3 evidence

- Verifier: wire predicates reject wrong ID/code/channel, `result`+`error`,
  invalid results, missing and unexpected replies (existing 24-control
  self-test); the semantic session oracle rejects non-MCP stdout; SDK pin
  mismatch and Inspector negotiated-version mismatch fail.
- Artifact: a tarball or binary whose SHA256 does not match
  `manifest.json` fails; a compiler that exits 0 without output cannot
  pass on a stale binary; a missing toolchain in required mode is nonzero.
- Runtime: disallowed shared library or unresolved dependency fails; a
  leaked Ruby/Spinel on `PATH` must not be required (the session runs
  under `env -i`); stdout contamination fails.

## Out of scope for M3

HTTP/SSE transports, OAuth, MCP client features, Resources/Prompts/
sampling/tasks, the modern 2026-07-28 discovery generation, gem
publication, API freeze, license adoption, repository publication and
CI runner migration (all M4 or explicitly non-goals).
