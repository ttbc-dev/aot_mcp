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

## Follow-up verification (2026-12-29): Spinel #20119 after matz reply

This follow-up re-verifies unmodified `json_schemer` and `mcp` at
upstream master after matz's #20119 reply (comment 8169543507,
2026-12-29) and the later `const_set` policy update (comment
8170167926, 2026-12-29). All baseline and #19976 sections above are
kept unchanged. The tested upstream revision is
`3c05fc64f3dc0b020360e93512afdd8b061035c1` (origin/master observed
2026-12-29T01:14Z; contains `af326cb5a1` as an ancestor).
No `mcp` gem patch, require workaround, or monkey patch was used.

Status: **FAIL** for end-to-end unmodified `mcp` AOT verification on
macOS arm64. `json_schemer` 2.5.0 analysis now **completes** (188-353 s
across two runs), but code generation still ends with two refusals and
writes no C. Unmodified `mcp` 1.13.1 `require` **TIMEOUT** at the 1800 s
budget still inside analysis (analysis fixpoint 1655 s + re-narrow
278 s); `MCP::Server.new`, the minimal stdio exchange, and `mcp` 1.10.0
were not reached (1.10.0 skipped as a duplicate of the same dependency
analysis). The announced runtime-name `const_set` policy is **not
implemented** at the tested SHA. Linux x86-64: NOT RUN.

### Environment, build, and dependency handling

- Date/host: 2026-12-29, macOS 26.7.1 (Darwin 25.6.0), arm64, Apple
  A18 Pro, 8 GB; CRuby 4.0.10
  (`ruby 4.0.10 (2026-11-19 revision a704b7cd95) +PRISM
  [arm64-darwin25]`); Apple clang 21.0.0 (clang-2100.1.1.101).
  The shared host carried high external load (load averages ~9-14)
  from other agents and also slept once during the long `mcp`
  compile; timing details and this caveat are in
  [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/provenance.txt).
- Spinel worktree: `~/.herdr/worktrees/spinel/verify-20119` (branch
  `verify-20119`, upstream base `3c05fc64f3`). It was built without
  touching other worktrees or the local const_set branch.
  `make deps` fetched prism 1.9.0 / rbs 4.3.0; `make -j1` succeeded
  (real 261.69 s); `make fluxpinel` succeeded (real 32.20 s).
  `bin/spinel --version` is
  `spinel 2026.12.22+7500 (3c05fc64f3) [apple clang 21.0.0 (cc)]`;
  `bin/fluxpinel --version` is
  `fluxpinel 1 (spinel 3c05fc64f, ruby 4.0.10) [aarch64-darwin]`.
  SHA256s and build logs are under
  [logs/verify-20119/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/).
- Gems are the same unmodified installs as #96 / #19976:
  `/tmp/mcp-gemhome110` (mcp 1.10.0) and `/tmp/mcp-gemhome113`
  (mcp 1.13.1), each with json_schemer 2.5.0, hana 1.3.7,
  regexp_parser 2.14.0, simpleidn 0.3.0, and bigdecimal 4.1.4.
- **External bigdecimal handling:** the bigdecimal 4.1.4 gem `lib`
  directory is excluded from every Spinel `-I` list, and no
  `GEM_HOME`/`GEM_PATH` is set for Spinel compilation or execution
  (verified in the environment). Spinel uses its bundled
  `packages/bigdecimal`; a probe compiled and run with the same `-I`
  list printed `BigDecimal` and `0.15e1`. CRuby reference runs use
  the isolated gem homes.
- Compile timeout budget: **1800 s** per AOT compile, enforced by a
  process-group kill wrapper. The first `json_schemer` wrapper was
  interrupted by an incoming message, but its child completed
  naturally at 419 s (under the budget; log is complete, exit code
  not captured in that run), so it was rerun cleanly (222 s,
  exit 1). The `mcp` wrapper recorded `timeout=True` and killed the
  whole process group (`rc=-15`); host sleep inflated its wall
  elapsed to 8241.7 s, but the phase timings alone show the 1800 s
  analysis budget was already exceeded.
- New authored fixtures under
  [inputs/](2026-12-27-mcp-gem-spinel-compat/inputs/):
  `json_schemer_probe.rb` (requires json_schemer and validates valid /
  invalid values against two small schemas) and
  `repro_const_set_runtime_policy.rb` (probes the announced runtime
  name `const_set` / `const_get` / `const_defined?` / `constants`
  policy). Exact commands are in
  [commands.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/commands.txt).

### Reproduction

```sh
SPINEL=/Users/shin/.herdr/worktrees/spinel/verify-20119/bin/spinel
INPUTS=docs/results/2026-12-27-mcp-gem-spinel-compat/inputs
G113=/tmp/mcp-gemhome113/gems
INC_JSONSCHEMER="-I $G113/json_schemer-2.5.0/lib -I $G113/hana-1.3.7/lib -I $G113/regexp_parser-2.14.0/lib -I $G113/simpleidn-0.3.0/lib"
INC_113="-I $G113/mcp-1.13.1/lib $INC_JSONSCHEMER"
# No bigdecimal gem lib on -I; no GEM_HOME/GEM_PATH for Spinel.

# json_schemer alone (each invocation bounded to 1800 s, --timing)
$SPINEL --timing "$INPUTS/json_schemer_probe.rb" $INC_JSONSCHEMER -o /tmp/js_probe_20119
GEM_HOME=/tmp/mcp-gemhome113 GEM_PATH=/tmp/mcp-gemhome113 \
  ruby "$INPUTS/json_schemer_probe.rb"

# mcp 1.13.1 require (bounded to 1800 s, --timing)
$SPINEL --timing "$INPUTS/require_mcp.rb" $INC_113 -o /tmp/require_mcp_113_20119

# const_set runtime-name policy probes
ruby "$INPUTS/repro_const_set_runtime_policy.rb"
$SPINEL --timing "$INPUTS/repro_const_set_runtime_policy.rb" -o /tmp/cs_policy_20119
/tmp/cs_policy_20119
ruby "$INPUTS/repro_const_set_implicit_receiver.rb"
$SPINEL --timing "$INPUTS/repro_const_set_implicit_receiver.rb" -o /tmp/cs_implicit_20119

# CRuby mcp stages (both 1.10.0 and 1.13.1)
GEM_HOME=/tmp/mcp-gemhome<V> GEM_PATH=/tmp/mcp-gemhome<V> ruby "$INPUTS/require_mcp.rb"
GEM_HOME=/tmp/mcp-gemhome<V> GEM_PATH=/tmp/mcp-gemhome<V> ruby "$INPUTS/server_new.rb"
GEM_HOME=/tmp/mcp-gemhome<V> GEM_PATH=/tmp/mcp-gemhome<V> \
  ruby "$INPUTS/minimal_server.rb" < "$INPUTS/call.txt"

# Build
cd ~/.herdr/worktrees/spinel/verify-20119
export PATH="$HOME/.local/share/mise/installs/ruby/4.0.10/bin:$PATH"
make deps && make -j1 && make fluxpinel
```

### Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| Build Spinel at `3c05fc64f3` | build + fluxpinel | `make deps` + `make -j1` (261.69 s) + `make fluxpinel` (32.20 s); `spinel 2026.12.22+7500 (3c05fc64f3)` | PASS | [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/provenance.txt), [build/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/build/) |
| Spinel bundled bigdecimal with external gem lib excluded from `-I` | built-in `BigDecimal` used | probe printed `BigDecimal` / `0.15e1`; no `GEM_HOME`/`GEM_PATH` in Spinel environment | PASS | [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/provenance.txt) |
| CRuby `json_schemer` 2.5.0 probe (two schemas, valid + invalid values) | deterministic reference | `json_schemer=2.5.0`, `object_valid=true`, `object_invalid_type=false`, `object_invalid_missing=false`, `array_valid=true`, `array_invalid_short=false`, `array_invalid_type=false`, `json_schemer_probe: DONE`; exit 0 | PASS | [probe.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/json_schemer/probe.cruby.log) |
| Spinel AOT `json_schemer` analysis | analysis finishes and reaches codegen | clean rerun: total 222.0 s, `phase=analysis ms=187850.8` (`analysis_fixpoint` 143402.9 ms, 19 rounds / 33 total; `analysis_renarrow` 14305.1 ms); earlier high-load run: total 419 s, `phase=analysis ms=352756.3` (`analysis_fixpoint` 258816.2 ms) | PASS (analysis) | [probe.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/json_schemer/probe.aot.compile.log), [first run](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/json_schemer/probe.aot.compile.first.log), [probe.rc.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/json_schemer/probe.rc.txt) |
| Spinel AOT `json_schemer` code generation | write C | codegen runs to `cg_write_barriers`, then **2 refusals, nothing written**; exit 1. First diagnostics: `regexp_parser/syntax/version_lookup.rb:64: unsupported call ... (CallNode const_set) recv=-/ty-1 argc=2 arg0ty7`; `regexp_parser/expression/quantifier.rb:32: class_eval of a String is supported only where the text and the body it runs in are known at compile time`. New non-fatal warnings: `Ractor` at scanner.rb:2456 and `I18n` at json_schemer/result.rb:43 | COMPILE-FAIL | [probe.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/json_schemer/probe.aot.compile.log), [probe.rc.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/json_schemer/probe.rc.txt) |
| Spinel AOT `json_schemer` C compile | compile emitted C | no C written (`nothing written`; `/tmp/js_probe_20119` absent) | NOT RUN | same compile log |
| Spinel AOT `json_schemer` run / schema validation | match CRuby expected lines | no binary produced | NOT RUN | same compile log |
| CRuby `require "mcp"` / `MCP::Server.new` / minimal stdio exchange (1.10.0 and 1.13.1) | version, server name, 3 JSON-RPC frames with `sum=5` | all exit 0; versions 1.10.0 / 1.13.1; `server_name=probe server_version=1.0.0`; identical 3 frames including `sum=5` | PASS (both) | [cruby logs](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/mcp/cruby/) |
| Spinel AOT `require "mcp"` 1.13.1 | compile to binary | **TIMEOUT** at 1800 s budget; killed while in analysis (`timeout=True rc=-15`). Phase timings: `analysis_fixpoint` 1655364.5 ms (26 rounds / 46 total) + `analysis_renarrow` 278090.6 ms (3 rounds) already exceed 1800 s; `an_post_fixpoint` last line (host sleep inflated wall elapsed to 8241.7 s). No binary. Optional client dependency warnings (`event_stream_parser`, `faraday`, `jwt`, `rack`) are non-fatal | TIMEOUT | [require_mcp_113.aot.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/mcp/require_mcp_113.aot.compile.log), [require_mcp_113.rc.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/mcp/require_mcp_113.rc.txt) |
| Spinel AOT `MCP::Server.new` 1.13.1 | compile then create | `require` compile timed out; no binary, create not reached | NOT RUN | require log above |
| Spinel AOT minimal stdio server 1.13.1 | compile then 3 frames | `require` compile timed out; exchange not reached | NOT RUN | require log above |
| Spinel AOT `mcp` 1.10.0 stages | compile / run | skipped as duplicate: same `mcp` + `json_schemer`/`regexp_parser` dependency graph already exceeded the 1800 s analysis budget at `require "mcp"`; no further long compile repeated | NOT RUN (duplicate dependency analysis) | rationale above |
| CRuby bare runtime-name `const_set` | prints `true`, exit 0 | `true`, exit 0 | PASS | [const_set_implicit_receiver.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/reproducers/const_set_implicit_receiver.cruby.log) |
| Spinel bare runtime-name `const_set` at `3c05fc64f3` | compile or match new policy | compile exit 1: `unsupported call ... const_set recv=-/ty-1 argc=2 arg0ty7`; `1 refusal, nothing written` | COMPILE-FAIL | [const_set_implicit_receiver.spinel.compile.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/reproducers/const_set_implicit_receiver.spinel.compile.log) |
| CRuby runtime-name `const_set` policy probe | `const_get=123`, `const_defined=true`, `constants=true`, exit 0 | matched, exit 0 | PASS | [const_set_runtime_policy.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/reproducers/const_set_runtime_policy.cruby.log) |
| Spinel runtime-name `const_set` policy probe at `3c05fc64f3` | new policy: readable via `const_get` / `const_defined?` / `constants` | compiles exit 0, then run exits 1: `spinel: const_set of a name known only at run time (Dyn) is not supported; see docs/limitations.md (NotImplementedError)` | FAIL (policy not implemented) | [compile](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/reproducers/const_set_runtime_policy.spinel.compile.log), [run](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/reproducers/const_set_runtime_policy.spinel.run.log) |
| Linux x86-64 | compile/run parity | not executed | NOT RUN | — |

