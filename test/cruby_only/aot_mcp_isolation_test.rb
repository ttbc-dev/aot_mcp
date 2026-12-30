#!/usr/bin/env ruby
# frozen_string_literal: true

# Issue #124 rename identity/isolation controls. Verifies the source tree,
# gemspec, require path and namespace are exactly aot_mcp / AotMCP, that
# no old RubyMCP namespace or ruby_mcp require shim/file is shipped, and
# that aot_mcp coexists with an unrelated ruby_mcp load path/namespace
# without importing it as a production dependency. Plain-Ruby
# assertions, no network and no installed gem required.

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

ROOT = File.expand_path("../..", __dir__)
RUBY_BIN = ENV["RUBY"] && !ENV["RUBY"].empty? ? ENV["RUBY"] : RbConfig.ruby
FAILED = []

def report(name, ok, detail = nil)
  puts format("  %s %s%s", ok ? "ok  " : "FAIL", name, detail && !ok ? " — #{detail}" : "")
  FAILED << name unless ok
end

def run_ruby(args, env = {}, chdir: ROOT)
  clean = { "RUBYLIB" => nil, "RUBYOPT" => nil, "GEM_HOME" => nil, "GEM_PATH" => nil }.merge(env)
  Open3.capture3(clean, RUBY_BIN, *args, chdir: chdir)
end

report("renamed source entry points exist and old paths are absent",
       File.file?(File.join(ROOT, "lib/aot_mcp.rb")) &&
       File.file?(File.join(ROOT, "lib/aot_mcp/version.rb")) &&
       File.file?(File.join(ROOT, "aot_mcp.gemspec")) &&
       !File.exist?(File.join(ROOT, "lib/ruby_mcp.rb")) &&
       !File.exist?(File.join(ROOT, "lib/ruby_mcp")) &&
       !File.exist?(File.join(ROOT, "ruby-mcp.gemspec")))

old_tokens = Dir.glob(File.join(ROOT, "lib/**/*.rb")).sort.filter_map do |path|
  text = File.read(path)
  rel = path.delete_prefix("#{ROOT}/")
  hits = []
  hits << "RubyMCP" if text.include?("RubyMCP")
  hits << "ruby_mcp" if text.include?("ruby_mcp")
  "#{rel}: #{hits.join(',')}" unless hits.empty?
end
report("library source contains no old RubyMCP/ruby_mcp identifiers or shims",
       old_tokens.empty?, old_tokens.join("; "))

allowlist = File.readlines(File.join(ROOT, "packaging/gem_files.txt"), chomp: true)
                .map(&:strip).reject { |line| line.empty? || line.start_with?("#") }
spec = Gem::Specification.load(File.join(ROOT, "aot_mcp.gemspec"))
spec_ok = spec && spec.name == "aot_mcp" &&
          spec.require_paths == ["lib"] &&
          spec.dependencies.empty? &&
          spec.files.sort == allowlist.sort &&
          allowlist.include?("lib/aot_mcp.rb") &&
          allowlist.include?("lib/aot_mcp/version.rb") &&
          allowlist.none? { |rel| rel.include?("ruby_mcp") || rel.include?("ruby-mcp") }
report("gemspec/allowlist expose aot_mcp with no old package files or dependencies",
       spec_ok, spec ? "#{spec.name} deps=#{spec.dependencies.map(&:name).inspect}" : "gemspec failed to load")

out, err, st = run_ruby([
  "--disable-gems", "-I", File.join(ROOT, "lib"), "-e", <<~'CODE'
    require "aot_mcp"
    raise "AotMCP missing" unless defined?(AotMCP) && defined?(AotMCP::Server) && defined?(AotMCP::VERSION)
    raise "RubyMCP unexpectedly defined" if defined?(RubyMCP)
    begin
      require "ruby_mcp"
      raise "old require path unexpectedly succeeded"
    rescue LoadError => e
      raise "old require failed for wrong reason: #{e.message}" unless e.message.include?("ruby_mcp")
    end
    raise "RubyMCP defined after failed old require" if defined?(RubyMCP)
    lib = ENV.fetch("EXPECTED_LIB")
    loaded = $LOADED_FEATURES.select { |f| f.start_with?(lib + File::SEPARATOR) }
    raise "unexpected aot_mcp entry missing: #{loaded.inspect}" unless loaded.include?(File.join(lib, "aot_mcp.rb"))
    raise "old lib file loaded: #{loaded.inspect}" unless loaded.none? { |f| f.match?(%r{/lib/ruby_mcp(?:\.rb)?(?:/|\z)}) }
    puts "SOURCE_REQUIRE_OK #{AotMCP::VERSION}"
  CODE
], { "EXPECTED_LIB" => File.join(ROOT, "lib") })
report("source require aot_mcp defines AotMCP only and old ruby_mcp require fails",
       st.success? && out.strip == "SOURCE_REQUIRE_OK #{File.read(File.join(ROOT, 'lib/aot_mcp/version.rb'))[/VERSION = "([^"]+)"/, 1]}",
       "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")

Dir.mktmpdir("aot-mcp-coexistence") do |dir|
  fixture = File.join(dir, "unrelated")
  FileUtils.mkdir_p(fixture)
  File.write(File.join(fixture, "ruby_mcp.rb"), <<~'FIXTURE')
    module RubyMCP
      UNRELATED_SENTINEL = "unrelated-ruby-mcp-fixture"
    end
  FIXTURE
  out, err, st = run_ruby([
    "--disable-gems", "-I", File.join(ROOT, "lib"), "-I", fixture, "-e", <<~'CODE'
      require "aot_mcp"
      raise "aot_mcp imported unrelated ruby_mcp" if defined?(RubyMCP)
      raise "AotMCP unavailable" unless defined?(AotMCP::Server) && defined?(AotMCP::VERSION)
      require "ruby_mcp"
      raise "unrelated ruby_mcp sentinel missing" unless RubyMCP::UNRELATED_SENTINEL == "unrelated-ruby-mcp-fixture"
      raise "AotMCP broken after unrelated ruby_mcp load" unless AotMCP::Server.respond_to?(:new) && AotMCP::VERSION.is_a?(String)
      puts "COEXISTENCE_OK"
    CODE
  ])
  report("aot_mcp coexists with unrelated ruby_mcp load path without importing it",
         st.success? && out.strip == "COEXISTENCE_OK",
         "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")
end

if FAILED.empty?
  puts "aot_mcp_isolation: PASS"
else
  puts "aot_mcp_isolation: FAIL (#{FAILED.length})"
  exit 1
end
