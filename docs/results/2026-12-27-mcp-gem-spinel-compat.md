# Experiment result: official `mcp` gem compatibility with Spinel's Psych node/event API

Status: FAIL (macOS arm64); Linux x86-64: NOT RUN

Case-level results: standalone Psych node/event API **PASS**; actual
`mcp` gem frontmatter parser **PASS** for 44/45 cases on Spinel AOT
with one **FAIL** (`nesting_30000`: `SystemStackError`); unmodified
`require "mcp"` is **COMPILE-FAIL** (AOT, stopped at `regexp_parser`)
and the minimal server exchange is not reached because of that compile
failure; unmodified `MCP::Server.new` under `spinel run` is **FAIL**
(`Psych::TreeBuilder` bundled part not loaded in the interpreter),
while explicit loading of Spinel's bundled Psych parts makes the
server exchange **PASS**; ruby-mcp native tests: smoke/probes **PASS**,
product tests 13 **PASS** / 8 **COMPILE-FAIL**.

Issue: #96 — Verify whether the unmodified official `mcp` gem 1.10.0
and 1.13.1 now compile and run on Spinel after upstream implemented the
Psych node/event API (matz/spinel#19588), and identify remaining
compatibility gaps. Verification only: no production dependency change
and no SDK migration.

## Reproduction

- Date, host: 2026-12-27, macOS arm64 (Darwin 25.6.0, macOS 26.7.1).
  Linux x86-64 not run.
- CRuby reference: `ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM
  [arm64-darwin25]`.
- Spinel master tested revision:
  `4fd85c5954447840e54e51688662b6d05c1c4091` (origin/master observed
  2026-12-27), tarball
  `https://github.com/matz/spinel/archive/4fd85c5954447840e54e51688662b6d05c1c4091.tar.gz`
  sha256
  `86cd053304c77ae4a9f90c762cdfca347e15811593c9042725c3dcfcb73e5663`.
  Upstream's reported Psych reference `c757a4833f6d3172c71b5079ad9683be1d266e83`
  is an ancestor of this tested master (`7799405b01b5` is between them;
  GitHub compare `7799405b...4fd85c5954` reported ahead 39 / behind 0).
- Previous revision for original-failure reproduction:
  `b34073c14ecde455ac0dde70a96cba3749e42b07`, tarball sha256
  `4dc337d2caa855c54adfc1f4c18eb09216e5f0f0875c238ddbccfce3269f7749`.
- Compiler: Apple clang 21.0.0 (clang-2100.1.1.101), target
  `arm64-apple-darwin25.6.0`, build with CRuby 4.0.10 on PATH.
  Exact observed versions, hashes, and build provenance are in
  [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/provenance.txt);
  source-tree compiler used for verification:
  `spinel unreleased (4fd85c59) [apple clang 21.0.0 (cc)]`, sha256
  `73bc37d02b6d1df8f9c063f86a8fae65a3b0dba0656b713391c91b2271f0fe06`;
  Fluxpinel interpreter: `fluxpinel 1 (spinel 4fd85c595, ruby 4.0.10)
  [aarch64-darwin]`.
- Build commands (recorded in
  [master-deps.log](2026-12-27-mcp-gem-spinel-compat/logs/build/master-deps.log),
  [master-build.log](2026-12-27-mcp-gem-spinel-compat/logs/build/master-build.log),
  [master-install.log](2026-12-27-mcp-gem-spinel-compat/logs/build/master-install.log),
  [master-fluxpinel-build.log](2026-12-27-mcp-gem-spinel-compat/logs/build/master-fluxpinel-build.log)):

```sh
mkdir ~/.local/src/spinel-master-4fd85c
tar -xzf spinel-4fd85c.tar.gz -C ~/.local/src/spinel-master-4fd85c --strip-components=1
cd ~/.local/src/spinel-master-4fd85c
export PATH="$HOME/.local/share/mise/installs/ruby/4.0.10/bin:$PATH"
make deps                 # prism 1.9.0, rbs 4.3.0
make -j1                  # serialized for the 8 GB host
make install PREFIX=$HOME/.local/spinel-master-4fd85c

# upstream's .gitattributes marks fluxpinel export-ignore, so it is absent
# from the source tarball. The exact commit's fluxpinel subtree was fetched
# with `git fetch --depth 1 origin 4fd85c...` + `git checkout FETCH_HEAD`,
# copied into the build tree, and the exact commit's .git was copied there
# so the build stamped the revision; then:
make fluxpinel
```

  `b34073c14e` was built with the same recipe (logs under
  [logs/build/b340-*.log](2026-12-27-mcp-gem-spinel-compat/logs/build/)).
  The tarball build before the `.git` copy stamped `unknown`; the source
  tree rebuilt at `make fluxpinel` stamped `4fd85c59`. All verification
  commands below use the source-tree binary
  `$HOME/.local/src/spinel-master-4fd85c/bin/spinel`.
- Official gems (unmodified, downloaded from rubygems.org):
  `mcp` 1.10.0 (sha256
  `0ced6143750f865330fdf3e37fc82309a9bcb175d8e9ed435c89599967d35e60`)
  and `mcp` 1.13.1 (sha256
  `3039afe5da1b4d76f222db2336eb91458495099ccb4bbc86e324e0d559ed4012`).
  Installed into isolated `/tmp/mcp-gemhome110` and
  `/tmp/mcp-gemhome113` with CRuby 4.0.10 (`gem 4.0.20`):
  `gem install --no-document --install-dir /tmp/mcp-gemhome<V> /tmp/mcp-gems/mcp-<V>.gem`.
  Both resolved the same transitive versions:
  `json_schemer 2.5.0`, `hana 1.3.7`, `regexp_parser 2.14.0`,
  `simpleidn 0.3.0`, `bigdecimal 4.1.4`; exact gem SHA256s and install
  logs are in
  [dependencies.txt](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/dependencies.txt),
  [gem-install-110.log](2026-12-27-mcp-gem-spinel-compat/logs/build/gem-install-110.log),
  and
  [gem-install-113.log](2026-12-27-mcp-gem-spinel-compat/logs/build/gem-install-113.log).
  CRuby setup completed with no dependency/setup failure. Spinel AOT
  compilation of programs that load the full `mcp` gem was given all
  gem lib directories through explicit `-I` flags; the standalone
  `mcp/skill` frontmatter probe needs only the gem's own `lib` directory.
  The interpreter run used `GEM_HOME`/`GEM_PATH`.
- Tracked fixtures are under
  [inputs/](2026-12-27-mcp-gem-spinel-compat/inputs/):
  `require_mcp.rb`, `server_new.rb`, `minimal_server.rb`, `call.txt`,
  `psych_api_probe.rb`, `frontmatter_public_probe.rb`,
  `preload_psych_parts.rb`, `minimal_server_preload.rb`, and the four
  minimal reproducers. They are plain-Ruby authored fixtures; the gems
  and Spinel sources were unmodified. `frontmatter_public_probe.rb`
  requires the unmodified gem's `mcp/skill` file directly and enters the
  SDK through public `MCP::Skill.from_directory`, because top-level
  `require "mcp"` fails compilation earlier; this keeps
  actual-gem frontmatter results distinct from the standalone Psych API
  check.
- Representative exact commands (paths abbreviated as in prior result
  records; `INC_110`/`INC_113` are the six `-I <gem>/lib` flags for the
  corresponding GEM_HOME):

```sh
SPINEL=$HOME/.local/src/spinel-master-4fd85c/bin/spinel
OLD=$HOME/.local/src/spinel-b34073c14e/bin/spinel
# OLD22 is the existing pinned 22e95820 binary from docs/pins/toolchain.json
OLD22=$HOME/.local/spinel-master-22e95820/bin/spinel
INPUTS=docs/results/2026-12-27-mcp-gem-spinel-compat/inputs
LOGS=docs/results/2026-12-27-mcp-gem-spinel-compat/logs
GEM_HOME_110=/tmp/mcp-gemhome110
GEM_HOME_113=/tmp/mcp-gemhome113
INC_110="-I $GEM_HOME_110/gems/mcp-1.10.0/lib -I $GEM_HOME_110/gems/json_schemer-2.5.0/lib -I $GEM_HOME_110/gems/hana-1.3.7/lib -I $GEM_HOME_110/gems/regexp_parser-2.14.0/lib -I $GEM_HOME_110/gems/simpleidn-0.3.0/lib -I $GEM_HOME_110/gems/bigdecimal-4.1.4/lib"
INC_113="-I $GEM_HOME_113/gems/mcp-1.13.1/lib -I $GEM_HOME_113/gems/json_schemer-2.5.0/lib -I $GEM_HOME_113/gems/hana-1.3.7/lib -I $GEM_HOME_113/gems/regexp_parser-2.14.0/lib -I $GEM_HOME_113/gems/simpleidn-0.3.0/lib -I $GEM_HOME_113/gems/bigdecimal-4.1.4/lib"

# Standalone Psych node/event API (AOT)
$SPINEL "$INPUTS/psych_api_probe.rb" -o /tmp/psych_api
/tmp/psych_api
ruby "$INPUTS/psych_api_probe.rb"

# CRuby reference and Spinel AOT frontmatter parser via public Skill API
ruby -I "$GEM_HOME_110/gems/mcp-1.10.0/lib" \
  "$INPUTS/frontmatter_public_probe.rb" /tmp/fmroot-cruby-110
ruby -I "$GEM_HOME_113/gems/mcp-1.13.1/lib" \
  "$INPUTS/frontmatter_public_probe.rb" /tmp/fmroot-cruby-113
$SPINEL "$INPUTS/frontmatter_public_probe.rb" \
  -I "$GEM_HOME_110/gems/mcp-1.10.0/lib" -o /tmp/frontmatter_public_110
/tmp/frontmatter_public_110 /tmp/fmroot-spinel-110
$SPINEL "$INPUTS/frontmatter_public_probe.rb" \
  -I "$GEM_HOME_113/gems/mcp-1.13.1/lib" -o /tmp/frontmatter_public_113
/tmp/frontmatter_public_113 /tmp/fmroot-spinel-113

# Unmodified gem require / MCP::Server.new / stdio exchange (both versions)
$SPINEL "$INPUTS/require_mcp.rb" $INC_110 -o /tmp/require_mcp_110
$SPINEL "$INPUTS/require_mcp.rb" $INC_113 -o /tmp/require_mcp_113
$SPINEL "$INPUTS/server_new.rb" $INC_110 -o /tmp/server_new_110
$SPINEL "$INPUTS/server_new.rb" $INC_113 -o /tmp/server_new_113
$SPINEL "$INPUTS/minimal_server.rb" $INC_110 -o /tmp/minimal_server_110
$SPINEL "$INPUTS/minimal_server.rb" $INC_113 -o /tmp/minimal_server_113
GEM_HOME=$GEM_HOME_110 GEM_PATH=$GEM_HOME_110 \
  $SPINEL run "$INPUTS/require_mcp.rb"
GEM_HOME=$GEM_HOME_113 GEM_PATH=$GEM_HOME_113 \
  $SPINEL run "$INPUTS/require_mcp.rb"
GEM_HOME=$GEM_HOME_110 GEM_PATH=$GEM_HOME_110 \
  $SPINEL run "$INPUTS/server_new.rb"
GEM_HOME=$GEM_HOME_113 GEM_PATH=$GEM_HOME_113 \
  $SPINEL run "$INPUTS/server_new.rb"
GEM_HOME=$GEM_HOME_110 GEM_PATH=$GEM_HOME_110 \
  $SPINEL run "$INPUTS/minimal_server.rb" < "$INPUTS/call.txt"
# explicit Spinel-bundled Psych package preload (not a gem patch):
SPINEL_PSYCH_PARTS=$HOME/.local/src/spinel-master-4fd85c/packages/psych \
GEM_HOME=$GEM_HOME_110 GEM_PATH=$GEM_HOME_110 \
  $SPINEL run "$INPUTS/minimal_server_preload.rb" < "$INPUTS/call.txt"
SPINEL_PSYCH_PARTS=$HOME/.local/src/spinel-master-4fd85c/packages/psych \
GEM_HOME=$GEM_HOME_113 GEM_PATH=$GEM_HOME_113 \
  $SPINEL run "$INPUTS/minimal_server_preload.rb" < "$INPUTS/call.txt"

# Previous revision b340
GEM_HOME=$GEM_HOME_110 GEM_PATH=$GEM_HOME_110 \
  $OLD run "$INPUTS/server_new.rb"
$OLD "$INPUTS/server_new.rb" $INC_110 -o /tmp/old_server_new

# Minimal reproducers
$SPINEL "$INPUTS/repro_const_path_type.rb" -o /tmp/repro_const_path_type
$SPINEL run "$INPUTS/repro_interpreter_psych_part.rb"
$SPINEL "$INPUTS/repro_interpreter_psych_part.rb" -o /tmp/repro_interpreter_psych_part
/tmp/repro_interpreter_psych_part
$SPINEL "$INPUTS/repro_psych_deep_sdk_shape.rb" -o /tmp/repro_psych_deep
/tmp/repro_psych_deep 30000
ruby "$INPUTS/repro_psych_deep_sdk_shape.rb" 30000
$SPINEL "$INPUTS/repro_json_load_reflection.rb" -o /tmp/repro_json_load_reflection
$OLD22 "$INPUTS/repro_json_load_reflection.rb" \
  -o /tmp/repro_json_load_reflection_old22
/tmp/repro_json_load_reflection_old22
ruby "$INPUTS/repro_json_load_reflection.rb"

# ruby-mcp product gates under the updated Spinel master
make native-probes SPINEL="$SPINEL"
make native-smoke SPINEL="$SPINEL"
ruby tools/native_test.rb --spinel "$SPINEL"
```

## Observations

Statuses use the template vocabulary **PASS / FAIL / COMPILE-FAIL /
TIMEOUT / NOT RUN**: `COMPILE-FAIL` is a compiler failure; when a
downstream step could not execute because of an earlier compile
failure, the row records `COMPILE-FAIL` and states the unexecuted step
in Actual. Every cited path is a tracked file in this repository.

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Master Spinel build at `4fd85c5954` | build + install + interpreter | tarball sha256 `86cd0533…`; `make deps` fetched prism 1.9.0/rbs 4.3.0; `make -j1` succeeded; `spinel unreleased (4fd85c59)`; fluxpinel `fluxpinel 1 (spinel 4fd85c595, ruby 4.0.10)` | PASS | [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/provenance.txt), [master-build.log](2026-12-27-mcp-gem-spinel-compat/logs/build/master-build.log) |
| Previous revision `b34073c14e`: original failure | `MCP::Server.new` reaches `Psych::TreeBuilder` | `require "mcp"` exits 0; `server_new.rb` under interpreter exits 1 with `NameError: uninitialized constant Psych::TreeBuilder` at `frontmatter.rb:84` (1.10.0) | PASS (reproduced) | [b340-server_new-interpreter.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/b340-server_new-interpreter.log), [b340-require_mcp-interpreter.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/b340-require_mcp-interpreter.log) |
| `b34073c14e` AOT and standalone Psych API | compile path reaches the Psych error | AOT compile of `server_new.rb` stops earlier at the same `regexp_parser` refusal as master; standalone `Psych.parse` probe is refused (`undefined method 'parse'`); direct `Psych::TreeBuilder` compiles with an uninitialized-constant warning and raises `NameError` at run time | COMPILE-FAIL (recorded environmental ordering; interpreter reproduces the original failure) | [b340-server_new-aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/b340-server_new-aot.compile.log), [b340-psych_api_probe.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/b340-psych_api_probe.compile.log), [b340-psych-probe.run.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/b340-psych-probe.run.log) |
| Standalone Spinel Psych node/event API on master (AOT) | parity with CRuby 4.0.10 | compiled and ran; parse/parse_stream/Parser/TreeBuilder/Nodes/ScalarScanner/Handler/SyntaxError output identical line-for-line to CRuby | PASS | [psych-api.spinel.run.log](2026-12-27-mcp-gem-spinel-compat/logs/psych-api.spinel.run.log), [psych-api.cruby.run.log](2026-12-27-mcp-gem-spinel-compat/logs/psych-api.cruby.run.log), [psych-api.spinel.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/psych-api.spinel.compile.log) |
| Dependency/setup classification | gems install cleanly; compiler vs dependency failure distinguished | CRuby gem installs both succeeded with identical resolved dependency set; Spinel compile warnings for optional client/HTTP gems and native `bigdecimal.so` were non-fatal diagnostics; first fatal Spinel failure is a source-code compiler refusal, not dependency setup | PASS (classification) | [dependencies.txt](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/dependencies.txt), [gem-install-110.log](2026-12-27-mcp-gem-spinel-compat/logs/build/gem-install-110.log), [require_mcp_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/require_mcp_110.aot.compile.log) |
| CRuby `require "mcp"` | 1.10.0 / 1.13.1 report version | `mcp_version=1.10.0` / `mcp_version=1.13.1` | PASS | [require_mcp_cruby-110.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/require_mcp_cruby-110.log), [require_mcp_cruby-113.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/require_mcp_cruby-113.log) |
| Spinel AOT `require "mcp"` (1.10.0 / 1.13.1) | compile succeeds | both exit 1: `spinel: .../regexp_parser-2.14.0/lib/regexp_parser/expression/methods/construct.rb:23: a constant path through a run-time value (<value>::Type) ... not supported when classes or modules in more than one scope are named Type` | COMPILE-FAIL (both versions) | [require_mcp_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/require_mcp_110.aot.compile.log), [require_mcp_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/require_mcp_113.aot.compile.log) |
| Spinel interpreter `require "mcp"` (1.10.0 / 1.13.1) | load succeeds | `mcp_version=1.10.0` / `mcp_version=1.13.1`, exit 0 | PASS (both versions) | [master-fp-require-110.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-require-110.log), [master-fp-require-113.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-require-113.log) |
| CRuby `MCP::Server.new` | server created | `server_name=probe server_version=1.0.0` for both versions | PASS | [server_new_cruby-110.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/server_new_cruby-110.log), [server_new_cruby-113.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/server_new_cruby-113.log) |
| Spinel AOT `MCP::Server.new` (1.10.0 / 1.13.1) | compile and create | same `regexp_parser` compile refusal as `require "mcp"`; server creation not reached | COMPILE-FAIL | [server_new_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/server_new_110.aot.compile.log), [server_new_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/server_new_113.aot.compile.log) |
| Spinel interpreter unmodified `MCP::Server.new` (1.10.0 / 1.13.1) | server created with new Psych API | exit 1: `uninitialized constant Psych::TreeBuilder` at `mcp/skill/frontmatter.rb:84`; interpreter does not apply compiler's bundled-part selection | FAIL (both versions; minimal interpreter gap) | [master-fp-server_new-110.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-server_new-110.log), [master-fp-server_new-113.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-server_new-113.log) |
| Spinel interpreter `MCP::Server.new` with explicit Spinel bundled Psych files preloaded | server created (diagnostic only, not unmodified-program pass) | `server_name=probe server_version=1.0.0`, exit 0 | PASS (workaround-labeled diagnostic) | [master-fp-server_new-110-preloaded.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-server_new-110-preloaded.log) |
| CRuby minimal stdio exchange initialize / tools/list / tools/call (both versions) | 3 JSON-RPC responses; `sum=5` call result | identical 3 frames, exit 0 | PASS (both versions) | [minimal_server_cruby-110.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/minimal_server_cruby-110.log), [minimal_server_cruby-113.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/minimal_server_cruby-113.log) |
| Spinel AOT minimal stdio server exchange (both versions) | compile, then 3 frames | compile fails at same `regexp_parser` refusal; binary not produced and exchange not reached | COMPILE-FAIL (both versions) | [minimal_server_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/minimal_server_110.aot.compile.log), [minimal_server_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/minimal_server_113.aot.compile.log) |
| Spinel interpreter minimal stdio server exchange with bundled Psych preload (both versions) | same 3 frames as CRuby | identical 3 frames, exit 0 | PASS (workaround-labeled diagnostic) | [master-fp-minimal-server-110-preloaded.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-minimal-server-110-preloaded.log), [master-fp-minimal-server-113-preloaded.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-minimal-server-113-preloaded.log) |
| Spinel interpreter unmodified minimal stdio server exchange (both versions) | 3 frames | does not reach transport: same `Psych::TreeBuilder` `NameError` at `MCP::Server.new` | FAIL (both versions) | [master-fp-server_new-110.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-server_new-110.log), [master-fp-server_new-113.log](2026-12-27-mcp-gem-spinel-compat/logs/regression/master-fp-server_new-113.log) |
| CRuby actual SDK frontmatter parser, 45 cases (1.10.0 / 1.13.1) | deterministic reference; both gem versions agree | exit 0; both logs identical (45 case lines plus the final `frontmatter_public_probe: DONE` sentinel); covers valid scalar/mapping/sequence, malformed YAML, extraction failures, tags/aliases/merge/duplicates/keys, 64 KiB boundary, 62/63/64 nesting boundary, 30,000 nesting, divergent plain scalars, non-finite, safe-integer boundary | PASS (both versions) | [frontmatter_public_cruby-110.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/frontmatter_public_cruby-110.log), [frontmatter_public_cruby-113.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/frontmatter_public_cruby-113.log) |
| Spinel AOT actual SDK frontmatter parser, 44/45 cases (1.10.0 / 1.13.1) | line-for-line with CRuby | compiled and ran; all 45 case lines identical except `nesting_30000`; valid/invalid/limit behavior matches CRuby for the other 44 cases | PASS (44 matching cases; 1 FAIL below, both versions) | [frontmatter_public_110.aot.run.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/frontmatter_public_110.aot.run.log), [frontmatter_public_113.aot.run.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/frontmatter_public_113.aot.run.log), [frontmatter_public_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/frontmatter_public_110.aot.compile.log) |
| Spinel AOT frontmatter parser, 30,000-level flow nesting (`nesting_30000`) | `refused parse` like CRuby | `error SystemStackError`; Spinel Psych reads the whole document into nodes before replaying events, so `BoundedTreeBuilder`'s depth guard never runs before the parser overflows | FAIL (both versions; minimal reproducer) | [frontmatter_public_110.aot.run.log](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/frontmatter_public_110.aot.run.log), [psych_deep.spinel.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/psych_deep.spinel.run.log), [psych_deep.cruby.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/psych_deep.cruby.run.log) |
| ruby-mcp native probes and smoke under updated Spinel | golden probes PASS; `smoke: PASS` | all six probes PASS; native smoke PASS | PASS | [native-probes.log](2026-12-27-mcp-gem-spinel-compat/logs/native-tests/native-probes.log), [native-smoke.log](2026-12-27-mcp-gem-spinel-compat/logs/native-tests/native-smoke.log) |
| ruby-mcp native product tests (`tools/native_test.rb`, 21 entries) | all PASS | 13 PASS / 8 COMPILE-FAIL; every failure is `unsupported call ... (CallNode load)` from bundled `packages/json/json.rb`; minimal reflection+`require "json"` reproducer fails on master and passes on the prior `22e95820` pin and CRuby | FAIL (8/21 COMPILE-FAIL) | [native-test.log](2026-12-27-mcp-gem-spinel-compat/logs/native-tests/native-test.log), [public_api_test.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/native-tests/entries/public_api_test.compile.log), [json_load_reflection.master.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/json_load_reflection.master.compile.log), [json_load_reflection.old22.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/json_load_reflection.old22.run.log) |
| Linux x86-64 | compile/run parity | not executed in this task | NOT RUN | — |

### Remaining blockers: minimal reproducers and classification

1. **Actual `mcp` gem AOT compile blocker — compiler, not bundled Psych.**
   [repro_const_path_type.rb](2026-12-27-mcp-gem-spinel-compat/inputs/repro_const_path_type.rb)
   isolates the first refusal:

   ```ruby
   module M
     class A; class Type; end; end
     class B; class Type; end; end
   end
   class Foo
     def self.token_class
       M.const_get("A")
     end
     def self.construct_defaults
       { type: token_class::Type }
     end
   end
   ```

   Master `spinel` exits 1 with the exact `constant path through a
   run-time value (<value>::Type) ... classes or modules in more than
   one scope are named Type` refusal
   ([const_path_type.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/const_path_type.compile.log)).
   In the gem graph, `json_schemer` defines classes named `Type` in
   several scopes, while `regexp_parser`'s `construct.rb:23` writes
   `token_class::Type`. This is recorded as a Spinel
   `docs/limitations.md` compiler refusal; it is not a Psych node API
   failure. The same refusal occurs with `regexp_parser 2.13.4` in the
   previous #87 evidence, so this is not a new dependency-version
   regression in the tested gems.

2. **Spinel interpreter does not load the bundled Psych node/event
   part — bundled package / environment selection gap.**
   [repro_interpreter_psych_part.rb](2026-12-27-mcp-gem-spinel-compat/inputs/repro_interpreter_psych_part.rb)
   prints `nil` / `nil` under `spinel run`
   ([interpreter_psych_part.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/interpreter_psych_part.run.log)),
   while the same file compiles and runs AOT printing `"constant"` /
   `"method"` ([interpreter_psych_part.aot.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/interpreter_psych_part.aot.run.log)).
   The compiler's `sp_bundled_parts` table adds `psych_nodes.rb` and
   `psych_scalar_scanner.rb` when a program names them; the interpreter
   path does not, so the unmodified gem still raises
   `Psych::TreeBuilder` `NameError`. Explicitly loading Spinel's own two
   package files (no gem patch) makes the server tests pass; that
   workaround is not counted as an unmodified-program pass.

3. **Deep flow nesting bypasses the SDK's bounded handler — bundled
   Psych runtime.**
   [repro_psych_deep_sdk_shape.rb](2026-12-27-mcp-gem-spinel-compat/inputs/repro_psych_deep_sdk_shape.rb)
   uses the SDK's `BoundedTreeBuilder` shape and `Psych::Parser` with
   30,000 nested flow sequences: CRuby prints `refused: too deep`
   ([psych_deep.cruby.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/psych_deep.cruby.run.log));
   Spinel prints `error: SystemStackError`
   ([psych_deep.spinel.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/psych_deep.spinel.run.log)).
   Spinel's bundled Psych reads the whole document before delivering
   events, so `BoundedTreeBuilder` cannot stop the parse early. This
   fails a documented frontmatter safety-limit input (the SDK's own
   test expects bounded refusal in under a second).

4. **Unrelated master regression affecting ruby-mcp native tests —
   compiler/bundled-json.**
   [repro_json_load_reflection.rb](2026-12-27-mcp-gem-spinel-compat/inputs/repro_json_load_reflection.rb)
   (`require "json"` plus `Kernel.instance_method(:public_method)`
   reflection) is refused by master with `unsupported call (CallNode
   load)` from bundled `packages/json/json.rb`
   ([json_load_reflection.master.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/json_load_reflection.master.compile.log));
   CRuby and the pinned `22e95820` binary both print `1`
   ([json_load_reflection.cruby.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/json_load_reflection.cruby.run.log),
   [json_load_reflection.old22.run.log](2026-12-27-mcp-gem-spinel-compat/logs/reproducers/json_load_reflection.old22.run.log)).
   This explains the 8/21 native product-test compile failures in
   `ToolRegistry`/server registration paths; it is independent of the
   Psych node API work.

## Upstream-ready summary (for Spinel maintainers; not posted)

- **Works now:** the standalone Psych node/event API at master
  `4fd85c5954` matches CRuby 4.0.10 line-for-line for
  `Psych.parse`/`parse_stream`, `Psych::Parser` with a `TreeBuilder`
  subclass, `Psych::Nodes::*`, `ScalarScanner#tokenize`,
  `ClassLoader`, `Handler` events, and `Psych::SyntaxError`.
  The unmodified official `mcp` gems 1.10.0 and 1.13.1 compile and run
  their actual `MCP::Skill` frontmatter parser under Spinel AOT when
  loaded through the public `MCP::Skill.from_directory` entry point:
  44/45 behavioral cases match CRuby (valid scalar/mapping/sequence
  frontmatter, malformed YAML, extraction/UTF-8/delimiter failures,
  tags/aliases/merge keys/duplicates/keys, exact 64 KiB block boundary,
  62/63/64 nesting boundary, divergent plain scalars, non-finite
  numbers, and JSON safe-integer boundary). With Spinel's own bundled
  `psych_nodes.rb` and `psych_scalar_scanner.rb` explicitly loaded under
  the interpreter, both gem versions run `MCP::Server.new` and the
  minimal stdio `initialize`/`tools/list`/`tools/call` exchange
  identically to CRuby (`sum=5`).
- **Remaining gaps:**
  1. AOT `require "mcp"` / `MCP::Server.new` / minimal server are still
     prevented by the compiler refusal at `regexp_parser`
     `construct.rb:23` (`token_class::Type`) when `json_schemer` defines
     multiple `Type` classes — a compiler limitation, not Psych; minimal
     reproducer above.
  2. `spinel run` (interpreter) does not apply the compiler's bundled
     part selection for `psych_nodes.rb` / `psych_scalar_scanner.rb`, so
     an unmodified program still raises `Psych::TreeBuilder` `NameError`;
     minimal reproducer above.
  3. Spinel's node parser reads the whole document before replaying
     events, so the SDK's `BoundedTreeBuilder` depth guard cannot stop a
     30,000-level flow nesting; Spinel raises `SystemStackError` where
     CRuby refuses cleanly. The two 64 KiB and 64-level boundary checks
     themselves match CRuby.
  4. Separately, master `4fd85c5954` refuses reflection + bundled JSON
     (`unsupported call (CallNode load)` inside `packages/json/json.rb`),
     breaking 8/21 existing ruby-mcp native tests that pass on `22e95820`.

## Compatibility and maintenance cost

- Adopting the updated Spinel as a product toolchain is not possible
  yet: the compiler refusal in the `mcp` dependency graph remains, and
  the new JSON reflection regression breaks existing ruby-mcp native
  tests. No `docs/pins/toolchain.json` change is made by this
  verification issue; the product pin remains `master-22e95820` /
  `22e9582018369e9156ac36a2ccf599dede7916c3`.
- No `mcp` gem patch, no dependency downgrade, and no safety-check
  bypass was used. The explicit Psych preload under the interpreter is
  recorded as a workaround only and does not satisfy the unmodified
  `require "mcp"`/`MCP::Server.new` claim.
- Frontmatter safety behavior is not yet fully equivalent on Spinel:
  callers using the gem's documented deep-nesting guard would observe
  `SystemStackError` instead of the gem's `Frontmatter::Error` on
  hostile 30,000-level flow input. This should be fixed upstream in the
  bundled Psych node parser (deliver events incrementally or bound
  nesting before recursion) rather than worked around in the SDK.
- The interpreter and AOT bundled-part selection are inconsistent; an
  upstream fix to make `spinel run` honor `sp_bundled_parts` (or a
  supported require mechanism) would remove the remaining
  `Psych::TreeBuilder` gap for interpreter users.

## Bounded conclusion

- Proven on macOS arm64: Spinel master `4fd85c5954` implements the
  standalone Psych node/event API with CRuby 4.0.10 parity, and the
  unmodified official `mcp` gem 1.10.0 / 1.13.1 frontmatter parser works
  through its public `Skill.from_directory` path on Spinel AOT for 44/45
  cases, failing only on 30,000-level flow nesting (`SystemStackError`).
  Actual unmodified `require "mcp"`/`MCP::Server.new`/minimal server AOT
  remains prevented by the independent `regexp_parser` compiler refusal;
  unmodified interpreter execution remains prevented by the
  `Psych::TreeBuilder` bundled-part gap, while explicit loading of
  Spinel's bundled Psych files produces CRuby-identical server frames.
  Previous revision `b34073c14e` reproduces the original
  `Psych::TreeBuilder` `NameError` under the interpreter; its AOT path
  compile fails earlier at the same dependency refusal. Existing
  ruby-mcp smoke/probes pass; 8/21 native product tests compile-fail on
  master due a new bundled-JSON reflection refusal that passes on the
  pinned `22e95820`.
- Not verified: Linux x86-64, Windows, full `MCP::Server` client
  features beyond the minimal stdio exchange, and `mcp` `const_get`
  private-frontmatter test access paths (not part of normal server use).
  Next issue / upstream follow-up: fix the `regexp_parser` constant-path
  compiler refusal and the `spinel run` bundled-part selection, bound
  Psych node parsing before recursion, and restore the JSON reflection
  compilation path on master.

## Follow-up verification (2026-12-28): Spinel #19976 fix

This follow-up re-verifies the unmodified official `mcp` gem against
Spinel after matz/spinel#19976
(`ff1b1aff414e8a8f526113bbb9c2688405e9bd5d`, the merge containing the
constant-path fix). The baseline 4fd85c5954 observations above are kept
unchanged. The tested upstream master revision is
`9621ecf72959849d6ebaf7a9301a97bcb9829512` (origin/master observed
2026-12-28, 410 commits after ff1b1aff, so it includes the #19976 fix).
No `mcp` gem patch, require workaround, or monkey patch was used.

Status: **FAIL** for end-to-end unmodified `mcp` AOT verification on
macOS arm64 (all six stage compiles TIMEOUT at the chosen 1200 s budget;
run stages NOT RUN). The #19976 fix itself is **PASS** (normal and
`--int-overflow=promote`, parent evaluated once). Linux x86-64: NOT RUN.

### Environment, builds, and provenance

- Date/host: 2026-12-28, macOS 26.7.1 (Darwin 25.6.0), arm64; Apple
  clang 21.0.0 (clang-2100.1.1.101); CRuby 4.0.10
  (`ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM
  [arm64-darwin25]`). The shared host carried high external load during
  part of the run; all AOT timeout runs used `--timing` so phase
  timestamps are recorded in their logs.
- Spinel build worktrees: exact fix merge
  `/Users/shin/.local/src/spinel-verify-ff1b1aff` (`spinel
  2026.12.22+6497 (ff1b1aff41)`, fluxpinel `1 (spinel ff1b1aff4, ruby
  4.0.10)`) and upstream master
  `/Users/shin/.local/src/spinel-verify-9621ecf` (`spinel
  2026.12.22+6907 (9621ecf729)`, fluxpinel `1 (spinel 9621ecf72, ruby
  4.0.10)`). The existing local Spinel checkout and its uncommitted
  files were left untouched (separate git worktrees).
- Build commands in both worktrees, with CRuby 4.0.10 on `PATH`:
  `make deps` (prism 1.9.0, rbs 4.3.0), `make -j1`, `make fluxpinel`.
  Complete versions, hashes, and gem inputs are in
  [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/provenance.txt),
  [ff1b1aff build logs](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/ff1b1aff/build/),
  and [master build logs](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/build/).
- Same unmodified gems and install dirs as #96: `mcp` 1.10.0 / 1.13.1
  in `/tmp/mcp-gemhome110` / `/tmp/mcp-gemhome113`, with `json_schemer`
  2.5.0, `hana` 1.3.7, `regexp_parser` 2.14.0, `simpleidn` 0.3.0,
  `bigdecimal` 4.1.4.
- Compile timeout budget: **1200 s (20 min)** per AOT compile invocation.
- New fixtures (plain Ruby, authored for this follow-up) are under
  [inputs/](2026-12-27-mcp-gem-spinel-compat/inputs/):
  `repro_const_path_type_once.rb` (single evaluation),
  `repro_require_regexp_parser.rb`, `repro_require_json_schemer.rb`,
  `repro_const_set_implicit_receiver.rb`, and
  `repro_const_set_explicit_receiver.rb`.

### Reproduction

```sh
SPINEL=$HOME/.local/src/spinel-verify-9621ecf/bin/spinel
FIXSPINEL=$HOME/.local/src/spinel-verify-ff1b1aff/bin/spinel
INPUTS=docs/results/2026-12-27-mcp-gem-spinel-compat/inputs
LOGS=docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-19976
GEM_HOME_110=/tmp/mcp-gemhome110
GEM_HOME_113=/tmp/mcp-gemhome113
INC_110="-I $GEM_HOME_110/gems/mcp-1.10.0/lib -I $GEM_HOME_110/gems/json_schemer-2.5.0/lib -I $GEM_HOME_110/gems/hana-1.3.7/lib -I $GEM_HOME_110/gems/regexp_parser-2.14.0/lib -I $GEM_HOME_110/gems/simpleidn-0.3.0/lib -I $GEM_HOME_110/gems/bigdecimal-4.1.4/lib"
INC_113="-I $GEM_HOME_113/gems/mcp-1.13.1/lib -I $GEM_HOME_113/gems/json_schemer-2.5.0/lib -I $GEM_HOME_113/gems/hana-1.3.7/lib -I $GEM_HOME_113/gems/regexp_parser-2.14.0/lib -I $GEM_HOME_113/gems/simpleidn-0.3.0/lib -I $GEM_HOME_113/gems/bigdecimal-4.1.4/lib"

# #19976 minimal reproducer (normal and --int-overflow=promote)
$SPINEL "$INPUTS/repro_const_path_type.rb" -o /tmp/repro_default
/tmp/repro_default
$SPINEL --int-overflow=promote "$INPUTS/repro_const_path_type.rb" -o /tmp/repro_promote
/tmp/repro_promote
$SPINEL "$INPUTS/repro_const_path_type_once.rb" -o /tmp/repro_once
/tmp/repro_once
$SPINEL --int-overflow=promote "$INPUTS/repro_const_path_type_once.rb" -o /tmp/repro_once_promote
/tmp/repro_once_promote
# The same minimal reproducer was run with FIXSPINEL at ff1b1aff.

# Unmodified mcp gem stage compiles (1.10.0 / 1.13.1); each invocation was
# bounded to 1200 s and used --timing for phase attribution.
$SPINEL --timing "$INPUTS/require_mcp.rb" $INC_110 -o /tmp/require_mcp_110
$SPINEL --timing "$INPUTS/require_mcp.rb" $INC_113 -o /tmp/require_mcp_113
$SPINEL --timing "$INPUTS/server_new.rb" $INC_110 -o /tmp/server_new_110
$SPINEL --timing "$INPUTS/server_new.rb" $INC_113 -o /tmp/server_new_113
$SPINEL --timing "$INPUTS/minimal_server.rb" $INC_110 -o /tmp/minimal_server_110
$SPINEL --timing "$INPUTS/minimal_server.rb" $INC_113 -o /tmp/minimal_server_113

# Reduced dependency and minimal reproducers
$SPINEL "$INPUTS/repro_require_regexp_parser.rb" -I $GEM_HOME_110/gems/regexp_parser-2.14.0/lib -o /tmp/req_rp
$SPINEL --timing "$INPUTS/repro_require_json_schemer.rb" $INC_110 -c -o /tmp/req_js.c
$SPINEL "$INPUTS/repro_const_set_implicit_receiver.rb" -o /tmp/cs_implicit
$SPINEL "$INPUTS/repro_const_set_explicit_receiver.rb" -o /tmp/cs_explicit
/tmp/cs_explicit
```

### Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Build Spinel at fix merge `ff1b1aff` | build + install-free source-tree compiler and interpreter | `make deps` + `make -j1` + `make fluxpinel` PASS; `spinel 2026.12.22+6497 (ff1b1aff41)` | PASS | [ff1b1aff build](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/ff1b1aff/build/) |
| Build upstream master `9621ecf729` (contains ff1b1aff) | build + interpreter | `make deps` + `make -j1` + `make fluxpinel` PASS; `spinel 2026.12.22+6907 (9621ecf729)` | PASS | [master build](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/build/), [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/provenance.txt) |
| CRuby #19976 minimal repro / single-evaluation variant | `M::A::Type`; `M::A::Type` + `calls=1`; exit 0 | matched, exit 0 | PASS | [cruby_const_path.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/ff1b1aff/repro/cruby_const_path.log), [cruby_const_path_once.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/ff1b1aff/repro/cruby_const_path_once.log) |
| Spinel `ff1b1aff` #19976 minimal repro, default / promote / single evaluation | `M::A::Type`, `calls=1`, exit 0 | all four compile+run combinations exit 0 with expected output | PASS | [ff1b1aff repro logs](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/ff1b1aff/repro/) |
| Spinel `9621ecf729` #19976 minimal repro, default / promote / single evaluation | same as CRuby | all four combinations exit 0 with expected output | PASS | [master repro logs](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/repro/) |
| CRuby unmodified `require "mcp"` / `MCP::Server.new` / minimal stdio exchange (1.10.0, 1.13.1) | version, server name, three JSON-RPC frames with `sum=5` | all exit 0; minimal exchange output identical between both versions | PASS | [master mcp-gem CRuby logs](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/) |
| Spinel AOT `require "mcp"` 1.10.0 | compile to binary | TIMEOUT: terminated after exceeding 1200 s budget (1261 s elapsed); last phase `an_cls_facts`, stayed in analysis fixpoint; no binary produced | TIMEOUT | [require_mcp_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/require_mcp_110.aot.compile.log) |
| Spinel AOT `require "mcp"` 1.13.1 | compile to binary | TIMEOUT at 1200 s; last phase `an_cls_facts`; no binary | TIMEOUT | [require_mcp_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/require_mcp_113.aot.compile.log) |
| Spinel AOT `MCP::Server.new` 1.10.0 / 1.13.1 | compile then create | both TIMEOUT at 1200 s in analysis fixpoint; no binary | TIMEOUT | [server_new_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/server_new_110.aot.compile.log), [server_new_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/server_new_113.aot.compile.log) |
| Spinel AOT minimal stdio server 1.10.0 / 1.13.1 | compile then exchange | both TIMEOUT at 1200 s; exchange not reached (no binary) | TIMEOUT | [minimal_server_110.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/minimal_server_110.aot.compile.log), [minimal_server_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/mcp-gem/minimal_server_113.aot.compile.log) |
| Spinel AOT run stages after compile timeout (all six) | execute compiled binary | not reached; no binary was written | NOT RUN | same AOT compile logs above |
| CRuby reduced `require "regexp_parser"` 2.14.0 | `2.14.0`, exit 0 | matched, exit 0 | PASS | [require_regexp_parser.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/require_regexp_parser.cruby.log) |
| Spinel AOT reduced `require "regexp_parser"` 2.14.0 | compile | exit 1 with **14 refusals**, nothing written; #19976 `token_class::Type` refusal is gone; first refusal is `unsupported call: node ... (CallNode const_set) recv=-/ty-1 argc=2 arg0ty7` at `regexp_parser/syntax/version_lookup.rb:64` | COMPILE-FAIL | [require_regexp_parser.spinel.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/require_regexp_parser.spinel.compile.log) |
| CRuby / Spinel minimal bare `const_set` with runtime name | CRuby `true` exit 0; Spinel compile or documented runtime error | CRuby `true` exit 0; Spinel compile exits 1 `unsupported call ... const_set recv=-/ty-1`; explicit `self.const_set` compiles and raises documented `NotImplementedError` at run time | COMPILE-FAIL (implicit receiver) vs PASS (explicit self diagnostic) | [implicit CRuby](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/const_set_implicit_receiver.cruby.log), [implicit Spinel](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/const_set_implicit_receiver.spinel.compile.log), [explicit Spinel](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/const_set_explicit_receiver.spinel.compile.log) |
| CRuby reduced `require "json_schemer"` 2.5.0 | `JSONSchemer`, exit 0 | matched, exit 0 | PASS | [require_json_schemer.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/require_json_schemer.cruby.log) |
| Spinel AOT reduced `require "json_schemer"` 2.5.0 | compile | TIMEOUT: terminated at 125 s (budget 120 s); last phase `an_cls_facts`, analysis fixpoint did not finish; no C output | TIMEOUT | [require_json_schemer.spinel.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-19976/master-9621ecf/reproducers/require_json_schemer.spinel.compile.log) |
| Linux x86-64 | compile/run parity | not executed in this task | NOT RUN | — |

### Remaining blockers and classification

1. **First blocker for unmodified `mcp`: AOT analysis fixpoint does not
   finish within the 1200 s budget.** All six stage compiles on upstream
   master `9621ecf729` (both gem versions) timed out still inside
   `analysis_fixpoint` after `spinel-timing: phase=an_cls_facts` (~100–128 s
   wall under shared-host load), with no diagnostics and no binary. This is
   a compiler performance/timeout blocker, not a dependency setup failure:
   the same gem homes pass every CRuby stage. The reduced
   `require "json_schemer"` probe reproduces the same fixpoint timeout in
   125 s. No open Spinel issue mentioning `mcp` or `json_schemer` was found;
   historical closed #13992 / #14103 / #4501 are prior analysis slowdowns,
   and open #20068 / #20071 / #20085 / #20098 / #20099 / #20111 are ongoing
   analysis-cache migration issues (related area, not this reproducer).
2. **Next compatibility layer after analysis: `regexp_parser` 2.14.0 has
   14 compiler refusals.** Reduced `require "regexp_parser"` compiles to
   diagnostics (38 s user CPU; 161 s wall under shared-host load) and
   fails with 14 refusals, nothing written. The #19976 refusal
   (`constant path through a run-time value (<value>::Type)`) is no longer
   present. The first refusal is the reachable bare `const_set` call with
   a runtime name:
   `repro_const_set_implicit_receiver.rb` compiles and prints `true` on
   CRuby 4.0.10 but Spinel refuses at compile time; with an explicit
   `self.const_set` receiver the program compiles and raises the documented
   runtime `NotImplementedError`. Other refusals in the reduced log cover
   `class_eval` in an `included` hook, `construct` / `token_class`
   class-method calls without a static target, equality on a poly `self`,
   non-bool conditions, and a `def` under a runtime-only condition. These
   are independent of the #19976 fix and independent of the Psych work.
3. Previous #96 findings (interpreter bundled Psych part, 30,000-level
   nesting overflow, bundled-JSON reflection regression) remain recorded in
   the baseline section above; they were not re-evaluated by this follow-up.

