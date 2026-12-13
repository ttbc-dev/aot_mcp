# frozen_string_literal: true

# Compat probe: the json_schemer/SDK-closure packages that were absent at
# the old pin — bigdecimal (was a C ext), ipaddr, psych, monitor,
# net/http, openssl, set, uri. Blocker item 6.
require "bigdecimal"
require "ipaddr"
require "psych"
require "monitor"
require "net/http"
require "openssl"
require "set"
require "uri"
puts BigDecimal("1.5") + 1
puts IPAddr.new("10.0.0.1").inspect
puts Psych.respond_to?(:safe_load)
puts Psych.respond_to?(:parse)
puts Monitor.new.class
puts URI("https://x.test/a").host
puts OpenSSL::Digest::SHA256.hexdigest("x")[0, 8]
