# Experiment result: 2026-12-25 Spinel/Fluxpinel re-verification

Status: Fluxpinel interpreter checks **PASS** with a single
application-side `Psych::TreeBuilder` stub; Spinel AOT of the official
SDK **COMPILE-FAIL** (`regexp_parser`); the `xpin compile` fallback binary
**FAIL**s at runtime (`MCP::ResultType`); ruby-mcp example `xpin compile
--select` **PASS** (macOS arm64). Linux x86-64: **NOT RUN**.

Issue: #87 — update the independent-implementation rationale with the
2026-12-25 Spinel/Fluxpinel re-verification. This document records the
evidence behind the rationale. It does **not** change the product
toolchain pin: `docs/pins/toolchain.json` remains Spinel
`master-22e95820` / `22e9582018369e9156ac36a2ccf599dede7916c3`
(issue #87 acceptance criterion: no `toolchain.json` change).

## Reproduction

- Date, host: 2026-12-25, macOS arm64 (Darwin 25.6.0, aarch64-darwin).
  The original investigation ran in the scratch environment
  `/tmp/fp-invest`. Log provenance: build/artifact logs
  (`fluxpinel-version.txt`, `fluxpinel-build.log`, `fluxpinel-libs.log`,
  `xpin-compile-1.10.0-*.log`, `binary-sizes.txt`,
  `rmcp-clean-runtime.log`, `embedded-binary-1.10.0-shimbin.log`) come
  from the recorded scratch build; input-driven logs
  (`interpreter-feature-probe.log`, `interpreter-stdlib-probe.log`,
  `interpreter-io-probe.log`, `fp-sdk-*.log`,
  `spinel-aot-direct-1.10.0.log`, `spinel-revision.txt`,
  `rmcp-xpin-compile*.log`) were re-run/re-captured on 2026-12-25 in
  this repository checkout from the tracked inputs using the scratch
  Fluxpinel/Spinel binaries and gem trees. The scratch copies used for
  compilation are byte-identical to the tracked inputs and ruby-mcp
  `lib/`/`examples/` as recorded in
  [input-equivalence.txt](2026-12-25-fluxpinel-reverification/logs/input-equivalence.txt).
- Re-verification compiler (not the pinned toolchain): Fluxpinel `1`
  copied from the `matz/spinel` worktree `fix-safe-nav-priority-nil` at
  local commit `bfdaf3511fd4af68be24f3a923932a76c002feee` (not asserted
  to be an upstream-published ref; 2026-12-25,
  `Honor an optional scalar answer in boxed builtin dispatch`), built
  against the worktree's `spinel 2026.12.22+2685 (bfdaf3511f)`.
  `fluxpinel --version` printed
  `fluxpinel 1 (spinel bfdaf3511, ruby 4.0.10) [aarch64-darwin]`.
  Fluxpinel entered Spinel on 2026-12-07 at merge commit
  `553ca94ee8dbf25e9ea8864a86e1f56190030d20` (`Add 'fluxpinel/' from
  commit '52bba3f9293a5e6b6ddb8938f7065c9f4f3f4d9f'`). The investigation
  worktree's `fluxpinel/` subtree was identical to the `origin/master`
  tip observed at investigation time
  (`67038eb25ff53272287045624e04d16c0585ed28`, 2026-12-25T02:53:40+09:00;
  `origin/master` moved later that day, so the comparison is tied to
  that recorded commit), and the worktree's Spinel body was 134 commits
  behind that tip, so this is a recorded re-verification build revision,
  not a re-pinning proposal. See
  [spinel-revision.txt](2026-12-25-fluxpinel-reverification/logs/spinel-revision.txt)
  (including the `git rev-parse`/`git show`/`rev-list`/`diff --stat` and
  `spinel --version` outputs),
  [fluxpinel-version.txt](2026-12-25-fluxpinel-reverification/logs/fluxpinel-version.txt),
  [fluxpinel-build.log](2026-12-25-fluxpinel-reverification/logs/fluxpinel-build.log)
  (contains `-DFX_SPINEL_REV='"bfdaf3511f"'` and the build commands), and
  [fluxpinel-libs.log](2026-12-25-fluxpinel-reverification/logs/fluxpinel-libs.log).
- Pinned product toolchain (unchanged): Spinel
  `master-22e95820` / `22e9582018369e9156ac36a2ccf599dede7916c3` per
  [docs/pins/toolchain.json](../pins/toolchain.json).
- Official Ruby MCP SDK:
  - `mcp` gem `1.10.0` (`modelcontextprotocol/ruby-sdk` tag `v1.10.0`,
    commit `00a51d97475d51212bc3aed0971d39328108789f`), gem SHA256
    `0ced6143750f865330fdf3e37fc82309a9bcb175d8e9ed435c89599967d35e60`;
  - SDK `1.13.1` checkout at `87cb94cc67996bfe15186984e58a128848b20f11`
    (pinned in `research.ruby_sdk.commit`, v1.13.1).
  - Dependency gems used from the Fluxpinel `GEM_HOME`/`GEM_PATH`
    scratch directories: `json_schemer 2.5.0`, `hana 1.3.7`,
    `regexp_parser 2.13.4`, `simpleidn 0.3.0`, `bigdecimal 4.0.1`.
- Recorded scratch layout for the commands below:
  `/tmp/fp-invest/fluxpinel` (Fluxpinel project and binaries),
  `/tmp/fp-invest/gemhome110` and `/tmp/fp-invest/gemhome113` (gem
  trees), `/tmp/fp-invest/sdk` (output path), and `/tmp/fp-invest/rmcp`
  (copy of the ruby-mcp `lib/` and `examples/` used for the xpin build).
  The SDK 1.13.1 checkout was at
  `/Users/shin/src-jj/github.com/modelcontextprotocol/ruby-sdk`
  (commit `87cb94cc…`); replace variables with local checkout paths when
  replaying.
- Tracked inputs used below:
  [input-equivalence.txt](2026-12-25-fluxpinel-reverification/logs/input-equivalence.txt),
  [minimal_110.rb](2026-12-25-fluxpinel-reverification/inputs/minimal_110.rb),
  [server_shim_110.rb](2026-12-25-fluxpinel-reverification/inputs/server_shim_110.rb),
  [stub113.rb](2026-12-25-fluxpinel-reverification/inputs/stub113.rb),
  [call100.txt](2026-12-25-fluxpinel-reverification/inputs/call100.txt),
  [call113.txt](2026-12-25-fluxpinel-reverification/inputs/call113.txt),
  [discover.txt](2026-12-25-fluxpinel-reverification/inputs/discover.txt),
  [rmcp_init_list.txt](2026-12-25-fluxpinel-reverification/inputs/rmcp_init_list.txt),
  [feature_probe.rb](2026-12-25-fluxpinel-reverification/inputs/feature_probe.rb),
  [auto_target.rb](2026-12-25-fluxpinel-reverification/inputs/auto_target.rb),
  [probe.rb](2026-12-25-fluxpinel-reverification/inputs/probe.rb), and
  [probe_io.rb](2026-12-25-fluxpinel-reverification/inputs/probe_io.rb).
  `stub113.rb` takes the SDK example path through
  `MCP_SDK_STDIO_SERVER` rather than a hard-coded user path.
- Exact commands (variables hold the recorded scratch paths; run the
  probe commands from the repository root):

```sh
REPO=$(git rev-parse --show-toplevel)
INPUTS="$REPO/docs/results/2026-12-25-fluxpinel-reverification/inputs"
FLUXPINEL=/tmp/fp-invest/fluxpinel/build/fluxpinel
SPINEL_WORKTREE=/Users/shin/.herdr/worktrees/spinel/fix-safe-nav-priority-nil
GEM_HOME_110=/tmp/fp-invest/gemhome110
GEM_HOME_113=/tmp/fp-invest/gemhome113
MCP_SDK_131=/Users/shin/src-jj/github.com/modelcontextprotocol/ruby-sdk
RMCP=/tmp/fp-invest/rmcp
FLUXPINEL_PROJECT=/tmp/fp-invest/fluxpinel

# Fluxpinel/Spinel build provenance (captured in logs/spinel-revision.txt)
"$FLUXPINEL" --version
git -C "$SPINEL_WORKTREE" rev-parse HEAD
git -C "$SPINEL_WORKTREE" show -s --format='%H %cI %s' HEAD
git -C "$SPINEL_WORKTREE" show -s --format='%H %cI %s' 553ca94e
git -C "$SPINEL_WORKTREE" show -s --format='%H %cI %s' 67038eb25ff53272287045624e04d16c0585ed28
git -C "$SPINEL_WORKTREE" rev-list --count HEAD..67038eb25ff53272287045624e04d16c0585ed28
git -C "$SPINEL_WORKTREE" diff --stat HEAD 67038eb25ff53272287045624e04d16c0585ed28 -- fluxpinel/
"$SPINEL_WORKTREE/bin/spinel" --version

# Interpreter capability probes (tracked inputs)
(cd "$INPUTS" && "$FLUXPINEL" feature_probe.rb)
(cd "$INPUTS" && "$FLUXPINEL" probe.rb)
(cd "$INPUTS" && "$FLUXPINEL" probe_io.rb)

# Official SDK 1.10.0 under Fluxpinel: no stub, then Psych::TreeBuilder stub
GEM_HOME="$GEM_HOME_110" GEM_PATH="$GEM_HOME_110" \
  "$FLUXPINEL" "$INPUTS/minimal_110.rb" < "$INPUTS/call100.txt"
GEM_HOME="$GEM_HOME_110" GEM_PATH="$GEM_HOME_110" \
  "$FLUXPINEL" "$INPUTS/server_shim_110.rb" < "$INPUTS/call100.txt"

# Official SDK 1.13.1 under Fluxpinel: no stub, then stub with call + discover
export MCP_SDK_STDIO_SERVER="$MCP_SDK_131/examples/stdio_server.rb"
GEM_HOME="$GEM_HOME_113" GEM_PATH="$GEM_HOME_113" \
  "$FLUXPINEL" "$MCP_SDK_STDIO_SERVER" < "$INPUTS/call113.txt"
GEM_HOME="$GEM_HOME_113" GEM_PATH="$GEM_HOME_113" \
  "$FLUXPINEL" "$INPUTS/stub113.rb" < "$INPUTS/call113.txt"
GEM_HOME="$GEM_HOME_113" GEM_PATH="$GEM_HOME_113" \
  "$FLUXPINEL" "$INPUTS/stub113.rb" < "$INPUTS/discover.txt"
unset MCP_SDK_STDIO_SERVER

# Direct Spinel AOT compile of the SDK entry
SPINEL_INC="-I $GEM_HOME_110/gems/mcp-1.10.0/lib \
  -I $GEM_HOME_110/gems/json_schemer-2.5.0/lib \
  -I $GEM_HOME_110/gems/hana-1.3.7/lib \
  -I $GEM_HOME_110/gems/regexp_parser-2.13.4/lib \
  -I $GEM_HOME_110/gems/simpleidn-0.3.0/lib \
  -I $GEM_HOME_110/gems/bigdecimal-4.0.1/lib"
GEM_HOME="$GEM_HOME_110" GEM_PATH="$GEM_HOME_110" \
  "$SPINEL_WORKTREE/bin/spinel" "$INPUTS/minimal_110.rb" $SPINEL_INC \
  -o /tmp/fp-invest/sdk/aot_minbin

# xpin compile --select fallback builds (interpreter-embedded binary).
# The scratch Fluxpinel project's proj/minimal_110.rb and
# proj/server_shim_110.rb are copies of the tracked inputs above.
(cd "$FLUXPINEL_PROJECT" && \
  GEM_HOME="$GEM_HOME_110" GEM_PATH="$GEM_HOME_110" \
  ./build/xpin compile --select proj/minimal_110.rb -o proj/minbin)
(cd "$FLUXPINEL_PROJECT" && \
  GEM_HOME="$GEM_HOME_110" GEM_PATH="$GEM_HOME_110" \
  ./build/xpin compile --select proj/server_shim_110.rb -o proj/shimbin)

# Embedded binary in a clean environment
env -i HOME=/tmp/fp-invest PATH=/usr/bin:/bin \
  "$FLUXPINEL_PROJECT/proj/shimbin" < "$INPUTS/call100.txt"

# ruby-mcp example via xpin compile --select (dry-run proves no interpreter),
# then clean-environment smoke
(cd "$FLUXPINEL_PROJECT" && \
  PATH="$HOME/.local/share/mise/installs/ruby/4.0.10/bin:$PATH" \
  RUBYLIB="$FLUXPINEL_PROJECT/deps/libs/prism/lib" \
  ./build/xpin compile --select --dry-run "$RMCP/examples/stdio_server.rb" && \
  PATH="$HOME/.local/share/mise/installs/ruby/4.0.10/bin:$PATH" \
  RUBYLIB="$FLUXPINEL_PROJECT/deps/libs/prism/lib" \
  ./build/xpin compile --select "$RMCP/examples/stdio_server.rb" \
  -o "$RMCP/rmcp_server")
env -i HOME=/tmp/fp-invest PATH=/usr/bin:/bin \
  "$RMCP/rmcp_server" < "$INPUTS/rmcp_init_list.txt"
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Fluxpinel interpreter capability probes (`eval`, `define_method`, `method_missing`, `binding`, `autoload`; `Psych.parse`/`TreeBuilder`/`Nodes` absent) | cited capabilities present; parse/TreeBuilder/Nodes absent in reduced `psych` | `eval` 2, `define_method` 42, `method_missing` 7, `binding` 5, `autoload` 9; `psych.parse` false, `TreeBuilder` nil, `Nodes` nil; stdlib/IO probes show the remaining listed capabilities | PASS | [interpreter-feature-probe.log](2026-12-25-fluxpinel-reverification/logs/interpreter-feature-probe.log), [interpreter-stdlib-probe.log](2026-12-25-fluxpinel-reverification/logs/interpreter-stdlib-probe.log), [interpreter-io-probe.log](2026-12-25-fluxpinel-reverification/logs/interpreter-io-probe.log) |
| SDK 1.10.0 under Fluxpinel interpreter, no stub | `MCP::Server.new` reaches SDK load path | exit 1, `NameError: uninitialized constant Psych::TreeBuilder` at `mcp/skill/frontmatter.rb:84` via `Server#initialize` | FAIL | [fp-sdk-1.10.0-no-stub.log](2026-12-25-fluxpinel-reverification/logs/fp-sdk-1.10.0-no-stub.log) |
| SDK 1.10.0 under Fluxpinel interpreter + application-side `Psych::TreeBuilder` stub (SDK unmodified) | stdio `initialize` / `tools/list` / `tools/call` succeed | 3 JSON-RPC frames; `tools/call` returns `sum=5`, `isError:false`, exit 0 | PASS | [fp-sdk-1.10.0-stub.log](2026-12-25-fluxpinel-reverification/logs/fp-sdk-1.10.0-stub.log) |
| SDK 1.13.1 under Fluxpinel interpreter, no stub | same Psych load path | exit 1, same `Psych::TreeBuilder` `NameError` at `mcp/skill/frontmatter.rb:84` via `Server#initialize` | FAIL | [fp-sdk-1.13.1-no-stub.log](2026-12-25-fluxpinel-reverification/logs/fp-sdk-1.13.1-no-stub.log) |
| SDK 1.13.1 under Fluxpinel interpreter + stub (`define_tool` echo path) | `initialize` / `tools/list` / `tools/call` echo succeed | 3 frames; `echo` returns `Hello from echo tool! Message: hi`, `isError:false`, exit 0 | PASS | [fp-sdk-1.13.1-stub-call.log](2026-12-25-fluxpinel-reverification/logs/fp-sdk-1.13.1-stub-call.log) |
| SDK 1.13.1 modern handshake `server/discover` under Fluxpinel interpreter + stub | modern discovery response | returns `supportedVersions:["2026-07-28"]`, capabilities, serverInfo, `resultType:"complete"` | PASS | [fp-sdk-1.13.1-stub-discover.log](2026-12-25-fluxpinel-reverification/logs/fp-sdk-1.13.1-stub-discover.log) |
| SDK skills (SEP-2640) under Fluxpinel interpreter | runtime usability check | not executed — source inspection shows reduced `psych` lacks `Psych.parse`/`TreeBuilder`/`Nodes`; recorded as unverified at runtime | NOT RUN | [interpreter-feature-probe.log](2026-12-25-fluxpinel-reverification/logs/interpreter-feature-probe.log) |
| Direct Spinel AOT compile of SDK 1.10.0 (`spinel minimal_110.rb`) | compile succeeds | exit 1, no binary; rejected at `regexp_parser` 2.13.4 `expression/methods/construct.rb:23` (plus absent gem packages warned) | COMPILE-FAIL | [spinel-aot-direct-1.10.0.log](2026-12-25-fluxpinel-reverification/logs/spinel-aot-direct-1.10.0.log) |
| `xpin compile --select` SDK 1.10.0 (bare / with stub) | build falls back to interpreter-embedded binary | both logs report the `regexp_parser` rejection and `built proj/… with the interpreter`; both binaries 9,939,416 bytes | PASS (build), fallback recorded | [xpin-compile-1.10.0-minbin.log](2026-12-25-fluxpinel-reverification/logs/xpin-compile-1.10.0-minbin.log), [xpin-compile-1.10.0-shimbin.log](2026-12-25-fluxpinel-reverification/logs/xpin-compile-1.10.0-shimbin.log) |
| Interpreter-embedded SDK 1.10.0 binary under `env -i` | runs MCP server | exit 1, `NameError: uninitialized constant MCP::ResultType` from `/@fluxpinel/gems/mcp-1.10.0/lib/mcp/result_type.rb:14` | FAIL | [embedded-binary-1.10.0-shimbin.log](2026-12-25-fluxpinel-reverification/logs/embedded-binary-1.10.0-shimbin.log) |
| `xpin compile --select` ruby-mcp example server | dry-run proves no interpreter; interpreter-free Spinel binary builds | dry-run prints `the binary has no interpreter`; build exit 0, 3,033,592 bytes | PASS | [rmcp-xpin-compile-dry-run.log](2026-12-25-fluxpinel-reverification/logs/rmcp-xpin-compile-dry-run.log), [rmcp-xpin-compile.log](2026-12-25-fluxpinel-reverification/logs/rmcp-xpin-compile.log), [binary-sizes.txt](2026-12-25-fluxpinel-reverification/logs/binary-sizes.txt) |
| ruby-mcp example binary under `env -i` | `initialize` / `tools/list` succeed | exit 0; initialize returns `ruby-mcp-example`; tools list has `echo`, `status`, `word_count` | PASS | [rmcp-clean-runtime.log](2026-12-25-fluxpinel-reverification/logs/rmcp-clean-runtime.log) |

Notes:

- The 12-item SDK blocker inventory in
  [reference-implementation.md](../reference-implementation.md) was
  recorded at Spinel `112bae85` and is not re-enumerated under the
  re-verification build `bfdaf3511f`; direct Spinel AOT stops at the
  first rejection (`regexp_parser` `construct.rb:23`), so other blocker
  statuses and the `analyze_program` non-termination remain unverified.
- SDK skills (SEP-2640) runtime was not exercised: source inspection of
  the SDK and Fluxpinel's reduced `psych` shows no `Psych.parse`,
  `Psych::TreeBuilder` or `Psych::Nodes`; the narrative docs record this
  as source-inspected and runtime-unexercised.
- The embedded-binary runtime log cites `proj/server_shim_110.rb:21`
  inside the xpin-rewritten embedded program even though `require "mcp"`
  is line 11 of the source; the scratch `proj/server_shim_110.rb` at
  compile time was byte-identical to the tracked
  `inputs/server_shim_110.rb` (empty `diff -u` and matching SHA256 in
  [input-equivalence.txt](2026-12-25-fluxpinel-reverification/logs/input-equivalence.txt)),
  so the line offset is not a different input script.
- Direct Spinel AOT compile was attempted for SDK 1.10.0 only; SDK
  1.13.1 direct Spinel AOT was not run (nor was 1.13.1 under `xpin
  compile`).
- The cause of the embedded-binary `MCP::ResultType` failure was not
  isolated; a minimal two-file autoload/`require_relative` probe passed,
  so this is recorded as an unexplained SDK-specific runtime failure, not
  a diagnosed compiler defect.
- The Fluxpinel interpreter checks were run on macOS arm64 only; Linux
  x86-64 is NOT RUN.
- `mcp` gem 1.13.1's `xpin compile` path was not run (only 1.10.0);
  interpreter runs covered both 1.10.0 and 1.13.1.

## Compatibility and maintenance cost

- This re-verification did not run on the pinned Spinel
  `master-22e95820`; it ran on the worktree revision `bfdaf3511f`.
  Adopting Fluxpinel as a distribution path or moving the Spinel pin is a
  separate change requiring its own validation and toolchain decision;
  issue #87 explicitly keeps `toolchain.json` unchanged (residual
  unpinned-evidence risk for the re-verification build).