### Suggested upstream follow-up (not filed or posted)

The two issue drafts below are suggestions only; this task made no GitHub
comment, issue, push, or PR.

1. **Unmodified `mcp` AOT compile stalls in analysis fixpoint**
   (performance/timeout). Include the tested revision, macOS arm64 / clang /
   CRuby versions, the six-command timeout evidence, and the reduced
   `require "json_schemer"` timeout log; ask whether the analysis fixpoint
   is expected to converge on this dependency graph or whether a reduction
   should be minimized further.
2. **Bare `const_set` with a runtime name is refused at compile time**
   (first `regexp_parser` refusal). Include
   `repro_const_set_implicit_receiver.rb`, CRuby output `true` exit 0,
   Spinel error `unsupported call: node ... (CallNode const_set)
   recv=-/ty-1 argc=2 arg0ty6`, and the explicit-`self` comparison. Note the
   call occurs at `regexp_parser/syntax/version_lookup.rb:64` in the
   unmodified `mcp` dependency graph; the reduced `require
   "regexp_parser"` log lists 13 further refusals beyond this one.

## Follow-up verification (2026-12-31 UTC / 2027-01-01 JST): Spinel #20863 at master `d30d6d267a`

This follow-up re-verifies unmodified `regexp_parser` 2.14.0 standalone
and the unmodified official `mcp` 1.13.1 dependency graph after
matz's #20863 update (`cb3e47c9a5`, comment 8258188637). All earlier
sections are kept unchanged. The tested upstream master revision is
`d30d6d267af4f391bf5014dfa067975008b64cd5` (origin/master observed
2027-01-01 JST; `cb3e47c9a5c6ceb22c44dcf986993bc601cfdecf` verified as
an ancestor). No `mcp` gem patch, dependency downgrade, require
workaround, or monkey patch was used.

