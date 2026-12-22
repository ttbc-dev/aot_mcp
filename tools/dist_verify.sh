#!/usr/bin/env bash
# Product build-once-verify-many orchestrator (M3-B, issue #61; frozen
# contract docs/m3-distribution-contract.md). Verifies ONE product dist
# tarball across the M3-B checks and writes a verification manifest.json
# binding each result to the artifact's SHA256 — the "same artifact"
# proof the contract requires. A missing artifact is an explicit FAIL
# here (CI contract); the local NOT RUN semantics live in `make dist` /
# tools/dist_require.sh.
#
#   dist_verify.sh <tarball> [--out DIR]
#
# Checks (all against the same tarball / its extracted tree):
#   build-manifest  package manifest.json binding (binary SHA256,
#                   platform, pin, compiler identity, source commit) —
#                   runs FIRST; a failed binding skips everything below
#   inspect         product contents whitelist + host ABI gate +
#                   dependency gate + sizes
#   clean-smoke     env -i session from a cwd outside the checkout,
#                   semantic product oracle (tools/product_clean_smoke.sh)
#   cruby-source    the extracted package's documented source layout runs
#                   under CRuby: ruby examples/stdio_server.rb with the
#                   bundled session, validated by the product oracle
#
# Identity gates run before any check (issue #61 negative tests): the
# artifact name must match RubyMCP::VERSION and the host os/arch, and
# the package's build manifest.json must bind the extracted binary
# SHA256, the host platform and the pinned toolchain — a stale, swapped
# or foreign artifact fails the gate instead of being verified.
#
# Harness-side env: RUBY (oracle + manifest) may be overridden; it never
# enters the clean-env child.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
source tools/dist_layout.sh

RUBY=${RUBY:-ruby}
"$RUBY" -e 'exit 0' >/dev/null 2>&1 || {
    echo "dist-verify: FAIL - harness RUBY ($RUBY) is unusable; cannot verify" >&2
    exit 1
}

tarball=""
out=".tmp/dist-verify"
while [ $# -gt 0 ]; do
    case "$1" in
        --out)
            [ -n "${2:-}" ] || { echo "dist-verify: flag $1 requires a value" >&2; exit 2; }
            out=$2; shift 2 ;;
        -*) echo "dist-verify: unknown flag $1" >&2; exit 2 ;;
        *) [ -z "$tarball" ] || { echo "dist-verify: unexpected extra argument: $1" >&2; exit 2; }
           tarball=$1; shift ;;
    esac
done
[ -n "$tarball" ] || { echo "usage: dist_verify.sh <tarball> [--out DIR]" >&2; exit 2; }

