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
#
#   clean_runtime_smoke.sh <tarball>      — run the clean-env session check
#   clean_runtime_smoke.sh --self-test    — exercise watchdog/deadline mechanics
#   SMOKE_DEADLINE=<seconds>              — bounded-wait deadline (default 30)
set -euo pipefail

source "$(dirname "$0")/dist_layout.sh"

# --self-test: exercise the watchdog/deadline mechanics end-to-end
# against fabricated packages — no real dist artifact is needed. The
# fabricated "server" scripts run under env -i + an empty PATH via their
# #!/bin/sh shebang, so only builtins and absolute-path binaries work
# inside them.
self_test() {
    local st pass=0 fail=0 root ruby sleep_bin cat_bin out rc ok
    st=$(mktemp -d)
    trap "rm -rf '$st'" EXIT
    root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)
    ruby=${RUBY:-ruby}

    # Fabricate a canonical-layout package (exactly one top-level dir).
    # The server script is read from stdin.
    build_pkg() {
        local dest=$1
        rm -rf "$st/pkg"
        mkdir -p "$st/pkg/bin" "$st/pkg/examples"
        cp "$root/experiments/vertical-slice/clean_session.jsonl" \
            "$st/pkg/examples/session.jsonl"
        cat > "$st/pkg/bin/mcp-slice-server"
        chmod +x "$st/pkg/bin/mcp-slice-server"
        (cd "$st" && tar -czf "$dest" pkg)
    }

    report() { # report <label> <ok:0|1>
        if [ "$2" -eq 0 ]; then echo "  ok   $1"; pass=$((pass+1));
        else echo "  FAIL $1"; fail=$((fail+1)); fi
    }

    # Hung-server package: the binary records its own pid then execs a
    # long sleep, so the self-test can check that the watchdog killed
    # the BINARY (dead pid), not just a wrapper (live orphan).
    sleep_bin=$(command -v sleep || true)
    [ -n "$sleep_bin" ] || {
        echo "smoke self-test: FAIL - cannot locate a sleep binary" >&2
        return 1
    }
    printf '#!/bin/sh\necho $$ > "%s"\nexec %s 15\n' "$st/bin.pid" "$sleep_bin" \
        | build_pkg "$st/hang.tgz"

    # Canned-response package: stdout is the real slice's transcript of
    # the bundled session (satisfies the semantic oracle); stderr carries
    # the ready/eof diagnostics. cat must be absolute — the empty PATH
    # resolves nothing inside the fake server.
    cat_bin=$(command -v cat || true)
    [ -n "$cat_bin" ] || {
        echo "smoke self-test: FAIL - cannot locate a cat binary" >&2
        return 1
    }
    "$ruby" "$root/experiments/vertical-slice/mcp_slice_server.rb" \
        < "$root/experiments/vertical-slice/clean_session.jsonl" \
        > "$st/responses.txt" 2>/dev/null
    if [ ! -s "$st/responses.txt" ]; then
        report "self-test: could not produce canned responses under $ruby" 1
        echo "smoke self-test: $pass ok / $fail bad"
        [ "$fail" -eq 0 ]
        return
    fi
    printf '#!/bin/sh\n%s <<'\''CANNED_RESPONSES'\''\n%s\nCANNED_RESPONSES\necho "mcp-slice-server ready" >&2\necho "eof" >&2\n' \
        "$cat_bin" "$(cat "$st/responses.txt")" | build_pkg "$st/good.tgz"

    # Normal path: a conformant server passes end-to-end. SMOKE_DEADLINE=
    # neutralizes any inherited override so the case tests the default.
    rc=0; out=$(SMOKE_DEADLINE= bash "$0" "$st/good.tgz" 2>&1) || rc=$?
    ok=1
    [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "smoke: PASS" && ok=0
    report "conformant packaged server -> smoke PASS (exit 0)" "$ok"

    # Invalid deadlines are rejected before the binary is launched (the
    # pidfile proves the fake server never ran): non-numeric, zero,
    # above the 3600s ceiling, and a digit string that overflows bash's
    # int64 (the shape filter must not let it through to `[ -eq ]`,
    # where the error would pass silently inside the `if` condition).
    for bad in abc 0 3601 999999999999999999999999999999; do
        rm -f "$st/bin.pid"
        rc=0; out=$(SMOKE_DEADLINE="$bad" bash "$0" "$st/hang.tgz" 2>&1) || rc=$?
        ok=1
        if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "SMOKE_DEADLINE" \
            && [ ! -f "$st/bin.pid" ]; then
            ok=0
        fi
        report "SMOKE_DEADLINE=$bad rejected before launch" "$ok"
    done

    # A leading-zero deadline is normalized to decimal (008 -> 8s), not
    # rejected and not octal-parsed — the conformant server passes.
    rm -f "$st/bin.pid"
    rc=0; out=$(SMOKE_DEADLINE=008 bash "$0" "$st/good.tgz" 2>&1) || rc=$?
    ok=1
    [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "smoke: PASS" && ok=0
    report "SMOKE_DEADLINE=008 normalized to 8s (smoke PASS)" "$ok"

    # Hung server: the watchdog fires, the failure is reported with the
    # reason (not a silent abort), and the packaged binary itself is
    # dead — kill -0 must fail on the recorded pid.
    rm -f "$st/bin.pid"
    rc=0; out=$(SMOKE_DEADLINE=2 bash "$0" "$st/hang.tgz" 2>&1) || rc=$?
    ok=1
    if [ "$rc" -ne 0 ] && printf '%s\n' "$out" | grep -q "exited 137" \
        && [ -f "$st/bin.pid" ]; then
        kill -0 "$(cat "$st/bin.pid")" 2>/dev/null || ok=0
    fi
    report "hung server -> recorded FAIL and no orphaned binary" "$ok"

    echo "smoke self-test: $pass ok / $fail bad"
    [ "$fail" -eq 0 ]
}

if [ "${1:-}" = "--self-test" ]; then
    self_test
    exit $?
fi

tarball=${1:?usage: clean_runtime_smoke.sh <tarball> | --self-test}
[ -f "$tarball" ] || { echo "smoke: no such tarball: $tarball" >&2; exit 1; }
tarball=$(cd "$(dirname "$tarball")" && pwd -P)/$(basename "$tarball")

RUBY=${RUBY:-ruby}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)

