# Licensing

Recorded 2026-12-13; updated 2026-12-24 to record the maintainer policy
decision from issue #67/#69 (implementation remains #69). Sources below
are at the revisions pinned in
[pins/toolchain.json](pins/toolchain.json).

## Investigation

| Source | License observed | Notes for reuse |
| --- | --- | --- |
| `modelcontextprotocol/ruby-sdk` | **MIT→Apache-2.0 transition.** `LICENSE` states: new code/spec contributions Apache-2.0; contributions with relicensing consent Apache-2.0; unconsented original contributions remain MIT; non-spec docs CC-BY-4.0. Gemspec declares `Apache-2.0` — that label alone does not settle every file. | File-level provenance is mandatory before copying any code or tests. Check file history to determine which license governs each copied file; preserve copyright + license text; record modifications. |
| `modelcontextprotocol/modelcontextprotocol` (spec, docs, schema) | Same transition text; specifications under their own terms. | Paraphrasing protocol behavior into an independent implementation is normal use; copying schema files verbatim needs the same per-file provenance check. |
| `modelcontextprotocol/conformance` | Repo license reads as non-standard (`NOASSERTION`); same project family — likely the same transition text; verify per file before reuse. | Reuse requirement definitions or case data only after confirming the governing license; an alternative is re-deriving cases from the spec itself. |
| `matz/spinel` (compiler + bundled runtime/packages) | MIT (`LICENSE`: Copyright (c) 2024- Yukihiro Matsumoto). | Using the compiler does not impose its license on our source, but distributed native binaries embed runtime code. M3-E inventory: [embedded-component-inventory.md](embedded-component-inventory.md) — Spinel runtime core/builtins are MIT; mruby-derived files (`lib/regexp/**`, `lib/sp_bigint.*`, `lib/mruby_bigint.inc`, `lib/sp_dtoa.c`) reference `See Copyright Notice in mruby.h` with that notice absent from the pinned tree; bundled `packages/json` has no package license/notice and references ruby/json. These are explicit M4 release blockers. |
| Devflow-spike assets (`spike-spinel-devflow`: wire-test battery, transcripts, packaging machinery) | Private TTBC-internal work; no license file. | Internal reuse is allowed, but assets must be sanitized of private references before this repo goes public. Do not copy wholesale — re-derive or port deliberately per file. |
| json_schemer / hana / regexp_parser / simpleidn / bigdecimal | json_schemer MIT; hana MIT; regexp_parser MIT; simpleidn BSD-2-Clause; bigdecimal BSD-2-Clause (declared; re-verify at the exact versions if ever vendored). | Harness-only via the pinned ruby-sdk; not product dependencies. Any future addition repeats this audit. |
| `@modelcontextprotocol/inspector` 2.13.0 | LICENSE states the same MIT→Apache-2.0 transition as the ruby-sdk (new contributions Apache-2.0, unconsented MIT contributions remain MIT, docs CC-BY-4.0); npm registry integrity/shasum pinned in `docs/pins/toolchain.json`. | Harness-only M3-D independent client #2, installed under `.tmp/` and never copied into or distributed with the product. No product dependency or vendoring. |
| TTBC convention | `ttbc-dev/taisan` and `ttbc-dev/rui` ship `LICENSE-APACHE` + `LICENSE-MIT` — Rust-style dual licensing "MIT OR Apache-2.0". | Precedent only; see recorded decision below. |

## Adopted project license (policy decision recorded; implementation open in #69)

**MIT OR Apache-2.0 (dual)** for all original ruby-mcp code.

Rationale:

- Matches existing TTBC product licensing (taisan, rui) so the
  organization has one licensing posture across products.
- Compatible with every observed dependency license (MIT, Apache-2.0,
  BSD-2, CC-BY docs) — ported MIT or Apache files keep their own
  license and copyright under a `THIRD_PARTY.md` record.
- Apache-2.0 adds an explicit patent grant, relevant for a protocol
  library others may implement against.
- Dual licensing keeps adoption friction low for both communities.

This policy is recorded as a maintainer decision in issue #67/#69 and
[m4-release-contract.md](m4-release-contract.md) §1: **MIT OR
Apache-2.0** for original ruby-mcp code, copyright holder **TTBC**, with
third-party/bundled components documented separately under the NOTICE /
attribution policy. It is not yet implemented: the repository still
ships no LICENSE/NOTICE files until #69 adds `LICENSE-MIT`,
`LICENSE-APACHE`, copyright/NOTICE files and per-file/embedded
provenance evidence; until #69 closes with evidence the repository and
artifacts remain unlicensed/all rights reserved and release is blocked.
If this document and the contract ever differ, the contract's recorded
decision governs and this document must be corrected.

## Attribution requirements

- README states the project is developed with reference to the official
  MCP specification and Ruby SDK — without implying official status or
  endorsement (done).
- Any ported file gets a per-file provenance entry in `THIRD_PARTY.md`:
  upstream URL, full SHA, source/local paths, original copyright,
  governing license, NOTICE obligations, modifications.
- If Apache-2.0-licensed material is incorporated and the upstream
  project carries a NOTICE file, preserve it. The inspected ruby-sdk
  root has no NOTICE file; re-verify at reuse time.
- Compiled-binary distribution needs a license inventory of embedded
  Spinel runtime code (Spinel is MIT; bundled packages like Prism/RBS
  have their own terms). The M3-E audit is recorded in
  [embedded-component-inventory.md](embedded-component-inventory.md):
  the mruby notice gap and bundled-`json` provenance gap are unresolved
  release blockers for M4, not cleared claims.

## Open implementation items and decisions

1. **License implementation (#69)** — the MIT OR Apache-2.0 / TTBC
   decision is recorded; #69 must add `LICENSE-MIT`, `LICENSE-APACHE`,
   copyright line and the NOTICE/attribution details, and confirm the
   exact copyright holder wording ("TTBC").
2. **NOTICE / attribution implementation (#69)** — the separation policy
   is recorded (third-party/bundled components keep their own terms;
   project NOTICE does not override them); #69 must resolve the embedded
   mruby notice and bundled `json` provenance gaps and include the
   applicable texts in source/native archives.
3. **Conformance-suite reuse** — whether to reuse its requirement
   definitions under its license or re-derive cases from the spec remains
   an open human decision under #69/#70.
4. **Timing** — the recorded policy is LICENSE/NOTICE files added during
   #69 preparation before any public visibility or #73 release; the repo
   remains private and unlicensed until then.
