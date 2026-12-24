#!/usr/bin/env python3
"""Measurement harness for ruby-mcp (M3-F, issue #65; adapted from the
M0-F slice harness, issue #7).

Product profile (default): measures the exact extracted candidate
tarball/binary/session bound by SHA256. Each workload launches a fresh
process (cold process), uses a recorded warmup/cold definition, a hard
per-sample deadline with process-group kill, captures stdout/stderr, and
semantically validates the actual MCP responses against the authored
product contract before a sample may enter any summary. Raw samples are
kept in the report; summaries include n/min/median/p95/max/mean.

Units are explicit: wall/initialize/ping/call times are monotonic-clock
milliseconds; peak RSS is os.wait4 rusage.ru_maxrss with its platform
unit recorded (Darwin bytes, Linux KiB) and converted to bytes with a
recorded scale that is sanity-checked; summaries also record max_rss_kib
(bytes / 1024) per the contract workload unit. Sizes are bytes.

The output is an observation report, not a gate, budget or performance
promise. The legacy slice profile is preserved for M0-F historical
reproducibility (`--profile slice`); the product path never measures the
slice or a rebuilt binary.

Ambient-python dev tool: the binary under measurement has no Python
dependency. Ported from devflow-spike tools/measure.py @ 0b14801f —
provenance in THIRD_PARTY.md.
"""
from __future__ import annotations

import argparse
import atexit
import hashlib
import json
import math
import os
import platform
import resource
import select
import shutil
import signal
import statistics
import subprocess
import sys
import tarfile
import tempfile
import threading
import time

SCHEMA = "ruby-mcp-measurement-report/1"
PRODUCT_SERVER_NAME = "ruby-mcp-example"
PRODUCT_INSTRUCTIONS = "Provisional ruby-mcp example server"
PROTOCOL_VERSION = "2025-11-25"
PRODUCT_TOOL_NAMES = ["echo", "status", "word_count"]
PRODUCT_ORACLE = "product-semantic-v1"

# Independently authored product expectations (same contract as the
# authored M2/M3 wire suite; never derived from server output).
def product_expected_tools() -> list:
    return [
        {
            "name": "echo",
            "description": "Echo the text argument back",
            "inputSchema": {
                "type": "object",
                "properties": {"text": {"type": "string"}},
                "required": ["text"],
                "additionalProperties": False,
            },
        },
        {
            "name": "status",
            "description": "Report example server status with structured content",
            "inputSchema": {
                "type": "object",
                "properties": {},
                "additionalProperties": False,
            },
            "outputSchema": {
                "type": "object",
                "properties": {
                    "status": {"type": "string"},
                    "server": {"type": "string"},
                },
                "required": ["status", "server"],
            },
        },
        {
            "name": "word_count",
            "description": "Count whitespace-separated words in text",
            "inputSchema": {
                "type": "object",
                "properties": {"text": {"type": "string"}},
                "required": ["text"],
                "additionalProperties": False,
            },
        },
    ]


class MeasureError(RuntimeError):
    pass


class SampleTimeout(RuntimeError):
    pass


def mkstemp_path(prefix: str, dir: str) -> str:
    """Create an empty temp file and return its path with the fd closed.

    tempfile.mkstemp returns an open descriptor; leaving it to the garbage
    collector leaks descriptors across the many fresh-process samples.
    """
    fd, path = tempfile.mkstemp(prefix=prefix, dir=dir)
    os.close(fd)
    return path


def remove_stale_output(path: str) -> None:
    try:
        os.unlink(path)
    except FileNotFoundError:
        pass


def rss_helper_cc() -> str | None:
    """Resolve the C compiler used only by the Linux RSS helper."""
    cc = os.environ.get("MEASURE_CC", "cc")
    if "/" in cc:
        return cc if os.path.isfile(cc) and os.access(cc, os.X_OK) else None
    return shutil.which(cc)


def build_rss_helper() -> str:
    """Compile tools/rss_helper.c into a fresh temp dir and return its path.

    Linux wait4 ru_maxrss inherits the Python harness's pre-exec RSS;
    the minimal launcher keeps only its own tiny footprint and reports
    the target process's real rusage. Harness-only compiler dependency
    (cc); failure is explicit MeasureError, never a silently wrong RSS.
    """
    source = os.path.join(os.path.dirname(os.path.abspath(__file__)), "rss_helper.c")
    if not os.path.isfile(source):
        raise MeasureError(f"RSS helper source missing: {source}")
    cc = os.environ.get("MEASURE_CC", "cc")
    cc_path = rss_helper_cc()
    if not cc_path:
        raise MeasureError(f"C compiler unavailable for RSS helper: {cc!r}")
    dir_ = tempfile.mkdtemp(prefix="measure-rss-helper-")
    atexit.register(shutil.rmtree, dir_, True)
    helper = os.path.join(dir_, "rss_helper")
    proc = subprocess.run(
        [cc_path, "-O2", "-o", helper, source],
        stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    )
    if proc.returncode != 0 or not os.path.isfile(helper):
        raise MeasureError(
            f"cannot build RSS helper with {cc_path}: "
            + proc.stderr.decode("utf-8", errors="replace").strip()[:300]
        )
    return helper


def read_rss_report(path: str | None) -> int | None:
    """Read the helper's target ru_maxrss raw reading (positive int)."""
    if not path or not os.path.isfile(path):
        return None
    try:
        value = int(open(path, encoding="utf-8").read().strip())
    except (OSError, ValueError):
        return None
    return value if value > 0 else None


def preclear_out_argument(argv: list[str]) -> None:
    """Remove a pre-existing --out report even when argparse itself rejects
    the invocation before run_product/run_slice is entered."""
    out_arg = None
    i = 0
    while i < len(argv):
        arg = argv[i]
        if arg == "--out" and i + 1 < len(argv):
            out_arg = argv[i + 1]
            i += 2
            continue
        if arg.startswith("--out="):
            out_arg = arg.split("=", 1)[1]
        i += 1
    if out_arg:
        remove_stale_output(os.path.abspath(out_arg))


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


def normalize_sha(value: str) -> str:
    text = value.strip().lower()
    if text.startswith("sha256:"):
        text = text[len("sha256:"):]
    if len(text) != 64 or any(c not in "0123456789abcdef" for c in text):
        raise MeasureError(f"malformed SHA256: {value!r}")
    return text


def rss_unit_for_platform(system: str) -> str:
    if system == "Darwin":
        return "bytes"
    if system == "Linux":
        return "kilobytes"
    raise MeasureError(f"unsupported RSS platform unit for {system!r}")


def rss_scale_to_bytes(unit: str) -> int:
    if unit == "bytes":
        return 1
    if unit == "kilobytes":
        return 1024
    raise MeasureError(f"unknown RSS unit: {unit!r}")


def convert_rss_bytes(raw: object, unit: str) -> int:
    if not isinstance(raw, int) or isinstance(raw, bool) or raw <= 0:
        raise MeasureError(f"missing or non-positive peak RSS reading: {raw!r}")
    return raw * rss_scale_to_bytes(unit)


def percentile(sorted_values: list[float], p: float) -> float:
    if not sorted_values:
        raise MeasureError("cannot compute percentile of empty sample set")
    if p <= 0 or p > 100:
        raise MeasureError(f"invalid percentile: {p}")
    idx = max(0, math.ceil((p / 100.0) * len(sorted_values)) - 1)
    return sorted_values[idx]


def summarize_values(values: list, label: str, positive: bool = False) -> dict:
    if not values:
        raise MeasureError(f"missing readings for {label}: empty sample set")
    checked = []
    for i, value in enumerate(values):
        if isinstance(value, bool) or not isinstance(value, (int, float)):
            raise MeasureError(f"missing/non-numeric reading for {label} sample {i + 1}: {value!r}")
        if not math.isfinite(value):
            raise MeasureError(f"non-finite reading for {label} sample {i + 1}: {value!r}")
        if value < 0:
            raise MeasureError(f"negative reading for {label} sample {i + 1}: {value!r}")
        if positive and value <= 0:
            raise MeasureError(f"missing/non-positive reading for {label} sample {i + 1}: {value!r}")
        checked.append(float(value))
    ordered = sorted(checked)
    return {
        "min": round(ordered[0], 3),
        "median": round(statistics.median(ordered), 3),
        "p95": round(percentile(ordered, 95.0), 3),
        "max": round(ordered[-1], 3),
        "mean": round(statistics.mean(ordered), 3),
        "p95_method": "nearest-rank (ceil(0.95*n)-th sorted value)",
    }


