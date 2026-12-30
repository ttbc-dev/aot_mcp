# frozen_string_literal: true
require "socket"
server = TCPServer.new("127.0.0.1", 0)
port = server.addr[1]
t = Thread.new do
  client = server.accept
  client.write("hi\n")
  client.close
end
sock = TCPSocket.new("127.0.0.1", port)
puts "socket=#{sock.gets.inspect}"
sock.close
server.close
t.join
