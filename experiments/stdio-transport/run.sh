#!/bin/sh
# M0-C probe runner (issue #4): compile the probe server natively if the
# pinned Spinel is available, then run the driver matrix on both runtimes.
#
#   run.sh <outdir> [spinel-binary]
#
# The pinned toolchain is resolved by tools/spinel_pin.sh per
# docs/pins/toolchain.json; the ambient ~/.local/bin/spinel is a different
# commit and is never used implicitly. CRuby comes from $RUBY or PATH
# (the pinned record is 3.3.6 via mise).
#
# Everything runs from the repo root with repo-relative paths so committed
# evidence (transcript cmd fields, native.compile.log) carries no
# host-absolute worktree paths; <outdir> and a relative [spinel-binary]
# are absolutized against the caller's cwd first.
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:?"usage: run.sh <outdir> [spinel-binary]"}
SPINEL=${2:-$("$ROOT/tools/spinel_pin.sh")}
RUBY=${RUBY:-ruby}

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
cd "$ROOT"

SERVER="experiments/stdio-transport/stdio_probe_server.rb"
DRIVER="experiments/stdio-transport/stdio_driver.rb"
NATIVE_BIN=".tmp/native/stdio_probe_server"

# Harness-level status follows the sibling Makefile pattern: track a
# status variable and exit with it. A case FAIL inside the driver is a
# recorded divergence (driver still exits 0); a nonzero exit here means
# the harness itself could not evaluate (driver exit 2, compile-fail).
# Diagnostic version prints never contribute, and the first nonzero
# status wins — a recorded "could not evaluate" is not overwritten by a
# later leg's failure kind.
status=0

echo "== cruby =="
"$RUBY" -v || true
"$RUBY" "$DRIVER" --runtime cruby --server "$SERVER" --out "$OUT" || status=$?

echo "== native =="
if ! [ -x "$SPINEL" ]; then
  echo "native probes: NOT RUN - $SPINEL absent"
else
  "$SPINEL" --version
  if "$SPINEL" "$SERVER" -o "$NATIVE_BIN" > "$OUT/native.compile.log" 2>&1; then
    "$RUBY" "$DRIVER" --runtime native --bin "$NATIVE_BIN" --out "$OUT" || status=$?
  else
    echo "native compile: COMPILE-FAIL (log $OUT/native.compile.log)"
    [ "$status" -eq 0 ] && status=1
  fi
fi

exit $status
