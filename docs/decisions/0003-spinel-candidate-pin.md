# ADR 0003 — Spinel candidate pin: matz/spinel tag 2026.11.29

Status: verified 2026-12-13 by
[results/2026-12-13-toolchain-candidate.md](../results/2026-12-13-toolchain-candidate.md)
— the candidate builds reproducibly and passes every scaffold gate; the
pin is kept **with a correction**: the R01 `Set#select` defect turned
out to be present on this tag too, so the "predates the regression"
argument below is void. The verified-kept rationale is the fallback
evaluation in the results doc.

## Context

Three candidate revisions exist:

| Candidate | Evidence |
| --- | --- |
| `112bae85` (tag 2026.09.12, on both matz/spinel and the now-archived Shopify fork) | Built and exercised by the devflow spike on macOS arm64 + Linux x86-64; the full finding inventory (S01–S11, I01–I02, SDK blockers) is recorded against it. Proven but ~3 months stale. |
| `b3719ce6` (matz/spinel master, frozen 2026-11-30; adopted by the devflow spike) | Built locally; carries a recorded packaged-smoke regression (`Set#select` NoMethodError) under the R01 revalidation. 231 commits ahead of tag 2026.11.29. |
| `355f03cb` (matz/spinel tag **2026.11.29**) | Newest dated release tag on the live upstream; between the proven baseline and the devflow pin. No build evidence yet. |

## Decision

Pin tag `2026.11.29` (`355f03cb3c2b2fa2ce345dce8986419a0e8b815d`,
tarball sha256 `cfaf7b73…0b1d19` — see [pins/toolchain.json](../pins/toolchain.json))
as the M0 candidate.

- The project needs upstream movement, not the old baseline: the SDK
  blocker inventory and the recorded semantic divergences may already be
  fixed, and only a current-ish pin tells us.
- A dated tag is a more reproducible reference than an arbitrary master
  commit — and it predates the regression observed under `b3719ce6`.
- `2026.09.12` is the documented fallback with full prior evidence;
  `b3719ce6` is a documented alternative candidate.

## Consequences

- The M0 toolchain issue must build the candidate and re-run the spike's
  finding checks before any native claim is made.
- If the candidate shows a blocking regression, the issue records it and
  evaluates the fallback/alternative — a documented, expected outcome,
  not a failure of process.
- Version output, build flags, and artifact hashes get recorded in
  `docs/pins/toolchain.json` at build time, replacing the candidate
  note.
