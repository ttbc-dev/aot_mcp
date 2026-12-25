# Third-party provenance

Upstream sources inspected for research live outside this repository;
their exact revisions are recorded in
[docs/pins/toolchain.json](docs/pins/toolchain.json) and summarized in
[docs/reference-implementation.md](docs/reference-implementation.md).
Material copied into this repository, or embedded in distributed native
binaries, is recorded below and in
[docs/provenance-audit.md](docs/provenance-audit.md). The project license
is MIT OR Apache-2.0 for original ruby-mcp code only; see
[docs/licensing.md](docs/licensing.md) and
[docs/decisions/0007-project-license-and-redistribution.md](docs/decisions/0007-project-license-and-redistribution.md).

Before any third-party material is copied in, record for each item:

- upstream URL and full commit SHA
- source paths and local paths
- original copyright holders and applicable license(s), with evidence
- NOTICE obligations and redistribution conditions
- every modification made

Include the actual required license/notice files in the repository.
Keep original-code licensing distinct from third-party licensing. Exact
third-party license texts are shipped under `licenses/` and included in
product distribution archives.

## Currently known candidate sources (research only — nothing copied)

| Source | Revision recorded in pins | License observed |
| --- | --- | --- |
| `modelcontextprotocol/ruby-sdk` | `87cb94cc67996bfe15186984e58a128848b20f11` (2026-12-12, v1.13.1) | MIT→Apache-2.0 transition; gemspec Apache-2.0; non-spec docs CC-BY-4.0; no files copied into this repository or shipped in product archives |
| `modelcontextprotocol/modelcontextprotocol` (spec + schema) | `f440e1ea5997b8d47a736435652f99ccb7b5eeed` (2026-12-10) | same transition; specifications under their own terms; behavior re-derived from the specification, no spec/schema files copied |
| `modelcontextprotocol/conformance` | `96a6f9478b7f2e125cf0360a213383cf57533893` (2026-11-10) | per-file review required before reuse; no conformance files copied; reuse-vs-rederive decision remains open under #70 |
| `modelcontextprotocol/inspector` (npm `@modelcontextprotocol/inspector` 2.13.0, `registry_integrity`/`registry_shasum` pinned in `docs/pins/toolchain.json`) | harness-only independent real MCP client #2 (issue #63); installed into `.tmp/` by the harness, never copied into or shipped with the product | LICENSE states the same MIT→Apache-2.0 transition as the ruby-sdk; no code is reused in this repository |
| `matz/spinel` | `master-22e95820` → `22e9582018369e9156ac36a2ccf599dede7916c3` (untagged; previously tag `2026.11.29` → `355f03cb`) | MIT, `Copyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)`; embedded runtime notice shipped in `licenses/spinel-MIT.txt` |
| `mruby/mruby` (via Spinel vendoring) | `91c180eb5f21a4274b2eddb2725abe5947d8c2e8`, imported into Spinel at `7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc` | MIT, `Copyright (c) 2010- mruby developers`; notice shipped in `licenses/mruby-MIT.txt` |
| `ruby/json` (via Spinel bundled `json` package) | `v2.18.0` → `1cdd2122d537d93b32d554dd013f607148291ba4` | Ruby License or 2-clause BSDL (at the user's option); `COPYING`, `BSDL` and `LEGAL` shipped under `licenses/`; copyright `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.` |

## Distributed binary embedded components (not copied into this repository)

The packaged native candidate embeds Spinel runtime code and the bundled
`json` package without copying their source into this repository. The
M3-E audit ([docs/embedded-component-inventory.md](docs/embedded-component-inventory.md))
records the exact pinned revision, linked objects/sources and
build/link evidence. Issue #69 resolves the recorded mruby-notice and
bundled-`json` provenance obligations by shipping the exact upstream
license texts and the per-file provenance below; `tools/notice_inventory.rb`
and the archive inspect gate enforce their inclusion.

| Component | Upstream URL + full SHA | Upstream paths → embedded location | Original copyright / license | Notice text | Modifications |
| --- | --- | --- | --- | --- | --- |
| Spinel runtime core + builtins | `https://github.com/matz/spinel` @ `22e9582018369e9156ac36a2ccf599dede7916c3` | `lib/sp_*.c` → `libspinel_rt.a`; `builtins/enumerable.rb` → generated C | `Copyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)`, MIT | `licenses/spinel-MIT.txt` | none to upstream runtime; Spinel build configuration applies |
| mruby-regexp engine + Unicode tables | `https://github.com/mruby/mruby` @ `91c180eb5f21a4274b2eddb2725abe5947d8c2e8` (Spinel sync `7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc`) | mruby `mrbgems/mruby-regexp` and case tables → Spinel `lib/regexp/**` | `Copyright (c) 2010- mruby developers`, MIT | `licenses/mruby-MIT.txt` | Spinel-local adaptations and optimizations preserved; headers reference `mruby.h` notice now shipped |
| mruby-bigint | same mruby revision | mruby bigint sources/headers → Spinel `lib/sp_bigint.c`, `lib/sp_bigint.h`, `lib/mruby_bigint.inc`, `lib/mruby_shim.h` | same MIT | `licenses/mruby-MIT.txt` | Spinel wrapper: Burnikel-Ziegler division, temp alloc, RangeError routing, shim |
| mruby `fp_uscale`-derived float conversion | same mruby revision | mruby `fp_uscale.c` (Russ Cox) → Spinel `lib/sp_dtoa.c`, `lib/mruby_dtoa.inc` | same MIT (Russ Cox algorithm via mruby) | `licenses/mruby-MIT.txt` | mruby.h replaced by Spinel types, entry points renamed, shortest-round-trip helper added |
| mruby packed Unicode table decoding | same mruby revision | Spinel `lib/sp_str_cold.c` table decode | same MIT | `licenses/mruby-MIT.txt` | Spinel LRU cache/BSS checkpoint decoding |
| Spinel bundled `json` package | `https://github.com/ruby/json` @ `1cdd2122d537d93b32d554dd013f607148291ba4` (v2.18.0) | ruby/json `lib/json/common.rb` (`ParserOptions`, loader/options ordering), `lib/json/add/*.rb` → Spinel `packages/json/json.rb`, `packages/json/json/add/*.rb`; original Spinel C core `sp_json.c` follows ruby/json parser/generator behavior and layout rules | `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.`; Ruby License or 2-clause BSDL | `licenses/ruby-json-COPYING.txt`, `licenses/ruby-json-BSDL.txt`, `licenses/ruby-json-LEGAL.txt` | `json/add/*.rb`: 11 files identical, `range.rb`/`regexp.rb`/`struct.rb`/`symbol.rb` modified for Spinel; `json.rb` adapted/reorganized for Spinel; `sp_json.c` original Spinel C implementation (no verbatim upstream C files copied); per-file table in `docs/provenance-audit.md` |

Build-only / harness dependencies are not embedded or distributed:
Spinel compiler (`bin/spinel`), libprism 1.9.0, RBS 4.0.1, CRuby build
host, OpenSSL/libffi probes, pinned ruby-sdk + json_schemer, MCP
Inspector 2.13.0, and build/verification tools.

## Copied material

TTBC-internal spike assets (private TTBC work, no license file — internal
reuse only in this private repository per the maintainer's recorded #69
decision and [docs/licensing.md](docs/licensing.md); excluded from the
project MIT OR Apache-2.0 grant and not distributed in product archives;
sanitization/re-derivation/removal or explicit licensing before public
visibility remains #70/#73):

| Item | Source | Local path | Modifications |
| --- | --- | --- | --- |
| R01 `Set#select` dispatch repro set (4 files) | `shimpeiws/spike-spinel-devflow-r01-verify` @ `8b8de6e65ed7201f5aa80ace2499b0e86dd0bcf8`, `docs/results/2026-11-30-r01-set-select-investigation/repro/` | `experiments/toolchain/set_select_dispatch_fail.rb`, `set_select_dispatch_include_fail.rb`, `set_select_dispatch_ordered_pass.rb`, `set_select_via_implicit_caller.rb` | Provenance header comment added; program text verbatim |
| I02 stored-block + ensure repro (1 file) | `shimpeiws/spike-spinel-devflow` @ `0b14801fc33f953a1f5064186b4bf8d5e94d7939`, `probes/spinel_semantics/triage/stored_block_ensure.rb` | `experiments/toolchain/stored_block_ensure.rb` | Provenance header comment added; program text verbatim |
| Dist-name script (M0 slice) | `shimpeiws/spike-spinel-devflow` @ `0b14801fc33f953a1f5064186b4bf8d5e94d7939`, `tools/dist_name.sh` | `tools/slice_dist_name.sh` | Re-derived: artifact name `mcp-slice-server`, version read from the slice's `SERVER_VERSION` constant (the source read `spin.toml`). Moved to `slice_dist_name.sh` when the product distribution took `dist_name.sh` (issue #61) |
| Dist-name script (product) | same spike checkout, `tools/dist_name.sh` (pattern) | `tools/dist_name.sh` | Re-derived for the M3 product artifact: `mcp-example-server-<RubyMCP::VERSION>-<os>-<arch>.tar.gz`, version read from `lib/ruby_mcp/version.rb` (issue #61) |
| Packaging script (M0 slice) | same spike checkout, `tools/package.sh` | `tools/package_slice.sh` | Re-derived: compiles `experiments/vertical-slice/mcp_slice_server.rb`, bundles `examples/session.jsonl`, README text rewritten; default toolchain is the pinned `$HOME/.local/spinel-<ref>` resolved by `tools/spinel_pin.sh`. Moved to `package_slice.sh` (issue #61) |
| Packaging script (product) | same spike checkout, `tools/package.sh` (pattern: pinned-Spinel compile, staging, atomic tar) | `tools/package.sh` | Re-derived for the M3 product artifact (issue #61): compiles `examples/stdio_server.rb` + `lib/**`, stages source/session/README/legal notices/build manifest, adds dirty-tree / compiler-identity / ABI / safe-member gates and stale-artifact invalidation; #69 copies reviewed repository license/notice files instead of inline notice text |
| Package inspector | same spike checkout, `tools/inspect_package.sh` | `tools/inspect_package.sh` | Whitelist entries re-derived: M0 slice layout (`--slice`) and M3 product layout (default) + host ABI gate (issue #61); dependency gate and layout resolver structure kept; #69 requires and validates legal/notice files in product archives |
| Clean-runtime smoke (M0 slice) | same spike checkout, `tools/clean_runtime_smoke.sh` | `tools/clean_runtime_smoke.sh` | `env -i` precondition and stripped-PATH pattern kept; assertions re-derived — MCP session wire replies instead of the spike's CLI fingerprint |
| Clean-runtime smoke (product) | same spike checkout, `tools/clean_runtime_smoke.sh` (pattern) | `tools/product_clean_smoke.sh` | Adapted (issue #61): env -i + empty PATH + throwaway HOME, cwd outside checkout, product oracle (`verify_session.rb --profile product`), bounded-wait watchdog |
| Measurement harness | same spike checkout, `tools/measure.py` | `tools/measure.py` | wait4/RSS/sha256/atomic-report machinery kept; workloads re-derived for the stdio server (stdin-file driven), repo-relative path recording added; M3-F (issue #65) adapted the default product profile to the exact extracted `mcp-example-server` candidate with semantic validation, hard deadlines, explicit RSS units and p95/raw samples, preserving the legacy `--profile slice` path separately |

No third-party code, tests or fixtures beyond the embedded components
above were copied into this repository.