Status: standalone `regexp_parser` 2.14.0 **PASS** (compile and run
match CRuby 4.0.10); the original large-dependency-graph #20863
condition **FAIL** (the `Regexp.method_defined?(:match?)` guarded-def
refusal at `match_length.rb:80` persists in the `mcp` graph); full
`mcp` 1.13.1 AOT **COMPILE-FAIL** (6 codegen refusals, nothing written,
no C/binary; server/exchange stages **NOT RUN**). `#20119` observation:
analysis completed in 3430.2 s (total 4081.5 s, within the 7200 s
budget), but the run still does not reach C emission or execution; this
single run does not establish that `#20119` is resolved or faster.
macOS arm64 only; Linux x86-64 **NOT RUN**.

### Environment, build, and gem inputs

- Date/host: 2026-12-31 UTC / 2027-01-01 JST, macOS 26.7.1
  (Darwin 25.6.0), arm64, Apple A18 Pro, 8 GB RAM, 6 cores; shared host
  with other agents (load averages 36.78 / 82.39 / 59.35 at compile
  start, 5.98 / 13.38 / 13.46 at end).
- CRuby: `ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM
  [arm64-darwin25]`; `gem` 4.0.20. Compiler: Apple clang 21.0.0
  (clang-2100.1.1.101), target `arm64-apple-darwin25.6.0`.
