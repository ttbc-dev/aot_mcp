require "json_schemer"
s = JSONSchemer.schema({"type"=>"integer"})
p s.valid?(1), s.valid?("a")
t = JSONSchemer.schema({"type"=>"string","pattern"=>"^a+$"})
p t.valid?("aa"), t.valid?("b")
