#!/usr/bin/env python3
"""M0-F measurement harness (issue #7).

Runs each workload N times as a fresh process of the PACKAGED slice
binary, records per-sample wall time and per-child peak RSS
(os.wait4 rusage.ru_maxrss; bytes on macOS, KiB on Linux — the unit is
recorded, never silently converted from the wrong base), plus
binary/tarball/install-tree sizes. The server is stdio-driven, so each
workload pairs the binary with a recorded stdin file. Ambient-python dev
tool: the binary under measurement has no Python dependency.

Output: JSON report (atomic write). These are observations, not gates.

Ported from devflow-spike tools/measure.py @ 0b14801f — provenance in
THIRD_PARTY.md. Workloads are re-derived for the MCP slice (the spike
measured a snapshot-selection CLI).
"""
from __future__ import annotations

import argparse
import atexit
import hashlib
import json
import os
import platform
import resource
import shutil
import statistics
import subprocess
import sys
import tempfile
import threading
import time


def display_path(path: str) -> str:
    """Committed evidence stays host-independent: paths under the cwd are
    recorded repo-relative, everything else absolute."""
    cwd = os.path.abspath(os.getcwd())
    if path == cwd or path.startswith(cwd + os.sep):
        return os.path.relpath(path, cwd)
    return path


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return "sha256:" + h.hexdigest()


# Sibling harnesses bound their waits (sdk_client_smoke.rb SMOKE_TIMEOUT)
# — a hung packaged binary must record a FAIL, never stall the gating
# step until the CI job timeout.
SAMPLE_DEADLINE_S = 30


def wait4_deadline(pid: int, deadline_s: float) -> tuple[int, resource.struct_rusage]:
    """os.wait4 with a wall deadline: a timer thread SIGKILLs the child
    on expiry; the blocking wait4 returns its killed status and rusage.
    The wait stays blocking (no poll loop) so the deadline mechanism
    itself adds nothing to the measured wall time."""
    def reap_kill() -> None:
        try:
            os.kill(pid, 9)
        except OSError:
            pass

    timer = threading.Timer(deadline_s, reap_kill)
    timer.start()
    try:
        _, status, ru = os.wait4(pid, 0)
    finally:
        timer.cancel()
    return status, ru


