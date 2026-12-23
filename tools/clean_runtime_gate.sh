#!/usr/bin/env bash
# M3-E clean-runtime / dependency-ABI / embedded-provenance gate wrapper
# (issue #64). Two entry modes:
#
#   clean_runtime_gate.sh <tarball> [--manifest PATH] [--out DIR]
#       [--report PATH] [--require] [--deadline SECONDS] [--sdk-lib DIR]
#     Standalone: safely extracts the candidate, computes/validates its
#     identity (package manifest + optional external candidate manifest)
#     and runs the gate.
#
#   clean_runtime_gate.sh --from-env [--require]
#     Composable dist_verify.sh --check hook: consumes DIST_TARBALL,
#     DIST_BINARY and the candidate identity the orchestrator already
#     validated, without re-extracting or rebuilding. Writes the gate
#     report to DIST_GATE_REPORT and details to DIST_OUT_DIR.
#
# The heavy lifting is tools/clean_runtime_gate.rb; this wrapper only
# resolves paths/identity and isolates extraction with tools/dist_layout.sh.
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
tool_root=$ROOT
RUBY=${RUBY:-ruby}
source "$ROOT/tools/dist_layout.sh"

sha256_file() {
    if [ -n "${RUBY:-}" ] && "$RUBY" -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$1" 2>/dev/null; then
        :
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d" " -f1
    else
        shasum -a 256 "$1" | cut -d" " -f1
    fi
}
sha256_stream() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum | cut -d" " -f1;
    else shasum -a 256 | cut -d" " -f1; fi
}
tree_digest() {
    local dir=$1 f
    (cd "$dir" && { find lib examples -type f 2>/dev/null || true; } | LC_ALL=C sort | while IFS= read -r f; do
        [ -n "$f" ] && printf '%s  %s\n' "$(sha256_file "$f")" "$f"
    done) | sha256_stream
}
abs_path() {
    case "$1" in
        "") printf '' ;;
        /*) printf '%s\n' "$1" ;;
        *) printf '%s/%s\n' "$ROOT" "$1" ;;
    esac
}
clear_stale_outputs_for() {
    # Must run before any rejection path in this wrapper (usage errors,
    # manifest, unsafe-member, tarball or tree-binding checks) so previous
    # evidence can never be mistaken for a fresh gate result. Mirrors the
    # Ruby gate's own cleanup list.
    local dir=$1 rep=$2
    if [ -n "$rep" ]; then rm -f -- "$rep"; fi
    [ -n "$dir" ] || return 0
    rm -f -- \
        "$dir/clean-runtime-details.json" \
        "$dir/clean-runtime-client.json" \
        "$dir/clean-runtime-inspect.log" \
        "$dir/clean-runtime-negative-controls.log" \
        "$dir/embedded-inventory.json"
    return 0
}
clear_stale_outputs() {
    clear_stale_outputs_for "$out_dir" "$report_path"
}
early_cleanup() {
    # Best-effort cleanup for exits before the mode branch resolves paths.
    # Standalone resolves CLI/default paths against the wrapper repo root.
    # From-env cleans absolute CLI destinations and absolute or
    # DIST_REPO_ROOT-resolvable DIST_* destinations; only relative from-env
    # paths with DIST_REPO_ROOT unset remain unresolvable.
    local e_out="" e_report="" d_out d_rep root_hint
    if [ "$mode" = from-env ]; then
        d_out="${DIST_OUT_DIR:-}"
        d_rep="${DIST_GATE_REPORT:-}"
        root_hint="${DIST_REPO_ROOT:-}"
        if [ -n "$root_hint" ]; then
            # CLI --out/--report are resolved against DIST_REPO_ROOT in
            # the from-env branch, so clean both absolute and relative values.
            case "${out_dir:-}" in
                "") ;;
                /*) clear_stale_outputs_for "$out_dir" "" ;;
                *) clear_stale_outputs_for "$root_hint/$out_dir" "" ;;
            esac
            case "${report_path:-}" in
                "") ;;
                /*) clear_stale_outputs_for "" "$report_path" ;;
                *) clear_stale_outputs_for "" "$root_hint/$report_path" ;;
            esac
            if [ -z "$d_out" ]; then d_out=".tmp/clean-runtime"; fi
            case "$d_out" in /*) ;; *) d_out="$root_hint/$d_out" ;; esac
            if [ -z "$d_rep" ]; then d_rep="$d_out/gate-clean-runtime.json"; fi
            case "$d_rep" in /*) ;; *) d_rep="$root_hint/$d_rep" ;; esac
            clear_stale_outputs_for "$d_out" "$d_rep"
        else
            case "${out_dir:-}" in /*) clear_stale_outputs_for "$out_dir" "" ;; esac
            case "${report_path:-}" in /*) clear_stale_outputs_for "" "$report_path" ;; esac
            case "$d_out" in /*) clear_stale_outputs_for "$d_out" "" ;; esac
            case "$d_rep" in /*) clear_stale_outputs_for "" "$d_rep" ;; esac
        fi
        return 0
    fi
    e_out=$(abs_path "${out_dir:-}")
    if [ -n "${report_path:-}" ]; then
        e_report=$(abs_path "$report_path")
    elif [ -n "$e_out" ]; then
        e_report="$e_out/gate-clean-runtime.json"
    fi
    clear_stale_outputs_for "$e_out" "$e_report"
    return 0
}
fail_usage() {
    early_cleanup
    echo "clean-runtime-gate: FAIL - $1" >&2
    exit 2
}

mode=standalone
tarball=""
manifest_in=""
out_dir=".tmp/clean-runtime"
report_path=""
require_mode=0
deadline="${CLEAN_RUNTIME_DEADLINE:-${DIST_CHECK_DEADLINE:-120}}"
sdk_lib="${MCP_SDK_LIB:-$HOME/.local/src/ruby-sdk/lib}"
spinel_src="${SPINEL_SRC:-}"
spinel_prefix="${SPINEL_PREFIX:-}"

args=("$@")
argc=$#
if [ "${1:-}" = "--from-env" ]; then
    mode=from-env
    shift
fi
# Pre-scan raw arguments for output destinations so a usage error during
# the strict parse below can still clear stale evidence at the requested
# paths (best effort; a relative from-env DIST_OUT_DIR without
# DIST_REPO_ROOT cannot be resolved and stays uncleaned). The guarded
# expansion keeps empty arrays safe under bash 3.2 + set -u.
if [ "$argc" -gt 0 ]; then
    prescan=(${args[@]+"${args[@]}"})
    i=0
    while [ $i -lt ${#prescan[@]} ]; do
        case "${prescan[$i]}" in
            --out) if [ $((i + 1)) -lt ${#prescan[@]} ]; then out_dir=${prescan[$((i + 1))]}; fi; i=$((i + 2)) ;;
            --report) if [ $((i + 1)) -lt ${#prescan[@]} ]; then report_path=${prescan[$((i + 1))]}; fi; i=$((i + 2)) ;;
            *) i=$((i + 1)) ;;
        esac
    done
fi
while [ $# -gt 0 ]; do
    case "$1" in
        --require) require_mode=1; shift ;;
        --out) [ $# -ge 2 ] || fail_usage "--out requires a value"; out_dir=$2; shift 2 ;;
        --report) [ $# -ge 2 ] || fail_usage "--report requires a value"; report_path=$2; shift 2 ;;
        --manifest) [ $# -ge 2 ] || fail_usage "--manifest requires a value"; manifest_in=$2; shift 2 ;;
        --deadline) [ $# -ge 2 ] || fail_usage "--deadline requires a value"; deadline=$2; shift 2 ;;
        --sdk-lib) [ $# -ge 2 ] || fail_usage "--sdk-lib requires a value"; sdk_lib=$2; shift 2 ;;
        --spinel-src) [ $# -ge 2 ] || fail_usage "--spinel-src requires a value"; spinel_src=$2; shift 2 ;;
        --spinel-prefix) [ $# -ge 2 ] || fail_usage "--spinel-prefix requires a value"; spinel_prefix=$2; shift 2 ;;
        --) shift; break ;;
        -*) fail_usage "unknown option $1" ;;
        *)
            if [ "$mode" = standalone ] && [ -z "$tarball" ]; then tarball=$1; shift;
            else fail_usage "unexpected argument $1"; fi ;;
    esac
done

work_tmp=$(mktemp -d "${TMPDIR:-/tmp}/ruby-mcp-clean-runtime.XXXXXX")
work_tmp=$(cd "$work_tmp" && pwd -P)
trap 'rm -rf "$work_tmp"' EXIT

if [ "$mode" = from-env ]; then
    early_cleanup
    if [ -z "${DIST_REPO_ROOT:-}" ]; then
        echo "clean-runtime-gate: FAIL - --from-env requires DIST_REPO_ROOT" >&2
        exit 1
    fi
    ROOT=$(cd "$DIST_REPO_ROOT" 2>/dev/null && pwd -P) || {
        echo "clean-runtime-gate: FAIL - DIST_REPO_ROOT is not a directory: $DIST_REPO_ROOT" >&2; exit 1; }
    out_dir=$(abs_path "${DIST_OUT_DIR:-$out_dir}")
    if [ -n "${DIST_GATE_REPORT:-}" ]; then report_path=$(abs_path "$DIST_GATE_REPORT"); fi
    if [ -n "$report_path" ]; then report_path=$(abs_path "$report_path"); fi
    if [ -z "$report_path" ]; then report_path="$out_dir/gate-clean-runtime.json"; fi
    clear_stale_outputs
    : "${DIST_TARBALL:?--from-env requires DIST_TARBALL}"
    : "${DIST_BINARY:?--from-env requires DIST_BINARY}"
    : "${DIST_TARBALL_SHA256:?--from-env requires DIST_TARBALL_SHA256}"
    : "${DIST_BINARY_SHA256:?--from-env requires DIST_BINARY_SHA256}"
    : "${DIST_SOURCE_TREE_SHA256:?--from-env requires DIST_SOURCE_TREE_SHA256}"
    : "${DIST_SOURCE_GIT_COMMIT:?--from-env requires DIST_SOURCE_GIT_COMMIT}"
    : "${DIST_VERSION:?--from-env requires DIST_VERSION}"
    : "${DIST_PLATFORM_SYSTEM:?--from-env requires DIST_PLATFORM_SYSTEM}"
    : "${DIST_PLATFORM_MACHINE:?--from-env requires DIST_PLATFORM_MACHINE}"
    : "${DIST_PINS_FILE:?--from-env requires DIST_PINS_FILE}"
    tarball=$(abs_path "$DIST_TARBALL")
    binary=$(abs_path "$DIST_BINARY")
    source_root=$(cd "$(dirname "$binary")/.." 2>/dev/null && pwd -P) || {
        echo "clean-runtime-gate: FAIL - candidate source root unresolved for $binary" >&2; exit 1; }
    tar_sha=$DIST_TARBALL_SHA256
    bin_sha=$DIST_BINARY_SHA256
    tree_sha=$DIST_SOURCE_TREE_SHA256
    art_commit=$DIST_SOURCE_GIT_COMMIT
    version=$DIST_VERSION
    system_name=$DIST_PLATFORM_SYSTEM
    machine=$DIST_PLATFORM_MACHINE
    pins_file=$(abs_path "$DIST_PINS_FILE")
    if [ -n "${DIST_CANDIDATE_MANIFEST:-}" ]; then manifest_in=$(abs_path "$DIST_CANDIDATE_MANIFEST"); fi
else
    out_dir=$(abs_path "$out_dir")
    report_path=$(abs_path "${report_path:-$out_dir/gate-clean-runtime.json}")
    clear_stale_outputs
    [ -n "$tarball" ] || { echo "clean-runtime-gate: FAIL - usage: clean_runtime_gate.sh <tarball> [--manifest PATH] [--require]" >&2; exit 2; }
    tarball=$(cd "$(dirname "$tarball")" && pwd -P)/$(basename "$tarball")
    [ -f "$tarball" ] || { echo "clean-runtime-gate: FAIL - no such tarball: $tarball" >&2; exit 1; }
    manifest_in=$(abs_path "$manifest_in")
    pins_file="$ROOT/docs/pins/toolchain.json"
    version=$(sed -n 's/^[[:space:]]*VERSION = "\([^"]*\)".*/\1/p' "$ROOT/lib/ruby_mcp/version.rb" | head -1)
    [ -n "$version" ] || { echo "clean-runtime-gate: FAIL - cannot read RubyMCP::VERSION" >&2; exit 1; }
    system_name=$(uname -s)
    machine=$(uname -m)
    expected_name=$(basename "$("$ROOT/tools/dist_name.sh")" .tar.gz)
    actual_base=$(basename "$tarball")
    [ "$actual_base" = "${expected_name}.tar.gz" ] || {
        echo "clean-runtime-gate: FAIL - artifact name $actual_base != expected ${expected_name}.tar.gz" >&2; exit 1; }
    tar_sha=$(sha256_file "$tarball")
    tar_bytes=$(wc -c < "$tarball" | tr -d ' ')

    if [ -n "$manifest_in" ]; then
        [ -f "$manifest_in" ] || { echo "clean-runtime-gate: FAIL - candidate manifest absent: $manifest_in" >&2; exit 1; }
        "$RUBY" "$ROOT/tools/dist_candidate_check.rb" --phase pre \
            --candidate "$manifest_in" --pins "$pins_file" \
            --version "$version" --system "$system_name" --machine "$machine" \
            --tarball-sha256 "$tar_sha" --tarball-bytes "$tar_bytes" || exit 1
    fi
    unsafe_members_gate "$tarball" clean-runtime-gate || exit 1
    extract="$work_tmp/extracted"
    mkdir -p "$extract"
    tar -xzf "$tarball" -C "$extract"
    top=$(dist_resolve_top "$extract" clean-runtime-gate) || exit 1
    plain_entries_gate "$top" clean-runtime-gate || exit 1
    source_root="$top"
    binary="$top/bin/mcp-example-server"
    pkg_manifest="$top/manifest.json"
    [ -x "$binary" ] || { echo "clean-runtime-gate: FAIL - $binary missing or not executable" >&2; exit 1; }
    [ -f "$pkg_manifest" ] || { echo "clean-runtime-gate: FAIL - $pkg_manifest missing" >&2; exit 1; }
    bin_sha=$(sha256_file "$binary")
    tree_sha=$(tree_digest "$top")
    art_commit=$("$RUBY" -rjson -e 'puts JSON.parse(File.read(ARGV[0])).dig("source", "git_commit").to_s' "$pkg_manifest" 2>/dev/null || true)
    [ -n "$art_commit" ] || { echo "clean-runtime-gate: FAIL - package manifest has no source commit" >&2; exit 1; }
    manifest_args=(
        "$RUBY" "$ROOT/tools/dist_manifest_check.rb"
        --package-manifest "$pkg_manifest"
        --artifact-name "$expected_name"
        --binary-sha256 "$bin_sha"
        --source-tree-sha256 "$tree_sha"
        --os "$(printf '%s' "$system_name" | tr '[:upper:]' '[:lower:]')"
        --arch "$machine"
        --pins "$pins_file"
        --expected-version "$version"
    )
    if [ -n "$manifest_in" ]; then
        manifest_args+=(--candidate-manifest "$manifest_in" --candidate-system "$system_name" --candidate-machine "$machine")
        "$RUBY" "$ROOT/tools/dist_candidate_check.rb" --phase package \
            --candidate "$manifest_in" --pins "$pins_file" \
            --version "$version" --system "$system_name" --machine "$machine" \
            --binary-sha256 "$bin_sha" --source-tree-sha256 "$tree_sha" \
            --source-git-commit "$art_commit" || exit 1
    else
        manifest_args+=(--expected-commit "$(git -C "$ROOT" rev-parse HEAD)")
    fi
    "${manifest_args[@]}" || exit 1