### Matz's four reported blockers: mapping at `3c05fc64f3`

1. **Generated-C type mismatches in `json` / `date` packages and
   `json_schemer/schema.rb`** — **NOT REACHED**. The `json_schemer`
   compile aborted with two codegen refusals and wrote no C, so no C
   compiler ran. Whether these C errors are fixed cannot be judged from
   this run.
2. **Refusals that look like compiler-generated arms** — **NOT
   OBSERVED** in the `json_schemer` graph; its only two refusals are
   items 3 and 4 below. For `mcp`, code generation was never reached.
   Do not treat this as resolved.
3. **`regexp_parser/expression/quantifier.rb:32` `class_eval` of a
   String inside `MODES.each`** — **REPRODUCED** exactly at codegen.
4. **`regexp_parser/syntax/version_lookup.rb:64` runtime-name
   `const_set`** — **REPRODUCED** exactly at codegen (first diagnostic).

### `const_set` policy update (comment 8170167926) and draft branch

At tested SHA `3c05fc64f3`, the newly announced limited policy
(runtime-name constants readable by `const_get`, `const_defined?`, and
`constants`, while a written `M::X` read fails explicitly) is **not
implemented**: `M.const_set(name, 123)` compiles but raises
`NotImplementedError` at run time, so the getter checks are unreachable,
and bare `const_set(name, value)` in a method is still refused at
compile time. The source still describes constants as compile-time
globals in `docs/limitations.md`.

The local branch `fix/const-set-runtime-name` (head `acf6e71428`, based on
`af326cb5a1`, no PR found open via `gh pr list --head
fix/const-set-runtime-name`) is a separate, partial change: it moves a
bare runtime-name `const_set` in a method from compile-time refusal to a
runtime `NotImplementedError` matching the explicit-receiver behavior,
while keeping bare `const_set` in class/module bodies refused. It adds
no storage or `const_get`/`const_defined?`/`constants` visibility, so it
is not aligned with the new policy as-is and would need rework (or
superseding) to implement it. The branch was inspected only and **not
applied** to this verification. `matz/spinel#20239` (`t4-yaml-nesting`)
is the unrelated Psych nesting PR.

### Comparison with the previous verification (`9621ecf729`)

| Stage | Previous 2026-12-28 (`9621ecf729`) | This run 2026-12-29 (`3c05fc64f3`) |
| --- | --- | --- |
| `require "json_schemer"` analysis | TIMEOUT >120 s in `an_cls_facts` fixpoint; never completed | **COMPLETED** in 187.9 s (second run; 352.8 s first run under higher load); fixpoint 19 rounds |
| `require "json_schemer"` compile end | no C, timeout | reaches codegen end, then exits 1 with 2 refusals (items 3 and 4), no C |
| `require "mcp"` (both versions) | TIMEOUT at 1200 s in `an_cls_facts` fixpoint | still **TIMEOUT** at 1800 s for 1.13.1: fixpoint 1655.4 s + re-narrow 278.1 s, killed in post-fixpoint after analysis already exceeded budget; 1.10.0 skipped as duplicate |
| `MCP::Server.new`, minimal stdio | TIMEOUT compile, not reached | not reached (require compile timed out) |

This is progress on the json_schemer analysis stall reported in #20119,
but unmodified `mcp` still does not complete analysis within the 1800 s
budget on this macOS arm64 host, and the two `regexp_parser` codegen
refusals remain. No new failure category or new reproducer is needed:
the timeout is the same #20119 symptom, and the codegen refusals are
already reduced/minimal in the existing #96/#19976 evidence.

## Upstream-ready comment draft (for #20119; not posted)

> macOS arm64 re-verification at master `3c05fc64f3` (contains
> `af326cb5a1`), with unmodified `mcp` 1.13.1 / 1.10.0 and
> `json_schemer` 2.5.0 gems. External bigdecimal gem `lib` is excluded
> from `-I`, so Spinel's bundled bigdecimal is used.
>
> - `json_schemer` 2.5.0: analysis now finishes. Clean run: total
>   222 s, analysis 187.9 s (`analysis_fixpoint` 143.4 s, 19 rounds; an
>   earlier run under higher host load took 419 s total / 352.8 s
>   analysis). Codegen reaches `cg_write_barriers` and then exits 1
>   with `2 refusals, nothing written`; no C is emitted:
>   1. `regexp_parser/syntax/version_lookup.rb:64`: unsupported bare
>      `const_set` with runtime name
>   2. `regexp_parser/expression/quantifier.rb:32`: `class_eval` of a
>      String inside `MODES.each`
>   Since no C was emitted, C compilation and schema execution were not
>   reached: item 1 (C type mismatches in json/date/json_schemer) is
>   unverified here, and item 2 (compiler-generated arm refusals) was
>   not observed in this graph.
> - `mcp` 1.13.1: `require "mcp"` still times out at the 1800 s budget
>   in analysis (`analysis_fixpoint` 1655 s + `analysis_renarrow`
>   278 s; killed in `an_post_fixpoint`; host sleep inflated wall time,
>   but phase times already exceed 1800 s). `MCP::Server.new` and the
>   minimal stdio exchange were not reached; `mcp` 1.10.0 was skipped
>   to avoid repeating the same long dependency analysis.
> - New `const_set` policy: not implemented at `3c05fc64f3`.
>   `M.const_set(runtime_name, 123)` compiles but raises
>   `NotImplementedError` at run time, and bare `const_set` with a
>   runtime name is still a compile-time refusal. The local draft branch
>   `fix/const-set-runtime-name` only turns the bare call into the same
>   runtime `NotImplementedError`; it does not add
>   `const_get`/`const_defined?`/`constants` visibility. It was not
>   applied to this verification.
>
> Logs/commands are in ttbc-dev/ruby-mcp,
> `docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-20119/`.

