#!/usr/bin/env bash
# Inspect an mcp-slice-server dist tarball: contents whitelist, sizes, and
# a shared-library dependency GATE — not just a listing. Never equates
# native compilation with static linking: the otool/ldd evidence plus the
# allowlist verdict together are the claim.
#
# Ported from devflow-spike tools/inspect_package.sh @ 0b14801f —
# provenance in THIRD_PARTY.md. The dependency gate (allowlist + FAIL on
# disallowed/unresolved deps) is new for the PR #20 hardening.
#
# Dependency policy (the regression baseline recorded by M0-F):
#   macOS arm64 (otool -L): every linked path must be
#       /usr/lib/libSystem.B.dylib — the only dep the pinned toolchain
#       emits. Compatibility/current version annotations and the
#       header line are ignored; any other path (Homebrew, /usr/local,
#       /opt, a framework) is a disallowed new dependency -> FAIL.
#   Linux x86-64 (ldd): every resolved soname must be in
#       {linux-vdso.so.1, libm.so.6, libc.so.6, ld-linux-x86-64.so.2}.
#       "not found" (unresolved) -> FAIL. A new legit dep requires a
#       reviewed policy change recorded in the results doc — silent
#       widening is the regression this gate exists to catch.
#   Linux without ldd falls back to `objdump -p` NEEDED entries (same
#   soname policy; unresolved-detection unavailable — recorded as such).
#   Unsupported platform, or the inspection tool absent -> FAIL:
#   "cannot inspect" is never a PASS.
#
#   inspect_package.sh <tarball>     — inspect and gate
#   inspect_package.sh --self-test   — feed the gates corrupted listings
set -euo pipefail

source "$(dirname "$0")/dist_layout.sh"

# dep_gate MODE — read dependency-listing lines on stdin, apply the
# allowlist policy, FAIL (return 1) on any violation. MODE: otool | ldd |
# objdump.
dep_gate() {
    local mode=$1 line dep soname fail=0
    case "$mode" in
    otool)
        # otool -L output: header line "<path>:", then one
        # "\t<path> (compat version ...)" per linked library.
        while IFS= read -r line; do
            case "$line" in
                *:) continue ;;          # header "<bin>:"
                "") continue ;;
            esac
            dep=$(printf '%s' "$line" | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*(.*$//')
            [ -n "$dep" ] || continue
            case "$dep" in
                /usr/lib/libSystem.B.dylib) ;;
                *) echo "inspect: FAIL - disallowed dependency: $dep" >&2; fail=1 ;;
            esac
        done
        ;;
    ldd)
        # ldd output shapes: "soname => /path (addr)", "soname (addr)",
        # "/abs/path (addr)", and "soname => not found".
        while IFS= read -r line; do
            [ -n "$line" ] || continue
            case "$line" in
                *"not found"*)
                    echo "inspect: FAIL - unresolved dependency: ${line## }" >&2
                    fail=1; continue ;;
            esac
            soname=$(printf '%s' "$line" \
                | sed -e 's/[[:space:]]*=>.*$//' -e 's/[[:space:]]*(.*$//' \
                      -e 's/^[[:space:]]*//' -e 's/.*\///')
            [ -n "$soname" ] || continue
            case "$soname" in
                linux-vdso.so.1|libm.so.6|libc.so.6|ld-linux-x86-64.so.2) ;;
                *) echo "inspect: FAIL - disallowed dependency: $soname (line: $line)" >&2; fail=1 ;;
            esac
        done
        ;;
    objdump)
        # objdump -p: "  NEEDED               <soname>" — names only;
        # unresolved detection needs ldd.
        while IFS= read -r soname; do
            [ -n "$soname" ] || continue
            case "$soname" in
                linux-vdso.so.1|libm.so.6|libc.so.6|ld-linux-x86-64.so.2) ;;
                *) echo "inspect: FAIL - disallowed dependency: $soname" >&2; fail=1 ;;
            esac
        done
        ;;
    *) echo "inspect: FAIL - dep_gate called with unknown mode $mode" >&2; return 1 ;;
    esac
    if [ "$fail" -eq 0 ]; then
        echo "dependency gate ($mode): PASS - all deps within allowlist"
    fi
    return "$fail"
}

