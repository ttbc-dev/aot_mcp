# frozen_string_literal: true

# Build-manifest binding check (M3-B, issue #61). Re-derives the
# identity of an extracted candidate package from the harness side and
# refuses a mismatched artifact: a stale, swapped or foreign package
# fails the gate instead of being verified. Parsed with the harness
# CRuby's JSON — never with text matching (AGENTS.md: wire checks are
# JSON, never Hash#inspect).
#
#   ruby tools/dist_manifest_check.rb --package-manifest PATH \
#     --artifact-name NAME --binary-sha256 SHA \
#     --source-tree-sha256 SHA \
#     --os OS --arch ARCH --pins docs/pins/toolchain.json \
#     [--expected-commit SHA]
#
# Checks (each must hold, else exit 1 with a named reason):
#   - manifest schema is ruby-mcp-dist-manifest/1, kind "build"
#   - artifact.name == <tarball basename minus .tar.gz>
#     (encodes RubyMCP::VERSION and the os/arch at build time)
#   - binary_sha256 == SHA256 of the extracted binary
#   - source.source_tree_sha256 == SHA256 of the extracted Ruby source
#     tree (lib/** + examples/**, sorted "sha256  path" lines) — the
#     packaged source cruby-source executes is bound to the manifest too
#   - target os/arch == the verifying host (uname -s/-m, lowercase)
#   - toolchain.pin_commit == spinel.commit in docs/pins/toolchain.json
#     (an artifact built by an unpinned or old compiler cannot pass)
#   - source.git_commit is a full 40-hex SHA and source.tree_clean is true
#   - with --expected-commit given: source.git_commit equals it (an
#     artifact built from a different commit of the same version/pin is
#     refused; cross-checkout verification of a past candidate is #62's
#     explicit policy decision)
#
# Boundary: this manifest lives INSIDE the package. It detects a tampered
# binary or source tree against an intact manifest, but not an attacker
# who rewrites both content and manifest — that is the external tarball
# SHA256 binding owned by #62.

require "json"

def fail_with(reason)
  warn "dist-manifest-check: FAIL - #{reason}"
  exit 1
end

def opt(argv, flag)
  i = argv.index(flag)
  return nil unless i
  value = argv[i + 1]
  fail_with("#{flag} requires a value") unless value
  value
end

argv = ARGV.dup
pkg_path = opt(argv, "--package-manifest")
artifact_name = opt(argv, "--artifact-name")
binary_sha = opt(argv, "--binary-sha256")
source_tree_sha = opt(argv, "--source-tree-sha256")
os = opt(argv, "--os")
arch = opt(argv, "--arch")
pins_path = opt(argv, "--pins")
expected_commit = opt(argv, "--expected-commit")
fail_with("missing required options") unless pkg_path && artifact_name && binary_sha && source_tree_sha && os && arch && pins_path

pkg = JSON.parse(File.read(pkg_path))
fail_with("schema #{pkg['schema'].inspect} is not ruby-mcp-dist-manifest/1") unless pkg["schema"] == "ruby-mcp-dist-manifest/1"
fail_with("kind #{pkg['kind'].inspect} is not \"build\"") unless pkg["kind"] == "build"

fail_with("artifact.name #{pkg.dig('artifact', 'name').inspect} != #{artifact_name.inspect}") unless pkg.dig("artifact", "name") == artifact_name
fail_with("binary_sha256 #{pkg['binary_sha256'].inspect} != extracted #{binary_sha}") unless pkg["binary_sha256"] == binary_sha
unless pkg.dig("source", "source_tree_sha256") == source_tree_sha
  fail_with("source_tree_sha256 #{pkg.dig('source', 'source_tree_sha256').inspect} != extracted #{source_tree_sha} — packaged Ruby source is not bound to the manifest")
end

target = pkg["target"]
fail_with("target os #{target&.[]('os').inspect} != #{os.inspect}") unless target.is_a?(Hash) && target["os"] == os
fail_with("target arch #{target&.[]('arch').inspect} != #{arch.inspect}") unless target.is_a?(Hash) && target["arch"] == arch

pins = JSON.parse(File.read(pins_path))
pin_commit = pins.dig("spinel", "commit")
pin_ref = pins.dig("spinel", "ref")
fail_with("toolchain.pin_commit missing") unless pkg.dig("toolchain", "pin_commit").is_a?(String)
unless pkg.dig("toolchain", "pin_commit") == pin_commit
  fail_with("toolchain.pin_commit #{pkg.dig('toolchain', 'pin_commit').inspect} != pins spinel.commit #{pin_commit.inspect} — stale or unpinned compiler")
end
fail_with("toolchain.pin_ref #{pkg.dig('toolchain', 'pin_ref').inspect} != pins spinel.ref #{pin_ref.inspect}") unless pkg.dig("toolchain", "pin_ref") == pin_ref
# The compiler's actual --version output must carry the pinned short
# commit id (the cross-platform identity witness: the compiled binary's
# SHA differs per platform build of the same commit, so the version
# string, not a single hash, is the identity). package.sh refuses a
# compiler whose version does not carry it; re-checked here so a
# hand-edited manifest cannot claim the pin with a foreign compiler.
version_output = pkg.dig("toolchain", "version_output").to_s
pin_short = pin_commit.to_s[0, 8]
unless version_output.include?(pin_short)
  fail_with("toolchain.version_output #{version_output.inspect} does not carry pinned commit #{pin_short} — unpinned or old compiler")
end
resolved_sha = pkg.dig("toolchain", "resolved_bin_sha256").to_s
unless resolved_sha.match?(/\A[0-9a-f]{64}\z/)
  fail_with("toolchain.resolved_bin_sha256 missing or malformed")
end

source = pkg["source"]
commit = source&.[]("git_commit")
fail_with("source.git_commit missing") unless commit.is_a?(String) && commit.match?(/\A[0-9a-f]{40}\z/)
fail_with("source.tree_clean is not true") unless source["tree_clean"] == true
if expected_commit
  fail_with("source.git_commit #{commit} != expected commit #{expected_commit} — artifact built from a different source revision") unless commit == expected_commit
end

puts "dist-manifest-check: PASS (artifact #{artifact_name}, binary #{binary_sha[0, 12]}…, commit #{commit[0, 12]}, spinel #{pin_commit[0, 12]})"
