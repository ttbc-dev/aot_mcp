#!/usr/bin/env bash
# Product build-once-verify-many orchestrator (M3-B #61, immutable
# candidate binding and composable gates M3-C #62; frozen contract
# docs/m3-distribution-contract.md). Verifies ONE product dist tarball
# across the M3-B checks and writes a verification manifest.json binding
# each result to the candidate's source tree, tarball and extracted
# binary SHA256 — the "same artifact" proof the contract requires. A
# missing artifact is an explicit FAIL here (CI contract); the local
# NOT RUN semantics live in `make dist` / tools/dist_require.sh.
#
#   dist_verify.sh <tarball> [--manifest PATH] [--out DIR] [--require]
#                  [--check NAME=COMMAND]...
#
# --manifest PATH  external candidate manifest (schema
#                  ruby-mcp-dist-manifest/1, kind verification|candidate)
#                  whose tarball/binary/source-tree SHA256, source
#                  commit, version, platform and pins must match the
#                  archive exactly. A modified tarball, swapped binary or
#                  foreign target is refused before extraction/execution.
# --require        required mode: any SKIPPED or NOT RUN check makes the
#                  run nonzero (missing evidence can never pass a gate).
# --check NAME=CMD composable gate hook (M3-D/E/F): runs CMD after the
#                  binding + inspect gates against the SAME extracted
#                  candidate, deadline-bounded, recorded as check NAME
#                  bound to the candidate identity. CMD receives:
#                  DIST_REPO_ROOT, DIST_TARBALL, DIST_TARBALL_SHA256,
#                  DIST_TARBALL_BYTES, DIST_BINARY, DIST_BINARY_SHA256,
#                  DIST_BINARY_BYTES, DIST_SOURCE_TREE_SHA256,
#                  DIST_SOURCE_GIT_COMMIT, DIST_VERSION,
#                  DIST_PLATFORM_SYSTEM, DIST_PLATFORM_MACHINE,
#                  DIST_PINS_FILE, DIST_CANDIDATE_MANIFEST, DIST_OUT_DIR,
#                  DIST_CHECK_NAME, DIST_CHECK_DIR (isolated empty dir,
#                  cwd), DIST_GATE_REPORT (fresh path for an optional
#                  gate report JSON) and RUBY. Exit 0 = PASS, 125 = NOT
#                  RUN, 124 = TIMEOUT (deadline), other = FAIL.
#
# Checks (all against the same tarball / its extracted tree):
#   build-manifest  package manifest.json binding (binary SHA256,
#                   source tree SHA256, platform, version, pins,
#                   compiler identity, source commit) + external
#                   candidate manifest when --manifest is given — runs
#                   FIRST; a failed binding skips everything below
#   inspect         product contents whitelist + host ABI gate +
#                   dependency gate + sizes
#   clean-smoke     env -i session from a cwd outside the checkout,
#                   semantic product oracle (tools/product_clean_smoke.sh)
#   cruby-source    the extracted package's documented source layout runs
#                   under CRuby: ruby examples/stdio_server.rb with the
#                   bundled session, validated by the product oracle
#   <--check NAME>  external composable gate hooks (after inspect)
#
# Identity gates run before any check: the artifact name must match
# RubyMCP::VERSION and the host os/arch, an explicit candidate manifest
# (snapshotted once into the isolated per-run tree — every later stage
# binds and hashes the snapshot, never the mutable original file) must
# match the tarball digest/bytes, and the package's build manifest.json
# must bind the extracted binary/source-tree SHA256, host platform,
# version and pinned toolchain. Unbound package content is
# never inspected or executed. Tarball, extracted binary and extracted
# source tree are rehashed after all checks; any mutation during
# verification is an integrity FAIL. Every check subprocess is deadline-bounded (default 300s,
# DIST_VERIFY_CHECK_DEADLINE overrides) and its process group is killed
# on timeout so no orphaned observer survives.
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
manifest_in=""
require_mode=0
declare -a EXTRA_NAMES EXTRA_CMDS
while [ $# -gt 0 ]; do
    case "$1" in
        --out|--manifest)
            [ -n "${2:-}" ] || { echo "dist-verify: flag $1 requires a value" >&2; exit 2; }
            case "$1" in
                --out) out=$2 ;;
                --manifest) manifest_in=$2 ;;
            esac
            shift 2 ;;
        --require)
            require_mode=1; shift ;;
        --check)
            [ -n "${2:-}" ] || { echo "dist-verify: flag --check requires NAME=COMMAND" >&2; exit 2; }
            spec=$2
            case "$spec" in
                *=*) ;;
                *) echo "dist-verify: --check expects NAME=COMMAND: $spec" >&2; exit 2 ;;
            esac
            cname=${spec%%=*}
            ccmd=${spec#*=}
            case "$cname" in
                ""|*[!A-Za-z0-9._-]*) echo "dist-verify: invalid check name: $cname" >&2; exit 2 ;;
                build-manifest|inspect|clean-smoke|cruby-source)
                    echo "dist-verify: check name $cname is reserved" >&2; exit 2 ;;
            esac
            [ -n "$ccmd" ] || { echo "dist-verify: --check $cname requires a non-empty command" >&2; exit 2; }
            for existing in "${EXTRA_NAMES[@]:-}"; do
                [ "$existing" != "$cname" ] || { echo "dist-verify: duplicate check name: $cname" >&2; exit 2; }
            done
            EXTRA_NAMES+=("$cname"); EXTRA_CMDS+=("$ccmd")
            shift 2 ;;
        -*) echo "dist-verify: unknown flag $1" >&2; exit 2 ;;
        *) [ -z "$tarball" ] || { echo "dist-verify: unexpected extra argument: $1" >&2; exit 2; }
           tarball=$1; shift ;;
    esac
