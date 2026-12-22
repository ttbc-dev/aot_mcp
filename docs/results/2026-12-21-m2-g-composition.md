# Experiment result: M2-G product stdio server composition and consumer entry point

Status: PASS (CRuby 4.0.10, CRuby 3.4.13, 4.0.10 frozen-string-literal
oracle, pinned Spinel `22e95820` native product tests and native example
binary, macOS arm64); Linux x86-64 **NOT RUN** locally.

Issue: #46 — M2-G: Compose the product stdio server and consumer entry
point. Verified source revision: `ad7ed45` (implementation `4a2c5d1`
plus review-fix commit `115e04d` and shadow-verdict fix `e0458ca`,
then merged `origin/main` `31296d1` — PR #57 for #45 merged with its
post-merge shadow-review fixes — resolving the single conflict in
`test/cruby_only/stdio_transport_driver.rb` by keeping both the shared
absolute write deadline and the raise-on-undelivered-frame behavior);
this results document and its evidence files are committed after that
revision (no `lib/`, `test/` or `examples/` changes between the verified
revision and the evidence commit).

## Reproduction

- Date: 2026-12-21; host: macOS arm64 (`arm64-darwin25`).
- Toolchain pins ([docs/pins/toolchain.json](../pins/toolchain.json)):
  CRuby 4.0.10 (development pin and frozen-string-literal oracle),
  CRuby 3.4.13 (supported compatibility series), Spinel
  `22e9582018369e9156ac36a2ccf599dede7916c3` (`master-22e95820`,
  R01 fixed by #14).
- Inputs: authored product tests
  [test/server/server_test.rb](../../test/server/server_test.rb) and
  [test/server/output_bound_test.rb](../../test/server/output_bound_test.rb);
  consumer entry point [examples/stdio_server.rb](../../examples/stdio_server.rb)
  with three tools under
  [examples/stdio_server/tools/](../../examples/stdio_server/tools/)
  (`echo`, `status` with outputSchema/structured content, `word_count`
  as the third tool in its own file); CRuby-only deadline driver
  [test/cruby_only/stdio_server_driver.rb](../../test/cruby_only/stdio_server_driver.rb).
  Expectations are authored from
  [server-contract.md](../server-contract.md) and the M2 module contracts;
  M0-E slice code is not loaded.

Exact commands:

```sh
RUBY=$HOME/.local/share/mise/installs/ruby/4.0.10/bin/ruby
RUBY=$RUBY ruby tools/check.rb
RUBY=$HOME/.local/share/mise/installs/ruby/3.4.13/bin/ruby \
  ruby tools/check.rb
RUBYOPT=--enable-frozen-string-literal \
  RUBY=$RUBY $RUBY tools/product_test.rb
ruby tools/native_test.rb
RUBY=$RUBY make server-test
$RUBY test/cruby_only/stdio_server_driver.rb --self-test
```

- Bounds: transport input 1 MiB (`MAX_FRAME_BYTES`), output 8,388,608
  bytes excluding LF (`MAX_OUTPUT_BYTES`), request seen-history 4,096
  IDs / 4 MiB per connection. Driver deadlines: reply ≤ 10 s, silence
  window 1 s, write ≤ 10 s, exit ≤ 10 s.

## Observations

| Check | Expected | Actual | Result | Evidence path |
| --- | --- | --- | --- | --- |
| `ruby tools/check.rb` (CRuby 4.0.10) | all green | all green; 18/18 product test entries PASS | PASS | [check-cruby-4.0.10.txt](2026-12-21-m2-g-composition/check-cruby-4.0.10.txt) |
| `ruby tools/check.rb` (CRuby 3.4.13) | all green | all green; 18/18 product test entries PASS | PASS | [check-cruby-3.4.13.txt](2026-12-21-m2-g-composition/check-cruby-3.4.13.txt) |
| Product tests, CRuby 4.0.10 frozen-string-literal oracle | 18/18 PASS | 18/18 PASS | PASS | [product-tests-cruby-4.0.10-frozen-oracle.txt](2026-12-21-m2-g-composition/product-tests-cruby-4.0.10-frozen-oracle.txt) |
| Native product tests, pinned Spinel `22e95820`, macOS arm64 | 18/18 PASS | 18/18 PASS (including `server_test`, `output_bound_test`) | PASS | [native-product-tests-macos-arm64.txt](2026-12-21-m2-g-composition/native-product-tests-macos-arm64.txt) |
| `server_test` unit log (CRuby) | PASS | `server: PASS` | PASS | [server_test.cruby.log](2026-12-21-m2-g-composition/server_test.cruby.log) |
| `server_test` native compile/run | PASS | compiled, `server: PASS` | PASS | [compile log](2026-12-21-m2-g-composition/server_test.compile.log), [run log](2026-12-21-m2-g-composition/server_test.run.log) |
| `output_bound_test` unit log (CRuby) | PASS | `output_bound: PASS` | PASS | [output_bound_test.cruby.log](2026-12-21-m2-g-composition/output_bound_test.cruby.log) |
| `output_bound_test` native compile/run | PASS | compiled, `output_bound: PASS` | PASS | [compile log](2026-12-21-m2-g-composition/output_bound_test.compile.log), [run log](2026-12-21-m2-g-composition/output_bound_test.run.log) |
| `make server-test` (CRuby example entry point, 9 pipe cases) | 9/9 PASS | 9 PASS / 0 FAIL | PASS | [server-driver-macos-arm64.txt](2026-12-21-m2-g-composition/server-driver-macos-arm64.txt), [summary](2026-12-21-m2-g-composition/summary-cruby.json), [transcript](2026-12-21-m2-g-composition/transcript-cruby.jsonl) |
| `make server-test` (compiled pinned Spinel example binary, 9 pipe cases) | 9/9 PASS | 9 PASS / 0 FAIL | PASS | [server-driver-macos-arm64.txt](2026-12-21-m2-g-composition/server-driver-macos-arm64.txt), [summary](2026-12-21-m2-g-composition/summary-native.json), [transcript](2026-12-21-m2-g-composition/transcript-native.jsonl), [compile log](2026-12-21-m2-g-composition/native.compile.log) |
| `make transport-test` (merged #45 driver, macOS arm64) | 19/19 CRuby + 19/19 native PASS | 19/19 + 19/19 PASS; driver self-test PASS | PASS | [transport-test-merged-macos-arm64.txt](2026-12-21-m2-g-composition/transport-test-merged-macos-arm64.txt) |
| Server driver self-test (non-reading child write deadline) | PASS | `server driver self-test: PASS` | PASS | [server-driver-selftest.txt](2026-12-21-m2-g-composition/server-driver-selftest.txt) |
| Linux x86-64 CRuby and native legs | PASS | not executed on this host | NOT RUN | — |

## Compatibility and maintenance cost

- One consumer source (`examples/stdio_server.rb` plus its tool files)
  runs on CRuby and compiles into a runnable native binary at the pin;
  the CRuby-only driver exercises the same entry point over real pipes on
  both runtimes. `RubyMCP::Server` is a thin composition over the M2
  modules — no parser, schema evaluator or dispatch path is duplicated.
- A third consumer tool required only a new class file and one
  registration line in the entry point; protocol, transport and registry
  internals were untouched.
- The `output_bound_test` builds an 8 MiB+ handler result to exercise
  replacement with sanitized `-32603`; it runs well inside the 30 s
  product-test deadline on both runtimes.
- Known limits carried forward unchanged from the M2-A contract: the
  synchronous loop cannot answer `ping` during long/blocked handler work
  (measured at #47); completed-ID reuse rejection and the hard history
  cap remain proposed #40 policy pending maintainer disposition; a hard
  allocation bound beyond the wire cap remains a future reviewed codec
  decision.

## Bounded conclusion

Proven: the composed product server and example consumer entry point
implement the M2-A serving contract on CRuby 4.0.10, CRuby 3.4.13, the
frozen-string-literal oracle and the pinned Spinel native product tests,
and over real pipes for the example entry point on CRuby and the
compiled native binary on macOS arm64. Not proven here: Linux x86-64
local legs (NOT RUN; CI covers Ubuntu CRuby and native CI covers native
per #21), the full M2-H wire matrix/negative controls and real pinned
SDK client interop (#47), and M3 packaging/distribution.
