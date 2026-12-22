#!/usr/bin/env bash
# Slice build-once-verify-many orchestrator (issue #7, PR #20
# hardening). Preserved for M0 experiment reproducibility (issue #61):
# run by the `slice-dist-verify` Makefile target. The PRODUCT
# distribution verifier is tools/dist_verify.sh.
# Verifies ONE dist tarball across every M0-F check and writes a
# manifest.json binding each result to the artifact's SHA256 — the
# "same artifact" proof the review requires. A missing artifact is an
# explicit FAIL here (CI contract); the local NOT RUN semantics live in
# `make dist` / tools/dist_require.sh.
#
#   slice_dist_verify.sh <tarball> [--out DIR] [--sdk-lib DIR] [--samples N]
#
# Checks (all against the same tarball / its extracted binary):
#   inspect      contents whitelist + dependency gate + sizes
#   clean-smoke  env -i session from a cwd outside the checkout,
#                semantic wire oracle
#   measure      startup/session/bulk wall+RSS observations (sha-checked)
#   battery      24-case protocol battery at the extracted binary;
#                summary JSON is parsed — a case FAIL fails the check
#   sdk          real ruby-sdk client smoke (only with --sdk-lib;
#                recorded SKIPPED otherwise — never counted as PASS)
#
# Harness-side env: RUBY (driver + oracle + manifest) and PYTHON
# (measure) may be overridden; they never enter the clean-env child.
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
source tools/dist_layout.sh

RUBY=${RUBY:-ruby}
PYTHON=${PYTHON:-python3}

tarball=""
out=".tmp/dist-verify"
sdk_lib=""
samples=${MEASURE_SAMPLES:-30}
while [ $# -gt 0 ]; do
    case "$1" in
        --out|--sdk-lib|--samples)
            [ -n "${2:-}" ] || { echo "dist-verify: flag $1 requires a value" >&2; exit 2; }
            case "$1" in
                --out) out=$2 ;;
                --sdk-lib) sdk_lib=$2 ;;
                --samples) samples=$2 ;;
            esac
            shift 2 ;;
        -*) echo "dist-verify: unknown flag $1" >&2; exit 2 ;;
        *) [ -z "$tarball" ] || { echo "dist-verify: unexpected extra argument: $1" >&2; exit 2; }
           tarball=$1; shift ;;
    esac
done
[ -n "$tarball" ] || { echo "usage: dist_verify.sh <tarball> [--out DIR] [--sdk-lib DIR] [--samples N]" >&2; exit 2; }
[ -f "$tarball" ] || {
    echo "dist-verify: FAIL - artifact $tarball absent" >&2
    echo "dist-verify: run 'make dist' first; if the pinned toolchain is" >&2
    echo "dist-verify: absent this is a NOT RUN condition, not a pass" >&2
    exit 1
}
tarball=$(cd "$(dirname "$tarball")" && pwd)/$(basename "$tarball")

