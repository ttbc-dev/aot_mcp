# frozen_string_literal: true
fiber = Fiber.new do |initial|
  values = [initial]
  values << Fiber.yield(values.length)
  values << Fiber.yield(values.length)
  values
end
first = fiber.resume(10)
second = fiber.resume(20)
final = fiber.resume(30)
puts "first=#{first} second=#{second} final=#{final.join(',')} alive=#{fiber.alive?}"
