# frozen_string_literal: true

# Compat probe: `Dir[]` glob used for version-file discovery (regexp_parser
# bootstrap cluster). Blocker item 8 family.
puts Dir["fixtures/*.rb", base: __dir__].sort.inspect
