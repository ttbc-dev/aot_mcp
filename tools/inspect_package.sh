#!/usr/bin/env bash
# Inspect a distribution tarball: contents whitelist, sizes, and a
# shared-library dependency GATE — not just a listing. Never equates
# native compilation with static linking: the otool/ldd evidence plus the
# allowlist verdict together are the claim.
#
# Two layouts are recognized (issue #61):
#   default / --product : the M3 product artifact
#       mcp-example-server-<ver>-<os>-<arch> (bin/mcp-example-server,
#       lib/**, examples/**, README.txt, NOTICE.txt, manifest.json)
#   --slice             : the historical M0-F slice artifact
#       mcp-slice-server-<ver>-<os>-<arch> (bin/mcp-slice-server,
#       README.txt, examples/session.jsonl) — kept for experiment
#       reproducibility.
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
#   inspect_package.sh <tarball>            — inspect and gate (product)
#   inspect_package.sh --slice <tarball>    — inspect and gate (M0 slice)
#   inspect_package.sh --self-test          — feed the gates corrupted listings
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

# whitelist_gate MODE TOP-NAME — read `tar -tzf` entries on stdin,
# require every entry to be part of the canonical layout anchored at
# TOP-NAME, and require the required files to be present. A match at any
# other depth or under any other top component FAILs.
#
# Product layout (default): the top dir itself, bin/, lib/** (product
# source tree), examples/ (reference consumer source + authored session),
# and the four top-level files. Required: bin/mcp-example-server,
# lib/ruby_mcp.rb, lib/ruby_mcp/version.rb, examples/stdio_server.rb,
# examples/session.jsonl, README.txt, NOTICE.txt, manifest.json.
#
# Slice layout (--slice): the historical M0-F layout.
whitelist_gate() {
    local mode=$1 name=$2 entry fail=0
    local have_bin=0 have_readme=0 have_notice=0 have_manifest=0 have_lib=0 have_version=0
    local have_example=0 have_session=0
    while IFS= read -r entry; do
        if unsafe_member "$entry"; then
            echo "inspect: UNEXPECTED entry: $entry" >&2; fail=1; continue
        fi
        case "$mode" in
        product)
            case "$entry" in
                "$name/"|"$name/bin/"|"$name/lib/"|"$name/examples/"|"$name/examples/stdio_server/"|"$name/examples/stdio_server/tools/") ;;
                "$name/bin/mcp-example-server") have_bin=1 ;;
                "$name/README.txt") have_readme=1 ;;
                "$name/NOTICE.txt") have_notice=1 ;;
                "$name/manifest.json") have_manifest=1 ;;
                "$name/lib/ruby_mcp.rb") have_lib=1 ;;
                "$name/lib/ruby_mcp/version.rb") have_version=1 ;;
                "$name/examples/stdio_server.rb") have_example=1 ;;
                "$name/examples/session.jsonl") have_session=1 ;;
                "$name/examples/stdio_server/tools/"*) ;;
                "$name/lib/"*) ;;
                *) echo "inspect: UNEXPECTED entry: $entry" >&2; fail=1 ;;
            esac ;;
        slice)
            case "$entry" in
                "$name/"|"$name/bin/"|"$name/examples/") ;;
                "$name/bin/mcp-slice-server") have_bin=1 ;;
                "$name/README.txt") have_readme=1 ;;
                "$name/examples/session.jsonl") have_session=1 ;;
                *) echo "inspect: UNEXPECTED entry: $entry" >&2; fail=1 ;;
            esac ;;
        esac
    done
    case "$mode" in
    product)
        [ "$have_bin" -eq 1 ] || { echo "inspect: FAIL - missing $name/bin/mcp-example-server" >&2; fail=1; }
        [ "$have_readme" -eq 1 ] || { echo "inspect: FAIL - missing $name/README.txt" >&2; fail=1; }
        [ "$have_notice" -eq 1 ] || { echo "inspect: FAIL - missing $name/NOTICE.txt" >&2; fail=1; }
        [ "$have_manifest" -eq 1 ] || { echo "inspect: FAIL - missing $name/manifest.json" >&2; fail=1; }
        [ "$have_lib" -eq 1 ] || { echo "inspect: FAIL - missing $name/lib/ruby_mcp.rb" >&2; fail=1; }
        [ "$have_version" -eq 1 ] || { echo "inspect: FAIL - missing $name/lib/ruby_mcp/version.rb" >&2; fail=1; }
        [ "$have_example" -eq 1 ] || { echo "inspect: FAIL - missing $name/examples/stdio_server.rb" >&2; fail=1; }
        [ "$have_session" -eq 1 ] || { echo "inspect: FAIL - missing $name/examples/session.jsonl" >&2; fail=1; } ;;
    slice)
        [ "$have_bin" -eq 1 ] || { echo "inspect: FAIL - missing $name/bin/mcp-slice-server" >&2; fail=1; }
        [ "$have_readme" -eq 1 ] || { echo "inspect: FAIL - missing $name/README.txt" >&2; fail=1; }
        [ "$have_session" -eq 1 ] || { echo "inspect: FAIL - missing $name/examples/session.jsonl" >&2; fail=1; } ;;
    esac
    return "$fail"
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
    expect_wl() { # expect_wl <mode> <want:pass|fail> <top-name> <label> <<< entries
        local mode=$1 want=$2 name=$3 label=$4
        if [ "$want" = pass ]; then
            if whitelist_gate "$mode" "$name" >/dev/null 2>&1; then echo "  ok   $label"; pass=$((pass+1));
            else echo "  FAIL $label (whitelist rejected a canonical listing)"; fail=$((fail+1)); fi
        else
            if whitelist_gate "$mode" "$name" >/dev/null 2>&1; then echo "  FAIL $label (whitelist accepted a bad listing)"; fail=$((fail+1));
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
    # Slice layout (historical M0-F artifact).
    expect_wl slice pass pkg "slice whitelist: canonical listing" <<'EOF'
pkg/
pkg/bin/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/
pkg/examples/session.jsonl
EOF
    expect_wl slice pass pkg "slice whitelist: dir entries optional" <<'EOF'
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
EOF
    expect_wl slice fail pkg "slice whitelist: nested binary rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
pkg/nested/bin/mcp-slice-server
EOF
    expect_wl slice fail pkg "slice whitelist: second top component rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
evil/
evil/bin/mcp-slice-server
EOF
    expect_wl slice fail pkg "slice whitelist: extra file rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
pkg/bin/extra-tool
EOF
    expect_wl slice fail pkg "slice whitelist: missing README/session rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
EOF
    # Product layout (M3-B artifact).
    expect_wl product pass pkg "product whitelist: canonical listing" <<'EOF'
pkg/
pkg/bin/
pkg/bin/mcp-example-server
pkg/lib/
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/
pkg/lib/ruby_mcp/version.rb
pkg/lib/ruby_mcp/server.rb
pkg/examples/
pkg/examples/stdio_server.rb
pkg/examples/stdio_server/
pkg/examples/stdio_server/tools/
pkg/examples/stdio_server/tools/echo_tool.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
pkg/manifest.json
EOF
    expect_wl product fail pkg "product whitelist: slice binary rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
pkg/manifest.json
pkg/bin/mcp-slice-server
EOF
    expect_wl product fail pkg "product whitelist: missing manifest rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
EOF
    expect_wl product fail pkg "product whitelist: missing NOTICE rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/manifest.json
EOF
    expect_wl product fail pkg "product whitelist: path traversal member rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
pkg/manifest.json
pkg/../evil
EOF
    expect_wl product fail pkg "product whitelist: second top component rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
pkg/manifest.json
evil/
evil/bin/mcp-example-server
EOF
    # Path traversal members must FAIL even when a prefix matches
    # (FIND-001: "$name/lib/"* alone accepts pkg/lib/../../evil).
    expect_wl product fail pkg "product whitelist: traversal under lib rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
pkg/manifest.json
pkg/lib/../../evil
EOF
    expect_wl product fail pkg "product whitelist: traversal under tools rejected" <<'EOF'
pkg/
pkg/bin/mcp-example-server
pkg/lib/ruby_mcp.rb
pkg/lib/ruby_mcp/version.rb
pkg/examples/stdio_server.rb
pkg/examples/session.jsonl
pkg/README.txt
pkg/NOTICE.txt
pkg/manifest.json
pkg/examples/stdio_server/tools/../../../evil
EOF
    expect_wl slice fail pkg "slice whitelist: traversal member rejected" <<'EOF'
pkg/
pkg/bin/mcp-slice-server
pkg/README.txt
pkg/examples/session.jsonl
pkg/examples/../../evil
EOF
    # Layout resolution — exactly one top-level directory.
    expect_top pass "mkdir pkg" "layout: single top dir"
    expect_top fail "mkdir pkg other" "layout: two top dirs rejected"
    expect_top fail "mkdir pkg; touch loose" "layout: top-level file rejected"
    expect_top fail "true" "layout: empty extract rejected"
    # Plain-entries — links/fifos must not pass as package content.
    expect_plain pass "touch pkg/bin/mcp-slice-server" "entries: plain binary"
    expect_plain fail "ln -s /bin/sh pkg/bin/mcp-slice-server" "entries: symlink binary rejected"

    # Host-ABI gate — exact format/arch pairs only (FIND-005).
    expect_abi() { # expect_abi <want:pass|fail> <os> <arch> <file_type> <label>
        local want=$1 os=$2 arch=$3 ft=$4 label=$5
        if [ "$want" = pass ]; then
            if abi_gate "$os" "$arch" "$ft" >/dev/null 2>&1; then echo "  ok   $label"; pass=$((pass+1));
            else echo "  FAIL $label (abi_gate rejected a host-format binary)"; fail=$((fail+1)); fi
        else
            if abi_gate "$os" "$arch" "$ft" >/dev/null 2>&1; then echo "  FAIL $label (abi_gate accepted a foreign-format binary)"; fail=$((fail+1));
            else echo "  ok   $label"; pass=$((pass+1)); fi
        fi
    }
    expect_abi pass darwin arm64 "Mach-O 64-bit executable arm64" "abi: Mach-O arm64 accepted"
    expect_abi fail linux x86_64 "PE32+ executable (console) x86-64, for MS Windows" "abi: PE32+ x86-64 rejected (not ELF)"
    expect_abi pass linux x86_64 "ELF 64-bit LSB executable, x86-64, version 1 (SYSV)" "abi: ELF x86-64 accepted"
    expect_abi fail linux x86_64 "ELF 64-bit LSB executable, aarch64, version 1 (SYSV)" "abi: ELF aarch64 rejected"
    expect_abi fail darwin arm64 "ELF 64-bit LSB executable, x86-64" "abi: ELF on darwin rejected"
    expect_abi fail freebsd amd64 "ELF 64-bit LSB executable, x86-64" "abi: unsupported host rejected"
    echo "inspect self-test: $pass ok / $fail bad"
    [ "$fail" -eq 0 ]
}

