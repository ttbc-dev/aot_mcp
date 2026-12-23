# Experiment result: M3-D cross-runtime wire parity and independent MCP client interoperability

Status: **PASS** on every required leg — CRuby 4.0.10 and 3.4.13
(plus the 4.0.10 frozen-string-literal oracle), the extracted packaged
native binary for macOS arm64 (local host and macOS 15 CI) and Linux
x86-64 (CI), with both independent real clients (pinned ruby-sdk
`87cb94cc` and pinned MCP Inspector `2.13.0`).

Issue: #63 — M3-D: Verify cross-runtime wire parity and independent MCP
client interoperability. Candidate source revision
`20e410a0328c96ac61808543e026f547f1436396`, which includes the #79
request-ID history cap removal and the #64 clean-runtime gate; the
candidate artifacts below were rebuilt from that clean-tree revision
(after #79, per the frozen contract).

## Reproduction

- Date: 2026-12-23
- Hosts:
  - local macOS arm64 — macOS 26.7.1, Darwin 25.6.0, `arm64-darwin25`
  - CI `blacksmith-6vcpu-macos-15` — macOS 15 arm64
  - CI `blacksmith-2vcpu-ubuntu-2404` — Ubuntu 24.04 x86-64
  - CI run [51281364618](https://github.com/ttbc-dev/ruby-mcp/actions/runs/51281364618)
    (`workflow_dispatch` on `issue-63-agent` at `20e410a`, #21 spend
    policy)
- Source revision: `20e410a0328c96ac61808543e026f547f1436396` (clean tree
  at every candidate build; `package.sh` refuses a dirty tree). Both CI
  platform legs and the local leg built and verified this same commit.
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  Spinel `22e9582018369e9156ac36a2ccf599dede7916c3`
  (`master-22e95820`, resolved compiler SHA256
  `0be86c3ac1f719f941fcbafe3465c2a911301c72084d62d2755140d13c9490fa`),
  CRuby 4.0.10 (development pin and frozen-string-literal oracle) and
  3.4.13 (compatibility series), protocol `2025-11-25`.
  Runtime versions: [runtime-versions.txt](2026-12-23-m3-d-wire-parity/runtime-versions.txt),
  [linux-node-versions.txt](2026-12-23-m3-d-wire-parity/linux-node-versions.txt),
  [macos15-node-versions.txt](2026-12-23-m3-d-wire-parity/macos15-node-versions.txt).
- Harness-only client dependencies (never product dependencies):
  - pinned ruby-sdk `87cb94cc67996bfe15186984e58a128848b20f11`
    (v1.13.1, legacy 2025-11-25 stdio mode; `json_schemer` 2.5.0 as its
    harness gem), pin enforced per run by `sdk_checkout_is_pin`.
  - MCP Inspector npm `@modelcontextprotocol/inspector@2.13.0`, CLI
    stdio legacy-compatible mode; npm registry integrity
    `sha512-k+eCnlMFWTVRops5+vGljX74f+eb7XsvTCB3ODWuEKXhIwKL2cLcnwsO3vOfXIp0gczjc1kzl8lS5+cwvGPYdA==`
    and shasum `93cc4898cdd8c1f5a7fc97176dc9251720b36781` are pinned in
    the pins file and verified from the installed package lock before
    invocation. Node `v24.22.0`/`v24.22.1`, npm `11.19.1` (recorded in
    the harness metadata and node-versions files).
- Authored inputs (all original plain Ruby/shell, no third-party code
  copied):
  - [tools/dist_wire_driver.rb](../../tools/dist_wire_driver.rb) — the
    M3-D authored wire matrix (10 cases derived from the pinned
    2025-11-25 specification and [server-contract.md](../server-contract.md),
    reusing the #47 authored product-wire suite and adding distribution
    edge cases). Expectations are literal and independent of the
    implementation; each leg is checked before any comparison.
  - [tools/inspector_client.rb](../../tools/inspector_client.rb) —
    pinned Inspector CLI runner/verifier.
  - [tools/wire_parity_gate.rb](../../tools/wire_parity_gate.rb) —
    per-leg independent verdicts, normalized cross-leg parity
    comparison (only JSON object member order and whitespace are
    normalized; array order, scalar types, values, IDs, error codes and
    reply order are not), client legs and candidate identity binding.
  - [test/cruby_only/sdk_client_smoke.rb](../../test/cruby_only/sdk_client_smoke.rb)
    — pinned ruby-sdk client smoke (extended to record negotiated
    protocol version, expected server version and harness dependencies).
  - [test/cruby_only/wire_parity_test.rb](../../test/cruby_only/wire_parity_test.rb)
    — harness negative controls for the Inspector runner and gate
    identity rejection.
- Exact commands (local macOS arm64):

  ```sh
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)"
  RUBY="$RUBY" make dist
  RUBY="$RUBY" MCP_SDK_LIB="$HOME/.local/src/ruby-sdk/lib" \
    DIST_WIRE_RUBIES="3.4.13=$(mise exec ruby@3.4.13 -- which ruby);4.0.10=$RUBY" \
    ./tools/dist_verify.sh "$(./tools/dist_name.sh)" --require \
      --check 'clean-runtime=bash "$DIST_REPO_ROOT/tools/clean_runtime_gate.sh" --from-env --require' \
      --check 'wire-parity=$RUBY "$DIST_REPO_ROOT/tools/wire_parity_gate.rb" --from-env --require' \
      --out .tmp/m3d-verify
  # re-verify the same archive against its recorded candidate manifest
  RUBY="$RUBY" MCP_SDK_LIB="$HOME/.local/src/ruby-sdk/lib" \
    DIST_WIRE_RUBIES="3.4.13=$(mise exec ruby@3.4.13 -- which ruby);4.0.10=$RUBY" \
    ./tools/dist_verify.sh "$(./tools/dist_name.sh)" \
      --manifest docs/results/2026-12-23-m3-d-wire-parity/verification-manifest.json \
      --require \
      --check 'clean-runtime=bash "$DIST_REPO_ROOT/tools/clean_runtime_gate.sh" --from-env --require' \
      --check 'wire-parity=$RUBY "$DIST_REPO_ROOT/tools/wire_parity_gate.rb" --from-env --require' \
      --out .tmp/m3d-reverify
  RUBY="$RUBY" "$RUBY" tools/check.rb
  RUBY=$(mise exec ruby@3.4.13 -- which ruby) "$RUBY" tools/check.rb
  RUBYOPT=--enable-frozen-string-literal "$(mise exec ruby@4.0.10 -- which ruby)" \
    tools/product_test.rb
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make native-test REQUIRE=1
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make native-smoke
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make wire-test
  RUBY="$(mise exec ruby@4.0.10 -- which ruby)" make sdk-smoke
  ruby tools/dist_wire_driver.rb --self-test
  ruby tools/inspector_client.rb --self-test
  ruby tools/wire_parity_gate.rb --self-test
  ruby test/cruby_only/wire_parity_test.rb
  ruby tools/dist_evidence.rb --manifest docs/results/2026-12-23-m3-d-wire-parity/verification-manifest.json \
    --inventory docs/results/2026-12-23-m3-d-wire-parity/evidence-inventory.json \
    --report docs/results/2026-12-23-m3-d-wire-parity/verification-manifest.json \
    --report docs/results/2026-12-23-m3-d-wire-parity/gate-wire-parity.json \
    --report docs/results/2026-12-23-m3-d-wire-parity/gate-clean-runtime.json \
    --out docs/results/2026-12-23-m3-d-wire-parity/evidence-aggregate.json --require
  ```

  CI legs ran the extended `native.yml` workflow (CRuby 3.4.13 and
  4.0.10 setup, Node 24 setup, `make dist`, `dist_verify.sh --require`
  with the `clean-runtime` and `wire-parity` hooks, toolchain repros,
  native product tests, `wire-test`, `sdk-smoke`; artifacts uploaded and
  downloaded from run 51281364618).

## Candidate artifacts (not committed; identity recorded in manifests)

| Platform | Tarball | Tarball SHA256 / bytes | Extracted binary SHA256 / bytes | Packaged source tree SHA256 |
| --- | --- | --- | --- | --- |
| macOS arm64 (local) | `mcp-example-server-0.0.0-darwin-arm64.tar.gz` | `893b358694968a635ba2914acb4df74c7782ed9a342ffd7d19495ae8f45a299f` / 1,147,304 | `bc49da1dbeb129368bcd1bc25191b5a311e6ebfdd0a95e68c5b884830d2ec1dd` / 2,741,200 | `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2` |
| macOS 15 arm64 (CI) | `mcp-example-server-0.0.0-darwin-arm64.tar.gz` | `34d9dcda30203aaabe25ac1632607da0498757d8dbda27bede667cb1dd1cc751` / 1,137,647 | `a3f1ebee7b246dddc0160feb1058b0a11b47df9bf5d9992013fbf0c257a3475d` / 2,707,824 | `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2` |
| Linux x86-64 (CI) | `mcp-example-server-0.0.0-linux-x86_64.tar.gz` | `63caf0de584d2cc60df90572b8df203eb7dd7f897292cdb2b5acb90ac1ec2979` / 1,480,749 | `c3d750b5ac2d1270a65678f20983e80444695308f4f4385f38c8767a7040ba5f` / 3,729,320 | `021212ef0fc3594878945e9a28249245d917535ffa6d7115d20679df3b975ea2` |

Manifests: [verification-manifest.json](2026-12-23-m3-d-wire-parity/verification-manifest.json)
(local), [macos15-verification-manifest.json](2026-12-23-m3-d-wire-parity/macos15-verification-manifest.json),
[linux-verification-manifest.json](2026-12-23-m3-d-wire-parity/linux-verification-manifest.json);
package build manifest: [package-manifest.json](2026-12-23-m3-d-wire-parity/package-manifest.json).
The packaged source tree hash is identical across all three builds.

## Authored matrix cases (independently checked per leg, then compared)

All 10 cases PASS on CRuby 3.4.13, CRuby 4.0.10 and the extracted packaged
native binary on macOS arm64 and Linux x86-64; normalized responses are
identical across legs (parity PASS 10/10). Per-case status, normalized
responses, measurements and per-leg digests:
[wire-parity-details.json](2026-12-23-m3-d-wire-parity/wire-parity-details.json)
(local macOS), [linux-wire-parity-details.json](2026-12-23-m3-d-wire-parity/linux-wire-parity-details.json),
[macos15-wire-parity-details.json](2026-12-23-m3-d-wire-parity/macos15-wire-parity-details.json);
gate reports: [gate-wire-parity.json](2026-12-23-m3-d-wire-parity/gate-wire-parity.json),
[linux-gate-wire-parity.json](2026-12-23-m3-d-wire-parity/linux-gate-wire-parity.json),
[macos15-gate-wire-parity.json](2026-12-23-m3-d-wire-parity/macos15-gate-wire-parity.json).
Raw per-leg summaries/transcripts are tracked beside them
(`wire-cruby-3.4.13.json[.jsonl]`, `wire-cruby-4.0.10.json[.jsonl]`,
`wire-native.json[.jsonl]`; Linux summary
[linux-wire-native.json](2026-12-23-m3-d-wire-parity/linux-wire-native.json)).

| Case | Authored coverage | CRuby 3.4.13 / 4.0.10 / native | Parity |
| --- | --- | --- | --- |
| `lifecycle_and_ping` | exact initialize result, initialized silence, idle ping <1 s, duplicate initialize `-32600` precedence, clean exit | PASS / PASS / PASS | PASS |
| `protocol_version_negotiation` | unsupported offered version still negotiates `2025-11-25`, session usable | PASS / PASS / PASS | PASS |
| `tools_list_schema` | exact three-tool list/description/input+output schemas, no cursor, tolerated string cursor same page | PASS / PASS / PASS | PASS |
| `heterogeneous_calls` | text echo, outputSchema `status` with exact `structuredContent`, omitted args → `{}`, `word_count`, Unicode | PASS / PASS / PASS | PASS |
| `input_validation_and_error_channels` | in-band `isError` texts, `-32602` params/unknown tool/non-object params/task-augmented, `-32601`, fractional progressToken, null cursor, JSON array batch `-32600`, recovery | PASS / PASS / PASS | PASS |
| `exact_ids_and_types` | `0`, `"0"`, negative, large integer, empty/escaped/Unicode IDs exact type+value, completed-ID reuse handled as fresh request, progress tokens | PASS / PASS / PASS | PASS |
| `silence_and_cleanup` | blank lines, notifications (initialized/cancelled/progress/unknown/tools-call), id-less request, response-shaped frames write zero bytes; valid ping after | PASS / PASS / PASS | PASS |
| `frame_recovery_and_limits` | invalid JSON/CRLF/invalid UTF-8 → `-32700` omitted ID, exact 1 MiB frame accepted, >1 MiB → one `-32600` omitted ID and resync, split frame reassembly | PASS / PASS / PASS | PASS |
| `unsupported_features_and_subset` | resources/prompts/logging/completion/sampling/tasks methods `-32601`, silent unsupported notifications/stale cancellation, closed argument schema, usable session | PASS / PASS / PASS | PASS |
| `documented_synchronous_ordering` | coalesced pipeline replies in input order, interleaved cancellation silent, unterminated EOF tail dropped silently | PASS / PASS / PASS | PASS |

The synchronized long-handler ping/cancellation limit remains the
documented M2 synchronous-model support boundary: the fixed three-tool
packaged reference server has no slow tool, so that measurement remains
in the #47 fixture evidence ([m2-h wire gate](2026-12-21-m2-h-wire-gate.md));
this suite checks ordering, silence and EOF constraints on the packaged
artifact. Completed-ID reuse is **not** detected or promoted as
compliant (sender violation, no lifetime history or replay protection,
per #79); the matrix asserts it is handled as a fresh request.

## Independent real clients

Both clients ran against the same three target legs (CRuby 3.4.13
source entry point, CRuby 4.0.10 source entry point, extracted packaged
native binary) on local macOS arm64, macOS 15 arm64 CI and Linux x86-64
CI. Negotiated protocol version was `2025-11-25` on every leg.

| Client leg | Negotiated | Identity pinned/verified | Observed behavior | Result / evidence |
| --- | --- | --- | --- | --- |
| pinned ruby-sdk `cruby-3.4.13` | `2025-11-25` | commit `87cb94cc…`, v1.13.1, `sdk_checkout_is_pin` | connect/serverInfo/caps only/tools list/echo/status/word_count, bad args in-band isError, unknown tool error, close | PASS — [sdk-cruby-3.4.13.json](2026-12-23-m3-d-wire-parity/sdk-cruby-3.4.13.json) |
| pinned ruby-sdk `cruby-4.0.10` | `2025-11-25` | same pin | same checks | PASS — [sdk-cruby-4.0.10.json](2026-12-23-m3-d-wire-parity/sdk-cruby-4.0.10.json) |
| pinned ruby-sdk `native` | `2025-11-25` | same pin | same checks against extracted native binary | PASS — [sdk-native.json](2026-12-23-m3-d-wire-parity/sdk-native.json), [linux-sdk-native.json](2026-12-23-m3-d-wire-parity/linux-sdk-native.json) |
| MCP Inspector `cruby-3.4.13` | `2025-11-25` | version 2.13.0, npm integrity/shasum verified, installed | `initialize`, `tools/list`, calls echo/status/word_count, bad-args client `tool_is_error` + in-band isError, unknown tool `tool_not_found` | PASS — [inspector-cruby-3.4.13.json](2026-12-23-m3-d-wire-parity/inspector-cruby-3.4.13.json) |
| MCP Inspector `cruby-4.0.10` | `2025-11-25` | same pin | same operations | PASS — [inspector-cruby-4.0.10.json](2026-12-23-m3-d-wire-parity/inspector-cruby-4.0.10.json) |
| MCP Inspector `native` | `2025-11-25` | same pin | same operations against extracted native binary | PASS — [inspector-native.json](2026-12-23-m3-d-wire-parity/inspector-native.json), [linux-inspector-native.json](2026-12-23-m3-d-wire-parity/linux-inspector-native.json) |

Harness-only invocation commands, package integrity, negotiated version
and harness dependencies are recorded per leg in
[wire-parity-details.json](2026-12-23-m3-d-wire-parity/wire-parity-details.json)
(`clients`, `harness`). SDK client success is interoperability evidence
only; the authored wire matrix and product tests govern conformance.

## Harness negative controls

All controls are wired into `make check` (`tools/check.rb` selftests) and
also run inside the candidate gate. Evidence:
[harness-negative-controls.log](2026-12-23-m3-d-wire-parity/harness-negative-controls.log),
[wire-parity-details.json](2026-12-23-m3-d-wire-parity/wire-parity-details.json)
(`negative_controls`).

| Control family | Required rejection / observation | Actual |
| --- | --- | --- |
| Wrong/missing ID | wrong ID, ID type change, present ID where omitted expected, null ID, missing reply | 42/42 dist-wire controls PASS; M2-H 25/25 PASS |
| Wrong error channel | result+error, result where error expected, error where result expected, in-band isError false/extra structuredContent | all rejected |
| Schema/result mismatch | tool declaration/schema mutation, missing/extra tool, wrong text, wrong structuredContent, wrong negotiated version/server version/instructions/capabilities | all rejected |
| Extra reply / silence | unexpected extra stdout reply fails quiet window; missing reply fails every predicate | all rejected |
| Silent failure / timeout | silent child yields nil within deadline; hanging child bounded and killed; undelivered write raises WriteTimeout; Inspector operation timeout bounded (1.46 s) | all bounded/rejected |
| Client/harness integrity | package version/integrity mismatch without npm → NOT RUN (never PASS); wrong client error code/channel fails; gate refuses mismatched artifact digest/identity | 17/17 Inspector self-test controls + 7/7 integration controls PASS |

## Observations (macOS arm64, local, source `20e410a`)

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Candidate build | clean tree, deterministic name, package manifest bound | tarball `893b3586…`, binary `bc49da1d…`, source tree `021212ef…`, commit `20e410a` | PASS | [dist-build.log](2026-12-23-m3-d-wire-parity/dist-build.log), [package-manifest.json](2026-12-23-m3-d-wire-parity/package-manifest.json) |
| `dist_verify --require` with clean-runtime + wire-parity hooks | build-manifest, inspect, clean-smoke, cruby-source, clean-runtime, wire-parity PASS bound to one artifact | all six PASS, before/after hashes unchanged | PASS | [dist-verify.log](2026-12-23-m3-d-wire-parity/dist-verify.log), [verification-manifest.json](2026-12-23-m3-d-wire-parity/verification-manifest.json) |
| Re-verify against recorded candidate manifest | explicit candidate manifest bindings accepted, all checks PASS | PASS, 59 joined cases, same artifact SHA | PASS | [reverify-against-recorded-manifest.log](2026-12-23-m3-d-wire-parity/reverify-against-recorded-manifest.log), [reverification-manifest.json](2026-12-23-m3-d-wire-parity/reverification-manifest.json) |
| Evidence join (`dist_evidence --require`) | every required case and client leg joined to one candidate identity | 59/59 cases PASS joined to tarball `893b3586…`, binary `bc49da1d…`, source `20e410a` | PASS | [dist-evidence.log](2026-12-23-m3-d-wire-parity/dist-evidence.log), [evidence-aggregate.json](2026-12-23-m3-d-wire-parity/evidence-aggregate.json) |
| `make check` CRuby 4.0.10 | all green, 19 product entries + selftests | all green | PASS | [check-cruby-4.0.10.txt](2026-12-23-m3-d-wire-parity/check-cruby-4.0.10.txt) |
| `make check` CRuby 3.4.13 | all green, 19 product entries + selftests | all green | PASS | [check-cruby-3.4.13.txt](2026-12-23-m3-d-wire-parity/check-cruby-3.4.13.txt) |
| CRuby 4.0.10 frozen-string-literal oracle | 19/19 product entries PASS (separate language oracle) | 19/19 PASS | PASS | [check-cruby-4.0.10-frozen-string-literal.txt](2026-12-23-m3-d-wire-parity/check-cruby-4.0.10-frozen-string-literal.txt) |
| Native product tests (pinned Spinel) | every entry compiled+ran | 19/19 PASS | PASS | [native-test.log](2026-12-23-m3-d-wire-parity/native-test.log) |
| Native smoke (pinned Spinel) | `smoke: PASS` | PASS | PASS | [native-smoke.log](2026-12-23-m3-d-wire-parity/native-smoke.log) |
| M2-H wire fixture suite (preserved #47) | 25 self-test controls + 13 cases CRuby + 13 cases native | 25/25 controls, 13/13 CRuby, 13/13 native PASS | PASS | [wire-test.log](2026-12-23-m3-d-wire-parity/wire-test.log) |
| Pinned ruby-sdk smoke (CRuby + native) | connect/list/calls/errors | both PASS, negotiated `2025-11-25` | PASS | [sdk-smoke.log](2026-12-23-m3-d-wire-parity/sdk-smoke.log) |
| M3-D wire matrix + parity (3 legs) | 10 cases × 3 legs independently PASS, parity 10/10 | all PASS | PASS | [wire-parity-details.json](2026-12-23-m3-d-wire-parity/wire-parity-details.json) |
| M3-D independent clients (3 legs each) | both clients PASS on CRuby 3.4.13/4.0.10/native, negotiated recorded | all 6 client checks PASS | PASS | [gate-wire-parity.json](2026-12-23-m3-d-wire-parity/gate-wire-parity.json) |
| Harness negative controls | all fabricated controls rejected/bounded | 42 + 17 + 5 + 7 + 25 controls PASS | PASS | [harness-negative-controls.log](2026-12-23-m3-d-wire-parity/harness-negative-controls.log) |

## Observations (CI legs, source `20e410a`, run 51281364618)

| Platform / check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| macOS 15 arm64 CI — artifact + `dist_verify --require` | all six checks PASS bound to candidate | build-manifest/inspect/clean-smoke/cruby-source/clean-runtime/wire-parity PASS; tarball `34d9dcda…`, binary `a3f1ebee…`, source tree `021212ef…` | PASS | [macos15-verification-manifest.json](2026-12-23-m3-d-wire-parity/macos15-verification-manifest.json), [macos15-dist-verify.log](2026-12-23-m3-d-wire-parity/macos15-dist-verify.log) |
| macOS 15 arm64 CI — wire parity + clients | 10 cases × 3 legs (CRuby 3.4.13/4.0.10/native), parity 10/10, both clients 3 legs | all PASS; both clients negotiated `2025-11-25`; Node v24.22.1 / npm 11.19.1 | PASS | [macos15-wire-parity-details.json](2026-12-23-m3-d-wire-parity/macos15-wire-parity-details.json), [macos15-gate-wire-parity.json](2026-12-23-m3-d-wire-parity/macos15-gate-wire-parity.json) |
| Linux x86-64 CI — artifact + `dist_verify --require` | all six checks PASS bound to candidate | build-manifest/inspect/clean-smoke/cruby-source/clean-runtime/wire-parity PASS; tarball `63caf0de…`, binary `c3d750b5…`, source tree `021212ef…` | PASS | [linux-verification-manifest.json](2026-12-23-m3-d-wire-parity/linux-verification-manifest.json), [linux-dist-verify.log](2026-12-23-m3-d-wire-parity/linux-dist-verify.log) |
| Linux x86-64 CI — wire parity + clients | 10 cases × 3 legs (CRuby 3.4.13/4.0.10/native), parity 10/10, both clients 3 legs | all PASS; both clients negotiated `2025-11-25`; Node v24.22.1 / npm 11.19.1 | PASS | [linux-wire-parity-details.json](2026-12-23-m3-d-wire-parity/linux-wire-parity-details.json), [linux-gate-wire-parity.json](2026-12-23-m3-d-wire-parity/linux-gate-wire-parity.json) |
| Linux x86-64 CI — evidence join | 59 required cases bound to same candidate | 59/59 PASS joined to tarball `63caf0de…`, binary `c3d750b5…`, source `20e410a` | PASS | [linux-dist-evidence.log](2026-12-23-m3-d-wire-parity/linux-dist-evidence.log), [linux-evidence-aggregate.json](2026-12-23-m3-d-wire-parity/linux-evidence-aggregate.json) |
| Linux x86-64 CI — native tests / wire-test / sdk-smoke | all entries PASS | native 19/19 PASS; fixture wire 13/13 CRuby + 13/13 native; SDK smoke CRuby + native PASS | PASS | [linux-native-test.log](2026-12-23-m3-d-wire-parity/linux-native-test.log), [linux-wire-test.log](2026-12-23-m3-d-wire-parity/linux-wire-test.log), [linux-sdk-smoke.log](2026-12-23-m3-d-wire-parity/linux-sdk-smoke.log) |

## Explicit findings (not PASS claims)

| Finding | Status | Disposition |
| --- | --- | --- |
| Pinned ruby-sdk modern discovery generation / HTTP-SSE transports / OAuth | **NOT SUPPORTED / not exercised** | Out of M3 scope per [m3-distribution-contract.md](../m3-distribution-contract.md); only legacy 2025-11-25 stdio mode is exercised |
| MCP Inspector 2.13.0 web UI / TUI / modern protocol era / HTTP-SSE-OAuth transports | **NOT SUPPORTED / not exercised** | Only CLI stdio legacy-compatible mode is a required client leg; not counted as PASS |
| Server HTTP/OAuth/client features, Resources/Prompts/sampling/tasks/new 2026-07-28 discovery generation | **NOT SUPPORTED** | Matrix confirms `-32601` for unsupported request methods, silent unsupported notifications, `-32602` for task-augmented calls; named subset boundary remains |
| Synchronous single-reader/single-writer ping-during-long-work, concurrent cancellation and EOF-during-handler limits | **Documented v0.1.0 support claim limit** | M2-A maintainer acceptance recorded in [m2-h wire gate](2026-12-21-m2-h-wire-gate.md); packaged reference server has no slow tool, ordering/silence/EOF verified here; no prompt-ping-during-work claim |
| Completed-ID reuse | **Sender violation; not lifetime-detected** | #79 amendment: bounded outstanding accounting only, no completed-ID history cap or replay protection; matrix exercises reuse as a fresh request and never claims compliance/idempotence |
| Two clients only | **Bounded interoperability claim** | ruby-sdk v1.13.1 legacy mode + MCP Inspector 2.13.0 CLI exercised; no broad ecosystem compatibility claim from this smoke |

## Compatibility and maintenance cost

- Product dependencies remain zero: the Inspector npm package and Node/npm
  run only as harness tooling under `.tmp/inspector-2.13.0` (never copied
  into `lib/`, `examples/` or the packaged artifact); the ruby-sdk and
  `json_schemer` remain harness-only. Pins record the Inspector version,
  registry integrity and shasum so a drifted package fails closed.
- The new gate composes through `dist_verify.sh --check` against the same
  immutable candidate artifact; no product source changes were needed for
  #63. `dist-wire-parity` / CI both reuse the extracted binary and package
  source tree bound by the candidate manifest.
- First-time Inspector install requires npm registry access (or an existing
  verified `.tmp/inspector-2.13.0` cache); absent npm/node or missing
  pinned CRuby series are recorded NOT RUN and fail required mode, never a
  silent skip.
- Synchronous execution limits, the closed protocol subset and consumer
  security responsibilities remain unchanged M3 support boundaries.

## Bounded conclusion

Proven: the post-#79 candidate at `20e410a` was rebuilt per target and
verified with the authored 10-case wire matrix independently on CRuby
3.4.13, CRuby 4.0.10 and the extracted packaged native binaries on macOS
arm64 (local + macOS 15 CI) and Linux x86-64 (CI); normalized wire
responses match across all legs (10/10 parity PASS), both pinned
independent clients complete real initialize/list/call and observed error
flows with negotiated `2025-11-25` on every leg, harness negative controls
reject wrong/missing IDs, wrong channels, schema/result mismatch, extra
reply, silent failure and timeout, and the evidence joins to one
candidate identity per platform (59/59 cases). Not proven: any protocol
surface outside the MCP 2025-11-25 stdio tools subset, modern client modes
or HTTP/OAuth transports, concurrent cancellation/prompt ping during work,
or broad ecosystem compatibility; M3 sign-off remains #66 and public
release/licensing remains M4.
