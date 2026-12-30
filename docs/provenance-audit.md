# Provenance audit (M4-C, issue #69)

Audited 2026-12-24 against the maintainer decisions recorded in issue
#67/#69 and the pins in [pins/toolchain.json](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/pins/toolchain.json). This
document records the per-file audit of material in the repository and in
distributed native binaries, separates original ruby-mcp work from
third-party obligations, and is checked by `tools/notice_inventory.rb`.

## Method

- Inventory every tracked file (`git ls-files`) and classify it as
  original TTBC work, private-TTBC-spike-derived work, or third-party
  material.
- For candidate copied/derived files, compare against the pinned
  upstream revisions and record exact paths, modifications and governing
  license. Embedded Spinel/mruby/json material is not copied into this
  repository; it is compiled/linked into the native candidate by the
  pinned Spinel toolchain and inventoried from the exact build/link
  evidence in [embedded-component-inventory.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/embedded-component-inventory.md).
- Verify upstream license texts are copied byte-for-byte and record
  their SHA256 digests below.
- Confirm reference-only sources (MCP specification/schema, Ruby SDK,
  conformance suite, Inspector, harness gems) were not copied into the
  product. ADR 0001 records the independent-implementation decision; the
  audit found no copied SDK/spec/conformance files or third-party
  copyright headers in `lib/**` or `examples/**`.

## 1. Original project work

Unless listed in section 3 (embedded third-party components are not
copied into this repository), the verbatim upstream license texts under
`licenses/` (third-party material reproduced for notice compliance; see
sections 3 and 4 — these are not project-licensed work), or the
adopted project license texts `LICENSE-MIT` and `LICENSE-APACHE` (standard
license texts; `LICENSE-APACHE` is the unmodified Apache License 2.0
text retaining its standard placeholder copyright and is not original
TTBC-authored work), every tracked file in this repository is
TTBC-owned work licensed under **MIT OR Apache-2.0** (Copyright (c)
2026 TTBC), including:

- `lib/**`, `examples/**` (independent MCP 2025-11-25 stdio tools
  implementation; no SDK/spec files copied);
- `test/**`, `probes/**`, `experiments/**` including the TTBC-owned
  spike-derived files listed in section 2;
- `tools/**` including the TTBC-owned spike-derived files listed in
  section 2;
- `docs/**`, `.github/workflows/**`, `Makefile`, `Gemfile`, `.ruby-version`,
  `AGENTS.md`, `CONTRIBUTING.md`, `README.md`, `README.dist.txt`, `NOTICE`,
  `THIRD_PARTY.md`, and `docs/provenance-audit.md` (project docs and
  notice/provenance records; adopted license texts and `licenses/` are
  excluded above).

Reference-only upstream sources inspected for behavior (never copied):
`modelcontextprotocol/ruby-sdk` @ `87cb94cc67996bfe15186984e58a128848b20f11`,
`modelcontextprotocol/modelcontextprotocol` @ `f440e1ea5997b8d47a736435652f99ccb7b5eeed`,
`modelcontextprotocol/conformance` @ `96a6f9478b7f2e125cf0360a213383cf57533893`,
`@modelcontextprotocol/inspector` 2.13.0, and harness gems
(`json_schemer`, `hana`, `regexp_parser`, `simpleidn`, `bigdecimal`).
No files from these sources were copied into the repository or shipped
in product archives; the MCP spec/SDK license-transition per-file rules
are therefore not triggered.

## 2. TTBC-owned spike-derived files (dual-licensed project material)

Source: TTBC-private spike repositories listed below (no separate
license file; TTBC-owned work). The maintainer decision recorded in
issue #98 approves licensing the 13 tracked files below under the
project's **MIT OR Apache-2.0** dual license (Copyright (c) 2026 TTBC).
Original authorship, source provenance and modification history are
preserved. The earlier repository-only reuse restriction is removed;
these files are project-licensed TTBC-owned material, not third-party
material. Every file below was re-derived or ported deliberately; this
repository-only provenance (not staged in product archives) is
summarized in [THIRD_PARTY.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/THIRD_PARTY.md):

