# frozen_string_literal: true

# Compat probe: `.new` on a control-flow-expression receiver (`case…end.new`).
# Blocker item 7 (regexp_parser validation_error.rb).
klass = case true
        when true then String
        else Array
        end.new
puts klass.length
