#!/usr/bin/env bash
# Clean-runtime demonstration (issue #7): run the PACKAGED slice binary
# with env -i and a PATH that resolves no ruby/python/spinel/gh, from a
# working directory OUTSIDE this checkout, feed it the bundled MCP
# session, and assert on the wire responses semantically — not merely
# the process exit, and never on byte renderings (ADR 0004: the oracle
# is tools/verify_session.rb on parsed JSON).
#
# Ported from devflow-spike tools/clean_runtime_smoke.sh @ 0b14801f —
# provenance in THIRD_PARTY.md. Protocol assertions are re-derived for
# the ruby-mcp slice (the spike asserted a CLI fingerprint); the
# outside-the-checkout cwd contract is the issue's explicit requirement.
set -euo pipefail

source "$(dirname "$0")/dist_layout.sh"

tarball=${1:?usage: clean_runtime_smoke.sh <tarball>}
[ -f "$tarball" ] || { echo "smoke: no such tarball: $tarball" >&2; exit 1; }
tarball=$(cd "$(dirname "$tarball")" && pwd -P)/$(basename "$tarball")

RUBY=${RUBY:-ruby}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)

tmp=$(mktemp -d)
# Canonicalize to the physical path: on macOS mktemp returns
# /var/folders/... while /var is a symlink to /private/var, and the
# env -i child observes getcwd() — the physical path. Comparing
# logical-vs-physical would falsely flag the cwd check.
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$tarball" -C "$tmp"
top=$(dist_resolve_top "$tmp" smoke) || exit 1
bin="$top/bin/mcp-slice-server"
session="$top/examples/session.jsonl"
empty="$tmp/empty-path"
mkdir "$empty"
# The clean-run working directory: a fresh dir under the same mktemp
# root, outside the checkout. The binary, its session input, and its
# cwd must all resolve without touching repository paths.
rundir="$tmp/run"
mkdir "$rundir"

# Run a shell probe under the stripped env (absolute /bin/sh; nothing else resolves).
stripped() { env -i PATH="$empty" /bin/sh -c "$1"; }

# The env contract: `env -i PATH=<empty dir>` is itself the guarantee
# that no ruby/python/spinel/gh can resolve — a per-tool `command -v`
# probe under that PATH can never fail and carries no information. The
# informative assertion is the env CONTENT: the child must see the
# deliberately-empty PATH and nothing else but the few vars /bin/sh
# itself may set (PWD/SHLVL/_) — a leaked harness var is a real breach.
echo "== env contract: child sees the stripped env only =="
child_env=$(stripped "/usr/bin/env")
leaked=$(printf '%s\n' "$child_env" | grep -vE "^(PATH|PWD|OLDPWD|SHLVL|_)=" || true)
[ -z "$leaked" ] || {
    echo "smoke: FAIL - leaked variables under env -i:" >&2
    printf '%s\n' "$leaked" | sed 's/^/smoke:   /' >&2
    exit 1
}
printf '%s\n' "$child_env" | grep -qF "PATH=$empty" || {
    echo "smoke: FAIL - child PATH is not the empty dir" >&2; exit 1; }
echo "  env -i vars: PATH=<empty dir> only (no leaked variables)"

# Recorded paths collapse $HOME to "~" and the mktemp scratch tree to
# "<tmp>" — committed evidence must not carry host-absolute paths. The
# assertions below compare the raw paths, never the displayed ones. An
# empty/unset HOME is not a prefix: "${HOME}/" would be "/", collapsing
# every absolute path to "~/...".
display_path() {
    case "${HOME:+x}" in
        x) case "$1" in "$HOME"|"$HOME"/*) echo "~${1#"$HOME"}"; return ;; esac ;;
    esac
    case "$1" in "$tmp"|"$tmp"/*) echo "<tmp>${1#"$tmp"}"; return ;; esac
    echo "$1"
}

echo "== run cwd: outside the checkout (issue #7 requirement) =="
echo "  checkout root: $(display_path "$ROOT")"
echo "  run cwd:       $(display_path "$rundir")"
case "$rundir" in
    "$ROOT"|"$ROOT"/*) echo "smoke: FAIL - run cwd is inside the checkout" >&2; exit 1 ;;
esac
# cwd observed by the stripped-env process itself, not by this shell.
observed_pwd=$(cd "$rundir" && env -i PATH="$empty" /bin/sh -c 'pwd')
echo "  env -i pwd:    $(display_path "$observed_pwd")"
[ "$observed_pwd" = "$rundir" ] || {
    echo "smoke: FAIL - env -i cwd $observed_pwd != $rundir" >&2; exit 1; }
# Nothing the child touches may live under the checkout.
case "$bin" in "$ROOT"|"$ROOT"/*) echo "smoke: FAIL - binary inside checkout" >&2; exit 1 ;; esac
case "$session" in "$ROOT"|"$ROOT"/*) echo "smoke: FAIL - session input inside checkout" >&2; exit 1 ;; esac
echo "  binary:        $(display_path "$bin") (extracted package, outside checkout)"
echo "  session input: $(display_path "$session") (bundled, outside checkout)"

# `exec env` keeps the spawned binary at $! — the watchdog below kills
# the binary itself, not a wrapper that would orphan it. (Plain `exec`
# is a shell builtin; env cannot look it up on the stripped PATH.)
run() { (cd "$rundir" && exec env -i PATH="$empty" "$bin" "$@"); }

echo "== MCP session under env -i, cwd outside checkout (bundled session.jsonl) =="
out="$tmp/stdout.txt"
err="$tmp/stderr.txt"
# Bounded wait: a hung packaged server is a recorded FAIL (killed ->
# nonzero), never a stall until the CI job timeout. The watcher's fds
# are closed so an orphaned sleep cannot hold this script's stdout pipe
# open.
rc=0
run < "$session" > "$out" 2> "$err" & bin_pid=$!
( sleep "${SMOKE_DEADLINE:-30}"; kill -KILL "$bin_pid" 2>/dev/null ) >&- 2>&- & watcher=$!
wait "$bin_pid" || rc=$?
kill "$watcher" 2>/dev/null; wait "$watcher" 2>/dev/null || true
if [ "$rc" -ne 0 ]; then
    echo "smoke: FAIL - packaged binary exited $rc under env -i" >&2
    cat "$err" >&2 || true
    exit 1
fi
echo "  stdout lines: $(wc -l < "$out" | tr -d ' ')"

echo "== semantic wire oracle (tools/verify_session.rb) =="
"$RUBY" "$ROOT/tools/verify_session.rb" "$session" "$out" || {
    echo "smoke: FAIL - semantic wire verification failed" >&2; exit 1; }

echo "== stderr diagnostics (stdout stays a pure MCP stream) =="
grep -q "mcp-slice-server ready" "$err" || {
    echo "smoke: FAIL - no ready diagnostic on stderr" >&2; exit 1; }
grep -q "^eof" "$err" || {
    echo "smoke: FAIL - no eof diagnostic on stderr" >&2; exit 1; }
echo "  ready + eof: ok"

echo "smoke: PASS (packaged binary served initialize + tools/list + tools/call from cwd outside the checkout, no ruby/python/spinel/gh on PATH)"