def summarize_samples(samples: list[dict], timing_key: str, rss_unit: str) -> dict:
    """Validate every sample reading before summarizing. A rejected,
    malformed, timed-out or missing-reading sample is an error, never a
    fast sample."""
    if not samples:
        raise MeasureError("missing samples: empty sample set")
    scale = rss_scale_to_bytes(rss_unit)
    timings = []
    walls = []
    rss_raw = []
    rss_bytes = []
    for i, sample in enumerate(samples):
        where = f"sample {i + 1}"
        if not isinstance(sample, dict):
            raise MeasureError(f"{where}: not an object")
        validation = sample.get("validation")
        if not isinstance(validation, dict) or validation.get("ok") is not True:
            raise MeasureError(f"{where}: semantic validation failed")
        if sample.get("timed_out") is not False:
            raise MeasureError(f"{where}: timed out / missing timeout reading")
        if sample.get("exit") != 0:
            raise MeasureError(f"{where}: non-zero/missing exit status {sample.get('exit')!r}")
        for key, bucket, positive in (
            (timing_key, timings, False),
            ("wall_ms", walls, False),
            ("max_rss_raw", rss_raw, True),
            ("rss_bytes", rss_bytes, True),
        ):
            if key not in sample:
                raise MeasureError(f"{where}: missing reading {key}")
            value = sample[key]
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                raise MeasureError(f"{where}: non-numeric reading {key}={value!r}")
            if not math.isfinite(value) or value < 0 or (positive and value <= 0):
                raise MeasureError(f"{where}: invalid reading {key}={value!r}")
            bucket.append(value)
        if int(sample["rss_bytes"]) != int(sample["max_rss_raw"]) * scale:
            raise MeasureError(
                f"{where}: RSS unit conversion mismatch: rss_bytes={sample['rss_bytes']} "
                f"!= max_rss_raw={sample['max_rss_raw']} * {scale} ({rss_unit})"
            )
    return {
        "n": len(samples),
        "timing_metric": timing_key,
        "timing_ms": summarize_values(timings, timing_key),
        "wall_ms": summarize_values(walls, "wall_ms"),
        "max_rss_raw": summarize_values(rss_raw, "max_rss_raw", positive=True),
        "max_rss_bytes": summarize_values(rss_bytes, "max_rss_bytes", positive=True),
        "max_rss_kib": summarize_values([v / 1024.0 for v in rss_bytes], "max_rss_kib", positive=True),
        "rss_unit": rss_unit,
        "rss_scale_to_bytes": scale,
        "exits": sorted({s.get("exit") for s in samples}),
        "all_validated": True,
    }


# ---------------------------------------------------------------------
# Semantic MCP product validators (pure; exercised by --self-test)
# ---------------------------------------------------------------------

def parse_mcp_lines(text: str) -> tuple[list[dict], list[str]]:
    errors: list[str] = []
    frames: list[dict] = []
    for i, line in enumerate(text.splitlines(), 1):
        try:
            msg = json.loads(line)
        except json.JSONDecodeError:
            errors.append(f"stdout line {i} is not JSON (non-protocol output)")
            continue
        if not isinstance(msg, dict):
            errors.append(f"stdout line {i} is not a JSON-RPC object")
            continue
        if msg.get("jsonrpc") != "2.0":
            errors.append(f"stdout line {i} jsonrpc != 2.0")
        has_result = "result" in msg
        has_error = "error" in msg
        if has_result == has_error:
            errors.append(f"stdout line {i} must carry result XOR error")
        frames.append(msg)
    return frames, errors


def same_id(actual: object, expected: object) -> bool:
    return type(actual) is type(expected) and actual == expected


def result_frame_ok(frame: dict, req_id: object) -> bool:
    return (
        isinstance(frame, dict)
        and frame.get("jsonrpc") == "2.0"
        and same_id(frame.get("id"), req_id)
        and "result" in frame
        and "error" not in frame
    )


def expected_initialize_result(version: str) -> dict:
    return {
        "protocolVersion": PROTOCOL_VERSION,
        "capabilities": {"tools": {}},
        "serverInfo": {"name": PRODUCT_SERVER_NAME, "version": version},
        "instructions": PRODUCT_INSTRUCTIONS,
    }


def validate_initialize_frame(frame: object, req_id: object, version: str) -> list[str]:
    if not result_frame_ok(frame, req_id):
        return [f"initialize response missing/wrong id or channel (expected id {req_id!r})"]
    if frame["result"] != expected_initialize_result(version):
        return ["initialize result does not match the authored product contract"]
    return []


def validate_tools_list_frame(frame: object, req_id: object) -> list[str]:
    if not result_frame_ok(frame, req_id):
        return [f"tools/list response missing/wrong id or channel (expected id {req_id!r})"]
    result = frame["result"]
    if not isinstance(result, dict) or set(result.keys()) != {"tools"}:
        return ["tools/list result must contain exactly tools"]
    if result["tools"] != product_expected_tools():
        return ["tools/list tool declarations do not match the authored product contract"]
    return []


def validate_ping_frame(frame: object, req_id: object) -> list[str]:
    if not result_frame_ok(frame, req_id):
        return [f"ping response missing/wrong id or channel (expected id {req_id!r})"]
    if frame["result"] != {}:
        return ["ping result must be an empty object"]
    return []


def text_result(text: str) -> dict:
    return {"content": [{"type": "text", "text": text}]}


def validate_echo_frame(frame: object, req_id: object, text: str) -> list[str]:
    if not result_frame_ok(frame, req_id):
        return [f"echo response missing/wrong id or channel (expected id {req_id!r})"]
    if frame["result"] != text_result(f"echo:{text}"):
        return ["echo result does not match the authored product contract"]
    return []


def validate_word_count_frame(frame: object, req_id: object, words: int) -> list[str]:
    if not result_frame_ok(frame, req_id):
        return [f"word_count response missing/wrong id or channel (expected id {req_id!r})"]
    if frame["result"] != text_result(f"words:{words}"):
        return ["word_count result does not match the authored product contract"]
    return []


def validate_status_frame(frame: object, req_id: object) -> list[str]:
    if not result_frame_ok(frame, req_id):
        return [f"status response missing/wrong id or channel (expected id {req_id!r})"]
    expected = {
        "content": [{"type": "text", "text": "status:ok"}],
        "structuredContent": {"status": "ok", "server": PRODUCT_SERVER_NAME},
    }
    if frame["result"] != expected:
        return ["status result does not match the authored product contract"]
    return []


def validate_sequence(text: str, checks: list, label: str) -> dict:
    frames, errors = parse_mcp_lines(text)
    errors = list(errors)
    expected = len(checks)
    observed = len(frames)
    if observed != expected:
        errors.append(f"{label}: expected {expected} response frame(s), got {observed}")
    for i, (name, pred) in enumerate(checks):
        if i >= len(frames):
            errors.append(f"{label}: missing response {i + 1} ({name})")
            continue
        errs = pred(frames[i])
        for e in errs:
            errors.append(f"{label}: response {i + 1}: {e}")
    return {
        "ok": len(errors) == 0,
        "oracle": PRODUCT_ORACLE,
        "expected_responses": expected,
        "observed_responses": observed,
        "errors": errors,
    }


def validate_initialize_transcript(text: str, version: str) -> dict:
    return validate_sequence(
        text,
        [("initialize", lambda f: validate_initialize_frame(f, 1, version))],
        "initialize",
    )


def validate_ping_transcript(text: str, version: str) -> dict:
    return validate_sequence(
        text,
        [
            ("initialize", lambda f: validate_initialize_frame(f, 1, version)),
            ("ping", lambda f: validate_ping_frame(f, 2)),
        ],
        "idle-ping",
    )


def validate_reference_call_transcript(text: str, version: str, call_text: str) -> dict:
    return validate_sequence(
        text,
        [
            ("initialize", lambda f: validate_initialize_frame(f, 1, version)),
            ("echo", lambda f: validate_echo_frame(f, 2, call_text)),
        ],
        "reference-call-echo",
    )


def validate_representative_session_transcript(text: str, version: str) -> dict:
    return validate_sequence(
        text,
        [
            ("initialize", lambda f: validate_initialize_frame(f, 1, version)),
            ("tools/list", lambda f: validate_tools_list_frame(f, 2)),
            ("echo", lambda f: validate_echo_frame(f, 3, "clean-smoke")),
            ("word_count", lambda f: validate_word_count_frame(f, 4, 3)),
            ("status", lambda f: validate_status_frame(f, 5)),
        ],
        "representative-session",
    )


def validate_initialize_list_one_call_transcript(text: str, version: str, call_text: str) -> dict:
    return validate_sequence(
        text,
        [
            ("initialize", lambda f: validate_initialize_frame(f, 0, version)),
            ("tools/list", lambda f: validate_tools_list_frame(f, 1)),
            ("echo", lambda f: validate_echo_frame(f, 2, call_text)),
        ],
        "initialize-list-one-call",
    )


def validate_repeated_calls_transcript(text: str, version: str, n_calls: int) -> dict:
    checks = [("initialize", lambda f: validate_initialize_frame(f, 0, version))]
    for i in range(1, n_calls + 1):
        checks.append((f"echo {i}", lambda f, i=i: validate_echo_frame(f, i, f"bulk-{i}")))
    return validate_sequence(text, checks, "repeated-calls")


def validate_eof_transcript(text: str) -> dict:
    frames, errors = parse_mcp_lines(text)
    errors = list(errors)
    if frames:
        errors.append(f"cold-start-eof: expected 0 response frames, got {len(frames)}")
    return {
        "ok": len(errors) == 0,
        "oracle": PRODUCT_ORACLE,
        "expected_responses": 0,
        "observed_responses": len(frames),
        "errors": errors,
    }


# ---------------------------------------------------------------------
# Process execution with hard deadlines and peak RSS
# ---------------------------------------------------------------------

def classify_timed_out(fired: bool, status: int) -> bool:
    """A deadline kill is a timeout only when the child was actually
    signaled. A child that exited on its own at the deadline boundary
    (status carries a normal exit code) keeps its real outcome instead of
    being mislabeled as timed out (same rule as GateRunner)."""
    return bool(fired and os.WIFSIGNALED(status))