fi

# Resolve the pinned Spinel source/prefix from the repository containing
# this wrapper (not DIST_REPO_ROOT, which may be overridden) after stale
# output cleanup so a resolver failure still cannot leave stale evidence.
if [ -z "$spinel_src" ]; then spinel_src=$("$tool_root/tools/spinel_pin.sh" --src); fi
if [ -z "$spinel_prefix" ]; then spinel_prefix=$("$tool_root/tools/spinel_pin.sh" --prefix); fi

[ -f "$tarball" ] || { echo "clean-runtime-gate: FAIL - tarball absent: $tarball" >&2; exit 1; }
[ -f "$binary" ] || { echo "clean-runtime-gate: FAIL - binary absent: $binary" >&2; exit 1; }
[ -d "$source_root/lib" ] && [ -d "$source_root/examples" ] || {
    echo "clean-runtime-gate: FAIL - candidate source root missing lib/examples: $source_root" >&2; exit 1; }
actual_tree_sha=$(tree_digest "$source_root")
[ "$actual_tree_sha" = "$tree_sha" ] || {
    echo "clean-runtime-gate: FAIL - candidate source tree SHA256 $actual_tree_sha != bound $tree_sha" >&2; exit 1; }
mkdir -p "$out_dir" "$(dirname "$report_path")"

gate_args=(
    "$RUBY" "$ROOT/tools/clean_runtime_gate.rb"
    --binary "$binary"
    --tarball "$tarball"
    --work-dir "$work_tmp/gate-work"
    --out-dir "$out_dir"
    --report "$report_path"
    --deadline "$deadline"
    --tarball-sha256 "$tar_sha"
    --binary-sha256 "$bin_sha"
    --source-tree-sha256 "$tree_sha"
    --source-git-commit "$art_commit"
    --version "$version"
    --platform-system "$system_name"
    --platform-machine "$machine"
    --pins "$pins_file"
    --repo-root "$ROOT"
    --source-root "$source_root"
    --spinel-src "$spinel_src"
    --spinel-prefix "$spinel_prefix"
    --sdk-lib "$sdk_lib"
)
if [ -n "$manifest_in" ]; then gate_args+=(--candidate-manifest "$manifest_in"); fi
if [ "$require_mode" -eq 1 ]; then gate_args+=(--require); fi

rc=0
"${gate_args[@]}" || rc=$?
exit "$rc"