def run_sample(argv: list[str], stdin_path: str | None) -> dict:
    start = time.perf_counter()
    if stdin_path is None:
        proc = subprocess.Popen(
            argv, stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        status, ru = wait4_deadline(proc.pid, SAMPLE_DEADLINE_S)
    else:
        with open(stdin_path, "rb") as stdin:
            proc = subprocess.Popen(
                argv, stdin=stdin,
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            status, ru = wait4_deadline(proc.pid, SAMPLE_DEADLINE_S)
    wall_ms = (time.perf_counter() - start) * 1000.0
    proc.returncode = os.waitstatus_to_exitcode(status)
    return {
        "wall_ms": round(wall_ms, 3),
        "exit": proc.returncode,
        "max_rss_raw": ru.ru_maxrss,
    }


def summarize(samples: list[dict]) -> dict:
    walls = [s["wall_ms"] for s in samples]
    rss = [s["max_rss_raw"] for s in samples]
    return {
        "n": len(samples),
        "wall_ms": {
            "min": round(min(walls), 3),
            "median": round(statistics.median(walls), 3),
            "mean": round(statistics.mean(walls), 3),
            "max": round(max(walls), 3),
        },
        "max_rss_raw": {"min": min(rss), "median": statistics.median(rss), "max": max(rss)},
        "exits": sorted({s["exit"] for s in samples}),
    }


def make_bulk_session(path: str, n_calls: int) -> None:
    """Deterministic pipelined session: initialize + initialized +
    n tools/call echo requests written back-to-back."""
    frames = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize",
         "params": {"protocolVersion": "2025-11-25"}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
    ]
    for i in range(1, n_calls + 1):
        frames.append({"jsonrpc": "2.0", "id": i, "method": "tools/call",
                       "params": {"name": "echo",
                                  "arguments": {"text": f"bulk-{i}"}}})
    with open(path, "w", encoding="utf-8") as f:
        for frame in frames:
            f.write(json.dumps(frame, separators=(",", ":")) + "\n")


def tree_bytes(root: str) -> int:
    total = 0
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            total += os.path.getsize(os.path.join(dirpath, name))
    return total


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--binary", required=True)
    ap.add_argument("--session", required=True,
                    help="canned MCP session file (as bundled in the tarball)")
    ap.add_argument("--tarball", default=None, help="optional dist tarball to size/extract")
    ap.add_argument("--samples", type=int, default=None,
                    help="samples per workload (default: $MEASURE_SAMPLES or 30)")
    ap.add_argument("--bulk-calls", type=int, default=200)
    ap.add_argument("--out", default=None, help="JSON report path (atomic write)")
    args = ap.parse_args()

    if args.samples is not None:
        n_samples = args.samples
    else:
        try:
            n_samples = int(os.environ.get("MEASURE_SAMPLES", "30"))
        except ValueError:
            print(f"measure: FAIL - MEASURE_SAMPLES is not an integer: "
                  f"{os.environ['MEASURE_SAMPLES']!r}", file=sys.stderr)
            return 1
    if n_samples < 1:
        print(f"measure: FAIL - --samples must be >= 1 (got {n_samples})", file=sys.stderr)
        return 1

    binary = os.path.abspath(args.binary)
    if not os.path.isfile(binary):
        print(f"measure: no such binary: {binary}", file=sys.stderr)
        return 1
    session = os.path.abspath(args.session)
    if not os.path.isfile(session):
        print(f"measure: no such session file: {session}", file=sys.stderr)
        return 1
    rss_unit = "bytes" if sys.platform == "darwin" else "kilobytes"

    if args.out:
        # Persist the generated workload next to the report so the measured
        # input is itself recorded evidence, not a vanished tempfile.
        work = os.path.dirname(os.path.abspath(args.out))
        os.makedirs(work, exist_ok=True)
    else:
        # No --out: the workload dir is scratch — clean it on exit instead
        # of leaking one mktemp dir per run.
        work = tempfile.mkdtemp(prefix="measure-")
        atexit.register(shutil.rmtree, work, True)
    bulk_session = os.path.join(work, "bulk-session.jsonl")
    make_bulk_session(bulk_session, args.bulk_calls)

    extracted_bytes = None
    tarball_bin_sha = None
    tarball_session_sha = None
    if args.tarball:
        with tempfile.TemporaryDirectory(prefix="measure-extract-") as ext:
            try:
                subprocess.run(["tar", "-xzf", args.tarball, "-C", ext], check=True)
            except (subprocess.CalledProcessError, OSError) as e:
                print(f"measure: FAIL - cannot extract tarball {args.tarball}: {e}",
                      file=sys.stderr)
                return 1
            # Canonical layout — the same contract dist_resolve_top +
            # plain_entries_gate enforce for the shell consumers: exactly
            # one top-level directory (not a symlink — isdir would follow
            # it), plain files/dirs only, binary at <top>/bin/, session
            # at <top>/examples/. A name-matched walk would still accept
            # nested placements the other gates reject. The gates run
            # before tree_bytes so a broken/absent symlink target fails
            # as a gate verdict, never as an uncaught getsize error.
            top_entries = os.listdir(ext)
            top = os.path.join(ext, top_entries[0]) if len(top_entries) == 1 else None
            if top is None or os.path.islink(top) or not os.path.isdir(top):
                print("measure: FAIL - non-canonical package layout: "
                      "expected exactly one top-level directory",
                      file=sys.stderr)
                return 1
            for dirpath, dirnames, filenames in os.walk(top):
                for entry in dirnames + filenames:
                    p = os.path.join(dirpath, entry)
                    if os.path.islink(p) or not (os.path.isfile(p) or os.path.isdir(p)):
                        print(f"measure: FAIL - non-plain entry in package: {p}",
                              file=sys.stderr)
                        return 1
            extracted_bin = os.path.join(top, "bin", "mcp-slice-server")
            if not os.path.isfile(extracted_bin):
                print("measure: FAIL - no bin/mcp-slice-server under the "
                      "package's top-level directory", file=sys.stderr)
                return 1
            tarball_bin_sha = sha256_file(extracted_bin)
            shipped_session = os.path.join(top, "examples", "session.jsonl")
            if not os.path.isfile(shipped_session):
                print("measure: FAIL - no examples/session.jsonl in tarball "
                      "alongside the binary", file=sys.stderr)
                return 1
            tarball_session_sha = sha256_file(shipped_session)
            extracted_bytes = tree_bytes(ext)

    binary_sha = sha256_file(binary)
    if tarball_bin_sha is not None and tarball_bin_sha != binary_sha:
        print("measure: FAIL - --binary sha256 != tarball binary sha256 "
              f"({binary_sha} != {tarball_bin_sha}); the measured object must be "
              "the shipped artifact", file=sys.stderr)
        return 1
    session_sha = sha256_file(session)
    if tarball_session_sha is not None and tarball_session_sha != session_sha:
        print("measure: FAIL - --session sha256 != packaged "
              f"examples/session.jsonl sha256 ({session_sha} != "
              f"{tarball_session_sha}); the measured input must be the "
              "shipped session", file=sys.stderr)
        return 1

    workloads = {
        "startup (stdin EOF)": {"argv": [binary], "stdin": None},
        "mcp session (4 frames)": {"argv": [binary], "stdin": session},
        f"echo bulk ({args.bulk_calls} pipelined calls)": {
            "argv": [binary], "stdin": bulk_session},
    }

    report = {
        "recorded_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "platform": {
            "system": platform.system(), "release": platform.release(),
            "machine": platform.machine(),
        },
        "binary": {
            "path": display_path(binary),
            "bytes": os.path.getsize(binary),
            "sha256": binary_sha,
        },
        "package": None,
        "rss_unit": rss_unit,
        "samples_per_workload": n_samples,
        "inputs": {
            "session": {"path": display_path(session), "bytes": os.path.getsize(session),
                        "sha256": session_sha},
            "bulk_session": {
                "path": display_path(os.path.abspath(bulk_session)),
                "calls": args.bulk_calls,
                "bytes": os.path.getsize(bulk_session),
                "sha256": sha256_file(bulk_session),
                "generator": "tools/measure.py make_bulk_session (deterministic, seed-free)",
            },
        },
        "workloads": {},
    }
    if args.tarball:
        report["package"] = {
            "tarball": display_path(os.path.abspath(args.tarball)),
            "tarball_bytes": os.path.getsize(args.tarball),
            "extracted_tree_bytes": extracted_bytes,
            "extracted_binary_sha256": tarball_bin_sha,
            "packaged_session_sha256": tarball_session_sha,
            "binary_matches_shipped": tarball_bin_sha == binary_sha,
            "session_matches_shipped": tarball_session_sha == session_sha,
        }

    for name, spec in workloads.items():
        samples = [run_sample(spec["argv"], spec["stdin"]) for _ in range(n_samples)]
        bad = sorted({s["exit"] for s in samples if s["exit"] != 0})
        if bad:
            print(f"measure: FAIL - workload '{name}' had non-zero exit(s): "
                  f"{bad} (a deadline kill reports -9)", file=sys.stderr)
            return 1
        report["workloads"][name] = {
            "stdin": display_path(spec["stdin"]) if spec["stdin"] else None,
            "samples": samples, "summary": summarize(samples),
        }

    payload = json.dumps(report, indent=2) + "\n"
    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        fd, tmppath = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(args.out)))
        with os.fdopen(fd, "w") as f:
            f.write(payload)
        os.replace(tmppath, args.out)
    sys.stdout.write(payload)
    return 0


if __name__ == "__main__":
    sys.exit(main())