def wait4_deadline(proc: subprocess.Popen, deadline_s: float, pgroup: bool = True) -> tuple[int, int, resource.struct_rusage, bool]:
    if deadline_s <= 0:
        deadline_s = 0.001
    fired = [False]

    def reap_kill() -> None:
        fired[0] = True
        try:
            if pgroup:
                os.killpg(proc.pid, signal.SIGKILL)
            else:
                os.kill(proc.pid, signal.SIGKILL)
        except OSError:
            pass

    timer = threading.Timer(deadline_s, reap_kill)
    timer.start()
    try:
        _, status, ru = os.wait4(proc.pid, 0)
    finally:
        timer.cancel()
    try:
        if pgroup:
            os.killpg(proc.pid, signal.SIGKILL)
        else:
            os.kill(proc.pid, signal.SIGKILL)
    except OSError:
        pass
    exit_code = os.waitstatus_to_exitcode(status)
    proc.returncode = exit_code
    return status, exit_code, ru, classify_timed_out(fired[0], status)


def tree_bytes(root: str) -> int:
    total = 0
    for dirpath, _dirs, files in os.walk(root):
        for name in files:
            total += os.path.getsize(os.path.join(dirpath, name))
    return total


class InteractiveSession:
    """Fresh-process stdio session with monotonic timing and hard
    deadline. stdout is read line-by-line with select; stderr goes to a
    temp file so it cannot deadlock. Every failure path kills the whole
    process group and reaps the child."""

    def __init__(self, argv: list[str], deadline_s: float, workdir: str, rss_helper: str | None = None):
        self.start = time.perf_counter()
        self.deadline_at = self.start + deadline_s
        self.deadline_s = deadline_s
        self.stdout_lines: list[str] = []
        self.timed_out = False
        self.errors: list[str] = []
        self._buf = b""
        self._eof = False
        self._rss_helper = rss_helper
        self._rss_path = mkstemp_path("measure-rss-", workdir) if rss_helper else None
        self._err_path = mkstemp_path("measure-stderr-", workdir)
        self._err_file = open(self._err_path, "wb")
        spawn = [rss_helper, self._rss_path, *argv] if rss_helper else argv
        self.proc = subprocess.Popen(
            spawn,
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
            stderr=self._err_file,
            start_new_session=True,
            bufsize=0,
        )
        os.set_blocking(self.proc.stdin.fileno(), False)
        os.set_blocking(self.proc.stdout.fileno(), False)

    def remaining(self) -> float:
        left = self.deadline_at - time.perf_counter()
        if left <= 0:
            raise SampleTimeout(f"sample deadline {self.deadline_s}s expired")
        return left

    def write_bytes(self, payload: bytes) -> None:
        offset = 0
        while offset < len(payload):
            left = self.remaining()
            try:
                written = os.write(self.proc.stdin.fileno(), payload[offset:])
                offset += written
            except BlockingIOError:
                if not select.select([], [self.proc.stdin], [], left)[1]:
                    raise SampleTimeout("stdin write deadline expired")
            except (BrokenPipeError, OSError) as e:
                self.errors.append(f"stdin write failed: {type(e).__name__}")
                return

    def write_line(self, obj: dict) -> None:
        self.write_bytes((json.dumps(obj, separators=(",", ":")) + "\n").encode("utf-8"))

    def read_line(self, timeout: float | None = None) -> str | None:
        limit = self.deadline_at if timeout is None else min(self.deadline_at, time.perf_counter() + timeout)
        while b"\n" not in self._buf:
            if self._eof:
                return None
            left = limit - time.perf_counter()
            if left <= 0:
                raise SampleTimeout("stdout read deadline expired")
            ready = select.select([self.proc.stdout], [], [], left)[0]
            if not ready:
                raise SampleTimeout("stdout read deadline expired")
            try:
                chunk = os.read(self.proc.stdout.fileno(), 65536)
            except BlockingIOError:
                continue
            if not chunk:
                self._eof = True
                break
            self._buf += chunk
        if b"\n" not in self._buf:
            return None
        idx = self._buf.index(b"\n")
        raw = self._buf[:idx]
        self._buf = self._buf[idx + 1:]
        try:
            line = raw.decode("utf-8")
        except UnicodeDecodeError:
            line = raw.decode("utf-8", errors="replace")
            self.errors.append("stdout contained invalid UTF-8")
        self.stdout_lines.append(line)
        return line

    def close_stdin(self) -> None:
        try:
            if self.proc.stdin and not self.proc.stdin.closed:
                self.proc.stdin.close()
        except OSError:
            pass

    def drain_remaining(self) -> None:
        try:
            while True:
                chunk = os.read(self.proc.stdout.fileno(), 65536)
                if not chunk:
                    break
                self._buf += chunk
        except (BlockingIOError, OSError, ValueError):
            pass
        if self._buf:
            for raw in self._buf.split(b"\n"):
                if raw == b"":
                    continue
                try:
                    line = raw.decode("utf-8")
                except UnicodeDecodeError:
                    line = raw.decode("utf-8", errors="replace")
                    self.errors.append("stdout contained invalid UTF-8")
                self.stdout_lines.append(line)
            self._buf = b""
        elif self._eof and self.stdout_lines:
            pass

    def finish(self) -> dict:
        self.close_stdin()
        remaining = max(0.001, self.deadline_at - time.perf_counter())
        status, exit_code, ru, timed = wait4_deadline(self.proc, remaining, pgroup=True)
        self.timed_out = timed
        self.drain_remaining()
        self._err_file.flush()
        self._err_file.close()
        stderr_bytes = os.path.getsize(self._err_path)
        try:
            os.unlink(self._err_path)
        except OSError:
            pass
        helper_rss = read_rss_report(self._rss_path) if self._rss_path else None
        if self._rss_path:
            try:
                os.unlink(self._rss_path)
            except OSError:
                pass
        max_rss_raw = helper_rss if helper_rss is not None else (None if self._rss_helper else ru.ru_maxrss)
        try:
            self.proc.stdout.close()
        except OSError:
            pass
        wall_ms = (time.perf_counter() - self.start) * 1000.0
        return {
            "wall_ms": round(wall_ms, 3),
            "exit": exit_code,
            "timed_out": bool(timed),
            "max_rss_raw": max_rss_raw,
            "stderr_bytes": stderr_bytes,
            "stdout_lines": len(self.stdout_lines),
            "raw_errors": list(self.errors),
        }

    def abort(self) -> None:
        self.close_stdin()
        try:
            os.killpg(self.proc.pid, signal.SIGKILL)
        except OSError:
            pass
        try:
            os.wait4(self.proc.pid, 0)
        except (ChildProcessError, OSError):
            pass
        try:
            self._err_file.close()
        except OSError:
            pass
        try:
            os.unlink(self._err_path)
        except OSError:
            pass
        if self._rss_path:
            try:
                os.unlink(self._rss_path)
            except OSError:
                pass
        try:
            self.proc.stdout.close()
        except OSError:
            pass


def run_batch_sample(argv: list[str], stdin_path: str | None, deadline_s: float, workdir: str, rss_helper: str | None = None) -> dict:
    out_path = mkstemp_path("measure-stdout-", workdir)
    err_path = mkstemp_path("measure-stderr-", workdir)
    rss_path = mkstemp_path("measure-rss-", workdir) if rss_helper else None
    spawn = [rss_helper, rss_path, *argv] if rss_helper else argv
    start = time.perf_counter()
    stdin_handle = open(stdin_path, "rb") if stdin_path else subprocess.DEVNULL
    try:
        out_f = open(out_path, "wb")
        err_f = open(err_path, "wb")
        proc = subprocess.Popen(
            spawn,
            stdin=stdin_handle,
            stdout=out_f,
            stderr=err_f,
            start_new_session=True,
        )
        _status, exit_code, ru, timed = wait4_deadline(proc, deadline_s, pgroup=True)
        out_f.close()
        err_f.close()
        wall_ms = (time.perf_counter() - start) * 1000.0
        with open(out_path, "rb") as f:
            stdout_bytes = f.read()
        stderr_bytes = os.path.getsize(err_path)
        try:
            stdout_text = stdout_bytes.decode("utf-8")
            decode_errors = []
        except UnicodeDecodeError:
            stdout_text = stdout_bytes.decode("utf-8", errors="replace")
            decode_errors = ["stdout contained invalid UTF-8"]
        helper_rss = read_rss_report(rss_path) if rss_helper else None
        max_rss_raw = helper_rss if helper_rss is not None else (None if rss_helper else ru.ru_maxrss)
        return {
            "wall_ms": round(wall_ms, 3),
            "exit": exit_code,
            "timed_out": bool(timed),
            "max_rss_raw": max_rss_raw,
            "stderr_bytes": stderr_bytes,
            "stdout_text": stdout_text,
            "raw_errors": decode_errors,
        }
    finally:
        try:
            if hasattr(stdin_handle, "close"):
                stdin_handle.close()
        except OSError:
            pass
        cleanup_paths = [out_path, err_path]
        if rss_path:
            cleanup_paths.append(rss_path)
        for path in cleanup_paths:
            try:
                os.unlink(path)
            except OSError:
                pass