- Spinel worktree: `~/.herdr/worktrees/spinel/verify-20863` (branch
  `verify-20863`, clean; no local patches) at
  `d30d6d267af4f391bf5014dfa067975008b64cd5` (commit
  `Merge PR #21565: Rebuild the index of container stores less often,
  and by name`), containing `cb3e47c9a5`. Source-tree build with CRuby
  4.0.10 on PATH: `make deps` 1.66 s; `make -j1` 344.99 s real;
  `make fluxpinel` 116.02 s real.
  `bin/spinel --version` = `spinel 2026.12.22+10669 (d30d6d267af4)
  [apple clang 21.0.0 (cc)]`; `bin/fluxpinel --version` =
  `fluxpinel 1 (spinel d30d6d267, ruby 4.0.10) [aarch64-darwin]`.
  Binary/archive SHA256 and exact build timings are in
  [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/provenance.txt)
  and [build/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/).
- **Gem inputs used during runs:** the recorded CRuby checks and
  Spinel compiles used the pinned gems under `/tmp/mcp-gemhome113`:
  `mcp` 1.13.1, `json_schemer` 2.5.0, `hana` 1.3.7, `regexp_parser`
  2.14.0, `simpleidn` 0.3.0, and `bigdecimal` 4.1.4. The
  `/tmp/mcp-gemhome110` (`mcp` 1.10.0) install log is recorded, but no
  1.10.0 stage was compiled. The compile log load paths and CRuby
  gem-resolution log confirm `/tmp/mcp-gemhome113` paths were present
  and loaded (`mcp=1.13.1`, `regexp_parser=2.14.0`, loaded under
  `gems/regexp_parser-2.14.0/lib` and `gems/mcp-1.13.1/lib`). All
  seven recorded `.gem` SHA256s match
  [logs/mcp-gem/dependencies.txt](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/dependencies.txt)
  exactly; see
  [gem-sha256.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-sha256.txt),
  [gem-install-113.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-install-113.log),
  and [gem-install-110.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-install-110.log).
  **Timestamp caveat:** `gem-sha256.txt` records `fetched
  2026-12-31T22:43:45Z`, which is after the `require "mcp"` compile
  finished at `2026-12-31T22:42:03Z`
  ([require_mcp_113.started](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/mcp/require_mcp_113.started)).
  The gemfetch/install logs have no per-command timestamps, and the
  state of `/tmp` at task start is not documented by tracked logs. The
  compile logs establish only that the pinned gem paths under
  `/private/tmp/mcp-gemhome113/gems/...` were present and loaded during
  compilation; this record does not claim the gem homes were absent at
  task start or that fetch/install preceded the compile.