# whitelist_gate TOP-NAME — read `tar -tzf` entries on stdin, require
# every entry to be part of the canonical layout anchored at TOP-NAME:
# the top dir itself, its bin/ and examples/ subdirs, the three shipped
# files, nothing else. A match at any other depth or under any other
# top component FAILs (the old `*/...` globs let a nested binary slip
# through while the dep gate inspected a different tree). Membership is
# also required: the three shipped files must all be present (explicit
# dir entries stay optional — tarballs may omit them), so an incomplete
# package cannot pass the gate on a subset.
whitelist_gate() {
    local name=$1 entry fail=0 have_bin=0 have_readme=0 have_session=0
    while IFS= read -r entry; do
        case "$entry" in
            "$name/"|"$name/bin/"|"$name/examples/") ;;
            "$name/bin/mcp-slice-server") have_bin=1 ;;
            "$name/README.txt") have_readme=1 ;;
            "$name/examples/session.jsonl") have_session=1 ;;
            *) echo "inspect: UNEXPECTED entry: $entry" >&2; fail=1 ;;
        esac
    done
    [ "$have_bin" -eq 1 ] || { echo "inspect: FAIL - missing $name/bin/mcp-slice-server" >&2; fail=1; }
    [ "$have_readme" -eq 1 ] || { echo "inspect: FAIL - missing $name/README.txt" >&2; fail=1; }
    [ "$have_session" -eq 1 ] || { echo "inspect: FAIL - missing $name/examples/session.jsonl" >&2; fail=1; }
    return "$fail"
}

# plain_entries_gate TOP-DIR — every extracted entry is a regular file
# or directory. A symlinked bin/mcp-slice-server would make the
# dependency gate inspect the link's HOST target instead of the shipped
# artifact, so link/fifo/device entries FAIL.
plain_entries_gate() {
    local top=$1 stray
    stray=$(find "$top" ! -type d ! -type f -print -quit)
    if [ -n "$stray" ]; then
        echo "inspect: FAIL - non-plain entry in package: $stray" >&2
        return 1
    fi
}

self_test() {
    local pass=0 fail=0
    expect() { # expect <want:pass|fail> <mode> <label> <<< lines
        local want=$1 mode=$2 label=$3
        if [ "$want" = pass ]; then
            if dep_gate "$mode" >/dev/null 2>&1; then echo "  ok   $label"; pass=$((pass+1));
            else echo "  FAIL $label (gate rejected a valid listing)"; fail=$((fail+1)); fi
        else
            if dep_gate "$mode" >/dev/null 2>&1; then echo "  FAIL $label (gate accepted a bad listing)"; fail=$((fail+1));
            else echo "  ok   $label"; pass=$((pass+1)); fi
        fi
    }
    expect_wl() { # expect_wl <want:pass|fail> <top-name> <label> <<< entries
        local want=$1 name=$2 label=$3
        if [ "$want" = pass ]; then
            if whitelist_gate "$name" >/dev/null 2>&1; then echo "  ok   $label"; pass=$((pass+1));
            else echo "  FAIL $label (whitelist rejected a canonical listing)"; fail=$((fail+1)); fi
        else
            if whitelist_gate "$name" >/dev/null 2>&1; then echo "  FAIL $label (whitelist accepted a bad listing)"; fail=$((fail+1));
            else echo "  ok   $label"; pass=$((pass+1)); fi
        fi
    }
    expect_top() { # expect_top <want:pass|fail> <setup:subdirs/files> <label>
        local want=$1 setup=$2 label=$3 t
        t=$(mktemp -d)
        (cd "$t" && eval "$setup")
        if [ "$want" = pass ]; then
            if dist_resolve_top "$t" test >/dev/null 2>&1; then echo "  ok   $label"; pass=$((pass+1));
            else echo "  FAIL $label (resolver rejected a canonical layout)"; fail=$((fail+1)); fi
        else
            if dist_resolve_top "$t" test >/dev/null 2>&1; then echo "  FAIL $label (resolver accepted a non-canonical layout)"; fail=$((fail+1));
            else echo "  ok   $label"; pass=$((pass+1)); fi
        fi
        rm -rf "$t"
    }
    expect_plain() { # expect_plain <want:pass|fail> <setup> <label>
        local want=$1 setup=$2 label=$3 t
        t=$(mktemp -d); mkdir -p "$t/pkg/bin"
        (cd "$t" && eval "$setup")
        if [ "$want" = pass ]; then
            if plain_entries_gate "$t/pkg" >/dev/null 2>&1; then echo "  ok   $label"; pass=$((pass+1));
            else echo "  FAIL $label (plain-entries gate rejected a plain tree)"; fail=$((fail+1)); fi
        else
            if plain_entries_gate "$t/pkg" >/dev/null 2>&1; then echo "  FAIL $label (plain-entries gate accepted a non-plain entry)"; fail=$((fail+1));
            else echo "  ok   $label"; pass=$((pass+1)); fi
        fi
        rm -rf "$t"
    }
    expect pass otool "darwin: libSystem only" <<'EOF'
.../bin/mcp-slice-server:
	/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1356.0.0)
EOF
    expect fail otool "darwin: homebrew dep rejected" <<'EOF'
.../bin/mcp-slice-server:
	/usr/lib/libSystem.B.dylib (compatibility version 1.0.0, current version 1356.0.0)
	/opt/homebrew/lib/libfoo.dylib (compatibility version 0.0.0, current version 0.0.0)
EOF
    expect pass ldd "linux: vdso+libm+libc+ld-linux" <<'EOF'