## Follow-up verification (2026-12-30): Spinel #20119 at `11fa5ec5c6` and master `bc88886874`

Status: `json_schemer` **PASS** at `11fa5ec5c6` on macOS arm64; `mcp`
1.13.1 **COMPILE-FAIL** (analysis completes, 8 codegen refusals, no C
written); `json_schemer` **COMPILE-FAIL** (C compile error) at master
`bc88886874`. Linux x86-64 and `mcp` 1.10.0: **NOT RUN**.

### Inputs, environment, and options

- Host: macOS 26.7.1 (Darwin 25.6.0) arm64, Apple A18 Pro, 8 GB RAM,
  6 cores, shared with other active agents (host load averages 48–166
  observed during the runs). Apple clang 21.0.0
  (clang-2100.1.1.101); CRuby 4.0.10 (2026-11-19 revision
  `a704b7cd95`) +PRISM.
- Spinel worktrees (detached, no local patches):
  - `~/.herdr/worktrees/spinel/verify-20119-mac` @
    `bc8888687420a793e7c342c9feedb97dcc79d4fa` (origin/master observed
    2026-12-30; 62 commits ahead of `11fa5ec5c6`), `spinel
    2026.12.22+8493`.
  - `~/.herdr/worktrees/spinel/verify-20119-mat` @
    `11fa5ec5c643f6a521e7ffbd78d4c02d720c1357` (Matz-reported SHA, an
    ancestor of `bc88886874`), `spinel 2026.12.22+8431`.
  - Build provenance, compiler sha256s, and exact build timings are in
    [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/provenance.txt)
    and [build/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/build/).
- Gems (unmodified, same gem homes as the previous runs):
  `/tmp/mcp-gemhome113` (`mcp` 1.13.1) and `/tmp/mcp-gemhome110`
  (`mcp` 1.10.0), each with `json_schemer` 2.5.0, `hana` 1.3.7,
  `regexp_parser` 2.14.0, `simpleidn` 0.3.0, and `bigdecimal` 4.1.4.
  The external `bigdecimal` gem `lib` directory is excluded from every
  Spinel `-I` list so Spinel's bundled bigdecimal is used.
  `GEM_HOME`/`GEM_PATH`/`BUNDLE_GEMFILE`/`RUBYOPT` are unset for every
  Spinel compile and run.
- Compile options: `--timing --jobs=2 --split-parts=32` (default
  optimization), under `caffeinate -i /usr/bin/time -l` with a 7200 s
  per-invocation budget enforced by `/tmp/run_bounded.py` (process-group
  SIGTERM then SIGKILL on timeout).