- The external `bigdecimal` gem `lib` directory was excluded from every
  Spinel `-I` list (Spinel uses its bundled bigdecimal); compile/probe
  logs contain zero references to `bigdecimal-4.1.4`.
  `GEM_HOME`/`GEM_PATH`/`BUNDLE_GEMFILE`/`RUBYOPT` were unset for every
  Spinel compile and run.
- New authored fixture: [regexp_parser_probe.rb](2026-12-27-mcp-gem-spinel-compat/inputs/regexp_parser_probe.rb)
  (85 output lines; exercises `require`, `Regexp::Parser.parse`,
  `each_expression`, `traverse`, expression predicates/length methods,
  quantifiers, `to_re`, `Scanner.scan`, `Lexer.lex`,
  `MatchLength#include?`/`to_re`, option handling, and a parse error).
- Compile options: `--timing --jobs=2 --split-parts=32` (default
  optimization); wall-clock budget **7200 s** per AOT compile via
  [run_bounded.py](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/run_bounded.py)
  (process-group SIGTERM/SIGKILL; samples process-group RSS every 3 s),
  wrapped with `caffeinate -i /usr/bin/time -l`.
- Exact commands are in
  [commands.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/commands.txt).

### Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Build Spinel at `d30d6d267a` (contains `cb3e47c9a5`) | build + fluxpinel | `make deps` + `make -j1` (345.0 s) + `make fluxpinel` (116.0 s); `spinel 2026.12.22+10669 (d30d6d267af4)` | PASS | [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/provenance.txt), [build/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/) |
| Recorded gem artifact hashes match pinned dependencies | same six gems per version, matching SHA256 | all seven `.gem` SHA256s match `dependencies.txt`; install logs report 11 gems installed; hash-record timestamp is after compile finish (see provenance timestamp caveat) | PASS | [gem-sha256.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-sha256.txt), [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/provenance.txt) |
| CRuby `regexp_parser` 2.14.0 probe | deterministic 85-line reference | `regexp_parser_version=2.14.0` through `regexp_parser_probe: DONE`; exit 0 | PASS | [probe.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/regexp_parser/probe.cruby.log) |
| Spinel AOT standalone `regexp_parser` 2.14.0 compile | no refusal, emit C/binary | exit 0, no refusals; 118.65 s (analysis 71.2 s, codegen through `codegen_program` 76.9 s cumulative, C compile 39.9 s, link 0.36 s); binary `/tmp/rp_probe_20863` (6,129,440 B) | PASS | [probe.spinel.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/regexp_parser/probe.spinel.compile.log), [probe.spinel.compile.summary](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/regexp_parser/probe.spinel.compile.summary) |
| Spinel AOT standalone `regexp_parser` 2.14.0 run | match CRuby line-for-line | exit 0; 85 lines; output SHA256 identical to CRuby (`717494c9…`) | PASS | [probe.spinel.run.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/regexp_parser/probe.spinel.run.log), [probe.spinel.run.rc](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/regexp_parser/probe.spinel.run.rc) |
| CRuby unmodified `mcp` 1.13.1 stages | version, server name, 3 JSON-RPC frames | `mcp_version=1.13.1`; `server_name=probe server_version=1.0.0`; 3 frames including `sum=5`; all exit 0 | PASS | [mcp/cruby/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/mcp/cruby/) |
| Spinel AOT unmodified `mcp` 1.13.1 `require "mcp"` compile | compile to binary | analysis completes (3430.2 s); codegen stops with **6 refusals, nothing written**; exit 1; no C emitted; no timeout (4081.5 s total) | COMPILE-FAIL | [require_mcp_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/mcp/require_mcp_113.aot.compile.log), [require_mcp_113.compile.summary](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/mcp/require_mcp_113.compile.summary) |
| Spinel AOT `mcp` 1.13.1 `require "mcp"` run / `MCP::Server.new` / minimal stdio exchange | print version / server / 3 frames | no binary produced because compile failed; all three unexecuted | NOT RUN | same compile log; prior gating pattern followed |
| Spinel AOT `mcp` 1.10.0 stages | compile/run parity | skipped because 1.13.1 did not pass the compile gate (same dependency graph) | NOT RUN | rationale |
| Linux x86-64 | compile/run parity | not executed in this task | NOT RUN | — |

