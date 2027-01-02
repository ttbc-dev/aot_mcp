#!/usr/bin/env python3
"""Official aot_mcp benchmark orchestration (v0.1.1 baseline, issue #139).

This tool is a thin orchestration layer over the existing measurement
harness `tools/measure.py` (M3-F, issue #65). It reuses measure.py's
fresh-process runners (run_batch_sample, InteractiveSession), monotonic
clock, hard deadlines, peak-RSS handling, semantic MCP validators, RSS
helper and summary helpers. It adds only what the official CRuby vs
Spinel AOT benchmark needs:

  * artifact binding to the released v0.1.1 release manifest/tarball and
    the pinned toolchain;
  * functional parity verification through the v0.1.1 authored wire
    matrix (`dist_wire_driver.rb`) and the representative session;
  * balanced/interleaved CRuby vs Spinel AOT trial ordering (5 warmup +
    100 valid measured samples per runtime per workload);
  * the benchmark workloads: process start/exit, startup through a valid
    initialize response, representative session, post-initialize ping and
    echo, and 200 consecutive tool calls (with startup-inclusive total
    time, post-initialize 200-call time and per-call time);
  * append-only raw trial JSONL and a summary that can be regenerated
    from the raw file alone (`benchmark.py summarize`).

No performance gate, budget, or CI failure threshold is introduced. The
outputs are observations, not guarantees. The product under measurement
has no Python dependency; CPython is ambient harness tooling only.

Subcommands:
  parity   run the v0.1.1 wire matrix + representative session on CRuby
           and the extracted native binary, compare normalized responses
  run      verify parity report + release identity, collect environment
           and system-load metadata, run interleaved warmup + measured
           trials, write raw-results.jsonl / summary.json / environment.json
  summarize  regenerate summary.json from raw-results.jsonl alone
  --self-test  pure helper/negative-control checks
"""
from __future__ import annotations

import argparse
import atexit
import hashlib
import json
import math
import os
import platform
import shutil
import statistics
import subprocess
import sys
import tempfile
import time
from pathlib import Path

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import measure  # noqa: E402

SCHEMA_RAW = "aot_mcp-benchmark-raw/1"
SCHEMA_SUMMARY = "aot_mcp-benchmark-summary/1"
SCHEMA_ENV = "aot_mcp-benchmark-environment/1"
SCHEMA_PARITY = "aot_mcp-benchmark-parity/1"
BENCHMARK_VERSION = "aot_mcp-benchmark/1"
VERSION = "0.1.1"
PROTOCOL_VERSION = "2025-11-25"
RUNTIMES = ("cruby", "spinel-aot")
CLEARED_ENV_VARS = (
    "RUBYOPT",
    "RUBYLIB",
    "GEM_HOME",
    "GEM_PATH",
    "BUNDLE_GEMFILE",
    "BUNDLE_PATH",
    "BUNDLE_WITHOUT",
)
RECORDED_ENV_VARS = (
    "LANG",
    "LC_ALL",
    "TZ",
    "RUBYOPT",
    "RUBYLIB",
    "GEM_HOME",
    "GEM_PATH",
)


class BenchmarkError(RuntimeError):
    pass


def utc_now() -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()


