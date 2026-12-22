#!/usr/bin/env bash
# M0-F packaging (issue #7), preserved for experiment reproducibility
# (issue #61): tar up the Spinel-compiled M0-E slice server with an
# install note and a canned MCP session for clean-runtime smoke. Used
# only by the `slice-dist*` Makefile targets; the product distribution
# is tools/package.sh.
# Idempotent: the staging dir is removed before repacking. Contents are
# whitelisted by tools/inspect_package.sh.
#
# Ported from devflow-spike tools/package.sh @ 0b14801f — provenance in
# THIRD_PARTY.md. The default toolchain is the pinned install resolved
# by tools/spinel_pin.sh (docs/pins/toolchain.json); the ambient
# ~/.local/bin/spinel is a different commit and is never used implicitly.
set -euo pipefail

cd "$(dirname "$0")/.."

SPINEL_BIN=${SPINEL:-$(tools/spinel_pin.sh)}
tarball=$(tools/slice_dist_name.sh)
name=$(basename "$tarball" .tar.gz)
if ! [ -x "$SPINEL_BIN" ] && ! command -v "$SPINEL_BIN" >/dev/null 2>&1; then
    # Without the toolchain no fresh artifact can exist; remove stale ones so
    # dist-* targets report NOT RUN instead of passing on old evidence. The
    # staging tree is an artifact too — it still holds the last binary.
    rm -f build/bin/mcp-slice-server "$tarball"
    rm -rf "build/dist/$name"
    echo "dist: NOT RUN - $SPINEL_BIN absent" >&2
    exit 0
fi

mkdir -p build/bin
# Remove any prior binary first: a compiler that exits 0 without writing
# output must not let a stale artifact be packaged as fresh.
rm -f build/bin/mcp-slice-server
"$SPINEL_BIN" experiments/vertical-slice/mcp_slice_server.rb -o "build/bin/mcp-slice-server"

staging="build/dist/${name}"
rm -rf "$staging"
mkdir -p "$staging/bin" "$staging/examples"

cp "build/bin/mcp-slice-server" "$staging/bin/mcp-slice-server"
cp experiments/vertical-slice/clean_session.jsonl "$staging/examples/session.jsonl"
cat > "$staging/README.txt" <<'EOF'
mcp-slice-server — Spinel-compiled ruby-mcp M0-E vertical slice

A minimal MCP 2025-11-25 server over LF-framed stdio: initialize,
notifications/initialized, tools/list, tools/call (one echo tool).
Validation artifact only — not the library's public API.

Install: copy bin/mcp-slice-server anywhere on PATH. No Ruby or Spinel
runtime is required; see the cross-platform results doc
(docs/results/) for the shared-library inspection that backs this claim
(do not equate native compilation with static linking — check the
`otool -L` / `ldd` output recorded for your platform).

Runtime dependencies:
- System libraries only (see per-platform inspection in docs/results/).
- The server speaks MCP over stdin/stdout only; no network, credentials,
  or files are touched.

Smoke:
  ./bin/mcp-slice-server < examples/session.jsonl
  # -> initialize result, tools/list [echo], tools/call "echo:clean-smoke"
EOF

# Atomic write: a failed tar must not leave a fresh-mtime broken artifact
# that a later `make dist` reports as "ready" (no .DELETE_ON_ERROR cover).
tmp_tarball="$tarball.part"
trap 'rm -f "$tmp_tarball"' EXIT
COPYFILE_DISABLE=1 tar -czf "$tmp_tarball" -C build/dist "$name"
mv "$tmp_tarball" "$tarball"
trap - EXIT
echo "dist: $tarball"