# SMOKE_DEADLINE must be a small positive integer of seconds — checked
# before any side effect (extraction, launch). A non-numeric value makes
# the watcher's `sleep` fail under inherited set -e and silently disarms
# the kill (the run then stalls unbounded); zero or negative fires it at
# t=0. The digit-shape check alone is not enough: a digit string that
# overflows bash's int64 makes `[ -eq ]` fail *inside the if condition*
# — where set -e does not abort — and the run would continue with an
# effectively-unbounded deadline. The length is therefore capped first,
# then 10# forces decimal so leading zeros (008, 09) normalize instead
# of octal-parsing, then the value is range-checked: the deadline bounds
# a CI wait, so anything past 3600s is a config error, not a watchdog.
deadline=${SMOKE_DEADLINE:-30}
case "$deadline" in
    *[!0-9]*|"")
        echo "smoke: FAIL - SMOKE_DEADLINE must be a positive integer of seconds: ${SMOKE_DEADLINE:-<unset>}" >&2
        exit 2 ;;
esac
if [ "${#deadline}" -gt 10 ]; then
    echo "smoke: FAIL - SMOKE_DEADLINE must be within 1..3600 seconds: $deadline" >&2
    exit 2
fi
deadline=$((10#$deadline))
if [ "$deadline" -lt 1 ] || [ "$deadline" -gt 3600 ]; then
    echo "smoke: FAIL - SMOKE_DEADLINE must be within 1..3600 seconds: $deadline" >&2
    exit 2
fi

tmp=$(mktemp -d)
# Canonicalize to the physical path: on macOS mktemp returns
# /var/folders/... while /var is a symlink to /private/var, and the
# env -i child observes getcwd() — the physical path. Comparing
# logical-vs-physical would falsely flag the cwd check.
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
unsafe_members_gate "$tarball" smoke || exit 1
tar -xzf "$tarball" -C "$tmp"
top=$(dist_resolve_top "$tmp" smoke) || exit 1
# Same plain-entries gate inspect applies before hashing: this consumer
# execs the extracted binary, so a symlinked top dir or binary must FAIL
# here too — resolve_top's [ -d ] follows links.
plain_entries_gate "$top" smoke || exit 1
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
# the binary itself, not a wrapper that would orphan it. A backgrounded
# function call already runs in a subshell, so no inner parens: a second
# ( ) would put another subshell between $! and the exec'd binary and
# the kill would only reach the wrapper. (Plain `exec` is a shell
# builtin; env cannot look it up on the stripped PATH.)
run() { cd "$rundir" && exec env -i PATH="$empty" "$bin" "$@"; }

echo "== MCP session under env -i, cwd outside checkout (bundled session.jsonl) =="
out="$tmp/stdout.txt"
err="$tmp/stderr.txt"
# Bounded wait: a hung packaged server is a recorded FAIL (killed ->
# nonzero), never a stall until the CI job timeout. The watcher's fds
# are closed so an orphaned sleep cannot hold this script's stdout pipe
# open.
rc=0
run < "$session" > "$out" 2> "$err" & bin_pid=$!
# If sleep itself ever fails the kill must still fire — a dead timer
# fails the run, it never disarms the bound (under inherited set -e a
# failing sleep would otherwise abort this subshell before the kill).
# Accepted residual: if the binary exits in the same instant the
# deadline fires, its reaped pid could be reassigned before the
# watcher's kill -KILL lands — an ms-scale pid-reuse TOCTOU, accepted
# for this same-user harness rather than adding a second mechanism.
( sleep "$deadline" || true; kill -KILL "$bin_pid" 2>/dev/null ) >&- 2>&- & watcher=$!
wait "$bin_pid" || rc=$?
# The watcher may legitimately be gone already — the deadline fired, or
# the binary exited in the same instant — so cleanup must tolerate a
# failed kill instead of aborting the FAIL reporting below under set -e.
kill "$watcher" 2>/dev/null || true
wait "$watcher" 2>/dev/null || true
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
