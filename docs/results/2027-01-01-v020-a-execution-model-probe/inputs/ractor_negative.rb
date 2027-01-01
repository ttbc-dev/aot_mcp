# frozen_string_literal: true
available = false
begin
  Ractor.new { 1 }
  available = true
rescue NameError
  available = false
end
puts "ractor_available=#{available}"
