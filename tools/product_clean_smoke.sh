#!/usr/bin/env bash
# Product clean-runtime demonstration (M3-B, issue #61): run the PACKAGED
# product binary (bin/mcp-example-server) with env -i and a PATH that
# resolves no ruby/python/spinel/gh, from a working directory OUTSIDE
# this checkout, feed it the bundled MCP session, and assert on the wire
# responses semantically — never on byte renderings (ADR 0004: the
# oracle is tools/verify_session.rb --profile product on parsed JSON).
#
# Adapted from tools/clean_runtime_smoke.sh (M0-F slice smoke, issue #7 —
# provenance in THIRD_PARTY.md). Differences: the product server is
# silent on stderr (no ready/eof diagnostics to assert), the oracle is
# the product profile, and the packaged layout carries lib/ + the
# consumer source for the CRuby source-layout consumer.
#
#   product_clean_smoke.sh <tarball>      — run the clean-env session check
#   product_clean_smoke.sh --self-test    — exercise watchdog/deadline mechanics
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
        cp "$root/examples/stdio_server/session.jsonl" \
            "$st/pkg/examples/session.jsonl"
        cat > "$st/pkg/bin/mcp-example-server"
        chmod +x "$st/pkg/bin/mcp-example-server"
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

    # Canned-response package: stdout is the real product server's
    # transcript of the bundled session (satisfies the product oracle).
    cat_bin=$(command -v cat || true)
    [ -n "$cat_bin" ] || {
        echo "smoke self-test: FAIL - cannot locate a cat binary" >&2
        return 1
    }
    "$ruby" "$root/examples/stdio_server.rb" \
        < "$root/examples/stdio_server/session.jsonl" \
        > "$st/responses.txt" 2>/dev/null
    if [ ! -s "$st/responses.txt" ]; then
        report "self-test: could not produce canned responses under $ruby" 1
        echo "smoke self-test: $pass ok / $fail bad"
        [ "$fail" -eq 0 ]
        return
    fi
    printf '#!/bin/sh\n%s <<'\''CANNED_RESPONSES'\''\n%s\nCANNED_RESPONSES\n' \
        "$cat_bin" "$(cat "$st/responses.txt")" | build_pkg "$st/good.tgz"

    # Normal path: a conformant server passes end-to-end. SMOKE_DEADLINE=
    # neutralizes any inherited override so the case tests the default.
    rc=0; out=$(SMOKE_DEADLINE= bash "$0" "$st/good.tgz" 2>&1) || rc=$?
    ok=1
    [ "$rc" -eq 0 ] && printf '%s\n' "$out" | grep -q "smoke: PASS" && ok=0
    report "conformant packaged server -> smoke PASS (exit 0)" "$ok"
    # The env contract must show the throwaway HOME (not the harness
    # HOME, not an unset HOME) alongside the empty PATH (INV-20).
    ok=1
    printf '%s\n' "$out" | grep -q "PATH=<empty dir>, HOME=<throwaway dir> only" && ok=0
    report "env contract probe reports throwaway HOME (not harness HOME)" "$ok"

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

tarball=${1:?usage: product_clean_smoke.sh <tarball> | --self-test}
[ -f "$tarball" ] || { echo "smoke: no such tarball: $tarball" >&2; exit 1; }
tarball=$(cd "$(dirname "$tarball")" && pwd -P)/$(basename "$tarball")

RUBY=${RUBY:-ruby}
ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd -P)

# SMOKE_DEADLINE must be a small positive integer of seconds — checked
# before any side effect (extraction, launch). Same contract as the
# slice smoke: shape, length cap, 10# decimal normalization, range.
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
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
unsafe_members_gate "$tarball" smoke || exit 1
tar -xzf "$tarball" -C "$tmp"
top=$(dist_resolve_top "$tmp" smoke) || exit 1
plain_entries_gate "$top" smoke || exit 1
bin="$top/bin/mcp-example-server"
session="$top/examples/session.jsonl"
[ -x "$bin" ] || { echo "smoke: FAIL - $bin missing or not executable" >&2; exit 1; }
empty="$tmp/empty-path"
mkdir "$empty"
# Throwaway HOME (frozen contract §Clean runtime): the packaged binary
# gets a fresh HOME under the mktemp root, never the build host's HOME.
home="$tmp/home"
mkdir "$home"
rundir="$tmp/run"
mkdir "$rundir"