def make_sample(run: dict, rss_unit: str, timing_key: str, timing_ms: float,
                validation: dict, deadline_s: float) -> dict:
    errors = list(run.get("raw_errors") or []) + list(validation.get("errors") or [])
    if run["timed_out"]:
        errors.insert(0, f"sample timed out after {deadline_s}s")
    if run["exit"] != 0:
        errors.append(f"exit status {run['exit']!r} (expected 0)")
    if run["stderr_bytes"] != 0:
        errors.append(f"stderr was not empty ({run['stderr_bytes']} bytes)")
    raw_rss = run.get("max_rss_raw")
    try:
        rss_bytes = convert_rss_bytes(raw_rss, rss_unit)
    except MeasureError as e:
        rss_bytes = None
        errors.append(str(e))
    if isinstance(timing_ms, bool) or not isinstance(timing_ms, (int, float)) or not math.isfinite(timing_ms) or timing_ms < 0:
        errors.append(f"invalid timing reading {timing_key}={timing_ms!r}")
    sample = {
        "wall_ms": run["wall_ms"],
        timing_key: round(timing_ms, 3) if isinstance(timing_ms, (int, float)) else timing_ms,
        "exit": run["exit"],
        "timed_out": run["timed_out"],
        "max_rss_raw": raw_rss,
        "rss_bytes": rss_bytes,
        "stderr_bytes": run["stderr_bytes"],
        "stdout_lines": validation.get("observed_responses"),
        "validation": {
            "ok": len(errors) == 0,
            "errors": errors,
            "expected_responses": validation.get("expected_responses"),
            "observed_responses": validation.get("observed_responses"),
        },
    }
    return sample


# ---------------------------------------------------------------------
# Product profile
# ---------------------------------------------------------------------

ONE_CALL_TEXT = "one-call"


def make_one_call_session(path: str, call_text: str) -> None:
    """Authored contract workload 3 input: initialize + initialized +
    tools/list + exactly one tools/call (echo)."""
    frames = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize",
         "params": {"protocolVersion": PROTOCOL_VERSION, "capabilities": {},
                    "clientInfo": {"name": "measure-one-call", "version": "1.0"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
        {"jsonrpc": "2.0", "id": 1, "method": "tools/list"},
        {"jsonrpc": "2.0", "id": 2, "method": "tools/call",
         "params": {"name": "echo", "arguments": {"text": call_text}}},
    ]
    with open(path, "w", encoding="utf-8") as f:
        for frame in frames:
            f.write(json.dumps(frame, separators=(",", ":")) + "\n")


def make_bulk_session(path: str, n_calls: int) -> None:
    frames = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize",
         "params": {"protocolVersion": PROTOCOL_VERSION, "capabilities": {},
                    "clientInfo": {"name": "measure-bulk", "version": "1.0"}}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
    ]
    for i in range(1, n_calls + 1):
        frames.append({"jsonrpc": "2.0", "id": i, "method": "tools/call",
                       "params": {"name": "echo", "arguments": {"text": f"bulk-{i}"}}})
    with open(path, "w", encoding="utf-8") as f:
        for frame in frames:
            f.write(json.dumps(frame, separators=(",", ":")) + "\n")


def host_metadata() -> dict:
    os_pretty = None
    try:
        with open("/etc/os-release", encoding="utf-8") as f:
            for line in f:
                if line.startswith("PRETTY_NAME="):
                    os_pretty = line.split("=", 1)[1].strip().strip('"')
                    break
    except OSError:
        pass
    mac_version = None
    if sys.platform == "darwin":
        mac_version = platform.mac_ver()[0] or None
    return {
        "system": platform.system(),
        "release": platform.release(),
        "version": platform.version(),
        "machine": platform.machine(),
        "processor": platform.processor(),
        "cpu_count": os.cpu_count(),
        "os_pretty_name": os_pretty,
        "macos_version": mac_version,
        "python": platform.python_version(),
        "python_implementation": platform.python_implementation(),
    }


def runner_metadata() -> dict:
    keys = ["GITHUB_ACTIONS", "GITHUB_RUN_ID", "GITHUB_JOB", "RUNNER_NAME",
            "RUNNER_OS", "RUNNER_ARCH", "CI"]
    return {k: os.environ.get(k) for k in keys if os.environ.get(k) is not None}


def load_pins(pins_path: str | None) -> dict:
    if not pins_path:
        return {"pins_file": None, "pins": None}
    with open(pins_path, encoding="utf-8") as f:
        pins = json.load(f)
    series = [s.get("latest_patch") for s in pins.get("cruby", {}).get("supported_series", [])
              if isinstance(s, dict) and s.get("latest_patch")]
    min_series = min(series, key=lambda v: [int(x) for x in v.split(".")]) if series else None
    return {
        "pins_file": display_path(os.path.abspath(pins_path)),
        "pins": {
            "protocol_revision": pins.get("protocol_revision"),
            "spinel_ref": pins.get("spinel", {}).get("ref"),
            "spinel_commit": pins.get("spinel", {}).get("commit"),
            "cruby_development": pins.get("cruby", {}).get("development", {}).get("version"),
            "cruby_minimum_series": min_series,
        },
    }


def unsafe_archive_member(name: str) -> bool:
    """Absolute, empty, or empty/./.. component member path (same rule as
    tools/dist_layout.sh unsafe_member)."""
    if name == "" or name.startswith("/"):
        return True
    rest = name[:-1] if name.endswith("/") and name != "/" else name
    for comp in rest.split("/"):
        if comp in ("", ".", ".."):
            return True
    return False


def validate_tarball_members(tarball_path: str) -> None:
    """Inspect the archive BEFORE extraction (same contract as
    tools/dist_layout.sh unsafe_members_gate): only relative plain file and
    directory members are allowed, so traversal or link/device members can
    never be materialized outside the extraction directory."""
    try:
        with tarfile.open(tarball_path, "r:gz") as tf:
            for member in tf.getmembers():
                if not (member.isfile() or member.isdir()):
                    raise MeasureError(
                        f"unsafe archive member type in listing: {member.name}"
                    )
                if unsafe_archive_member(member.name):
                    raise MeasureError(f"unsafe archive member: {member.name}")
    except (tarfile.TarError, OSError) as e:
        raise MeasureError(f"cannot read tarball {tarball_path}: {e}") from e