- Inputs: [json_schemer_matz_probe.rb](2026-12-27-mcp-gem-spinel-compat/inputs/json_schemer_matz_probe.rb)
  (Matz's four-line probe), [require_mcp.rb](2026-12-27-mcp-gem-spinel-compat/inputs/require_mcp.rb),
  [server_new.rb](2026-12-27-mcp-gem-spinel-compat/inputs/server_new.rb),
  [minimal_server.rb](2026-12-27-mcp-gem-spinel-compat/inputs/minimal_server.rb),
  [call.txt](2026-12-27-mcp-gem-spinel-compat/inputs/call.txt).
- CRuby references (this run): the four-line probe prints
  `true`/`false`/`true`/`false`; `require_mcp.rb` prints
  `mcp_version=1.13.1` / `1.10.0`; `server_new.rb` prints
  `server_name=probe server_version=1.0.0`; `minimal_server.rb` emits
  the three JSON-RPC frames with `sum=5` (identical for both gem
  versions; logs under [mcp/cruby/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/mcp/cruby/)).

### Observations

| Check | Revision | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- | --- |
| CRuby `json_schemer_matz_probe.rb` | CRuby 4.0.10 | `true`,`false`,`true`,`false` | matched, exit 0 (stderr has the pre-existing bigdecimal-extensions-not-built notice) | PASS | [matz.cruby.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz.cruby.log) |
| Spinel AOT `json_schemer` 4-line probe compile | `11fa5ec5c6` | compiles and emits C/binary | exit 0, no timeout; 835.78 s; binary `/tmp/js_matz_11fa5ec5c6` (38,949,616 bytes, sha256 `921abeeb…`) | PASS | [compile log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz-11fa5ec5c6.compile.log), [runner.out](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz-11fa5ec5c6.runner.out), [binary sha256](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz-11fa5ec5c6.binary.sha256.txt) |
| Spinel AOT `json_schemer` 4-line probe run | `11fa5ec5c6` | match CRuby `true`/`false`/`true`/`false` | exit 0, exact match | PASS | [run log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz-11fa5ec5c6.run.log), [run rc](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz-11fa5ec5c6.run.rc) |
| Spinel AOT `json_schemer` 4-line probe compile | `bc88886874` | compiles and emits C/binary | analysis 312.4 s, codegen reaches `cg_finish`, then C compile fails with 1 error: `applicator.rb:208: error: assigning to 'sp_RbVal' from incompatible type 'sp_PolyArray *'`; exit 1; no binary produced (171 MB generated C retained only at `/var/folders/.../spinel_out_99825_0.c`) | COMPILE-FAIL (C compile error) | [compile log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz.compile.log), [runner.out](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/matz.runner.out), [generated-C excerpt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/applicator_208_excerpt.txt) |
| Spinel AOT `require "mcp"` 1.13.1 compile | `11fa5ec5c6` | compile to binary | analysis completes at 4006.2 s; codegen runs to `cg_write_barriers` then stops with **8 refusals, nothing written**; exit 1; no C emitted; no timeout | COMPILE-FAIL (codegen refusals) | [compile log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/mcp/require_mcp_113.aot.compile.log), [runner.out](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/mcp/require_mcp_113.runner.out) |
| Spinel AOT `require "mcp"` 1.13.1 run | `11fa5ec5c6` | print `mcp_version=1.13.1` | no binary (compile failed) | NOT RUN | same compile log |
| Spinel AOT `MCP::Server.new` 1.13.1 | `11fa5ec5c6` | compile then print server name/version | skipped after `require` compile failure | NOT RUN | rationale above |
| Spinel AOT minimal stdio server 1.13.1 | `11fa5ec5c6` | compile then 3 frames incl. `sum=5` | skipped after `require` compile failure | NOT RUN | rationale above |
| Spinel AOT `mcp` 1.10.0 all stages | — | compile/run parity | skipped because `mcp` 1.13.1 did not pass all stages (gate in plan) | NOT RUN | rationale above |
| Linux x86-64 | both SHAs | compile/run parity | not executed | NOT RUN | — |

### Codegen refusals for `require "mcp"` 1.13.1 at `11fa5ec5c6`

All 8 refusal diagnostics (in log order; warnings such as uninitialized
`JWT`, `Rack`, `Faraday`, `EventStreamParser`, `Ractor`, `I18n` are
non-fatal and not counted):

1. `mcp-1.13.1/lib/mcp/prompt.rb:96`: `Class.new` with a non-constant superclass
2. `mcp-1.13.1/lib/mcp/resource.rb:128`: `Class.new` with a non-constant superclass
3. `mcp-1.13.1/lib/mcp/resource_template.rb:169`: `Class.new` with a non-constant superclass
4. `mcp-1.13.1/lib/mcp/server/oauth/jwt_verifier.rb:103`: unsupported call
   `node 55280 (CallNode decode) recv=-/ty-1 argc=1 arg0ty49`
5. `mcp-1.13.1/lib/mcp/server/oauth/jwt_verifier.rb:177`: unsupported call
   `node 55587 (CallNode unverified_segments) recv=-/ty-1 argc=1 arg0ty49`
6. `mcp-1.13.1/lib/mcp/tool.rb:130`: `Class.new` with a non-constant superclass
7. `mcp-1.13.1/lib/mcp/protocol_deprecations.rb:44`: unsupported
   `warn(uplevel:)` in a lambda / class body / block or with a non-Integer-literal level
   (`node 299160 (AssocNode)`)
8. `regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`:
   a `def` under a run-time-only condition for a name another method answers

Because nothing was written, C compilation and execution were not
reached. The two refusals from the previous `3c05fc64f3` run
(`const_set` in `regexp_parser/syntax/version_lookup.rb:64` and
`class_eval` in `regexp_parser/expression/quantifier.rb:32`) are no
longer present in the `json_schemer` graph at `11fa5ec5c6`: that
compile emits C and runs successfully.

### Timings and memory

Phase timings are as emitted by `--timing`; note that
`phase=codegen_program` is cumulative through code generation
(`analysis` + codegen), so `codegen_program + cc_total` approximates
the `/usr/bin/time` real time. `/usr/bin/time -l`'s maximum RSS and
peak memory footprint apply to the **spinel driver process alone** (not
clang children, not the process tree). The separate sampler
(`run_bounded.py`) sums process-group RSS every 3 s; its peak includes
spinel + clang children.

| Run | Wall (`/usr/bin/time` real) | Phase breakdown | `/usr/bin/time -l` max RSS | peak memory footprint | sampler peak tree RSS |
| --- | --- | --- | --- | --- | --- |
| `json_schemer` @ `bc88886874` | 549.15 s (runner 550.89 s) | analysis 312.4 s (`fixpoint` 237.3 s, 20 rounds); codegen done by 388.3 s; `cc_compile` 133.9 s (jobs=2, parts=32) then C compile error; `cc_total` 160.0 s | 1,000,488,960 B (~954 MiB) | 3,091,451,072 B (~2.88 GiB) | 899,472 KiB (~878 MiB) |
| `json_schemer` @ `11fa5ec5c6` | 834.96 s (runner 835.78 s) | analysis 370.9 s (`fixpoint` 292.1 s, 20 rounds; `renarrow` 21.9 s); codegen done by 445.7 s; `cc_compile` 381.2 s (jobs=2, parts=32); `cc_total` 388.1 s | 889,143,296 B (~848 MiB) | 3,080,277,160 B (~2.87 GiB) | 1,380,032 KiB (~1.32 GiB) |
| `require "mcp"` 1.13.1 @ `11fa5ec5c6` | 4375.08 s (runner 4376.79 s) | analysis 4006.2 s (`fixpoint` 3483.2 s, 25 rounds / 47 total; `renarrow` 343.3 s, 3 rounds; `an_post_fixpoint` 199.6 s); codegen: `cg_prepare` 8.0 s, `cg_preamble` 20.1 s, `cg_methods` 333.6 s (18,895 methods), `cg_dispatch` 0.7 s, `cg_assemble` 2.1 s, `cg_write_barriers` 1.9 s; 8 refusals, nothing written | 1,549,434,880 B (~1.44 GiB) | 7,130,339,760 B (~6.64 GiB) | 1,386,752 KiB (~1.32 GiB) |

Both runs used `--jobs=2` unchanged; the host was heavily loaded
(load average up to 166 from other agents), which inflated wall times
relative to earlier runs, but all `spinel-timing` phase values above
are the compiler's own measurements. No run hit the 7200 s timeout and
none was killed for memory pressure.

### Comparison with the previous macOS verification (`3c05fc64f3`, 2026-12-29)

| Stage | 2026-12-29 @ `3c05fc64f3` | 2026-12-30 @ `11fa5ec5c6` | 2026-12-30 @ `bc88886874` |
| --- | --- | --- | --- |
| `json_schemer` analysis | completed in 187.9 s (clean run) | completed in 370.9 s | completed in 312.4 s |
| `json_schemer` codegen | 2 refusals (`const_set`, `class_eval`), no C | **PASS**, no refusals, emits C | **PASS**, emits C |
| `json_schemer` C compile | NOT RUN (no C) | **PASS** (381.2 s) | **FAIL** (1 C type error at `applicator.rb:208`) |
| `json_schemer` run | NOT RUN | **PASS** (matches CRuby) | NOT RUN (no binary) |
| `require "mcp"` 1.13.1 | TIMEOUT at 1800 s during analysis | analysis **completes** (4006.2 s), then **8 codegen refusals**, no C | not run (only `11fa5ec5c6` used for mcp) |
| `MCP::Server.new` / minimal stdio | NOT RUN | NOT RUN | NOT RUN |
| `mcp` 1.10.0 | skipped as duplicate analysis | skipped (1.13.1 gate not passed) | NOT RUN |

Progress: the `mcp` analysis stall and the `json_schemer` analysis
timeout from #20119 are resolved at `11fa5ec5c6` (within the 7200 s
budget on this loaded host), and both `regexp_parser` codegen refusals
from `3c05fc64f3` are gone. The 4-line `json_schemer` probe now
compiles and runs correctly at `11fa5ec5c6`. Two new blockers remain:
(a) a regression between `11fa5ec5c6` and master `bc88886874` makes
`json_schemer` fail C compilation at `applicator.rb:208`; (b) `mcp`
1.13.1 hits 8 different codegen refusals before writing C.

