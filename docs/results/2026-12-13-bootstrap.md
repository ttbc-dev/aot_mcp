# Experiment result: repository bootstrap and scaffold check

Status: PASS (CRuby 3.3.6, macOS arm64); native targets NOT RUN on the
pinned candidate — the candidate build is M0 scope.

Issue: bootstrap — repository creation, documentation, scaffold, CI,
milestones, and M0 issue graph. **No MCP implementation exists.**

## Reproduction

- Date, host: 2026-12-13, macOS arm64 (Darwin 25.6.0).
- CRuby: pinned `ruby 3.3.6 (2024-11-05 revision 75015d4c1f)
  [arm64-darwin25]` via mise.
- Spinel candidate: `matz/spinel` tag 2026.11.29 → `355f03cb` (tarball
  sha256 verified at download; see [pins/toolchain.json](../pins/toolchain.json)).
  Not built during bootstrap — per
  [decisions/0003](../decisions/0003-spinel-candidate-pin.md) the build
  verification is an M0 issue.
- Commands:

```sh
RUBY=~/.local/share/mise/installs/ruby/3.3.6/bin/ruby make check
make native-probes SPINEL=$HOME/.local/bin/spinel   # ambient b3719ce6 — informational only
make native-smoke  SPINEL=$HOME/.local/bin/spinel   # ambient b3719ce6 — informational only
```

## Observations

| Check | Expected | Actual | Result | Evidence |
| --- | --- | --- | --- | --- |
| `make check` under pinned CRuby 3.3.6 | all green | syntax (8 files), smoke test, 4 probe goldens, pins structure/SHA, doc links — all PASS | PASS | run log (this file records the run; harness output is ephemeral) |
| `make native-probes` under ambient `b3719ce6` | NOT RUN or real results | `json: PASS`, `registration: PASS`, `exceptions: PASS`, `streams: PASS` — all four compiled and produced golden-identical output | PASS (ambient) | `.tmp/native/*.run.log` (untracked working logs) |
| `make native-smoke` under ambient `b3719ce6` | NOT RUN or real results | `test/smoke_test.rb` compiled (`-I lib`) and printed `smoke: PASS` | PASS (ambient) | `.tmp/native/smoke.compile.log` |

Native results above ran on the ambient (unpinned) `spinel unreleased
(b3719ce6)` — the devflow spike's adopted pin, which carries a recorded
packaged-smoke regression elsewhere. They are informational only: they
say something about this machine's installed compiler, nothing yet about
the pinned candidate `355f03cb`. Native claims under the pin land via
the M0 toolchain issue.

## Bounded conclusion

The scaffold is green under the pinned CRuby. No MCP, protocol, or
native claim is made. Next action: the M0 issue graph — toolchain
reproduction and the reference inventory can start in parallel.
