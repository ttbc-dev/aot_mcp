# Licensing

Recorded 2026-12-13; updated 2026-12-24 to record the maintainer policy
decisions from issue #67/#69 and the #69 implementation/evidence; updated
2026-12-29 to record the #98 maintainer decision licensing the 13
TTBC-owned spike-derived files under the project dual license.
Embedded third-party components and pinned research/reference sources
below are at the revisions recorded in
[pins/toolchain.json](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/pins/toolchain.json). Harness-only gems without an
individual pin (hana, regexp_parser, simpleidn, bigdecimal) and the
internal TTBC convention row are not product dependencies; any harness
gem or vendored source is re-verified at its exact version before reuse
(json_schemer resolves the pinned SDK harness version). Copied or
derived material and TTBC-owned spike-derived files are recorded in
[THIRD_PARTY.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/THIRD_PARTY.md) and
[docs/provenance-audit.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/provenance-audit.md).

## Adopted project license

**MIT OR Apache-2.0 (dual; either license at the user's option)** for
all original ruby-mcp code and the 13 TTBC-owned spike-derived files
listed in provenance section 2 (maintainer decision in issue #98).

- Copyright notice: `Copyright (c) 2026 TTBC`.
- License files: [LICENSE-MIT](https://github.com/ttbc-dev/ruby-mcp/blob/main/LICENSE-MIT),
  [LICENSE-APACHE](https://github.com/ttbc-dev/ruby-mcp/blob/main/LICENSE-APACHE).
- Decision record:
  [ADR 0007](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/decisions/0007-project-license-and-redistribution.md) and
  [m4-release-contract.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/m4-release-contract.md) §1.
- README states "MIT OR Apache-2.0" explicitly as either license at the
  user's option; contributions are inbound under the same dual license
  (see [CONTRIBUTING.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/CONTRIBUTING.md)).
- The initial `v0.1.0` release excluded RubyGems publication and shipped
  no gemspec/gem artifact. The `v0.1.1` preparation adds `ruby-mcp.gemspec`
  and pure-Ruby gem packaging under the same **MIT OR Apache-2.0**
  Copyright (c) 2026 TTBC terms; RubyGems publication/name claim still
  requires separate maintainer approval and is not yet available. The gem
  ships the project/third-party license and notice files and excludes
  repository-only audit notes (`docs/provenance-audit.md`).

Rationale:

- Matches existing TTBC product licensing (taisan, rui) so the
  organization has one licensing posture across products.
- Compatible with every observed dependency license (MIT, Apache-2.0,
  BSD-2, Ruby License, CC-BY docs) — ported MIT or Apache files keep
  their own license and copyright under a `THIRD_PARTY.md` record.
- Apache-2.0 adds an explicit patent grant, relevant for a protocol
  library others may implement against.
- Dual licensing keeps adoption friction low for both communities.

## Third-party and embedded components (not relicensed)

The project dual license applies to original ruby-mcp code and the 13
TTBC-owned spike-derived files listed in provenance section 2.
Third-party and bundled/distributed components keep their own copyright
and license terms; the project NOTICE does not override them and does
not imply that third-party material is dual-licensed. The NOTICE/
attribution policy and per-file provenance are recorded in
[NOTICE](https://github.com/ttbc-dev/ruby-mcp/blob/main/NOTICE), [THIRD_PARTY.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/THIRD_PARTY.md) and
[docs/provenance-audit.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/provenance-audit.md), with exact upstream
license texts shipped under [`licenses/`](https://github.com/ttbc-dev/ruby-mcp/tree/main/licenses):

| Component | Upstream / revision | Governing license / notice | Resolution |
| --- | --- | --- | --- |
| Spinel runtime core + builtins | `matz/spinel` @ `22e9582018369e9156ac36a2ccf599dede7916c3` | MIT, `Copyright (c) 2024- Yukihiro Matsumoto` | `licenses/spinel-MIT.txt` + NOTICE; shipped in source and archives |
| mruby-derived regexp/bigint/dtoa/table code | `mruby/mruby` @ `91c180eb5f21a4274b2eddb2725abe5947d8c2e8` (imported into Spinel at `7c4cc2a5f554…`) | MIT, `Copyright (c) 2010- mruby developers` | `licenses/mruby-MIT.txt` + NOTICE + per-file provenance; resolves the pinned tree's absent `mruby.h` notice text |
| Bundled `json` package | `ruby/json` @ `v2.18.0` (`1cdd2122d537d93b32d554dd013f607148291ba4`) via Spinel `packages/json` | Ruby License or 2-clause BSDL, `(C) 1993-2013 Yukihiro Matsumoto. All rights reserved.` | `licenses/ruby-json-COPYING.txt`, `licenses/ruby-json-BSDL.txt`, `licenses/ruby-json-LEGAL.txt` + NOTICE + per-file provenance (11 identical `json/add/*.rb`, 4 modified, `json.rb` adapted, original `sp_json.c`) |
| TTBC-owned spike-derived files (13 tracked files) | TTBC-private spike repos recorded in docs/provenance-audit.md section 2 (no separate license file) | TTBC-owned; licensed under the project **MIT OR Apache-2.0** dual license (Copyright (c) 2026 TTBC), maintainer decision in issue #98 | Project dual license applies; original authorship, source provenance and modification history preserved; repository-only provenance recorded; not third-party material |

## Investigation (reference-only sources)

| Source | License observed | Notes for reuse |
| --- | --- | --- |
| `modelcontextprotocol/ruby-sdk` | **MIT→Apache-2.0 transition.** `LICENSE` states: new code/spec contributions Apache-2.0; contributions with relicensing consent Apache-2.0; unconsented original contributions remain MIT; non-spec docs CC-BY-4.0. Gemspec declares `Apache-2.0` — that label alone does not settle every file. | File-level provenance is mandatory before copying any code or tests. Audit found no SDK files copied into this repository or product archives. |
| `modelcontextprotocol/modelcontextprotocol` (spec, docs, schema) | Same transition text; specifications under their own terms. | Paraphrasing protocol behavior into an independent implementation is normal use; copying schema files verbatim needs the same per-file provenance check. No spec/schema files copied. |
| `modelcontextprotocol/conformance` | Repo license reads as non-standard (`NOASSERTION`); same project family — likely the same transition text; verify per file before reuse. | No conformance files are copied; requirement definitions and cases are independently derived from the specification. Any future reuse requires per-file license/provenance review under a new decision. |
| `@modelcontextprotocol/inspector` 2.13.0 | LICENSE states the same MIT→Apache-2.0 transition as the ruby-sdk; npm registry integrity/shasum pinned in `docs/pins/toolchain.json`. | Harness-only M3-D independent client #2, installed under `.tmp/` and never copied into or distributed with the product. |
| json_schemer / hana / regexp_parser / simpleidn / bigdecimal | json_schemer MIT; hana MIT; regexp_parser MIT; simpleidn BSD-2-Clause; bigdecimal BSD-2-Clause (declared; re-verify at the exact versions if ever vendored). | Harness-only via the pinned ruby-sdk; not product dependencies. |
| TTBC convention | `ttbc-dev/taisan` and `ttbc-dev/rui` ship `LICENSE-APACHE` + `LICENSE-MIT` — Rust-style dual licensing "MIT OR Apache-2.0". | Adopted for ruby-mcp; see decision record. |

## Attribution requirements and enforcement

- README states the project is developed with reference to the official
  MCP specification and Ruby SDK — without implying official status or
  endorsement.
- Any copied/ported file gets a per-file provenance entry in
  `THIRD_PARTY.md` / `docs/provenance-audit.md`: upstream URL, full SHA,
  source/local paths, original copyright, governing license, NOTICE
  obligations, modifications.
- If Apache-2.0-licensed material is incorporated and upstream carries a
  NOTICE file, preserve it (the inspected ruby-sdk root has no NOTICE
  file; re-verify at reuse time).
- `tools/notice_inventory.rb` enforces source and archive notice
  inventories: required project/third-party texts, exact upstream license
  SHA256 digests, per-file provenance markers, README/CONTRIBUTING
  wording, and non-endorsement/non-dual-licensing separation. Product
  archives stage the reviewed files from the repository and
  `tools/inspect_package.sh` runs the package gate.
- Embedded inventory: [embedded-component-inventory.md](https://github.com/ttbc-dev/ruby-mcp/blob/main/docs/embedded-component-inventory.md);
  the M3-E mruby-notice and bundled-`json` blockers are resolved by the
  shipped notices/provenance above. Historical M3 candidate artifacts
  remain at their original revisions; a new candidate must be rebuilt and
  verified (#73) before release.

## Remaining decisions / limits

1. **Conformance-suite reuse** — no conformance-suite files are copied
   into this repository; requirement definitions and cases remain
   independently derived from the specification. Any future reuse needs
   per-file license/provenance review under a new decision.
2. **Build-host path metadata** — compiled candidate binaries embed
   absolute build-host path strings in method/backtrace metadata (not
   runtime file accesses). The #98 decision accepts this static metadata
   as non-sensitive; the final candidate rebuild/recheck remains #73
   work. It is not a license/notice blocker.
3. **Publication** — the repository is public and `v0.1.0` is published
   on GitHub (2026-12-29) with immutable assets. `v0.1.1` preparation,
   including the pure-Ruby RubyGem and its packaged `docs/licensing.md`
   text, is not a publication authorization: no new tag, GitHub release,
   RubyGems name claim, ownership/account/credential change or RubyGems
   upload occurs without explicit maintainer approval of the actual
   staged artifacts. This document grants no publication approval.