# --out starts clean BEFORE any gate runs: a stale per-check artifact
# from an earlier run (e.g. a previous PASS manifest.json) must never
# survive a failed verification as if it were fresh evidence (FIND-002).
# Only this tool's own outputs are removed — foreign files in --out are
# left alone.
mkdir -p "$out"
rm -rf "$out/extracted" "$out/cruby-source-run"
rm -f "$out/inspect.log" "$out/clean-smoke.log" "$out/cruby-source.log" \
      "$out/build-manifest.log" "$out"/*.log.err "$out/manifest.json"
out=$(cd "$out" && pwd)

[ -f "$tarball" ] || {
    echo "dist-verify: FAIL - artifact $tarball absent" >&2
    echo "dist-verify: run 'make dist' first; if the pinned toolchain is" >&2
    echo "dist-verify: absent this is a NOT RUN condition, not a pass" >&2
    exit 1
}
tarball=$(cd "$(dirname "$tarball")" && pwd)/$(basename "$tarball")

# Identity gate: exactly the name the authoritative resolvers produce
# for THIS host and THIS RubyMCP::VERSION. A stale or foreign artifact
# (wrong version, wrong os/arch) can never be verified.
expected_name=$(basename "$(tools/dist_name.sh)")
actual_name=$(basename "$tarball")
if [ "$actual_name" != "$expected_name" ]; then
    echo "dist-verify: FAIL - artifact name mismatch: $actual_name (expected $expected_name)" >&2
    echo "dist-verify: wrong version or wrong host architecture — rebuild with 'make dist'" >&2
    exit 1
fi

sha256() { "$RUBY" -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$1"; }

tar_sha=$(sha256 "$tarball")
tar_bytes=$(wc -c < "$tarball" | tr -d ' ')

# Extract once: the source-layout check runs against THIS copy; inspect
# and clean-smoke re-extract their own copy from the SAME tarball.
# Safe-member gate BEFORE extraction (traversal members must fail).
unsafe_members_gate "$tarball" dist-verify || exit 1
extract="$out/extracted"
mkdir -p "$extract"
tar -xzf "$tarball" -C "$extract"
top=$(dist_resolve_top "$extract" dist-verify) || exit 1
plain_entries_gate "$top" dist-verify || exit 1
bin="$top/bin/mcp-example-server"
session="$top/examples/session.jsonl"
pkg_manifest="$top/manifest.json"
[ -x "$bin" ] || { echo "dist-verify: FAIL - $bin missing or not executable in tarball" >&2; exit 1; }
[ -f "$session" ] || { echo "dist-verify: FAIL - $session missing in tarball" >&2; exit 1; }
[ -f "$pkg_manifest" ] || { echo "dist-verify: FAIL - $pkg_manifest missing in tarball" >&2; exit 1; }
bin_sha=$(sha256 "$bin")
bin_bytes=$(wc -c < "$bin" | tr -d ' ')

# Deterministic SHA256 over the extracted Ruby source tree (lib/** +
# examples/**, sorted "sha256  path" lines) — same algorithm package.sh
# records as source.source_tree_sha256. The packaged source cruby-source
# executes is bound to the manifest before any check runs (INV-16).
tree_digest() {
    local dir=$1 listing f
    # A package missing lib/ or examples/ yields an empty listing -> a
    # digest that cannot match the manifest -> structured binding FAIL
    # (never an abrupt set -e abort before manifest.json is written).
    listing=$(cd "$dir" && { find lib examples -type f 2>/dev/null || true; } | LC_ALL=C sort)
    if command -v sha256sum >/dev/null 2>&1; then
        (cd "$dir" && printf '%s\n' "$listing" | while IFS= read -r f; do
            [ -n "$f" ] && printf '%s  %s\n' "$(sha256 "$f")" "$f"
        done) | sha256sum | cut -d' ' -f1
    else
        (cd "$dir" && printf '%s\n' "$listing" | while IFS= read -r f; do
            [ -n "$f" ] && printf '%s  %s\n' "$(sha256 "$f")" "$f"
        done) | shasum -a 256 | cut -d' ' -f1
    fi
}
source_tree_sha=$(tree_digest "$top")

# The path recorded in committed evidence must not carry host-absolute
# worktree paths.
bin_rel=$bin; case "$bin" in "$ROOT"/*) bin_rel=${bin#"$ROOT"/} ;; esac
rel() { case "$1" in "$ROOT"/*) echo "${1#"$ROOT"/}" ;; *) echo "$1" ;; esac; }

echo "dist-verify: artifact"
echo "  tarball: $(rel "$tarball")"
echo "  tarball sha256: $tar_sha ($tar_bytes bytes)"
echo "  binary sha256:  $bin_sha ($bin_bytes bytes)"
echo "  source tree sha256: $source_tree_sha"

# Build-manifest binding: re-derive the identity from the extracted
# package and refuse a mismatch. Parsed with the harness CRuby's JSON —
# never with text matching.
#
# Known boundary (INV-16): the build manifest is self-contained inside
# the package, so it binds an intact package against a tampered binary /
# source tree / compiler identity, but an attacker who rewrites both the
# package content and its internal manifest is caught only by the
# EXTERNAL tarball SHA256 binding — issue #62's authority, not this gate.
manifest_check() {
    "$RUBY" "$ROOT/tools/dist_manifest_check.rb" \
        --package-manifest "$pkg_manifest" \
        --artifact-name "${actual_name%.tar.gz}" \
        --binary-sha256 "$bin_sha" \
        --source-tree-sha256 "$source_tree_sha" \
        --os "$(uname -s | tr '[:upper:]' '[:lower:]')" \
        --arch "$(uname -m)" \
        --pins "$ROOT/docs/pins/toolchain.json" \
        --expected-commit "$(git rev-parse HEAD)"
}

# run_check <name> <logfile> <cmd...> — log stdout to <logfile>, stderr
# to <logfile>.err, record exit status.
declare -a CHECK_NAMES CHECK_STATUS
run_check() {
    local name=$1 log=$2; shift 2
    local rc=0
    echo "== $name =="
    "$@" > "$log" 2> "$log.err" || rc=$?
    cat "$log"
    [ -s "$log.err" ] && { echo "-- $name stderr:"; cat "$log.err"; }
    if [ "$rc" -eq 0 ]; then
        CHECK_NAMES+=("$name"); CHECK_STATUS+=("PASS")
        echo "-- $name: PASS"
    else
        CHECK_NAMES+=("$name"); CHECK_STATUS+=("FAIL")
        echo "-- $name: FAIL (exit $rc; $(rel "$log"))"
    fi
    return 0
}

# CRuby source-layout consumer: from the extracted package, run the
# documented entry point (require_relative lib layout, no gem install)
# and validate the transcript with the product oracle.
cruby_source_check() {
    local run_dir="$out/cruby-source-run" rc=0
    rm -rf "$run_dir"; mkdir -p "$run_dir"
    # The server's exit status is part of the contract (0 clean EOF, 1
    # fatal I/O failure) — captured explicitly because this function is
    # invoked from run_check's ||-list, where set -e is suppressed
    # (FIND-006).
    "$RUBY" "$top/examples/stdio_server.rb" < "$session" > "$run_dir/stdout.txt" 2> "$run_dir/stderr.txt" || rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "cruby-source: FAIL - extracted source server exited $rc" >&2
        return "$rc"
    fi
    "$RUBY" "$ROOT/tools/verify_session.rb" --profile product "$session" "$run_dir/stdout.txt"
}

# Identity binding runs FIRST, before any check that inspects or
# executes packaged code: inspect runs ldd/otool on the extracted binary
# (ldd is not guaranteed safe on untrusted binaries) and clean-smoke
# executes it. A binary whose SHA256 is not bound to the build manifest
# must never be probed or run. A failed binding is a hard gate —
# inspect/clean-smoke/cruby-source are recorded SKIPPED and never run.
run_check build-manifest "$out/build-manifest.log" manifest_check
if [ "${CHECK_STATUS[0]}" = "PASS" ]; then
    run_check inspect "$out/inspect.log" \
        tools/inspect_package.sh "$tarball"
fi
if [ "${CHECK_STATUS[0]}" = "PASS" ] && [ "${CHECK_STATUS[1]}" = "PASS" ]; then
    run_check clean-smoke "$out/clean-smoke.log" \
        env "RUBY=$RUBY" tools/product_clean_smoke.sh "$tarball"
    run_check cruby-source "$out/cruby-source.log" cruby_source_check
else
    for skipped in inspect clean-smoke cruby-source; do
        if ! printf '%s\n' "${CHECK_NAMES[@]}" | grep -qx "$skipped"; then
            echo "== $skipped == SKIPPED (build-manifest binding failed; unbound package never inspected or executed)"
            CHECK_NAMES+=("$skipped"); CHECK_STATUS+=("SKIPPED")
        fi
    done
fi

# Verification manifest: every check bound to the artifact it ran
# against, plus the identity the frozen contract requires (INV-19):
# tarball/binary SHA256, source git commit (clean tree at build), Spinel
# AND CRuby pins from docs/pins/toolchain.json, platform, build command.
# Client identities (SDK commit/version, Inspector version/integrity,
# negotiated protocol version) belong to the packaged-binary client
# checks in #63 and are not claimed here.
pins_file="$ROOT/docs/pins/toolchain.json"
# Pins come from the parsed pins file (never sed range scraping): the
# minimum CRuby series is the lowest supported_series version by semver,
# and every value must be non-empty or verification fails fast (FIND-044).
pins_meta=$("$RUBY" -rjson -e '
  pins = JSON.parse(File.read(ARGV[0]))
  series = (pins.dig("cruby", "supported_series") || []).map { |s| s["latest_patch"].to_s }
  min = series.min_by { |v| v.split(".").map(&:to_i) }.to_s
  puts [pins.dig("cruby", "development", "version").to_s, min,
        pins["protocol_revision"].to_s, pins.dig("spinel", "ref").to_s,
        pins.dig("spinel", "commit").to_s].join("\t")
' "$pins_file") || { echo "dist-verify: FAIL - cannot read pins from $pins_file" >&2; exit 1; }
IFS=$'\t' read -r cruby_dev cruby_min protocol_rev spinel_ref spinel_commit <<<"$pins_meta"
for pin_val in "$cruby_dev" "$cruby_min" "$protocol_rev" "$spinel_ref" "$spinel_commit"; do
    [ -n "$pin_val" ] || { echo "dist-verify: FAIL - empty pin value from $pins_file" >&2; exit 1; }
done
version=$(sed -n 's/^[[:space:]]*VERSION = "\([^"]*\)".*/\1/p' lib/ruby_mcp/version.rb | head -1)
# Package-internal identity fields: a non-JSON manifest is a binding
# failure (recorded by run_check below), not a crash here.
pkg_meta=$("$RUBY" -rjson -e '
  m = JSON.parse(File.read(ARGV[0]))
  puts [m.dig("toolchain", "compile_command").to_s, m.dig("source", "git_commit").to_s].join("\t")
' "$pkg_manifest" 2>/dev/null) || pkg_meta=$'\t'
IFS=$'\t' read -r build_command pkg_commit <<<"$pkg_meta"
# JSON-escape every interpolated string (the build command can contain
# quotes/backslashes; the harness CRuby's JSON generator is authoritative).
jstr() { "$RUBY" -rjson -e 'print JSON.generate(ARGV[0])' "$1"; }
if [ "${CHECK_STATUS[0]}" = "PASS" ] && [ -z "$build_command" ]; then
    echo "dist-verify: FAIL - bound package manifest has no build command" >&2
    exit 1
fi
{
    printf '{\n'
    printf '  "schema": "ruby-mcp-dist-manifest/1",\n'
    printf '  "kind": "verification",\n'
    printf '  "recorded_at": %s,\n' "$(jstr "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
    printf '  "platform": {"system": %s, "machine": %s},\n' "$(jstr "$(uname -s)")" "$(jstr "$(uname -m)")"
    printf '  "version": %s,\n' "$(jstr "$version")"
    printf '  "pins": {"spinel_ref": %s, "spinel_commit": %s, "cruby_development": %s, "cruby_minimum_series": %s, "protocol_revision": %s},\n' \
        "$(jstr "$spinel_ref")" "$(jstr "$spinel_commit")" "$(jstr "$cruby_dev")" "$(jstr "$cruby_min")" "$(jstr "$protocol_rev")"
    printf '  "build_command": %s,\n' "$(jstr "$build_command")"
    printf '  "source_git_commit": %s,\n' "$(jstr "$(git rev-parse HEAD)")"
    printf '  "artifact_source_git_commit": %s,\n' "$(jstr "$pkg_commit")"
    printf '  "artifact": {\n'
    printf '    "tarball": %s,\n' "$(jstr "${tarball#"$ROOT"/}")"
    printf '    "tarball_sha256": "%s",\n' "$tar_sha"
    printf '    "tarball_bytes": %s,\n' "$tar_bytes"
    printf '    "binary_sha256": "%s",\n' "$bin_sha"
    printf '    "binary_bytes": %s\n' "$bin_bytes"
    printf '  },\n'
    printf '  "checks": [\n'
    for i in "${!CHECK_NAMES[@]}"; do
        sep=","; [ "$i" -eq $((${#CHECK_NAMES[@]} - 1)) ] && sep=""
        # A SKIPPED check verified nothing — null shas, never a binding
        # it did not run against.
        if [ "${CHECK_STATUS[$i]}" = "SKIPPED" ]; then
            printf '    {"name": "%s", "status": "SKIPPED", "verified_tarball_sha256": null, "verified_binary_sha256": null}%s\n' \
                "${CHECK_NAMES[$i]}" "$sep"
        else
            printf '    {"name": "%s", "status": "%s", "verified_tarball_sha256": "%s", "verified_binary_sha256": "%s"}%s\n' \
                "${CHECK_NAMES[$i]}" "${CHECK_STATUS[$i]}" "$tar_sha" "$bin_sha" "$sep"
        fi
    done
    printf '  ]\n'
    printf '}\n'
} > "$out/manifest.json"
# Self-validate the written manifest: invalid JSON or a missing build
# command must fail the run, never pass silently (FIND-047).
"$RUBY" -rjson -e '
  m = JSON.parse(File.read(ARGV[0]))
  raise "pins missing" unless m["pins"].is_a?(Hash) && m["pins"].size == 5
  raise "build_command missing" unless m["build_command"].is_a?(String)
' "$out/manifest.json" 2>/dev/null || {
    echo "dist-verify: FAIL - verification manifest is invalid or incomplete" >&2
    exit 1
}
overall=PASS
for s in "${CHECK_STATUS[@]}"; do
    [ "$s" = "FAIL" ] && overall=FAIL
done
echo "dist-verify: $overall (manifest: $(rel "$out/manifest.json"))"
[ "$overall" = PASS ]
