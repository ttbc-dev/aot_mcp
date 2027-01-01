#!/usr/bin/env python3
"""Run a command with a wall-clock budget and process-group cleanup.

Usage: run_bounded.py BUDGET_SECONDS SUMMARY_FILE -- command [args...]
Does not capture process stdout/stderr; callers redirect them externally (for
example, `> COMPILE_LOG 2>&1` as shown in commands.txt). Writes a
machine-readable summary line to SUMMARY_FILE. Also samples the process-group
RSS every 3 s and logs summary `peak_tree_kb=`.
"""
import os
import signal
import subprocess
import sys
import threading
import time


def tree_rss_kb(pgid):
    try:
        out = subprocess.check_output(
            ["ps", "-ax", "-o", "pgid=,rss="], text=True, stderr=subprocess.DEVNULL
        )
    except Exception:
        return 0
    total = 0
    for line in out.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and int(parts[0]) == pgid:
            total += int(parts[1])
    return total


def main():
    if len(sys.argv) < 5 or sys.argv[3] != "--":
        print(__doc__, file=sys.stderr)
        sys.exit(2)
    budget = float(sys.argv[1])
    summary_path = sys.argv[2]
    cmd = sys.argv[4:]
    start = time.monotonic()
    proc = subprocess.Popen(cmd, start_new_session=True)
    pgid = proc.pid
    peak_tree_kb = 0
    timed_out = False

    def sample():
        nonlocal peak_tree_kb
        while proc.poll() is None:
            rss = tree_rss_kb(pgid)
            if rss > peak_tree_kb:
                peak_tree_kb = rss
            time.sleep(3)

    t = threading.Thread(target=sample, daemon=True)
    t.start()

    try:
        rc = proc.wait(timeout=budget)
    except subprocess.TimeoutExpired:
        timed_out = True
        try:
            os.killpg(pgid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            proc.wait(timeout=10)
        except subprocess.TimeoutExpired:
            try:
                os.killpg(pgid, signal.SIGKILL)
            except ProcessLookupError:
                pass
            proc.wait()
        rc = -15

    # Ensure no stray descendants survive within the process group.
    if timed_out:
        try:
            os.killpg(pgid, signal.SIGKILL)
        except ProcessLookupError:
            pass
    elapsed = time.monotonic() - start
    t.join(timeout=1)
    with open(summary_path, "w") as f:
        f.write(
            f"rc={rc} timeout={timed_out} elapsed={elapsed:.2f} "
            f"peak_tree_kb={peak_tree_kb}\n"
        )
    sys.exit(rc if not timed_out else 124)


if __name__ == "__main__":
    main()