# --out starts clean: a stale per-check artifact from an earlier run
# (e.g. an old sdk-smoke-packaged.json surviving a later SKIPPED sdk
# check) must not be mistakable for fresh evidence. Only this tool's own
# outputs are removed — foreign files in --out are left alone.
mkdir -p "$out"
rm -rf "$out/extracted" "$out/battery"
rm -f "$out/inspect.log" "$out/clean-smoke.log" "$out/measure.log" "$out/battery.log" \
      "$out"/*.log.err "$out/manifest.json" "$out/measure.json" \
      "$out/bulk-session.jsonl" "$out/sdk-smoke-packaged.json" "$out/sdk-smoke-packaged.json.err"
out=$(cd "$out" && pwd)

sha256() { "$RUBY" -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$1"; }

tar_sha=$(sha256 "$tarball")
tar_bytes=$(wc -c < "$tarball" | tr -d ' ')

# Extract once: the binary-level checks (measure, battery, sdk) run
# against THIS copy; inspect and clean-smoke re-extract their own copy
# from the SAME tarball. Either way every check is bound to both
# tarball_sha256 and binary_sha256 in the manifest below.
unsafe_members_gate "$tarball" dist-verify || exit 1
extract="$out/extracted"
rm -rf "$extract"
mkdir -p "$extract"
tar -xzf "$tarball" -C "$extract"
top=$(dist_resolve_top "$extract" dist-verify) || exit 1
# Same plain-entries gate inspect applies: this consumer hashes and
# later execs the extracted binary, so symlink/fifo/device entries must
# FAIL here too — resolve_top's [ -d ] follows links.
plain_entries_gate "$top" dist-verify || exit 1
bin="$top/bin/mcp-slice-server"
session="$top/examples/session.jsonl"
[ -x "$bin" ] || { echo "dist-verify: FAIL - $bin missing in tarball" >&2; exit 1; }
bin_sha=$(sha256 "$bin")
bin_bytes=$(wc -c < "$bin" | tr -d ' ')

# The path recorded in battery transcripts / the sdk smoke cmd is the
# repo-relative one when under the checkout — committed evidence must
# not carry host-absolute worktree paths.
bin_rel=$bin; case "$bin" in "$ROOT"/*) bin_rel=${bin#"$ROOT"/} ;; esac

# Same rule for paths this script itself prints into committed logs:
# strip the checkout prefix when the path lives under it.
rel() { case "$1" in "$ROOT"/*) echo "${1#"$ROOT"/}" ;; *) echo "$1" ;; esac; }

echo "dist-verify: artifact"
echo "  tarball: $(rel "$tarball")"
echo "  tarball sha256: $tar_sha ($tar_bytes bytes)"
echo "  binary sha256:  $bin_sha ($bin_bytes bytes)"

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

# Battery wrapper: slice_driver exits 0 even with case FAILs (a recorded
# divergence is a deliverable) — parse the summary so a case FAIL or a
# missing summary fails the check.
battery_check() {
    "$RUBY" experiments/vertical-slice/slice_driver.rb --runtime native \
        --bin "$bin_rel" --out "$out/battery" || return $?
    "$RUBY" -rjson -e '
        s = JSON.parse(File.read(ARGV[0]))
        bad = s["cases"].reject { |_k, v| v == "PASS" }
        if bad.empty?
          puts "battery: all #{s["cases"].size} cases PASS"
        else
          warn "battery: case FAILs: #{bad.map { |k, v| "#{k} (#{v})" }.join("; ")}"
          exit 1
        end
    ' "$out/battery/summary-native.json"
}

run_check inspect "$out/inspect.log" \
    tools/inspect_package.sh --slice "$tarball"
run_check clean-smoke "$out/clean-smoke.log" \
    env "RUBY=$RUBY" tools/clean_runtime_smoke.sh "$tarball"
run_check measure "$out/measure.log" \
    "$PYTHON" tools/measure.py --binary "$bin" --session "$session" \
        --tarball "$tarball" --samples "$samples" --out "$out/measure.json"
run_check battery "$out/battery.log" battery_check

if [ -n "$sdk_lib" ]; then
    run_check sdk "$out/sdk-smoke-packaged.json" \
        "$RUBY" -I "$sdk_lib" experiments/vertical-slice/sdk_client_smoke.rb \
            --runtime native --bin "$bin_rel"
else
    CHECK_NAMES+=("sdk"); CHECK_STATUS+=("SKIPPED")
    echo "== sdk == SKIPPED (no --sdk-lib; never counted as PASS)"
fi

# Manifest: every check bound to the artifact it ran against.
manifest="$out/manifest.json"
{
    printf '{\n'
    printf '  "recorded_at": "%s",\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf '  "platform": {"system": "%s", "machine": "%s"},\n' "$(uname -s)" "$(uname -m)"
    printf '  "artifact": {\n'
    printf '    "tarball": "%s",\n' "${tarball#"$ROOT"/}"
    printf '    "tarball_sha256": "%s",\n' "$tar_sha"
    printf '    "tarball_bytes": %s,\n' "$tar_bytes"
    printf '    "binary_sha256": "%s",\n' "$bin_sha"
    printf '    "binary_bytes": %s\n' "$bin_bytes"
    printf '  },\n'
    printf '  "checks": [\n'
    for i in "${!CHECK_NAMES[@]}"; do
        sep=","; [ "$i" -eq $((${#CHECK_NAMES[@]} - 1)) ] && sep=""
        # A SKIPPED check verified nothing — null shas, never a binding it
        # did not run against.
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
} > "$manifest"

overall=PASS
for s in "${CHECK_STATUS[@]}"; do
    [ "$s" = "FAIL" ] && overall=FAIL
done
echo "dist-verify: $overall (manifest: $(rel "$manifest"))"
[ "$overall" = PASS ]
