#!/usr/bin/env bash
# Clean-runtime demonstration (issue #7): run the PACKAGED slice binary
# with env -i and a PATH that resolves no ruby/python/spinel/gh, feed it
# the bundled MCP session, and assert on the wire responses — not merely
# the process exit.
#
# Ported from devflow-spike tools/clean_runtime_smoke.sh @ 0b14801f —
# provenance in THIRD_PARTY.md. Protocol assertions are re-derived for
# the ruby-mcp slice (the spike asserted a CLI fingerprint).
set -euo pipefail

tarball=${1:?usage: clean_runtime_smoke.sh <tarball>}
[ -f "$tarball" ] || { echo "smoke: no such tarball: $tarball" >&2; exit 1; }

RUBY=${RUBY:-ruby}

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$tarball" -C "$tmp"
top=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
bin="$top/bin/mcp-slice-server"
session="$top/examples/session.jsonl"
empty="$tmp/empty-path"
mkdir "$empty"

# Run a shell probe under the stripped env (absolute /bin/sh; nothing else resolves).
stripped() { env -i PATH="$empty" /bin/sh -c "$1"; }

echo "== env precondition: ruby/python/spinel/gh must NOT resolve =="
for tool in ruby python3 python spinel spin gh; do
    if stripped "command -v $tool" >/dev/null 2>&1; then
        echo "smoke: FAIL - '$tool' resolves under stripped PATH" >&2
        exit 1
    fi
    echo "  $tool: absent"
done

run() { env -i PATH="$empty" "$bin" "$@"; }

echo "== MCP session under env -i (bundled session.jsonl) =="
out="$tmp/stdout.txt"
err="$tmp/stderr.txt"
rc=0
run < "$session" > "$out" 2> "$err" || rc=$?
if [ "$rc" -ne 0 ]; then
    echo "smoke: FAIL - packaged binary exited $rc under env -i" >&2
    cat "$err" >&2 || true
    exit 1
fi

echo "== stdout: every line is a valid JSON-RPC message =="
lines=$(wc -l < "$out" | tr -d ' ')
echo "  stdout lines: $lines"
[ "$lines" -eq 3 ] || { echo "smoke: FAIL - expected 3 replies (4 frames, 1 notification), got $lines" >&2; exit 1; }
"$RUBY" -rjson -e 'ARGF.each_line { |l| JSON.parse(l) }' < "$out" || {
    echo "smoke: FAIL - non-JSON output on stdout" >&2; exit 1; }

echo "== response contents =="
grep -q '"protocolVersion":"2025-11-25"' "$out" || {
    echo "smoke: FAIL - initialize result missing protocolVersion 2025-11-25" >&2; exit 1; }
grep -q '"serverInfo":{"name":"ruby-mcp-m0e-slice"' "$out" || {
    echo "smoke: FAIL - initialize result missing serverInfo name" >&2; exit 1; }
grep -q '"name":"echo"' "$out" || {
    echo "smoke: FAIL - tools/list missing echo tool" >&2; exit 1; }
grep -q '"text":"echo:clean-smoke"' "$out" || {
    echo "smoke: FAIL - tools/call missing echo:clean-smoke" >&2; exit 1; }
grep -q '"isError":false' "$out" || {
    echo "smoke: FAIL - tools/call isError != false" >&2; exit 1; }
echo "  initialize / tools/list / tools/call: ok"

echo "== stderr diagnostics (stdout stays a pure MCP stream) =="
grep -q "mcp-slice-server ready" "$err" || {
    echo "smoke: FAIL - no ready diagnostic on stderr" >&2; exit 1; }
grep -q "^eof" "$err" || {
    echo "smoke: FAIL - no eof diagnostic on stderr" >&2; exit 1; }
echo "  ready + eof: ok"

echo "smoke: PASS (packaged binary served initialize + tools/list + tools/call with no ruby/python/spinel/gh on PATH)"