- The official SDK still needs `json_schemer`/`hana`/`regexp_parser`/
  `simpleidn`/`bigdecimal` through `GEM_HOME`/`GEM_PATH` under Fluxpinel
  (no RubyGems/Bundler), plus an application-side `Psych::TreeBuilder`
  stub; skills remain unusable on the reduced `psych` (source inspection;
  runtime not exercised).
- ruby-mcp's differing posture remains no-interpreter AOT, zero runtime
  dependencies, a small single binary, static auditability and a bounded
  MCP 2025-11-25 stdio tools surface. The example build via `xpin
  compile --select` produced 3,033,592 bytes and ran under `env -i`;
  evaluating that as a distribution path is a follow-up.

## Bounded conclusion

- Proven on macOS arm64: the official `mcp` gem 1.10.0 and 1.13.1 run
  under the Fluxpinel interpreter with one application-side
  `Psych::TreeBuilder` stub (SDK unmodified) for the stdio tool-server
  path: `initialize`, `tools/list` and `tools/call` were verified on
  both versions, and `define_tool` echo and `server/discover` on 1.13.1;
  Spinel AOT still rejects the SDK at
  `regexp_parser` 2.13.4 `construct.rb:23`; `xpin compile --select`
  falls back to an interpreter-embedded binary that fails at runtime
  with `MCP::ResultType`; ruby-mcp's example builds interpreter-free at
  3,033,592 bytes and passes `initialize`/`tools/list` under `env -i`.
- Not verified: Linux x86-64, SDK skills at runtime, full blocker
  re-enumeration, the `MCP::ResultType` root cause, 1.13.1 direct Spinel
  AOT or `xpin compile`, and the pinned Spinel `22e95820`. Follow-up:
  decide whether to pin a Fluxpinel-capable Spinel revision or evaluate
  the `xpin compile` distribution path in a dedicated issue.
