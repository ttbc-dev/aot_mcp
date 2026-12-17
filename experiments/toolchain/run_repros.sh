#!/bin/sh
# M0-F per-platform divergence check (issue #7): compile and run each
# experiments/toolchain repro under the pinned Spinel and record the
# observed outcome against its documented expectation
# (experiments/toolchain/README.md). Observational — the per-line verdict
# is the deliverable; the script exits nonzero only when it cannot run at
# all (missing toolchain). NOT RUN is reported, never faked.
#
#   run_repros.sh [--require] [spinel-binary] [outdir]
#
# Defaults: the pinned install resolved by tools/spinel_pin.sh
# (docs/pins/toolchain.json); logs under .tmp/toolchain-repros/.
# --require turns an absent toolchain into exit 1 — CI passes it so a
# NOT RUN can never masquerade as green — and also fails on verdicts
# that diverge from the recorded expectations (UNEXPECTED, CONTROL
# FAIL, COMPILE-FAIL, R01 reappearing, unclassified repros).
# Without --require the run is purely observational: unexpected
# verdicts are logged and counted in the summary, the script still
# exits 0.
set -u

REQUIRE=0
[ "${1:-}" = "--require" ] && { REQUIRE=1; shift; }

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
SPINEL=${1:-$("$ROOT/tools/spinel_pin.sh")}
OUT=${2:-"$ROOT/.tmp/toolchain-repros"}

# Absolutize against the caller's cwd BEFORE cd "$ROOT" — a relative
# [outdir] or [spinel-binary] must resolve where the caller wrote it,
# not under the repo root (same convention as vertical-slice/run.sh).
# A bare PATH-searchable name stays as-is for command -v resolution —
# the same override contract the dist tools accept.
mkdir -p "$OUT"
OUT=$(CDPATH= cd -- "$OUT" && pwd)
case $SPINEL in
  /*) ;;
  */*) SPINEL=$(CDPATH= cd -- "$(dirname -- "$SPINEL")" && pwd)/$(basename -- "$SPINEL") ;;
  *) resolved=$(command -v "$SPINEL" 2>/dev/null) && SPINEL=$resolved ;;
esac
cd "$ROOT"

echo "platform: $(uname -sm)"
if ! [ -x "$SPINEL" ] && ! command -v "$SPINEL" >/dev/null 2>&1; then
  echo "toolchain repros: NOT RUN - $SPINEL absent"
  [ "$REQUIRE" -eq 1 ] && exit 1
  exit 0
fi
"$SPINEL" --version || true

faults=0
for src in experiments/toolchain/*.rb; do
  name=$(basename "$src" .rb)
  bin="$OUT/$name"
  log="$OUT/$name.compile.log"
  if ! "$SPINEL" "$src" -o "$bin" > "$log" 2>&1; then
    echo "$name: COMPILE-FAIL (log $log)"
    faults=$((faults + 1))
    continue
  fi
  run_log="$OUT/$name.run.log"
  # Bounded wait: a hung repro binary is a recorded UNEXPECTED verdict,
  # never a stall until the CI job timeout. The watcher's fds are closed
  # so an orphaned sleep (watcher killed, sleep reaped late) cannot hold
  # this script's stdout pipe open.
  "$bin" > "$run_log" 2>&1 & bin_pid=$!
  ( sleep 30; kill -KILL "$bin_pid" 2>/dev/null ) >&- 2>&- & watcher=$!
  rc=0; wait "$bin_pid" || rc=$?
  kill "$watcher" 2>/dev/null || true; wait "$watcher" 2>/dev/null || true
  stdout_head=$(head -1 "$run_log")
  stderr_note=$(grep -m1 "Error\|error" "$run_log" || true)
  case "$name" in
    set_select_dispatch_fail|set_select_dispatch_include_fail|set_select_via_implicit_caller)
      # R01 is FIXED on the pin (matz/spinel#15024, verified by issue
      # #14): correct dispatch = [1, 2, 3], exit 0. The recorded
      # defect's NoMethodError signature returning is a regression —
      # R01 PRESENT — and lands in faults. A *different* private-method
      # error (another misdispatched name, a new defect of the same
      # shape) is not the recorded defect — it lands in UNEXPECTED for
      # classification.
      if [ "$rc" -eq 0 ] && grep -q "\[1, 2, 3\]" "$run_log"; then
        verdict="R01 fixed (expected on this pin)"
      elif [ "$rc" -ne 0 ] && grep -q "private method 'select' called for an instance of Set" "$run_log"; then
        verdict="R01 PRESENT (regression — upstream fix lost?)"
      else
        verdict="UNEXPECTED (rc=$rc)"
      fi ;;
    set_select_dispatch_ordered_pass)
      # Control: must pass everywhere.
      if [ "$rc" -eq 0 ] && grep -q "\[1, 2, 3\]" "$run_log"; then
        verdict="control PASS"
      else
        verdict="CONTROL FAIL (rc=$rc)"
      fi ;;
    yield_ensure_raise|yield_ensure_control)
      # Correct delivery = raise propagates (nonzero exit).
      if [ "$rc" -ne 0 ] && grep -q "RuntimeError\|boom" "$run_log"; then
        verdict="correct delivery"
      else
        verdict="UNEXPECTED (rc=$rc, out: $stdout_head)"
      fi ;;
    yield_ensure_nested_rescue)
      if [ "$rc" -eq 0 ] && grep -q "done" "$run_log"; then
        verdict="correct delivery"
      else
        verdict="UNEXPECTED (rc=$rc, out: $stdout_head)"
      fi ;;
    stored_block_ensure)
      if [ "$rc" -eq 0 ] && grep -q "clean" "$run_log"; then
        verdict="PASS"
      else
        verdict="UNEXPECTED (rc=$rc, out: $stdout_head)"
      fi ;;
    *)
      verdict="observed rc=$rc" ;;
  esac
  # Recorded expectations stay green; everything else is a fault —
  # an unexpected platform outcome, a broken control, expectation drift
  # (R01 reappearing), or a repro nobody classified.
  case "$verdict" in
    "R01 fixed"*|control\ PASS|correct\ delivery|PASS) ;;
    *) faults=$((faults + 1)) ;;
  esac
  echo "$name: $verdict (rc=$rc; ${stderr_note:-stdout: $stdout_head})"
done

echo "toolchain repros: $faults fault/unexpected verdict(s)"
if [ "$REQUIRE" -eq 1 ] && [ "$faults" -gt 0 ]; then
  echo "toolchain repros: FAIL - unexpected verdicts (--require)"
  exit 1
fi
