# Toolchain repros (issue #2; R01 verdicts updated by issue #14)

Minimal, single-file reproducers used by the M0 toolchain issue to
re-check two recorded upstream findings against the pinned Spinel
(currently `matz/spinel` commit `22e95820`, `ref: master-22e95820` in
docs/pins/toolchain.json — an untagged master snapshot carrying the
R01 fix). Every file is self-contained and deterministic; results live
in
[docs/results/2026-12-13-toolchain-candidate.md](../../docs/results/2026-12-13-toolchain-candidate.md)
(pin 2026.11.29) and
[docs/results/2026-12-18-toolchain-bump.md](../../docs/results/2026-12-18-toolchain-bump.md)
(current pin).

## `set_select_*.rb` — R01 dispatch regression (FIXED on the pin)

Ported verbatim (header comment added) from the devflow spike's R01
investigation; provenance recorded in [THIRD_PARTY.md](../../THIRD_PARTY.md).
The recorded defect: an `Enumerable` method on a `Set` receiver
mis-resolves to a private method (`private method 'select' called for an
instance of Set`) when the calling method is defined after a class-body
`Struct.new` and reached only from an implicit caller. Fixed upstream by
[matz/spinel#15024](https://github.com/matz/spinel/pull/15024) (merged
2026-12-13); verified FIXED on the current pin — these files now serve
as regression repros that must keep passing.

| File | Expected |
| --- | --- |
| `set_select_dispatch_fail.rb` | `[1, 2, 3]`, exit 0 — fails on `b3719ce6` and tag `2026.11.29` |
| `set_select_dispatch_include_fail.rb` | `[1, 2, 3]`, exit 0 — fails on `b3719ce6` and tag `2026.11.29` |
| `set_select_via_implicit_caller.rb` | `[1, 2, 3]`, exit 0 — fails on `b3719ce6` and tag `2026.11.29` |
| `set_select_dispatch_ordered_pass.rb` | `[1, 2, 3]`, exit 0 — control: passes everywhere (constant moved lexically before `initialize`) |

## `yield_ensure_*.rb` — yielded-block unwind + `ensure` misdelivery

Written from the recorded characterization in the devflow spike's
native-io-slice results: an exception unwinding out of a *yielded* block
is misdelivered when a frame on the block's lexical home chain has a
pending `ensure` — the ensure runs and the process exits 0 silently,
reporting no error.

| File | Expected (CRuby) |
| --- | --- |
| `yield_ensure_raise.rb` | `ensure ran` on stdout, `RuntimeError: boom` on stderr, exit nonzero |
| `yield_ensure_nested_rescue.rb` | inner rescue catches; `after inner rescue`, `ensure ran`, `done` print; exit 0 — the recorded spike shape (`with_env` × `assert_raises`) |
| `yield_ensure_control.rb` | control: same-frame `begin/ensure` without a yield boundary propagates the raise normally; exit nonzero |

Run each under CRuby (`ruby <file>`) for the expected behavior and under
the pinned candidate (`spinel <file> -o out && ./out`) for the verdict.
