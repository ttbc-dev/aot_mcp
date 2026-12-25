# Third-party provenance

Upstream sources inspected for research live outside this repository;
their exact revisions are recorded in repository pin records and
summarized in the reference implementation notes. Material copied into
this repository, or embedded in distributed native binaries, is recorded
below. Repository-only provenance notes for non-distributed internal
assets are kept outside product archives. The project license is MIT OR
Apache-2.0 for original ruby-mcp code only; the license texts and
attribution are included in product archives (`LICENSE-MIT`,
`LICENSE-APACHE`, `NOTICE`).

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

## Upstream sources (research-only references and embedded runtime)

Research-only rows below were inspected without copying files into this
repository or product archives. The embedded runtime rows (`matz/spinel`,
`mruby/mruby` via Spinel vendoring, and `ruby/json` via Spinel's bundled
`json` package) are compiled/linked into distributed native binaries and
are recorded in detail in the next section.

| Source | Revision recorded in pins | License observed |
| --- | --- | --- |
| `modelcontextprotocol/ruby-sdk` | `87cb94cc67996bfe15186984e58a128848b20f11` (2026-12-12, v1.13.1) | MIT→Apache-2.0 transition; gemspec Apache-2.0; non-spec docs CC-BY-4.0; no files copied into this repository or shipped in product archives |
| `modelcontextprotocol/modelcontextprotocol` (spec + schema) | `f440e1ea5997b8d47a736435652f99ccb7b5eeed` (2026-12-10) | same transition; specifications under their own terms; behavior re-derived from the specification, no spec/schema files copied |
| `modelcontextprotocol/conformance` | `96a6f9478b7f2e125cf0360a213383cf57533893` (2026-11-10) | per-file review required before reuse; no conformance files copied; reuse-vs-rederive decision remains open under #70 |
| `modelcontextprotocol/inspector` (npm `@modelcontextprotocol/inspector` 2.13.0, `registry_integrity`/`registry_shasum` pinned in repository toolchain pins) | harness-only independent real MCP client #2 (issue #63); installed into `.tmp/` by the harness, never copied into or shipped with the product | LICENSE states the same MIT→Apache-2.0 transition as the ruby-sdk; no code is reused in this repository |
| `matz/spinel` | `master-22e95820` → `22e9582018369e9156ac36a2ccf599dede7916c3` (untagged; previously tag `2026.11.29` → `355f03cb`) | MIT, `Copyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)`; embedded runtime notice shipped in `licenses/spinel-MIT.txt` |
| `mruby/mruby` (via Spinel vendoring) | `91c180eb5f21a4274b2eddb2725abe5947d8c2e8`, imported into Spinel at `7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc` | MIT, `Copyright (c) 2010- mruby developers`; notice shipped in `licenses/mruby-MIT.txt` |
| `ruby/json` (via Spinel bundled `json` package) | `v2.18.0` → `1cdd2122d537d93b32d554dd013f607148291ba4` | Ruby License or 2-clause BSDL (at the user's option); `COPYING`, `BSDL` and `LEGAL` shipped under `licenses/`; copyright `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.` |

## Distributed binary embedded components (not copied into this repository)

The packaged native candidate embeds Spinel runtime code and the bundled
`json` package without copying their source into this repository. The
M3-E audit records the exact pinned revision, linked objects/sources and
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
| Spinel bundled `json` package | `https://github.com/ruby/json` @ `1cdd2122d537d93b32d554dd013f607148291ba4` (v2.18.0) | ruby/json `lib/json/common.rb` (`ParserOptions`, loader/options ordering), `lib/json/add/*.rb` → Spinel `packages/json/json.rb`, `packages/json/json/add/*.rb`; original Spinel C core `sp_json.c` follows ruby/json parser/generator behavior and layout rules | `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.`; Ruby License or 2-clause BSDL | `licenses/ruby-json-COPYING.txt`, `licenses/ruby-json-BSDL.txt`, `licenses/ruby-json-LEGAL.txt` | `json/add/*.rb`: 11 files identical, `range.rb`/`regexp.rb`/`struct.rb`/`symbol.rb` modified for Spinel; `json.rb` adapted/reorganized for Spinel; `sp_json.c` original Spinel C implementation (no verbatim upstream C files copied); per-file table below |

### Embedded per-file provenance

mruby-regexp and derived runtime files (`matz/spinel` pinned `22e95820`):

| Spinel file | Upstream origin | Modifications / notes |
| --- | --- | --- |
| `lib/regexp/re_compile.c` | mruby-regexp `re_compile.c` | Spinel-local adaptations/optimizations preserved; header says `See Copyright Notice in mruby.h` |
| `lib/regexp/re_exec.c` | mruby-regexp `re_exec.c` | Spinel-local adaptations preserved |
| `lib/regexp/re_utf8.c` | mruby-regexp UTF-8 readers | Spinel-local adaptations |
| `lib/regexp/unicase.c`, `lib/regexp/unicase.h` | mruby case tables | Spinel-local adaptations |
| `lib/regexp/re_internal.h`, `re_ctype.h`, `re_cased.h`, `re_script.h`, `re_prop.h` | mruby-regexp headers/tables | generated/imported mruby tables; Spinel-local packing |
| `lib/regexp/re_spinel.c`, `re_spinel.h`, `re_spinel_utf8.inc`, `shim/**` | Spinel adaptation layer | original Spinel shim around mruby-regexp API, derived from mruby headers (Spinel MIT notice) |
| `lib/sp_bigint.c`, `lib/sp_bigint.h`, `lib/mruby_bigint.inc`, `lib/mruby_shim.h` | mruby bigint (`mruby/bigint.c` and headers) | Spinel wrapper/adaptations (Burnikel-Ziegler division, temp alloc, RangeError routing, etc.) |
| `lib/sp_dtoa.c`, `lib/mruby_dtoa.inc` | mruby `fp_uscale.c` (Russ Cox) | mruby.h dependency replaced with Spinel types; entry points renamed; shortest-round-trip helper added |
| `lib/sp_str_cold.c` | mruby packed Unicode tables | Spinel LRU cache/BSS checkpoint decoding |

Bundled `json` package (`packages/json/...`):

| Spinel file | ruby/json v2.18.0 origin | Status / modifications |
| --- | --- | --- |
| `packages/json/json.rb` | `lib/json/common.rb` (`ParserOptions`, option/loader ordering), `lib/json/generic_object.rb` / `lib/json/common.rb` (Coder/State/parse options), plus original Spinel binding | Adapted/rewritten for Spinel's typed runtime: `native_func` binding, `Loader` class replacing `ParserOptions.prepare` closures, original C-backed parser/generator paths; comments retain ruby/json behavior references |
| `json/add/bigdecimal.rb`, `complex.rb`, `core.rb`, `date.rb`, `date_time.rb`, `exception.rb`, `ostruct.rb`, `rational.rb`, `set.rb`, `string.rb`, `time.rb` | corresponding `lib/json/add/*.rb` files | identical copies (11 files) |
| `json/add/range.rb` | `lib/json/add/range.rb` | Spinel-local change: `Range.new` by name instead of `new(*args)` |
| `json/add/regexp.rb` | `lib/json/add/regexp.rb` | Spinel-local change: `Regexp.new` by name |
| `json/add/struct.rb` | `lib/json/add/struct.rb` | Spinel-local change: added `__json_create_for` helper |
| `json/add/symbol.rb` | `lib/json/add/symbol.rb` | Spinel-local change: no `super` into core Symbol#to_json; strict-state handling rewritten |
| `sp_json.c` | Original Spinel C core; behavior follows ruby/json 2.18.0 parser/generator layout rules | Spinel-authored C implementation; no verbatim upstream C files copied; ruby/json license/notice included for adapted behavior/layout |
| `sp_json.h`, `DESIGN.md`, `test/**` | Spinel-authored | original Spinel package files |

No upstream ruby/json vendor C files (`fpconv`, `jeaiii-ltoa`, `ryu`)
are embedded; the ruby/json `LEGAL` file is still shipped for
completeness.

Build-only / harness dependencies are not embedded or distributed:
Spinel compiler (`bin/spinel`), libprism 1.9.0, RBS 4.0.1, CRuby build
host, OpenSSL/libffi probes, pinned ruby-sdk + json_schemer, MCP
Inspector 2.13.0, and build/verification tools.

## Copied material (repository-only provenance)

TTBC-internal spike-derived assets are private TTBC work with no license
file. Internal reuse is permitted only in this private repository per the
maintainer's recorded #69 decision; they are excluded from the project
MIT OR Apache-2.0 grant and are not distributed in product archives.
Repository-only per-file source repositories, commits, local paths, and
modifications are recorded in repository-only provenance documentation
outside product archives; sanitization/re-derivation/removal or explicit
licensing before public visibility remains #70/#73.

No third-party code, tests or fixtures beyond the embedded components
above were copied into this repository.
