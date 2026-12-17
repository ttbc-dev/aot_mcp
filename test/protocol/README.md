# test/protocol — product contract tests

Product test convention (issue #24):

- Every `test/**/*_test.rb` outside `test/cruby_only/` is a standalone
  entry point. Adding a file is the only step — both runners discover
  it automatically, and a zero-entry discovery fails the gate rather
  than passing vacuously.
- An entry loads what it needs explicitly:
  `require_relative "../support/assertions"` for the shared plain-Ruby
  assertions and `require_relative "../../lib/ruby_mcp"` (or the
  specific product module under test).
- After every assertion holds, print `"<name>: PASS"` where `<name>` is
  the file basename minus `_test.rb`. The runners require **both** the
  sentinel and a zero exit status — a crashed test can never satisfy
  the contract by printing the sentinel early.
- Entries and `test/support/` must stay compilable under the pinned
  Spinel: plain assertions, literal-class `rescue` operands, no
  autoload, reflection, or `method_missing` dispatch (see AGENTS.md).
- Tests needing CRuby-only facilities (Open3, tmpdir, reflection)
  belong in [../cruby_only/](../cruby_only/) — they keep an explicit
  excluded status in both runners and are never compiled natively.

Discovery is file-name based: `test/smoke_test.rb` — the M0 harness
smoke scaffold — also matches the convention and is counted as an
entry. It verifies the runtime/toolchain, not M1 library code, so read
the gate's entry count as "entries", not "M1 coverage".

Run them:

```sh
ruby tools/product_test.rb   # CRuby runner (also part of `make check`)
make native-test             # compile+run under the pinned Spinel
```

The normative case table for the protocol core lands with the M1-A
contract doc (`docs/protocol-core.md`); until then the entries here are
a scaffold contract asserting only what the product already provides.
