# test/cruby_only

Tests that legitimately need CRuby-only facilities (Open3, tmpdir, native
gems, reflection) live here. They are syntax-checked like every `.rb`
under `ruby tools/check.rb`, but no test runner discovers them — the
product test gate (issue #24) discovers `test/**/*_test.rb` outside this
directory only, so `tools/product_test.rb` and `make native-test` both
report entries here as explicitly excluded, never silently skipped, and
they are never compiled natively. One entry is still executed directly:
`make transport-test` (issue #45) runs `stdio_transport_driver.rb` under
CRuby as the deadline-asserted observer harness that spawns the fixture
on CRuby and on the pinned native binary.