def extract_validated_tarball(tarball_path: str, dest: str) -> None:
    validate_tarball_members(tarball_path)
    try:
        subprocess.run(["tar", "-xzf", tarball_path, "-C", dest], check=True,
                       stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
    except (subprocess.CalledProcessError, OSError) as e:
        raise MeasureError(f"cannot extract tarball: {e}") from e


def validate_archive_layout(ext: str) -> str:
    top_entries = os.listdir(ext)
    if len(top_entries) != 1:
        raise MeasureError("non-canonical package layout: expected exactly one top-level directory")
    top = os.path.join(ext, top_entries[0])
    if os.path.islink(top) or not os.path.isdir(top):
        raise MeasureError("non-canonical package layout: top-level entry is not a plain directory")
    for dirpath, dirnames, filenames in os.walk(top):
        for entry in dirnames + filenames:
            p = os.path.join(dirpath, entry)
            if os.path.islink(p) or not (os.path.isfile(p) or os.path.isdir(p)):
                raise MeasureError(f"non-plain entry in package: {entry}")
    return top


def parse_product_session_file(session_path: str) -> None:
    # Validate the shipped session is the authored 6-line product session
    # (initialize, initialized, tools/list, echo, word_count, status).
    with open(session_path, encoding="utf-8") as f:
        lines = [line for line in f.read().splitlines() if line.strip()]
    if len(lines) != 6:
        raise MeasureError(f"shipped product session must have 6 frames, got {len(lines)}")
    methods = []
    for line in lines:
        try:
            obj = json.loads(line)
        except json.JSONDecodeError as e:
            raise MeasureError(f"shipped product session is not valid JSON: {e}") from e
        if not isinstance(obj, dict):
            raise MeasureError("shipped product session frame is not an object")
        methods.append(obj.get("method"))
    expected = ["initialize", "notifications/initialized", "tools/list",
                "tools/call", "tools/call", "tools/call"]
    if methods != expected:
        raise MeasureError(f"shipped product session methods {methods!r} != authored {expected!r}")


def run_product(args: argparse.Namespace) -> int:
    out_abs = os.path.abspath(args.out) if args.out else None
    if out_abs:
        # Stale evidence must never survive a failed run, including a
        # rejected/invalid argument invocation.
        remove_stale_output(out_abs)
    if args.samples is not None:
        n_samples = args.samples
    else:
        try:
            n_samples = int(os.environ.get("MEASURE_SAMPLES", "30"))
        except ValueError:
            print(f"measure: FAIL - MEASURE_SAMPLES is not an integer: {os.environ['MEASURE_SAMPLES']!r}", file=sys.stderr)
            return 1
    if n_samples < 1:
        print(f"measure: FAIL - --samples must be >= 1 (got {n_samples})", file=sys.stderr)
        return 1
    warmup = args.warmup
    if warmup is None:
        try:
            warmup = int(os.environ.get("MEASURE_WARMUP", "1"))
        except ValueError:
            print(f"measure: FAIL - MEASURE_WARMUP is not an integer: {os.environ['MEASURE_WARMUP']!r}", file=sys.stderr)
            return 1
    if warmup < 0:
        print(f"measure: FAIL - --warmup must be >= 0 (got {warmup})", file=sys.stderr)
        return 1
    if args.bulk_calls < 1:
        print(f"measure: FAIL - --bulk-calls must be >= 1 (got {args.bulk_calls})", file=sys.stderr)
        return 1
    deadline_s = args.deadline
    if not (0 < deadline_s <= 3600):
        print(f"measure: FAIL - --deadline must be within (0, 3600] seconds (got {deadline_s})", file=sys.stderr)
        return 1

    if out_abs:
        work = os.path.dirname(out_abs)
        os.makedirs(work, exist_ok=True)
    else:
        work = tempfile.mkdtemp(prefix="measure-")
        atexit.register(shutil.rmtree, work, True)

    extracted_install_bytes = None
    tarball_bin_hex = None
    tarball_session_hex = None
    package_block = None
    binary_display = None
    session_display = None
    tarball_path = None

    try:
        # Linux wait4 ru_maxrss inherits the Python parent's pre-exec RSS;
        # the C launcher keeps RSS and timing attached to the target. On
        # Darwin direct wait4 already reports the target's RSS, and
        # Python's monotonic clock differs from C CLOCK_MONOTONIC, so the
        # original direct path is preserved there.
        rss_helper = build_rss_helper() if sys.platform.startswith("linux") else None
        expected_binary_hex = normalize_sha(args.expected_binary_sha256) if args.expected_binary_sha256 else None
        expected_tarball_hex = normalize_sha(args.expected_tarball_sha256) if args.expected_tarball_sha256 else None
        expected_session_hex = normalize_sha(args.expected_session_sha256) if args.expected_session_sha256 else None
        if args.tarball:
            tarball_path = os.path.abspath(args.tarball)
            if not os.path.isfile(tarball_path):
                raise MeasureError(f"tarball absent: {tarball_path}")
            tar_hex = sha256_file(tarball_path)[len("sha256:"):]
            if expected_tarball_hex and tar_hex != expected_tarball_hex:
                raise MeasureError(
                    f"tarball SHA256 mismatch: actual {tar_hex} != expected {expected_tarball_hex}"
                )
            ext = tempfile.mkdtemp(prefix="measure-extract-")
            atexit.register(shutil.rmtree, ext, True)
            extract_validated_tarball(tarball_path, ext)
            top = validate_archive_layout(ext)
            extracted_bin = os.path.join(top, "bin", "mcp-example-server")
            if not os.path.isfile(extracted_bin):
                raise MeasureError("no bin/mcp-example-server under the package top-level directory")
            shipped_session = os.path.join(top, "examples", "session.jsonl")
            if not os.path.isfile(shipped_session):
                raise MeasureError("no examples/session.jsonl in tarball alongside the binary")
            parse_product_session_file(shipped_session)
            tarball_bin_hex = sha256_file(extracted_bin)[len("sha256:"):]
            tarball_session_hex = sha256_file(shipped_session)[len("sha256:"):]
            extracted_install_bytes = tree_bytes(ext)
            if args.binary:
                if not os.path.isfile(os.path.abspath(args.binary)):
                    raise MeasureError(f"no such binary: {args.binary}")
                supplied_bin_hex = sha256_file(os.path.abspath(args.binary))[len("sha256:"):]
                if supplied_bin_hex != tarball_bin_hex:
                    raise MeasureError(
                        f"--binary SHA256 != tarball binary SHA256 ({supplied_bin_hex} != {tarball_bin_hex}); "
                        "the measured object must be the exact extracted candidate"
                    )
            if args.session:
                if not os.path.isfile(os.path.abspath(args.session)):
                    raise MeasureError(f"no such session file: {args.session}")
                supplied_session_hex = sha256_file(os.path.abspath(args.session))[len("sha256:"):]
                if supplied_session_hex != tarball_session_hex:
                    raise MeasureError(
                        f"--session SHA256 != packaged examples/session.jsonl SHA256 "
                        f"({supplied_session_hex} != {tarball_session_hex}); the measured input must be shipped"
                    )
            # Measure the tarball's own extracted copy, never a rebuilt/foreign binary.
            binary = extracted_bin
            session = shipped_session
            binary_display = "<extracted-candidate>/bin/mcp-example-server"
            session_display = "<extracted-candidate>/examples/session.jsonl"
            tarball_display = display_path(tarball_path)
            package_block = {
                "tarball": tarball_display,
                "tarball_bytes": os.path.getsize(tarball_path),
                "tarball_sha256": "sha256:" + tar_hex,
                "extracted_tree_bytes": extracted_install_bytes,
                "extracted_binary_sha256": "sha256:" + tarball_bin_hex,
                "packaged_session_sha256": "sha256:" + tarball_session_hex,
                "binary_matches_shipped": True,
                "session_matches_shipped": True,
            }
        else:
            if not args.binary or not args.session:
                raise MeasureError("product profile requires --binary and --session (or --tarball)")
            binary = os.path.abspath(args.binary)
            session = os.path.abspath(args.session)
            if not os.path.isfile(binary):
                raise MeasureError(f"no such binary: {binary}")
            if not os.path.isfile(session):
                raise MeasureError(f"no such session file: {session}")
            parse_product_session_file(session)
            binary_display = display_path(binary)
            session_display = display_path(session)
            if args.tarball is None:
                raise MeasureError("product profile requires --tarball for the exact extracted candidate")

        binary_hex = sha256_file(binary)[len("sha256:"):]
        session_hex = sha256_file(session)[len("sha256:"):]
        if expected_binary_hex and binary_hex != expected_binary_hex:
            raise MeasureError(f"binary SHA256 mismatch: actual {binary_hex} != expected {expected_binary_hex}")
        if expected_session_hex and session_hex != expected_session_hex:
            raise MeasureError(f"session SHA256 mismatch: actual {session_hex} != expected {expected_session_hex}")
        if tarball_bin_hex is not None and binary_hex != tarball_bin_hex:
            raise MeasureError("measured binary SHA256 != tarball binary SHA256")
        if tarball_session_hex is not None and session_hex != tarball_session_hex:
            raise MeasureError("measured session SHA256 != packaged session SHA256")

        version = args.expected_version
        if not version:
            # Derive from the already validated/extracted package manifest.
            if tarball_path:
                manifest_path = os.path.join(top, "manifest.json")
                if os.path.isfile(manifest_path):
                    with open(manifest_path, encoding="utf-8") as f:
                        version = json.load(f).get("artifact", {}).get("version")
        if not version:
            raise MeasureError("product profile requires --expected-version (or package manifest artifact.version)")

        system_name = platform.system()
        rss_unit = rss_unit_for_platform(system_name)
        rss_scale = rss_scale_to_bytes(rss_unit)

        bulk_session = os.path.join(work, "bulk-session.jsonl")
        make_bulk_session(bulk_session, args.bulk_calls)
        one_call_session = os.path.join(work, "one-call-session.jsonl")
        make_one_call_session(one_call_session, ONE_CALL_TEXT)
        bulk_session_display = "<generated>/bulk-session.jsonl"
        one_call_session_display = "<generated>/one-call-session.jsonl"

        binary_bytes = os.path.getsize(binary)
        tarball_bytes = os.path.getsize(tarball_path) if tarball_path else None
        if extracted_install_bytes is None:
            raise MeasureError("missing extracted install bytes reading")

        report = {
            "schema": SCHEMA,
            "profile": "product",
            "status": "PASS",
            "recorded_at": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
            "version": version,
            "platform": host_metadata(),
            "runner": runner_metadata(),
            "clock": {
                "monotonic": "time.perf_counter",
                "unit": "milliseconds",
                "deadline_seconds": deadline_s,
            },
            "sampling": {
                "cold_definition": (
                    "Each sample launches a fresh server process (cold process). "
                    "No in-process warmup is used. OS page cache is not dropped."
                ),
                "warmup_definition": (
                    f"{warmup} initial sample(s) per workload are run and validated but "
                    "discarded from the summary to reduce first-run cache noise; their raw "
                    "readings are retained under warmup_samples."
                ),
                "warmup_samples_per_workload": warmup,
                "measured_samples_per_workload": n_samples,
                "warmup_recorded_separately": True,
                "os_page_cache": "not dropped",
                "dispersion_method": "min/median/p95/max/mean; p95 is nearest-rank (ceil(0.95*n)-th sorted value)",
            },
            "toolchain": load_pins(args.pins),
            "artifact": {
                "tarball": {
                    "path": package_block["tarball"],
                    "bytes": tarball_bytes,
                    "sha256": package_block["tarball_sha256"],
                },
                "binary": {
                    "path": binary_display,
                    "bytes": binary_bytes,
                    "sha256": "sha256:" + binary_hex,
                },
                "session": {
                    "path": session_display,
                    "bytes": os.path.getsize(session),
                    "sha256": "sha256:" + session_hex,
                },
                "extracted_install_bytes": extracted_install_bytes,
                "binary_sha256_matches_tarball": tarball_bin_hex == binary_hex,
                "session_sha256_matches_tarball": tarball_session_hex == session_hex,
            },
            "sizes": {
                "unit": "bytes",
                "bytes_definition": (
                    "tarball_archive_bytes = compressed candidate .tar.gz bytes; "
                    "binary_bytes = extracted native server binary bytes; "
                    "extracted_install_bytes = sum of regular file bytes in the extracted candidate tree"
                ),
                "tarball_archive_bytes": tarball_bytes,
                "binary_bytes": binary_bytes,
                "extracted_install_bytes": extracted_install_bytes,
            },
            "binary": {
                "path": binary_display,
                "bytes": binary_bytes,
                "sha256": "sha256:" + binary_hex,
            },
            "package": package_block,
            "rss_unit": rss_unit,
            "rss_scale_to_bytes": rss_scale,
            "rss_unit_definition": (
                "os.wait4 rusage.ru_maxrss raw value: Darwin bytes (scale 1), Linux kilobytes (scale 1024); "
                "rss_bytes is computed from max_rss_raw and checked per sample"
            ),
            "rss_kib_definition": (
                "max_rss_kib = max_rss_bytes / 1024 (KiB, 1 KiB = 1024 bytes) for all platforms; "
                "max_rss_raw remains in the platform unit"
            ),
            "samples_per_workload": n_samples,
            "warmup_samples_per_workload": warmup,
            "inputs": {
                "session": {
                    "path": session_display,
                    "bytes": os.path.getsize(session),
                    "sha256": "sha256:" + session_hex,
                },
                "bulk_session": {
                    "path": bulk_session_display,
                    "calls": args.bulk_calls,
                    "bytes": os.path.getsize(bulk_session),
                    "sha256": sha256_file(bulk_session),
                    "generator": "tools/measure.py make_bulk_session (deterministic, seed-free)",
                },
                "one_call_session": {
                    "path": one_call_session_display,
                    "calls": 1,
                    "bytes": os.path.getsize(one_call_session),
                    "sha256": sha256_file(one_call_session),
                    "generator": "tools/measure.py make_one_call_session (deterministic, authored contract workload 3 input)",
                },
            },
            "workloads": {},
        }

        init_frame = {
            "jsonrpc": "2.0", "id": 1, "method": "initialize",
            "params": {"protocolVersion": PROTOCOL_VERSION, "capabilities": {},
                       "clientInfo": {"name": "measure-harness", "version": "1.0"}},
        }
        initialized_notification = {"jsonrpc": "2.0", "method": "notifications/initialized"}
        ping_frame = {"jsonrpc": "2.0", "id": 2, "method": "ping"}
        echo_text = "measure-echo"
        call_frame = {
            "jsonrpc": "2.0", "id": 2, "method": "tools/call",
            "params": {"name": "echo", "arguments": {"text": echo_text}},
        }

        def run_interactive_workload(name: str, timing_key: str, mode: str, validator):
            warmups = []
            samples = []
            for phase, count, bucket in (("warmup", warmup, warmups), ("measured", n_samples, samples)):
                for idx in range(count):
                    sess = InteractiveSession([binary], deadline_s, work, rss_helper=rss_helper)
                    timing_ms = None
                    try:
                        if mode == "initialize":
                            sess.write_line(init_frame)
                            sess.read_line()
                            response_perf = time.perf_counter()
                            run = sess.finish()
                            timing_ms = (response_perf - sess.start) * 1000.0
                        elif mode == "ping":
                            sess.write_line(init_frame)
                            sess.read_line()
                            sess.write_line(initialized_notification)
                            t0 = time.perf_counter()
                            sess.write_line(ping_frame)
                            sess.read_line()
                            timing_ms = (time.perf_counter() - t0) * 1000.0
                        elif mode == "call":
                            sess.write_line(init_frame)
                            sess.read_line()
                            sess.write_line(initialized_notification)
                            t0 = time.perf_counter()
                            sess.write_line(call_frame)
                            sess.read_line()
                            timing_ms = (time.perf_counter() - t0) * 1000.0
                        else:
                            raise MeasureError(f"unknown interactive mode {mode}")
                        if mode != "initialize":
                            run = sess.finish()
                    except SampleTimeout:
                        sess.abort()
                        raise MeasureError(f"workload '{name}' sample timed out after {deadline_s}s")
                    except Exception:
                        sess.abort()
                        raise
                    text = "\n".join(sess.stdout_lines)
                    if sess.stdout_lines:
                        text += "\n"
                    validation = validator(text)
                    if run["timed_out"]:
                        raise MeasureError(f"workload '{name}' sample timed out after {deadline_s}s")
                    sample = make_sample(run, rss_unit, timing_key, timing_ms, validation, deadline_s)
                    if not sample["validation"]["ok"]:
                        raise MeasureError(
                            f"workload '{name}' {phase} sample {idx + 1} failed validation: "
                            + "; ".join(sample["validation"]["errors"][:5])
                        )
                    bucket.append(sample)
            summary = summarize_samples(samples, timing_key, rss_unit)
            report["workloads"][name] = {
                "status": "PASS",
                "stdin": None,
                "interactive": True,
                "metric": timing_key,
                "metric_definition": {
                    "initialize": "spawn (before Popen) to complete initialize response line received from stdout (validated immediately after; invalid samples are rejected)",
                    "ping": "immediately before writing the ping request frame to complete ping response line received from stdout (validated immediately after)",
                    "call": "immediately before writing the tools/call echo frame to complete echo response line received from stdout (validated immediately after)",
                }[mode],
                "warmup_samples": warmups,
                "samples": samples,
                "summary": summary,
                "validation": {
                    "ok": True,
                    "oracle": PRODUCT_ORACLE,
                    "expected_responses": validator("").get("expected_responses"),
                    "all_samples_validated": True,
                },
            }

        def run_batch_workload(name: str, timing_key: str, stdin_path: str | None, validator, stdin_display: str | None = None):
            warmups = []
            samples = []
            for phase, count, bucket in (("warmup", warmup, warmups), ("measured", n_samples, samples)):
                for idx in range(count):
                    run = run_batch_sample([binary], stdin_path, deadline_s, work, rss_helper=rss_helper)
                    validation = validator(run["stdout_text"])
                    sample = make_sample(run, rss_unit, timing_key, run["wall_ms"], validation, deadline_s)
                    if not sample["validation"]["ok"]:
                        raise MeasureError(
                            f"workload '{name}' {phase} sample {idx + 1} failed validation: "
                            + "; ".join(sample["validation"]["errors"][:5])
                        )
                    bucket.append(sample)
            summary = summarize_samples(samples, timing_key, rss_unit)
            entry = {
                "status": "PASS",
                "stdin": stdin_display if stdin_display else (display_path(stdin_path) if stdin_path else None),
                "interactive": False,
                "metric": timing_key,
                "metric_definition": "spawn to process exit (stdin file/EOF closed before wait)",
                "warmup_samples": warmups,
                "samples": samples,
                "summary": summary,
                "validation": {
                    "ok": True,
                    "oracle": PRODUCT_ORACLE,
                    "expected_responses": validator("").get("expected_responses"),
                    "all_samples_validated": True,
                },
            }
            if name == "repeated-calls":
                entry["calls"] = args.bulk_calls
                entry["stdin_bytes"] = os.path.getsize(stdin_path)
                entry["stdin_sha256"] = sha256_file(stdin_path)
            report["workloads"][name] = entry

        run_batch_workload("cold-start-eof", "wall_ms", None, validate_eof_transcript)
        run_interactive_workload(
            "cold-start-initialize", "initialize_ms", "initialize",
            lambda text: validate_initialize_transcript(text, version),
        )
        run_interactive_workload(
            "idle-ping", "ping_ms", "ping",
            lambda text: validate_ping_transcript(text, version),
        )
        run_interactive_workload(
            "reference-call-echo", "call_ms", "call",
            lambda text: validate_reference_call_transcript(text, version, echo_text),
        )
        run_batch_workload(
            "representative-session", "wall_ms", session,
            lambda text: validate_representative_session_transcript(text, version),
            session_display,
        )
        run_batch_workload(
            "initialize-list-one-call", "wall_ms", one_call_session,
            lambda text: validate_initialize_list_one_call_transcript(text, version, ONE_CALL_TEXT),
            one_call_session_display,
        )
        run_batch_workload(
            "repeated-calls", "wall_ms", bulk_session,
            lambda text: validate_repeated_calls_transcript(text, version, args.bulk_calls),
            bulk_session_display,
        )

        # Final self-check: every workload summary is present and validated.
        for wname, w in report["workloads"].items():
            if w.get("status") != "PASS" or not w["validation"]["ok"]:
                raise MeasureError(f"workload '{wname}' did not validate")
            if len(w["samples"]) != n_samples:
                raise MeasureError(f"workload '{wname}' missing samples: {len(w['samples'])} != {n_samples}")
        payload = json.dumps(report, indent=2) + "\n"
        if out_abs:
            os.makedirs(os.path.dirname(out_abs), exist_ok=True)
            fd, tmppath = tempfile.mkstemp(dir=os.path.dirname(out_abs))
            try:
                with os.fdopen(fd, "w", encoding="utf-8") as f:
                    f.write(payload)
                os.replace(tmppath, out_abs)
            except Exception:
                try:
                    os.unlink(tmppath)
                except OSError:
                    pass
                raise
        sys.stdout.write(payload)
        return 0
    except MeasureError as e:
        if out_abs:
            try:
                os.unlink(out_abs)
            except OSError:
                pass
        print(f"measure: FAIL - {e}", file=sys.stderr)
        return 1


# ---------------------------------------------------------------------
# Legacy M0-F slice profile (historical reproducibility only)
# ---------------------------------------------------------------------

def make_slice_bulk_session(path: str, n_calls: int) -> None:
    frames = [
        {"jsonrpc": "2.0", "id": 0, "method": "initialize",
         "params": {"protocolVersion": PROTOCOL_VERSION}},
        {"jsonrpc": "2.0", "method": "notifications/initialized"},
    ]
    for i in range(1, n_calls + 1):
        frames.append({"jsonrpc": "2.0", "id": i, "method": "tools/call",
                       "params": {"name": "echo",
                                  "arguments": {"text": f"bulk-{i}"}}})
    with open(path, "w", encoding="utf-8") as f:
        for frame in frames:
            f.write(json.dumps(frame, separators=(",", ":")) + "\n")


def run_sample_legacy(argv: list[str], stdin_path: str | None, deadline_s: float,
                      workdir: str | None = None, rss_helper: str | None = None) -> dict:
    rss_path = mkstemp_path("measure-rss-", workdir or tempfile.gettempdir()) if rss_helper else None
    spawn = [rss_helper, rss_path, *argv] if rss_helper else argv
    start = time.perf_counter()
    try:
        if stdin_path is None:
            proc = subprocess.Popen(
                spawn, stdin=subprocess.DEVNULL,
                stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                start_new_session=True)
        else:
            with open(stdin_path, "rb") as stdin:
                proc = subprocess.Popen(
                    spawn, stdin=stdin,
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                    start_new_session=True)
        _status, exit_code, ru, _timed = wait4_deadline(proc, deadline_s, pgroup=True)
        helper_rss = read_rss_report(rss_path) if rss_helper else None
        max_rss_raw = helper_rss if helper_rss is not None else (None if rss_helper else ru.ru_maxrss)
        wall_ms = (time.perf_counter() - start) * 1000.0
        return {
            "wall_ms": round(wall_ms, 3),
            "exit": exit_code,
            "max_rss_raw": max_rss_raw,
        }
    finally:
        if rss_path:
            try:
                os.unlink(rss_path)
            except OSError:
                pass


def summarize_legacy(samples: list[dict]) -> dict:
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


def run_slice(args: argparse.Namespace) -> int:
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

    binary = os.path.abspath(args.binary) if args.binary else None
    if not binary or not os.path.isfile(binary):
        print(f"measure: no such binary: {args.binary}", file=sys.stderr)
        return 1
    if not args.session:
        print("measure: --session is required", file=sys.stderr)
        return 1
    session = os.path.abspath(args.session)
    if not os.path.isfile(session):
        print(f"measure: no such session file: {session}", file=sys.stderr)
        return 1
    rss_unit = "bytes" if sys.platform == "darwin" else "kilobytes"

    if args.out:
        work = os.path.dirname(os.path.abspath(args.out))
        os.makedirs(work, exist_ok=True)
    else:
        work = tempfile.mkdtemp(prefix="measure-")
        atexit.register(shutil.rmtree, work, True)
    try:
        rss_helper = build_rss_helper() if sys.platform.startswith("linux") else None
    except MeasureError as e:
        print(f"measure: FAIL - {e}", file=sys.stderr)
        return 1
    bulk_session = os.path.join(work, "bulk-session.jsonl")
    make_slice_bulk_session(bulk_session, args.bulk_calls)

    extracted_bytes = None
    tarball_bin_sha = None
    tarball_session_sha = None
    if args.tarball:
        with tempfile.TemporaryDirectory(prefix="measure-extract-") as ext:
            try:
                extract_validated_tarball(args.tarball, ext)
            except MeasureError as e:
                print(f"measure: FAIL - {e}", file=sys.stderr)
                return 1
            try:
                top = validate_archive_layout(ext)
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
            except MeasureError as e:
                print(f"measure: FAIL - {e}", file=sys.stderr)
                return 1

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
        samples = [run_sample_legacy(spec["argv"], spec["stdin"], 30, work, rss_helper) for _ in range(n_samples)]
        bad = sorted({s["exit"] for s in samples if s["exit"] != 0})
        if bad:
            print(f"measure: FAIL - workload '{name}' had non-zero exit(s): "
                  f"{bad} (a deadline kill reports -9)", file=sys.stderr)
            return 1
        report["workloads"][name] = {
            "stdin": display_path(spec["stdin"]) if spec["stdin"] else None,
            "samples": samples, "summary": summarize_legacy(samples),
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


# ---------------------------------------------------------------------
# Self-test (pure helpers; integration negative controls live in
# test/cruby_only/measurement_test.rb)
# ---------------------------------------------------------------------

def self_test() -> int:
    passed = 0
    failed = 0

    def report(label: str, ok: bool, detail: str | None = None) -> None:
        nonlocal passed, failed
        if ok:
            passed += 1
            print(f"  ok   {label}")
        else:
            failed += 1
            print(f"  FAIL {label}" + (f" — {detail}" if detail else ""))

    # RSS unit conversion sanity (Darwin bytes vs Linux KiB).
    report("Darwin ru_maxrss bytes scale is 1",
           rss_unit_for_platform("Darwin") == "bytes" and
           rss_scale_to_bytes("bytes") == 1 and
           convert_rss_bytes(2_741_200, "bytes") == 2_741_200)
    report("Linux ru_maxrss KiB scale is 1024",
           rss_unit_for_platform("Linux") == "kilobytes" and
           rss_scale_to_bytes("kilobytes") == 1024 and
           convert_rss_bytes(19_220, "kilobytes") == 19_220 * 1024)
    for bad_raw, bad_unit in ((None, "bytes"), (0, "bytes"), (-1, "kilobytes"), (5, "megabytes"), (True, "bytes")):
        try:
            convert_rss_bytes(bad_raw, bad_unit)
            report(f"invalid RSS reading rejected ({bad_raw!r}, {bad_unit})", False)
        except MeasureError:
            report(f"invalid RSS reading rejected ({bad_raw!r}, {bad_unit})", True)

    # Summary p95/median and missing-reading rejection.
    vals = [float(i) for i in range(1, 21)]
    summary = summarize_values(vals, "wall_ms")
    report("summary median/p95 nearest-rank exact",
           summary["median"] == 10.5 and summary["p95"] == 19.0 and summary["min"] == 1.0 and summary["max"] == 20.0,
           json.dumps(summary))
    try:
        summarize_values([], "wall_ms")
        report("missing reading summary rejected", False)
    except MeasureError:
        report("missing reading summary rejected", True)
    try:
        summarize_values([1.0, None], "wall_ms")
        report("non-numeric summary reading rejected", False)
    except MeasureError:
        report("non-numeric summary reading rejected", True)
    try:
        summarize_values([0], "max_rss_raw", positive=True)
        report("zero RSS summary reading rejected", False)
    except MeasureError:
        report("zero RSS summary reading rejected", True)

    good_sample = {
        "wall_ms": 1.0, "initialize_ms": 0.5, "exit": 0, "timed_out": False,
        "max_rss_raw": 1024, "rss_bytes": 1024, "stderr_bytes": 0,
        "validation": {"ok": True, "errors": [], "expected_responses": 1, "observed_responses": 1},
    }
    s = summarize_samples([good_sample], "initialize_ms", "bytes")
    report("valid sample summary includes timing, RSS bytes and KiB summaries",
           s["n"] == 1 and s["timing_metric"] == "initialize_ms" and
           s["max_rss_bytes"]["median"] == 1024.0 and
           s["max_rss_kib"]["median"] == 1.0 and s["all_validated"] is True)
    report("boundary timeout classification keeps natural exit",
           classify_timed_out(False, 0) is False)
    for label, mutate in (
        ("missing timing key", lambda x: x.pop("initialize_ms")),
        ("missing RSS reading", lambda x: x.pop("max_rss_raw")),
        ("failed validation", lambda x: x["validation"].update({"ok": False})),
        ("non-zero exit", lambda x: x.update({"exit": 1})),
        ("timed out", lambda x: x.update({"timed_out": True})),
        ("wrong RSS conversion", lambda x: x.update({"rss_bytes": 999})),
    ):
        bad = json.loads(json.dumps(good_sample))
        mutate(bad)
        try:
            summarize_samples([bad], "initialize_ms", "bytes")
            report(f"summary rejects {label}", False)
        except MeasureError:
            report(f"summary rejects {label}", True)

    # Semantic response validation.
    version = "0.0.0"
    init_ok = {"jsonrpc": "2.0", "id": 1, "result": expected_initialize_result(version)}
    report("valid initialize result accepted", validate_initialize_frame(init_ok, 1, version) == [])
    bad = json.loads(json.dumps(init_ok))
    bad["result"]["protocolVersion"] = "2099-01-01"
    report("wrong initialize protocol version rejected", validate_initialize_frame(bad, 1, version) != [])
    bad = json.loads(json.dumps(init_ok))
    bad["id"] = "1"
    report("wrong initialize id type rejected", validate_initialize_frame(bad, 1, version) != [])
    bad = json.loads(json.dumps(init_ok))
    bad["error"] = {"code": -32600, "message": "x"}
    report("result+error frame rejected", validate_initialize_frame(bad, 1, version) != [])

    list_ok = {"jsonrpc": "2.0", "id": 2, "result": {"tools": product_expected_tools()}}
    report("valid tools/list accepted", validate_tools_list_frame(list_ok, 2) == [])
    bad = json.loads(json.dumps(list_ok))
    bad["result"]["tools"][0]["inputSchema"]["required"] = []
    report("wrong tools/list schema rejected", validate_tools_list_frame(bad, 2) != [])
    report("valid ping accepted",
           validate_ping_frame({"jsonrpc": "2.0", "id": 2, "result": {}}, 2) == [])
    report("wrong ping result rejected",
           validate_ping_frame({"jsonrpc": "2.0", "id": 2, "result": {"x": 1}}, 2) != [])
    report("valid echo accepted",
           validate_echo_frame({"jsonrpc": "2.0", "id": 2, "result": text_result("echo:hi")}, 2, "hi") == [])
    report("wrong echo content rejected",
           validate_echo_frame({"jsonrpc": "2.0", "id": 2, "result": text_result("echo:bye")}, 2, "hi") != [])
    status_ok = {"jsonrpc": "2.0", "id": 5, "result": {
        "content": [{"type": "text", "text": "status:ok"}],
        "structuredContent": {"status": "ok", "server": PRODUCT_SERVER_NAME}}}
    report("valid status accepted", validate_status_frame(status_ok, 5) == [])
    bad = json.loads(json.dumps(status_ok))
    bad["result"]["structuredContent"]["status"] = "bad"
    report("wrong status structuredContent rejected", validate_status_frame(bad, 5) != [])
    report("valid word_count accepted",
           validate_word_count_frame({"jsonrpc": "2.0", "id": 4, "result": text_result("words:3")}, 4, 3) == [])

    # Transcript validation: malformed, extra, missing, wrong order.
    init_line = json.dumps(init_ok, separators=(",", ":"))
    report("valid initialize transcript accepted",
           validate_initialize_transcript(init_line + "\n", version)["ok"])
    report("non-JSON stdout rejected",
           not validate_initialize_transcript("not json\n", version)["ok"])
    report("extra reply rejected",
           not validate_initialize_transcript(init_line + "\n" + init_line + "\n", version)["ok"])
    report("missing reply rejected",
           not validate_initialize_transcript("", version)["ok"])
    report("scalar JSON stdout rejected",
           not validate_initialize_transcript("42\n", version)["ok"])
    report("EOF validator accepts empty stdout", validate_eof_transcript("")["ok"])
    report("EOF validator rejects non-empty stdout", not validate_eof_transcript(init_line + "\n")["ok"])

    ping_ok = {"jsonrpc": "2.0", "id": 2, "result": {}}
    ping_text = init_line + "\n" + json.dumps(ping_ok, separators=(",", ":")) + "\n"
    report("valid ping transcript accepted", validate_ping_transcript(ping_text, version)["ok"])
    report("missing ping reply rejected",
           not validate_ping_transcript(init_line + "\n", version)["ok"])
    report("out-of-order ping transcript rejected",
           not validate_ping_transcript(json.dumps(ping_ok) + "\n" + init_line + "\n", version)["ok"])

    rep_lines = [
        json.dumps(init_ok, separators=(",", ":")),
        json.dumps(list_ok, separators=(",", ":")),
        json.dumps({"jsonrpc": "2.0", "id": 3, "result": text_result("echo:clean-smoke")}, separators=(",", ":")),
        json.dumps({"jsonrpc": "2.0", "id": 4, "result": text_result("words:3")}, separators=(",", ":")),
        json.dumps(status_ok, separators=(",", ":")),
    ]
    report("valid representative session accepted",
           validate_representative_session_transcript("\n".join(rep_lines) + "\n", version)["ok"])
    one_lines = [
        json.dumps({"jsonrpc": "2.0", "id": 0, "result": expected_initialize_result(version)}, separators=(",", ":")),
        json.dumps({"jsonrpc": "2.0", "id": 1, "result": {"tools": product_expected_tools()}}, separators=(",", ":")),
        json.dumps({"jsonrpc": "2.0", "id": 2, "result": text_result("echo:one-call")}, separators=(",", ":")),
    ]
    report("contract workload 3 (initialize+list+one call) transcript accepted",
           validate_initialize_list_one_call_transcript("\n".join(one_lines) + "\n", version, ONE_CALL_TEXT)["ok"])
    report("contract workload 3 rejects extra/missing call",
           not validate_initialize_list_one_call_transcript("\n".join(one_lines + [one_lines[2]]) + "\n", version, ONE_CALL_TEXT)["ok"] and
           not validate_initialize_list_one_call_transcript("\n".join(one_lines[:2]) + "\n", version, ONE_CALL_TEXT)["ok"])
    report("representative session wrong word_count rejected",
           not validate_representative_session_transcript(
               "\n".join(rep_lines[:3] + [json.dumps({"jsonrpc": "2.0", "id": 4, "result": text_result("words:99")})] + rep_lines[4:]) + "\n",
               version)["ok"])
    report("repeated calls expected frame count checked",
           validate_repeated_calls_transcript(
               "\n".join([json.dumps({"jsonrpc": "2.0", "id": 0, "result": expected_initialize_result(version)})] +
                         [json.dumps({"jsonrpc": "2.0", "id": i, "result": text_result(f"echo:bulk-{i}")}) for i in range(1, 4)]) + "\n",
               version, 3)["ok"])
    report("repeated calls missing call rejected",
           not validate_repeated_calls_transcript(
               "\n".join([json.dumps({"jsonrpc": "2.0", "id": 0, "result": expected_initialize_result(version)})] +
                         [json.dumps({"jsonrpc": "2.0", "id": i, "result": text_result(f"echo:bulk-{i}")}) for i in range(1, 3)]) + "\n",
               version, 3)["ok"])

    # Temp capture descriptors must be closed on every sample path.
    fd_dir = "/proc/self/fd" if os.path.isdir("/proc/self/fd") else "/dev/fd"
    with tempfile.TemporaryDirectory(prefix="measure-fd-") as fd_work:
        before_fds = len(os.listdir(fd_dir))
        for _ in range(8):
            run_batch_sample([sys.executable, "-c", "pass"], None, 5.0, fd_work)
            sess = InteractiveSession([sys.executable, "-c", ""], 5.0, fd_work)
            sess.finish()
        after_fds = len(os.listdir(fd_dir))
        report("sample runners do not leak file descriptors",
               after_fds <= before_fds + 2,
               f"before={before_fds} after={after_fds}")

    if not sys.platform.startswith("linux"):
        print("  skip RSS helper checks (Linux-only helper; not used on this platform)")
    elif not rss_helper_cc():
        print("  skip RSS helper checks (C compiler unavailable)")
    else:
        with tempfile.TemporaryDirectory(prefix="measure-helper-") as helper_work:
            try:
                helper = build_rss_helper()
            except MeasureError as e:
                report("RSS helper builds", False, str(e))
            else:
                sample = run_batch_sample([sys.executable, "-c", "pass"], None, 5.0, helper_work,
                                          rss_helper=helper)
                report("RSS helper reports positive child ru_maxrss", isinstance(sample["max_rss_raw"], int) and sample["max_rss_raw"] > 0,
                       f"raw={sample['max_rss_raw']!r}")
                report("RSS helper preserves non-zero child exit",
                       run_batch_sample([sys.executable, "-c", "raise SystemExit(3)"], None, 5.0,
                                        helper_work, rss_helper=helper)["exit"] == 3)
                sleep_sample = run_batch_sample([sys.executable, "-c", "import time; time.sleep(0.05)"],
                                                None, 5.0, helper_work, rss_helper=helper)
                report("helper-launched target duration is wall-time bounded",
                       sleep_sample["wall_ms"] >= 45.0 and sleep_sample["wall_ms"] < 1000.0,
                       f"wall_ms={sleep_sample['wall_ms']}")
                legacy_started = time.perf_counter()
                legacy = run_sample_legacy([sys.executable, "-c", "import time; time.sleep(5)"],
                                           None, 0.3, helper_work, helper)
                legacy_elapsed = time.perf_counter() - legacy_started
                report("legacy slice timeout kills helper process group within deadline",
                       legacy_elapsed < 3.0 and legacy["exit"] != 0,
                       f"elapsed={legacy_elapsed:.2f}s exit={legacy['exit']}")

    print(f"measure self-test: {passed} ok / {failed} bad")
    return 0 if failed == 0 else 1


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    preclear_out_argument(sys.argv[1:])
    ap = argparse.ArgumentParser()
    ap.add_argument("--profile", choices=["product", "slice"], default="product")
    ap.add_argument("--binary", default=None)
    ap.add_argument("--session", default=None,
                    help="canned MCP session file (shipped in the tarball)")
    ap.add_argument("--tarball", default=None, help="candidate dist tarball to size/extract/verify")
    ap.add_argument("--samples", type=int, default=None,
                    help="samples per workload (default: $MEASURE_SAMPLES or 30)")
    ap.add_argument("--warmup", type=int, default=None,
                    help="warmup samples per workload discarded from summary (default: $MEASURE_WARMUP or 1)")
    ap.add_argument("--bulk-calls", type=int, default=200)
    ap.add_argument("--deadline", type=float, default=30.0,
                    help="per-sample hard deadline in seconds")
    ap.add_argument("--pins", default=None, help="docs/pins/toolchain.json for toolchain metadata")
    ap.add_argument("--expected-version", default=None)
    ap.add_argument("--expected-binary-sha256", default=None)
    ap.add_argument("--expected-tarball-sha256", default=None)
    ap.add_argument("--expected-session-sha256", default=None)
    ap.add_argument("--out", default=None, help="JSON report path (atomic write)")
    args = ap.parse_args()
    if args.profile == "slice":
        return run_slice(args)
    return run_product(args)


if __name__ == "__main__":
    sys.exit(main())