done
case "${DIST_VERIFY_REQUIRE:-}" in
    1|yes|true) require_mode=1 ;;
esac
[ -n "$tarball" ] || {
    echo "usage: dist_verify.sh <tarball> [--manifest PATH] [--out DIR] [--require] [--check NAME=COMMAND]..." >&2
    exit 2
}

check_deadline=${DIST_VERIFY_CHECK_DEADLINE:-300}
case "$check_deadline" in
    *[!0-9]*|"") echo "dist-verify: FAIL - DIST_VERIFY_CHECK_DEADLINE must be a positive integer of seconds: $check_deadline" >&2; exit 2 ;;
esac
if [ "${#check_deadline}" -gt 10 ]; then
    echo "dist-verify: FAIL - DIST_VERIFY_CHECK_DEADLINE must be within 1..3600 seconds: $check_deadline" >&2; exit 2
fi
check_deadline=$((10#$check_deadline))
if [ "$check_deadline" -lt 1 ] || [ "$check_deadline" -gt 3600 ]; then
    echo "dist-verify: FAIL - DIST_VERIFY_CHECK_DEADLINE must be within 1..3600 seconds: $check_deadline" >&2; exit 2
fi
check_deadline=$check_deadline

# --out starts clean BEFORE any gate runs: a stale per-check artifact
# from an earlier run (e.g. a previous PASS manifest.json, log, gate
# report or temp extraction) must never survive a failed verification
# as if it were fresh evidence (FIND-002 / INV-001). Only this tool's
# own outputs are removed — foreign files in --out are left alone.
mkdir -p "$out"
rm -rf "$out/extracted" "$out/cruby-source-run"
rm -f "$out/inspect.log" "$out/clean-smoke.log" "$out/cruby-source.log" \
      "$out/build-manifest.log" "$out"/*.log.err "$out"/*.log.timeout \
      "$out/manifest.json" "$out/manifest.json.tmp" \
      "$out"/check-*.log "$out"/check-*.log.err "$out"/check-*.log.timeout \
      "$out"/gate-*.json
out=$(cd "$out" && pwd)

# Per-run isolated working tree (extraction + check scratch) outside the
# evidence directory, removed on every exit path (INV-002). Only logs
# and the verification manifest remain in --out.
tmp_base=${TMPDIR:-/tmp}
tmp_base=${tmp_base%/}
work_tmp=$(mktemp -d "$tmp_base/ruby-mcp-dist-verify.XXXXXX")
cleanup() { rm -rf "$work_tmp"; }
trap cleanup EXIT

[ -f "$tarball" ] || {
    echo "dist-verify: FAIL - artifact $tarball absent" >&2
    echo "dist-verify: run 'make dist' first; if the pinned toolchain is" >&2
    echo "dist-verify: absent this is a NOT RUN condition, not a pass" >&2
    exit 1
}
tarball=$(cd "$(dirname "$tarball")" && pwd)/$(basename "$tarball")

sha256() { "$RUBY" -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$1"; }

version=$(sed -n 's/^[[:space:]]*VERSION = "\([^"]*\)".*/\1/p' lib/ruby_mcp/version.rb | head -1)
[ -n "$version" ] || { echo "dist-verify: FAIL - could not read RubyMCP::VERSION" >&2; exit 1; }
system_name=$(uname -s)
machine=$(uname -m)
os_lower=$(printf '%s' "$system_name" | tr '[:upper:]' '[:lower:]')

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

tar_sha=$(sha256 "$tarball")
tar_bytes=$(wc -c < "$tarball" | tr -d ' ')

# Explicit candidate manifest binding runs BEFORE extraction: a tarball
# whose SHA256/bytes differ from the recorded manifest, or a malformed /
# incomplete manifest, is refused without unpacking or executing
# anything (INV-007/INV-008).
if [ -n "$manifest_in" ]; then
    [ -f "$manifest_in" ] || { echo "dist-verify: FAIL - candidate manifest $manifest_in absent" >&2; exit 1; }
    manifest_abs=$(cd "$(dirname "$manifest_in")" && pwd)/$(basename "$manifest_in")
    manifest_display=$manifest_abs
    # Snapshot the exact validated bytes into the isolated per-run tree
    # (INV-S2): pre-extraction validation, the build-manifest binding,
    # external hooks (DIST_CANDIDATE_MANIFEST) and the recorded digest
    # all consume this copy, so a manifest rewritten on disk during the
    # run can never change what was verified. cp failure aborts the run
    # (set -e) — a truncated manifest is never validated.
    manifest_snapshot="$work_tmp/candidate-manifest.json"
    cp "$manifest_abs" "$manifest_snapshot"
    manifest_in=$manifest_snapshot
    manifest_sha=$(sha256 "$manifest_in")
    if ! "$RUBY" "$ROOT/tools/dist_candidate_check.rb" \
        --phase pre --candidate "$manifest_in" \
        --pins "$ROOT/docs/pins/toolchain.json" \
        --version "$version" --system "$system_name" --machine "$machine" \
        --tarball-sha256 "$tar_sha" --tarball-bytes "$tar_bytes"; then
        echo "dist-verify: FAIL - candidate manifest binding failed; no extraction or execution performed" >&2
        exit 1
    fi
fi

# Safe-member gate BEFORE extraction (traversal / link / device members
# must fail), then one isolated extraction for every check in this run.
unsafe_members_gate "$tarball" dist-verify || exit 1
extract="$work_tmp/extracted"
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
rel() { case "$1" in "$ROOT"/*) echo "${1#"$ROOT"/}" ;; *) echo "$1" ;; esac; }

echo "dist-verify: artifact"
echo "  tarball: $(rel "$tarball")"
echo "  tarball sha256: $tar_sha ($tar_bytes bytes)"
echo "  binary sha256:  $bin_sha ($bin_bytes bytes)"
echo "  source tree sha256: $source_tree_sha"
if [ -n "$manifest_in" ]; then
    # Human-facing log keeps the ORIGINAL manifest path; the digest is the
    # validated snapshot's (the per-run temp path never appears in logs).
    echo "  candidate manifest: $(rel "$manifest_display") sha256 $manifest_sha"
fi

# Package-internal identity fields (a malformed manifest is a binding
# failure recorded by run_check below, never a crash here).
pkg_meta=$("$RUBY" -rjson -e '
  m = JSON.parse(File.read(ARGV[0]))
  puts [m.dig("toolchain", "compile_command").to_s, m.dig("source", "git_commit").to_s].join("\t")
' "$pkg_manifest" 2>/dev/null) || pkg_meta=$'\t'
IFS=$'\t' read -r build_command pkg_commit <<<"$pkg_meta"

# Pins come from the parsed pins file (never sed range scraping): the
# minimum CRuby series is the lowest supported_series version by semver,
# and every value must be non-empty or verification fails fast.
pins_file="$ROOT/docs/pins/toolchain.json"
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

# Binding check argv: package manifest binding + external candidate
# manifest binding (when --manifest given).
manifest_check_args=(
    "$RUBY" "$ROOT/tools/dist_manifest_check.rb"
    --package-manifest "$pkg_manifest"
    --artifact-name "${actual_name%.tar.gz}"
    --binary-sha256 "$bin_sha"
    --source-tree-sha256 "$source_tree_sha"
    --os "$os_lower"
    --arch "$machine"
    --pins "$pins_file"
    --expected-version "$version"
)
if [ -n "$manifest_in" ]; then
    manifest_check_args+=(--candidate-manifest "$manifest_in"
                          --candidate-system "$system_name"
                          --candidate-machine "$machine")
else
    manifest_check_args+=(--expected-commit "$(git rev-parse HEAD)")
fi

declare -a CHECK_NAMES CHECK_STATUS
# record_status <name> <log> <rc> [allow_not_run] — shared status
# mapping for internal and external checks. Exit 124 + timeout marker =>
# TIMEOUT; 0 => PASS; anything else => FAIL. Exit 125 maps to NOT RUN
# ONLY for composable external hooks (allow_not_run=1) — a built-in
# check's raw exit status (e.g. the packaged source server exiting 125)
# must stay FAIL, never masquerade as missing evidence.
record_status() {
    local name=$1 log=$2 rc=$3 allow_not_run=${4:-0} status
    if [ "$rc" -eq 124 ] && [ -f "$log.timeout" ]; then
        status=TIMEOUT
    elif [ "$rc" -eq 125 ] && [ "$allow_not_run" -eq 1 ]; then
        status="NOT RUN"
    elif [ "$rc" -eq 0 ]; then
        status=PASS
    else
        status=FAIL
    fi
    CHECK_NAMES+=("$name"); CHECK_STATUS+=("$status")
    case "$status" in
        PASS) echo "-- $name: PASS" ;;
        "NOT RUN") echo "-- $name: NOT RUN (exit 125)" ;;
        TIMEOUT) echo "-- $name: TIMEOUT (deadline ${check_deadline}s; $(rel "$log"))" ;;
        *) echo "-- $name: FAIL (exit $rc; $(rel "$log"))" ;;
    esac
}

# run_check <name> <logfile> <cmd...> — deadline-bounded subprocess,
# stdout to <logfile>, stderr to <logfile>.err, timeout marker at
# <logfile>.timeout. Process group is killed on timeout/exit sweep.
run_check() {
    local name=$1 log=$2; shift 2
    local rc=0
    echo "== $name =="
    rm -f "$log" "$log.err" "$log.timeout"
    "$RUBY" "$ROOT/tools/bounded_exec.rb" --deadline "$check_deadline" \
        --stdout "$log" --stderr "$log.err" -- "$@" || rc=$?
    cat "$log"
    [ -s "$log.err" ] && { echo "-- $name stderr:"; cat "$log.err"; }
    record_status "$name" "$log" "$rc" 0
    return 0
}

# run_external_check <name> <command> — composable gate hook on the same
# extracted candidate, isolated cwd, bounded, identity exported.
run_external_check() {
    local name=$1 cmd=$2 log="$out/check-$1.log"
    local checkdir="$work_tmp/check-$name" rc=0
    echo "== $name =="
    rm -rf "$checkdir"; mkdir -p "$checkdir"
    rm -f "$log" "$log.err" "$log.timeout" "$out/gate-$name.json"
    local gate_commit=$pkg_commit
    [ -n "$gate_commit" ] || gate_commit=$(git rev-parse HEAD)
    "$RUBY" "$ROOT/tools/bounded_exec.rb" --deadline "$check_deadline" \
        --stdout "$log" --stderr "$log.err" --chdir "$checkdir" -- \
        env \
            DIST_REPO_ROOT="$ROOT" \
            DIST_TARBALL="$tarball" \
            DIST_TARBALL_SHA256="$tar_sha" \
            DIST_TARBALL_BYTES="$tar_bytes" \
            DIST_BINARY="$bin" \
            DIST_BINARY_SHA256="$bin_sha" \
            DIST_BINARY_BYTES="$bin_bytes" \
            DIST_SOURCE_TREE_SHA256="$source_tree_sha" \
            DIST_SOURCE_GIT_COMMIT="$gate_commit" \
            DIST_VERSION="$version" \
            DIST_PLATFORM_SYSTEM="$system_name" \
            DIST_PLATFORM_MACHINE="$machine" \
            DIST_PINS_FILE="$pins_file" \
            DIST_CANDIDATE_MANIFEST="$manifest_in" \
            DIST_OUT_DIR="$out" \
            DIST_CHECK_NAME="$name" \
            DIST_CHECK_DIR="$checkdir" \
            DIST_GATE_REPORT="$out/gate-$name.json" \
            DIST_CHECK_DEADLINE="$check_deadline" \
            RUBY="$RUBY" \
            bash -c "$cmd" || rc=$?
    cat "$log"
    [ -s "$log.err" ] && { echo "-- $name stderr:"; cat "$log.err"; }
    record_status "$name" "$log" "$rc" 1
    return 0
}

# Identity binding runs FIRST, before any check that inspects or
# executes packaged code: inspect runs ldd/otool on the extracted binary
# (ldd is not guaranteed safe on untrusted binaries) and clean-smoke
# executes it. A binary whose SHA256 is not bound to the build manifest
# (and explicit candidate manifest) must never be probed or run. A
# failed binding is a hard gate — inspect/clean-smoke/cruby-source and
# external gates are recorded SKIPPED and never run.
run_check build-manifest "$out/build-manifest.log" "${manifest_check_args[@]}"
binding_ok=0
inspect_ok=0
if [ "${CHECK_STATUS[0]}" = "PASS" ]; then
    binding_ok=1
    run_check inspect "$out/inspect.log" tools/inspect_package.sh "$tarball"
    [ "${CHECK_STATUS[1]}" = "PASS" ] && inspect_ok=1
fi
if [ "$binding_ok" -eq 1 ] && [ "$inspect_ok" -eq 1 ]; then
    run_check clean-smoke "$out/clean-smoke.log" \
        env "RUBY=$RUBY" tools/product_clean_smoke.sh "$tarball"
    run_check cruby-source "$out/cruby-source.log" \
        bash "$ROOT/tools/dist_cruby_source_check.sh" \
        "$RUBY" "$top" "$work_tmp/cruby-source-run" "$ROOT/tools/verify_session.rb"
    # Guarded iteration: EXTRA_NAMES/EXTRA_CMDS are optional and may be
    # empty, and ${!ARR[@]} on an empty array is not nounset-safe on every
    # supported bash — the default no-check invocation must never abort
    # with an unbound-variable error (INV-S1).
    extra_i=0
    for cname in "${EXTRA_NAMES[@]:-}"; do
        [ -n "$cname" ] || continue
        run_external_check "$cname" "${EXTRA_CMDS[$extra_i]}"
        extra_i=$((extra_i+1))
    done
else
    reason="build-manifest binding failed; unbound package never inspected or executed"
    if [ "$binding_ok" -eq 1 ]; then
        reason="inspect gate failed; package never executed"
    fi
    for skipped in inspect clean-smoke cruby-source "${EXTRA_NAMES[@]:-}"; do
        [ -n "$skipped" ] || continue
        if ! printf '%s\n' "${CHECK_NAMES[@]}" | grep -qx "$skipped"; then
            echo "== $skipped == SKIPPED ($reason)"
            CHECK_NAMES+=("$skipped"); CHECK_STATUS+=("SKIPPED")
        fi
    done
fi

# Rehash after all checks: an artifact or extracted binary modified
# during verification invalidates the identity every check ran against
# (INV-004).
if [ -f "$tarball" ]; then tar_sha_after=$(sha256 "$tarball"); else tar_sha_after=""; fi
if [ -f "$bin" ]; then bin_sha_after=$(sha256 "$bin"); else bin_sha_after=""; fi
if [ -d "$top" ]; then source_tree_sha_after=$(tree_digest "$top"); else source_tree_sha_after=""; fi
integrity_unchanged=1
if [ -z "$tar_sha_after" ] || [ "$tar_sha_after" != "$tar_sha" ]; then
    echo "dist-verify: FAIL - tarball changed during verification: before $tar_sha after ${tar_sha_after:-<missing>}" >&2
    integrity_unchanged=0
fi
if [ -z "$bin_sha_after" ] || [ "$bin_sha_after" != "$bin_sha" ]; then
    echo "dist-verify: FAIL - extracted binary changed during verification: before $bin_sha after ${bin_sha_after:-<missing>}" >&2
    integrity_unchanged=0
fi
if [ -z "$source_tree_sha_after" ] || [ "$source_tree_sha_after" != "$source_tree_sha" ]; then
    echo "dist-verify: FAIL - extracted source tree changed during verification: before $source_tree_sha after ${source_tree_sha_after:-<missing>}" >&2
    integrity_unchanged=0
fi
if [ -n "$manifest_in" ]; then
    if [ -f "$manifest_in" ]; then manifest_sha_after=$(sha256 "$manifest_in"); else manifest_sha_after=""; fi
    if [ -z "$manifest_sha_after" ] || [ "$manifest_sha_after" != "$manifest_sha" ]; then
        echo "dist-verify: FAIL - candidate manifest changed during verification: before $manifest_sha after ${manifest_sha_after:-<missing>}" >&2
        integrity_unchanged=0
    fi
fi

# Verification manifest: every check bound to the candidate it ran
# against — tarball, extracted binary, source tree SHA256 and source
# commit — plus the identity the frozen contract requires (INV-19),
# before/after hashes, and optional explicit candidate manifest record.
jstr() { "$RUBY" -rjson -e 'print JSON.generate(ARGV[0])' "$1"; }
jstr_or_null() { if [ -n "$1" ]; then jstr "$1"; else printf 'null'; fi; }
if [ "$binding_ok" -eq 1 ] && [ -z "$build_command" ]; then
    echo "dist-verify: FAIL - bound package manifest has no build command" >&2
    exit 1
fi
manifest_tmp="$out/manifest.json.tmp"
{
    printf '{\n'
    printf '  "schema": "ruby-mcp-dist-manifest/1",\n'
    printf '  "kind": "verification",\n'
    printf '  "recorded_at": %s,\n' "$(jstr "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
    printf '  "platform": {"system": %s, "machine": %s},\n' "$(jstr "$system_name")" "$(jstr "$machine")"
    printf '  "version": %s,\n' "$(jstr "$version")"
    printf '  "pins": {"spinel_ref": %s, "spinel_commit": %s, "cruby_development": %s, "cruby_minimum_series": %s, "protocol_revision": %s},\n' \
        "$(jstr "$spinel_ref")" "$(jstr "$spinel_commit")" "$(jstr "$cruby_dev")" "$(jstr "$cruby_min")" "$(jstr "$protocol_rev")"
    printf '  "build_command": %s,\n' "$(jstr "$build_command")"
    printf '  "source_git_commit": %s,\n' "$(jstr "$(git rev-parse HEAD)")"
    printf '  "artifact_source_git_commit": %s,\n' "$(jstr_or_null "$pkg_commit")"
    printf '  "artifact_source_tree_sha256": %s,\n' "$(jstr_or_null "$source_tree_sha")"
    printf '  "artifact": {\n'
    printf '    "tarball": %s,\n' "$(jstr "$(rel "$tarball")")"
    printf '    "tarball_sha256": "%s",\n' "$tar_sha"
    printf '    "tarball_bytes": %s,\n' "$tar_bytes"
    printf '    "binary_sha256": "%s",\n' "$bin_sha"
    printf '    "binary_bytes": %s\n' "$bin_bytes"
    printf '  },\n'
    printf '  "integrity": {\n'
    printf '    "tarball_sha256_before": "%s",\n' "$tar_sha"
    printf '    "tarball_sha256_after": %s,\n' "$(jstr_or_null "$tar_sha_after")"
    printf '    "binary_sha256_before": "%s",\n' "$bin_sha"
    printf '    "binary_sha256_after": %s,\n' "$(jstr_or_null "$bin_sha_after")"
    printf '    "source_tree_sha256_before": "%s",\n' "$source_tree_sha"
    printf '    "source_tree_sha256_after": %s,\n' "$(jstr_or_null "$source_tree_sha_after")"
    printf '    "unchanged": %s\n' "$([ "$integrity_unchanged" -eq 1 ] && echo true || echo false)"
    printf '  },\n'
    if [ -n "$manifest_in" ]; then
        printf '  "candidate_manifest": {"path": %s, "sha256": "%s"},\n' \
            "$(jstr "$(rel "$manifest_display")")" "$manifest_sha"
    else
        printf '  "candidate_manifest": null,\n'
    fi
    printf '  "required": %s,\n' "$([ "$require_mode" -eq 1 ] && echo true || echo false)"
    printf '  "checks": [\n'
    for i in "${!CHECK_NAMES[@]}"; do
        sep=","; [ "$i" -eq $((${#CHECK_NAMES[@]} - 1)) ] && sep=""
        cstatus="${CHECK_STATUS[$i]}"
        # A SKIPPED or NOT RUN check verified nothing — null bindings,
        # never a binding it did not run against (INV-010).
        if [ "$cstatus" = "SKIPPED" ] || [ "$cstatus" = "NOT RUN" ]; then
            printf '    {"name": "%s", "status": "%s", "verified_tarball_sha256": null, "verified_binary_sha256": null, "verified_source_tree_sha256": null, "verified_source_git_commit": null}%s\n' \
                "${CHECK_NAMES[$i]}" "$cstatus" "$sep"
        else
            printf '    {"name": "%s", "status": "%s", "verified_tarball_sha256": "%s", "verified_binary_sha256": "%s", "verified_source_tree_sha256": "%s", "verified_source_git_commit": %s}%s\n' \
                "${CHECK_NAMES[$i]}" "$cstatus" "$tar_sha" "$bin_sha" "$source_tree_sha" \
                "$(jstr_or_null "$pkg_commit")" "$sep"
        fi
    done
    printf '  ]\n'
    printf '}\n'
} > "$manifest_tmp"

# Self-validate the written manifest: invalid JSON, missing identity
# fields, per-check bindings that disagree with the artifact identity,
# or a fake SKIPPED binding must fail the run, never pass silently
# (FIND-047 / INV-006 / INV-010).
"$RUBY" -rjson -e '
  m = JSON.parse(File.read(ARGV[0]))
  raise "schema/kind" unless m["schema"] == "ruby-mcp-dist-manifest/1" && m["kind"] == "verification"
  raise "pins missing" unless m["pins"].is_a?(Hash) && m["pins"].size == 5
  raise "build_command missing" unless m["build_command"].is_a?(String)
  raise "version missing" unless m["version"].is_a?(String) && !m["version"].empty?
  raise "platform missing" unless m["platform"].is_a?(Hash) && m["platform"]["system"].is_a?(String) && m["platform"]["machine"].is_a?(String)
  raise "source commit missing" unless m["source_git_commit"].is_a?(String) && m["source_git_commit"].match?(/\A[0-9a-f]{40}\z/)
  a = m["artifact"]
  raise "artifact missing" unless a.is_a?(Hash)
  %w[tarball_sha256 binary_sha256].each { |k| raise "artifact #{k}" unless a[k].to_s.match?(/\A[0-9a-f]{64}\z/) }
  raise "artifact source tree" unless m["artifact_source_tree_sha256"].to_s.match?(/\A[0-9a-f]{64}\z/)
  checks = m["checks"]
  raise "checks empty" unless checks.is_a?(Array) && !checks.empty?
  if checks.any? { |c| c["status"] == "PASS" }
    raise "artifact source commit" unless m["artifact_source_git_commit"].to_s.match?(/\A[0-9a-f]{40}\z/)
  end
  checks.each do |c|
    raise "check name" unless c["name"].is_a?(String) && !c["name"].empty?
    unless %w[PASS FAIL SKIPPED].include?(c["status"]) || c["status"] == "NOT RUN" || c["status"] == "TIMEOUT"
      raise "check status"
    end
    if %w[SKIPPED].include?(c["status"]) || c["status"] == "NOT RUN"
      %w[verified_tarball_sha256 verified_binary_sha256 verified_source_tree_sha256 verified_source_git_commit].each do |k|
        raise "skipped binding #{k}" unless c[k].nil?
      end
    else
      raise "check tarball binding" unless c["verified_tarball_sha256"] == a["tarball_sha256"]
      raise "check binary binding" unless c["verified_binary_sha256"] == a["binary_sha256"]
      raise "check tree binding" unless c["verified_source_tree_sha256"] == m["artifact_source_tree_sha256"]
      raise "check source binding" unless c["verified_source_git_commit"] == m["artifact_source_git_commit"]
    end
  end
  integ = m["integrity"]
  raise "integrity missing" unless integ.is_a?(Hash) && [true, false].include?(integ["unchanged"])
  before = {"tarball_sha256_before" => a["tarball_sha256"],
            "binary_sha256_before" => a["binary_sha256"],
            "source_tree_sha256_before" => m["artifact_source_tree_sha256"]}
  before.each { |k, want| raise "integrity #{k}" unless integ[k] == want }
  %w[tarball_sha256_after binary_sha256_after source_tree_sha256_after].each do |k|
    raise "integrity #{k} missing" unless integ.key?(k)
  end
  if integ["unchanged"]
    raise "integrity unchanged mismatch" unless
      integ["tarball_sha256_after"] == a["tarball_sha256"] &&
      integ["binary_sha256_after"] == a["binary_sha256"] &&
      integ["source_tree_sha256_after"] == m["artifact_source_tree_sha256"]
  end
' "$manifest_tmp" 2>/dev/null || {
    rm -f "$manifest_tmp"
    echo "dist-verify: FAIL - verification manifest is invalid or incomplete" >&2
    exit 1
}
mv "$manifest_tmp" "$out/manifest.json"

overall=PASS
for s in "${CHECK_STATUS[@]}"; do
    if [ "$s" = "FAIL" ] || [ "$s" = "TIMEOUT" ]; then
        overall=FAIL
    fi
    if [ "$require_mode" -eq 1 ] && [ "$s" != "PASS" ]; then
        overall=FAIL
    fi
done
[ "$integrity_unchanged" -eq 1 ] || overall=FAIL
echo "dist-verify: $overall (manifest: $(rel "$out/manifest.json"))"
[ "$overall" = PASS ]
