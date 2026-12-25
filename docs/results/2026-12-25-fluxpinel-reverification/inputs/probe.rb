def check(label)
  r = begin
    yield
  rescue Exception => e
    "#{e.class}: #{e.message}"
  end
  puts "#{label}: #{r.inspect}"
end
check("eval") { eval("1+1") }
check("define_method") { Class.new { define_method(:x) { 42 } }.new.x }
check("method_missing") { Class.new { def method_missing(m,*a); m == :foo ? 7 : super; end }.new.foo }
check("binding") { b = binding; eval("x = 5", b); eval("x", b) }
check("ObjectSpace.each_object") { ObjectSpace.each_object(Class).first }
check("ObjectSpace.memsize_of") { ObjectSpace.memsize_of("a") rescue $!.class }
check("TracePoint defined?") { defined?(TracePoint) }
check("TracePoint.new") { tp = TracePoint.new(:call) {}; tp.class }
check("set_trace_func") { defined?(set_trace_func) }
check("Thread.new") { Thread.new { 1 }.value }
check("Fiber") { Fiber.new { Fiber.yield 3 }.resume }
check("Ractor") { defined?(Ractor) }
check("Thread::Backtrace::Location") { caller_locations(0,1).first.class }
check("require json") { require "json"; JSON.generate({a: 1}) }
check("require openssl") { require "openssl"; OpenSSL::Digest::SHA256.hexdigest("a")[0,8] }
check("require net/http") { require "net/http"; Net::HTTP.class.name }
check("require psych") { require "psych"; [Psych.respond_to?(:parse), defined?(Psych::TreeBuilder).inspect] }
check("require yaml") { require "yaml"; YAML.safe_load("a: 1").inspect }
check("require ipaddr") { require "ipaddr"; IPAddr.new("127.0.0.1").to_s }
check("require bigdecimal") { require "bigdecimal"; BigDecimal("1.5").to_s }
check("require securerandom") { require "securerandom"; SecureRandom.hex(4).length }
check("require set") { require "set"; Set[1,2].size }
check("require monitor") { require "monitor"; Monitor.new.class }
check("IO.select") { require "socket"; IO.select([], [], [], 0) }
check("Process.spawn") { Process.spawn("true").class }
check("fork") { defined?(Process.fork) }
check("load a file") do
  path = File.join(ENV.fetch("TMPDIR", "/tmp"), "ruby_mcp_fp_probe_loaded.rb")
  File.write(path, "LOADED = 1")
  load path
  defined?(LOADED)
end
check("__dir__") { __dir__ }
check("Singleton") { require "singleton"; Class.new { include Singleton }.instance.class }