linux-vdso.so.1 (0x00007ffca3b4f000)
libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6 (0x00007fad1f717000)
libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007fad1f400000)
/lib64/ld-linux-x86-64.so.2 (0x00007fad1fae1000)
EOF
    expect fail ldd "linux: non-system dep rejected" <<'EOF'
linux-vdso.so.1 (0x00007ffca3b4f000)
libssl.so.3 => /lib/x86_64-linux-gnu/libssl.so.3 (0x00007fad1f717000)
libc.so.6 => /lib/x86_64-linux-gnu/libc.so.6 (0x00007fad1f400000)
EOF
    expect fail ldd "linux: unresolved dep rejected" <<'EOF'
libm.so.6 => /lib/x86_64-linux-gnu/libm.so.6 (0x00007fad1f717000)
libfoo.so.1 => not found
EOF
    expect pass objdump "linux: objdump NEEDED fallback" <<'EOF'
libm.so.6
libc.so.6
EOF
    expect fail objdump "linux: objdump disallowed NEEDED" <<'EOF'
libm.so.6
libssl.so.3
EOF
    # Contents whitelist — anchored at the resolved top-dir name.
    expect_wl pass pkg "whitelist: canonical listing" <<'EOF'
pkg/
pkg/bin/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/
pkg/examples/session.jsonl
EOF
    expect_wl pass pkg "whitelist: dir entries optional" <<'EOF'
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
EOF
    expect_wl fail pkg "whitelist: nested binary rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
pkg/nested/bin/mcp-slice-server
EOF
    expect_wl fail pkg "whitelist: second top component rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
evil/
evil/bin/mcp-slice-server
EOF
    expect_wl fail pkg "whitelist: extra file rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
pkg/bin/extra-tool
EOF
    expect_wl fail pkg "whitelist: missing README/session rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
EOF
    # Layout resolution — exactly one top-level directory.
    expect_top pass "mkdir pkg" "layout: single top dir"
    expect_top fail "mkdir pkg other" "layout: two top dirs rejected"
    expect_top fail "mkdir pkg; touch loose" "layout: top-level file rejected"
    expect_top fail "true" "layout: empty extract rejected"
    # Plain-entries — links/fifos must not pass as package content.
    expect_plain pass "touch pkg/bin/mcp-slice-server" "entries: plain binary"
    expect_plain fail "ln -s /bin/sh pkg/bin/mcp-slice-server" "entries: symlink binary rejected"
    echo "inspect self-test: $pass ok / $fail bad"
    [ "$fail" -eq 0 ]
}

if [ "${1:-}" = "--self-test" ]; then
    self_test
    exit $?
fi

tarball=${1:?usage: inspect_package.sh <tarball> | --self-test}
[ -f "$tarball" ] || { echo "inspect: no such tarball: $tarball" >&2; exit 1; }

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$tarball" -C "$tmp"
top=$(dist_resolve_top "$tmp" inspect) || exit 1
name=${top##*/}
# Inspect via the path relative to the extract dir so committed evidence
# carries no host-absolute mktemp paths.
rel="$name/bin/mcp-slice-server"
bin="$top/bin/mcp-slice-server"

echo "== contents (tar -tzf) =="
tar -tzf "$tarball"

echo "== contents whitelist (anchored at $name/) =="
whitelist_gate "$name" < <(tar -tzf "$tarball") || exit 1
plain_entries_gate "$top" || exit 1
echo "whitelist: ok"

echo "== sizes =="
wc -c "$tarball" | awk '{print "tarball_bytes=" $1}'
wc -c "$bin" | awk '{print "binary_bytes=" $1}'
echo "extracted_tree_bytes=$(find "$top" -type f -exec wc -c {} + | awk '$2 != "total" {s+=$1} END {print s}')"

echo "== file type =="
(cd "$tmp" && file "$rel") || true

echo "== shared libraries + dependency gate =="
platform=$(uname -s)
deps="$tmp/deps.txt"
case "$platform" in
    Darwin)
        if ! command -v otool >/dev/null 2>&1; then
            echo "inspect: FAIL - otool unavailable; dependency gate cannot run" >&2; exit 1
        fi
        (cd "$tmp" && otool -L "$rel") | tee "$deps"
        dep_gate otool < "$deps" || exit 1
        ;;
    Linux)
        if command -v ldd >/dev/null 2>&1; then
            (cd "$tmp" && ldd "$rel") | tee "$deps"
            dep_gate ldd < "$deps" || exit 1
        elif command -v objdump >/dev/null 2>&1; then
            echo "ldd absent; objdump NEEDED (unresolved detection unavailable):"
            (cd "$tmp" && objdump -p "$rel") | grep NEEDED | awk '{print $2}' | tee "$deps"
            dep_gate objdump < "$deps" || exit 1
        else
            echo "inspect: FAIL - neither ldd nor objdump available; dependency gate cannot run" >&2
            exit 1
        fi ;;
    *)
        echo "inspect: FAIL - uname $platform unsupported; dependency gate has no policy for it" >&2
        exit 1 ;;
esac