| Local path | Source | Modifications |
| --- | --- | --- |
| `experiments/toolchain/set_select_dispatch_fail.rb` | `shimpeiws/spike-spinel-devflow-r01-verify` @ `8b8de6e65ed7201f5aa80ace2499b0e86dd0bcf8` | provenance header added; program verbatim |
| `experiments/toolchain/set_select_dispatch_include_fail.rb` | same | same |
| `experiments/toolchain/set_select_dispatch_ordered_pass.rb` | same | same |
| `experiments/toolchain/set_select_via_implicit_caller.rb` | same | same |
| `experiments/toolchain/stored_block_ensure.rb` | `shimpeiws/spike-spinel-devflow` @ `0b14801fc33f953a1f5064186b4bf8d5e94d7939` | provenance header added; program verbatim |
| `tools/slice_dist_name.sh` | same, `tools/dist_name.sh` | re-derived artifact name/version source |
| `tools/dist_name.sh` | same, `tools/dist_name.sh` pattern | re-derived for product artifact |
| `tools/package_slice.sh` | same, `tools/package.sh` | re-derived for M0 slice |
| `tools/package.sh` | same, `tools/package.sh` pattern | re-derived for M3 product; notice staging now copies reviewed repository legal files |
| `tools/inspect_package.sh` | same, `tools/inspect_package.sh` | whitelist/layout/host-ABI gates re-derived; notice inventory gate added (#69) |
| `tools/clean_runtime_smoke.sh` | same, `tools/clean_runtime_smoke.sh` | assertions re-derived for MCP wire replies |
| `tools/product_clean_smoke.sh` | same, `tools/clean_runtime_smoke.sh` pattern | adapted for product oracle (#61) |
| `tools/measure.py` | same, `tools/measure.py` | measurement machinery kept; workloads re-derived (#61/#65) |

All other `tools/**` and `experiments/**` files are original TTBC work.

## 3. Embedded third-party components in distributed native binaries

These components are not copied into this repository; the pinned Spinel
toolchain compiles/links them into the native example binary. Full
build/link evidence is in [embedded-component-inventory.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/embedded-component-inventory.md).
Exact upstream license texts are shipped in `licenses/`.

### 3.1 Spinel runtime core and builtins

- Upstream: `https://github.com/matz/spinel` @
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`).
- Embedded: `libspinel_rt.a` (`sp_*.c` objects), `builtins/enumerable.rb`
  compiled into generated C.
- License: MIT, `Copyright (c) 2024- Yukihiro Matsumoto (matz@ruby.or.jp)`.
- Notice text: `licenses/spinel-MIT.txt` (SHA256
  `a5584a3689ec35004d1f33c8bc13d0495c36541bb42acae922532c3841b59f86`,
  exact copy of the pinned `LICENSE`).
- Modifications: none to the upstream runtime; Spinel's own build
  configuration applies (`SP_INT_OVERFLOW_MODE_RAISE`, `-O2`, `-lm`).

### 3.2 mruby-derived runtime portions

- Upstream: `https://github.com/mruby/mruby` @
  `91c180eb5f21a4274b2eddb2725abe5947d8c2e8`, imported into Spinel at
  `matz/spinel` commit
  `7c4cc2a5f554f2b7f9d39458bc77b5754e59e8fc` ("Sync vendored mruby
  bigint, regexp, and dtoa up to mruby 91c180eb5").
- License: MIT, `Copyright (c) 2010- mruby developers`.
- Notice text: `licenses/mruby-MIT.txt` (SHA256
  `07dc3c033f3f0ee600f76ac52211a04cbb67e722f8da44767687e86151586170`,
  exact copy of mruby `LICENSE` at `91c180eb5f21…`).
- Embedded files and provenance:

| Spinel file (pinned `22e95820`) | Upstream origin | Modifications / notes |
| --- | --- | --- |
| `lib/regexp/re_compile.c` | mruby-regexp `re_compile.c` | Spinel-local adaptations/optimizations preserved by Spinel; header says `See Copyright Notice in mruby.h` |
| `lib/regexp/re_exec.c` | mruby-regexp `re_exec.c` | Spinel-local adaptations preserved |
| `lib/regexp/re_utf8.c` | mruby-regexp UTF-8 readers | Spinel-local adaptations |
| `lib/regexp/unicase.c`, `lib/regexp/unicase.h` | mruby case tables | Spinel-local adaptations |
| `lib/regexp/re_internal.h`, `re_ctype.h`, `re_cased.h`, `re_script.h`, `re_prop.h` | mruby-regexp headers/tables | generated/imported mruby tables; Spinel-local packing |
| `lib/regexp/re_spinel.c`, `re_spinel.h`, `re_spinel_utf8.inc`, `shim/**` | Spinel adaptation layer | original Spinel shim around mruby-regexp API, derived from mruby headers |
| `lib/sp_bigint.c`, `lib/sp_bigint.h`, `lib/mruby_bigint.inc`, `lib/mruby_shim.h` | mruby bigint (`mruby/bigint.c` and headers) | Spinel wrapper/adaptations (Burnikel-Ziegler division, temp alloc, RangeError routing, etc.) |
| `lib/sp_dtoa.c`, `lib/mruby_dtoa.inc` | mruby `fp_uscale.c` (Russ Cox) | mruby.h dependency replaced with Spinel types; entry points renamed; shortest-round-trip helper added |
| `lib/sp_str_cold.c` (table decoding) | mruby packed Unicode tables | Spinel LRU cache/BSS checkpoint decoding |

The upstream pinned Spinel tree omits `mruby.h`'s copyright text; this
repository resolves that notice obligation by shipping the exact mruby
`LICENSE` text in source and every archive and recording the per-file
provenance in this repository-only audit (summarized in the distributed
`THIRD_PARTY.md` and `NOTICE`).

### 3.3 Bundled `json` package (ruby/json-derived)

- Upstream: `https://github.com/ruby/json` @
  `1cdd2122d537d93b32d554dd013f607148291ba4` (v2.18.0).
- Upstream license: Ruby License or 2-clause BSDL (at the user's
  option), `COPYING`, `BSDL`, `LEGAL`; copyright
  `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.`
- Shipped texts: `licenses/ruby-json-COPYING.txt` (SHA256
  `f5eb1b2956d5f7a67b2e5722a3749bc2fe86f9c580f2e3f5a08519cf073b5864`),
  `licenses/ruby-json-BSDL.txt` (SHA256
  `36a9a6e7347214bbba599a412617204e65bff065dcbe5c46f5cb454c80de9eb0`),
  `licenses/ruby-json-LEGAL.txt` (SHA256
  `e888ee7fedf28a18fa722ab3fb698c4fe722b92fcbfe3d21fb338446c8edfcc7`).
- Per-file provenance:

| Spinel file (`packages/json/...`) | ruby/json v2.18.0 origin | Status / modifications |
| --- | --- | --- |
| `packages/json/json.rb` | `lib/json/common.rb` (`ParserOptions`, option/loader ordering), `lib/json/generic_object.rb` / `lib/json/common.rb` (Coder/State/parse options), plus original Spinel binding | Adapted/rewritten for Spinel's typed runtime: `native_func` binding, `Loader` class replacing `ParserOptions.prepare` closures, original C-backed parser/generator paths; comments retain ruby/json behavior references |
| `json/add/bigdecimal.rb` | `lib/json/add/bigdecimal.rb` | identical copy |
| `json/add/complex.rb` | `lib/json/add/complex.rb` | identical copy |
| `json/add/core.rb` | `lib/json/add/core.rb` | identical copy |
| `json/add/date.rb` | `lib/json/add/date.rb` | identical copy |
| `json/add/date_time.rb` | `lib/json/add/date_time.rb` | identical copy |
| `json/add/exception.rb` | `lib/json/add/exception.rb` | identical copy |
| `json/add/ostruct.rb` | `lib/json/add/ostruct.rb` | identical copy |
| `json/add/rational.rb` | `lib/json/add/rational.rb` | identical copy |
| `json/add/set.rb` | `lib/json/add/set.rb` | identical copy |
| `json/add/string.rb` | `lib/json/add/string.rb` | identical copy |
| `json/add/time.rb` | `lib/json/add/time.rb` | identical copy |
| `json/add/range.rb` | `lib/json/add/range.rb` | Spinel-local change: `Range.new` by name instead of `new(*args)` |
| `json/add/regexp.rb` | `lib/json/add/regexp.rb` | Spinel-local change: `Regexp.new` by name |
| `json/add/struct.rb` | `lib/json/add/struct.rb` | Spinel-local change: added `__json_create_for` helper |
| `json/add/symbol.rb` | `lib/json/add/symbol.rb` | Spinel-local change: no `super` into core Symbol#to_json; strict-state handling rewritten |
| `sp_json.c` | Original Spinel C core; behavior follows ruby/json 2.18.0 `ext/json/ext/parser/parser.c` and `ext/json/ext/generator/generator.c` layout rules | Spinel-authored C implementation; no verbatim upstream C files copied; ruby/json license/notice included for adapted behavior/layout |
| `sp_json.h`, `DESIGN.md`, `test/**` | Spinel-authored | original Spinel package files |

No upstream ruby/json vendor C files (`fpconv`, `jeaiii-ltoa`, `ryu`)
are embedded; the ruby/json `LEGAL` file is still shipped for
completeness.

## 4. Notice inclusion matrix

| Material | Repository | Source/native archive | Verified by |
| --- | --- | --- | --- |
| Project license | `LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE`, `README.md` (either-license wording) | `LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE` staged; reviewed `README.dist.txt` staged as `README.txt` states MIT OR Apache-2.0 and either license at the user's option | `tools/notice_inventory.rb` source/package modes (required `README.dist.txt`/`README.txt` pinned digest + markers + forbidden text); `inspect_package.sh` |
| Spinel MIT | `licenses/spinel-MIT.txt`, `NOTICE` | `licenses/spinel-MIT.txt`, `NOTICE` | exact SHA256 check; archive gate |
| mruby MIT | `licenses/mruby-MIT.txt`, `NOTICE` | `licenses/mruby-MIT.txt`, `NOTICE` | exact SHA256 check; archive gate |
| ruby/json Ruby/BSD-2 | `licenses/ruby-json-COPYING.txt`, `licenses/ruby-json-BSDL.txt`, `licenses/ruby-json-LEGAL.txt`, `NOTICE` | same files staged | exact SHA256 check; archive gate |
| Per-file provenance | `THIRD_PARTY.md` (distributed components + per-file tables), `docs/provenance-audit.md` (repository-only details) | `THIRD_PARTY.md`, sanitized without private references | exact SHA256 digest + private-reference check; archive gate |

## 5. Rights conclusion

- Original ruby-mcp code: MIT OR Apache-2.0, Copyright (c) 2026 TTBC.
- Spinel runtime/builtins: MIT, notice shipped.
- mruby-derived files: MIT, exact notice shipped; per-file provenance
  recorded.
- Bundled `json` package: Ruby License / 2-clause BSDL, exact texts
  shipped; per-file provenance recorded.
- TTBC-owned spike-derived files (13 tracked files, section 2):
  licensed under the project **MIT OR Apache-2.0** dual license
  (Copyright (c) 2026 TTBC) per the maintainer decision in issue #98;
  original authorship, source provenance and modification history are
  recorded; not third-party material.
- Unknown or conflicting rights: none identified in audited scope.

Remaining non-license item: build-host absolute path metadata strings in
compiled binary method/backtrace metadata (not runtime file access) are
accepted as non-sensitive static metadata under issue #98; the final
candidate rebuild/recheck remains #73 work. They are not a license/notice
blocker.
