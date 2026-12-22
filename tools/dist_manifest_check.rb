# frozen_string_literal: true

# Build-manifest binding check (M3-B #61, extended M3-C #62). Re-derives
# the identity of an extracted candidate package from the harness side
# and refuses a mismatched artifact: a stale, swapped or foreign package
# fails the gate instead of being verified. Parsed with the harness
# CRuby's JSON — never with text matching (AGENTS.md: wire checks are
# JSON, never Hash#inspect).
#
#   ruby tools/dist_manifest_check.rb --package-manifest PATH \
#     --artifact-name NAME --binary-sha256 SHA \
#     --source-tree-sha256 SHA \
#     --os OS --arch ARCH --pins docs/pins/toolchain.json \
#     [--expected-version VERSION] [--expected-commit SHA] \
#     [--candidate-manifest PATH --candidate-system S --candidate-machine M]
#
# Checks (each must hold, else exit 1 with a named reason):
#   - manifest schema is ruby-mcp-dist-manifest/1, kind "build", with
#     the full required field set and no unexpected top-level fields
#   - artifact.name == <tarball basename minus .tar.gz> and internally
#     consistent with artifact.version/target os/arch
#   - artifact.version == --expected-version when given
#   - binary_sha256 == SHA256 of the extracted binary
#   - source.source_tree_sha256 == SHA256 of the extracted Ruby source
#     tree (lib/** + examples/**, sorted "sha256  path" lines)
#   - target os/arch == the verifying host (uname -s/-m, lowercase)
#   - toolchain pin_ref/pin_commit == pins spinel.ref/commit, the
#     compiler --version output carries the pinned short commit id, and
#     toolchain.resolved_bin_sha256 is a 64-hex SHA256
#   - pins block equals the values parsed from docs/pins/toolchain.json
#   - source.git_commit is a full 40-hex SHA and source.tree_clean is true
#   - with --expected-commit given: source.git_commit equals it
#   - with --candidate-manifest given: the external candidate manifest
#     (issue #62) binds the same binary, source tree, source commit,
#     version, platform and pins (tools/dist_candidate_check.rb)
#
# Boundary: this package manifest lives INSIDE the package. It detects a
# tampered binary or source tree against an intact manifest, but not an
# attacker who rewrites both content and manifest — that is the external
# candidate manifest + tarball SHA256 binding owned by #62.

require "json"
require_relative "dist_candidate_check"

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

def expect_hash(value, label)
  fail_with("#{label} must be an object") unless value.is_a?(Hash)
  value
end

def expect_string(value, label, non_empty: true)
  ok = value.is_a?(String) && (!non_empty || !value.empty?)
  fail_with("#{label} must be a#{non_empty ? ' non-empty' : ''} string") unless ok
  value
end

def expect_sha(value, label)
  unless value.is_a?(String) && value.match?(/\A[0-9a-f]{64}\z/)
    fail_with("#{label} missing or malformed")
  end
  value
end

def expect_commit(value, label)
  unless value.is_a?(String) && value.match?(/\A[0-9a-f]{40}\z/)
    fail_with("#{label} missing or malformed")
  end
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
expected_version = opt(argv, "--expected-version")
candidate_manifest = opt(argv, "--candidate-manifest")
candidate_system = opt(argv, "--candidate-system")
candidate_machine = opt(argv, "--candidate-machine")
fail_with("missing required options") unless pkg_path && artifact_name && binary_sha && source_tree_sha && os && arch && pins_path

begin
  pkg = DistCandidate.parse_json(pkg_path, "package manifest")
rescue DistCandidate::Error => e
  fail_with(e.message)
end

# Strict package manifest schema: required keys, types, no unexpected
# top-level fields (a malformed or substituted manifest must fail
# structurally, not be partially trusted).
required_top = %w[schema kind recorded_at artifact source toolchain target pins binary_sha256]
missing_top = required_top - pkg.keys
fail_with("package manifest missing field(s): #{missing_top.join(', ')}") unless missing_top.empty?
extra_top = pkg.keys - required_top
fail_with("package manifest has unexpected field(s): #{extra_top.sort.join(', ')}") unless extra_top.empty?

fail_with("schema #{pkg['schema'].inspect} is not ruby-mcp-dist-manifest/1") unless pkg["schema"] == "ruby-mcp-dist-manifest/1"
fail_with("kind #{pkg['kind'].inspect} is not \"build\"") unless pkg["kind"] == "build"
expect_string(pkg["recorded_at"], "recorded_at")

artifact = expect_hash(pkg["artifact"], "artifact")
%w[name version version_source].each do |k|
  fail_with("artifact missing field: #{k}") unless artifact.key?(k)
  expect_string(artifact[k], "artifact.#{k}")
end
extra_artifact = artifact.keys - %w[name version version_source]
fail_with("artifact has unexpected field(s): #{extra_artifact.sort.join(', ')}") unless extra_artifact.empty?

source = expect_hash(pkg["source"], "source")
%w[git_commit tree_clean server_source library_sources source_tree_sha256].each do |k|
  fail_with("source missing field: #{k}") unless source.key?(k)
end
extra_source = source.keys - %w[git_commit tree_clean server_source library_sources source_tree_sha256]
fail_with("source has unexpected field(s): #{extra_source.sort.join(', ')}") unless extra_source.empty?
commit = expect_commit(source["git_commit"], "source.git_commit")
expect_string(source["server_source"], "source.server_source")
expect_string(source["library_sources"], "source.library_sources")
expect_sha(source["source_tree_sha256"], "source.source_tree_sha256")
fail_with("source.tree_clean is not true") unless source["tree_clean"] == true

