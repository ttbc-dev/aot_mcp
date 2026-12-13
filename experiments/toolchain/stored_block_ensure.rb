# Ported verbatim from shimpeiws/spike-spinel-devflow
# probes/spinel_semantics/triage/stored_block_ensure.rb (repo pinned per
# docs/results/2026-12-13-toolchain-candidate.md). I02 repro: a stored,
# later-called block containing begin/ensure + FileUtils cleanup — the
# recorded defect was incompatible generated C return/value types
# (COMPILE-FAIL) on pin 112bae85.
require "fileutils"
$blocks = []
def register(&block)
  $blocks << block
end
register do
  directory = "triage-temp-#{Process.pid}"
  FileUtils.mkdir_p(directory)
  begin
    File.write(File.join(directory, "f"), "c")
  ensure
    FileUtils.remove_entry(directory)
  end
end
$blocks.each { |block| block.call }
puts "clean"
