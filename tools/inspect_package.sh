#!/usr/bin/env bash
# Inspect an mcp-slice-server dist tarball: contents whitelist, sizes, and
# shared-library dependencies. Never equates native compilation with
# static linking — the otool/ldd listing is the evidence.
#
# Ported from devflow-spike tools/inspect_package.sh @ 0b14801f —
# provenance in THIRD_PARTY.md.
set -euo pipefail

tarball=${1:?usage: inspect_package.sh <tarball>}
[ -f "$tarball" ] || { echo "inspect: no such tarball: $tarball" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$tarball" -C "$tmp"
top=$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)
bin="$top/bin/mcp-slice-server"

echo "== contents (tar -tzf) =="
tar -tzf "$tarball"

echo "== contents whitelist =="
fail=0
while IFS= read -r entry; do
    case "$entry" in
        */bin/mcp-slice-server|*/README.txt|*/examples/session.jsonl|*/) ;;
        *) echo "inspect: UNEXPECTED entry: $entry" >&2; fail=1 ;;
    esac
done < <(tar -tzf "$tarball")
[ "$fail" -eq 0 ] || exit 1
echo "whitelist: ok"

echo "== sizes =="
wc -c "$tarball" | awk '{print "tarball_bytes=" $1}'
wc -c "$bin" | awk '{print "binary_bytes=" $1}'
echo "extracted_tree_bytes=$(find "$top" -type f -exec wc -c {} + | awk '$2 != "total" {s+=$1} END {print s}')"

echo "== file type =="
file "$bin" || true

echo "== shared libraries =="
case "$(uname -s)" in
    Darwin) otool -L "$bin" ;;
    Linux)
        if command -v ldd >/dev/null 2>&1; then ldd "$bin"; else
            echo "ldd absent; objdump NEEDED:"; objdump -p "$bin" | grep NEEDED || true
        fi ;;
    *) echo "inspect: uname $(uname -s) unsupported — shared libs NOT CHECKED" ;;
esac