if [ "${1:-}" = "--self-test" ]; then
    self_test
    exit $?
fi

mode=product
case "${1:-}" in
    --slice) mode=slice; shift ;;
    --product) mode=product; shift ;;
esac
tarball=${1:?usage: inspect_package.sh [--slice|--product] <tarball> | --self-test}
[ -f "$tarball" ] || { echo "inspect: no such tarball: $tarball" >&2; exit 1; }
case "$mode" in
    product) bin_name=mcp-example-server ;;
    slice) bin_name=mcp-slice-server ;;
esac

# Safe-member gate BEFORE extraction: a traversal member would write
# outside the extract dir (the whitelist runs too late to prevent it).
unsafe_members_gate "$tarball" inspect || exit 1

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
tar -xzf "$tarball" -C "$tmp"
top=$(dist_resolve_top "$tmp" inspect) || exit 1
name=${top##*/}
# Inspect via the path relative to the extract dir so committed evidence
# carries no host-absolute mktemp paths.
rel="$name/bin/$bin_name"
bin="$top/bin/$bin_name"

echo "== contents (tar -tzf) =="
tar -tzf "$tarball"

echo "== contents whitelist (anchored at $name/) =="
whitelist_gate "$mode" "$name" < <(tar -tzf "$tarball") || exit 1
plain_entries_gate "$top" inspect || exit 1
echo "whitelist: ok"

echo "== sizes =="
wc -c "$tarball" | awk '{print "tarball_bytes=" $1}'
wc -c "$bin" | awk '{print "binary_bytes=" $1}'
echo "extracted_tree_bytes=$(find "$top" -type f -exec wc -c {} + | awk '$2 != "total" {s+=$1} END {print s}')"

echo "== file type =="
command -v file >/dev/null 2>&1 || {
    echo "inspect: FAIL - file(1) unavailable; host ABI gate cannot run" >&2; exit 1; }
host_os=$(uname -s | tr '[:upper:]' '[:lower:]')
host_arch=$(uname -m)
file_type=$(file -b "$bin")
(cd "$tmp" && file "$rel") || true
if ! abi_gate "$host_os" "$host_arch" "$file_type"; then
    echo "inspect: FAIL - binary format does not match host $host_os-$host_arch: $file_type" >&2
    exit 1
fi
echo "host ABI gate ($host_os-$host_arch): PASS"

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