### New failure at `bc88886874`: `applicator.rb:208` generated-C type error

Ruby source (`json_schemer-2.5.0/lib/json_schemer/draft202012/vocab/applicator.rb:208`):

```ruby
nested.each_with_index do |nested_result, index|
  annotation << index if nested_result.valid
end
```

The generated C at `bc88886874` (`spinel_out_99825_0.c`, 171 MB) has:

- `sp_RbVal _t40 = {0};`
- fast branch: `_t40 = ({ sp_PolyArray * _t27 = lv___enumrecv_...; ... for (...) { ... } _t27; });`
  — returns the unboxed `sp_PolyArray *` directly into `sp_RbVal _t40`
  without `sp_box_nullable_obj`;
- slow branch: `_t40 = sp___enum_each_with_index__4(sp_box_nullable_obj(...), _t33);`
- the guard is 337 identical `((void)(lv___enumrecv_...), 0)` OR terms
  (constant false), so the slow path is the only live runtime arm while
  the fast path still fails to type-check.

This is a regression after `11fa5ec5c6` on the same macOS host (the same
probe compiles and runs at `11fa5ec5c6`), not a macOS-specific
difference. The 62 commits between the two SHAs include the
`oqueue-enum-own-rest` / enum-machinery merges (`a0484a5a1a` etc.).
No standalone minimal reproducer was isolated in this run:
small `each_with_index` programs (including captured locals, a
predicate method, `include Enumerable`, an overriding
`each_with_index`, and a required-file layout) compiled cleanly at both
SHAs. The generated-C excerpt was saved as
[applicator_208_excerpt.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/applicator_208_excerpt.txt)
(not the 171 MB generated C). CRuby 4.0.10 runs the probe and prints
`true`/`false`/`true`/`false`.

