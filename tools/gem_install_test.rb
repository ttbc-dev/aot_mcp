#!/usr/bin/env ruby
# frozen_string_literal: true

# Isolated RubyGem install, consumption, wire-contract, uninstall/
# reinstall and Bundler integration verification (issue #104).
#
#   ruby tools/gem_install_test.rb --gem PATH --repo DIR \
#     [--version V] [--ruby PATH] [--sdk-lib DIR] [--out REPORT.json]
#
# The built .gem is first verified against the repository allowlist,
# metadata, dependencies and license/notice texts by tools/gem_package.rb.
# It is then installed into a throwaway GEM_HOME/GEM_PATH with a clean
# HOME and no source-tree load path. The documented `require "aot_mcp"`
# loading, a reference MCP stdio server built from the installed gem only,
# the authored product wire oracle (tools/verify_session.rb), optional
# pinned real SDK client smoke, uninstall/reinstall, and an offline
# Bundler install from the built gem are all exercised. No development
# dependency or repository load path is used.

require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"
require "time"
require_relative "gem_package"

module GemInstallTest
  SCHEMA = "aot_mcp-gem-install-report/1"
  DEADLINE_SECONDS = 60

  class Error < StandardError; end

  module_function

  def fail!(reason)
    raise Error, reason
  end

  # Guard used by the installed-gem Bundler check: a gem resolved directly
  # from this checkout or its lib/ tree (not a temporary/vendored install
  # directory that happens to live under the repository) is a source leak.
  def source_checkout_path?(loaded_path, repo)
    canonical = ->(path) { File.exist?(path) ? File.realpath(path) : File.expand_path(path) }
    root = canonical.call(repo)
    loaded = canonical.call(loaded_path)
    lib = File.join(root, "lib")
    loaded == root || loaded == lib || loaded.start_with?(lib + File::SEPARATOR)
  end

  def make_env(ruby_bin, gem_home, home, extra = {})
    ruby_dir = File.dirname(ruby_bin)
    {
      "HOME" => home,
      "GEM_HOME" => gem_home,
      "GEM_PATH" => gem_home,
      "PATH" => "#{ruby_dir}:#{ENV.fetch('PATH', '')}",
      "RUBYLIB" => nil,
      "RUBYOPT" => nil,
      "BUNDLE_GEMFILE" => nil,
      "BUNDLE_PATH" => nil,
      "BUNDLE_APP_CONFIG" => nil,
      "RUBYGEMS_GEMDEPS" => nil
    }.merge(extra)
  end

  # Bounded subprocess runner with process-group kill on timeout.
  def run_bounded(env, argv, chdir:, stdin_data: nil, deadline: DEADLINE_SECONDS)
    Dir.mktmpdir("gem-install-cmd") do |dir|
      in_path = File.join(dir, "stdin")
      out_path = File.join(dir, "stdout")
      err_path = File.join(dir, "stderr")
      File.binwrite(in_path, stdin_data.to_s)
      pid = Process.spawn(env, *argv, chdir: chdir, in: in_path, out: out_path,
                          err: err_path, pgroup: true)
      started = Process.clock_gettime(Process::CLOCK_MONOTONIC)
      timed_out = false
      status = nil
      running = true
      begin
        loop do
          done = Process.waitpid2(pid, Process::WNOHANG)
          if done
            status = done[1]
            running = false
            break
          end
          if Process.clock_gettime(Process::CLOCK_MONOTONIC) - started >= deadline
            timed_out = true
            begin
              Process.kill("KILL", -pid)
            rescue Errno::ESRCH, Errno::EPERM
              nil
            end
            status = Process.waitpid2(pid)[1]
            running = false
            break
          end
          sleep 0.02
        end
      ensure
        if running
          begin
            Process.kill("KILL", -pid)
          rescue Errno::ESRCH, Errno::EPERM
            nil
          end
          begin
            Process.waitpid2(pid)
          rescue Errno::ECHILD
            nil
          end
        end
      end
      [File.binread(out_path), File.binread(err_path), status, timed_out]
    end
  end

  def supported_series(repo)
    path = File.join(repo, "docs", "pins", "toolchain.json")
    pins = JSON.parse(File.read(path))
    entries = pins.dig("cruby", "supported_series")
    fail!("cannot determine supported Ruby series from #{path}") unless entries.is_a?(Array) && !entries.empty?
    series = entries.map do |entry|
      fail!("malformed cruby.supported_series entry in #{path}") unless entry.is_a?(Hash)
      value = entry["series"].to_s
      fail!("malformed supported Ruby series #{value.inspect} in #{path}") unless value.match?(/\A\d+\.\d+\z/)
      value
    end
    fail!("duplicate supported Ruby series in #{path}") unless series.uniq.size == series.size
    series.sort
  rescue JSON::ParserError, SystemCallError => e
    fail!("cannot read supported Ruby series from #{path}: #{e.message}")
  end

  def supported_series?(version, series_list)
    version.is_a?(String) &&
      series_list.any? { |series| version.match?(/\A#{Regexp.escape(series)}\.\d+\z/) }
  end

  def command_script(ruby_bin, name)
    path = File.join(File.dirname(ruby_bin), name)
    fail!("RubyGems #{name} executable absent next to #{ruby_bin}") unless File.file?(path)
    path
  end

  def write_installed_consumer_app(repo, dir)
    FileUtils.mkdir_p(File.join(dir, "stdio_server", "tools"))
    server_source = File.read(File.join(repo, "examples", "stdio_server.rb"))
    gem_require = server_source.sub('require_relative "../lib/aot_mcp"', 'require "aot_mcp"')
    if gem_require == server_source || gem_require.include?('require_relative "../lib/aot_mcp"')
      fail!("cannot adapt reference example server to require the installed gem")
    end
    File.write(File.join(dir, "stdio_server.rb"), gem_require)
    Dir.glob(File.join(repo, "examples", "stdio_server", "tools", "*.rb")).sort.each do |src|
      FileUtils.cp(src, File.join(dir, "stdio_server", "tools", File.basename(src)))
    end
    session = File.read(File.join(repo, "examples", "stdio_server", "session.jsonl"))
    File.write(File.join(dir, "session.jsonl"), session)
    File.join(dir, "stdio_server.rb")
  end

  def main(argv)
    opts = { gem: nil, repo: File.expand_path("..", __dir__), version: nil, ruby: nil, sdk_lib: nil, out: nil, sha256: nil, allow_incomplete: false }
    value_flags = {
      "--gem" => :gem, "--repo" => :repo, "--version" => :version,
      "--ruby" => :ruby, "--sdk-lib" => :sdk_lib, "--out" => :out,
      "--sha256" => :sha256
    }
    i = 0
    while i < argv.length
      arg = argv[i]
      if arg == "--allow-incomplete"
        opts[:allow_incomplete] = true
        i += 1
      elsif value_flags.key?(arg)
        value = argv[i + 1]
        fail!("#{arg} requires a value") if value.nil? || value.empty? || value.start_with?("--")
        opts[value_flags[arg]] = value
        i += 2
      else
        fail!("unknown argument #{arg}")
      end
    end
    fail!("--gem is required") if opts[:gem].nil?
    repo = File.expand_path(opts[:repo])
    gem_path = File.expand_path(opts[:gem])
    version = opts[:version] || GemPackage.read_version(repo)
    ruby_bin = opts[:ruby] ? File.expand_path(opts[:ruby]) : RbConfig.ruby
    fail!("ruby executable not found: #{ruby_bin}") unless File.executable?(ruby_bin)
    gem_bin = command_script(ruby_bin, "gem")
    bundle_bin = command_script(ruby_bin, "bundle")
    fail!("gem filename #{File.basename(gem_path)} != aot_mcp-#{version}.gem") unless
      File.basename(gem_path) == "aot_mcp-#{version}.gem"

    checks = {}
    details = {}
    failures = []
    record = lambda do |name, ok, detail = nil|
      checks[name] = ok ? "PASS" : "FAIL"
      failures << "#{name}: #{detail}" unless ok
    end

    Dir.mktmpdir("aot_mcp-gem-install") do |tmp|
      home = File.join(tmp, "home")
      gem_home = File.join(tmp, "gemhome")
      work = File.join(tmp, "work")
      FileUtils.mkdir_p([home, gem_home, work])
      base_env = make_env(ruby_bin, gem_home, home)

      ruby_out, ruby_err, ruby_st, ruby_to = run_bounded(
        base_env, [ruby_bin, "-e", "print RUBY_VERSION"], chdir: work, deadline: 30
      )
      ruby_version = ruby_st.success? ? ruby_out.strip : "unknown"
      details["ruby"] = {
        "version" => ruby_version,
        "description" => ruby_st.success? ? run_bounded(base_env, [ruby_bin, "-e", "print RUBY_DESCRIPTION"], chdir: work, deadline: 30)[0].strip : ruby_err.lines.first.to_s.strip
      }
      series_list = supported_series(repo)
      record.call("supported_cruby_series", ruby_st.success? && !ruby_to && supported_series?(ruby_version, series_list),
                  "version=#{ruby_version.inspect}")

      begin
        verified = GemPackage.verify_gem(
          gem_path, repo: repo, expected_version: version, expected_sha256: opts[:sha256]
        )
        details["gem"] = {
          "filename" => verified.dig("artifact", "filename"),
          "version" => verified.dig("artifact", "version"),
          "sha256" => verified.dig("artifact", "sha256"),
          "bytes" => verified.dig("artifact", "bytes"),
          "files" => verified["files"].size
        }
        record.call("gem_package_verify", true)
      rescue GemPackage::Error => e
        safe_sha = nil
        safe_bytes = nil
        if File.file?(gem_path)
          begin
            safe_sha = GemPackage.sha256_file(gem_path)
            safe_bytes = File.size(gem_path)
          rescue SystemCallError
            safe_sha = nil
            safe_bytes = nil
          end
        end
        details["gem"] = {
          "filename" => File.basename(gem_path),
          "sha256" => safe_sha,
          "bytes" => safe_bytes
        }
        record.call("gem_package_verify", false, e.message)
      end

      unless checks["gem_package_verify"] == "PASS"
        report_doc = build_report(details, checks, ruby_bin)
        write_report(opts[:out], report_doc)
        print_summary(checks, failures, details.dig("ruby", "version"))
        return 1
      end

      # 1. Install the exact built gem into an isolated GEM_HOME.
      out, err, st, to = run_bounded(
        base_env, [ruby_bin, gem_bin, "install", "--local", "--no-document",
                   "--install-dir", gem_home, gem_path],
        chdir: work, deadline: 90
      )
      record.call("isolated_install", st.success? && !to && out.include?("Successfully installed aot_mcp-#{version}"),
                  "exit=#{st.exitstatus.inspect} timeout=#{to} #{err.lines.first&.strip}")

      # 2. Documented require and installed-gem provenance.
      require_code = <<~'RUBY'
        require "aot_mcp"
        raise "version" unless AotMCP::VERSION == ENV.fetch("EXPECTED_VERSION")
        spec = Gem.loaded_specs["aot_mcp"]
        raise "spec missing" unless spec && spec.version.to_s == ENV.fetch("EXPECTED_VERSION")
        raise "unexpected old namespace RubyMCP" if defined?(RubyMCP)
        begin
          require "ruby_mcp"
          raise "unexpected old require path ruby_mcp succeeded"
        rescue LoadError => e
          raise "old require failed for wrong reason: #{e.message}" unless e.message.include?("ruby_mcp")
        end
        raise "old namespace defined after failed require" if defined?(RubyMCP)
        forbidden_lib = File.join(File.expand_path(ENV.fetch("FORBIDDEN_REPO")), "lib")
        raise "source load path leak" if $LOADED_FEATURES.any? { |f| File.expand_path(f).start_with?(forbidden_lib + File::SEPARATOR) }
        raise "installed path mismatch" unless spec.full_gem_path.start_with?(ENV.fetch("EXPECTED_GEM_HOME"))
        unexpected = Gem.loaded_specs.keys.reject do |name|
          ["aot_mcp", "json", "error_highlight", "did_you_mean", "syntax_suggest", "bundler"].include?(name)
        end
        raise "unexpected gems: #{unexpected.inspect}" unless unexpected.empty?
        installed_files = Dir.glob(File.join(spec.full_gem_path, "**", "*"), File::FNM_DOTMATCH)
                             .select { |path| File.file?(path) }
        raise "installed file count mismatch" unless installed_files.size == ENV.fetch("EXPECTED_FILE_COUNT").to_i
        gem_root = File.expand_path(spec.full_gem_path)
        old_files = installed_files.select do |path|
          rel = path.delete_prefix(gem_root + File::SEPARATOR)
          rel.start_with?("lib/ruby_mcp")
        end
        raise "old package files present: #{old_files.inspect}" unless old_files.empty?
        puts "REQUIRE_OK #{AotMCP::VERSION} #{installed_files.size}"
      RUBY
      req_env = base_env.merge(
        "EXPECTED_VERSION" => version,
        "FORBIDDEN_REPO" => repo,
        "EXPECTED_GEM_HOME" => File.realpath(gem_home),
        "EXPECTED_FILE_COUNT" => verified["files"].size.to_s
      )
      out, err, st, to = run_bounded(req_env, [ruby_bin, "-e", require_code], chdir: work, deadline: 30)
      record.call("require_installed_gem", st.success? && !to && out.strip.start_with?("REQUIRE_OK #{version}"),
                  "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")
      details["installed_files_count"] = out.strip.split(" ").last.to_i if st.success?

      # 3. Installed gem metadata/contents come from the installed spec.
      installed_meta_code = <<~'RUBY'
        require "rubygems"
        spec = Gem::Specification.find_by_name("aot_mcp", "= #{ENV.fetch('EXPECTED_VERSION')}")
        require "json"
        print JSON.generate(
          "name" => spec.name,
          "version" => spec.version.to_s,
          "require_paths" => spec.require_paths,
          "required_ruby_version" => spec.required_ruby_version.to_s,
          "licenses" => spec.licenses,
          "metadata" => spec.metadata,
          "files" => spec.files.sort,
          "dependencies" => spec.dependencies.map { |d| [d.name, d.type] }
        )
      RUBY
      out, err, st, to = run_bounded(
        base_env.merge("EXPECTED_VERSION" => version),
        [ruby_bin, "-e", installed_meta_code], chdir: work, deadline: 30
      )
      installed_ok = false
      if st.success? && !to
        meta = JSON.parse(out) rescue nil
        installed_ok = meta.is_a?(Hash) &&
                       meta["name"] == "aot_mcp" &&
                       meta["version"] == version &&
                       meta["require_paths"] == ["lib"] &&
                       meta["required_ruby_version"] == ">= 3.4" &&
                       meta["licenses"].sort == %w[Apache-2.0 MIT] &&
                       meta["dependencies"].empty?
      end
      record.call("installed_metadata", installed_ok, err.lines.first&.strip)

      # 3b. Coexistence with an unrelated ruby_mcp load path/namespace:
      # aot_mcp must load and work independently, must not import the old
      # gem as a production dependency, and must not define RubyMCP.
      unrelated_dir = File.join(tmp, "unrelated-ruby-mcp-load-path")
      FileUtils.mkdir_p(unrelated_dir)
      File.write(File.join(unrelated_dir, "ruby_mcp.rb"), <<~'RUBY')
        module RubyMCP
          UNRELATED_SENTINEL = "unrelated-ruby-mcp-fixture"
        end
      RUBY
      coex_code = <<~'RUBY'
        require "aot_mcp"
        raise "aot_mcp missing" unless defined?(AotMCP::Server)
        raise "aot_mcp imported old namespace" if defined?(RubyMCP)
        require "ruby_mcp"
        raise "unrelated ruby_mcp not loaded" unless RubyMCP::UNRELATED_SENTINEL == "unrelated-ruby-mcp-fixture"
        raise "aot_mcp broken with unrelated ruby_mcp loaded" unless AotMCP::Server && AotMCP::VERSION
        spec = Gem.loaded_specs["aot_mcp"]
        raise "aot_mcp spec missing" unless spec
        dep_names = spec.dependencies.map(&:name)
        raise "aot_mcp must not depend on ruby_mcp: #{dep_names.inspect}" if dep_names.include?("ruby_mcp") || dep_names.include?("ruby-mcp")
        puts "COEXISTENCE_OK #{AotMCP::VERSION}"
      RUBY
      out, err, st, to = run_bounded(
        base_env, [ruby_bin, "-I", unrelated_dir, "-e", coex_code], chdir: work, deadline: 30
      )
      record.call("unrelated_ruby_mcp_coexistence",
                  st.success? && !to && out.strip == "COEXISTENCE_OK #{version}",
                  "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")

      # 4. Reference MCP stdio server from installed gem + authored wire oracle.
      app_dir = File.join(work, "installed-consumer")
      server_path = write_installed_consumer_app(repo, app_dir)
      session = File.read(File.join(app_dir, "session.jsonl"))
      out, err, st, to = run_bounded(
        base_env, [ruby_bin, server_path], chdir: work, stdin_data: session, deadline: 30
      )
      record.call("minimal_stdio_server", st.success? && !to && err.empty? && out.lines.size == 5,
                  "exit=#{st.exitstatus.inspect} timeout=#{to} replies=#{out.lines.size} stderr=#{err.lines.first&.strip}")
      details["stdio_server_replies"] = out.lines.size

      response_path = File.join(tmp, "responses.jsonl")
      File.write(response_path, out)
      verify_out, verify_err, verify_st, verify_to = run_bounded(
        base_env,
        [ruby_bin, File.join(repo, "tools", "verify_session.rb"),
         "--profile", "product", File.join(app_dir, "session.jsonl"), response_path],
        chdir: work, deadline: 30
      )
      record.call("wire_contract_oracle", verify_st.success? && !verify_to,
                  "exit=#{verify_st.exitstatus.inspect} #{(verify_err + verify_out).lines.last&.strip}")
      details["wire_oracle"] = verify_st.success? && !verify_to ? "PASS" : "FAIL"

      # 5. Optional pinned real SDK client smoke against the same gem server.
      # The SDK harness dependency may live under the operator's real user
      # gem directory (for example `gem install --user-install`); resolve
      # the target CRuby's host Gem.path with the real host HOME so that
      # directory is found. These host paths are exposed only to this SDK
      # smoke process, never to the isolated gem install/require/Bundler
      # checks above or below.
      sdk_lib = opts[:sdk_lib] && File.expand_path(opts[:sdk_lib])
      if sdk_lib && !File.directory?(sdk_lib)
        record.call("real_sdk_client", false, "--sdk-lib is absent or not a directory")
        details["real_sdk_client"] = "FAIL (supplied --sdk-lib is absent or not a directory)"
      elsif sdk_lib
        host_home = ENV["HOME"].to_s
        if host_home.empty?
          begin
            host_home = Dir.home
          rescue ArgumentError => e
            fail!("cannot determine host HOME for SDK harness gem discovery: #{e.message}")
          end
        end
        host_env = base_env.merge(
          "HOME" => host_home, "GEM_HOME" => nil, "GEM_PATH" => nil,
          "RUBYOPT" => nil, "RUBYLIB" => nil
        )
        host_out, host_err, host_st, host_to = run_bounded(
          host_env,
          [ruby_bin, "-e", 'print Gem.path.join(File::PATH_SEPARATOR)'],
          chdir: work, deadline: 30
        )
        host_paths = host_out.split(File::PATH_SEPARATOR)
                             .reject(&:empty?)
                             .reject { |path| path == gem_home || path.start_with?("#{home}#{File::SEPARATOR}") }
                             .uniq
        if !host_st.success? || host_to || host_paths.empty?
          record.call("real_sdk_client", false,
                      "cannot resolve target Ruby host gem paths: exit=#{host_st.exitstatus.inspect} " \
                      "timeout=#{host_to} #{host_err.lines.first&.strip}")
        else
          sdk_gem_path = ([gem_home] + host_paths).uniq.join(File::PATH_SEPARATOR)
          sdk_env = base_env.merge("GEM_PATH" => sdk_gem_path)
          sdk_out, sdk_err, sdk_st, sdk_to = run_bounded(
            sdk_env,
            [ruby_bin, "-I", sdk_lib, File.join(repo, "test", "cruby_only", "sdk_client_smoke.rb"),
             "--runtime", "cruby", "--server", server_path, "--server-version", version],
            chdir: work, deadline: 60
          )
          record.call("real_sdk_client", sdk_st.success? && !sdk_to,
                      "exit=#{sdk_st.exitstatus.inspect} #{(sdk_err + sdk_out).lines.last&.strip}")
        end
      else
        checks["real_sdk_client"] = "NOT RUN"
        details["real_sdk_client"] = "NOT RUN (--sdk-lib absent)"
      end

      # 6. Uninstall removes the gem and require fails; reinstall restores it.
      out, err, st, to = run_bounded(
        base_env, [ruby_bin, gem_bin, "uninstall", "aot_mcp", "-v", version, "-a", "-x"],
        chdir: work, deadline: 60
      )
      record.call("uninstall", st.success? && !to && out.include?("Successfully uninstalled aot_mcp-#{version}"),
                  "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")
      out, err, st, to = run_bounded(base_env, [ruby_bin, "-e", 'require "aot_mcp"'], chdir: work, deadline: 30)
      record.call("require_fails_after_uninstall", !st.success? && !to && err.include?("LoadError"),
                  "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")
      out, err, st, to = run_bounded(
        base_env, [ruby_bin, gem_bin, "install", "--local", "--no-document",
                   "--install-dir", gem_home, gem_path],
        chdir: work, deadline: 90
      )
      reinstall_ok = st.success? && !to && out.include?("Successfully installed aot_mcp-#{version}")
      if reinstall_ok
        out, err, st, to = run_bounded(req_env, [ruby_bin, "-e", require_code], chdir: work, deadline: 30)
        reinstall_ok = st.success? && !to && out.strip.start_with?("REQUIRE_OK #{version}")
      end
      record.call("reinstall", reinstall_ok, "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")

      # 7. Offline Bundler integration from the exact built gem.
      gem_repo = File.join(tmp, "gem-repo")
      FileUtils.mkdir_p(File.join(gem_repo, "gems"))
      FileUtils.cp(gem_path, File.join(gem_repo, "gems", File.basename(gem_path)))
      index_out, index_err, index_st, index_to = run_bounded(
        base_env, [ruby_bin, gem_bin, "generate_index"], chdir: gem_repo, deadline: 60
      )
      record.call("bundler_local_index", index_st.success? && !index_to,
                  "exit=#{index_st.exitstatus.inspect} #{(index_err + index_out).lines.first&.strip}")
      if checks["bundler_local_index"] == "PASS"
        bundle_proj = File.join(tmp, "bundle-proj")
        FileUtils.mkdir_p(bundle_proj)
        File.write(File.join(bundle_proj, "Gemfile"),
                   "source \"file://#{gem_repo}\"\ngem \"aot_mcp\", \"= #{version}\"\n")
        bundle_gem_home = File.join(tmp, "bundle-gemhome")
        FileUtils.mkdir_p(bundle_gem_home)
        bundle_env = make_env(
          ruby_bin, bundle_gem_home, home,
          "BUNDLE_GEMFILE" => File.join(bundle_proj, "Gemfile"),
          "BUNDLE_PATH" => File.join(bundle_proj, "vendor", "bundle"),
          "BUNDLE_APP_CONFIG" => File.join(bundle_proj, ".bundle")
        )
        out, err, st, to = run_bounded(
          bundle_env, [ruby_bin, bundle_bin, "install"],
          chdir: bundle_proj, deadline: 90
        )
        record.call("bundler_install", st.success? && !to && out.include?("Bundle complete!"),
                    "exit=#{st.exitstatus.inspect} timeout=#{to} #{err.lines.first&.strip}")
        if st.success? && !to
          bundle_run_code = <<~'RUBY'
            require ENV.fetch("GEM_INSTALL_TEST_TOOL")
            require "aot_mcp"
            raise "version" unless AotMCP::VERSION == ENV.fetch("EXPECTED_VERSION")
            path = Gem.loaded_specs["aot_mcp"].full_gem_path
            if GemInstallTest.source_checkout_path?(path, ENV.fetch("FORBIDDEN_REPO"))
              raise "bundler used source checkout"
            end
            raise "bundler path not vendored" unless path.start_with?(ENV.fetch("EXPECTED_BUNDLE_PATH"))
            puts "BUNDLER_REQUIRE_OK #{AotMCP::VERSION}"
          RUBY
          bundle_run_env = bundle_env.merge(
            "EXPECTED_VERSION" => version,
            "FORBIDDEN_REPO" => repo,
            "GEM_INSTALL_TEST_TOOL" => File.expand_path(__FILE__),
            "EXPECTED_BUNDLE_PATH" => File.realpath(File.join(bundle_proj, "vendor", "bundle"))
          )
          out, err, st, to = run_bounded(
            bundle_run_env,
            [ruby_bin, bundle_bin, "exec", ruby_bin, "-e", bundle_run_code],
            chdir: bundle_proj, deadline: 60
          )
          record.call("bundler_require", st.success? && !to && out.strip == "BUNDLER_REQUIRE_OK #{version}",
                      "exit=#{st.exitstatus.inspect} #{err.lines.first&.strip}")
        else
          checks["bundler_require"] = "FAIL"
          failures << "bundler_require: bundler install failed"
        end
      else
        checks["bundler_install"] = "FAIL"
        checks["bundler_require"] = "FAIL"
        failures << "bundler_install: local gem index generation failed"
      end
    end

    report_doc = build_report(details, checks, ruby_bin)
    write_report(opts[:out], report_doc)
    print_summary(checks, failures, details.dig("ruby", "version"))
    return 1 unless failures.empty?
    return 0 if checks.values.all? { |v| v == "PASS" }
    opts[:allow_incomplete] ? 0 : 1
  rescue Error => e
    warn "gem-install-test: FAIL - #{e.message}"
    1
  end

  def build_report(details, checks, ruby_bin)
    verdict = if checks.values.all? { |v| v == "PASS" }
                "PASS"
              elsif checks.values.any? { |v| v == "FAIL" }
                "FAIL"
              else
                "INCOMPLETE"
              end
    {
      "schema" => SCHEMA,
      "kind" => "verification",
      "recorded_at" => Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ"),
      "ruby_bin_kind" => File.basename(ruby_bin),
      "details" => details,
      "checks" => checks,
      "verdict" => verdict
    }
  end

  def write_report(path, doc)
    return if path.nil? || path.empty?
    path = File.expand_path(path)
    FileUtils.mkdir_p(File.dirname(path))
    tmp = "#{path}.tmp.#{Process.pid}"
    File.write(tmp, JSON.pretty_generate(doc) + "\n")
    File.rename(tmp, path)
  ensure
    FileUtils.rm_f(tmp) if defined?(tmp) && tmp && File.exist?(tmp)
  end

  def print_summary(checks, failures, ruby_version)
    checks.each { |name, status| puts format("%-7s %s", status, name) }
    failures.each { |failure| warn "gem-install-test: FAIL - #{failure}" }
    if failures.empty? && checks.values.all? { |v| v == "PASS" }
      puts "gem-install-test: PASS (#{checks.size} checks; ruby #{ruby_version})"
    elsif failures.empty?
      not_run = checks.select { |_name, status| status == "NOT RUN" }.keys
      passed = checks.values.count("PASS")
      puts "gem-install-test: INCOMPLETE (#{passed}/#{checks.size} checks PASS; " \
           "NOT RUN: #{not_run.join(', ')}; ruby #{ruby_version})"
    else
      puts "gem-install-test: FAIL (#{failures.size} failure(s); ruby #{ruby_version})"
    end
  end
end

if __FILE__ == $PROGRAM_NAME
  exit GemInstallTest.main(ARGV.dup)
end