toolchain = expect_hash(pkg["toolchain"], "toolchain")
%w[pin_ref pin_commit resolved_bin resolved_bin_sha256 version_output compile_command].each do |k|
  fail_with("toolchain missing field: #{k}") unless toolchain.key?(k)
  expect_string(toolchain[k], "toolchain.#{k}")
end
extra_toolchain = toolchain.keys - %w[pin_ref pin_commit resolved_bin resolved_bin_sha256 version_output compile_command]
fail_with("toolchain has unexpected field(s): #{extra_toolchain.sort.join(', ')}") unless extra_toolchain.empty?

target = expect_hash(pkg["target"], "target")
%w[os arch file_type].each do |k|
  fail_with("target missing field: #{k}") unless target.key?(k)
  expect_string(target[k], "target.#{k}")
end
extra_target = target.keys - %w[os arch file_type]
fail_with("target has unexpected field(s): #{extra_target.sort.join(', ')}") unless extra_target.empty?

pkg_pins = expect_hash(pkg["pins"], "pins")
pin_keys = %w[protocol_revision cruby_development cruby_minimum_series spinel_commit]
missing_pins = pin_keys - pkg_pins.keys
fail_with("pins missing field(s): #{missing_pins.join(', ')}") unless missing_pins.empty?
extra_pins = pkg_pins.keys - pin_keys
fail_with("pins has unexpected field(s): #{extra_pins.sort.join(', ')}") unless extra_pins.empty?

expect_sha(pkg["binary_sha256"], "binary_sha256")

fail_with("artifact.name #{artifact['name'].inspect} != #{artifact_name.inspect}") unless artifact["name"] == artifact_name
expected_name = "mcp-example-server-#{artifact['version']}-#{target['os']}-#{target['arch']}"
fail_with("artifact.name #{artifact['name'].inspect} is inconsistent with version/os/arch (#{expected_name.inspect})") unless artifact["name"] == expected_name
if expected_version && artifact["version"] != expected_version
  fail_with("artifact.version #{artifact['version'].inspect} != expected version #{expected_version.inspect}")
end
fail_with("binary_sha256 #{pkg['binary_sha256'].inspect} != extracted #{binary_sha}") unless pkg["binary_sha256"] == binary_sha
unless source["source_tree_sha256"] == source_tree_sha
  fail_with("source_tree_sha256 #{source['source_tree_sha256'].inspect} != extracted #{source_tree_sha} — packaged Ruby source is not bound to the manifest")
end

fail_with("target os #{target['os'].inspect} != #{os.inspect}") unless target["os"] == os
fail_with("target arch #{target['arch'].inspect} != #{arch.inspect}") unless target["arch"] == arch

begin
  pins = DistCandidate.parse_json(pins_path, "pins file")
  expected_pins = DistCandidate.expected_pins(pins_path)
rescue DistCandidate::Error => e
  fail_with(e.message)
end
pin_commit = pins.dig("spinel", "commit")
pin_ref = pins.dig("spinel", "ref")
fail_with("toolchain.pin_commit missing") unless toolchain["pin_commit"].is_a?(String)
unless toolchain["pin_commit"] == pin_commit
  fail_with("toolchain.pin_commit #{toolchain['pin_commit'].inspect} != pins spinel.commit #{pin_commit.inspect} — stale or unpinned compiler")
end
fail_with("toolchain.pin_ref #{toolchain['pin_ref'].inspect} != pins spinel.ref #{pin_ref.inspect}") unless toolchain["pin_ref"] == pin_ref
# The compiler's actual --version output must carry the pinned short
# commit id (the cross-platform identity witness: the compiled binary's
# SHA differs per platform build of the same commit, so the version
# string, not a single hash, is the identity).
version_output = toolchain["version_output"].to_s
pin_short = pin_commit.to_s[0, 8]
unless version_output.include?(pin_short)
  fail_with("toolchain.version_output #{version_output.inspect} does not carry pinned commit #{pin_short} — unpinned or old compiler")
end
expect_sha(toolchain["resolved_bin_sha256"], "toolchain.resolved_bin_sha256")

# The package manifest's pins block must agree with the pins file (a
# manifest claiming another protocol revision or CRuby series is stale or
# hand-edited).
{
  "protocol_revision" => expected_pins["protocol_revision"],
  "cruby_development" => expected_pins["cruby_development"],
  "cruby_minimum_series" => expected_pins["cruby_minimum_series"],
  "spinel_commit" => expected_pins["spinel_commit"]
}.each do |key, want|
  unless pkg_pins[key] == want
    fail_with("pins.#{key} #{pkg_pins[key].inspect} != pins file #{want.inspect} — stale or substituted manifest")
  end
end

if expected_commit
  fail_with("source.git_commit #{commit} != expected commit #{expected_commit} — artifact built from a different source revision") unless commit == expected_commit
end

if candidate_manifest
  fail_with("--candidate-manifest requires --candidate-system and --candidate-machine") unless candidate_system && candidate_machine
  begin
    DistCandidate.validate_manifest(
      candidate_manifest, pins_path,
      version: artifact["version"], system: candidate_system, machine: candidate_machine,
      binary_sha256: binary_sha, source_tree_sha256: source_tree_sha, source_git_commit: commit
    )
  rescue DistCandidate::Error => e
    fail_with("candidate manifest: #{e.message}")
  end
end

puts "dist-manifest-check: PASS (artifact #{artifact_name}, binary #{binary_sha[0, 12]}…, commit #{commit[0, 12]}, spinel #{pin_commit[0, 12]})"
