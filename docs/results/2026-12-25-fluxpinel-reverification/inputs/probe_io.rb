require "json"
def check(l); r = begin; yield; rescue Exception => e; "#{e.class}: #{e.message}"; end; puts "#{l}: #{r.inspect}"; end
check("IO#read_nonblock") { r,w = IO.pipe; w.write("x"); r.read_nonblock(1) }
check("IO#write_nonblock") { r,w = IO.pipe; w.write_nonblock("x") }
check("IO#wait_readable") { IO.pipe[0].respond_to?(:wait_readable) }
check("IO.select") { IO.select([], [], [], 0) }
check("STDIN sync") { $stdin.sync }
check("stdin readpartial") { r,w=IO.pipe; w.write("z"); w.close; r.readpartial(1) }
check("File.write/read") do
  path = File.join(ENV.fetch("TMPDIR", "/tmp"), "ruby_mcp_fp_io_probe.txt")
  File.write(path, "hi")
  File.read(path)
end
check("Process.spawn+waitpid2") { pid = Process.spawn("true"); Process.waitpid2(pid)[1].class }
check("Open3") { require "open3"; Open3.capture3("echo", "hi").first.strip }
check("Net::HTTP defined") { require "net/http"; Net::HTTP.instance_methods.include?(:get) }
check("OpenSSL::X509") { require "openssl"; defined?(OpenSSL::X509::Certificate) }
check("Digest::SHA256") { require "digest"; Digest::SHA256.hexdigest("a")[0,8] }
check("SecureRandom") { require "securerandom"; SecureRandom.hex(4).length }
check("StringIO") { require "stringio"; StringIO.new("a").gets }
check("Zlib") { require "zlib"; Zlib::Deflate.deflate("a").bytesize > 0 }