### Stage-by-stage verdict

1. **`regexp_parser` 2.14.0 standalone — PASS.** Unmodified 2.14.0
   compiles without refusal at `d30d6d267a` (118.65 s) and its probe
   output is byte-identical to CRuby 4.0.10 (85 lines, exit 0). This
   exercises parsing, scanning, lexing, expression/traversal methods,
   and `MatchLength` (including the `Regexp.method_defined?(:match?)`
   guard path).
2. **Original `#20863` condition in the `mcp` dependency graph —
   FAIL (still unresolved in this graph).** Standalone success alone
   does not establish the large-graph condition; compiling unmodified
   `mcp` 1.13.1 still reports the same guarded-def refusal at
   `regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`:
   `a def under a condition only the run time decides, of a name
   another method answers (a builtin's, another def's or an accessor's),
   is not supported...`. The compile log confirms
   `regexp_parser-2.14.0` was loaded from the pinned gem path. No
   minimal standalone reproducer was isolated; the failure currently
   requires the `mcp` dependency graph (the standalone probe with the
   same 2.14.0 gem does not reproduce it).
3. **Full `mcp` compile and execution — COMPILE-FAIL / NOT RUN.**
   Codegen ends with 6 refusals and writes nothing; no C is emitted, no
   binary is produced, and `server_new.rb` / `minimal_server.rb` are not
   reached. This is not an `aot_mcp` build result and not an official
   `mcp` gem success.
4. **`#20119` compile time — observed, not overclaimed.** Analysis
   completed in 3430.2 s (`analysis_fixpoint` 2781.0 s, 25 rounds / 42
   total; `analysis_renarrow` 550.0 s, 3 rounds; `an_post_fixpoint`
   149.8 s); total wall 4081.5 s, under the 7200 s budget with no
   timeout. This is a single-run observation without a tracked baseline
   from another revision in this repository; host load is shared, and
   no performance improvement is claimed. `cg_methods` alone took
   592.1 s for 22,701 methods; no C compile or link time exists because
   nothing was written. `#20119` remains open.