def sha256_bytes(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def normalize_hex(value: str) -> str:
    text = value.strip().lower()
    if text.startswith("sha256:"):
        text = text[len("sha256:"):]
    if len(text) != 64 or any(c not in "0123456789abcdef" for c in text):
        raise BenchmarkError(f"malformed SHA256: {value!r}")
    return text


def sanitize_home_text(value: str) -> str:
    home = os.environ.get("HOME") or ""
    if home and home != "/":
        return value.replace(home, "$HOME")
    return value


def load_json_file(path: str, label: str) -> dict:
    if not path or not os.path.isfile(path):
        raise BenchmarkError(f"{label} absent: {path}")
    try:
        with open(path, encoding="utf-8") as f:
            doc = json.load(f)
    except (OSError, json.JSONDecodeError) as e:
        raise BenchmarkError(f"cannot read {label} {path}: {e}") from e
    if not isinstance(doc, dict):
        raise BenchmarkError(f"{label} is not a JSON object: {path}")
    return doc


def write_json_atomic(path: str, doc: dict) -> None:
    os.makedirs(os.path.dirname(os.path.abspath(path)) or ".", exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=os.path.dirname(os.path.abspath(path)))
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(doc, f, indent=2)
            f.write("\n")
        os.replace(tmp, path)
    except Exception:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise


def run_capture(argv: list[str], cwd: str | None = None, env: dict | None = None,
                timeout: float | None = None) -> tuple[int, str, str]:
    try:
        proc = subprocess.run(
            argv, cwd=cwd, env=env, timeout=timeout,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE,
        )
    except FileNotFoundError as e:
        return 127, "", str(e)
    except subprocess.TimeoutExpired:
        return 124, "", "timeout"
    return (proc.returncode,
            proc.stdout.decode("utf-8", errors="replace"),
            proc.stderr.decode("utf-8", errors="replace"))


def source_tree_sha256(root: str) -> str:
    """Packaged source closure matching tools/package.sh, native_test.rb
    and M3Readiness.source_tree_digest: lib/** plus the packaged examples
    (session.jsonl staged at examples/session.jsonl)."""
    pairs: list[tuple[str, str]] = []
    lib_root = os.path.join(root, "lib")
    for dirpath, _dirnames, filenames in os.walk(lib_root):
        for name in filenames:
            full = os.path.join(dirpath, name)
            if os.path.isfile(full) and not os.path.islink(full):
                rel = os.path.relpath(full, root).replace(os.sep, "/")
                pairs.append((rel, rel))
    server = "examples/stdio_server.rb"
    if os.path.isfile(os.path.join(root, server)):
        pairs.append((server, server))
    tools_dir = os.path.join(root, "examples", "stdio_server", "tools")
    if os.path.isdir(tools_dir):
        for name in sorted(os.listdir(tools_dir)):
            if name.endswith(".rb"):
                rel = f"examples/stdio_server/tools/{name}"
                if os.path.isfile(os.path.join(root, rel)):
                    pairs.append((rel, rel))
    session_candidates = ("examples/stdio_server/session.jsonl", "examples/session.jsonl")
    for candidate in session_candidates:
        full = os.path.join(root, candidate)
        if os.path.isfile(full) and not os.path.islink(full):
            pairs.append(("examples/session.jsonl", candidate))
            break
    pairs.sort(key=lambda p: p[0])
    listing = "".join(
        f"{sha256_file(os.path.join(root, src))}  {packaged}\n"
        for packaged, src in pairs
    )
    return sha256_bytes(listing.encode("utf-8"))


def extract_and_bind(tarball_path: str, release_manifest_path: str,
                     pins_path: str, target: str | None = None) -> dict:
    tarball_path = os.path.abspath(tarball_path)
    if not os.path.isfile(tarball_path):
        raise BenchmarkError(f"tarball absent: {tarball_path}")
    release = load_json_file(release_manifest_path, "release manifest")
    pins = load_json_file(pins_path, "toolchain pins")
    if target is None:
        system = platform.system()
        machine = platform.machine()
        if system == "Darwin" and machine == "arm64":
            target = "darwin-arm64"
        elif system == "Linux" and machine == "x86_64":
            target = "linux-x86_64"
        else:
            raise BenchmarkError(f"unsupported platform for benchmark: {system}/{machine}")
    targets = release.get("targets")
    if not isinstance(targets, dict) or target not in targets:
        raise BenchmarkError(f"release manifest has no target {target!r}")
    tinfo = targets[target]
    artifact = tinfo.get("artifact") or {}
    if os.path.basename(tarball_path) != artifact.get("name"):
        raise BenchmarkError(
            f"tarball basename {os.path.basename(tarball_path)!r} != release asset "
            f"{artifact.get('name')!r}")
    tar_hex = sha256_file(tarball_path)
    if tar_hex != normalize_hex(str(artifact.get("sha256"))):
        raise BenchmarkError("release tarball SHA256 does not match release manifest")
    tar_bytes = os.path.getsize(tarball_path)
    if tar_bytes != artifact.get("bytes"):
        raise BenchmarkError("release tarball bytes do not match release manifest")
    ext = tempfile.mkdtemp(prefix="aot-bench-extract-")
    atexit.register(shutil.rmtree, ext, True)
    measure.extract_validated_tarball(tarball_path, ext)
    top = measure.validate_archive_layout(ext)
    inner_manifest = load_json_file(os.path.join(top, "manifest.json"), "inner package manifest")
    binary = os.path.join(top, "bin", "mcp-example-server")
    if not os.path.isfile(binary):
        raise BenchmarkError("extracted archive has no bin/mcp-example-server")
    bin_hex = sha256_file(binary)
    bin_bytes = os.path.getsize(binary)
    if bin_hex != normalize_hex(str(artifact.get("binary_sha256"))):
        raise BenchmarkError("extracted binary SHA256 does not match release manifest")
    if bin_bytes != artifact.get("binary_bytes"):
        raise BenchmarkError("extracted binary bytes do not match release manifest")
    if inner_manifest.get("binary_sha256") != bin_hex:
        raise BenchmarkError("inner manifest binary_sha256 does not match binary")
    source = inner_manifest.get("source") or {}
    tree_hex = source_tree_sha256(top)
    if tree_hex != normalize_hex(str(release.get("source_tree_sha256"))):
        raise BenchmarkError("extracted source tree SHA256 does not match release manifest")
    if source.get("source_tree_sha256") != tree_hex:
        raise BenchmarkError("inner manifest source_tree_sha256 does not match extracted tree")
    if source.get("git_commit") != release.get("source_git_commit"):
        raise BenchmarkError("release/inner source commit mismatch")
    if inner_manifest.get("artifact", {}).get("version") != release.get("version"):
        raise BenchmarkError("release/inner version mismatch")
    session = os.path.join(top, "examples", "session.jsonl")
    if not os.path.isfile(session):
        raise BenchmarkError("extracted archive has no examples/session.jsonl")
    measure.parse_product_session_file(session)
    server = os.path.join(top, "examples", "stdio_server.rb")
    if not os.path.isfile(server):
        raise BenchmarkError("extracted archive has no examples/stdio_server.rb")
    rel_pins = release.get("pins") or {}
    pin_spinel = (pins.get("spinel") or {}).get("commit")
    pin_cruby = ((pins.get("cruby") or {}).get("development") or {}).get("version")
    pin_proto = pins.get("protocol_revision")
    if rel_pins.get("spinel_commit") != pin_spinel:
        raise BenchmarkError("release manifest Spinel commit does not match pins")
    if rel_pins.get("cruby_development") != pin_cruby:
        raise BenchmarkError("release manifest CRuby pin does not match pins")
    if rel_pins.get("protocol_revision") != pin_proto or pin_proto != PROTOCOL_VERSION:
        raise BenchmarkError("release manifest protocol revision does not match pins")
    extracted_bytes = measure.tree_bytes(ext)
    return {
        "target": target,
        "extracted_top": top,
        "binary": binary,
        "server": server,
        "session": session,
        "release_manifest": release,
        "inner_manifest": inner_manifest,
        "pins": pins,
        "tarball": {
            "name": os.path.basename(tarball_path),
            "bytes": tar_bytes,
            "sha256": tar_hex,
        },
        "binary_info": {
            "bytes": bin_bytes,
            "sha256": bin_hex,
        },
        "source": {
            "git_commit": release.get("source_git_commit"),
            "tree_sha256": tree_hex,
            "version": release.get("version"),
            "server_source_sha256": sha256_file(server),
            "session_sha256": sha256_file(session),
            "session_bytes": os.path.getsize(session),
        },
        "toolchain": {
            "release_pins": rel_pins,
            "pins_file_protocol_revision": pin_proto,
            "spinel_ref": (pins.get("spinel") or {}).get("ref"),
            "spinel_commit": pin_spinel,
            "spinel_build": {
                "build_ruby": ((pins.get("spinel") or {}).get("build") or {}).get("build_ruby"),
                "platform": ((pins.get("spinel") or {}).get("build") or {}).get("platform"),
                "c_compiler": ((pins.get("spinel") or {}).get("build") or {}).get("c_compiler"),
                "copt": ((pins.get("spinel") or {}).get("build") or {}).get("copt"),
                "cflags": ((pins.get("spinel") or {}).get("build") or {}).get("cflags"),
                "binary_manifest": inner_manifest.get("toolchain"),
            },
            "cruby_pin": pin_cruby,
            "supported_series": [
                s.get("latest_patch") for s in (pins.get("cruby") or {}).get("supported_series", [])
                if isinstance(s, dict)
            ],
        },
        "sizes": {
            "unit": "bytes",
            "tarball_archive_bytes": tar_bytes,
            "binary_bytes": bin_bytes,
            "extracted_install_bytes": extracted_bytes,
            "gem_bytes": None,
            "gem_sha256": None,
        },
    }


def query_cruby(cruby_path: str, expected_version: str) -> dict:
    rc, out, err = run_capture([cruby_path, "-v"], timeout=30)
    if rc != 0:
        raise BenchmarkError(f"cannot execute CRuby {cruby_path}: {err.strip()}")
    version_output = out.strip()
    script = (
        'require "json"; require "rbconfig"; '
        'puts JSON.generate({'
        '"RUBY_VERSION" => RUBY_VERSION, '
        '"RUBY_DESCRIPTION" => RUBY_DESCRIPTION, '
        '"RUBY_PLATFORM" => RUBY_PLATFORM, '
        '"RUBY_PATCHLEVEL" => RUBY_PATCHLEVEL, '
        '"RUBY_REVISION" => (defined?(RUBY_REVISION) ? RUBY_REVISION : nil), '
        '"arch" => RbConfig::CONFIG["arch"], '
        '"host" => RbConfig::CONFIG["host"], '
        '"build_os" => RbConfig::CONFIG["build_os"], '
        '"CC" => RbConfig::CONFIG["CC"], '
        '"CFLAGS" => RbConfig::CONFIG["CFLAGS"], '
        '"configure_args" => RbConfig::CONFIG["configure_args"]'
        '})'
    )
    rc, out, err = run_capture([cruby_path, "-e", script], timeout=30)
    if rc != 0:
        raise BenchmarkError(f"cannot query CRuby build info: {err.strip()}")
    try:
        info = json.loads(out.strip())
    except json.JSONDecodeError as e:
        raise BenchmarkError(f"CRuby build info was not JSON: {e}") from e
    if info.get("RUBY_VERSION") != expected_version:
        raise BenchmarkError(
            f"CRuby version {info.get('RUBY_VERSION')!r} != expected {expected_version!r}")
    for key, value in list(info.items()):
        if isinstance(value, str):
            info[key] = sanitize_home_text(value)
    info["version_output"] = sanitize_home_text(version_output)
    return info


def _sysctl(name: str) -> str | None:
    rc, out, _err = run_capture(["sysctl", "-n", name], timeout=10)
    return out.strip() if rc == 0 and out.strip() else None


def _memory_info() -> dict:
    if platform.system() == "Linux":
        try:
            vals = {}
            with open("/proc/meminfo", encoding="utf-8") as f:
                for line in f:
                    key, _, rest = line.partition(":")
                    parts = rest.strip().split()
                    if parts:
                        scale = 1024 if len(parts) > 1 and parts[1].lower() == "kb" else 1
                        vals[key] = int(parts[0]) * scale
            return {
                "memory_total_bytes": vals.get("MemTotal"),
                "memory_available_bytes": vals.get("MemAvailable"),
                "memory_free_bytes": vals.get("MemFree"),
                "method": "/proc/meminfo",
            }
        except OSError:
            return {}
    if platform.system() == "Darwin":
        total = _sysctl("hw.memsize")
        page_size = _sysctl("hw.pagesize")
        free_pages = inactive_pages = speculative_pages = None
        rc, out, _ = run_capture(["vm_stat"], timeout=10)
        if rc == 0:
            for line in out.splitlines():
                if "Pages free:" in line:
                    free_pages = int(line.split(":", 1)[1].strip().rstrip("."))
                elif "Pages inactive:" in line:
                    inactive_pages = int(line.split(":", 1)[1].strip().rstrip("."))
                elif "Pages speculative:" in line:
                    speculative_pages = int(line.split(":", 1)[1].strip().rstrip("."))
        free_bytes = None
        if page_size and free_pages is not None:
            free_bytes = (free_pages + (inactive_pages or 0) + (speculative_pages or 0)) * int(page_size)
        return {
            "memory_total_bytes": int(total) if total else None,
            "memory_available_bytes": free_bytes,
            "memory_free_bytes": (free_pages * int(page_size)) if (page_size and free_pages is not None) else None,
            "method": "vm_stat pages (free + inactive + speculative) * hw.pagesize as approximate available",
        }
    return {}


def _cpu_info() -> dict:
    info: dict = {"logical_cpus": os.cpu_count()}
    try:
        info["affinity_cpus"] = len(os.sched_getaffinity(0))  # type: ignore[attr-defined]
    except (AttributeError, OSError):
        info["affinity_cpus"] = None
    if platform.system() == "Darwin":
        info["model"] = _sysctl("machdep.cpu.brand_string")
        info["machine_model"] = _sysctl("hw.model")
        info["core_count"] = _sysctl("hw.ncpu")
    elif platform.system() == "Linux":
        model = None
        try:
            with open("/proc/cpuinfo", encoding="utf-8") as f:
                for line in f:
                    if line.lower().startswith("model name"):
                        model = line.split(":", 1)[1].strip()
                        break
        except OSError:
            pass
        info["model"] = model
        info["machine_model"] = _sysctl("dmi/product_name") or None
    return info


def _os_info() -> dict:
    out = {
        "system": platform.system(),
        "release": platform.release(),
        "version": platform.version(),
        "machine": platform.machine(),
        "os_pretty_name": None,
        "macos_version": platform.mac_ver()[0] or None if platform.system() == "Darwin" else None,
    }
    if platform.system() == "Linux":
        try:
            with open("/etc/os-release", encoding="utf-8") as f:
                for line in f:
                    if line.startswith("PRETTY_NAME="):
                        out["os_pretty_name"] = line.split("=", 1)[1].strip().strip('"')
                        break
        except OSError:
            pass
    return out


def _proc_stat_cpu() -> dict | None:
    if platform.system() != "Linux":
        return None
    try:
        with open("/proc/stat", encoding="utf-8") as f:
            for line in f:
                if line.startswith("cpu "):
                    parts = [int(x) for x in line.split()[1:]]
                    names = ["user", "nice", "system", "idle", "iowait", "irq", "softirq", "steal", "guest", "guest_nice"]
                    vals = dict(zip(names, parts))
                    vals["total_ticks"] = sum(parts[:8])
                    vals["steal_ticks"] = vals.get("steal", 0)
                    return vals
    except OSError:
        return None
    return None


def take_snapshot(stage: str, out_root: str, t0: float) -> dict:
    load1, load5, load15 = os.getloadavg()
    mem = _memory_info()
    disk = None
    try:
        usage = shutil.disk_usage(out_root)
        disk = {"total_bytes": usage.total, "free_bytes": usage.free}
    except OSError:
        pass
    snap = {
        "stage": stage,
        "elapsed_seconds": round(time.monotonic() - t0, 3),
        "load_1min": round(load1, 3),
        "load_5min": round(load5, 3),
        "load_15min": round(load15, 3),
        "memory_available_bytes": mem.get("memory_available_bytes"),
        "memory_free_bytes": mem.get("memory_free_bytes"),
        "disk_free_bytes": disk.get("free_bytes") if disk else None,
    }
    return snap


def dynamic_link_info(binary: str) -> dict:
    info = {
        "tool": None,
        "dependencies": [],
        "file_type": None,
    }
    rc, out, _err = run_capture(["file", "-b", binary], timeout=10)
    if rc == 0:
        info["file_type"] = out.strip()
    tool = "otool" if platform.system() == "Darwin" else "ldd"
    args = ["otool", "-L", binary] if tool == "otool" else ["ldd", binary]
    rc, out, err = run_capture(args, timeout=15)
    if rc == 0 and out.strip():
        info["tool"] = tool
        lines = []
        for raw in out.splitlines():
            line = raw.strip()
            if not line or line.startswith(binary):
                continue
            if tool == "otool":
                line = line.replace(binary, "<binary>")
            lines.append(line)
        info["dependencies"] = lines
        if tool == "ldd":
            info["no_ruby_runtime_dependency"] = not any("ruby" in l.lower() for l in lines)
    elif err.strip():
        info["error"] = err.strip().splitlines()[0]
    return info


def harness_info(platform_label: str) -> dict:
    measure_sha = sha256_file(os.path.join(HERE, "measure.py"))
    bench_sha = sha256_file(os.path.abspath(__file__))
    repo_root = os.path.dirname(HERE)
    commit = None
    tools_clean = None
    rc, out, _ = run_capture(["git", "-C", repo_root, "rev-parse", "HEAD"], timeout=10)
    if rc == 0 and out.strip():
        commit = out.strip()
        rc2, _out2, _ = run_capture(
            ["git", "-C", repo_root, "diff", "--quiet", "--", "tools/measure.py", "tools/benchmark.py"],
            timeout=10)
        tools_clean = rc2 == 0
    return {
        "benchmark_tool": BENCHMARK_VERSION,
        "benchmark_script_sha256": bench_sha,
        "measurement_script_sha256": measure_sha,
        "harness_git_commit": commit,
        "harness_tools_clean": tools_clean,
        "python_version": platform.python_version(),
        "python_implementation": platform.python_implementation(),
        "clock": {
            "monotonic": "time.perf_counter (Python); target wall/initialize/ping/call timings",
            "unit": "milliseconds",
        },
        "rss_method": (
            "Linux: tools/rss_helper.c minimal launcher wait4 ru_maxrss (KiB raw, scale 1024); "
            "macOS: Python os.wait4 rusage.ru_maxrss (bytes raw, scale 1)"
        ),
        "platform_label": platform_label,
    }


def collect_environment(args, binding: dict, cruby_info: dict) -> dict:
    cleared = []
    recorded_original = {}
    for key in RECORDED_ENV_VARS:
        value = os.environ.get(key)
        recorded_original[key] = sanitize_home_text(value) if isinstance(value, str) else value
    for key in CLEARED_ENV_VARS:
        if key in os.environ:
            cleared.append(key)
            os.environ.pop(key, None)
    mem = _memory_info()
    env = {
        "schema": SCHEMA_ENV,
        "platform_label": args.platform_label,
        "recorded_at": utc_now(),
        "host": {
            "os": _os_info(),
            "cpu": _cpu_info(),
            "memory": mem,
        },
        "cruby": cruby_info,
        "toolchain": binding["toolchain"],
        "source": binding["source"],
        "artifacts": {
            "release_tarball": binding["tarball"],
            "native_binary": binding["binary_info"],
            "sizes": binding["sizes"],
            "dynamic_links": dynamic_link_info(binding["binary"]),
        },
        "harness": harness_info(args.platform_label),
        "runtime_conditions": {
            "cwd_note": "subprocesses inherit harness cwd; servers receive only stdio",
            "session_stdin": binding["source"]["session_sha256"],
            "cleared_env_vars": cleared,
            "recorded_env_vars_before_clearing": recorded_original,
            "filesystem_cache": "not dropped; OS page cache retained (not a cold-cache benchmark)",
            "warmup": args.warmup,
            "measured_samples": args.samples,
            "repeated_calls": args.calls,
            "per_sample_deadline_seconds": args.deadline,
            "balanced_order": "alternating CRuby-first / Spinel-AOT-first per round",
        },
    }
    return env


# ---------------------------------------------------------------------
# Functional parity
# ---------------------------------------------------------------------

def canonical_json_value(value):
    if isinstance(value, dict):
        return {k: canonical_json_value(value[k]) for k in sorted(value.keys())}
    if isinstance(value, list):
        return [canonical_json_value(v) for v in value]
    return value


def canonical_json_string(value) -> str:
    return json.dumps(canonical_json_value(value), separators=(",", ":"), ensure_ascii=False)


def parse_jsonl_lines(text: str) -> tuple[list, list[str]]:
    values = []
    errors = []
    for i, line in enumerate(text.splitlines(), 1):
        try:
            values.append(json.loads(line))
        except json.JSONDecodeError:
            errors.append(f"line {i} is not JSON")
    return values, errors


def run_parity(args) -> int:
    binding = extract_and_bind(args.tarball, args.release_manifest, args.pins, args.target)
    cruby_info = query_cruby(args.cruby, args.cruby_version)
    measure.parse_product_session_file(binding["session"])
    driver = args.wire_driver
    if not driver:
        driver = os.path.join(args.v011_repo or "", "tools", "dist_wire_driver.rb")
    if not os.path.isfile(driver):
        raise BenchmarkError(
            f"v0.1.1 wire driver absent: {driver}; pass --v011-repo or --wire-driver")
    work = tempfile.mkdtemp(prefix="aot-bench-parity-")
    atexit.register(shutil.rmtree, work, True)
    cruby_leg = "cruby-4.1.0"
    native_leg = "native"
    cruby_out = os.path.join(work, "cruby")
    native_out = os.path.join(work, "native")
    os.makedirs(cruby_out, exist_ok=True)
    os.makedirs(native_out, exist_ok=True)

    ruby = args.cruby
    cruby_argv = [
        ruby, driver, "--leg", cruby_leg, "--ruby", ruby,
        "--server", binding["server"], "--version", binding["source"]["version"],
        "--out", cruby_out,
    ]
    native_argv = [
        ruby, driver, "--leg", native_leg, "--bin", binding["binary"],
        "--version", binding["source"]["version"], "--out", native_out,
    ]
    rc1, out1, err1 = run_capture(cruby_argv, timeout=args.deadline)
    rc2, out2, err2 = run_capture(native_argv, timeout=args.deadline)
    cruby_wire = load_json_file(os.path.join(cruby_out, f"wire-{cruby_leg}.json"), "CRuby wire summary") if rc1 == 0 else None
    native_wire = load_json_file(os.path.join(native_out, f"wire-{native_leg}.json"), "native wire summary") if rc2 == 0 else None
    wire_ok = False
    parity_diffs: list[str] = []
    missing_cruby: list[str] = []
    missing_native: list[str] = []
    case_statuses = {}
    if cruby_wire and native_wire:
        a_cases = cruby_wire.get("cases") or {}
        b_cases = native_wire.get("cases") or {}
        missing_cruby = sorted(set(b_cases) - set(a_cases))
        missing_native = sorted(set(a_cases) - set(b_cases))
        for name in sorted(set(a_cases) & set(b_cases)):
            ac = a_cases[name]
            bc = b_cases[name]
            case_statuses[name] = {"cruby": ac.get("status"), "spinel-aot": bc.get("status")}
            if ac.get("status") != "PASS" or bc.get("status") != "PASS":
                parity_diffs.append(f"{name}: status {ac.get('status')} vs {bc.get('status')}")
            if canonical_json_string(ac.get("responses")) != canonical_json_string(bc.get("responses")):
                parity_diffs.append(f"{name}: normalized responses differ")
        wire_ok = (rc1 == 0 and rc2 == 0 and cruby_wire.get("pass") == cruby_wire.get("case_count")
                   and native_wire.get("pass") == native_wire.get("case_count")
                   and not missing_cruby and not missing_native and not parity_diffs)

    # Representative session parity on both runtimes.
    session_results = {}
    for runtime, argv in (
        ("cruby", [ruby, binding["server"]]),
        ("spinel-aot", [binding["binary"]]),
    ):
        with open(binding["session"], "rb") as stdin:
            try:
                proc = subprocess.run(argv, stdin=stdin, stdout=subprocess.PIPE,
                                      stderr=subprocess.PIPE, timeout=args.deadline)
            except subprocess.TimeoutExpired:
                session_results[runtime] = {"ok": False, "reason": "timeout", "exit": None,
                                            "stderr_bytes": None, "stdout_lines": 0}
                continue
        stdout = proc.stdout.decode("utf-8", errors="replace")
        values, parse_errors = parse_jsonl_lines(stdout)
        validation = measure.validate_representative_session_transcript(
            stdout, binding["source"]["version"])
        ok = (proc.returncode == 0 and not proc.stderr and not parse_errors and validation["ok"])
        session_results[runtime] = {
            "ok": ok,
            "exit": proc.returncode,
            "stderr_bytes": len(proc.stderr),
            "stdout_lines": len(values),
            "responses": values,
            "validation": validation,
            "stdout_sha256": sha256_bytes(proc.stdout),
            "normalized_sha256": sha256_bytes(canonical_json_string(values).encode("utf-8")),
        }
    session_ok = (session_results.get("cruby", {}).get("ok") is True
                  and session_results.get("spinel-aot", {}).get("ok") is True)
    session_responses_equal = (
        session_ok and
        canonical_json_string(session_results["cruby"]["responses"])
        == canonical_json_string(session_results["spinel-aot"]["responses"])
    )
    session_bytes_equal = (
        session_ok and
        session_results["cruby"]["stdout_sha256"] == session_results["spinel-aot"]["stdout_sha256"]
    )
    # Drop bulky inline responses from the committed parity artifact; keep hashes/counts.
    for entry in session_results.values():
        entry.pop("responses", None)

    status = "PASS" if (wire_ok and session_ok and session_responses_equal) else "FAIL"
    report = {
        "schema": SCHEMA_PARITY,
        "recorded_at": utc_now(),
        "status": status,
        "version": binding["source"]["version"],
        "platform_label": args.platform_label,
        "source_git_commit": binding["source"]["git_commit"],
        "source_tree_sha256": binding["source"]["tree_sha256"],
        "tarball": binding["tarball"],
        "native_binary": binding["binary_info"],
        "cruby": {
            "version": cruby_info["RUBY_VERSION"],
            "platform": cruby_info["RUBY_PLATFORM"],
            "version_output": cruby_info["version_output"],
        },
        "wire_matrix": {
            "driver_sha256": sha256_file(driver),
            "cruby_exit": rc1,
            "spinel_aot_exit": rc2,
            "cruby_stderr": err1.strip()[:1000],
            "spinel_aot_stderr": err2.strip()[:1000],
            "cruby_case_count": cruby_wire.get("case_count") if cruby_wire else None,
            "spinel_aot_case_count": native_wire.get("case_count") if native_wire else None,
            "cruby_pass": cruby_wire.get("pass") if cruby_wire else None,
            "spinel_aot_pass": native_wire.get("pass") if native_wire else None,
            "case_statuses": case_statuses,
            "missing_cruby": missing_cruby,
            "missing_spinel_aot": missing_native,
            "parity_diffs": parity_diffs,
            "normalized_responses_equal": wire_ok,
        },
        "representative_session": {
            "session_sha256": binding["source"]["session_sha256"],
            "runtimes": session_results,
            "responses_equal": session_responses_equal,
            "exact_stdout_bytes_equal": session_bytes_equal,
            "check": "initialize + initialized + tools/list + echo + word_count + status; exit 0; no stderr; no non-protocol stdout",
        },
    }
    write_json_atomic(args.out, report)
    print(f"benchmark parity: {status} (wire cases {cruby_wire.get('case_count') if cruby_wire else 0}, "
          f"session parity={session_responses_equal})")
    return 0 if status == "PASS" else 1


def verify_parity_report(path: str, binding: dict, cruby_info: dict) -> dict:
    doc = load_json_file(path, "parity report")
    if doc.get("schema") != SCHEMA_PARITY:
        raise BenchmarkError("parity report schema mismatch")
    if doc.get("status") != "PASS":
        raise BenchmarkError(f"parity report status is {doc.get('status')!r}, not PASS")
    if doc.get("version") != binding["source"]["version"]:
        raise BenchmarkError("parity report version mismatch")
    if doc.get("source_git_commit") != binding["source"]["git_commit"]:
        raise BenchmarkError("parity report source commit mismatch")
    if doc.get("source_tree_sha256") != binding["source"]["tree_sha256"]:
        raise BenchmarkError("parity report source tree mismatch")
    if (doc.get("tarball") or {}).get("sha256") != binding["tarball"]["sha256"]:
        raise BenchmarkError("parity report tarball SHA256 mismatch")
    if (doc.get("native_binary") or {}).get("sha256") != binding["binary_info"]["sha256"]:
        raise BenchmarkError("parity report binary SHA256 mismatch")
    if (doc.get("cruby") or {}).get("version") != cruby_info["RUBY_VERSION"]:
        raise BenchmarkError("parity report CRuby version mismatch")
    wire = doc.get("wire_matrix") or {}
    if wire.get("normalized_responses_equal") is not True:
        raise BenchmarkError("parity report wire responses not equal")
    if wire.get("parity_diffs"):
        raise BenchmarkError("parity report has wire response diffs")
    if doc.get("representative_session", {}).get("responses_equal") is not True:
        raise BenchmarkError("parity report session responses not equal")
    return doc


# ---------------------------------------------------------------------
# Benchmark workloads (reusing measure.py runners/validators)
# ---------------------------------------------------------------------

WORKLOAD_ORDER = (
    "process-start-exit",
    "startup-initialize",
    "representative-session",
    "post-init-ping",
    "post-init-echo",
    "repeated-calls-200",
)

WORKLOAD_SPECS = {
    "process-start-exit": {
        "spec_section": "5.1",
        "description": "spawn server -> stdin EOF -> clean exit",
        "primary_metric": "process_start_exit_ms",
        "kind": "batch_eof",
    },
    "startup-initialize": {
        "spec_section": "5.2",
        "description": "spawn -> valid MCP initialize response received",
        "primary_metric": "startup_initialize_ms",
        "kind": "interactive_initialize",
    },
    "representative-session": {
        "spec_section": "5.3",
        "description": "packaged session.jsonl: initialize, initialized, tools/list, echo, word_count, status -> clean exit",
        "primary_metric": "representative_session_ms",
        "kind": "batch_session",
    },
    "post-init-ping": {
        "spec_section": "5.4",
        "description": "after initialize handshake: write ping -> response time (process startup excluded from primary metric)",
        "primary_metric": "ping_ms",
        "kind": "interactive_ping",
    },
    "post-init-echo": {
        "spec_section": "5.4",
        "description": "after initialize handshake: write tools/call echo -> response time (process startup excluded from primary metric)",
        "primary_metric": "echo_ms",
        "kind": "interactive_echo",
    },
    "repeated-calls-200": {
        "spec_section": "5.5",
        "description": "after initialize handshake: 200 sequential tools/call echo calls; distinguish full process wall, post-initialize 200-call time and per-call time",
        "primary_metric": "post_init_calls_ms",
        "kind": "interactive_repeated_calls",
    },
}

INIT_FRAME = {
    "jsonrpc": "2.0", "id": 1, "method": "initialize",
    "params": {"protocolVersion": PROTOCOL_VERSION, "capabilities": {},
               "clientInfo": {"name": "benchmark-harness", "version": "1.0"}},
}
INITIALIZED_NOTIFICATION = {"jsonrpc": "2.0", "method": "notifications/initialized"}
PING_FRAME = {"jsonrpc": "2.0", "id": 2, "method": "ping"}
ECHO_CALL_FRAME = {
    "jsonrpc": "2.0", "id": 2, "method": "tools/call",
    "params": {"name": "echo", "arguments": {"text": "measure-echo"}},
}
ECHO_TEXT = "measure-echo"


def _failed_record(reason: str, started: float, validation_errors: list[str] | None = None) -> dict:
    return {
        "wall_ms": round((time.perf_counter() - started) * 1000.0, 3),
        "exit": None,
        "timed_out": True if "timeout" in reason.lower() else False,
        "max_rss_raw": None,
        "stderr_bytes": None,
        "stdout_lines": 0,
        "raw_errors": [reason],
        "failure_reasons": [reason] + list(validation_errors or []),
    }


def execute_workload_attempt(workload: str, argv: list[str], binding: dict, calls: int,
                             deadline_s: float, work_dir: str, rss_helper: str | None,
                             rss_unit: str) -> dict:
    version = binding["source"]["version"]
    spec = WORKLOAD_SPECS[workload]
    kind = workload
    metric = spec["primary_metric"]
    extras: dict = {}
    started = time.perf_counter()
    try:
        if kind == "process-start-exit":
            run = measure.run_batch_sample(argv, None, deadline_s, work_dir, rss_helper=rss_helper)
            validation = measure.validate_eof_transcript(run["stdout_text"])
            timing_ms = run["wall_ms"]
        elif kind == "representative-session":
            run = measure.run_batch_sample(argv, binding["session"], deadline_s, work_dir,
                                           rss_helper=rss_helper)
            validation = measure.validate_representative_session_transcript(
                run["stdout_text"], version)
            timing_ms = run["wall_ms"]
        elif kind == "startup-initialize":
            sess = measure.InteractiveSession(argv, deadline_s, work_dir, rss_helper=rss_helper)
            started = sess.start
            try:
                sess.write_line(INIT_FRAME)
                sess.read_line()
                response_at = time.perf_counter()
                timing_ms = (response_at - sess.start) * 1000.0
                run = sess.finish()
            except Exception:
                sess.abort()
                raise
            text = _transcript(sess)
            validation = measure.validate_initialize_transcript(text, version)
        elif kind == "post-init-ping":
            sess = measure.InteractiveSession(argv, deadline_s, work_dir, rss_helper=rss_helper)
            started = sess.start
            try:
                sess.write_line(INIT_FRAME)
                sess.read_line()
                sess.write_line(INITIALIZED_NOTIFICATION)
                t0 = time.perf_counter()
                sess.write_line(PING_FRAME)
                sess.read_line()
                timing_ms = (time.perf_counter() - t0) * 1000.0
                run = sess.finish()
            except Exception:
                sess.abort()
                raise
            validation = _validate_with_id_fix(
                measure.validate_ping_transcript, _transcript(sess), version, kind)
        elif kind == "post-init-echo":
            sess = measure.InteractiveSession(argv, deadline_s, work_dir, rss_helper=rss_helper)
            started = sess.start
            try:
                sess.write_line(INIT_FRAME)
                sess.read_line()
                sess.write_line(INITIALIZED_NOTIFICATION)
                t0 = time.perf_counter()
                sess.write_line(ECHO_CALL_FRAME)
                sess.read_line()
                timing_ms = (time.perf_counter() - t0) * 1000.0
                run = sess.finish()
            except Exception:
                sess.abort()
                raise
            validation = _validate_with_id_fix(
                measure.validate_reference_call_transcript, _transcript(sess), version, kind)
        elif kind == "repeated-calls-200":
            sess = measure.InteractiveSession(argv, deadline_s, work_dir, rss_helper=rss_helper)
            started = sess.start
            try:
                init_frame = dict(INIT_FRAME)
                init_frame["id"] = 0
                sess.write_line(init_frame)
                init_line = sess.read_line()
                init_at = time.perf_counter()
                sess.write_line(INITIALIZED_NOTIFICATION)
                t0 = time.perf_counter()
                for i in range(1, calls + 1):
                    frame = {
                        "jsonrpc": "2.0", "id": i, "method": "tools/call",
                        "params": {"name": "echo", "arguments": {"text": f"bulk-{i}"}},
                    }
                    sess.write_line(frame)
                    sess.read_line()
                t1 = time.perf_counter()
                timing_ms = (t1 - t0) * 1000.0
                extras = {
                    "post_init_calls_ms": round(timing_ms, 3),
                    "per_call_ms": round(timing_ms / calls, 3),
                    "startup_to_initialize_ms": round((init_at - sess.start) * 1000.0, 3),
                    "calls": calls,
                    "initialize_received": init_line is not None,
                }
                run = sess.finish()
            except Exception:
                sess.abort()
                raise
            validation = measure.validate_repeated_calls_transcript(
                _transcript(sess), version, calls)
        else:
            raise BenchmarkError(f"unknown workload kind: {kind}")
    except measure.SampleTimeout as e:
        return _make_failed_attempt(str(e), started, metric, rss_unit, timed_out=True)
    except Exception as e:
        return _make_failed_attempt(
            f"{type(e).__name__}: {e}", started, metric, rss_unit, timed_out=False)

    sample = measure.make_sample(run, rss_unit, metric, timing_ms, validation, deadline_s)
    record = _normalize_sample(sample, metric, rss_unit, extras)
    return record


def _transcript(sess) -> str:
    text = "\n".join(sess.stdout_lines)
    if sess.stdout_lines:
        text += "\n"
    return text


def _validate_with_id_fix(validator, text, version, kind):
    # The ping/echo validators expect initialize id=1 and request id=2;
    # our interactive frames use exactly those ids, so call directly.
    if kind == "post-init-ping":
        return validator(text, version)
    if kind == "post-init-echo":
        return validator(text, version, ECHO_TEXT)
    raise BenchmarkError(f"unexpected kind {kind}")


def _make_failed_attempt(reason: str, started: float, metric: str, rss_unit: str,
                         timed_out: bool = False) -> dict:
    wall_ms = round((time.perf_counter() - started) * 1000.0, 3)
    return {
        "valid": False,
        "timing_metric": metric,
        "timing_ms": None,
        "wall_ms": wall_ms,
        "max_rss_raw": None,
        "rss_unit": rss_unit,
        "rss_bytes": None,
        "max_rss_kib": None,
        "stdout_lines": 0,
        "exit": None,
        "timed_out": timed_out,
        "stderr_bytes": None,
        "extra_metrics": {},
        "validation": {
            "ok": False,
            "errors": [reason],
            "expected_responses": None,
            "observed_responses": None,
        },
        "failure_reasons": [reason],
    }


def _normalize_sample(sample: dict, metric: str, rss_unit: str, extras: dict) -> dict:
    # measure.make_sample returns the metric-named key plus wall/rss/validation.
    timing = sample.get(metric)
    errors = list((sample.get("validation") or {}).get("errors") or [])
    if not sample.get("validation", {}).get("ok", False) and not errors:
        errors = ["validation failed"]
    raw_rss = sample.get("max_rss_raw")
    rss_i = sample.get("rss_bytes")
    record = {
        "valid": bool(sample.get("validation", {}).get("ok")),
        "timing_metric": metric,
        "timing_ms": timing,
        "wall_ms": sample.get("wall_ms"),
        "max_rss_raw": raw_rss,
        "rss_unit": rss_unit,
        "rss_bytes": rss_i,
        "max_rss_kib": round(rss_i / 1024.0, 3) if isinstance(rss_i, (int, float)) else None,
        "stdout_lines": sample.get("stdout_lines"),
        "exit": sample.get("exit"),
        "timed_out": sample.get("timed_out"),
        "stderr_bytes": sample.get("stderr_bytes"),
        "extra_metrics": extras,
        "validation": sample.get("validation"),
        "failure_reasons": errors,
    }
    if record["valid"]:
        record["failure_reasons"] = []
    return record


def _make_record(platform_label: str, runtime: str, workload: str, phase: str,
                 round_index: int, attempt_index: int, order_position: int,
                 pair_order: str, sample: dict) -> dict:
    rec = {
        "record": "trial",
        "schema": SCHEMA_RAW,
        "platform_label": platform_label,
        "runtime": runtime,
        "workload": workload,
        "phase": phase,
        "round": round_index,
        "attempt": attempt_index,
        "order_position": order_position,
        "pair_order": pair_order,
    }
    rec.update(sample)
    return rec


def _runtime_argv(runtime: str, binding: dict, cruby_path: str) -> list[str]:
    if runtime == "cruby":
        return [cruby_path, binding["server"]]
    if runtime == "spinel-aot":
        return [binding["binary"]]
    raise BenchmarkError(f"unknown runtime {runtime}")


def check_load_guard(args, stage: str) -> None:
    if args.max_load1 is None:
        return
    load1 = os.getloadavg()[0]
    if load1 > args.max_load1:
        raise BenchmarkError(
            f"system load1 {load1:.2f} exceeds --max-load1 {args.max_load1:.2f} at {stage}; "
            "measurement aborted for deferral/rerun")


def run_benchmark(args) -> int:
    binding = extract_and_bind(args.tarball, args.release_manifest, args.pins, args.target)
    if args.gem:
        if not os.path.isfile(args.gem):
            raise BenchmarkError(f"gem file absent: {args.gem}")
        binding["sizes"]["gem_bytes"] = os.path.getsize(args.gem)
        binding["sizes"]["gem_sha256"] = sha256_file(args.gem)
    cruby_info = query_cruby(args.cruby, args.cruby_version)
    parity = verify_parity_report(args.parity_report, binding, cruby_info)
    env = collect_environment(args, binding, cruby_info)
    out_dir = os.path.abspath(args.out_dir)
    os.makedirs(out_dir, exist_ok=True)
    work = tempfile.mkdtemp(prefix="aot-bench-work-")
    atexit.register(shutil.rmtree, work, True)
    rss_unit = measure.rss_unit_for_platform(platform.system())
    rss_helper = measure.build_rss_helper() if sys.platform.startswith("linux") else None
    t_run = time.monotonic()
    snapshots = []
    cpu_stat_before = _proc_stat_cpu()
    run_id = f"{time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())}-{args.platform_label}"

    raw_path = os.path.join(out_dir, "raw-results.jsonl")
    if os.path.exists(raw_path):
        os.unlink(raw_path)
    tmp_raw = raw_path + ".partial"
    trials_count = 0
    failures_total = 0
    run_status = "PASS"
    with open(tmp_raw, "w", encoding="utf-8") as raw_f:
        snapshots.append(take_snapshot("before_run", out_dir, t_run))
        check_load_guard(args, "before_run")
        for workload in WORKLOAD_ORDER:
            spec = WORKLOAD_SPECS[workload]
            kind = spec["kind"]
            snapshots.append(take_snapshot(f"before_workload:{workload}", out_dir, t_run))
            check_load_guard(args, f"before_workload:{workload}")
            # valid measured counts per runtime; we keep running balanced rounds
            # until each runtime has the requested number of valid samples.
            valid_counts = {rt: 0 for rt in RUNTIMES}
            attempt_counts = {rt: {"warmup": 0, "measured": 0} for rt in RUNTIMES}
            warmup_done = {rt: 0 for rt in RUNTIMES}
            measured_attempts_exhausted = False

            # Warmup rounds: exactly args.warmup rounds; alternating order.
            for r in range(1, args.warmup + 1):
                order = ("cruby", "spinel-aot") if r % 2 == 1 else ("spinel-aot", "cruby")
                for pos, runtime in enumerate(order, 1):
                    argv = _runtime_argv(runtime, binding, args.cruby)
                    sample = execute_workload_attempt(
                        workload, argv, binding, args.calls, args.deadline, work, rss_helper, rss_unit)
                    attempt_counts[runtime]["warmup"] += 1
                    rec = _make_record(
                        args.platform_label, runtime, workload, "warmup", r,
                        attempt_counts[runtime]["warmup"], pos,
                        "cruby-first" if order[0] == "cruby" else "spinel-aot-first",
                        sample)
                    raw_f.write(json.dumps(rec, separators=(",", ":")) + "\n")
                    raw_f.flush()
                    trials_count += 1
                    warmup_done[runtime] += 1
                    if not sample["valid"]:
                        failures_total += 1

            # Measured rounds: alternate order; stop when each runtime has
            # args.samples valid measured samples or max failures bind.
            max_rounds = args.samples + args.max_failed_rounds
            r = 0
            while r < max_rounds and any(
                    valid_counts[rt] < args.samples for rt in RUNTIMES):
                r += 1
                order = ("cruby", "spinel-aot") if r % 2 == 1 else ("spinel-aot", "cruby")
                for pos, runtime in enumerate(order, 1):
                    if valid_counts[runtime] >= args.samples:
                        continue
                    argv = _runtime_argv(runtime, binding, args.cruby)
                    sample = execute_workload_attempt(
                        workload, argv, binding, args.calls, args.deadline, work, rss_helper, rss_unit)
                    attempt_counts[runtime]["measured"] += 1
                    if sample["valid"]:
                        valid_counts[runtime] += 1
                    else:
                        failures_total += 1
                    rec = _make_record(
                        args.platform_label, runtime, workload, "measured", r,
                        attempt_counts[runtime]["measured"], pos,
                        "cruby-first" if order[0] == "cruby" else "spinel-aot-first",
                        sample)
                    raw_f.write(json.dumps(rec, separators=(",", ":")) + "\n")
                    raw_f.flush()
                    trials_count += 1
                if valid_counts["cruby"] < args.samples or valid_counts["spinel-aot"] < args.samples:
                    if r >= max_rounds:
                        measured_attempts_exhausted = True
            if any(valid_counts[rt] < args.samples for rt in RUNTIMES) or measured_attempts_exhausted:
                run_status = "INCOMPLETE"
            snapshots.append(take_snapshot(f"after_workload:{workload}", out_dir, t_run))
            check_load_guard(args, f"after_workload:{workload}")

        snapshots.append(take_snapshot("after_run", out_dir, t_run))
        check_load_guard(args, "after_run")
        cpu_stat_after = _proc_stat_cpu()
        steal = {"available": cpu_stat_before is not None and cpu_stat_after is not None}
        if steal["available"]:
            total_delta = cpu_stat_after["total_ticks"] - cpu_stat_before["total_ticks"]
            steal_delta = cpu_stat_after["steal_ticks"] - cpu_stat_before["steal_ticks"]
            steal.update({
                "total_ticks_delta": total_delta,
                "steal_ticks_delta": steal_delta,
                "steal_percent": round((steal_delta / total_delta * 100.0), 4) if total_delta > 0 else None,
                "before": cpu_stat_before,
                "after": cpu_stat_after,
            })
        else:
            steal.update({"reason": "CPU steal time is not exposed on this platform"})

        meta = {
            "record": "meta",
            "schema": SCHEMA_RAW,
            "recorded_at": utc_now(),
            "run_id": run_id,
            "platform_label": args.platform_label,
            "status": run_status,
            "version": binding["source"]["version"],
            "artifacts": {
                "release_tarball": binding["tarball"],
                "native_binary": binding["binary_info"],
                "sizes": binding["sizes"],
            },
            "source": binding["source"],
            "toolchain": binding["toolchain"],
            "cruby": {
                "version": cruby_info["RUBY_VERSION"],
                "platform": cruby_info["RUBY_PLATFORM"],
                "version_output": cruby_info["version_output"],
            },
            "protocol": {
                "benchmark_tool": BENCHMARK_VERSION,
                "samples_per_runtime_workload": args.samples,
                "warmup_per_runtime_workload": args.warmup,
                "repeated_calls": args.calls,
                "deadline_seconds": args.deadline,
                "max_failed_rounds": args.max_failed_rounds,
                "order": "alternating CRuby-first / Spinel-AOT-first per warmup and measured round",
                "fresh_process_per_sample": True,
                "os_page_cache": "not dropped (not a cold-cache benchmark)",
                "timing_clock": "time.perf_counter monotonic, milliseconds",
                "outliers": "none removed; all attempts retained in raw data",
                "workloads": {
                    name: {
                        "spec_section": WORKLOAD_SPECS[name]["spec_section"],
                        "description": WORKLOAD_SPECS[name]["description"],
                        "primary_metric": WORKLOAD_SPECS[name]["primary_metric"],
                    }
                    for name in WORKLOAD_ORDER
                },
            },
            "parity_report_sha256": sha256_file(args.parity_report),
            "harness": env["harness"],
            "environment": env,
            "system_load": {
                "snapshots": snapshots,
                "before_run_load_1min": snapshots[0]["load_1min"],
                "after_run_load_1min": snapshots[-1]["load_1min"],
                "max_load_1min": max(s["load_1min"] for s in snapshots),
                "cpu_steal_time": steal,
            },
            "trial_count": trials_count,
            "failed_attempt_count": failures_total,
        }
        env["recorded_at"] = meta["recorded_at"]
        env["run_id"] = run_id
        env["system_load"] = meta["system_load"]
        env["protocol"] = meta["protocol"]
        raw_f.write(json.dumps(meta, separators=(",", ":")) + "\n")
        raw_f.flush()
    os.replace(tmp_raw, raw_path)

    summary = summarize_raw_path(raw_path)
    write_json_atomic(os.path.join(out_dir, "summary.json"), summary)
    write_json_atomic(os.path.join(out_dir, "environment.json"), env)
    print(f"benchmark run: {run_status} ({trials_count} trials, {failures_total} failed attempts) -> {out_dir}")
    return 0 if run_status == "PASS" else 1


# ---------------------------------------------------------------------
# Summary (regenerable from raw-results.jsonl alone)
# ---------------------------------------------------------------------

def summarize_metric(values: list[float], label: str, positive: bool = False) -> dict:
    base = measure.summarize_values(values, label, positive=positive)
    ordered = sorted(float(v) for v in values)
    q1 = measure.percentile(ordered, 25.0)
    q3 = measure.percentile(ordered, 75.0)
    out = {
        "n": len(ordered),
        "min": base["min"],
        "median": base["median"],
        "p95": base["p95"],
        "max": base["max"],
        "mean": base["mean"],
        "iqr": round(q3 - q1, 3),
        "q1": round(q1, 3),
        "q3": round(q3, 3),
        "p95_method": base["p95_method"],
        "iqr_method": "nearest-rank p75 - p25",
    }
    return out


def _comparison(metric_a: dict, metric_b: dict) -> dict:
    out = {}
    for key in ("median", "p95", "min", "max"):
        a = metric_a.get(key)
        b = metric_b.get(key)
        item = {"cruby": a, "spinel_aot": b}
        if isinstance(a, (int, float)) and isinstance(b, (int, float)):
            item["delta_cruby_minus_spinel_aot"] = round(a - b, 3)
            item["ratio_cruby_over_spinel_aot"] = round(a / b, 3) if b > 0 else None
            item["reduction_percent"] = round((a - b) / a * 100.0, 2) if a > 0 else None
        out[key] = item
    return out


def summarize_raw_path(raw_path: str) -> dict:
    if not os.path.isfile(raw_path):
        raise BenchmarkError(f"raw results absent: {raw_path}")
    trials = []
    meta = None
    with open(raw_path, encoding="utf-8") as f:
        for lineno, line in enumerate(f, 1):
            line = line.strip()
            if not line:
                continue
            try:
                rec = json.loads(line)
            except json.JSONDecodeError as e:
                raise BenchmarkError(f"raw results line {lineno} is not JSON: {e}") from e
            if not isinstance(rec, dict):
                raise BenchmarkError(f"raw results line {lineno} is not an object")
            if rec.get("record") == "meta":
                meta = rec
            else:
                trials.append(rec)
    if meta is None:
        raise BenchmarkError("raw results has no meta record")
    protocol = meta.get("protocol") or {}
    samples = protocol.get("samples_per_runtime_workload")
    warmup = protocol.get("warmup_per_runtime_workload")
    if not isinstance(samples, int) or samples < 1:
        raise BenchmarkError("meta protocol samples_per_runtime_workload invalid")

    # Preserve declared workload order, then any extra workloads in raw order.
    declared = list(((protocol.get("workloads") or {}).keys()))
    workloads = [w for w in declared if any(t.get("workload") == w for t in trials)]
    for t in trials:
        w = t.get("workload")
        if w not in workloads:
            workloads.append(w)

    summary_workloads = {}
    all_ok = True
    for workload in workloads:
        wmeta = (protocol.get("workloads") or {}).get(workload, {})
        primary = wmeta.get("primary_metric")
        if not primary:
            # derive from first trial
            primary = next((t.get("timing_metric") for t in trials if t.get("workload") == workload), None)
        runtimes_out = {}
        for runtime in RUNTIMES:
            rt_trials = [t for t in trials if t.get("workload") == workload and t.get("runtime") == runtime]
            measured = [t for t in rt_trials if t.get("phase") == "measured"]
            warmups = [t for t in rt_trials if t.get("phase") == "warmup"]
            valid = [t for t in measured if t.get("valid") is True]
            failed = [t for t in measured if t.get("valid") is not True]
            warmup_failed = [t for t in warmups if t.get("valid") is not True]
            entry = {
                "status": "PASS" if len(valid) == samples else "INCOMPLETE",
                "valid_samples": len(valid),
                "measured_attempts": len(measured),
                "warmup_attempts": len(warmups),
                "failure_rate": round(len(failed) / len(measured), 4) if measured else None,
                "failed_measured_attempts": len(failed),
                "failed_warmup_attempts": len(warmup_failed),
                "failure_examples": [
                    {"attempt": t.get("attempt"), "reasons": t.get("failure_reasons")}
                    for t in failed[:5]
                ],
                "primary_metric": primary,
                "timing_ms": None,
                "wall_ms": None,
                "peak_rss_raw": None,
                "peak_rss_bytes": None,
                "peak_rss_kib": None,
                "extra_metrics": {},
            }
            if len(valid) != samples:
                all_ok = False
            if valid:
                entry["timing_ms"] = summarize_metric([t["timing_ms"] for t in valid], primary)
                entry["wall_ms"] = summarize_metric([t["wall_ms"] for t in valid], "wall_ms")
                entry["peak_rss_raw"] = summarize_metric(
                    [t["max_rss_raw"] for t in valid], "max_rss_raw", positive=True)
                entry["peak_rss_bytes"] = summarize_metric(
                    [t["rss_bytes"] for t in valid], "max_rss_bytes", positive=True)
                entry["peak_rss_kib"] = summarize_metric(
                    [t["max_rss_kib"] for t in valid], "max_rss_kib", positive=True)
                extra_names = sorted({
                    k for t in valid for k, v in (t.get("extra_metrics") or {}).items()
                    if k != "calls" and isinstance(v, (int, float)) and not isinstance(v, bool)
                })
                for name in extra_names:
                    vals = [(t.get("extra_metrics") or {}).get(name) for t in valid]
                    vals = [v for v in vals if isinstance(v, (int, float)) and not isinstance(v, bool)]
                    if len(vals) == len(valid):
                        entry["extra_metrics"][name] = summarize_metric(vals, name)
            entry["rss_unit"] = valid[0]["rss_unit"] if valid else (measured[0].get("rss_unit") if measured else None)
            runtimes_out[runtime] = entry

        comparison = {}
        if all(rt in runtimes_out for rt in RUNTIMES):
            a = runtimes_out["cruby"]
            b = runtimes_out["spinel-aot"]
            if a.get("timing_ms") and b.get("timing_ms"):
                comparison["timing_ms"] = _comparison(a["timing_ms"], b["timing_ms"])
            if a.get("wall_ms") and b.get("wall_ms"):
                comparison["wall_ms"] = _comparison(a["wall_ms"], b["wall_ms"])
            if a.get("peak_rss_kib") and b.get("peak_rss_kib"):
                comparison["peak_rss_kib"] = _comparison(a["peak_rss_kib"], b["peak_rss_kib"])
            if a.get("extra_metrics") and b.get("extra_metrics"):
                extra_cmp = {}
                for name in sorted(set(a["extra_metrics"]) & set(b["extra_metrics"])):
                    extra_cmp[name] = _comparison(a["extra_metrics"][name], b["extra_metrics"][name])
                if extra_cmp:
                    comparison["extra_metrics"] = extra_cmp
        summary_workloads[workload] = {
            "spec_section": wmeta.get("spec_section"),
            "description": wmeta.get("description"),
            "primary_metric": primary,
            "runtimes": runtimes_out,
            "comparison": comparison,
        }

    summary = {
        "schema": SCHEMA_SUMMARY,
        "recorded_at": meta.get("recorded_at"),
        "run_id": meta.get("run_id"),
        "platform_label": meta.get("platform_label"),
        "status": "PASS" if (all_ok and meta.get("status") == "PASS") else "INCOMPLETE",
        "version": meta.get("version"),
        "artifacts": meta.get("artifacts"),
        "source": meta.get("source"),
        "toolchain": meta.get("toolchain"),
        "cruby": meta.get("cruby"),
        "protocol": protocol,
        "parity_report_sha256": meta.get("parity_report_sha256"),
        "harness": meta.get("harness"),
        "system_load": meta.get("system_load"),
        "environment": meta.get("environment"),
        "trial_count": len(trials),
        "failed_attempt_count": sum(1 for t in trials if t.get("valid") is not True),
        "workloads": summary_workloads,
    }
    return summary


def run_summarize(args) -> int:
    summary = summarize_raw_path(args.raw)
    write_json_atomic(args.out, summary)
    print(f"benchmark summarize: {summary['status']} -> {args.out}")
    return 0 if summary["status"] == "PASS" else 1


# ---------------------------------------------------------------------
# Self-test (pure helpers and summary negative controls)
# ---------------------------------------------------------------------

def self_test() -> int:
    passed = 0
    failed = 0

    def check(label: str, ok: bool, detail: str | None = None) -> None:
        nonlocal passed, failed
        if ok:
            passed += 1
            print(f"  ok   {label}")
        else:
            failed += 1
            print(f"  FAIL {label}" + (f" — {detail}" if detail else ""))

    # canonical JSON normalization is order-insensitive but type-sensitive.
    check("canonical JSON ignores object order",
          canonical_json_string({"b": 1, "a": {"y": 2, "x": 3}})
          == canonical_json_string({"a": {"x": 3, "y": 2}, "b": 1}))
    check("canonical JSON keeps types and array order",
          canonical_json_string([1, "1"]) != canonical_json_string(["1", 1]))

    # summary helper includes IQR and nearest-rank p95.
    vals = [float(i) for i in range(1, 101)]
    s = summarize_metric(vals, "x")
    check("summary n/median/p95/iqr exact",
          s["n"] == 100 and s["median"] == 50.5 and s["p95"] == 95.0
          and s["min"] == 1.0 and s["max"] == 100.0 and s["iqr"] == 50.0,
          json.dumps(s))

    # raw summary regeneration on synthetic data (warmups excluded, failures
    # counted, comparison reduction computed, no outlier removed).
    with tempfile.TemporaryDirectory(prefix="benchmark-selftest-") as tmp:
        raw = os.path.join(tmp, "raw.jsonl")
        meta = {
            "record": "meta", "schema": SCHEMA_RAW, "status": "PASS",
            "recorded_at": "2026-01-01T00:00:00Z", "platform_label": "test",
            "version": "0.1.1", "artifacts": {}, "source": {}, "toolchain": {},
            "cruby": {"version": "4.1.0"}, "harness": {},
            "protocol": {
                "samples_per_runtime_workload": 3,
                "warmup_per_runtime_workload": 1,
                "repeated_calls": 3,
                "workloads": {"w": {"primary_metric": "timing_ms"}},
            },
            "environment": {},
            "system_load": {"snapshots": []},
            "trial_count": 0, "failed_attempt_count": 0,
        }
        lines = [json.dumps(meta)]
        # Warmups (excluded) with giant value to catch accidental inclusion.
        for rt in RUNTIMES:
            lines.append(json.dumps({
                "record": "trial", "runtime": rt, "workload": "w", "phase": "warmup",
                "attempt": 1, "valid": True, "timing_metric": "timing_ms",
                "timing_ms": 9999.0, "wall_ms": 9999.0, "max_rss_raw": 1,
                "rss_unit": "bytes", "rss_bytes": 1, "max_rss_kib": 0.001,
                "extra_metrics": {},
            }))
        # Measured: CRuby 4 values [4,5,6,7], one failed attempt [None];
        # Spinel 3 values [1,2,3], one failure -> valid count still 3.
        for rt, values in (("cruby", [4.0, 5.0, 6.0, 7.0]), ("spinel-aot", [1.0, 2.0, 3.0])):
            for i, v in enumerate(values, 1):
                lines.append(json.dumps({
                    "record": "trial", "runtime": rt, "workload": "w", "phase": "measured",
                    "attempt": i, "valid": True, "timing_metric": "timing_ms",
                    "timing_ms": v, "wall_ms": v + 10.0,
                    "max_rss_raw": v * 100, "rss_unit": "bytes",
                    "rss_bytes": v * 100, "max_rss_kib": v * 100 / 1024.0,
                    "extra_metrics": {},
                }))
            lines.append(json.dumps({
                "record": "trial", "runtime": rt, "workload": "w", "phase": "measured",
                "attempt": 99, "valid": False, "timing_metric": "timing_ms",
                "timing_ms": None, "wall_ms": None, "max_rss_raw": None,
                "rss_unit": "bytes", "rss_bytes": None, "max_rss_kib": None,
                "failure_reasons": ["synthetic failure"], "extra_metrics": {},
            }))
        meta["protocol"]["samples_per_runtime_workload"] = 3
        # cruby has 4 valid measured -> mismatched count -> INCOMPLETE test below.
        with open(raw, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        summary = summarize_raw_path(raw)
        check("synthetic raw with extra valid sample is INCOMPLETE",
              summary["status"] == "INCOMPLETE")
        check("warmup excluded and failure rate recorded",
              summary["workloads"]["w"]["runtimes"]["cruby"]["timing_ms"]["max"] == 7.0
              and summary["workloads"]["w"]["runtimes"]["cruby"]["failure_rate"] == 0.2
              and summary["workloads"]["w"]["runtimes"]["cruby"]["failed_measured_attempts"] == 1)

        # Correct count fixture: 3 valid each plus one failure -> PASS with rate.
        lines = [l for l in lines if not (json.loads(l).get("runtime") == "cruby"
                                          and json.loads(l).get("phase") == "measured"
                                          and json.loads(l).get("timing_ms") == 7.0)]
        with open(raw, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        summary = summarize_raw_path(raw)
        cmp = summary["workloads"]["w"]["comparison"]["timing_ms"]["median"]
        check("summary regenerates PASS with median reduction",
              summary["status"] == "PASS" and cmp["cruby"] == 5.0 and cmp["spinel_aot"] == 2.0
              and cmp["delta_cruby_minus_spinel_aot"] == 3.0
              and cmp["reduction_percent"] == 60.0,
              json.dumps(cmp))
        out = os.path.join(tmp, "summary.json")
        write_json_atomic(out, summary)
        check("summary written atomically",
              json.load(open(out, encoding="utf-8"))["schema"] == SCHEMA_SUMMARY)

        # Raw missing meta rejected.
        bad = os.path.join(tmp, "bad.jsonl")
        with open(bad, "w", encoding="utf-8") as f:
            f.write(json.dumps({"record": "trial"}) + "\n")
        try:
            summarize_raw_path(bad)
            check("raw without meta rejected", False)
        except BenchmarkError:
            check("raw without meta rejected", True)

        # Source tree digest mapping: repo-layout session maps to packaged
        # examples/session.jsonl; changing a lib file changes the digest.
        root = os.path.join(tmp, "tree")
        os.makedirs(os.path.join(root, "lib"), exist_ok=True)
        os.makedirs(os.path.join(root, "examples/stdio_server/tools"), exist_ok=True)
        Path(root, "lib/a.rb").write_text("a\n", encoding="utf-8")
        Path(root, "examples/stdio_server.rb").write_text("s\n", encoding="utf-8")
        Path(root, "examples/stdio_server/tools/t.rb").write_text("t\n", encoding="utf-8")
        Path(root, "examples/stdio_server/session.jsonl").write_text("{}\n", encoding="utf-8")
        digest1 = source_tree_sha256(root)
        Path(root, "lib/a.rb").write_text("b\n", encoding="utf-8")
        digest2 = source_tree_sha256(root)
        check("source tree digest is sensitive to source changes",
              len(digest1) == 64 and digest1 != digest2)

    print(f"benchmark self-test: {passed} ok / {failed} bad")
    return 0 if failed == 0 else 1


def main() -> int:
    if "--self-test" in sys.argv[1:]:
        return self_test()
    ap = argparse.ArgumentParser(description="aot_mcp official benchmark orchestration")
    sub = ap.add_subparsers(dest="command", required=True)

    p_par = sub.add_parser("parity")
    p_par.add_argument("--tarball", required=True)
    p_par.add_argument("--release-manifest", required=True)
    p_par.add_argument("--pins", required=True)
    p_par.add_argument("--cruby", required=True)
    p_par.add_argument("--cruby-version", default="4.1.0")
    p_par.add_argument("--v011-repo", default=None,
                       help="clean v0.1.1 source checkout providing tools/dist_wire_driver.rb")
    p_par.add_argument("--wire-driver", default=None)
    p_par.add_argument("--target", default=None)
    p_par.add_argument("--platform-label", required=True)
    p_par.add_argument("--deadline", type=float, default=60.0)
    p_par.add_argument("--out", required=True)
    p_par.set_defaults(func=run_parity)

    p_run = sub.add_parser("run")
    p_run.add_argument("--tarball", required=True)
    p_run.add_argument("--release-manifest", required=True)
    p_run.add_argument("--pins", required=True)
    p_run.add_argument("--gem", default=None)
    p_run.add_argument("--cruby", required=True)
    p_run.add_argument("--cruby-version", default="4.1.0")
    p_run.add_argument("--parity-report", required=True)
    p_run.add_argument("--target", default=None)
    p_run.add_argument("--platform-label", required=True)
    p_run.add_argument("--samples", type=int, default=100)
    p_run.add_argument("--warmup", type=int, default=5)
    p_run.add_argument("--calls", type=int, default=200)
    p_run.add_argument("--deadline", type=float, default=30.0)
    p_run.add_argument("--max-failed-rounds", type=int, default=20)
    p_run.add_argument("--max-load1", type=float, default=None)
    p_run.add_argument("--out-dir", required=True)
    p_run.set_defaults(func=run_benchmark)

    p_sum = sub.add_parser("summarize")
    p_sum.add_argument("--raw", required=True)
    p_sum.add_argument("--out", required=True)
    p_sum.set_defaults(func=run_summarize)

    args = ap.parse_args()
    if args.command == "run":
        if args.samples < 1 or args.warmup < 0 or args.calls < 1 or args.deadline <= 0:
            print("benchmark: FAIL - invalid numeric arguments", file=sys.stderr)
            return 2
    try:
        return args.func(args)
    except BenchmarkError as e:
        print(f"benchmark: FAIL - {e}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
