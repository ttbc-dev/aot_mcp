# frozen_string_literal: true

# Compat probe: `Proc#parameters` and `Method#parameters` reflection.
# Blocker items 5/7 (server_context dispatch sites).
p proc { |a, b = 1, c:| }.parameters
p method(:puts).parameters