stripped() { env -i PATH="$empty" HOME="$home" /bin/sh -c "$1"; }

echo "== env contract: child sees the stripped env + throwaway HOME only =="
child_env=$(stripped "/usr/bin/env")
leaked=$(printf '%s\n' "$child_env" | grep -vE "^(PATH|HOME|PWD|OLDPWD|SHLVL|_)=" || true)
[ -z "$leaked" ] || {
    echo "smoke: FAIL - leaked variables under env -i:" >&2
    printf '%s\n' "$leaked" | sed 's/^/smoke:   /' >&2
    exit 1
}
printf '%s\n' "$child_env" | grep -qF "PATH=$empty" || {
    echo "smoke: FAIL - child PATH is not the empty dir" >&2; exit 1; }
printf '%s\n' "$child_env" | grep -qF "HOME=$home" || {
    echo "smoke: FAIL - child HOME is not the throwaway dir" >&2; exit 1; }
echo "  env -i vars: PATH=<empty dir>, HOME=<throwaway dir> only (no leaked variables)"

display_path() {
    case "${HOME:+x}" in
        x) case "$1" in "$HOME"|"$HOME"/*) echo "~${1#"$HOME"}"; return ;; esac ;;
    esac
    case "$1" in
        "$tmp"|"$tmp"/*) echo "<tmp>${1#"$tmp"}"; return ;;
    esac
    echo "$1"
}

echo "== run cwd: outside the checkout (frozen contract) =="
echo "  checkout root: $(display_path "$ROOT")"
echo "  run cwd:       $(display_path "$rundir")"
case "$rundir" in
    "$ROOT"|"$ROOT"/*) echo "smoke: FAIL - run cwd is inside the checkout" >&2; exit 1 ;;
esac
observed_pwd=$(cd "$rundir" && env -i PATH="$empty" HOME="$home" /bin/sh -c 'pwd')
echo "  env -i pwd:    $(display_path "$observed_pwd")"
[ "$observed_pwd" = "$rundir" ] || {
    echo "smoke: FAIL - env -i cwd $observed_pwd != $rundir" >&2; exit 1; }
case "$bin" in "$ROOT"|"$ROOT"/*) echo "smoke: FAIL - binary inside checkout" >&2; exit 1 ;; esac
case "$session" in "$ROOT"|"$ROOT"/*) echo "smoke: FAIL - session input inside checkout" >&2; exit 1 ;; esac
echo "  binary:        $(display_path "$bin") (extracted package, outside checkout)"
echo "  session input: $(display_path "$session") (bundled, outside checkout)"

run() { cd "$rundir" && exec env -i PATH="$empty" HOME="$home" "$bin" "$@"; }

echo "== MCP session under env -i, cwd outside checkout (bundled session.jsonl) =="
out="$tmp/stdout.txt"
err="$tmp/stderr.txt"
rc=0
run < "$session" > "$out" 2> "$err" & bin_pid=$!
( sleep "$deadline" || true; kill -KILL "$bin_pid" 2>/dev/null ) >&- 2>&- & watcher=$!
wait "$bin_pid" || rc=$?
kill "$watcher" 2>/dev/null || true
wait "$watcher" 2>/dev/null || true
if [ "$rc" -ne 0 ]; then
    echo "smoke: FAIL - packaged binary exited $rc under env -i" >&2
    cat "$err" >&2 || true
    exit 1
fi
echo "  stdout lines: $(wc -l < "$out" | tr -d ' ')"

echo "== semantic wire oracle (tools/verify_session.rb --profile product) =="
"$RUBY" "$ROOT/tools/verify_session.rb" --profile product "$session" "$out" || {
    echo "smoke: FAIL - semantic wire verification failed" >&2; exit 1; }

echo "smoke: PASS (packaged product binary served initialize + tools/list + tools/call from cwd outside the checkout, throwaway HOME, no ruby/python/spinel/gh on PATH)"
