# Loads Spinel's own bundled Psych node/event package files explicitly for an
# interpreter run (spinel run does not apply the compiler's bundled-part
# selection). This does not modify the mcp gem or any safety check.

require "psych"
base = ENV.fetch("SPINEL_PSYCH_PARTS")
load File.join(base, "psych_nodes.rb")
load File.join(base, "psych_scalar_scanner.rb")
