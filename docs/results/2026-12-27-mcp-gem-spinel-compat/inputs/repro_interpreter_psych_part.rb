# The same program under `spinel run` (interpreter) and AOT: the interpreter
# does not apply the compiler's bundled-part selection for psych_nodes.rb.
require "psych"
puts defined?(Psych::TreeBuilder).inspect
puts defined?(Psych.parse).inspect
