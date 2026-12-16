#!/bin/sh
# M0-E slice runner (issue #6): compile the vertical-slice server natively
# if the pinned Spinel is available, run the driver battery on both
# runtimes, then drive the real-client smoke (official ruby-sdk, legacy
# mode) when MCP_SDK_LIB points at a checkout's lib/.
#
#   run.sh <outdir> [spinel-binary]
#
# Environment:
#   RUBY         CRuby interpreter (default: ruby on PATH; the pinned
#                record is 3.3.6 via mise)
#   MCP_SDK_LIB  path to the pinned ruby-sdk checkout's lib/ (e.g.
#                .../modelcontextprotocol/ruby-sdk/lib). Absent -> the
#                real-client smoke records NOT RUN, never a fake pass.
#
# The pinned toolchain is resolved by tools/spinel_pin.sh per
# docs/pins/toolchain.json; the ambient ~/.local/bin/spinel is a different
# commit and is never used implicitly.
#
# Everything runs from the repo root with repo-relative paths so committed
# evidence (transcript cmd fields, native.compile.log) carries no
# host-absolute worktree paths; <outdir>, a relative [spinel-binary], and
# MCP_SDK_LIB are absolutized against the caller's cwd first.
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:?"usage: run.sh <outdir> [spinel-binary]"}
SPINEL=${2:-$("$ROOT/tools/spinel_pin.sh")}
RUBY=${RUBY:-ruby}
MCP_SDK_LIB=${MCP_SDK_LIB:-}

mkdir -p "$OUT" "$ROOT/.tmp/native"
OUT=$(CDPATH= cd -- "$OUT" && pwd)
# A bare PATH-searchable name is resolved via `command -v` — the same
# override contract the dist tools (package.sh, dist_require.sh) accept;
# a relative path is absolutized against the caller's cwd.
case $SPINEL in
  /*) ;;
  */*) SPINEL=$(CDPATH= cd -- "$(dirname -- "$SPINEL")" && pwd)/$(basename -- "$SPINEL") ;;
  *) resolved=$(command -v "$SPINEL" 2>/dev/null) && SPINEL=$resolved ;;
esac
case $MCP_SDK_LIB in
  "") ;;
  /*) ;;
  *) MCP_SDK_LIB=$(CDPATH= cd -- "$MCP_SDK_LIB" && pwd) ;;
esac
cd "$ROOT"

SERVER="experiments/vertical-slice/mcp_slice_server.rb"
DRIVER="experiments/vertical-slice/slice_driver.rb"
SMOKE="experiments/vertical-slice/sdk_client_smoke.rb"
NATIVE_BIN=".tmp/native/mcp_slice_server"

# Harness-level status follows the sibling Makefile pattern: track a
# status variable and exit with it. A case FAIL inside the driver is a
# recorded divergence (driver still exits 0); a nonzero exit here means
# the harness itself could not evaluate (driver exit 2, compile-fail).
# The first nonzero status wins.
status=0

echo "== cruby =="
"$RUBY" -v || true
"$RUBY" "$DRIVER" --runtime cruby --server "$SERVER" --out "$OUT" || status=$?

echo "== native =="
native_ok=0
if ! [ -x "$SPINEL" ]; then
  echo "native probes: NOT RUN - $SPINEL absent"
else
  "$SPINEL" --version
  if "$SPINEL" "$SERVER" -o "$NATIVE_BIN" > "$OUT/native.compile.log" 2>&1; then
    native_ok=1
    "$RUBY" "$DRIVER" --runtime native --bin "$NATIVE_BIN" --out "$OUT" || status=$?
  else
    echo "native compile: COMPILE-FAIL (log $OUT/native.compile.log)"
    [ "$status" -eq 0 ] && status=1
  fi
fi

echo "== real-client smoke (ruby-sdk legacy mode) =="
if [ -z "$MCP_SDK_LIB" ] || ! [ -f "$MCP_SDK_LIB/mcp.rb" ]; then
  echo "sdk smoke: NOT RUN - MCP_SDK_LIB does not point at a ruby-sdk lib/ (got '${MCP_SDK_LIB:-unset}')"
else
  "$RUBY" -I "$MCP_SDK_LIB" "$SMOKE" --runtime cruby --server "$SERVER" \
    > "$OUT/sdk-smoke-cruby.json"
  rc=$?
  cat "$OUT/sdk-smoke-cruby.json"
  [ "$rc" -eq 1 ] && echo "sdk smoke cruby: FAIL" || true
  [ "$rc" -eq 2 ] && [ "$status" -eq 0 ] && status=2
  if [ "$native_ok" -eq 1 ]; then
    "$RUBY" -I "$MCP_SDK_LIB" "$SMOKE" --runtime native --bin "$NATIVE_BIN" \
      > "$OUT/sdk-smoke-native.json"
    rc=$?
    cat "$OUT/sdk-smoke-native.json"
    [ "$rc" -eq 1 ] && echo "sdk smoke native: FAIL" || true
    [ "$rc" -eq 2 ] && [ "$status" -eq 0 ] && status=2
  else
    echo "sdk smoke native: NOT RUN - no native binary"
  fi
fi

exit $status
