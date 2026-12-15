#!/usr/bin/env bash
# M0-F packaging (issue #7): tar up the Spinel-compiled M0-E slice server
# with an install note and a canned MCP session for clean-runtime smoke.
# Idempotent: the staging dir is removed before repacking. Contents are
# whitelisted by tools/inspect_package.sh.
#
# Ported from devflow-spike tools/package.sh @ 0b14801f — provenance in
# THIRD_PARTY.md. The default toolchain is the pinned install at
# $HOME/.local/spinel-2026.11.29 (docs/pins/toolchain.json); the ambient
# ~/.local/bin/spinel is a different commit and is never used implicitly.
set -euo pipefail

cd "$(dirname "$0")/.."

SPINEL_BIN=${SPINEL:-"$HOME/.local/spinel-2026.11.29/bin/spinel"}
if ! [ -x "$SPINEL_BIN" ] && ! command -v "$SPINEL_BIN" >/dev/null 2>&1; then
    # Without the toolchain no fresh artifact can exist; remove stale ones so
    # dist-* targets report NOT RUN instead of passing on old evidence.
    rm -f build/bin/mcp-slice-server "$(tools/dist_name.sh)"
    echo "dist: NOT RUN - $SPINEL_BIN absent" >&2
    exit 0
fi

tarball=$(tools/dist_name.sh)
name=$(basename "$tarball" .tar.gz)

mkdir -p build/bin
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

COPYFILE_DISABLE=1 tar -czf "$tarball" -C build/dist "$name"
echo "dist: $tarball"
