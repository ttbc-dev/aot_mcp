#!/bin/sh
# M0-C probe runner (issue #4): compile the probe server natively if the
# pinned Spinel is available, then run the driver matrix on both runtimes.
#
#   run.sh <outdir> [spinel-binary]
#
# The pinned toolchain lives at $HOME/.local/spinel-2026.11.29 per
# docs/pins/toolchain.json; the ambient ~/.local/bin/spinel is a different
# commit and is never used implicitly. CRuby comes from $RUBY or PATH
# (the pinned record is 3.3.6 via mise).
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
OUT=${1:?"usage: run.sh <outdir> [spinel-binary]"}
SPINEL=${2:-"$HOME/.local/spinel-2026.11.29/bin/spinel"}
RUBY=${RUBY:-ruby}
SERVER="$ROOT/experiments/stdio-transport/stdio_probe_server.rb"
DRIVER="$ROOT/experiments/stdio-transport/stdio_driver.rb"
NATIVE_BIN="$ROOT/.tmp/native/stdio_probe_server"

mkdir -p "$OUT" "$ROOT/.tmp/native"

echo "== cruby =="
"$RUBY" -v
"$RUBY" "$DRIVER" --runtime cruby --server "$SERVER" --out "$OUT"

echo "== native =="
if ! [ -x "$SPINEL" ]; then
  echo "native probes: NOT RUN - $SPINEL absent"
  exit 0
fi
"$SPINEL" --version
if "$SPINEL" "$SERVER" -o "$NATIVE_BIN" > "$OUT/native.compile.log" 2>&1; then
  "$RUBY" "$DRIVER" --runtime native --bin "$NATIVE_BIN" --out "$OUT"
else
  echo "native compile: COMPILE-FAIL (log $OUT/native.compile.log)"
fi