Issue deduplication (read-only `gh issue list --repo matz/spinel
--state all --search ...` for `applicator.rb`, `sp_PolyArray`,
`incompatible type`, `C type`, `json_schemer`): no existing issue
matches this `each_with_index` unboxed-`sp_PolyArray`-to-`sp_RbVal`
generated-C error. Related older closed issues (#16569, #15855, #19048)
concern different `sp_PolyArray` dispatch shapes. #20119 is the only
open `json_schemer`/`mcp` issue. This is a candidate new issue.

### Reproduction

Exact commands and environment are in [commands.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/commands.txt)
and [provenance.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/provenance.txt).
In short:

```sh
SPINEL_MAT=~/.herdr/worktrees/spinel/verify-20119-mat/bin/spinel
SPINEL_BC=~/.herdr/worktrees/spinel/verify-20119-mac/bin/spinel
INPUTS=docs/results/2026-12-27-mcp-gem-spinel-compat/inputs
G113=/tmp/mcp-gemhome113/gems
INC_JSON="-I $G113/json_schemer-2.5.0/lib -I $G113/hana-1.3.7/lib -I $G113/regexp_parser-2.14.0/lib -I $G113/simpleidn-0.3.0/lib"
INC_113="-I $G113/mcp-1.13.1/lib $INC_JSON"

# json_schemer probe (11fa5ec5c6 passes; bc88886874 fails C compile)
env -u GEM_HOME -u GEM_PATH -u BUNDLE_GEMFILE -u RUBYOPT \
  $SPINEL_MAT --timing --jobs=2 --split-parts=32 "$INPUTS/json_schemer_matz_probe.rb" $INC_JSON -o /tmp/js_matz
/tmp/js_matz

env -u GEM_HOME -u GEM_PATH -u BUNDLE_GEMFILE -u RUBYOPT \
  $SPINEL_BC --timing --jobs=2 --split-parts=32 "$INPUTS/json_schemer_matz_probe.rb" $INC_JSON -o /tmp/js_matz_bc

# mcp 1.13.1 require (analysis completes; 8 codegen refusals)
env -u GEM_HOME -u GEM_PATH -u BUNDLE_GEMFILE -u RUBYOPT \
  $SPINEL_MAT --timing --jobs=2 --split-parts=32 "$INPUTS/require_mcp.rb" $INC_113 -o /tmp/require_mcp_113

# CRuby reference
GEM_HOME=$G113 GEM_PATH=$G113 ruby "$INPUTS/json_schemer_matz_probe.rb"
```

Runs were wrapped in `python3 /tmp/run_bounded.py 7200 <log> ...` with
`caffeinate -i /usr/bin/time -l` as recorded in `commands.txt`.
All logs for this follow-up are under
[logs/verify-20119-2/](2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/).
Large intermediates (171 MB generated C, 38.9 MB test binary) are not
committed.

### Remaining blockers and unverified items

- **New C compile regression at master `bc88886874`**: the
  `json_schemer` probe no longer builds because of the
  `applicator.rb:208` `sp_RbVal`/`sp_PolyArray *` mismatch. Needs a
  minimal reproducer and a fix before master can compile the probe.
- **`mcp` 1.13.1 codegen refusals at `11fa5ec5c6`**: analysis completes,
  but 8 refusals block C emission (`Class.new` with non-constant
  superclass ×4, `jwt_verifier.rb` two unsupported calls,
  `warn(uplevel:)`, `def` under a runtime condition in
  `regexp_parser`). `MCP::Server.new` and the minimal stdio exchange
  remain unreached.
- **`mcp` 1.10.0**: not verified (gated on 1.13.1 passing all stages).
- **Linux x86-64**: not run; platform parity unknown.
- The previous `const_set` / `class_eval` refusals are resolved for the
  `json_schemer` graph at `11fa5ec5c6`, but `mcp` reaches different
  refusals first; full `mcp` soundness is therefore unproven.

### Draft comment for #20119 (not posted)

> macOS arm64 follow-up with unmodified gems (external bigdecimal gem
> excluded from `-I`), `--timing --jobs=2 --split-parts=32`, 7200 s
> budget per compile:
>
> - At `11fa5ec5c6`: the 4-line `json_schemer` probe **compiles in
>   835.8 s** (analysis 370.9 s; C compile 381.2 s; no refusals) and
>   its binary prints `true`/`false`/`true`/`false`, matching CRuby
>   4.0.10. The `const_set` and `class_eval` codegen refusals seen at
>   `3c05fc64f3` are gone.
> - At `11fa5ec5c6`: `require "mcp"` 1.13.1 **completes analysis**
>   (4006.2 s: fixpoint 3483.2 s / 25 rounds, renarrow 343.3 s, post
>   fixpoint 199.6 s) within the 7200 s budget, so the analysis stall is
>   gone. Codegen then stops with **8 refusals, nothing written**:
>   `Class.new` with non-constant superclass in `prompt.rb:96`,
>   `resource.rb:128`, `resource_template.rb:169`, `tool.rb:130`;
>   unsupported calls `decode`/`unverified_segments` in
>   `server/oauth/jwt_verifier.rb:103,177`; unsupported
>   `warn(uplevel:)` in `protocol_deprecations.rb:44`; and a `def`
>   under a runtime condition in
>   `regexp_parser/expression/methods/match_length.rb:80`.
>   `MCP::Server.new` and the minimal stdio exchange were not reached;
>   `mcp` 1.10.0 was not run (gated on 1.13.1).
> - Regression between `11fa5ec5c6` and origin/master `bc88886874`:
>   the same `json_schemer` probe now fails **C compilation** with
>   `json_schemer/draft202012/vocab/applicator.rb:208: error: assigning
>   to 'sp_RbVal' from incompatible type 'sp_PolyArray *'`. The
>   generated C assigns the fast-path `sp_PolyArray *` result of an
>   inlined `each_with_index` directly to a `sp_RbVal` temp (the fallback
>   arm uses `sp___enum_each_with_index__4` with a boxed receiver). No
>   standalone minimal reproducer yet; small `each_with_index` variants
>   compile at both SHAs. No existing issue found for this error; a new
>   issue seems appropriate.
>
> Peak memory from `/usr/bin/time -l` on the spinel process:
> `json_schemer` 848 MiB max RSS / 2.87 GiB footprint (11fa5ec5c6),
> `mcp` 1.13.1 1.44 GiB max RSS / 6.64 GiB footprint. Logs and commands
> are in ttbc-dev/ruby-mcp,
> `docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/`.

### Draft new issue (for `matz/spinel`; not created)

Title: `json_schemer at master bc88886874: C build fails assigning sp_RbVal from sp_PolyArray * in each_with_index (applicator.rb:208)`

Body draft:

> Compiling the unmodified `json_schemer` 2.5.0 four-line probe
> (`JSONSchemer.schema(...).valid?`) succeeds and runs correctly at
> `11fa5ec5c643f6a521e7ffbd78d4c02d720c1357`, but fails at
> `bc8888687420a793e7c342c9feedb97dcc79d4fa` (macOS arm64, Apple clang
> 21.0.0) with `--timing --jobs=2 --split-parts=32`:
>
> ```
> /private/tmp/mcp-gemhome113/gems/json_schemer-2.5.0/lib/json_schemer/draft202012/vocab/applicator.rb:208: error: assigning to 'sp_RbVal' from incompatible type 'sp_PolyArray *'
> ```
>
> The Ruby line is:
>
> ```ruby
> nested.each_with_index do |nested_result, index|
>   annotation << index if nested_result.valid
> end
> ```
>
> Generated C declares `sp_RbVal _t40`, then the inlined fast arm does
> `_t40 = ({ sp_PolyArray * _t27 = lv___enumrecv_...; ...; _t27; });`
> while the slow arm assigns
> `_t40 = sp___enum_each_with_index__4(sp_box_nullable_obj(...), _t33);`.
> The guard before the `if` is 337 repeated `((void)(recv), 0)` OR
> terms. The fast arm's `sp_PolyArray *` is not boxed before assignment
> to the `sp_RbVal` temporary.
>
> CRuby 4.0.10 on the same probe prints `true`, `false`, `true`,
> `false`. The run takes 550.9 s wall at `bc88886874` vs 835.8 s at
> `11fa5ec5c6` (shared, heavily loaded host). No minimal standalone
> reproducer yet; small `each_with_index` programs with captured
> locals/predicate method compiled at both SHAs. Evidence:
> ttbc-dev/ruby-mcp `docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-20119-2/json_schemer/`.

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
- **Gem homes recreated:** `/tmp/mcp-gemhome113` and
  `/tmp/mcp-gemhome110` were absent at task start (cleaned by the OS
  since the previous run). They were recreated with `gem fetch` +
  `gem install --no-document --local` using the exact pinned versions:
  `mcp` 1.13.1 / 1.10.0, `json_schemer` 2.5.0, `hana` 1.3.7,
  `regexp_parser` 2.14.0, `simpleidn` 0.3.0, `bigdecimal` 4.1.4. All
  seven fetched `.gem` SHA256s match
  [logs/mcp-gem/dependencies.txt](2026-12-27-mcp-gem-spinel-compat/logs/mcp-gem/dependencies.txt)
  exactly; see
  [gem-sha256.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-sha256.txt),
  [gem-install-113.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-install-113.log),
  and [gem-install-110.log](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-install-110.log).
  CRuby resolution confirmed `mcp=1.13.1`, `regexp_parser=2.14.0`, with
  loaded paths under `gems/regexp_parser-2.14.0/lib` and
  `gems/mcp-1.13.1/lib`.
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
| Recreated gem homes match pinned artifacts | same six gems per version, matching SHA256 | all seven `.gem` SHA256s match `dependencies.txt`; installs exited 0 | PASS | [gem-sha256.txt](2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/build/gem-sha256.txt) |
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
   timeout. Compared with the 2026-12-30 `11fa5ec5c6` run (analysis
   4006.2 s, total 4376.8 s, both on heavily loaded hosts), this single
   run is shorter, but host load and commits differ, so it is recorded
   as an observation rather than a proven performance improvement.
   `cg_methods` alone took 592.1 s for 22,701 methods; no C compile or
   link time exists because nothing was written. This is an observation
   only: `#20119` remains open, and no performance improvement is
   claimed from a single run.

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

Compared with `11fa5ec5c6`, the two `jwt_verifier.rb` unsupported-call
refusals and `protocol_deprecations.rb:44` `warn(uplevel:)` are gone,
and the bundled `net/protocol.rb:33` `module_eval` refusal is newly
observed; the `regexp_parser` `match_length.rb:80` refusal persists.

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
  and no environment/dependency-resolution failure (`f`): the recreated
  gem homes match pinned SHA256s and all CRuby stages pass.
- Standalone `regexp_parser` 2.14.0 compiles and runs without refusal
  on this master; the `mcp` graph still reports the guarded-def refusal
  plus the `Class.new` / `module_eval` refusals before C emission and
  server stages can be attempted.
- `mcp` 1.10.0 and Linux x86-64 remain unverified.

### Draft comment for #20863 (not posted)

> macOS arm64 follow-up at master `d30d6d267af4f391bf5014dfa067975008b64cd5`
> (contains `cb3e47c9a5`), unmodified gems (external bigdecimal gem
> excluded from `-I`, `GEM_HOME`/`GEM_PATH`/`BUNDLE_GEMFILE`/`RUBYOPT`
> unset), `--timing --jobs=2 --split-parts=32`, 7200 s budget:
>
> - Standalone `regexp_parser` 2.14.0 **compiles now**: 118.7 s, no
>   refusals; a probe covering parse/scan/lex/expression
>   traversal/MatchLength prints 85 lines identical to CRuby 4.0.10
>   (exit 0 both).
> - In the unmodified `mcp` 1.13.1 dependency graph, `require "mcp"`
>   still hits **6 codegen refusals, nothing written**. One is the same
>   `regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80`
>   diagnostic (`a def under a condition only the run time decides, of
>   a name another method answers...`), so the
>   `Regexp.method_defined?(:match?)` guarded `def` remains unresolved
>   for 2.14.0 in this larger graph. The others are `Class.new` with a
>   non-constant superclass in `mcp/prompt.rb:96`, `resource.rb:128`,
>   `resource_template.rb:169`, `tool.rb:130`, and
>   `module_eval of a String` in Spinel's bundled
>   `packages/net/net/protocol.rb:33`.
> - Analysis took 3430.2 s (total 4081.5 s, within the 7200 s budget;
>   fixpoint 2781.0 s, 25 rounds). This is a single-run observation and
>   does not claim #20119 is resolved or faster. No C/binary was
>   produced, so `MCP::Server.new` and the minimal stdio exchange were
>   not reached; `mcp` 1.10.0 was not re-run.
> - No minimal standalone reproducer was isolated; the refusal requires
>   the `mcp` dependency graph (the same 2.14.0 gem compiles standalone).
>
> Per your request, I've opened a separate issue with the 2.14.0
> refusal message. Logs/commands: ttbc-dev/aot_mcp,
> `docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/`.

### Draft new issue for `matz/spinel` (not created)

Title: `Guarded-def refusal persists in mcp 1.13.1 dependency graph with regexp_parser 2.14.0`

Body draft:

> Tested on macOS arm64 (Apple clang 21.0.0, CRuby 4.0.10), Spinel
> master `d30d6d267af4f391bf5014dfa067975008b64cd5` (contains
> `cb3e47c9a5`), unmodified `mcp` 1.13.1 with `json_schemer` 2.5.0,
> `hana` 1.3.7, `regexp_parser` 2.14.0, `simpleidn` 0.3.0 (external
> bigdecimal gem excluded from `-I`; `GEM_HOME`/`GEM_PATH`/
> `BUNDLE_GEMFILE`/`RUBYOPT` unset), `--timing --jobs=2 --split-parts=32`.
>
> Standalone `regexp_parser` 2.14.0 compiles without refusal on this
> master (118.7 s) and its behavioral probe matches CRuby 4.0.10.
>
> However, compiling `require "mcp"` with the unmodified 1.13.1
> dependency graph still stops at codegen with:
>
> ```
> spinel: .../regexp_parser-2.14.0/lib/regexp_parser/expression/methods/match_length.rb:80: a def under a condition only the run time decides, of a name another method answers (a builtin's, another def's or an accessor's), is not supported: which one answers when the branch did not run is not known at compile time; see docs/limitations.md
> ```
>
> The source is:
>
> ```ruby
> if Regexp.method_defined?(:match?) # ruby >= 2.4
>   def test_regexp
>     @test_regexp ||= /^#{to_re}$/
>   end
> else
>   def test_regexp
>     @test_regexp ||= /^#{to_re}$/.tap { |r| def r.match?(s); !!match(s) end }
>   end
> end
> ```
>
> This is the same refusal seen at `11fa5ec5c6`, still present in the
> `mcp` 1.13.1 graph at current master; the same gem file compiles
> standalone. No minimal standalone reproducer was isolated; the
> reproducer currently requires the larger dependency graph (at least
> loading unmodified `mcp` 1.13.1 with the gem libs above; standalone
> `require "regexp_parser"` with the same probe does not reproduce it).
> The same compile also stops on 4 `Class.new` with non-constant
> superclass refusals (`mcp/prompt.rb:96`, `resource.rb:128`,
> `resource_template.rb:169`, `tool.rb:130`) and `module_eval of a
> String` in bundled `packages/net/net/protocol.rb:33` (6 refusal
> diagnostics total, nothing written; no C emitted, so C compile and
> server stages not reached). Analysis took 3430.2 s (total 4081.5 s
> within a 7200 s budget); this single-run observation does not claim
> performance improvement or #20119 resolution.
>
> Full log and commands:
> ttbc-dev/aot_mcp,
> `docs/results/2026-12-27-mcp-gem-spinel-compat/logs/verify-20863/mcp/require_mcp_113.aot.compile.log`
> and `.../logs/verify-20863/commands.txt`.