### Refusal diagnostics at `d30d6d267a` (6 total)

These are six refusal diagnostics observed in one compile run; they are
not claimed to be six independent root causes. Non-fatal warnings
(`Faraday`, `EventStreamParser`, `JWT`, `Rack`, `Ractor`, `I18n`) are
not counted as refusals.

1. `mcp-1.13.1/lib/mcp/prompt.rb:96`: `Class.new` with a non-constant
   superclass
2. `mcp-1.13.1/lib/mcp/resource.rb:128`: `Class.new` with a
   non-constant superclass
3. `mcp-1.13.1/lib/mcp/resource_template.rb:169`: `Class.new` with a
   non-constant superclass
4. Spinel's bundled `packages/net/net/protocol.rb:33`: `module_eval of
   a String` where text/body are not known at compile time
5. `mcp-1.13.1/lib/mcp/tool.rb:130`: `Class.new` with a non-constant
   superclass
6. `regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`:
   `def` under a run-time-only condition for a name another method
   answers

Those six refusal diagnostics are reported as observed in this single
`require "mcp"` compile run at `d30d6d267a`; this report makes no
cross-run comparison.

### Timings and memory

| Run | Wall (`/usr/bin/time` real) | Phase breakdown | Max RSS (`/usr/bin/time -l`) | Peak memory footprint | Sampler peak tree RSS |
| --- | --- | --- | --- | --- | --- |
| Standalone `regexp_parser` 2.14.0 probe @ `d30d6d267a` | 118.55 s (runner 118.65 s) | analysis 71.2 s (`fixpoint` 44.6 s, 25 rounds); `codegen_program` 76.9 s; `cc_compile` 39.9 s; `cc_total` 41.1 s | 499,073,024 B (~476 MiB) | 640,222,168 B (~610 MiB) | 562,080 KiB (~549 MiB) |
| `require "mcp"` 1.13.1 @ `d30d6d267a` | 4081.51 s (runner 4081.53 s) | analysis 3430.2 s (`fixpoint` 2781.0 s, 25 rounds / 42 total; `renarrow` 550.0 s, 3 rounds; `post_fixpoint` 149.8 s); codegen `cg_methods` 592.1 s (22,701 methods); 6 refusals, nothing written | 1,938,817,024 B (~1.81 GiB) | 9,685,165,128 B (~9.02 GiB) | 1,860,320 KiB (~1.77 GiB) |

### Remaining blockers and classified result

- **Failure classification:** `(a)` the original guarded-def refusal
  (`Regexp.method_defined?(:match?)` in `regexp_parser` 2.14.0)
  remains in the `mcp` graph, and `(b)` other codegen refusals remain
  (four `Class.new` non-constant superclass in `mcp`, one bundled
  `net/protocol.rb` `module_eval`). There was no C compile/link error
  (`c`), no runtime/CRuby output difference (`d`), no timeout (`e`),
  and no environment/dependency-resolution failure (`f`): the recorded
  gem artifact SHA256s match the pinned values and all CRuby stages
  pass.
- Standalone `regexp_parser` 2.14.0 compiles and runs without refusal
  on this master; the `mcp` graph still reports the guarded-def refusal
  plus the `Class.new` / `module_eval` refusals before C emission and
  server stages can be attempted.
- `mcp` 1.10.0 and Linux x86-64 remain unverified.

### Posted comment for #20863

Posted: https://github.com/matz/spinel/issues/20863#issuecomment-8267430089

> Thanks for the follow-up fix (`cb3e47c9a5`). On macOS arm64 at master `d30d6d267af4f391bf5014dfa067975008b64cd5` (contains `cb3e47c9a5`), unmodified `regexp_parser` 2.14.0 compiles standalone (118.65 s, no refusals), and its 85-line probe output matches CRuby 4.0.10 exactly (exit 0 both).
>
> In the unmodified `mcp` 1.13.1 dependency graph, the same guarded-`def` refusal remains at `regexp_parser/expression/methods/match_length.rb:80`; `require "mcp"` stops at codegen with 6 refusal diagnostics, nothing written.
>
> As requested, I opened a separate issue with the 2.14.0 refusal message: https://github.com/matz/spinel/issues/21689
>
> Evidence: https://github.com/ttbc-dev/aot_mcp/blob/c4acf550018d81b800a3d69a5becb3d5497cc165/docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/mcp/require_mcp_113.aot.compile.log

### Posted new issue for `matz/spinel`

Created: https://github.com/matz/spinel/issues/21689

Title: `Guarded-def refusal persists in mcp 1.13.1 dependency graph with regexp_parser 2.14.0`

The issue body reports the standalone 2.14.0 pass, the guarded-`def` refusal in the `mcp` 1.13.1 dependency graph, and the timing observation, with commit-pinned evidence links under `ttbc-dev/aot_mcp` at `c4acf550018d81b800a3d69a5becb3d5497cc165`. See the issue for the full text.

### Posted timing observation for #20119

Posted: https://github.com/matz/spinel/issues/20119#issuecomment-8267430097

The comment records the single-run observation on macOS arm64 at `d30d6d267a`: analysis 3430.2 s (`analysis_fixpoint` 2781.0 s, 25 rounds / 42 total; `analysis_renarrow` 550.0 s, 3 rounds; `an_post_fixpoint` 149.8 s), total 4081.5 s within the 7200 s budget, codegen stopped with 6 refusal diagnostics and nothing written so C compile/link was not reached, and max RSS (1,938,817,024 B) is reported separately from peak memory footprint (9,685,165,128 B) and process-group sampler peak RSS (1,860,320 KiB). It explicitly does not claim a performance improvement or that #20119 is resolved.

## Follow-up verification (2027-01-01): Spinel #21689 at master `46797c61eb`

This follow-up re-verifies the unmodified official `mcp` 1.13.1
dependency graph after the `#21689` fix
(`f86df4f22b`, verified as an ancestor of the tested master). All
earlier sections are kept unchanged. The tested upstream master
revision is `46797c61ebd684b6464c5944e8c6acb54ed57717` (origin/master;
commit `Merge PR #21633: Answer no to to_set or to_str where CRuby has
none`). No `mcp` gem patch, dependency downgrade, require workaround,
or monkey patch was used.

Status: the original `#21689` guarded-`def` condition **PASS** — the
`mcp` 1.13.1 graph reaches codegen and the
`regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`
refusal is absent. Full `mcp` 1.13.1 AOT **COMPILE-FAIL** still remains
with 5 other codegen refusals (nothing written, no C/binary, C
compile/link and server stages **NOT RUN**). The standalone
`regexp_parser` 2.14.0 probe was **NOT RUN** in this follow-up (its
2026-12-31 `d30d6d267a` PASS is unchanged). macOS arm64 only; Linux
x86-64 **NOT RUN**.

### Environment, build, and gem inputs

- Date/host: 2027-01-01 UTC/JST, macOS 26.7.1 (Darwin 25.6.0), arm64,
  Apple A18 Pro, 8 GB RAM, 6 cores; shared host (load averages
  2.52 / 2.02 / 1.56 at 14:05 JST before the build, 9.57 / 5.72 / 3.15
  at 14:07 JST after the build).
- CRuby: `ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM
  [arm64-darwin25]`; `gem` 4.0.20. Compiler: Apple clang 21.0.0
  (clang-2100.1.1.101), target `arm64-apple-darwin25.6.0`.
- Spinel worktree: `~/.herdr/worktrees/spinel/verify-21689` (detached
  HEAD, clean; no local patches) at
  `46797c61ebd684b6464c5944e8c6acb54ed57717`, containing
  `f86df4f22b`. Source-tree build with CRuby 4.0.10 on PATH:
  `make deps` 1.60 s; `make -j1` 102.35 s real; `make fluxpinel`
  16.44 s real. `bin/spinel --version` = `spinel 2026.12.22+11080
  (46797c61ebd6) [apple clang 21.0.0 (cc)]`; `bin/fluxpinel
  --version` = `fluxpinel 1 (spinel 46797c61e, ruby 4.0.10)
  [aarch64-darwin]`. Binary/archive SHA256 (`bin/spinel`
  `dda1aed5…`, `lib/libspinel_rt.a` `9886d05b…`, `bin/fluxpinel`
  `657c961d…`) and exact build timings are in
  [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/provenance.txt)
  and [build/](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/build/).
- Gem inputs: `/tmp/mcp-gemhome113` already existed at task start (not
  recreated); all seven `/tmp/mcp-gems/*.gem` SHA256s match
  [logs/mcp-gem/dependencies.txt](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/dependencies.txt)
  exactly; no gem was modified. See
  [gem-sha256.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/build/gem-sha256.txt)
  and
  [gemhome113-gems.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/build/gemhome113-gems.txt).
  The input fixture `inputs/require_mcp.rb` is unchanged (SHA256
  `a92da940…`). CRuby resolution confirmed `mcp=1.13.1`,
  `regexp_parser=2.14.0`, with loaded paths under
  `/private/tmp/mcp-gemhome113/gems/regexp_parser-2.14.0/lib` and
  `gems/mcp-1.13.1/lib` ([resolution.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/cruby/resolution.log)).
- The external `bigdecimal` gem `lib` directory was excluded from every
  Spinel `-I` list (Spinel uses its bundled bigdecimal); the compile
  log contains zero references to `bigdecimal-4.1.4`.
  `GEM_HOME`/`GEM_PATH`/`BUNDLE_GEMFILE`/`RUBYOPT` were unset for the
  Spinel compile.
