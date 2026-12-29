# ADR 0007 — Project license and third-party redistribution notices

Status: accepted 2026-12-24 (maintainer decisions recorded in issue #67
and issue #69 comments; implementation and evidence recorded under issue
#69); amended 2026-12-29 under issue #98 for the TTBC-owned
spike-derived files.

## Context

M3 delivered native candidate artifacts that embed Spinel runtime code
and its bundled `json` package. The M3-E audit
([embedded-component-inventory.md](../embedded-component-inventory.md))
recorded explicit M4 release blockers: no project license files, an
absent mruby copyright/license notice for mruby-derived Spinel files, and
unresolved provenance/license for the bundled `json` package derived in
part from ruby/json. The repository also contains files re-derived from
private TTBC spike assets.

The maintainer recorded these policy decisions in issue #67/#69:

- Original ruby-mcp code: **MIT OR Apache-2.0** (dual; either license at
  the user's option).
- Copyright holder: **TTBC**; project copyright notice
  `Copyright (c) 2026 TTBC`.
- README must state "MIT OR Apache-2.0" explicitly as either license at
  the user's option, not a bare multi-license list.
- Contributions are inbound under the same dual license (recorded in
  CONTRIBUTING; #71 expands the public contributor guide).
- NOTICE/attribution policy: document third-party and bundled/distributed
  components separately, preserve each applicable copyright, license text
  and required notice in source and native binary archives, and do not
  imply that third-party material is dual-licensed or that the project
  notice overrides ownership/attribution.
- Remaining #69 work is agent-side: add `LICENSE-MIT` / `LICENSE-APACHE`,
  complete the per-file provenance audit, and clear the recorded
  embedded-component blockers.

## Decision

1. Add `LICENSE-MIT` (MIT, `Copyright (c) 2026 TTBC`) and
   `LICENSE-APACHE` (Apache License 2.0) at the repository root, and
   state the dual license explicitly in README and CONTRIBUTING.
2. Add a project `NOTICE` that separates original ruby-mcp code from
   third-party/embedded components and explicitly states non-endorsement
   and non-dual-licensing of third-party material.
3. Record per-file provenance for all copied/derived and embedded
   third-party material in [THIRD_PARTY.md](../../THIRD_PARTY.md) and
   [docs/provenance-audit.md](../provenance-audit.md), including exact
   upstream revisions, original copyright/license, modifications and
   notice files.
4. Ship exact upstream license texts under `licenses/`:
   - `licenses/spinel-MIT.txt`: Spinel MIT (matz/spinel `22e95820…`);
   - `licenses/mruby-MIT.txt`: mruby MIT (mruby/mruby `91c180eb5f21…`,
     imported into Spinel at `7c4cc2a5f554…`);
   - `licenses/ruby-json-COPYING.txt` (Ruby License),
     `licenses/ruby-json-BSDL.txt` (2-clause BSD) and
     `licenses/ruby-json-LEGAL.txt` from ruby/json v2.18.0
     (`1cdd2122d537…`).
5. Include `LICENSE-MIT`, `LICENSE-APACHE`, `NOTICE`, `THIRD_PARTY.md`
   and `licenses/*` in every product distribution archive, and enforce
   source and archive notice inventories in tooling/tests.
6. License the 13 TTBC-owned spike-derived files listed in
   `docs/provenance-audit.md` section 2 under the project
   MIT OR Apache-2.0 dual license (Copyright (c) 2026 TTBC), per the
   maintainer decision in issue #98; remove the earlier repository-only
   reuse restriction. Preserve original authorship, source provenance and
   modification history, and keep their repository-only per-file
   provenance in `docs/provenance-audit.md` section 2 (also summarized in
   `THIRD_PARTY.md`); they are not third-party material and remain not
   staged in product archives by packaging layout.

This ADR adopts no license for third-party material beyond its own
terms, makes no publication/tag/visibility authorization, and does not
resolve the non-license build-path metadata observation (accepted as
non-sensitive in issue #98 and rechecked for the final candidate under
#73).

## Consequences

- The repository and newly built candidate archives carry an explicit
  MIT OR Apache-2.0 / TTBC project license and complete third-party
  notices; the M3-E mruby-notice and bundled-`json` blockers are
  resolved by repository notice materials and provenance evidence.
- The 13 TTBC-owned spike-derived files are covered by the same project
  MIT OR Apache-2.0 grant as original ruby-mcp code while their source
  provenance and modification history remain recorded.
- Any future embedded component or copied file must add its license
  text, provenance entry and notice-inventory coverage before release.
- Historical M3 candidate artifacts/evidence remain at their original
  revisions; a fresh candidate must be rebuilt and verified after this
  change (#73) before release.
