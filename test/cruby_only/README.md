# test/cruby_only

Tests that legitimately need CRuby-only facilities (Open3, tmpdir, native
gems, reflection) live here. They run under `ruby tools/check.rb`-style
CRuby verification but must never be compiled natively — the product
test gate (issue #24) discovers `test/**/*_test.rb` outside this
directory only, so `make native-test` and `tools/product_test.rb` both
report entries here as explicitly excluded, never silently skipped.
