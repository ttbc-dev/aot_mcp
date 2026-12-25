# Third-party provenance

Upstream sources inspected for research live outside this repository;
their exact revisions are recorded in
[docs/pins/toolchain.json](docs/pins/toolchain.json) and summarized in
[docs/reference-implementation.md](docs/reference-implementation.md).
Material copied into this repository, or embedded in distributed native
binaries, is recorded below or in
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
| mruby-regexp engine + Unicode tables | `https://github.com/mruby/mruby` @ `91c180eb5f21a4274b2eddb2725abe5947d8c2e8` (Spinel sync `7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc`) | mruby `mrbgems/mruby-regexp` and case tables → Spinel `lib/regexp/**` (excluding Spinel shim files listed below) | `Copyright (c) 2010- mruby developers`, MIT | `licenses/mruby-MIT.txt` | Spinel-local adaptations and optimizations preserved; headers reference `mruby.h` notice now shipped |
| Spinel regexp adaptation shim | `https://github.com/matz/spinel` @ `22e9582018369e9156ac36a2ccf599dede7916c3` | Spinel `lib/regexp/re_spinel.c`, `re_spinel.h`, `re_spinel_utf8.inc`, `lib/regexp/shim/**` | `Copyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)`, MIT | `licenses/spinel-MIT.txt` | original Spinel adaptation layer around mruby-regexp API, derived from mruby headers |
| mruby-bigint | same mruby revision | mruby bigint sources/headers → Spinel `lib/sp_bigint.c`, `lib/sp_bigint.h`, `lib/mruby_bigint.inc`, `lib/mruby_shim.h` | same MIT | `licenses/mruby-MIT.txt` | Spinel wrapper: Burnikel-Ziegler division, temp alloc, RangeError routing, shim |
| mruby `fp_uscale`-derived float conversion | same mruby revision | mruby `fp_uscale.c` (Russ Cox) → Spinel `lib/sp_dtoa.c`, `lib/mruby_dtoa.inc` | same MIT (Russ Cox algorithm via mruby) | `licenses/mruby-MIT.txt` | mruby.h replaced by Spinel types, entry points renamed, shortest-round-trip helper added |
| mruby packed Unicode table decoding | same mruby revision | Spinel `lib/sp_str_cold.c` table decode | same MIT | `licenses/mruby-MIT.txt` | Spinel LRU cache/BSS checkpoint decoding |
| Spinel bundled `json` package | `https://github.com/ruby/json` @ `1cdd2122d537d93b32d554dd013f607148291ba4` (v2.18.0) | ruby/json `lib/json/common.rb` (`ParserOptions`, loader/options ordering), `lib/json/add/*.rb` → Spinel `packages/json/json.rb`, `packages/json/json/add/*.rb`; original Spinel C core `sp_json.c` follows ruby/json parser/generator behavior and layout rules | `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.`; Ruby License or 2-clause BSDL | `licenses/ruby-json-COPYING.txt`, `licenses/ruby-json-BSDL.txt`, `licenses/ruby-json-LEGAL.txt` | `json/add/*.rb`: 11 files identical, `range.rb`/`regexp.rb`/`struct.rb`/`symbol.rb` modified for Spinel; `json.rb` adapted/reorganized for Spinel; `sp_json.c` original Spinel C implementation (no verbatim upstream C files copied); per-file table in `docs/provenance-audit.md` |

Build-only / harness dependencies are not embedded or distributed:
Spinel compiler (`bin/spinel`), libprism 1.9.0, RBS 4.0.1, CRuby build
host, OpenSSL/libffi probes, pinned ruby-sdk + json_schemer, MCP
Inspector 2.13.0, and build/verification tools.

## Copied material (repository-only provenance)

TTBC-internal spike-derived assets are private TTBC work with no license
file. Internal reuse is permitted only in this private repository per the
maintainer's recorded #69 decision and
[docs/licensing.md](docs/licensing.md); they are excluded from the
project MIT OR Apache-2.0 grant and are not distributed in product archives.
Repository-only per-file source repositories, commits, local paths, and
modifications are recorded in
[docs/provenance-audit.md](docs/provenance-audit.md) section 2;
sanitization/re-derivation/removal or explicit licensing before public
visibility remains #70/#73.

No third-party code, tests or fixtures beyond the embedded components
above were copied into this repository.