- Compile options and budget: `--timing --jobs=2 --split-parts=32`
  (default optimization); wall-clock budget **7200 s** via
  [run_bounded.py](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/run_bounded.py),
  wrapped with `caffeinate -i /usr/bin/time -l`. The command is the
  same as the 2026-12-31 run; exact commands are in
  [commands.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/commands.txt)
  and
  [require_mcp_113.command.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/require_mcp_113.command.txt).

### Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| Build Spinel at `46797c61eb` (contains `f86df4f22b`) | build + fluxpinel | `make deps` + `make -j1` (102.35 s) + `make fluxpinel` (16.44 s); `spinel 2026.12.22+11080 (46797c61ebd6)` | PASS | [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/provenance.txt), [build/](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/build/) |
| Gem inputs unchanged and match pinned artifacts | same gems/SHA256, unmodified | all seven `.gem` SHA256s match `dependencies.txt`; no gem edited | PASS | [gem-sha256.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/build/gem-sha256.txt) |
| CRuby unmodified `mcp` 1.13.1 stages | version, server name, 3 JSON-RPC frames | `mcp=1.13.1`, `regexp_parser=2.14.0`; `mcp_version=1.13.1`; `server_name=probe server_version=1.0.0`; 3 frames including `sum=5`; all exit 0 | PASS | [mcp/cruby/](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/cruby/) |
| `regexp_parser-2.14.0` loaded in the AOT compile | log shows pinned gem path | log references `/private/tmp/mcp-gemhome113/gems/regexp_parser-2.14.0/lib/regexp_parser/scanner.rb:2456` | PASS | [dependency_paths.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/dependency_paths.txt) |
| Spinel AOT compile reaches codegen for the `mcp` 1.13.1 graph | analysis completes and codegen phases run | analysis 3213.0 s; `cg_prepare`/`cg_preamble`/`cg_classes`/`cg_methods` (22,706 methods)/`cg_dispatch`/`cg_main`/`cg_assemble`/`cg_write_barriers` present; exit 1; no timeout (3871.4 s total) | PASS (reached) | [require_mcp_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/require_mcp_113.aot.compile.log), [require_mcp_113.compile.summary](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/require_mcp_113.compile.summary) |
| `#21689` guarded-`def` refusal at `match_length.rb:80` | diagnostic absent in the graph compile | 0 matches for `match_length` in the compile log; the guarded-`def` refusal is gone | PASS | [codegen-refusals.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/codegen-refusals.txt) |
| Spinel AOT unmodified `mcp` 1.13.1 `require "mcp"` compile | compile to binary | **5 refusals, nothing written**; exit 1; no C emitted; no binary | COMPILE-FAIL | [require_mcp_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/require_mcp_113.aot.compile.log) |
| Spinel AOT `mcp` 1.13.1 `require "mcp"` run / `MCP::Server.new` / minimal stdio exchange | print version / server / 3 frames | no binary produced because compile failed; all unexecuted | NOT RUN | same compile log; compile gate not passed |
| Standalone `regexp_parser` 2.14.0 probe | compile/run parity | not executed in this follow-up (unchanged 2026-12-31 PASS at `d30d6d267a`) | NOT RUN | prior section |
| Spinel AOT `mcp` 1.10.0 stages | compile/run parity | skipped because 1.13.1 did not pass the compile gate | NOT RUN | rationale |
| Linux x86-64 | compile/run parity | not executed in this task | NOT RUN | — |

### Stage-by-stage verdict

1. **Environment, build, gems, CRuby reference — PASS.** The worktree
   is a clean checkout of `46797c61eb` containing `f86df4f22b`; the
   build succeeds with CRuby 4.0.10/clang 21.0.0; the gem home is the
   unchanged pinned 1.13.1 environment; all four CRuby reference stages
   exit 0.
2. **`#21689` condition — PASS.** The unmodified `mcp` 1.13.1 graph
   completed analysis (3213.0 s) and reached codegen (all `cg_*` phases,
   including `cg_methods` over 22,706 methods). The guarded-`def`
   refusal at `regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`
   is absent from the compile log, and `regexp_parser-2.14.0` was loaded
   from the pinned gem path. This satisfies the pre-declared PASS
   criterion for `#21689` in the original dependency graph.
3. **Full `mcp` 1.13.1 compile — COMPILE-FAIL.** Codegen still ends
   with **5 refusal diagnostics** and writes nothing; no C is emitted and
   no binary is produced. This is distinct from the resolved `#21689`
   diagnostic above.
4. **C compile/link, server execution (`server_new.rb`,
   `minimal_server.rb`) — NOT RUN.** The compile gate was not passed, so
   the C compile/link stage was never reached and the server smoke
   scripts were not executed.
5. **Timing/memory — observation only.** Analysis 3213.0 s, total
   wall 3871.4 s, within the 7200 s budget with no timeout. Compared with
   the `d30d6d267af4` run (analysis 3430.2 s, total 4081.5 s), this
   single run is shorter, but host load and commit differ; it is
   recorded as an observation and does not claim a performance
   improvement or that `#20119` is resolved. No C compile or link time
   exists because nothing was written.

### Refusal diagnostics at `46797c61eb` (5 total; compared with 2026-12-31)

The full extracted diagnostics and non-fatal warnings are in
[codegen-refusals.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/mcp/codegen-refusals.txt).
These five refusals are not claimed to be five independent root causes.
Non-fatal warnings (`Faraday`, `EventStreamParser`, `JWT`, `Rack`,
`Ractor`, `I18n`) are not counted as refusals.

| # | Previous diagnostic at `d30d6d267af4` | At `46797c61eb` | Change |
| --- | --- | --- | --- |
| 1 | `mcp-1.13.1/lib/mcp/prompt.rb:96`: `Class.new` non-constant superclass | present (same) | persists |
| 2 | `mcp-1.13.1/lib/mcp/resource.rb:128`: `Class.new` non-constant superclass | present (same) | persists |
| 3 | `mcp-1.13.1/lib/mcp/resource_template.rb:169`: `Class.new` non-constant superclass | present (same) | persists |
| 4 | Spinel bundled `packages/net/net/protocol.rb:33`: `module_eval of a String` | present (same) | persists |
| 5 | `mcp-1.13.1/lib/mcp/tool.rb:130`: `Class.new` non-constant superclass | present (same) | persists |
| 6 | `regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`: guarded `def` | **absent** | **resolved (#21689)** |

No new refusal diagnostics appeared. Remaining five refusals at
`46797c61eb`:

1. `mcp-1.13.1/lib/mcp/prompt.rb:96`: `Class.new` with a non-constant
   superclass is not supported; use a constant superclass
2. `mcp-1.13.1/lib/mcp/resource.rb:128`: `Class.new` with a
   non-constant superclass is not supported; use a constant superclass
3. `mcp-1.13.1/lib/mcp/resource_template.rb:169`: `Class.new` with a
   non-constant superclass is not supported; use a constant superclass
4. `packages/net/net/protocol.rb:33`: `module_eval of a String` is
   supported only where the text and the body it runs in are known at
   compile time
5. `mcp-1.13.1/lib/mcp/tool.rb:130`: `Class.new` with a non-constant
   superclass is not supported; use a constant superclass

### Timings and memory

| Run | Wall (`/usr/bin/time` real) | Phase breakdown | Max RSS (`/usr/bin/time -l`) | Peak memory footprint | Sampler peak tree RSS |
| --- | --- | --- | --- | --- | --- |
| `require "mcp"` 1.13.1 @ `46797c61eb` | 3871.37 s (runner 3871.42 s) | analysis 3213.0 s (`fixpoint` 2492.4 s, 25 rounds / 42 total; `renarrow` 562.8 s, 3 rounds; `post_fixpoint` 230.4 s); codegen `cg_prepare` 21.6 s, `cg_preamble` 26.4 s, `cg_methods` 591.3 s (22,706 methods), `cg_assemble` 6.5 s; 5 refusals, nothing written | 2,035,564,544 B (~1.90 GiB) | 10,559,072,168 B (~9.83 GiB) | 1,938,656 KiB (~1.85 GiB) |
| `require "mcp"` 1.13.1 @ `d30d6d267af4` (previous, 2026-12-31) | 4081.51 s (runner 4081.53 s) | analysis 3430.2 s (`fixpoint` 2781.0 s); codegen `cg_methods` 592.1 s (22,701 methods); 6 refusals, nothing written | 1,938,817,024 B (~1.81 GiB) | 9,685,165,128 B (~9.02 GiB) | 1,860,320 KiB (~1.77 GiB) |

No compile hit the 7200 s timeout and none was killed for memory
pressure. C compile/link time does not exist because no C was emitted.

### Remaining blockers and classified result

- **`#21689`:** resolved for the original dependency graph — the
  guarded-`def` refusal at `match_length.rb:80` is gone and codegen was
  reached.
- **Overall `mcp` compile:** still fails before C emission with 5
  refusals: four `Class.new` non-constant superclass sites in `mcp`
  1.13.1 and one bundled `packages/net/net/protocol.rb:33`
  `module_eval of a String`. Classification: `(a)` the original
  guarded-def refusal no longer remains (resolved); `(b)` other codegen
  refusals remain; `(c)` no C compile/link error (not reached); `(d)` no
  runtime/CRuby output difference (not reached); `(e)` no timeout; `(f)`
  no environment/dependency-resolution failure (pinned gems match and
  CRuby stages pass).
- Standalone `regexp_parser` 2.14.0, `mcp` 1.10.0, and Linux x86-64
  remain as before (standalone unchanged from 2026-12-31; the latter
  two not re-run here).

### Draft reply for #21689 (not posted)

Prepared as a local draft only; no GitHub comment was posted. See
[reply-draft.md](2026-12-27-mcp-gem-spinel-compat/logs/verify-21689/reply-draft.md).
