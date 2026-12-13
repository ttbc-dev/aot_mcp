# test/cruby_only

Tests that legitimately need CRuby-only facilities (Open3, tmpdir, native
gems, reflection) live here. They run under `ruby tools/check.rb`-style
CRuby verification but must never be compiled natively — `make
native-probes`/`native-smoke` and any future `spin test` cover only the
parent `test/` directory.
