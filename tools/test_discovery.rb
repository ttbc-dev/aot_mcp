# frozen_string_literal: true

# Single source for "what is a product test entry point", shared by the
# CRuby runner (tools/product_test.rb) and the native gate
# (tools/native_test.rb) so a newly added test can never be discovered
# by one side and silently skipped by the other.
#
# Convention (issue #24): every test/**/*_test.rb outside
# test/cruby_only/ is a standalone entry point — it loads its own
# dependencies (test/support/assertions.rb and the product modules
# under lib/), prints "<name>: PASS" only after every assertion holds
# (<name> is the file basename minus "_test.rb"), and exits nonzero on
# any failure. test/cruby_only/ holds observers that legitimately need
# CRuby-only facilities; they keep an explicit excluded status and are
# never compiled or run natively.
module TestDiscovery
  CRUBY_ONLY_PREFIX = "test/cruby_only/"

  # Sorted repo-relative product test entry points under +root+.
  def self.entries(root)
    Dir.chdir(root) { Dir.glob("test/**/*_test.rb") }
      .reject { |path| path.start_with?(CRUBY_ONLY_PREFIX) }
      .sort
  end

  # Sorted repo-relative paths excluded by the CRuby-only rule. Callers
  # report these; they are never silently skipped.
  def self.excluded(root)
    Dir.chdir(root) { Dir.glob("#{CRUBY_ONLY_PREFIX}**/*_test.rb") }.sort
  end

  # The PASS sentinel an entry must print, e.g. test/foo_test.rb ->
  # "foo: PASS". Derived from the filename so adding a test file never
  # requires registering its sentinel anywhere else.
  def self.sentinel(entry)
    "#{File.basename(entry, ".rb").sub(/_test\z/, "")}: PASS"
  end

  # True when +output+ carries the entry's sentinel as a complete
  # printed line. A substring hit — "not <name>: PASS", "<name>:
  # PASSED" — does not satisfy the contract; the gate requires the
  # contracted line itself so a passing-looking substring can never
  # stand in for it.
  def self.sentinel_printed?(entry, output)
    output.lines.any? { |line| line.chomp == sentinel(entry) }
  end

  # Stable per-entry artifact key: the repo-relative path minus the
  # leading test/ and the .rb suffix, e.g. "protocol/module_contract_test".
  # Entries keep their directory component so two entries with the same
  # basename in different directories can never overwrite or
  # misattribute each other's artifacts.
  def self.key(entry)
    entry.sub(%r{\Atest/}, "").sub(/\.rb\z/, "")
  end
end
