# frozen_string_literal: true
require "openssl"
ctx = OpenSSL::SSL::SSLContext.new
digest = OpenSSL::Digest::SHA256.hexdigest("abc")
puts "ctx=#{!ctx.nil?} digest_ok=#{digest == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"}"
